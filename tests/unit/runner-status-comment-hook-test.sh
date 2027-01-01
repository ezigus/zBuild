#!/usr/bin/env bash
# Tests: the runner spawns and reaps the run-status comment sidecar (#2131,
# ADR-064). Spec pins on the trap placement (the trap is defined inside the
# runner's main function, so it is read as text), behaviour on the two
# top-level functions, and the harness kill switch that keeps every test —
# including the dogfood's nested suite — off GitHub.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "runner — status-comment sidecar spawn/reap (#2131)"
setup_test_env "runner-status-comment-hook"
# shellcheck source=../../tests/lib/engine-parts.sh
source "$REPO_ROOT/tests/lib/engine-parts.sh"
# runner.sh with main's steps read back in at their calls (#2743): main's code
# is read as it runs.
_RUNNER_MAIN_SRC="$TEST_TEMP_DIR/runner-main.sh"
zb_test_runner_main_src "$REPO_ROOT" > "$_RUNNER_MAIN_SRC"

RUNNER="$REPO_ROOT/core/pipeline/runner.sh"
# shellcheck source=../../core/pipeline/runner.sh
source "$RUNNER"

# ─── SPEC-1: the two functions exist at top level ───────────────────────────
assert_eq "[SPEC-1] _runner_status_comment_spawn is defined" "ok" \
    "$(declare -F _runner_status_comment_spawn >/dev/null 2>&1 && echo ok || echo missing)"
assert_eq "[SPEC-1] _runner_status_comment_reap is defined" "ok" \
    "$(declare -F _runner_status_comment_reap >/dev/null 2>&1 && echo ok || echo missing)"

# ─── SPEC-2: trap placement (text pins) ─────────────────────────────────────
# Normal path: the reap sits on the `_runner_ended` early return, AFTER
# pipeline.end and the always-run stages are on disk. Abnormal path: the reap
# is the LAST statement of the trap, after pipeline.aborted/pipeline.abort.
trap_body="$(awk '/^    _runner_abort_trap\(\) \{/{f=1} f{print} f && /^    \}$/{exit}' "$_RUNNER_MAIN_SRC")"
assert_contains "[SPEC-2] reap on the _runner_ended early return" \
    "$trap_body" 'if [[ "$_runner_ended" == "true" ]]; then _runner_status_comment_reap; return 0; fi'
last_stmt="$(printf '%s\n' "$trap_body" | grep -vE '^\s*(#|$)' | tail -2 | sed -n 1p | sed 's/^ *//')"
assert_eq "[SPEC-2] reap is the last statement of the abort trap" "_runner_status_comment_reap" "$last_stmt"
assert_contains "[SPEC-2] the signal walk exempts the sidecar pid" \
    "$(awk '/_w15h_collect_pgid\(\) \{/{f=1} f{print} f && /^            \}$/{exit}' "$_RUNNER_MAIN_SRC")" \
    '_RUNNER_STATUS_COMMENT_PID'
assert_contains "[SPEC-2] spawn is called after the events path is exported" \
    "$(awk '/_ZBUILD_EVENTS_PINNED" \]\]; then/{f=1} f{print} f && /_runner_status_comment_spawn/{exit}' "$_RUNNER_MAIN_SRC" | tail -1)" \
    '_runner_status_comment_spawn'

# ─── SPEC-3: the harness kill switch ────────────────────────────────────────
assert_contains "[SPEC-3] scripts/run-tests.sh pins ZBUILD_STATUS_COMMENT=0" \
    "$(grep -E '^export ZBUILD_STATUS_COMMENT=0' "$REPO_ROOT/scripts/run-tests.sh")" 'ZBUILD_STATUS_COMMENT=0'
assert_contains "[SPEC-3] the parity fixture pins ZBUILD_STATUS_COMMENT=0" \
    "$(grep -E '^export ZBUILD_STATUS_COMMENT=0' "$REPO_ROOT/tests/golden/parity/run-fixture.sh")" 'ZBUILD_STATUS_COMMENT=0'

# ─── SPEC-4: spawn gates ────────────────────────────────────────────────────
STATE="$TEST_TEMP_DIR/state"; mkdir -p "$STATE"
cat > "$TEST_TEMP_DIR/bin/gh" <<'MOCK'
#!/usr/bin/env bash
[[ "$1 $2" == "auth status" ]] && exit "${GH_AUTH_RC:-0}"
exit 0
MOCK
chmod +x "$TEST_TEMP_DIR/bin/gh"
REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO"; git -C "$REPO" init -q; git -C "$REPO" remote add origin https://github.com/testuser/testrepo.git
export ZBUILD_ISSUE=90000042 ZBUILD_RUN_ID=r-hook
unset NO_GITHUB
export ZBUILD_STATUS_COMMENT=1     # the harness pins 0 (SPEC-3); this section wants the gates themselves

_RUNNER_STATUS_COMMENT_PID=""
ZBUILD_STATUS_COMMENT=0 _runner_status_comment_spawn "$STATE" "$STATE/events.jsonl" "$REPO"
assert_eq "[SPEC-4] ZBUILD_STATUS_COMMENT=0 → nothing spawned" "" "$_RUNNER_STATUS_COMMENT_PID"
assert_file_not_exists "[SPEC-4] …and no trace on disk (the parity golden lists every state-dir file)" "$STATE/status-comment.log"

