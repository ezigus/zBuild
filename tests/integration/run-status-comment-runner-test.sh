#!/usr/bin/env bash
# Tests: the run-status comment end to end through the REAL runner (#2131,
# ADR-064). A mock-stage `simple` run with a recording `gh`: exactly one POST,
# PATCHes after it, the final header names the outcome, rows newest-first,
# and — the acceptance line that matters — a GitHub that fails every call
# leaves the runner's exit status exactly where it was.
#
# Scaffolding (the mock roster for `simple`) is lifted from
# cycle-rate-limit-aborts-run-test.sh with a passing build.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "#2131: one live status comment per run, through the runner"
setup_test_env "run-status-comment-runner"

_ZB_REPO="$(zb_test_repo rsc-runner)"
_ZB_ISSUE="$(zb_test_issue)"
PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
STATE_DIR="$TEST_TEMP_DIR/state"
EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT"
export ZBUILD_STATE_DIR="$STATE_DIR"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$EVENTS_JSONL"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_CYCLES_ENABLED=1
export ZBUILD_CONTRACT_VALIDATOR=warn
mkdir -p "$STATE_DIR" "$TEST_TEMP_DIR/events"

# shellcheck source=../lib/run-status-comment-mock-roster.sh
source "$REPO_ROOT/tests/lib/run-status-comment-mock-roster.sh"

export HOME="$TEST_TEMP_DIR/home"
mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1

