#!/usr/bin/env bash
# tests/integration/stop-run-on-fail-test.sh — a loop's template names the
# members whose failure ends the run (#2369, ADR-068 §3 amended).
#
# Why: build must not run on a design that failed its checks. And by the time a
# member fails here the engine has already re-run it as often as the template
# allows, each run handed the last one's failure (ADR-068 §8): another outer
# round would only repeat those tries. #1944 run 38883031887 spent 12 design
# calls over two rounds that way.
#
# R1 [change] a named member fails: the later members do not run, the loop
#             does not go round, and the run ends failed, naming the member
# R2 [guard]  the same member fails but is not named: the later members run
# R3 [guard]  the named member passes: the later members run
# R12 [change] (audit C2, ADR-077) a named member that judged its work fail
#             and left nothing open did not fail: the later members run
# R13 [change] ...one that judged pass with a finding still waiting on it failed,
#             and the run's end says it left work open (stage_open:<member>)
# R14 [guard] ...one that broke ends the run out of tries, as before
# R15 [change] audit C3: a member whose stage file says stops_run, with something
#             still waiting on it after its turn, ends the run person_needed:<member>
#             though the template does not name it in stop_run_on_fail
# R4 [change] a name that is not a member of the loop is refused at load
#             (review on PR #2393: a typo would silently do nothing)
# R9 [change] an inner loop the outer loop names, out of rounds on a round a
#             member ended for an earlier member (ends_round), does not end the
#             run: the outer loop goes round while it has rounds (#2543; #1700
#             run 43617030653 stopped with an outer round left on a finding
#             design could fix)
# R10 [guard] ...only when its LAST round ended so: an earlier round's
#             ends_round does not keep the run going
# R11 [change] ...and the outer round that follows can converge
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a loop's template names the members whose failure ends the run (ADR-068 §3)"
setup_test_env "stop-run-on-fail"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../scripts/lib/run-open-items.sh
source "$REPO_ROOT/scripts/lib/run-open-items.sh"

_write_tpl() {   # _write_tpl <file> <stop_run_on_fail line or empty>
    cat > "$1" <<EOF
id: stop-round
name: Stop round on fail
defaults:
  strategy: fanout

flow:
  - intake
  - outer_loop

outer_loop:
  type: cycle
  flow:
    - design
    - build_loop
  max_iterations: 2
  on_max: halt
$2

build_loop:
  type: cycle
  flow:
    - build
    - test
  max_iterations: 1
  on_max: continue

intake:
design:
build:
test:
EOF
}
TPL_NAMED="$TEST_TEMP_DIR/named.yaml";   _write_tpl "$TPL_NAMED" "  stop_run_on_fail: [design]"
TPL_PLAIN="$TEST_TEMP_DIR/plain.yaml";   _write_tpl "$TPL_PLAIN" ""

LOG="$TEST_TEMP_DIR/dispatch.log"
ART="$ZBUILD_STATE_DIR/artifacts"
# A loop ends by its records (audit C1): a stage that fails here keeps a
# finding open for the stage that can fix it; one that passes closes its own.
# review is a test stage with records (a role no real plugin takes).
zb_test_hold_stage review:RV:finding:reviewer
# Each stand-in answers what waits on it and makes what its stage makes, as
# its records would (D, #2738: a member nothing waits on is skipped). A design
# that fails still writes its parts, and its own finding waits on it.
_design_turn() {   # _design_turn <word>
    if [[ "$1" == pass ]]; then zb_test_turn "$ART" design make design-part
    else zb_test_turn "$ART" design open design-part make design-part; fi
}
# shellcheck disable=SC2329  # called by the orchestrator
cycle_dispatch_stage() {
    local stage="$1" iter="$2"
    printf '%s|iter=%s\n' "$stage" "$iter" >> "$LOG"
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_STATUS="complete"; _CYCLE_DISPATCH_REPORT="{}"
    [[ "$stage" == design && "${DESIGN_VERDICT:-${DESIGN:-pass}}" == fail ]] && _CYCLE_DISPATCH_VERDICT="fail"
    [[ "$stage" == design && -n "${DESIGN_BROKE:-}" ]] && _CYCLE_DISPATCH_VERDICT="error"
    case "$stage" in
        design) _design_turn "${DESIGN_HOLD:-${DESIGN:-pass}}" ;;
        build) zb_test_turn "$ART" build make change ;;
        test) zb_test_turn "$ART" test ;;
    esac
    return 0
}

_run() {   # _run <template>
    : > "$LOG"; : > "$ZBUILD_EVENTS_JSONL"
    local sf="$ZBUILD_STATE_DIR/pipeline-state.json"
    rm -f "$sf" "$sf.bak" "$sf.lock"
    rm -rf "$ART"
    # Intake's requirement, before the loop: design has work. Review's finding
    # meant for build: the review has a change to judge once build answers it.
    local _rq=""; zb_rec_new_v _rq "$ART/intake-records.json" intake requirement RQFLAG "the tool reads the flag once" > /dev/null
    zb_test_hold_loop "$ART" review change open
    jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$sf"
    _TPL_STAGES=(); _TPL_CYCLES=()
    load_template "$1" >/dev/null 2>&1 || { echo "load_template failed" >&2; return 99; }
    cycle_orchestrator_run outer_loop "$ZBUILD_STATE_DIR" "$sf" >/dev/null 2>&1
    RUN_RC=$?
}
_count() { grep -c "^$1|" "$LOG" || true; }