_RUNNER_STATUS_COMMENT_PID=""
GH_AUTH_RC=1 _runner_status_comment_spawn "$STATE" "$STATE/events.jsonl" "$REPO"
assert_eq "[SPEC-4] gh auth failure → nothing spawned" "" "$_RUNNER_STATUS_COMMENT_PID"

_RUNNER_STATUS_COMMENT_PID=""
NO_GITHUB=true _runner_status_comment_spawn "$STATE" "$STATE/events.jsonl" "$REPO"
assert_eq "[SPEC-4] NO_GITHUB=true → nothing spawned" "" "$_RUNNER_STATUS_COMMENT_PID"

_RUNNER_STATUS_COMMENT_PID=""
ZBUILD_ISSUE=0 _runner_status_comment_spawn "$STATE" "$STATE/events.jsonl" "$REPO"
assert_eq "[SPEC-4] goal run (issue 0) → nothing spawned" "" "$_RUNNER_STATUS_COMMENT_PID"

NOGH="$TEST_TEMP_DIR/nogh"; mkdir -p "$NOGH"; git -C "$NOGH" init -q; git -C "$NOGH" remote add origin git@gitlab.com:x/y.git
_RUNNER_STATUS_COMMENT_PID=""
_runner_status_comment_spawn "$STATE" "$STATE/events.jsonl" "$NOGH"
assert_eq "[SPEC-4] non-github origin → nothing spawned" "" "$_RUNNER_STATUS_COMMENT_PID"

# All gates open → a sidecar process exists and is reaped cleanly.
_RUNNER_STATUS_COMMENT_PID=""
_runner_status_comment_spawn "$STATE" "$STATE/events.jsonl" "$REPO"
if [[ -n "$_RUNNER_STATUS_COMMENT_PID" ]] && kill -0 "$_RUNNER_STATUS_COMMENT_PID" 2>/dev/null; then
    assert_pass "[SPEC-4] all gates open → sidecar spawned (pid $_RUNNER_STATUS_COMMENT_PID)"
else
    assert_fail "[SPEC-4] all gates open → sidecar spawned" "pid='$_RUNNER_STATUS_COMMENT_PID' log: $(cat "$STATE/status-comment.log" 2>/dev/null)"
fi
spawned="$_RUNNER_STATUS_COMMENT_PID"
export ZBUILD_STATUS_COMMENT_REAP_TIMEOUT=600
_runner_status_comment_reap; rc=$?
assert_eq "[SPEC-4] reap returns 0" "0" "$rc"
assert_eq "[SPEC-4] reap clears the pid" "" "$_RUNNER_STATUS_COMMENT_PID"
if kill -0 "$spawned" 2>/dev/null; then
    assert_fail "[SPEC-4] the sidecar is gone after the reap" "pid $spawned alive"; kill -KILL "$spawned" 2>/dev/null
else
    assert_pass "[SPEC-4] the sidecar is gone after the reap"
fi
_runner_status_comment_reap; rc=$?
assert_eq "[SPEC-4] a second reap is a no-op returning 0" "0" "$rc"

# ─── SPEC-5: reap is bounded — a child that ignores TERM is KILLed ─────────
# It marks itself once TERM is ignored: a TERM sent before that ends it at once.
bash -c 'trap "" TERM; : > "$1"; while :; do sleep 0.1; done' _ "$TEST_TEMP_DIR/stubborn-ready" &
_RUNNER_STATUS_COMMENT_PID=$!
stubborn=$_RUNNER_STATUS_COMMENT_PID
wait_for_file "$TEST_TEMP_DIR/stubborn-ready" || assert_fail "[SPEC-5] (fixture) the stubborn child set its trap" "no mark"
# The reap's limit (`reap`) is fired: the reap must then KILL and return.
export ZBUILD_STATUS_COMMENT_REAP_TIMEOUT=600
_r5() { : > "$TEST_TEMP_DIR/reap-started"; _runner_status_comment_reap; }
rc=0; zb_test_run_firing "$TEST_TEMP_DIR/reap-started" reap _r5 || rc=$?
assert_eq "[SPEC-5] reap of a TERM-ignoring child returns 0 once its limit runs out (not the test's bound 124, nor a missed fire 125)" "0" "$rc"
# The KILL lands when it lands: the child is waited for, with a limit, and its end read.
_c5=0; wait_for_exit "$stubborn" 200 || _c5=$?
assert_eq "[SPEC-5] the stubborn child was KILLed (137), not left running (124)" "137" "$_c5"

# ─── SPEC-6: the trap's rc is never the reap's ─────────────────────────────
# `set -e` is on inside the trap; every reap line must be `|| true`-safe.
reap_src="$(declare -f _runner_status_comment_reap)"
assert_eq "[SPEC-6] reap's last statement is return 0" "return 0" \
    "$(grep -vE '^\s*(#|\}|$)' <<< "$reap_src" | tail -1 | sed 's/^ *//;s/;$//')"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
