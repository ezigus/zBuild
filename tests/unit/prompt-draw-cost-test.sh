#!/usr/bin/env bash
# tests/unit/prompt-draw-cost-test.sh — drawing what a model call is shown costs
# what the work needs (ADR-065 §5). The index of what each stage makes is built
# once for what it is built from, and kept for every shell after it: each model
# call runs in a fresh shell, and each built it again. A text's marked parts are
# cut out at a cost in line with its length.
#
#   M1 [change] a fresh shell takes the index another shell built, reading no
#               stage file and running no program
#   M2 [guard]  ...and builds it again once a stage file changes
#   M3 [guard]  another state folder is another index: its paths are its own
#   D1 [change] a fresh shell takes a stage file's records declarations as
#               another shell read them, reading no stage file and running no program
#   D2 [guard]  ...and reads them again once the stage file changes
#   D3 [guard]  ...and a stage file gone is read as gone, never as it was
#   C1 [change] cutting marked parts out of a text four times as long takes
#               less than eight times as long (it took sixteen: each part
#               copied the rest of the text)
#   P1 [change] a prompt composed from strings runs no program: no folder made,
#               written, read back and removed for each call
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "drawing what a call is shown costs what the work needs (ADR-065 §5)"
setup_test_env "prompt-draw-cost"

S="$TEST_TEMP_DIR/state"; SR="$TEST_TEMP_DIR/stages"; PR="$TEST_TEMP_DIR/plugins"
mkdir -p "$S/artifacts" "$SR" "$PR/tool/pim"
printf 'id: pim\nname: pim\nkind: tool\nversion: 0.0.1\nhooks:\n  run: pim_run\n' > "$PR/tool/pim/manifest.yaml"
_stage() {   # <stage> <output id>
    printf 'id: %s\nruns: pim\noutputs:\n  - id: %s\n    path: ${artifact_dir}/%s.json\n    type: json\n' "$1" "$2" "$2" > "$SR/$1.yaml"
}
_stage a a_out; _stage b b_out
# _index <state dir> — in a fresh shell, as a model call's is: each output id in
# the index's order, its stage and its path.
# The memo folder one for the whole file, as the test runner makes it: the key
# alone keeps two state folders apart. <path> given, the build runs with it as
# PATH (an empty folder: no program to run).
_index() {   # <state dir> [path]
    env -u _TPL_STAGES ZBUILD_STAGES_ROOT="$SR" ZBUILD_INPUTS_FLOW="a b" ZBUILD_RUN_ID=r1 \
        ZBUILD_DISCOVERY_MEMO_DIR="$TEST_TEMP_DIR/imemo" bash -c '
        source "$1/scripts/lib/helpers.sh"; source "$1/core/plugin-registry/registry.sh"
        source "$1/core/pipeline/input-resolve.sh"
        PATH="${4:-$PATH}" _inputs_build_producer_index "$2" "$3"
        for k in "${_IR_ORDER[@]}"; do printf "%s %s %s\n" "$k" "${_IR_PRODUCER[$k]}" "${_IR_PATHS[$k]}"; done' \
        _ "$REPO_ROOT" "$PR" "$1" "${2:-}" 2>/dev/null
}
mkdir -p "$TEST_TEMP_DIR/nobin"

_want="b_out b $S/artifacts/b_out.json
a_out a $S/artifacts/a_out.json"
assert_eq "[M1] the index: each output, its stage and path, nearest stage first" "$_want" "$(_index "$S")"
chmod 000 "$SR/a.yaml"
assert_eq "[M1] ...a fresh shell takes it as built, with no stage file read and no program run" "$_want" "$(_index "$S" "$TEST_TEMP_DIR/nobin")"
chmod 644 "$SR/a.yaml"

_stage b b_new
assert_contains "[M2] a stage file changed: the index is built again" "$(_index "$S")" "b_new b $S/artifacts/b_new.json"

mkdir -p "$TEST_TEMP_DIR/s2/artifacts"
assert_contains "[M3] another state folder: its own paths" "$(_index "$TEST_TEMP_DIR/s2")" "a_out a $TEST_TEMP_DIR/s2/artifacts/a_out.json"

