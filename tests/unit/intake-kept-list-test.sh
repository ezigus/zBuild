#!/usr/bin/env bash
# tests/unit/intake-kept-list-test.sh — intake keeps its list, with no model
# call, while the issue and intake's instructions are unchanged (#2477,
# ADR-069 §2 §2).
#
# Why: intake asked its model to read the issue on every run. On #1805 run
# 42127743259 it added a requirement to an issue nobody had changed, and design
# lost a try renaming a SPEC for it. Finished work should stay finished: the
# same issue under the same engine gives the same list, so it is not asked for.
#
# K1 [change] a second run on an unchanged issue makes no model call, keeps the
#             list as it was, says so, and leaves intake.requirements.kept
# K2 [guard]  a change to the issue's words makes the calls
# K3 [guard]  a change to intake's instructions makes the calls
# K4 [guard]  another engine makes the calls
# K5 [guard]  a list with no record of what it was written from makes the calls
# K7 [change] a kept list's result still carries the ids
#             the issue writes (#2678: they travel in intake's result)
# K9 [change] an old requirements.json is never read: intake's records are its
#             only last list
# K10 [change] a try that wrote its list and then failed (its check call)
#             carries no fingerprint, so the next run asks again, never keeping
#             a list no check saw (SRE lens, #2678)
# K8 [change] a try that fails (the issue could not be fetched) keeps what the
#             list was written from, so the next run on the unchanged issue
#             still keeps the list with no model call
# K11 [change] a list that holds only the numbering a fresh start kept is no
#             last list: nothing is reported as changed since the last run
# K6 [guard]  a comment on the issue is not read (no stage reads comments,
#             decided with the user 2026-12-06): a new one makes no call
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "intake keeps its list while nothing it reads changed (#2477)"
setup_test_env "intake-kept-list"
# shellcheck source=../../plugins/agent/intake/tests/intake-test-lib.sh
source "$REPO_ROOT/plugins/agent/intake/tests/intake-test-lib.sh"
set +e
# #2678: intake keeps its list as records; _LAST is an old requirements.json,
# which intake never reads (K9).
_REQ="$ARTIFACT_DIR/intake-output.json"; _LAST="$ARTIFACT_DIR/requirements.json"

