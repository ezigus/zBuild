#!/usr/bin/env bash
# Integration: #1831 — an `always_run:` stage runs on EVERY exit path.
#
# This is the assertion the attribute exists for. A mechanism that fires on four
# of five exit paths is #1878's defect wearing a new name ("the snapshot was
# never called"), so each path gets its own case and names itself on failure —
# a single parameterised assertion would report "one of five" and leave the
# operator to find which.
#
# Paths covered: rc=0, rc=1, a stage killed by SIGINT (rc=130 + the recorded
# abort word), SIGTERM to the runner, and a release hook that hangs past its
# own timeout_s.
# SPEC-7 (#2607): the end-of-run steps carry no stage's step number.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUNNER="$REPO_ROOT/core/pipeline/runner.sh"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "always_run dispatches on every exit path (#1831)"
setup_test_env "zb-always-run-exit"

PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_CYCLES_ENABLED=0
export ZBUILD_SCOPE_OVERRIDE=1
mkdir -p "$ZBUILD_EVENTS_DIR" "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"

OVERLAY_REPO="$(setup_git_temp_repo always-run-overlay)"
install_template_overlay "$OVERLAY_REPO" always-run-minimal

# The always-run plugin, bound by ROLE (not by directory — that coupling is
# what #1831 removes). It touches a marker so "did it run?" is a file test
# rather than an inference from an event that might not be emitted.
mock_plugin_factory "outcome"  "agent" 0 ""         >/dev/null
mock_plugin_factory "teardown" "tool"  0 "" >/dev/null

RELEASE_MARKER="$TEST_TEMP_DIR/release-ran"
RELEASE_ENTERED="$TEST_TEMP_DIR/release-entered"
_arm_release() {
    # Two markers, not one. ENTERED is written before the optional sleep,
    # RAN after it. With a single completion marker, "the watchdog killed a
    # hanging hook" and "the hook was never dispatched at all" are the same
    # observation — and SPEC-5 passed for that wrong reason during development,
    # before the dispatch worked at all.
    # $1 = optional `sleep N` injected between the two, for the watchdog case.
    cat > "$PLUGINS_ROOT/tool/teardown/plugin.sh" <<PLUG
teardown_run() {
    : > "${RELEASE_ENTERED}"
    ${1:-:}
    : > "${RELEASE_MARKER}"
    return 0
}
PLUG
}

# The stage announces that it is RUNNING (#2029). `pipeline-state.json` appears
# during startup, long before any stage is dispatched, so waiting on it and then
# sleeping a second is not "the stage has started" — it is a guess that happens to
# hold on an idle machine.
#
# On a loaded one it does not, and SPEC-4 then SIGTERMs a runner still setting up
# its worktree: no stage has run, no release hook is armed, no marker is written,
# and the assertion reports a missing file with no hint that the run never got
# that far. Observed directly — `wait` returned in 0s, the hook-entered marker was
# absent, and the runner's last line was "Working in the run's worktree".
#
# `runner-release-exit-paths-test.sh` already does this correctly with
# BUILD_STARTED; this is the same idea. The marker can only appear once the stage
# is genuinely executing, so load can only delay it, never fake it.
# #1850: the stage writes the v2 result its manifest (mock_plugin_factory's)
# promises — pass on rc 0, error/broken otherwise — so a run that should succeed
# is not failed for leaving no readable result.
_arm_outcome() {
    local _o=pass
    [[ "${2:-0}" -ne 0 ]] && _o=broken
    cat > "$PLUGINS_ROOT/agent/outcome/plugin.sh" <<PLUG
outcome_run() {
    : > "\${STAGE_STARTED:-/dev/null}"
    ${1:-:}
    $(mock_result_line outcome "$_o")
    return ${2:-0}
}
PLUG
}

# Each case gets its own state dir: a stale marker or state file from a prior
# case would make a later one pass for the wrong reason.
_run_case() {
    local name="$1" rc_want_set="$2"
    rm -f "$RELEASE_MARKER" "$RELEASE_ENTERED"
    export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state-$name"
    mkdir -p "$ZBUILD_STATE_DIR"
    set +e
    ( cd "$OVERLAY_REPO" && bash "$RUNNER" --template always-run-minimal \
        --goal "always-run $name" ) >"$TEST_TEMP_DIR/$name.out" 2>&1
    _CASE_RC=$?
    set -e
    [[ "$rc_want_set" == "skip" ]] || true
}

