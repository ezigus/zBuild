#!/usr/bin/env bash
# tests/unit/design-status-check-test.sh — design's check judges every
# requirement's status from three facts it quotes, and the stage derives the
# status the facts give (ADR-067, ADR-069, amended 2026-11-14, #2543).
#
# Why: on #1700 run 43617030653 DSPRB-2 was marked [code] though the old code
# already met it, and DSBUD-1 [no-code] though it needed no work: test-author
# lost all three rounds on them. The check asked about a status only for a
# [done] requirement (done_wrong); a wrong [code], [no-code] or [doc] went by.
#
# S1 [change] the check is told the three facts and the status each gives, and
#             answers a wrong status as a finding of its (check: status) with
#             the facts as its fields doc:, before:, work: (yes or no), the why
#             and ACCEPTED IF in its words, and a quote of the code; done_wrong
#             is gone (#2678: in the record form)
# S2 [change] it is told where the code from before the change is, with no
#             [done] requirement in the design
# S3 [change] [code] that the old code already does, with no work left → a
#             finding that says it is [done]
# S4 [change] [no-code] that the old code does not do → [code]
# S5 [change] [code] that is a document only → [doc]
# S6 [change] [no-code] the old code already does, with no work left → [done]
# S7 [change] [done] the old code does not do → [code]
# S8 [change] [code] with facts that give [no-code] (already, work left) → [no-code]
# S9 [change] facts that give the SPEC's own status make the answer unusable
# S10 [change] a fact that is not yes or no makes the answer unusable
# S11 [guard]  a quote that is not in the code: the finding is kept, marked unchecked
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design's check judges each requirement's status from three facts (#2543)"
setup_test_env "design-status-check"

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-status-check" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

_P_FILE="$TEST_TEMP_DIR/prompt.txt"
route_to_model() { printf '%s' "$2" > "$_P_FILE"; printf '%s' "$_REPLY"; return 0; }

# The repository as it is now, and the copy of it from before the change.
XR="$TEST_TEMP_DIR/repo"; BASE="$TEST_TEMP_DIR/base"
mkdir -p "$XR/scripts" "$XR/docs" "$BASE/scripts" "$BASE/docs"
printf 'mode_of() { stat -f %%Lp "$1" 2>/dev/null || stat -c %%a "$1"; }\n' > "$BASE/scripts/x.sh"
cp "$BASE/scripts/x.sh" "$XR/scripts/x.sh"
printf '# Guide\nThe probe runs once at load.\n' > "$XR/docs/guide.md"
printf '# Guide\n' > "$BASE/docs/guide.md"
export _DESIGN_BASE_DIR="$BASE"

_spec() {   # <dir> <with the done SPEC: yes|no> — design's records
    local r='DSMODE: proposed — the mode check returns a valid mode when the platform setting is wrong
type: spec
tag: code
requirements: RQSTAT-1
parts: When: the mode check runs with the platform setting wrong for the host
parts: Then: it returns a valid octal mode

DSMODE: proposed — the fork budget test still passes
type: spec
tag: no-code
requirements: RQSTAT-2'
    [[ "$2" == yes ]] && r+='

DSMODE: proposed — the mode check runs stat once
type: spec
tag: done
requirements: RQSTAT-1
evidence: scripts/x.sh | mode_of()
parts: When: the mode check runs on an existing file
parts: Then: exactly one stat runs'
    r+='

DSWIRE: proposed — none
type: wiring
files: none'
    zb_test_design "$1" "$r"
}
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req" '{"requirements":[{"id":"RQSTAT-1","text":"the mode check works with a wrong platform setting"},{"id":"RQSTAT-2","text":"the fork budget test still passes"}]}')"
QOLD='scripts/x.sh | mode_of() { stat -f %Lp "$1" 2>/dev/null || stat -c %a "$1"; }'
_ok() {   # every requirement holds, every SPEC ok, but <SPEC id>
    local l out='RQSTAT-1: holds — covered by DSMODE-1

RQSTAT-2: holds — covered by DSMODE-2'
    for l in DSMODE-1 DSMODE-2 DSMODE-3; do [[ "$l" == "$1" ]] || out+=$'\n\n'"$l: holds — it holds"; done
    printf '%s' "$out"
}
_status() {   # <SPEC id> <doc> <before> <work> <why> <quote>
    printf '%s\n\nDSCHCK: open — Title: status: %s — ACCEPTED IF: it has the status its facts give\ncheck: status\nabout: %s\ndoc: %s\nbefore: %s\nwork: %s\nquote: %s\n' \
        "$(_ok "$1")" "$5" "$1" "$2" "$3" "$4" "$6"
}
N=0
_run() {   # <reply> — the check on a fresh copy of the design; FX: its open status findings
    N=$((N + 1)); local d="$TEST_TEMP_DIR/d$N"; REC="$(_spec "$d" yes)"
    _REPLY="$1"; ZBUILD_REPO_ROOT="$XR" _design_validate "$REC" "$RF" "" "" "" T2
    FX="$(jq -r '[.records[] | select(.kind == "finding" and .fields.check == "validator:status" and .state == "open") | .text] | join("\n")' "$REC" 2>/dev/null)"
}

print_test_section "S1/S2: what the check is told"
_run "$(_ok none)"
_P="$(tr -s '[:space:]' ' ' < "$_P_FILE")"
assert_contains "[S1] the facts: is it a document" "$_P" "Is it a change to a document only? Then it is [doc]."
assert_contains "[S1] ...does the old code already behave so, a fallback included" "$_P" "does the code from before this change already behave as the SPEC says — by any route, a fallback included? If not, it is [code]."
assert_contains "[S1] ...is work still needed" "$_P" "is work still needed that changes no behaviour — a test, a config, a refactor? Then it is [no-code]; if none, it is [done]."
assert_contains "[S1] the facts are the finding's fields, yes or no" "$_P" "doc: <yes or no> before: <yes or no> work: <yes or no>"
if [[ "$_P" == *done_wrong* ]]; then assert_fail "[S1] done_wrong is gone" "the prompt still asks for done_wrong"
else assert_pass "[S1] done_wrong is gone"; fi
REC2="$(_spec "$TEST_TEMP_DIR/nodone" no)"
_REPLY=$'RQSTAT-1: holds — covered by DSMODE-1\n\nRQSTAT-2: holds — covered by DSMODE-2\n\nDSMODE-1: holds — it holds\n\nDSMODE-2: holds — it holds'
ZBUILD_REPO_ROOT="$XR" _design_validate "$REC2" "$RF" "" "" "" T2
assert_contains "[S2] told where the code from before the change is, with no [done] SPEC" \
    "$(tr -s '[:space:]' ' ' < "$_P_FILE")" "The code from before this change is a copy at $BASE"

print_test_section "S3–S8: the status the facts give"
_run "$(_status DSMODE-1 no yes no "its fallback already returns a valid mode" "$QOLD")"
assert_eq "[S3] [code] the old code already does: one finding" "1" "$(grep -c . <<< "$FX")"
assert_contains "[S3] ...the finding says it is [done]" "$FX" "it is [done], not [code]"
assert_contains "[S3] ...with what shows it" "$FX" "its fallback already returns a valid mode"
_run "$(_status DSMODE-2 no no yes "nothing counts stat calls yet" "$QOLD")"
assert_contains "[S4] [no-code] the old code does not do → [code]" "$FX" "it is [code], not [no-code]"
_run "$(_status DSMODE-1 yes no yes "it is the guide's sentence" "docs/guide.md | The probe runs once at load.")"
assert_contains "[S5] [code] that is a document only → [doc]" "$FX" "it is [doc], not [code]"
_run "$(_status DSMODE-2 no yes no "the budget test passes on the old code and nothing needs doing" "$QOLD")"
assert_contains "[S6] [no-code] already true, no work → [done]" "$FX" "it is [done], not [no-code]"
_run "$(_status DSMODE-3 no no yes "it runs stat twice when the first form fails" "$QOLD")"
assert_contains "[S7] [done] the old code does not do → [code]" "$FX" "it is [code], not [done]"
_run "$(_status DSMODE-1 no yes yes "it already behaves so; only a refactor is asked" "$QOLD")"
assert_contains "[S8] [code] already behaving so, work left → [no-code]" "$FX" "it is [no-code], not [code]"

print_test_section "S9–S11: answers that cannot be used"
_run "$(_status DSMODE-1 no no yes "it needs code" "$QOLD")"
assert_eq "[S9] facts that give the SPEC's own status: unusable" "unusable" "$_DESIGN_VAL_OUTCOME"
_run "$(_status DSMODE-1 no maybe no "unsure" "$QOLD")"
assert_eq "[S10] a fact that is not yes or no: unusable" "unusable" "$_DESIGN_VAL_OUTCOME"
_run "$(_status DSMODE-1 no yes no "it does" "scripts/x.sh | no such line here")"
# Decision: kept unchecked — a status quote is checked in the code now or before, by design's stage file.
assert_eq "[S11] a quote not in the code: the finding is kept, marked unchecked" "|DSMODE-1" \
    "$_DESIGN_VAL_OUTCOME|$(jq -r '[.records[] | select(.kind == "finding" and (.fields.unchecked // "") != "") | .fields.about] | join(" ")' "$REC" 2>/dev/null)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
