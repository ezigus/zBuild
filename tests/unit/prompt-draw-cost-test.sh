#!/usr/bin/env bash
# tests/unit/prompt-draw-cost-test.sh — drawing what a model call is shown costs
# what the work needs (ADR-065 §5). The index of what each stage makes is built
# once for what it is built from, and kept for every shell after it: each model
# call runs in a fresh shell, and each built it again. (The cost of cutting a
# text's marked parts is measured, not tested here: a test reads no clock.)
#
#   M1 [change] a fresh shell takes the index another shell built, reading no
#               stage file and running no program; a shell keeps it running none
#   M2 [guard]  ...and builds it again once a stage file changes
#   M3 [guard]  another state folder is another index: its paths are its own
#   M4 [guard]  a stage file changed with the memo's own time is read again:
#               only a memo newer than all it was built from is taken
#   M5 [guard]  ...and so is the index once a plugin's manifest changes
#   M6 [guard]  ...and once the engine code that builds it changes
#   M7 [guard]  another run is another index: an output path that holds the run
#               id holds this run's
#   M8 [guard]  the memo file, sourced alone, judges its freshness: what it
#               calls is loaded by the file itself
#   D1 [change] a fresh shell takes a stage file's records declarations as
#               another shell read them, reading no stage file and running no
#               program; a shell keeps them running none
#   D2 [guard]  ...and reads them again once the stage file changes
#   D3 [guard]  ...and a stage file gone is read as gone, never as it was
#   D4 [guard]  ...and a stage file changed with the memo's own time is read again
#   D5 [guard]  ...and so is one whose reader's code changed
#   D6 [guard]  ...and a later run reads them anew, though the stage file came
#               with an older time (an install keeps each file's time)
#   K1 [guard]  marked parts are cut as the cut states: each <begin> to the
#               <end> after it; a <begin> with no <end> dropped, its text kept;
#               an <end> with no <begin> kept; a text holding every spare byte
#               cut the same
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
# A memo is taken only when newer than all it was built from: the fixture's files
# are dated well before, so a memo written in the same clock tick is still newer.
_old() { touch -t 202001010000 "$@"; }
_stage a a_out; _stage b b_out; _old "$SR"/*.yaml "$SR" "$PR/tool/pim/manifest.yaml" "$PR/tool/pim" "$PR/tool" "$PR"
# _index <state dir> — in a fresh shell, as a model call's is: each output id in
# the index's order, its stage and its path.
# The memo folder one for the whole file, as the test runner makes it: the key
# alone keeps two state folders apart. <path> given, the build runs with it as
# PATH (an empty folder: no program to run). _ENG names another engine root,
# _RUN another run.
_index() {   # <state dir> [path]
    env -u _TPL_STAGES ZBUILD_STAGES_ROOT="$SR" ZBUILD_INPUTS_FLOW="a b" ZBUILD_RUN_ID="${_RUN:-r1}" \
        ZBUILD_DISCOVERY_MEMO_DIR="$TEST_TEMP_DIR/imemo" bash -c '
        source "$1/scripts/lib/helpers.sh"; source "$1/core/plugin-registry/registry.sh"
        source "$1/core/pipeline/input-resolve.sh"
        PATH="${4:-$PATH}" _inputs_build_producer_index "$2" "$3"
        for k in "${_IR_ORDER[@]}"; do printf "%s %s %s\n" "$k" "${_IR_PRODUCER[$k]}" "${_IR_PATHS[$k]}"; done' \
        _ "${_ENG:-$REPO_ROOT}" "$PR" "$1" "${2:-}" 2>/dev/null
}
mkdir -p "$TEST_TEMP_DIR/nobin"

_want="b_out b $S/artifacts/b_out.json
a_out a $S/artifacts/a_out.json"
assert_eq "[M1] the index: each output, its stage and path, nearest stage first" "$_want" "$(_index "$S")"
chmod 000 "$SR/a.yaml"
assert_eq "[M1] ...a fresh shell takes it as built, with no stage file read and no program run" "$_want" "$(_index "$S" "$TEST_TEMP_DIR/nobin")"
chmod 644 "$SR/a.yaml"

_stage b b_new
assert_contains "[M2] a stage file changed: the index is built again" "$(_index "$S" "$TEST_TEMP_DIR/nobin")" "b_new b $S/artifacts/b_new.json"
chmod 000 "$SR/b.yaml"
assert_contains "[M1] ...built and kept with no program run: a fresh shell takes it" "$(_index "$S")" "b_new b $S/artifacts/b_new.json"
chmod 644 "$SR/b.yaml"

_stage b b_same; touch -r "$(find "$TEST_TEMP_DIR/imemo" -name 'index-*' -newer "$SR/a.yaml" -print -quit)" "$SR/b.yaml"
assert_contains "[M4] a stage file changed with the memo's own time: built again" "$(_index "$S")" "b_same b"

mkdir -p "$TEST_TEMP_DIR/s2/artifacts"
assert_contains "[M3] another state folder: its own paths" "$(_index "$TEST_TEMP_DIR/s2")" "a_out a $TEST_TEMP_DIR/s2/artifacts/a_out.json"

# M5–M6: the stage file rewritten with an old time, which alone leaves the memo
# standing; then what else the index is built from changes.
_index "$S" >/dev/null; _stage b b_plug; _old "$SR/b.yaml"
assert_contains "[M5] the setup: a stage file rewritten with an old time alone leaves the memo taken" "$(_index "$S")" "b_same b"
printf 'id: pim\nname: pim\nkind: tool\nversion: 0.0.2\nhooks:\n  run: pim_run\n' > "$PR/tool/pim/manifest.yaml"
assert_contains "[M5] a plugin's manifest changed: built again" "$(_index "$S")" "b_plug b"
mkdir -p "$TEST_TEMP_DIR/eng2"; cp -R "$REPO_ROOT/core" "$REPO_ROOT/scripts" "$REPO_ROOT/config" "$TEST_TEMP_DIR/eng2/"
_ENG="$TEST_TEMP_DIR/eng2" _index "$S" >/dev/null; _stage b b_eng; _old "$SR/b.yaml"
printf '\n' >> "$TEST_TEMP_DIR/eng2/core/pipeline/verdict.sh"
assert_contains "[M6] the engine code that builds it changed: built again" "$(_ENG="$TEST_TEMP_DIR/eng2" _index "$S")" "b_eng b"
printf 'id: b\nruns: pim\noutputs:\n  - id: b_run\n    path: ${artifact_dir}/${run_id}/b_run.json\n    type: json\n' > "$SR/b.yaml"; _old "$SR/b.yaml"
_index "$S" >/dev/null
assert_contains "[M7] another run: its own paths" "$(_RUN=r2 _index "$S")" "b_run b $S/artifacts/r2/b_run.json"
assert_eq "[M8] index-memo.sh sourced alone: a memo older than its sources is not fresh, and nothing it calls is missing" "rc 1" \
    "$(bash -c 'source "$1/core/pipeline/index-memo.sh"; : > "$2/m8"; touch -t 202001010000 "$2/m8"; _inputs_index_memo_fresh "$2/m8" "$1/plugins"; echo "rc $?"' _ "$REPO_ROOT" "$TEST_TEMP_DIR" 2>&1)"

# D1/D2: the records declarations, read in fresh shells.
printf 'id: d\nruns: pim\nrecords:\n  kinds:\n    note:\n      description: "D1 first"\n' > "$SR/d.yaml"; _old "$SR/d.yaml"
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
assert_eq "[D2] the stage file changed: read again" "D2 changed rc 0" "$(_decl "$TEST_TEMP_DIR/nobin")"
chmod 000 "$SR/d.yaml"
assert_eq "[D1] ...read and kept with no program run: a fresh shell takes them" "D2 changed rc 0" "$(_decl)"
chmod 644 "$SR/d.yaml"
mv "$SR/d.yaml" "$TEST_TEMP_DIR/d.yaml.gone"
assert_eq "[D3] the stage file gone: no declarations, and it cannot be read" "<none> rc 1" "$(_decl)"
mv "$TEST_TEMP_DIR/d.yaml.gone" "$SR/d.yaml"; _decl >/dev/null
printf 'id: d\nruns: pim\nrecords:\n  kinds:\n    note:\n      description: "D4 same time"\n' > "$SR/d.yaml"
touch -r "$(find "$S/runtime/discovery-memo" -name 'decl-*' -print -quit)" "$SR/d.yaml"
assert_eq "[D4] a stage file changed with the memo's own time: read again" "D4 same time rc 0" "$(_decl)"
# D5: the reader's own code, copied, then changed: its answer is the new code's.
mkdir -p "$TEST_TEMP_DIR/eng/scripts/lib"
cp "$REPO_ROOT/scripts/lib/manifest-records.sh" "$REPO_ROOT/scripts/lib/digest.sh" "$TEST_TEMP_DIR/eng/scripts/lib/"
_decl_eng() {
    env -u ZBUILD_DISCOVERY_MEMO_DIR ZBUILD_STATE_DIR="$S" bash -c '
        source "$1/scripts/lib/manifest-records.sh"; declare -A m=()
        zb_manifest_records_decl_v m "$2"; printf "%s" "${m[type.finding.handed.raise_when]:-<none>}"' _ "$TEST_TEMP_DIR/eng" "$SR/f.yaml" 2>/dev/null
}
printf 'id: f\nruns: pim\nrecords:\n  types:\n    finding:\n      wrong:\n        description: "x"\n' > "$SR/f.yaml"
_old "$SR/f.yaml" "$TEST_TEMP_DIR/eng/scripts/lib/"*.sh
assert_eq "[D5] the reader's answer, as its code gives it" "never" "$(_decl_eng)"
sed -i.bak 's/_zmd\[type.finding.handed.raise_when\]="never"/_zmd[type.finding.handed.raise_when]="D5 new code"/' "$TEST_TEMP_DIR/eng/scripts/lib/manifest-records.sh"
assert_eq "[D5] ...and once that code changes, the new code's" "D5 new code" "$(_decl_eng)"
ZBUILD_RUN_ID=r1 _decl >/dev/null
printf 'id: d\nruns: pim\nrecords:\n  kinds:\n    note:\n      description: "D6 installed"\n' > "$SR/d.yaml"; _old "$SR/d.yaml"
assert_eq "[D6] a later run, the stage file installed with an older time: read anew" "D6 installed rc 0" "$(ZBUILD_RUN_ID=r2 _decl)"

source "$REPO_ROOT/scripts/lib/stage-prompt.sh"

# K1: the cut, on texts of each shape.
_k1() { local _o=""; _sp_cut_between_v _o "$1" "$_ZB_SP_SECT_BEGIN" "$_ZB_SP_SECT_END"; printf '%s' "$_o"; }
_kb="$_ZB_SP_SECT_BEGIN" _ke="$_ZB_SP_SECT_END"
_kspare=$'\x01\x06\x07\x08\x0b\x0c\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\x1b\x1c\x1d\x1f'
assert_eq "[K1] each <begin> to the <end> after it is cut" "a b c" "$(_k1 "a ${_kb}x${_ke}b ${_kb}y${_ke}c")"
assert_eq "[K1] a <begin> with no <end>: dropped, its text kept" "a x" "$(_k1 "a ${_kb}x")"
assert_eq "[K1] an <end> with no <begin> before it: kept" "a${_ke}b c" "$(_k1 "a${_ke}b ${_kb}x${_ke}c")"
assert_eq "[K1] a second <begin> before the <end>: cut to that <end>" "a z" "$(_k1 "a ${_kb}x${_kb}y${_ke}z")"
assert_eq "[K1] a text holding every spare byte: cut the same" "${_kspare}a b c" "$(_k1 "${_kspare}a ${_kb}x${_ke}b ${_kb}y${_ke}c")"

# P1: the engine's blocks for one stage, by their writer; then a prompt from
# strings with no program to be found.
_p1sd="$TEST_TEMP_DIR/p1-state"; mkdir -p "$_p1sd/artifacts" "$TEST_TEMP_DIR/p1-repo" "$TEST_TEMP_DIR/nobin"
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
