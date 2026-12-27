#!/usr/bin/env bash
# plugins/agent/review-lens/tests/review-lens-whole-inputs-test.sh — a lens is
# shown its inputs whole (#2584 R3; ADR-069, amended 2026-11-22).
#
# Why: on #1764 run 44910536811 THE ISSUE and THE REQUIREMENTS were cut at
# 6,000 characters, so DSCLA-23 never reached any lens. Each record is drawn
# whole, under Records. Nothing is cut.
#
# W1 [change] an issue past 6,000 characters reaches the lens whole, its last
#             words included: its text record, under Records (ADR-067 §2)
# (W2–W7: the lens's own context sections and their files went with them; each
#  record is drawn by Records, which caps a group and shows the rest next time.)
# W8 [change] (#2615, ADR-012) the lens never reads the checkout the suite
#             runs from: it reads the test's own repository
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "plugin: review-lens — every input whole (#2584 R3)"
setup_test_env "plugin-review-lens-whole-inputs"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; mkdir -p "$ZBUILD_EVENTS_DIR"

# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
# #2615: git and grep calls are logged; the checkout must never be read.
# The lens reads the test's own repository (ZBUILD_REPO_ROOT), from inside it.
_HR="$(setup_git_temp_repo lens-own-repo)"; export ZBUILD_REPO_ROOT="$_HR"; cd "$_HR" || exit 1
_SPY_LOG="$TEST_TEMP_DIR/spy.log"; zb_test_repo_spy "$_SPY_LOG"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-lens-whole}" ZBUILD_STAGE_TRY=1

PROMPT_F="$TEST_TEMP_DIR/prompt.txt"
route_to_model() { zb_test_lens_check_answer "$2" && return 0; printf '%s' "$2" > "$PROMPT_F"; printf '%s' '{"score":9,"findings":[]}'; }

# _filler <n> <word> — about <n> characters of sentences, none repeating a marker.
_filler() { local o="" i=0; while (( ${#o} < $1 )); do o+="$2 sentence $i of the issue body. "; i=$(( i + 1 )); done; printf '%s' "$o"; }

# _setup <dir> <issue> — one run's earlier work, each made by its writer: the
# issue as intake hands it on, and the change.
_setup() {
    rm -rf "$1"; mkdir -p "$1/state/artifacts"
    zb_test_issue_output "$1/state/artifacts" "$2" >/dev/null
    printf 'diff --git a/a.sh b/a.sh\n+x=1\n' > "$1/state/artifacts/diff.patch"
    zb_test_change_record "$1/state/artifacts" > /dev/null
}
_run() {
    : > "$PROMPT_F"
    ( ZBUILD_ARTIFACT_DIR="$1/state/artifacts" zb_test_dispatch lens-correctness "$1/state" hydrate intake build   # its inputs and blocks
      _review_lens_run_inner correctness "" "$1/state/artifacts/diff.patch" "$1/state/artifacts/lens-correctness-output.json" "$1/state/artifacts" >/dev/null 2>&1 || true )
    P="$(cat "$PROMPT_F")"
}

print_test_section "W1: past the old cut, still whole"
D="$TEST_TEMP_DIR/w1"
_setup "$D" "$(_filler 7000 'ISSUEWORD')ISSUE-END-MARKER the very last words"
_run "$D"
assert_contains "[W1] the issue's last words are in the prompt, under Records" "$(awk '/^## Records$/{on=1;next} /^## /{on=0} on' <<< "$P")" "ISSUE-END-MARKER the very last words"

print_test_section "W8: the checkout is never read (#2615)"
assert_eq "[W8] no git or grep call ran in the checkout the suite runs from" "" "$(zb_test_repo_spy_hits "$_SPY_LOG" "$REPO_ROOT")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