# ─── [SPEC-1][change] rc=0 — the ordinary success path ──────────────────────
print_test_section "[SPEC-1][change] release runs when the pipeline succeeds"
_arm_release; _arm_outcome "" 0
_run_case "rc0" skip
assert_file_exists "[SPEC-1] release ran on rc=0" "$RELEASE_MARKER"

# ─── [SPEC-2][change] rc=1 — a failed run still frees its resources ─────────
# The failing path is the one that matters most: a run that died is exactly the
# run holding process groups and locks nobody else will clean up.
print_test_section "[SPEC-2][change] release runs when a stage fails"
_arm_release; _arm_outcome "" 1
_run_case "rc1" skip
assert_file_exists "[SPEC-2] release ran on a non-zero stage rc" "$RELEASE_MARKER"

# ─── [SPEC-7][change] the end-of-run steps take no stage's row (#2607) ──────
# On #2533 run 45403848593 release and persist ran with the last stage's step
# number, so the status comment took them for that stage starting again: its
# row lost its end and how it ended, and read "→ running" on a finished run.
print_test_section "[SPEC-7][change] release carries no stage's number; the stage's row keeps its end"
_ev_main="$ZBUILD_EVENTS_JSONL"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/spec6.jsonl"
_arm_release; _arm_outcome "" 1
_run_case "spec6" skip
assert_eq "[SPEC-7] setup: the stage ran with a step number" "1" \
    "$(jq -r 'select(.type == "plugin.run.start" and .plugin == "outcome") | .seq // "none"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null)"
assert_eq "[SPEC-7] release's start carries no step number" "none" \
    "$(jq -r 'select(.type == "plugin.run.start" and .plugin == "teardown") | .seq // "none"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null)"
# shellcheck source=../../scripts/lib/run-status-render.sh
_rows6="$(bash -c 'source "$1/scripts/lib/run-status-render.sh"; rsc_rows_json "$2"' _ "$REPO_ROOT" "$ZBUILD_EVENTS_JSONL" 2>/dev/null)"
_rel6="$(jq -r 'select(.type == "plugin.run.start" and .plugin == "teardown") | .ts' "$ZBUILD_EVENTS_JSONL" 2>/dev/null)"
assert_eq "[SPEC-7] the status comment's row for the stage ends before release starts" "outcome ended before release" \
    "$(jq -r --arg r "$_rel6" '[.rows[] | select(.seq == "1")][0] | "\(.stage) \(if .ended_ts == null then "running" elif .ended_ts < $r then "ended before release" else "ended with release" end)"' <<< "$_rows6" 2>/dev/null)"
assert_eq "[SPEC-7] ...and says how it ended: the engine failed it (audit C4: failed, never its own fail)" "failed" \
    "$(jq -r '[.rows[] | select(.seq == "1")][0] | .verdict // "none"' <<< "$_rows6" 2>/dev/null)"
export ZBUILD_EVENTS_JSONL="$_ev_main"

# ─── [SPEC-3][change] the SIGINT path ─────────────────────────────────────
# #1850 (ADR-054 §4, ADR-021): the SIGINT path is the recorded abort word, not
# rc=130 — a bare 130 from a stage is just a failed stage now. So the stage
# does what a Ctrl-C does to the process group: the sentinel is armed (empty =
# sigint) and the child dies with 130. The run must end on the abort path —
# exit 1, status interrupted — or this case would only repeat SPEC-2.
print_test_section "[SPEC-3][change] release runs on the SIGINT path (abort word sigint)"
_arm_release
# shellcheck disable=SC2016  # expanded by the stage at run time, not here
_arm_outcome ': > "$ZBUILD_STATE_DIR/.abort.signal"' 130
_run_case "rc130" skip
assert_file_exists "[SPEC-3] release ran on the SIGINT path" "$RELEASE_MARKER"
assert_eq "[SPEC-3] the run took the abort path: exit 1 (not 130), status interrupted" \
    "1 interrupted" "$_CASE_RC $(jq -r '.status // "MISSING"' "$TEST_TEMP_DIR/state-rc130/pipeline-state.json" 2>/dev/null)"