# ─── the recording gh ───────────────────────────────────────────────────────
GH_LOG="$TEST_TEMP_DIR/gh.log"; GH_BODIES="$TEST_TEMP_DIR/bodies"; mkdir -p "$GH_BODIES"
GH_MODE="$TEST_TEMP_DIR/gh.mode"; printf 'ok' > "$GH_MODE"
cat > "$TEST_TEMP_DIR/bin/gh" <<MOCK
#!/usr/bin/env bash
args="\$*"
case "\$args" in *body=@*) f="\${args##*body=@}"; f="\${f%% *}"; n="\$(ls "$GH_BODIES" | wc -l | tr -d ' ')"; cp "\$f" "$GH_BODIES/body-\$((n+1)).txt" ;; esac
printf '%s\n' "\$args" >> "$GH_LOG"
mode="\$(cat "$GH_MODE")"
case "\$args" in
  "auth status"*) exit 0 ;;
  api*)
      [[ "\$mode" == "fail500" ]] && { echo "HTTP 500: boom" >&2; exit 1; }
      case "\$args" in
        *--paginate*) echo '[]' ;;
        *"-X PATCH"*) echo '{}' ;;
        *issues/*/comments*) echo 4242 ;;
        *) echo '{}' ;;
      esac
      exit 0 ;;
esac
echo ""; exit 0
MOCK
chmod +x "$TEST_TEMP_DIR/bin/gh"
# The gate needs a github.com origin; zb_test_repo gave a local bare remote.
git -C "$_ZB_REPO" remote rename origin bare >/dev/null 2>&1
git -C "$_ZB_REPO" remote add origin https://github.com/testuser/testrepo.git

export ZBUILD_STATUS_COMMENT=1            # the harness pins 0; this test wants the real thing
export ZBUILD_STATUS_COMMENT_MIN_INTERVAL=0
export ZBUILD_STATUS_COMMENT_POLL=0.2
export ZBUILD_STATUS_COMMENT_REAP_TIMEOUT=10
export ZBUILD_STATUS_COMMENT_GH_TIMEOUT=5
export ZBUILD_NO_WORKTREE=1
unset NO_GITHUB

posts() { grep -c -E "^api repos/testuser/testrepo/issues/${_ZB_ISSUE}/comments" "$GH_LOG" 2>/dev/null || true; }
patches() { grep -c -- '-X PATCH' "$GH_LOG" 2>/dev/null || true; }
# Sort BASENAMES numerically: the temp path itself has dashes, so `sort -t-`
# on full paths keyed on the wrong field.
last_body() { local f; f="$(cd "$GH_BODIES" && ls body-*.txt 2>/dev/null | sort -t- -k2 -n | tail -1)"; [[ -n "$f" ]] && cat "$GH_BODIES/$f"; }
sidecars() { pgrep -f "run-status-comment.sh --events $EVENTS_JSONL" | wc -l | tr -d ' '; }

_reset() { : > "$EVENTS_JSONL"; : > "$GH_LOG"; rm -f "$GH_BODIES"/* "$STATE_DIR/status-comment.json" "$STATE_DIR/status-comment.log"; }
_run_pipeline() {
    _reset
    set +e
    ( cd "$_ZB_REPO" && bash "$REPO_ROOT/core/pipeline/runner.sh" \
        --issue "$_ZB_ISSUE" --template simple --no-resume \
        >"$TEST_TEMP_DIR/runner.stdout" 2>"$TEST_TEMP_DIR/runner.stderr" )
    _RUNNER_RC=$?
    set -e
}

# ─── SPEC-1: a healthy run — one POST, PATCHes, final header, order ────────
print_test_section "[SPEC-1] healthy run"
_run_pipeline
baseline_rc="$_RUNNER_RC"
assert_eq "[SPEC-1] exactly one POST for the run" "1" "$(posts)"
if [[ "$(patches)" -ge 1 ]]; then assert_pass "[SPEC-1] at least one PATCH ($(patches))"; else assert_fail "[SPEC-1] at least one PATCH" "none; log: $(cat "$STATE_DIR/status-comment.log" 2>/dev/null)"; fi
end_status="$(jq -r 'select(.type=="pipeline.end") | .data.status' "$EVENTS_JSONL" 2>/dev/null | sed -n 1p)"
assert_contains "[SPEC-1] the final body's header carries the run's end status ($end_status)" "$(last_body)" "**${end_status}**"
assert_contains "[SPEC-1] the body is marked with the run id" "$(last_body)" 'zbuild-run-status run_id='
first_row="$(last_body | grep -E '^\*\*' | sed -n 1p)"
last_started="$(jq -r 'select(.type=="plugin.run.start" and .seq != null) | .seq' "$EVENTS_JSONL" | tail -1)"
assert_contains "[SPEC-1] the first row is the LAST dispatched stage (newest first: seq $last_started)" "$first_row" "**${last_started} "
assert_file_exists "[SPEC-1] status-comment.json persisted in the state dir" "$STATE_DIR/status-comment.json"
assert_eq "[SPEC-1] the persisted id is the one GitHub returned" "4242" "$(jq -r .comment_id "$STATE_DIR/status-comment.json")"
assert_eq "[SPEC-1] no sidecar left behind" "0" "$(sidecars)"
assert_eq "[SPEC-1] the sidecar wrote nothing into events.jsonl" "0" "$(jq -c 'select(.type|test("status"))' "$EVENTS_JSONL" | wc -l | tr -d ' ')"
row_count="$(last_body | grep -c -E '^\*\*[0-9]')"
if [[ "$row_count" -ge 3 ]]; then assert_pass "[SPEC-1] several stage rows rendered ($row_count)"; else assert_fail "[SPEC-1] several stage rows rendered" "got $row_count: $(last_body)"; fi

# ─── SPEC-2: GitHub down → the runner's exit status is unchanged ───────────
print_test_section "[SPEC-2] GitHub failing every call"
printf 'fail500' > "$GH_MODE"
_run_pipeline
assert_eq "[SPEC-2] runner rc unchanged with gh failing every api call" "$baseline_rc" "$_RUNNER_RC"
assert_contains "[SPEC-2] the failures are logged" "$(cat "$STATE_DIR/status-comment.log")" '500'
assert_file_not_exists "[SPEC-2] no id persisted" "$STATE_DIR/status-comment.json"
assert_eq "[SPEC-2] the run still ended normally (pipeline.end present)" "1" "$(jq -c 'select(.type=="pipeline.end")' "$EVENTS_JSONL" | wc -l | tr -d ' ')"
printf 'ok' > "$GH_MODE"

# ─── SPEC-3: kill switch and non-github origin → no gh call at all ─────────
print_test_section "[SPEC-3] gates"
ZBUILD_STATUS_COMMENT=0 _run_pipeline
assert_eq "[SPEC-3] ZBUILD_STATUS_COMMENT=0 → no comment API call" "0" "$(( $(posts) + $(patches) ))"
assert_eq "[SPEC-3] …and the run's rc is unchanged" "$baseline_rc" "$_RUNNER_RC"
git -C "$_ZB_REPO" remote set-url origin git@gitlab.com:x/y.git
_run_pipeline
assert_eq "[SPEC-3] non-github origin → no comment API call" "0" "$(( $(posts) + $(patches) ))"
git -C "$_ZB_REPO" remote set-url origin https://github.com/testuser/testrepo.git

# ─── SPEC-4: TERM mid-run — the running row keeps its start; final says why ─
# The slow stage is hydrate, a LINEAR stage (intake runs in delivery_loop
# since audit D2/D3): the runner's own trap answers a
# TERM there with exit 1 + pipeline.aborted reason=sigterm (#1850, ADR-054 §4:
# the exit status was 143; the word is the record now). (A TERM during a CYCLE
# member is answered by _cycle_on_signal, which emits cycle.aborted and records
# the abort word sigterm for the next dispatch boundary.)
print_test_section "[SPEC-4] SIGTERM mid-run"
export ZBUILD_TEST_SLOW_MARK="$TEST_TEMP_DIR/slow.mark"; rm -f "$ZBUILD_TEST_SLOW_MARK"
_reset
( cd "$_ZB_REPO" && exec bash "$REPO_ROOT/core/pipeline/runner.sh" --issue "$_ZB_ISSUE" --template simple --no-resume \
    >"$TEST_TEMP_DIR/runner4.stdout" 2>"$TEST_TEMP_DIR/runner4.stderr" ) &
RUNNER_PID=$!
# ADR-012: the TERM waits for a marker, not a sleep — the slow hydrate has
# started, and the live comment already shows its running row.
_running_posted() { [[ "$(last_body)" == *"hydrate**"*"→ running"* ]]; }
if wait_for_event "$ZBUILD_TEST_SLOW_MARK" 'running' 600 0.1; then
    for (( _w = 0; _w < 300; _w++ )); do _running_posted && break; sleep 0.1; done
    _running_posted || assert_fail "[SPEC-4] the live comment showed the running hydrate before TERM" "no body did; log: $(tail -5 "$STATE_DIR/status-comment.log" 2>/dev/null)"
    kill -TERM "$RUNNER_PID" 2>/dev/null || true
    set +e; wait "$RUNNER_PID"; rc4=$?; set -e
    assert_eq "[SPEC-4] runner exits 1 on TERM (not 143)" "1" "$rc4"
    assert_eq "[SPEC-4] pipeline.aborted carries reason=sigterm" "sigterm" \
        "$(jq -r 'select(.type=="pipeline.aborted") | .data.reason // empty' "$EVENTS_JSONL" 2>/dev/null | sort -u | tr -d '\n')"
    hydrate_seq="$(jq -r 'select(.type=="plugin.run.start" and .stage=="hydrate") | .seq' "$EVENTS_JSONL" | tail -1)"
    assert_contains "[SPEC-4] the running hydrate row is in the final body" "$(last_body)" "**${hydrate_seq} hydrate**"
    assert_contains "[SPEC-4] …still marked running (it never ended)" "$(last_body | grep -F "**${hydrate_seq} hydrate**")" '→ running'
    # #2330: the header says why in words, naming the signal; not the code.
    assert_contains "[SPEC-4] the final header names the signal" "$(last_body)" 'told to stop (TERM signal)'
    assert_eq "[SPEC-4] no sidecar left behind after TERM" "0" "$(sidecars)"
else
    assert_fail "[SPEC-4] the slow hydrate started" "marker never appeared; stderr: $(tail -5 "$TEST_TEMP_DIR/runner4.stderr")"
    zb_test_kill_tree "$RUNNER_PID"   # the runner and what it started (its stage, the watchdog)
fi
unset ZBUILD_TEST_SLOW_MARK

[[ -n "${RSC_DEBUG_KEEP:-}" ]] && cp -R "$TEST_TEMP_DIR" "$RSC_DEBUG_KEEP" 2>/dev/null
cleanup_test_env
print_test_results
exit $((FAIL > 0))
