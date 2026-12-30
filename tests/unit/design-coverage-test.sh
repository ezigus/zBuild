#!/usr/bin/env bash
# tests/unit/design-coverage-test.sh — design's second model call (its
# validator): do the SPECs cover what the ISSUE asked for? (#1683; #2369 moved
# it from the spec-coverage stage into design, ADR-021 §3; #2678: in the one
# record reply form, over design's records.)
#
# Design is the single reader of the issue, so a design that under-scopes it
# produces a contract everything downstream satisfies perfectly. Its standard is
# the issue, which design cannot re-author, so the only way to pass is to cover
# it.
#
#   SPEC-1 an uncovered requirement is a finding about it, one per requirement
#   SPEC-2 a covering design has nothing uncovered
#   SPEC-4 the prompt carries the requirements (intake's records) and the SPECs
#   I1     the prompt carries the issue's own words; with no issue it claims none
#   I2     an uncovered requirement's quote may be the issue's own words; a quote
#          in neither the requirement nor the issue cannot be used
#   SPEC-7 how-the-change-is-verified requirements are not gaps (#2176)
#   SPEC-8 a SPEC that demands less than its requirement does not cover it (#1849)
#   SPEC-9 an already-done SPEC covers its requirement (#2304, ADR-069 §7)
#   J1     several SPECs that name one requirement are judged together (#1801)
#   E1/E2  every gap in one answer, not capped (#2245)
#   #2032  a failed call is classified, even after an answer was printed
#   DC1    a failed check call sends stage.call_failed (ADR-068 §6)
#   #2366  an answer with no record is unusable
#   RA     an unusable answer is asked again once, told what was wrong (ADR-077
#          §6); a failed call is not
#   X1     the check also looks the other way: what the design commits to that
#          the issue does not ask for, or gets wrong (#2445)
#   X4     a [done] SPEC is shown with its evidence, and its tag is judged in the
#          code from before the change (#2445, #2543)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "design's coverage call: does the design cover the ISSUE? (#1683, #2369)"
setup_test_env "design-coverage"
export ZBUILD_RUN_ID="design-coverage" ZBUILD_STAGE_TRY=1

# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

assert_not_contains() {
    if grep -qF -- "$3" <<< "$2" 2>/dev/null; then assert_fail "$1" "output unexpectedly has: $3"; else assert_pass "$1"; fi
}