# ── R1 ───────────────────────────────────────────────────────────────────────
DESIGN=fail _run "$TPL_NAMED"
assert_eq "[R1] the loop does not go round: design runs once" "1" "$(_count design)"
assert_eq "[R1] build does not run on a design that failed" "0" "$(_count build)"
assert_eq "[R1] the run ends failed" "1" "$RUN_RC"
# Audit C2: it failed because what it found still waits on it — said so.
assert_eq "[R1] the reason names the member, and that it left work open" "stage_open:design" "${_CYCLE_LAST_TERMINATED_REASON:-}"
assert_contains "[R1] the stop is said, naming the member" \
    "$(grep 'cycle.run.stopped_on_fail' "$ZBUILD_EVENTS_JSONL" || true)" '"stage":"design"'
assert_contains "[R1] the run's ending says so in words" \
    "$(run_end_words "${_CYCLE_LAST_TERMINATED_REASON:-}" 0)" "design left work open"
DESIGN_BROKE=1 _run "$TPL_NAMED"
assert_eq "[R14] a named member that broke (its output could not be used) ends the run out of tries" "1|out_of_tries:design" "$RUN_RC|${_CYCLE_LAST_TERMINATED_REASON:-}"

# ── R12, R13 (audit C2) ──────────────────────────────────────────────────────
DESIGN_VERDICT=fail DESIGN_HOLD=pass _run "$TPL_NAMED"
assert_eq "[R12] design judged its work fail and left nothing open: build runs" "1" "$(_count build)"
assert_eq "[R12] ...and the run goes on" "0" "$RUN_RC"
DESIGN_VERDICT=pass DESIGN_HOLD=fail _run "$TPL_NAMED"
assert_eq "[R13] design judged pass with a finding still waiting on it: build does not run" "0" "$(_count build)"
assert_eq "[R13] ...the run ends failed, naming design and what it left open — not out of tries" "1|stage_open:design" "$RUN_RC|${_CYCLE_LAST_TERMINATED_REASON:-}"

# ── R2 ───────────────────────────────────────────────────────────────────────
DESIGN=fail _run "$TPL_PLAIN"
assert_eq "[R2] not named: build still runs" "2" "$(_count build)"

# ── R3 ───────────────────────────────────────────────────────────────────────
DESIGN=pass _run "$TPL_NAMED"
assert_eq "[R3] design passes: build runs" "1" "$(_count build)"

# ── R4 ───────────────────────────────────────────────────────────────────────
TPL_TYPO="$TEST_TEMP_DIR/typo.yaml"; _write_tpl "$TPL_TYPO" "  stop_run_on_fail: [desgin]"
_TPL_STAGES=(); _TPL_CYCLES=()
if load_template "$TPL_TYPO" >/dev/null 2>"$TEST_TEMP_DIR/typo.err"; then
    assert_fail "[R4] a name that is not a member is refused" "the template loaded"
else
    assert_pass "[R4] a name that is not a member is refused"
fi
assert_contains "[R4] ...and the error names it" "$(cat "$TEST_TEMP_DIR/typo.err")" "desgin"

# ── R5–R8: design inside the inner loop (simple.yaml's shape) ────────────────
# The inner loop is design, build, test; the review runs after it in the outer
# loop. A member the inner loop names ends the run, not only the round; an
# inner loop the outer loop names ends the run when it does not pass; only the
# review sends the change round again.
TPL_NESTED="$TEST_TEMP_DIR/nested.yaml"
cat > "$TPL_NESTED" <<'EOF'
id: nested-stop
name: Design inside the inner loop
defaults:
  strategy: fanout

flow:
  - intake
  - outer_loop

outer_loop:
  type: cycle
  flow:
    - build_loop
    - review
  stop_run_on_fail: [build_loop]
  max_iterations: 2
  on_max: halt

build_loop:
  type: cycle
  flow:
    - design
    - build
    - test
  stop_run_on_fail: [design]
  max_iterations: 3
  on_max: continue

