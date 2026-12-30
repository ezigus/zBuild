#!/usr/bin/env bash
# tests/unit/run-kinds-on-fix-test.sh — every stage is offered the run's kinds
# on fix:, and the reader accepts exactly those (#2853, ADR-068 §4).
#
# RK1 every prompt that offers fix: lists the run's kinds but finding, each
#     with its description from its stage file, and no other list of kinds:
#     the shared answer form, the lens prompt, issue-acceptance's prompt
# RK2 the reader accepts a kind of the run on fix:, and refuses finding and a
#     kind no stage of the run creates, under an answer and on a new finding
# RK3 the description of a kind offered on fix: names no stage
# NK1 (#2858) a not-mine answer may name several kinds of the run; a word that
#     is not one is still refused
# NK2 (#2858) every prompt that offers fix: says, when it cannot tell which
#     kind, to name each it could be and say so, in the finding's words
# NK3 a list of kinds on fix: is a list however it is written: with spaces,
#     commas, "or" or "and" between (as the prompt and the refusal say), under an answer and on a new finding; a word
#     that is not a kind is still refused, the refusal saying how a list is written
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../plugins/agent/review-lens/lib/charters.sh
source "$REPO_ROOT/plugins/agent/review-lens/lib/charters.sh"

print_test_header "every stage is offered the run's kinds on fix: (#2853)"
setup_test_env "run-kinds-on-fix"
T="$TEST_TEMP_DIR"
_yes() { "$@" && echo yes || echo no; }

# A run of these stages, its makers made by the engine's own code: its kinds
# are requirement, design-part, test and change (and finding). No stage of it
# makes issue-text, though the rules have it.
_mk=""; zb_records_makers_v _mk "" intake design test-author build
export ZBUILD_RECORDS_MAKERS="$_mk"
WANT="change design-part requirement test"

# The kinds on each "fix: <...>" line of a prompt, one set a line.
_fix_sets() {
    local _l
    while IFS= read -r _l; do
        [[ "$_l" == "fix: <"* ]] || continue
        _l="${_l#*: <}"; _l="${_l#*: }"; _l="${_l%%>*}"; _l="${_l%%;*}"; _l="${_l//,/ }"; _l="${_l// or / }"
        printf '%s\n' "$(tr ' ' '\n' <<< "$_l" | grep -v '^$' | sort | tr '\n' ' ')"
    done <<< "$1"
}

# ── RK1 ──────────────────────────────────────────────────────────────────────
# Each kind of the run with its description, as its maker's stage file has it.
_desc() { local -A _dv=(); zb_manifest_records_decl_v _dv "$REPO_ROOT/config/stages/$2.yaml"; printf -- '- %s: %s' "$1" "${_dv[kind.$1.description]}"; }
_described() {
    local _k _s _miss=""
    for _k in requirement:intake design-part:design test:test-author change:build; do
        _s="$(_desc "${_k%%:*}" "${_k#*:}")"; [[ "$1" == *"$_s"* ]] || _miss+="${_k%%:*} "
    done
    printf '%s' "$_miss"
}
_a=""; zb_record_answer_form_v _a "change finding"
assert_eq "[#2853/RK1] the shared answer form offers the run's kinds" "$WANT " "$(_fix_sets "$_a")"
assert_eq "[#2853/RK1] ...each with its description" "" "$(_described "$_a")"
_p="$(_rl_build_lens_prompt correctness "diff" RL "a shown record")"
assert_eq "[#2853/RK1] the lens prompt offers the run's kinds, on every fix: line (#2860: it makes no kind, so it answers none of another's)" "$WANT " "$(_fix_sets "$_p" | paste -sd'|' -)"
assert_eq "[#2853/RK1] ...each with its description, and no kind of its own (issue-text is not this run's)" "|no" \
    "$(_described "$_p")|$([[ "$_p" == *issue-text* ]] && echo yes || echo no)"
_p="$(source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null; _ia_prompt "the issue" "<none>" "" "<no diff>" pass "" 2>/dev/null)"
assert_eq "[#2853/RK1] issue-acceptance's prompt offers the run's kinds, on every fix: line (#2860: it makes no kind, so it answers none of another's)" "$WANT " "$(_fix_sets "$_p" | paste -sd'|' -)"
assert_eq "[#2853/RK1] ...each with its description" "" "$(_described "$_p")"

# A run whose stages make only findings offers every kind the rules have, not none.
_fk=""; ( _m2=""; zb_records_makers_v _m2 "" lens-correctness issue-acceptance; ZBUILD_RECORDS_MAKERS="$_m2" zb_run_fix_kinds_v _fk; printf '%s' "$_fk" ) > "$T/fk"
assert_eq "[#2853/RK1] a run that makes no kind but finding offers every kind of the rules" "change design-part issue-text requirement test" "$(tr ' ' '\n' < "$T/fk" | sort | paste -sd' ' -)"

# ── RK2 ──────────────────────────────────────────────────────────────────────
TE="$T/records-test.json"; BU="$T/records-build.json"; _f="" _c=""
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
zb_rec_new_v _f "$TE" test finding TEFAST "the suite is slower"
zb_rec_new_v _c "$BU" build change BUTRAP "release the lock in the trap"
ST='{"by": "build", "prefix": "BU", "creates": ["change", "finding"]}'
_m="$(zb_rec_message engine build "$_f" "" "$TE" "$BU")"
_take() { zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$ST" "$1"; echo "$?"; }
_ops="" _probs=""
assert_eq "[#2853/RK2] a not-mine naming a kind of the run is kept" "0" "$(_take "$_f: not-mine — the test must change
fix: test")"
for _k in finding issue-text; do
    _rc="$(_take "$_f: not-mine — elsewhere
fix: $_k")"
    _take "$_f: not-mine — elsewhere
fix: $_k" > /dev/null
    assert_eq "[#2853/RK2] a not-mine naming $_k is refused, naming the run's kinds" "1|yes" \
        "$_rc|$(_yes grep -qF "line 2: each word of an answer's fix is one of the run's kinds: change, design-part, requirement, test" <<< "$_probs")"
    _take "BUMISS: open — x
kind: finding
about: $_c
fix: $_k" > /dev/null
    assert_eq "[#2853/RK2] a new finding naming $_k is refused, naming the run's kinds" "yes" \
        "$(_yes grep -qF "line 4: each word of a finding's fix is one of the run's kinds: change, design-part, requirement, test" <<< "$_probs")"
done

# ── RK3 ──────────────────────────────────────────────────────────────────────
# Each description of a kind offered on fix: (every kind but finding, whose
# description is each stage's of its own findings), in the tree's stage files.
# A stage is named by its id; design and test are also plain words, so for
# them only the possessive counts.
_ids=""
for _m in "$REPO_ROOT"/config/stages/*.yaml; do
    _k="${_m##*/}"; _k="${_k%.yaml}"
    case "$_k" in design|test) _ids+="${_ids:+|}$_k's" ;; *) _ids+="${_ids:+|}$_k" ;; esac