# ─── [SPEC-4][change] SIGTERM delivered to the runner itself ───────────────
# Distinct from SPEC-3: there the stage returned a code, here the signal is
# delivered to the runner process while a stage is still executing. #1759's
# re-armed INT/TERM traps are what give this path somewhere to hang off.
print_test_section "[SPEC-4][change] release runs when the runner is SIGTERMed mid-stage"
_arm_release; _arm_outcome "sleep 30" 0
rm -f "$RELEASE_MARKER" "$RELEASE_ENTERED"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state-sigterm"
export STAGE_STARTED="$TEST_TEMP_DIR/stage-started-sigterm"
rm -f "$STAGE_STARTED"
mkdir -p "$ZBUILD_STATE_DIR"
( cd "$OVERLAY_REPO" && bash "$RUNNER" --template always-run-minimal \
    --goal "always-run sigterm" ) >"$TEST_TEMP_DIR/sigterm.out" 2>&1 &
_runner_pid=$!
# Wait for the run to actually reach the stage before signalling — signalling a
# runner still in startup would prove nothing about the exit path.
#
# #2029: this used to wait for `pipeline-state.json` and then sleep 1. That file
# is written during STARTUP, so the wait proved nothing and the sleep was the only
# real margin. Under load it was not enough and the signal landed mid-startup.
# STAGE_STARTED is written by the stage itself, so it cannot be reached early.
_waited=0
while [[ ! -f "$STAGE_STARTED" && $_waited -lt 300 ]]; do
    sleep 0.2; _waited=$(( _waited + 1 ))
done
if [[ ! -f "$STAGE_STARTED" ]]; then
    assert_fail "[SPEC-4] the stage started before the signal was sent" \
        "STAGE_STARTED never appeared in 60s — the run never reached a stage, so the exit path was never exercised"
fi
_spec4_t0=$(date +%s)
kill -TERM "$_runner_pid" 2>/dev/null || true
wait "$_runner_pid" 2>/dev/null || true
_spec4_wait_s=$(( $(date +%s) - _spec4_t0 ))
# The trap runs in the dying process; give it a moment to land the marker.
_waited=0
while [[ ! -f "$RELEASE_MARKER" && $_waited -lt 50 ]]; do
    sleep 0.2; _waited=$(( _waited + 1 ))
done

# #2029: say WHAT WAS SEEN, not merely that the file is absent.
#
# This assertion has failed intermittently on CI for as long as it has existed,
# and it could never be diagnosed because "file not found" is the same output
# whether the runner ignored the signal, died before its trap, ran teardown into
# a different path, or simply had not finished yet. Three separate mechanisms
# were proposed for it and all three were disproven.
#
# The sibling assertion in runner-release-exit-paths prints the marker it read,
# and that one line is what let #2046 identify its cause in minutes after days of
# guessing. This is that lesson applied here: the next occurrence explains itself
# instead of starting another hunt.
if [[ ! -f "$RELEASE_MARKER" ]]; then
    {
        printf '  DIAGNOSTIC [SPEC-4]: release marker absent after %ss of polling\n' "$(( _waited * 2 / 10 ))"
        printf '    wait on the runner returned after: %ss\n' "$_spec4_wait_s"
        printf '    runner pid %s still alive: %s\n' "$_runner_pid" \
            "$(kill -0 "$_runner_pid" 2>/dev/null && echo YES || echo no)"
        printf '    release hook ENTERED marker: %s\n' \
            "$([[ -f "$RELEASE_ENTERED" ]] && echo present || echo absent)"
        printf '    state dir: %s\n' \
            "$([[ -d "$ZBUILD_STATE_DIR" ]] && (cd "$ZBUILD_STATE_DIR" && printf '%s ' * 2>/dev/null) || echo '<missing>')"
        printf '    runner output (last 5 lines):\n'
        tail -5 "$TEST_TEMP_DIR/sigterm.out" 2>/dev/null | sed 's/^/      /' || printf '      <no output>\n'
    } >&2
fi
# RELEASE_ENTERED separates "the hook never started" from "it started and did not
# finish" — the single most useful split, and the one the bare check cannot make.
assert_file_exists "[SPEC-4] release ran after SIGTERM to the runner" "$RELEASE_MARKER"

# ─── [SPEC-5][guard] a hanging release cannot hang the exit ────────────────
# The stage declares timeout_s: 600, which the test fires once the hook has
# entered (ADR-012 §3). A hook that blocks past it must be killed and the exit
# must continue — otherwise Ctrl-C becomes a lockup, which is the exact class of
# bug an EXIT-trap dispatch exists to avoid. The hook marks its entry and, after
# 600s, its end: entered and not ended is "bounded"; a bound that is not reached
# leaves the run to the test's bounded wait, which gives up with 124 (#2510).
print_test_section "[SPEC-5][guard] a release hook that hangs is bounded by its timeout_s"
_arm_release "sleep 600"; _arm_outcome "" 0
rm -f "$RELEASE_MARKER" "$RELEASE_ENTERED"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state-hang"
mkdir -p "$ZBUILD_STATE_DIR"
_hang_rc=0
( cd "$OVERLAY_REPO" && zb_test_run_firing "$RELEASE_ENTERED" stage-release bash "$RUNNER" --template always-run-minimal \
    --goal "always-run hang" ) >"$TEST_TEMP_DIR/hang.out" 2>&1 || _hang_rc=$?