intake:
design:
build:
test:
review:
EOF
# shellcheck disable=SC2329  # called by the orchestrator
cycle_dispatch_stage() {
    local stage="$1" iter="$2" n
    printf '%s|iter=%s\n' "$stage" "$iter" >> "$LOG"
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_STATUS="complete"; _CYCLE_DISPATCH_REPORT="{}"
    n="$(grep -c "^$stage|" "$LOG")"
    case "$stage" in
        design) [[ "${DESIGN:-pass}" == fail ]] && _CYCLE_DISPATCH_VERDICT="fail"
                # design answers what build left for it, as the real design does
                # (audit C2: a finding still waiting on it after its turn fails it).
                _design_turn "${DESIGN:-pass}" ;;
        test)   if [[ "${TEST:-pass}" == fail ]]; then _CYCLE_DISPATCH_VERDICT="fail"; zb_test_turn "$ART" test open change
                else zb_test_turn "$ART" test; fi ;;
        build)  local _bw; _bw="$(cut -d, -f"$n" <<< "${BUILD:-pass}")"
                case "$_bw" in
                    ends) _CYCLE_DISPATCH_VERDICT="fail"; _CYCLE_DISPATCH_REPORT='{"ends_round":true}'
                          zb_test_hold_loop "$ART" build design-part open ;;
                    fail) _CYCLE_DISPATCH_VERDICT="fail"; zb_test_hold_loop "$ART" build change open ;;
                    # build answers what is meant for it, as the real build does.
                    *)    zb_test_turn "$ART" build make change ;;
                esac ;;
        review) local _rw; _rw="$(cut -d, -f"$n" <<< "${REVIEW:-pass,pass}")"
                if [[ "$_rw" == fail ]]; then _CYCLE_DISPATCH_VERDICT="fail"; zb_test_turn "$ART" review open change
                else zb_test_turn "$ART" review; fi ;;
    esac
    return 0
}

DESIGN=fail _run "$TPL_NESTED"
assert_eq "[R5] design fails in the inner loop: it runs once" "1" "$(_count design)"
assert_eq "[R5] ...build does not run" "0" "$(_count build)"
assert_eq "[R5] ...the outer loop does not go round: no review" "0" "$(_count review)"
assert_eq "[R5] ...the run ends failed" "1" "$RUN_RC"
assert_contains "[R5] ...the reason names design" "${_CYCLE_LAST_TERMINATED_REASON:-}" "design"

TEST=fail _run "$TPL_NESTED"
assert_eq "[R6] tests fail every round: 3 rounds, not 6" "3" "$(_count test)"
# D (#2738, ADR-068 §1 amended): design runs when something waits on it, not
# every round — the tests' finding is for build.
assert_eq "[R6] ...design runs once: nothing after round 1 waits on it" "1" "$(_count design)"
assert_eq "[R6] ...no review on a change whose tests fail" "0" "$(_count review)"
assert_eq "[R6] ...the run ends failed" "1" "$RUN_RC"
assert_contains "[R6] ...the reason names the inner loop" "${_CYCLE_LAST_TERMINATED_REASON:-}" "build_loop"

REVIEW=fail,pass _run "$TPL_NESTED"
assert_eq "[R7] the review fails once: it sends the change round one more time" "2" "$(_count review)"
assert_eq "[R7] ...design does not run again: the review's finding is for build (D)" "1" "$(_count design)"
assert_eq "[R7] ...the run converges" "0" "$RUN_RC"

REVIEW=fail,fail _run "$TPL_NESTED"
assert_eq "[R8] the review fails twice: the run stops after the second" "2" "$(_count review)"
assert_eq "[R8] ...the run ends failed" "1" "$RUN_RC"

BUILD=ends,ends,ends,ends,ends,ends _run "$TPL_NESTED"
assert_eq "[R9] every round ended for an earlier member: the outer loop goes round" "6" "$(_count design)"
assert_eq "[R9] ...and stops at its own last round, failed" "1" "$RUN_RC"
assert_eq "[R9] the run is stopped only in the outer loop's last round" "2" \
    "$(jq -r 'select(.type=="cycle.run.stopped_on_fail") | (.payload.iter // .data.iter // .iter)' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tr '\n' ' ' | xargs)"

BUILD=ends,ends,fail _run "$TPL_NESTED"
assert_eq "[R10] the last round failed without ends_round: the run stops after one outer round" "3" "$(_count design)"
assert_eq "[R10] ...failed" "1" "$RUN_RC"
assert_contains "[R10] ...naming the inner loop" "${_CYCLE_LAST_TERMINATED_REASON:-}" "build_loop"

BUILD=ends,ends,ends,pass _run "$TPL_NESTED"
assert_eq "[R11] the next outer round runs design again" "4" "$(_count design)"
assert_eq "[R11] ...the review runs" "1" "$(_count review)"
assert_eq "[R11] ...and the run converges" "0" "$RUN_RC"

# ── R15 (audit C3) ───────────────────────────────────────────────────────────
# design's stage file says stops_run (a copy of the real one, so its records
# rules stand; ADR-078): what still waits on it after its turn stops the run,
# though the template does not name it in stop_run_on_fail.
zb_test_stages_root
sed 's|^records:$|&\
  stops_run: true|' "$REPO_ROOT/config/stages/design.yaml" > "$ZBUILD_STAGES_ROOT/design.yaml"
unset ZBUILD_RECORDS_MAKERS
DESIGN=fail _run "$TPL_PLAIN"
assert_eq "[R15] a stops_run member with a finding still waiting on it after its turn: build does not run" "0" "$(_count build)"
assert_eq "[R15] ...the run ends failed, naming what only the issue's author can fix" "1|person_needed:design" "$RUN_RC|${_CYCLE_LAST_TERMINATED_REASON:-}"
DESIGN=pass _run "$TPL_PLAIN"
assert_eq "[R15] (guard) nothing waits on it: the run goes on" "0|1" "$RUN_RC|$(_count build)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