done
_bad=""
for _m in "$REPO_ROOT"/config/stages/*.yaml; do
    declare -A _dv=(); zb_manifest_records_decl_v _dv "$_m"
    for _k in "${!_dv[@]}"; do
        [[ "$_k" =~ ^kind\.([a-z-]+)\.description$ && "${BASH_REMATCH[1]}" != finding ]] || continue
        _d=" ${_dv[$_k]} "
        [[ "$_d" =~ [^a-z-]($_ids)[^a-z-] ]] \
            && _bad+="${_m##*/} ${BASH_REMATCH[1]}; "
    done
    unset _dv
done
assert_eq "[#2853/RK3] no kind's description names a stage" "" "$_bad"

# ── NK1, NK2 (#2858) ─────────────────────────────────────────────────────────
_nk=""; zb_rec_new_v _nk "$TE" test finding TENKNK "it fails, cause unclear"
_m="$(zb_rec_message engine build "$_nk" "" "$TE" "$BU")"
assert_eq "[#2858/NK1] a not-mine naming two kinds of the run is kept, with both" "0|test change" "$(_take "$_nk: not-mine — the test or the code, cannot tell which
fix: test change" > "$T/nk.rc"; printf '%s|%s' "$(cat "$T/nk.rc")" "$(jq -r '.[0].note.fix // empty' <<< "$_ops")")"
assert_eq "[#2858/NK1] ...one naming a word that is not a run kind is refused" "1" "$(_take "$_nk: not-mine — elsewhere
fix: test issue-text")"
_CANT="if you cannot tell which, each it could be (such as change or test), and say so in your words, not on this line"
_a=""; zb_record_answer_form_v _a "change finding"
assert_contains "[#2858/NK2] the shared answer form: when it cannot tell which kind, each it could be" "$_a" "$_CANT"
assert_contains "[#2858/NK2] ...the lens prompt" "$(_rl_build_lens_prompt correctness "diff" RL "a shown record")" "$_CANT"
assert_contains "[#2858/NK2] ...issue-acceptance's prompt" \
    "$(source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null; _ia_prompt "the issue" "<none>" "" "<no diff>" pass "" 2>/dev/null)" "$_CANT"
_all="$_a$(_rl_build_lens_prompt correctness "diff" RL "a shown record")$(source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null; _ia_prompt "the issue" "<none>" "" "<no diff>" pass "" 2>/dev/null)"
_n3=""; zb_rec_new_v _n3 "$TE" test finding TENKN3 "it fails, cause unclear"
_m="$(zb_rec_message engine build "$_n3" "" "$TE" "$BU")"
for _w in "test, change" "test or change" "test, or change" "test and change"; do
    assert_eq "[NK3] a not-mine whose fix is \"$_w\" is kept, with both kinds" "0|test change" "$(_take "$_n3: not-mine — cannot tell which
fix: $_w" > "$T/nk.rc"; printf '%s|%s' "$(cat "$T/nk.rc")" "$(jq -r '.[0].note.fix // empty' <<< "$_ops")")"
    _take "BUNEW3: open — x
kind: finding
about: $_c
fix: $_w" > "$T/nk.rc"
    assert_eq "[NK3] a new finding whose fix is \"$_w\" is kept, with both kinds" "0|test change" \
        "$(cat "$T/nk.rc")|$(jq -r '[.[] | select(.op == "new")][0].fields.fix // .[0].rawf // empty' <<< "$_ops" 2>/dev/null)"
done
_take "BUNEW4: open — x
kind: finding
about: $_c
fix: change or test, I cannot tell which" > /dev/null
assert_contains "[NK3] a word that is not a kind is still refused, saying how a list is written" "$_probs" \
    "line 4: each word of a finding's fix is one of the run's kinds: change, design-part, requirement, test (a list: words, commas, \"or\" or \"and\" between); say why in your words"
assert_contains "[NK3] every prompt's fix: line says how a list is written" "$_a" "fix: <the kind that must change: "
assert_contains "[NK3] ...spaces, commas, \"or\" or \"and\" between" "$_a" 'not on this line; a list has spaces, commas, "or" or "and" between>'
assert_eq "[#2858/NK2] ...and no prompt says fix names one kind" "no" "$([[ "$_all" == *"the one kind"* ]] && echo yes || echo no)"

print_test_results