# D1/D2: the records declarations, read in fresh shells.
printf 'id: d\nruns: pim\nrecords:\n  kinds:\n    note:\n      description: "D1 first"\n' > "$SR/d.yaml"
# As a run reads them: its state folder set, no test runner's memo folder.
_decl() {   # [path]
    env -u ZBUILD_DISCOVERY_MEMO_DIR ZBUILD_STATE_DIR="$S" bash -c '
        source "$1/scripts/lib/manifest-records.sh"; declare -A m=(); local_rc=0
        PATH="${3:-$PATH}" zb_manifest_records_decl_v m "$2" || local_rc=$?
        printf "%s rc %s" "${m[kind.note.description]:-<none>}" "$local_rc"' _ "$REPO_ROOT" "$SR/d.yaml" "${1:-}" 2>/dev/null
}
assert_eq "[D1] the declarations, as read" "D1 first rc 0" "$(_decl)"
chmod 000 "$SR/d.yaml"
assert_eq "[D1] ...a fresh shell takes them as read, with no stage file read and no program run" "D1 first rc 0" "$(_decl "$TEST_TEMP_DIR/nobin")"
chmod 644 "$SR/d.yaml"
printf 'id: d\nruns: pim\nrecords:\n  kinds:\n    note:\n      description: "D2 changed"\n' > "$SR/d.yaml"
assert_eq "[D2] the stage file changed: read again" "D2 changed rc 0" "$(_decl)"
mv "$SR/d.yaml" "$TEST_TEMP_DIR/d.yaml.gone"
assert_eq "[D3] the stage file gone: no declarations, and it cannot be read" "<none> rc 1" "$(_decl)"

# C1: the same text repeated, so only its length changes; each size timed three
# times and the quickest taken, so a busy machine slows both alike. A clock
# measures here; nothing waits on one.
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
_c1_part="$(printf 'y%.0s' {1..70})"$'\n'; _c1_part="${_c1_part}${_c1_part}${_c1_part}${_c1_part}"
_c1_text() {   # <parts> — that many paragraphs, each followed by a marked part
    local -n _c1t="$1"; local i; _c1t=""
    for (( i = 0; i < $2; i++ )); do _c1t+="$_c1_part$_ZB_SP_SECT_BEGIN secret $i"$'\n'"$_c1_part$_ZB_SP_SECT_END"; done
}
_c1_ms() {   # <text> — the quickest of three cuts, in microseconds
    local best="" s e t _c1_cut=""
    for _ in 1 2 3; do
        s="${EPOCHREALTIME/./}"; _sp_cut_between_v _c1_cut "$1" "$_ZB_SP_SECT_BEGIN" "$_ZB_SP_SECT_END"; e="${EPOCHREALTIME/./}"
        t=$(( e - s )); [[ -z "$best" || $t -lt $best ]] && best=$t
    done
    printf '%s' "$best"
}
_c1_s="" _c1_l=""; _c1_text _c1_s 60; _c1_text _c1_l 240
_c1_out=""; _sp_cut_between_v _c1_out "$_c1_s" "$_ZB_SP_SECT_BEGIN" "$_ZB_SP_SECT_END"
assert_eq "[C1] the marked parts are cut out" "0" "$(grep -c 'secret' <<< "$_c1_out")"
_c1_a="$(_c1_ms "$_c1_s")"; _c1_b="$(_c1_ms "$_c1_l")"
assert_eq "[C1] a text four times as long takes less than eight times as long to cut" "yes" \
    "$( (( _c1_b < 8 * _c1_a )) && echo yes || echo "no: ${_c1_a} us, then ${_c1_b} us")"

# P1: the engine's blocks for one stage, by their writer; then a prompt from
# strings with no program to be found.
_p1sd="$TEST_TEMP_DIR/p1-state"; mkdir -p "$_p1sd/artifacts" "$TEST_TEMP_DIR/p1-repo" "$TEST_TEMP_DIR/nobin"
printf '{"stage_statuses":{}}\n' > "$_p1sd/pipeline-state.json"
_p1b=""; stage_blocks_write_v _p1b p1 "$_p1sd" "$TEST_TEMP_DIR/none.yaml" "$PR" "" "$TEST_TEMP_DIR/p1-repo" 2>/dev/null
# shellcheck disable=SC2123  # PATH emptied on purpose: no program to run
_p1="$(export ZBUILD_STAGE_BLOCKS="$_p1b"; PATH="$TEST_TEMP_DIR/nobin"
    stage_prompt_compose_text "P1 OWN" "P1 JUDGED" "P1 LIMITS" 2>&1; printf '|rc %s' "$?")"
assert_contains "[P1] a prompt from strings, with no program to run, is composed" "$_p1" "P1 JUDGED"
assert_contains "[P1] ...and succeeds" "$_p1" "|rc 0"
# shellcheck disable=SC2123  # PATH emptied on purpose: no program to run
_p1="$(export ZBUILD_STAGE_BLOCKS="$_p1b"; PATH="$TEST_TEMP_DIR/nobin"
    stage_prompt_compose_parts "$_ZB_SP_OWN"$'\nP1 OWN\n'"$_ZB_SP_JUDGE"$'\nP1 PARTS\n'"$_ZB_SP_LIMITS"$'\nP1 LIMITS' 2>&1; printf '|rc %s' "$?")"
assert_contains "[P1] ...and so is one from the stage's text under its three headings" "$_p1" "P1 PARTS"
assert_contains "[P1] ...which succeeds" "$_p1" "|rc 0"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