# Mocks AFTER the source: the plugin sources core/router/route.sh at file scope.
_P_FILE="$TEST_TEMP_DIR/prompt.txt"; _N="$TEST_TEMP_DIR/n"
route_to_model() {
    local n; n=$(( $(cat "$_N" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$_N"
    printf '%s' "$2" > "$_P_FILE"; printf '%s' "$2" > "$_P_FILE.$n"
    if (( n == 1 )) || [[ -z "${_REPLY2:-}" ]]; then printf '%s' "$_REPLY"; else printf '%s' "$_REPLY2"; fi
}
XR="$TEST_TEMP_DIR/xrepo"; mkdir -p "$XR/scripts"
printf 'line one\nline two\nrefuse_missing_config() { [[ -f "$1" ]] || return 2; }\nline four\n' > "$XR/scripts/cfg.sh"
export ZBUILD_REPO_ROOT="$XR" _DESIGN_BASE_DIR="$XR"

DESIGN='DSWORK: proposed — a --dry-run flag is accepted
type: spec
tag: code
requirements: RQSTEP-1
parts: When: the CLI is run with --dry-run
parts: Then: it changes nothing

DSWIRE: proposed — the CLI
type: wiring
files: scripts/cfg.sh'
DONE=$'\n\nDSCNFG: proposed — a missing config is refused\ntype: spec\ntag: done\nrequirements: RQSTEP-2\nevidence: scripts/cfg.sh | refuse_missing_config()\nparts: When: the config is missing\nparts: Then: it exits 2'
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req/artifacts" '{"requirements":[{"id":"RQSTEP-1","text":"add a --dry-run flag"},{"id":"RQSTEP-2","text":"refuse a missing config"},{"id":"RQSTEP-3","text":"B"},{"id":"RQSTEP-4","text":"C"}]}')"
_f() { printf '\n\nDSCOVR: open — %s — ACCEPTED IF: it is accepted\ncheck: %s\nabout: %s\nquote: %s' "$1" "$2" "$3" "$4"; }
OK=$'RQSTEP-1: holds — covered by DSWORK-1\n\nRQSTEP-2: holds — covered by DSCNFG-1\n\nRQSTEP-3: holds — covered by DSWORK-1\n\nRQSTEP-4: holds — covered by DSWORK-1\n\nDSWORK-1: holds — it holds\n\nDSCNFG-1: holds — it holds'
_cov() {   # [issue] — the validator on a fresh copy of the design; FX: its open findings
    : > "$_N"; REC="$(zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$DESIGN$DONE")"
    # The issue's words, as the run holds them: its text records, beside the requirements.
    [[ -n "${1:-}" ]] && zb_test_issue_texts "${RF%/*}" "$(jq -nc --arg b "$1" '{title: "Refuse a missing config", body: $b}')" > /dev/null
    # Its dispatch's blocks: the requirements in its inputs, its records beside (ADR-067 §2).
    zb_test_stage_index "$TEST_TEMP_DIR/ix.json" "intake_records=$RF"
    ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/ix.json" zb_test_dispatch_blocks design "$TEST_TEMP_DIR" hydrate intake
    ZBUILD_ARTIFACT_DIR="${REC%/*}" _design_validate "$REC" "$RF" "${1:-}" "" "" T2
    FX="$(jq -r '[.records[] | select(.kind == "finding" and .state == "open") | "\(.fields.about)|\(.fields.check)|\(.text)"] | join("\n")' "$REC" 2>/dev/null)"
}

# ── SPEC-2 / SPEC-4 ──────────────────────────────────────────────────────────
_REPLY="$OK"; _REPLY2=""
_cov
assert_eq "[SPEC-2] a covering design: nothing uncovered, and the call judged it" "|" "$FX|$_DESIGN_VAL_OUTCOME"
_P="$(cat "$_P_FILE")"
assert_contains "[SPEC-4] the prompt carries the requirements, in Records" "$_P" "- RQSTEP-2 (answer this): refuse a missing config"
assert_contains "[SPEC-4] ...and the SPECs" "$_P" "- DSWORK-1 (answer this): a --dry-run flag is accepted"
assert_not_contains "[I1] with no issue, the prompt claims none" "$_P" "THE ISSUE —"

# ── I1 / I2 ──────────────────────────────────────────────────────────────────
ISSUE=$'## Required behavior\n- **R2.** Refuse a missing config, even an unreadable one (a symlink counts).'
_cov "$ISSUE"
_P="$(cat "$_P_FILE")"
assert_contains "[I1] the prompt carries the issue's own words, its text under Records" "$_P" "- **R2.** Refuse a missing config, even an unreadable one (a symlink counts)."
assert_contains "[I1] ...and says that is the issue" "$_P" "THE ISSUE — its text records under Records, in the requester's own words."
_REPLY=$'RQSTEP-1: holds — covered by DSWORK-1\n\nRQSTEP-3: holds — covered by DSWORK-1\n\nRQSTEP-4: holds — covered by DSWORK-1\n\nDSWORK-1: holds — it holds\n\nDSCNFG-1: holds — it holds'"$(_f "no SPEC refuses an unreadable one" uncovered RQSTEP-2 "even an unreadable one (a symlink counts)")"
_cov "$ISSUE"
assert_eq "[I2] an uncovered quote in the issue's words is a finding" "|RQSTEP-2|validator:uncovered" "$_DESIGN_VAL_OUTCOME|$(cut -d'|' -f1,2 <<< "$FX")"
_REPLY="${_REPLY/even an unreadable one (a symlink counts)/words neither of them says}"
_cov "$ISSUE"
# Decision: kept unchecked — a quote in neither is not taken: the finding is kept, marked unchecked.
assert_eq "[I2] guard: a quote in neither the requirement nor the issue is not taken: kept, marked unchecked" "|RQSTEP-2" \
    "$_DESIGN_VAL_OUTCOME|$(jq -r '[.records[] | select(.kind == "finding" and .state == "open" and (.fields.unchecked // "") != "") | .fields.about] | join(" ")' "$REC" 2>/dev/null)"

# ── SPEC-1 ───────────────────────────────────────────────────────────────────
_REPLY=$'RQSTEP-1: holds — covered by DSWORK-1\n\nDSWORK-1: holds — it holds\n\nDSCNFG-1: holds — it holds'"$(_f "no SPEC refuses it" uncovered RQSTEP-2 "refuse a missing config")$(_f "nothing covers B" uncovered RQSTEP-3 "B")$(_f "nothing covers C" uncovered RQSTEP-4 "C")"
_cov
assert_eq "[SPEC-1] each uncovered requirement is one finding" "3" "$(grep -c 'validator:uncovered' <<< "$FX")"
assert_contains "[SPEC-1] the finding names the requirement and why" "$FX" "RQSTEP-2|validator:uncovered|no SPEC refuses it"

# ── SPEC-7 / SPEC-8 / SPEC-9 / J1 / E1 / E2: the prompt ──────────────────────
_PS="$(tr -s '[:space:]' ' ' < "$_P_FILE")"
assert_contains "[SPEC-7] a requirement about how the change is verified is not uncovered" "$_PS" \
    "A requirement about how the change is verified (the tests fail first, the suite is green) is not judged here, and is not uncovered"
assert_contains "[SPEC-8] a narrower SPEC leaves the requirement uncovered" "$_PS" "demands less than the requirement"
assert_contains "[SPEC-8] ...naming the ways a SPEC narrows" "$_PS" "a subset of the cases"
assert_contains "[SPEC-9] an already-done SPEC covers its requirement" "$_PS" "A done SPEC covers its requirement"
assert_contains "[J1] several SPECs may cover one requirement together" "$_PS" "Several SPECs may cover one requirement together"
assert_contains "[J1] ...judged together" "$_PS" "judge every SPEC that names it, together"
assert_contains "[E1] it asks for EVERY problem, not only the first" "$_PS" "Find EVERY problem, not only the first"
assert_contains "[E1] ...because only what is listed can be fixed (#2866: no claim about when)" "$_PS" "only what you list can be fixed"
assert_eq "[E2] the answer is not capped at three lines" "0" "$(grep -c 'at most three lines' <<< "$_PS" || true)"

# ── #2032: a failed call is classified ───────────────────────────────────────
route_to_model() { return 124; }
_cov
assert_eq "[#2032] rc=124 → timed_out" "timed_out" "$_DESIGN_VAL_OUTCOME"
route_to_model() { return 1; }
: > "$ZBUILD_EVENTS_JSONL"; _cov
assert_eq "[#2032] any other non-zero rc → unavailable" "unavailable" "$_DESIGN_VAL_OUTCOME"
assert_eq "[DC1] a failed check call sends the one event every stage's failed check sends (ADR-068 §6)" "unavailable" "$(jq -r 'select(.type == "stage.call_failed") | .data.disposition' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -n 1)"
route_to_model() { printf '%s' "$OK"; return 124; }
_cov
assert_eq "[#2032] an answer printed and then a timeout is still a timeout" "timed_out" "$_DESIGN_VAL_OUTCOME"

# ── #2366 / RA ───────────────────────────────────────────────────────────────
route_to_model() {
    local n; n=$(( $(cat "$_N" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$_N"
    printf '%s' "$2" > "$_P_FILE.$n"
    if (( n == 1 )); then printf 'I think it is mostly fine.\n'; else printf '%s' "$_REPLY2"; fi
}
_REPLY2="$OK"
_cov
assert_eq "[RA] asked twice" "2" "$(cat "$_N")"
assert_contains "[RA] the second ask says what was wrong" "$(cat "$_P_FILE.2" 2>/dev/null)" "line 1: not in the form"
assert_contains "[RA] ...and carries the first answer" "$(cat "$_P_FILE.2" 2>/dev/null)" "I think it is mostly fine."
assert_eq "[RA] the second answer is the judgement" "" "$_DESIGN_VAL_OUTCOME"
_REPLY2='still not sure'
_cov
assert_eq "[RA][#2366] asked twice, no more; still no answer: unusable" "2|unusable" "$(cat "$_N")|$_DESIGN_VAL_OUTCOME"
route_to_model() { local n; n=$(( $(cat "$_N" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$_N"; return 124; }
_cov
assert_eq "[RA] a failed call is not asked again" "1" "$(cat "$_N")"

# ── X1 / X4 ──────────────────────────────────────────────────────────────────
route_to_model() { printf '%s' "$2" > "$_P_FILE"; printf '%s' "$OK"; return 0; }
_cov
_P="$(tr -s '[:space:]' ' ' < "$_P_FILE")"
assert_contains "[X1] the check looks the other way too" "$_P" "not-asked — the line commits to something the issue does not ask for, or contradicts it"
assert_contains "[X4] a [done] SPEC is shown with its evidence" "$_P" "evidence: scripts/cfg.sh | refuse_missing_config()"
assert_contains "[X4] ...and its tag is judged in the code from before the change" "$_P" "The code from before this change is a copy at $XR"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