route_to_model() {
    [[ "$2" == *"THE REPOSITORY —"* ]] && { zb_test_repo_holds "$2"; return 0; }   # audit E: the repository check finds every requirement still needed
    local n; n=$(( $(cat "$TEST_TEMP_DIR/calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/calls"
    if [[ "$2" == *"check the list of requirements"* ]]; then [[ -n "${CHECK_FAILS:-}" ]] && return 1; zb_test_intake_holds "$2"
    # A writer that finds its records already there has nothing to add.
    elif [[ "$2" == *"RQLINE-1: open"* ]]; then printf 'LOOP_COMPLETE\n'
    else printf 'RQLINE: open — Print each line once.\nsource: HYTEXT-1:2\n\nRQCODE: open — Keep the exit code.\nsource: HYTEXT-1:3\n'; fi
    return 0
}
_calls() { cat "$TEST_TEMP_DIR/calls" 2>/dev/null || echo 0; }
_kept_events() { /usr/bin/grep -c '"intake.requirements.kept"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
# The list is made by intake itself (#1799: data is made by its writer).
_intake() {
    rm -f "$TEST_TEMP_DIR/calls"
    unset ZBUILD_GOAL 2>/dev/null || true
    export ZBUILD_ISSUE="$_ZB_ID"
    _test_hydrate_run
    zb_test_intake_run "$STATE_FILE" >/dev/null 2>&1
    RES="$ARTIFACT_DIR/intake-output.json"; SUM="$(cat "$ARTIFACT_DIR/intake-summary.md" 2>/dev/null)"
}
# A fresh run: no list, and no texts of the issue hydrate kept (audit D2/D3).
_fresh() { rm -f "$_REQ" "$_LAST" "$ARTIFACT_DIR/intake-output.json" "$ARTIFACT_DIR/hydrate-output.json"; _RUNNER_ENGINE_SHA="engine-a"; _intake; }

_BODY=$'1. Print each line once.\n2. Keep the exit code.'
_set_gh_mock "Make the gate quieter" "$_BODY" 0

# ── K1 ───────────────────────────────────────────────────────────────────────
_fresh
assert_eq "[K1] setup: the first run writes the list with its two calls" "2" "$(_calls)"
# #2754: its records part; the verdict before it is the try's own.
_recpart() { jq -c '{by, next, records, answers}' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null; }
_first="$(_recpart)"
_ev0="$(_kept_events)"
_intake
assert_eq "[K1] a second run on the unchanged issue makes no model call" "0" "$(_calls)"
assert_eq "[K1] ...and keeps the records exactly as they were" "$_first" "$(_recpart)"
assert_eq "[K1] ...intake passes" "pass" "$(jq -r '.outcome' "$RES" 2>/dev/null)"
assert_contains "[K1] ...its summary says the list was kept because the issue is unchanged" "$SUM" "kept"
assert_eq "[K1] ...and nothing was added or removed" "0 0" \
    "$(jq -r '"\(.data.requirements_changed.added | length) \(.data.requirements_changed.removed | length)"' "$RES" 2>/dev/null)"
assert_eq "[K1] ...and intake.requirements.kept is emitted" "$(( _ev0 + 1 ))" "$(_kept_events)"

# ── K2 ───────────────────────────────────────────────────────────────────────
_fresh
_set_gh_mock "Make the gate quieter" "$_BODY"$'\n3. Exit 2 on a bad flag.' 0
_intake
assert_eq "[K2] a change to the issue's words makes both calls" "2" "$(_calls)"
_set_gh_mock "Make the gate quieter" "$_BODY" 0

# ── K3 ───────────────────────────────────────────────────────────────────────
_fresh
eval "$(declare -f _ireq_check_own | sed 's/Never change the list yourself/Never change the list/')"
_intake
assert_eq "[K3] a change to intake's instructions makes both calls" "2" "$(_calls)"
eval "$(declare -f _ireq_check_own | sed 's/Never change the list:/Never change the list yourself:/')"
_fresh
_k3_was="$_IREQ_JUDGED"; _IREQ_JUDGED="${_IREQ_JUDGED/literally/as written}"
_intake
assert_eq "[K3] ...as does a change to the rules its check judges the list by" "2" "$(_calls)"
_IREQ_JUDGED="$_k3_was"

# ── K4 ───────────────────────────────────────────────────────────────────────
_fresh
_RUNNER_ENGINE_SHA="engine-b"
_intake
assert_eq "[K4] another engine makes both calls" "2" "$(_calls)"

# ── K5 ───────────────────────────────────────────────────────────────────────
_fresh
# #2678: what the list was written from is in intake's result.
jq -c 'del(.data.input_fp)' "$ARTIFACT_DIR/intake-output.json" > "$TEST_TEMP_DIR/r.tmp" && mv "$TEST_TEMP_DIR/r.tmp" "$ARTIFACT_DIR/intake-output.json"
_intake
assert_eq "[K5] a list with no record of what it was written from makes both calls" "2" "$(_calls)"

# ── K6 ───────────────────────────────────────────────────────────────────────
_fresh
export MOCK_GH_COMMENTS='[{"authorAssociation":"OWNER","author":{"login":"someone"},"body":"Looks good."}]'
_intake
assert_eq "[K6] a new comment makes no call: no stage reads the issue's comments (decided 2026-12-06)" "0" "$(_calls)"
unset MOCK_GH_COMMENTS

# ── K7 ───────────────────────────────────────────────────────────────────────
_BODY7=$'1. Print each line once (as RQKEEP-1 of #1 asked).\n2. Keep the exit code.\n\n## Terms\n\n- gate: the check'
_set_gh_mock "Make the gate quieter" "$_BODY7" 0
_fresh
assert_eq "[K7] setup: the first run carries the issue's ids" "yes" "$(jq -r 'if (.data.issue_ids // []) == ["RQKEEP-1"] then "yes" else "no" end' "$RES" 2>/dev/null)"
_m1="$(jq -c '.data | {issue_ids}' "$RES" 2>/dev/null)"
_intake
assert_eq "[K7] a kept run (no model call) still carries them" "0|$_m1" "$(_calls)|$(jq -c '.data | {issue_ids}' "$RES" 2>/dev/null)"

# ── K8 ───────────────────────────────────────────────────────────────────────
_set_gh_mock "Make the gate quieter" "$_BODY7" 1
_intake
assert_eq "[K8] setup: the try fails" "yes" "$(jq -r 'if .outcome != "pass" then "yes" else "no" end' "$RES" 2>/dev/null)"
_set_gh_mock "Make the gate quieter" "$_BODY7" 0
_intake
assert_eq "[K8] the next run on the unchanged issue keeps the list, no model call" "0|pass" "$(_calls)|$(jq -r '.outcome' "$RES" 2>/dev/null)"

# ── K9 ───────────────────────────────────────────────────────────────────────
rm -f "$ARTIFACT_DIR/intake-output.json"
printf '%s\n' '{"requirements":[{"id":"RQSTAL-1","text":"an old list'"'"'s requirement"}]}' > "$_LAST"
_intake
assert_eq "[K9] an old requirements.json is never read: a fresh list, intake passes" "pass|RQLINE-1 RQCODE-1" \
    "$(jq -r '.outcome' "$RES" 2>/dev/null)|$(jq -r '[.records[] | select(.kind == "requirement") | .id] | join(" ")' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)"
rm -f "$_LAST"

# ── K10 ──────────────────────────────────────────────────────────────────────
_set_gh_mock "Make the gate quieter" "$_BODY" 0
_fresh
_set_gh_mock "Make the gate quieter" "$_BODY"$'\n3. Count the lines.' 0
CHECK_FAILS=1; _intake; unset CHECK_FAILS
assert_eq "[K10] setup: the writer's list was written, then the check call failed" "yes" "$(jq -r 'if .outcome != "pass" then "yes" else "no" end' "$RES" 2>/dev/null)"
assert_eq "[K10] ...so the failed try carries no fingerprint: its records hold a list no check saw" "null" "$(jq -r '.data.input_fp // null' "$RES" 2>/dev/null)"
_set_gh_mock "Make the gate quieter" "$_BODY" 0
_intake
assert_eq "[K10] the issue reverted: both calls are made, never the unchecked list kept" "2" "$(_calls)"

# ── K11 ──────────────────────────────────────────────────────────────────────
_fresh
zb_rec_keep_numbering "$ARTIFACT_DIR/intake-output.json"
_intake
assert_eq "[K11] setup: after a fresh start the list is written again, with its calls" "2" "$(_calls)"
assert_eq "[K11] ...and nothing is reported as changed since the last run" "null|no" \
    "$(jq -c '.data.requirements_changed // null' "$RES" 2>/dev/null)|$([[ "$SUM" == *"since the last run"* ]] && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
