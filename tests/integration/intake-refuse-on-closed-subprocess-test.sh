#!/usr/bin/env bash
# Tests: refuse-on-closed propagates rc=1 across a bash subprocess boundary
# (issue #456): hydrate's refusal since it reads the issue (audit D2/D3,
# decided with the user 2026-12-14); the SIGTERM case below is intake's. Lesson from #449 — assert artifacts AND event are
# emitted from a subprocess, not just the in-process call.
# #1837: also covers SPEC-1 (rc=1 on refuse), SPEC-2 (result file written
# on refusal), and SPEC-16 (SIGTERM mid-run writes a fail result). The close-out
# fixed the words: a closed issue is misconfigured (the operator chose it; nothing
# was down) and a signal is interrupted (retry), never broken (halt).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "refuse-on-closed — subprocess boundary (#456)"
setup_test_env "intake-refuse-subprocess"

# #1921 follow-up: reserved test identity — the QUOTED assignment form.
# These were real issue numbers used as run identity.
_ZB_ID="$(zb_test_issue)"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

STATE_DIR="$TEST_TEMP_DIR/state"
STATE_FILE="$STATE_DIR/pipeline-state.json"
mkdir -p "$STATE_DIR"
echo '{"schema_version":1,"run_id":"t","issue":"$_ZB_ID","stage_statuses":{}}' > "$STATE_FILE"

# Artifact dir for SPEC-2 result file checks
ARTIFACT_DIR="$TEST_TEMP_DIR/artifacts"
mkdir -p "$ARTIFACT_DIR"

# Mock `gh` via PATH shim — CLOSED/COMPLETED for state, repo slug for URL.
mock_binary "gh" '
case "${1:-} ${2:-}" in
    "issue view")
        if [[ "${4:-}" == "--json" && "${5:-}" == "state,stateReason" ]]; then
            payload="{\"state\":\"CLOSED\",\"stateReason\":\"COMPLETED\"}"
            if [[ "${6:-}" == "--jq" ]]; then
                printf "%s" "$payload" | jq -r "$7"
            else
                printf "%s" "$payload"
            fi
            exit 0
        fi
        # title+body shape — should NOT be invoked on refuse path
        printf "mock gh: title/body should not be fetched after refusal\n" >&2
        exit 99
        ;;
    "repo view")
        printf "%s\n" "acme/zbuild"
        exit 0
        ;;
    *)
        printf "mock gh: unexpected: %s\n" "$*" >&2
        exit 2
        ;;
esac
'

# Run hydrate_run from a forked bash subprocess, in a repository with no remote.
_HREPO="$(setup_git_temp_repo refuse-closed-repo)"
set +e
subprocess_err="$(
    ZBUILD_EVENTS_DIR="$ZBUILD_EVENTS_DIR" \
    ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_JSONL" \
    ZBUILD_EVENT_SCHEMA="$ZBUILD_EVENT_SCHEMA" \
    ZBUILD_ARTIFACT_DIR="$ARTIFACT_DIR" \
    ZBUILD_ISSUE="$_ZB_ID" \
    PATH="$TEST_TEMP_DIR/bin:$PATH" \
    bash -c "
        set -euo pipefail
        source '$REPO_ROOT/scripts/lib/helpers.sh'
        source '$REPO_ROOT/plugins/tool/hydrate/plugin.sh'
        cd '$_HREPO'
        ZBUILD_RESUME=0 hydrate_run 'hydrate' '$STATE_FILE'
    " 2>&1 >/dev/null
)"
subprocess_rc=$?
set -e

assert_eq "[#1837/SPEC-1] subprocess: refuse propagates rc=1" "1" "$subprocess_rc"
assert_contains "subprocess: stderr mentions CLOSED" "$subprocess_err" "CLOSED"
assert_contains "subprocess: stderr mentions the issue" "$subprocess_err" "#$_ZB_ID"

# No issue text kept on refusal
# #2754: the refusal's verdict is kept in hydrate's one output file; its records
# (the issue's texts) are not.
if [[ "$(jq -r '(.records // []) | length' "$ARTIFACT_DIR/hydrate-output.json" 2>/dev/null || echo 0)" != 0 ]]; then
    assert_fail "subprocess: no issue text kept on refusal"
else
    assert_pass "subprocess: no issue text kept on refusal"
fi

