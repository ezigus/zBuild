#!/usr/bin/env bash
# tests/unit/design-stage-ids-test.sh — the design stage holds a new design to
# the ids of the last one that passed and to the issue's words, and tells its
# model how ids and [done] evidence are written (#2462, ADR-069 §3, §2).
#
# Why: design's checks can only keep an id stable if they are shown the last
# design that passed, and can only refuse an id the issue writes if they are
# shown the issue. The model must be told the rules it is held to, or every try
# fails on them.
#
# E2 [code] a SPEC id the issue's own text writes (intake records them in its
#           result) is unusable, the finding saying so
# E3 [code] design's prompt says what an id is (a code: the next number is
#           given), how a part is removed (with why), and that [done] evidence is
#           a file and an exact piece of its text — never a line number
# E4 [code] the coverage call is not told the requirements are numbered R-1, R-2
# E7 [code] (#2887) a part the reader left out is named in design's result notes
# E6        a finding another stage raised for design is owed an answer: a
#           reply that leaves it unanswered is asked again, naming it; one
#           answered stands, and is not owed again while the finding is the same
#           (ADR-068 §4; #2678: in the record form, the same for every stage)
# (E1, dropping an id with no REMOVED line, cannot happen: a part is removed
#  only by a move with its why, the record library's rule, ADR-077.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "the design stage holds ids to the last design and the issue (#2462)"
setup_test_env "design-stage-ids"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-stage-ids" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-054)
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

DOCS=$'DSDOCW: proposed — the docs say so\ntype: spec\ntag: no-code\nrequirements: RQDOCS-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
DRAFT="" REPLY2=""
route_to_model() {
    if [[ "$2" == *"You are checking whether a PLAN"* ]]; then
        printf '%s\n' "$2" > "$TEST_TEMP_DIR/judge-prompt"
        printf 'RQDOCS-1: holds — covered by DSDOCW-1\n\nDSDOCW-1: holds — it holds\n\nDSNOTE-1: holds — it holds\n'; return 0
    fi
    local n; n=$(( $(cat "$TEST_TEMP_DIR/dn" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$TEST_TEMP_DIR/dn"
    printf '%s\n' "$2" > "$TEST_TEMP_DIR/design-prompt.$n"
    if (( n > 1 )) && [[ -n "$REPLY2" ]]; then printf '%s\n' "$REPLY2"; else printf '%s\n' "$DRAFT"; fi
}
_run() {   # <issue text> — one design try in a fresh run
    local d="$TEST_TEMP_DIR/run"
    rm -rf "$d" "$TEST_TEMP_DIR"/design-prompt.* "$TEST_TEMP_DIR/judge-prompt" "$TEST_TEMP_DIR/dn"
    mkdir -p "$d/state/artifacts"
    git -C "$d" init -q >/dev/null 2>&1
    export ZBUILD_REPO_ROOT="$d"
    export ZBUILD_EVENTS_JSONL="$d/state/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    _F_ART="$d/state/artifacts"
    printf 'scope: all\n' > "$d/state/scope-manifest.md"
    local _l; _l="$(jq -nc --argjson i "${ISSUE_IDS:-[]}" '{requirements: [{id: "RQDOCS-1", text: "the docs say so"}], issue_ids: $i}')"
    zb_test_stage_index "$d/state/stage-inputs.json" "intake_records=$(zb_test_requirements "$_F_ART" "$_l")" "intake_result=$(zb_test_intake_result "$_F_ART" "$1" "$_l")"
    ${PRE_RUN:-:}
    ZBUILD_STAGE_INPUTS="$d/state/stage-inputs.json" _design_stage_run_inner "$d/state/scope-manifest.md" "$_F_ART" >/dev/null 2>&1
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$_F_ART/design-output.json" 2>/dev/null || echo MISSING)"
    FINDINGS="$(jq -r '.records[]? | select(.kind == "finding" and .state == "open") | .text' "$_F_ART/design-output.json" 2>/dev/null)"
}

# ── E2 ───────────────────────────────────────────────────────────────────────
DRAFT="${DOCS/DSDOCW:/DSNOTE:}"
ISSUE_IDS='["DSNOTE-1"]' _run "Write the docs. DSNOTE-1 in the tracker says how."
assert_eq "[E2] a SPEC id the issue writes: unusable" "unusable" "$OUTCOME"
assert_contains "[E2] ...the finding says so" "$FINDINGS" "DSNOTE-1 is an id the issue's own words write"

# ── E3 / E4 ──────────────────────────────────────────────────────────────────
DRAFT="$DOCS"; _run "Write the docs."
_p="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/design-prompt.1" 2>/dev/null)"
assert_contains "[E3] the prompt says what an id is" "$_p" "3 or 4 capital letters or digits"
assert_contains "[E3] ...how a part is removed, with why" "$_p" "removed"
assert_contains "[E3] ...that [done] evidence quotes the file's text" "$_p" "evidence: <a file by its path from the repository root> | <one line of it, copied as it is>"
_line=0; [[ "$_p" == *"a file and line"* || "$_p" == *"scripts/x.sh:42"* ]] && _line=1
assert_eq "[E3] ...and never offers a line number" "0" "$_line"
_j="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/judge-prompt" 2>/dev/null)"
assert_contains "[E4] the coverage call ran" "$_j" "You are checking whether a PLAN"
_num=0; [[ "$_j" == *"numbered R-1"* || "$_j" == *"(R-2:"* ]] && _num=1
assert_eq "[E4] ...and is not told the ids are R-1, R-2" "0" "$_num"

# ── E6 ───────────────────────────────────────────────────────────────────────
# test-author raises a finding about design's part, by its own writer.
_ta() { ( source "$REPO_ROOT/scripts/lib/record-file.sh"; _x=""; zb_rec_new_v _x "$_F_ART/test-author-output.json" test-author finding TADOCS "DSDOCW-1 cannot be tested" '{ "about": "DSDOCW-1", "fix": "design-part"}' > /dev/null ) ; }
# Records reach a stage only through the input index (audit B: F29).
_pre() { zb_test_design "$_F_ART" "$DOCS" > /dev/null; _ta
    zb_test_stage_index "$ZBUILD_REPO_ROOT/state/stage-inputs.json" "intake_records=$_F_ART/intake-output.json" \
        "intake_result=$_F_ART/intake-output.json" "test_author_records=$_F_ART/test-author-output.json"; }
PRE_RUN=_pre
DRAFT='LOOP_COMPLETE'; REPLY2='TADOCS-1: fixed — DSDOCW-1 now says what a test sees'
_run "Write the docs."
assert_contains "[E6] a finding raised for design and left unanswered is asked for, naming it" \
    "$(cat "$TEST_TEMP_DIR/design-prompt.2" 2>/dev/null)" "TADOCS-1 is owed an answer and has none"
assert_eq "[E6] ...the answer given then stands" "fixed" "$(jq -r '[.answers[]? | select(.id == "TADOCS-1")][0].state' "$_F_ART/design-output.json" 2>/dev/null)"
PRE_RUN=""

# ── E7 (#2887) ───────────────────────────────────────────────────────────────
REPLY2=""; DRAFT="$DOCS"$'\n\nDSBADF: proposed — a part with a field no part has\ntype: decision\nnokey: y'; _run "Write the docs."
assert_contains "[E7] a part left out for a line the reader cannot use is noted in design's result" \
    "$(jq -r '.data.notes // [] | join("\n")' "$_F_ART/design-output.json" 2>/dev/null)" "has no field nokey"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
