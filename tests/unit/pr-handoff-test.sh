#!/usr/bin/env bash
# tests/unit/pr-handoff-test.sh — in CI the run's pr stage hands delivery to a
# job of its own, which carries it out with a token minted for it (#2652;
# ADR-057, ADR-068 §3).
#
# Why: a GitHub App token lasts one hour, the run that builds a change lasts up
# to 345 minutes and opens its PR at the end, and a PR opened with the job's own
# token starts none of the required checks.
#
# HO1 [change] ZBUILD_PR_HANDOFF=1: pr records the delivery it would do (merge,
#              or open) and that it handed it off, and calls neither gh nor push
# HO2 [change] ZBUILD_PR_DELIVER=1 with a handed-off "open": pr opens the PR
# HO3 [change] ZBUILD_PR_DELIVER=1 with a handed-off "merge": pr runs the merge
#              (gh pr merge --auto)
# HO4 [change] ZBUILD_PR_DELIVER=1 with no hand-off recorded: pr refuses, and
#              says why
# HO5 [change] neither set: pr delivers as it always has
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "pr hands delivery off in CI, and a delivery run carries it out (#2652)"
setup_test_env "pr-handoff"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl" ZBUILD_RUN_ID="pr-handoff-$$"
mkdir -p "$ZBUILD_EVENTS_DIR"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../plugins/agent/pr-delivery/plugin.sh
source "$REPO_ROOT/plugins/agent/pr-delivery/plugin.sh"

# gh and git are outside programs: stand-ins on PATH that record each call.
BIN="$TEST_TEMP_DIR/bin"; LOG="$TEST_TEMP_DIR/calls.log"; mkdir -p "$BIN"
cat > "$BIN/gh" <<'MOCK'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$PR_HANDOFF_LOG"
[[ "${1:-} ${2:-}" == "pr create" ]] && { echo "https://github.com/mock/repo/pull/2652"; exit 0; }
[[ "${1:-} ${2:-}" == "pr view" ]] && { echo "https://github.com/mock/repo/pull/2652"; exit 0; }
exit 0
MOCK
cat > "$BIN/git" <<'MOCK'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$PR_HANDOFF_LOG"
case "${1:-}" in
    rev-parse) [[ "${2:-}" == "--abbrev-ref" ]] && echo "zbuild/issue-2652-ci" || echo "/tmp/mock" ;;
    rev-list) echo 1 ;;
    *) echo "" ;;
esac
exit 0
MOCK
chmod +x "$BIN/gh" "$BIN/git"
export PR_HANDOFF_LOG="$LOG"

_run() {   # <name> <policy> [env...] — one pr stage run; prints its result's outcome|reason|data
    local name="$1" policy="$2"; shift 2
    local d="$TEST_TEMP_DIR/run-$name"; mkdir -p "$d/artifacts"
    [[ -f "$d/pipeline-state.json" ]] || printf '{"issue":2652,"branch":"zbuild/issue-2652-ci"}\n' > "$d/pipeline-state.json"
    printf '{"inputs":{}}\n' > "$d/si.json"
    : > "$LOG"
    ( unset ZBUILD_STATE_FILE ZBUILD_PR_HANDOFF ZBUILD_PR_DELIVER
      export "$@" PATH="$BIN:$PATH" ZBUILD_STAGE_INPUTS="$d/si.json" ZBUILD_DRY_RUN=0 ZBUILD_STAGE_REQUIRES_MET=yes \
          ZBUILD_RUN_LOOPS_PASSED=yes ZBUILD_RUN_BRANCH=zbuild/issue-2652-ci
      _TPL_MERGE_POLICY="$policy" _pr_stage_run_inner "$d/pipeline-state.json" ) >/dev/null 2>&1
    jq -r '"\(.outcome)|\(.reason)|\(.data.handoff // "")"' "$d/artifacts/pr-result.json" 2>/dev/null
}
_calls() { grep -cE "^gh pr (create|merge)|^git push" "$LOG" || true; }

print_test_section "HO1: in CI pr hands delivery off and pushes nothing"
_r="$(_run h-open manual ZBUILD_PR_HANDOFF=1)"
assert_eq "[HO1] the hand-off passes, naming what it would do: open" "pass|open" "$(cut -d'|' -f1,3 <<< "$_r")"
assert_contains "[HO1] ...said in words" "$(cut -d'|' -f2 <<< "$_r")" "handed off"
assert_eq "[HO1] ...and it calls neither gh pr nor git push" "0" "$(_calls)"
_r="$(_run h-merge auto_unless_flagged ZBUILD_PR_HANDOFF=1)"
assert_eq "[HO1] a clean run under auto_unless_flagged hands off a merge" "pass|merge" "$(cut -d'|' -f1,3 <<< "$_r")"
assert_eq "[HO1] ...and calls neither gh pr nor git push" "0" "$(_calls)"

print_test_section "HO2–HO4: the delivery run carries out the hand-off"
_r="$(_run h-open manual ZBUILD_PR_DELIVER=1)"   # same folder: HO1's hand-off is the earlier result
assert_eq "[HO2] a handed-off open: the PR is opened" "pass" "${_r%%|*}"
assert_eq "[HO2] ...by gh pr create" "1" "$(grep -c '^gh pr create' "$LOG" || true)"
_r="$(_run h-merge manual ZBUILD_PR_DELIVER=1)"   # the hand-off said merge; the delivery run's own policy does not decide
assert_eq "[HO3] a handed-off merge: auto-merge is asked for" "1" "$(grep -c '^gh pr merge.*--auto' "$LOG" || true)"
_r="$(_run fresh manual ZBUILD_PR_DELIVER=1)"
assert_eq "[HO4] no hand-off recorded: the delivery run refuses" "fail" "${_r%%|*}"
assert_contains "[HO4] ...and says why" "$(cut -d'|' -f2 <<< "$_r")" "no hand-off"
assert_eq "[HO4] ...having called neither gh pr nor git push" "0" "$(_calls)"

print_test_section "HO5: a local run delivers as before"
_r="$(_run local manual)"
assert_eq "[HO5] no flag: pr opens the PR itself" "pass" "${_r%%|*}"
assert_eq "[HO5] ...by gh pr create" "1" "$(grep -c '^gh pr create' "$LOG" || true)"
assert_eq "[HO5] ...and records no hand-off" "" "$(cut -d'|' -f3 <<< "$_r")"

cleanup_test_env
print_test_results