refused_count=$(grep -c '"hydrate.refused.issue_closed"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)
assert_gt "subprocess: hydrate.refused.issue_closed event in jsonl" "$refused_count" "0"

# ─── SPEC-2 [change]: the result written on the refusal path ─────────────────
assert_file_exists "[#1837/SPEC-2] hydrate-output.json written on refusal" \
    "$ARTIFACT_DIR/hydrate-output.json"
assert_eq "[#1837] a closed issue is misconfigured — nothing was down" "misconfigured" \
    "$(jq -r '.outcome // empty' "$ARTIFACT_DIR/hydrate-output.json" 2>/dev/null || true)"

# ─── SPEC-16 [change] / SPEC-2 [change]: SIGTERM mid-run ────────────────────
# Reading the detected platforms — mid-stage, before any result exists — is
# stubbed to announce itself and then wait on a child (#2367: the workspace-branch
# step this used to stub moved to the engine). The loop that reads it runs in
# intake's own shell, so the signal reaches intake's trap at once.
# `wait` returns as soon as a trapped signal arrives, where a foreground `sleep`
# would hold the trap until it finished (the old stub slept 10s every run). The
# parent kills only once the stub has announced — no fixed delay to race.
# Temporal ordering is structural: the artifact dir is empty before the
# subprocess starts and only the subprocess writes to it.
_s16_art_dir="$TEST_TEMP_DIR/sigterm-test"
_s16_state_dir="$TEST_TEMP_DIR/sigterm-state"
mkdir -p "$_s16_art_dir" "$_s16_state_dir"
_s16_state_file="$_s16_state_dir/pipeline-state.json"
_s16_ready="$TEST_TEMP_DIR/sigterm-ready"
echo '{"schema_version":1,"run_id":"sigterm","issue":"0","stage_statuses":{}}' \
    > "$_s16_state_file"

if [[ -f "$_s16_art_dir/intake-output.json" ]]; then
    assert_fail "[#1837/SPEC-16] artifact dir must be empty before SIGTERM test starts" \
        "pre-existing file found"
fi

set +e
bash -c "
    set -uo pipefail
    source '$REPO_ROOT/scripts/lib/helpers.sh'
    source '$REPO_ROOT/plugins/agent/intake/plugin.sh'
    jq() { if [[ \"\$*\" == *'.detected[]'* ]]; then sleep 30 >/dev/null 2>&1 & printf '%s' \$! > '$_s16_ready'; wait \$!; else command jq \"\$@\"; fi; }
    export ZBUILD_GOAL='sigterm test: verifying v2 signal handling'
    export ZBUILD_ARTIFACT_DIR='$_s16_art_dir'
    export ZBUILD_EVENTS_DIR='$ZBUILD_EVENTS_DIR'
    export ZBUILD_EVENTS_JSONL='$ZBUILD_EVENTS_JSONL'
    export ZBUILD_EVENT_SCHEMA='$ZBUILD_EVENT_SCHEMA'
    intake_run 'intake' '$_s16_state_file' &
    _subpid=\$!
    for _i in \$(seq 1 200); do [[ -s '$_s16_ready' ]] && break; sleep 0.05; done
    kill -TERM \"\$_subpid\" 2>/dev/null || true
    wait \"\$_subpid\" 2>/dev/null || true
    # The stub's sleep outlives the killed stage (it is reparented, so -P
    # would find nothing): kill it by the pid the stub recorded (review).
    kill \"\$(cat '$_s16_ready')\" 2>/dev/null || true
" 2>/dev/null
set -e

assert_file_exists "[#1837/SPEC-16] fixture: the stub was reached before the signal" "$_s16_ready"
assert_file_exists "[#1837/SPEC-2][#1837/SPEC-16] SIGTERM: intake-output.json written before exit" \
    "$_s16_art_dir/intake-output.json"
if [[ -f "$_s16_art_dir/intake-output.json" ]]; then
    assert_eq "[#1837/SPEC-16] SIGTERM: output version 1 (#2754)" "1" \
        "$(jq -r '.output // empty' "$_s16_art_dir/intake-output.json" 2>/dev/null || true)"
    assert_eq "[#1837/SPEC-16] SIGTERM: outcome=interrupted (retry), not broken (halt)" "interrupted" \
        "$(jq -r '.outcome // empty' "$_s16_art_dir/intake-output.json" 2>/dev/null || true)"
    assert_eq "[#1837/SPEC-16] SIGTERM: reason=signal_interrupt" "signal_interrupt" \
        "$(jq -r '.reason // empty' "$_s16_art_dir/intake-output.json" 2>/dev/null || true)"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