assert_eq "[SPEC-5] the run ends once the hook's bound is reached" "ended" "$([[ "$_hang_rc" -ne 124 ]] && echo ended || echo "rc=124: the bound never stopped the hook")"
# These two together are what make the case meaningful: the hook WAS entered
# (so the bound is what stopped it) and did NOT complete (so it was actually
# killed). Either alone is satisfied by a dispatch that never happened.
assert_file_exists "[SPEC-5] the hanging hook was actually dispatched" "$RELEASE_ENTERED"
assert_file_not_exists "[SPEC-5] the hanging hook was killed before completing" "$RELEASE_MARKER"

# ─── [#1801/SPEC-5]: persist always_run stage bounded by timeout_s: (not 120s) ─
# _runner_dispatch_always_run must use template_stage_time_limit (top-level
# timeout_s:) instead of ZBUILD_RELEASE_TIMEOUT / router.timeout_s.
# The fixture template sets persist.timeout_s: 600 (new code reads) and
# persist.router.timeout_s: 1200 (old code reads ZBUILD_RELEASE_TIMEOUT / router.timeout_s).
# The hook copies its armed bound (the timer's pid and seconds) before it
# blocks; the test then fires the bound, and the hook is killed before its end.
print_test_section "[#1801/SPEC-5] persist always_run watchdog uses timeout_s: not router.timeout_s"
mkdir -p "$PLUGINS_ROOT/tool/persist"
cat > "$PLUGINS_ROOT/tool/persist/manifest.yaml" <<'MF'
id: persist
name: Persist Stub Spec5
kind: tool
version: 0.0.1
hooks:
  run: persist_run
requires:
  core:
    - redaction
provides:
  role: persist
MF
_SPEC5P_ENTERED="$TEST_TEMP_DIR/spec5p-entered"
_SPEC5P_DONE="$TEST_TEMP_DIR/spec5p-done"
_SPEC5P_BOUND="$TEST_TEMP_DIR/spec5p-bound"
cat > "$PLUGINS_ROOT/tool/persist/plugin.sh" <<PLUG
persist_run() {
    local i
    for (( i = 0; i < 400; i++ )); do [[ -s "\$_ZB_TEST_TIMER_DIR/stage-persist.armed" ]] && break; sleep 0.05; done
    cat "\$_ZB_TEST_TIMER_DIR/stage-persist.armed" > "${_SPEC5P_BOUND}" 2>/dev/null
    : > "${_SPEC5P_ENTERED}"
    sleep 600
    : > "${_SPEC5P_DONE}"
    return 0
}
PLUG

_spec5p_repo="$(setup_git_temp_repo "always-run-spec5p")"
install_template_overlay "$_spec5p_repo" always-run-minimal
if [[ -d "$_spec5p_repo/.git/info" ]] && \
   ! grep -qxF '/.zbuild/' "$_spec5p_repo/.git/info/exclude" 2>/dev/null; then
    printf '/.zbuild/\n' >> "$_spec5p_repo/.git/info/exclude"
fi
# A whole new-shape template (the resolver uses one verbatim): the fixture,
# renamed, with persist added to always_run and its section appended.
awk '/^id: always-run-minimal$/ { print "id: always-run-spec5p"; next }
     { print } /^  - release$/ { print "  - persist" }' \
    "$REPO_ROOT/tests/fixtures/templates/always-run-minimal.yaml" \
    > "$_spec5p_repo/.zbuild/templates/always-run-spec5p.yaml"
cat >> "$_spec5p_repo/.zbuild/templates/always-run-spec5p.yaml" <<'YAML'

persist:
  timeout_s: 600
  router:
    timeout_s: 1200
  io:
    destinations: [file]
    tail_lines: 50
YAML
_arm_outcome "" 0
_arm_release
rm -f "$_SPEC5P_ENTERED" "$_SPEC5P_DONE"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state-spec5p"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/spec5p-events.jsonl"
mkdir -p "$ZBUILD_STATE_DIR"
( cd "$_spec5p_repo" && zb_test_run_firing "$_SPEC5P_ENTERED" stage-persist bash "$RUNNER" --template always-run-spec5p \
    --goal "spec5-persist" ) >"$TEST_TEMP_DIR/spec5p.out" 2>&1 || true
assert_file_exists "[#1801/SPEC-5] persist hook was entered (always_run persist stage dispatched)" "$_SPEC5P_ENTERED"
_spec5p_bound="$(cat "$_SPEC5P_BOUND" 2>/dev/null)"
assert_eq "[#1801/SPEC-5] persist is bounded by its timeout_s: 600, not router.timeout_s: 1200" "600" "${_spec5p_bound#* }"
assert_file_not_exists "[#1801/SPEC-5] persist hook killed before completing (its bound fired)" "$_SPEC5P_DONE"

# ─── [SPEC-6][guard] an unresolvable always-run role is LOUD ───────────────
# The code this replaces did `[[ -d "$_td_dir" ]] || return 0` — a missing
# plugin was a silent no-op. An always-run stage that cannot be resolved has not
# run, and the operator must be able to see that rather than infer it from a
# missing effect. Audit F25 (2026-12-15) removed the switch that let a run start
# anyway: the start-up check refuses the run and names the stage, before any
# stage runs.
print_test_section "[SPEC-6][guard] an unresolvable always-run stage refuses the run, by name"
_arm_outcome "" 0
rm -f "$RELEASE_MARKER"
rm -rf "$PLUGINS_ROOT/tool/teardown"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state-unresolved"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/unresolved.jsonl"
mkdir -p "$ZBUILD_STATE_DIR"
export STAGE_STARTED="$TEST_TEMP_DIR/unresolved-outcome-started"
set +e
( cd "$OVERLAY_REPO" && bash "$RUNNER" --template always-run-minimal \
    --goal "always-run unresolved" ) >"$TEST_TEMP_DIR/unresolved.out" 2>&1
_unres_rc=$?
set -e
assert_eq "[SPEC-6] an unresolvable always-run stage refuses the run (rc 1)" "1" "$_unres_rc"
assert_contains "[SPEC-6] ...and names the stage and why" "$(cat "$TEST_TEMP_DIR/unresolved.out")" \
    "stage release runs teardown, which is not a plugin"
assert_file_not_exists "[SPEC-6] ...before any stage runs" "$STAGE_STARTED"
unset STAGE_STARTED

# [#1801/SPEC-5] static: always-run-minimal.yaml carries timeout_s: at stage level
# template_stage_time_limits_load matches `timeout_s:` at stage-level indent
# (exactly 2 spaces from the stage name at column 0). It must NOT be under
# `router:` (4-space indent) — that is the old path this change removes.
#
# Old code: always-run-minimal.yaml might only have timeout_s inside router: → awk
#   finds nothing at 2-space indent → extracted value empty/wrong → FAILS ✓
# New code: timeout_s: 600 is present as a direct child of release: → PASSES ✓
print_test_section "[#1801/SPEC-5] static: always-run-minimal.yaml release.timeout_s at stage level"

_ARM_FIXTURE="$REPO_ROOT/tests/fixtures/templates/always-run-minimal.yaml"

# Extract stage-level timeout_s: for release: (exactly 2-space indent, not inside router:)
_arm_release_ts="$(awk '
    /^release:/{in_r=1;in_sub=0;next}
    in_r && /^[a-zA-Z]/{in_r=0}
    in_r && /^  [a-zA-Z]/ && !/^  timeout_s:/{
        if ($0 ~ /^  router:/) { in_sub=1 } else { in_sub=0 }
        next
    }
    in_r && !in_sub && /^  timeout_s:/{
        sub(/^[[:space:]]*timeout_s:[[:space:]]*/, ""); print; exit
    }
' "$_ARM_FIXTURE" 2>/dev/null || printf '')"

if [[ "$_arm_release_ts" == "600" ]]; then
    assert_pass "[#1801/SPEC-5] always-run-minimal.yaml: release.timeout_s is 600 at stage level (not under router:)"
else
    assert_fail "[#1801/SPEC-5] always-run-minimal.yaml: release.timeout_s must be 600 as direct stage child" \
        "got: '${_arm_release_ts:-<not found>}'; old code reads router.timeout_s; template_stage_time_limits_load needs 2-space indent"
fi

print_test_results
