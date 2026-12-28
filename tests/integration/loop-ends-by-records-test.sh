#!/usr/bin/env bash
# tests/integration/loop-ends-by-records-test.sh — the engine ends a loop by
# the records, never by a verdict (audit C1, ADR-077; decided with the user
# 2026-12-12).
#
# Why: a loop ends when nothing open waits on a stage in it; out of rounds with
# something still waiting, the run fails, naming what waits. A verdict is never
# read: a stage that thinks something is wrong raises a finding. The loop has
# no exit condition of its own in the template. The runner runs for real and
# dispatches two plugins (ADR-012: our own dispatch is never replaced); what
# they write, they write with the records library, as build and test write it.
#
# LR1 [change] nothing open waits on a member after round 1: one round, done
# LR2 [change] test's finding for build is open after round 1 and closed in
#              round 2: two rounds, done
# LR3 [change] the finding stays open: every round runs, the loop ends out of
#              rounds, and the run fails naming the finding and the stage it
#              waits on
# LR4 [change] verdicts are not read: fail verdicts with nothing open waiting
#              end the loop done after one round
# LR5 [change] a records file that cannot be read is never taken as done: the
#              stage that wrote it is stopped, the loop does not end done, and
#              the run fails
# LR6 [change] a template that gives a loop its own exit condition (exit_when,
#              until, abort_when; plateau, divergence, velocity_plateau — audit
#              C8, never read) is refused, naming it
# LR7 [change] (audit C3) a finding still open at the run's end that waits on a
#              stage whose manifest says stops_run, which ran before the loop and
#              never runs again: the run ends person_needed:<that stage>
# LR8 [guard]  (review on C3) the same with on_max: halt: what waits on a stage
#              outside the loop never holds the loop, so the run still reaches
#              its end and says so
# LR10 [change] (S19 of D-2) a member whose last try is unusable (its tries
#              ran out) did not finish: the loop does not end converged, and the
#              run fails
# LR12 [change] the next round's input is what the records say and the
#              repository: a round that only adds to a log ends the loop as LR11
# LR13 [change] ...and a round that only commits to the repository does not:
#              the loop goes on
# LR14 [change] (#2888) a last round that changed nothing stops for no
#              progress, as any round does (ADR-021 §1 §4)
# LR15 [change] (#2888) a round in which a member broke is judged too: the same
#              input stops the loop (ADR-021 §4)
# LR18 [change] (#2888) a round 1 is judged too: an inner loop its outer round
#              runs again on the same input stops at its round 1 (ADR-021 §1 §4)
# LR16 [change] a member that broke and is not reached again does not keep
#              later rounds from being judged (#2888: nor the round it broke in)
# LR17 [change] an inner loop that ended unconverged finished: it broke only
#              when a member of its last round did (ADR-021 §3 §4)
# LR11 [change] a round in which no stage that ran made progress (ADR-021 §4)
#              would give the next round the same input: the loop stops there,
#              saying so, and the run fails
# LR9 [change] (audit C3 of D-2) a linear run (no loop dispatched: cycles off)
#              ends by the records too: a finding still open at its end fails
#              the run, naming it and the stage it waits on
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a loop ends by the records (audit C1, ADR-077)"
setup_test_env "loop-ends-by-records"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_CYCLES_ENABLED=1
LOG="$TEST_TEMP_DIR/dispatch.log"; export LOG

TPL="$TEST_TEMP_DIR/loop.yaml"
cat > "$TPL" <<'EOF'
id: loop-records
name: A loop ended by its records
extends: simple
defaults:
  strategy: fanout
flow:
  - ask
  - build_loop
build_loop:
  type: cycle
  flow:
    - build
    - test
  max_iterations: 3
  on_max: continue
build:
test:
ask:
EOF

# _lr_plugin <id> <PX> <kinds> <body> [records line] [manifest tail] — a plugin the runner dispatches.
# TEST_FAILS: the rounds in which test's finding for build stays open;
# BUILD_VERDICT / TEST_VERDICT: the verdicts they write, never read;
# TEST_DAMAGES: test leaves its records file unreadable.
_lr_plugin() {
    local d="$ZBUILD_PLUGINS_ROOT/agent/$1"; mkdir -p "$d"
    cat > "$d/manifest.yaml" <<EOF
id: $1
name: Loop test $1
kind: agent
version: 0.0.1
id_prefix: $2
records:
  creates: [$3]${5:+
  $5}
hooks:
  run: lr_$1_run
requires:
  core:
    - redaction
provides:
  output: 1
outputs:
  - id: $1_summary
    path: \${artifact_dir}/$1-summary.md
    type: $1-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: $1_result
    path: \${artifact_dir}/$1-output.json
    type: $1-output.json@1
    format: json
    required: true
    primary: true
  - id: $1_records
    path: \${artifact_dir}/$1-output.json
    type: stage-output.json@1
    format: json
    required: false
${6:-}
EOF
    zb_test_stage_of "$d/manifest.yaml"
    { printf 'lr_%s_run() {\n    local A; A="${ZBUILD_ARTIFACT_DIR:-$(dirname "$2")/artifacts}"; mkdir -p "$A"\n' "$1"
      printf '    source "%s/scripts/lib/stage-result.sh"; source "%s/scripts/lib/record-file.sh"; source "%s/tests/lib/record-fixtures.sh"\n' \
          "$REPO_ROOT" "$REPO_ROOT" "$REPO_ROOT"
      printf '%s\n    return 0\n}\n' "$4"; } > "$d/plugin.sh"
}
# A member runs only when something waits on it (D, #2738): ask, before the
# loop, writes the tests build works to (build states its status on them); build
# makes a change each round, which test checks.
# shellcheck disable=SC2016  # the plugins' code, expanded when they run
_lr_plugin ask AK test '    local _t; zb_rec_new_v _t "$A/ask-output.json" ask test AKFLAG "the flag prints its value" > /dev/null
    stage_result_write "$A/ask-output.json" pass "the stub ask"'
# shellcheck disable=SC2016
_LR_BUILD='    printf "build|\n" >> "$LOG"
    [[ -z "${BUILD_LOG:-}" ]] || printf "run\n" >> "$A/build.log"
    if [[ -n "${BUILD_COMMITS:-}" && -s "$A/build-output.json" ]]; then
        printf "x\n" >> "$ZBUILD_REPO_ROOT/flag.txt"; git -C "$ZBUILD_REPO_ROOT" add flag.txt; git -C "$ZBUILD_REPO_ROOT" commit -qm "build round"
    fi
    if [[ -n "${BUILD_ENDS:-}" && -s "$A/build-output.json" ]]; then stage_result_write "$A/build-output.json" pass "the stub build" '"'"'{"ends_round": true}'"'"'; return 0; fi
    if [[ -n "${BUILD_BREAKS:-}" && -s "$A/build-output.json" ]]; then stage_result_write "$A/build-output.json" timed_out "the stub build ran out of time"; return 1; fi
    if [[ -n "${BUILD_IDLE:-}" && -s "$A/build-output.json" ]]; then stage_result_write "$A/build-output.json" pass "the stub build"; return 0; fi
    [[ -s "$A/build-output.json" ]] || zb_rec_answer "$A/build-output.json" build \
        "$(zb_rec_message engine build AKFLAG-1 AKFLAG-1 "$A/ask-output.json")" AKFLAG-1 holds "built to it" "{}" "$A/ask-output.json" > /dev/null
    local _c; zb_rec_new_v _c "$A/build-output.json" build change BUWORK "the change to core/flag.sh" "{\"files\": [\"core/flag.sh\"]}" > /dev/null
    stage_result_write "$A/build-output.json" "${BUILD_VERDICT:-pass}" "the stub build"'
_lr_plugin build BU change "$_LR_BUILD" "answers: [test]"
# shellcheck disable=SC2016
_lr_plugin test TE finding '    local _id _o n; n=$(( $(grep -c "^test|" "$LOG" || true) + 1 ))
    printf "test|%s\n" "$n" >> "$LOG"
    for _id in $(jq -r ".records[] | select(.kind == \"change\") | .id" "$A/build-output.json"); do
        zb_rec_answer "$A/test-output.json" test "$(zb_rec_message engine test "$_id" "$_id" "$A/build-output.json")" \
            "$_id" holds "checked" "{}" "$A/build-output.json" > /dev/null
    done
    _o="$(jq -r "[.records[]? | select(.kind == \"finding\" and .state == \"open\") | .id][0] // \"\"" "$A/test-output.json" 2>/dev/null)"
    if (( n <= ${TEST_FAILS:-0} )); then
        [[ -n "$_o" ]] || zb_rec_new_v _o "$A/test-output.json" test finding TEFAIL "the flag test fails" \
            "$(jq -cn --arg i "$(jq -r ".records[0].id" "$A/build-output.json")" --arg f "${TEST_FIX:-change}" "{about: \$i, fix: \$f}")" > /dev/null
    elif [[ -n "$_o" ]]; then
        zb_rec_move "$A/test-output.json" test "$_o" closed
    fi
    # TEST_BREAKS: it opens its finding, then runs out of time.
    if [[ -n "${TEST_BREAKS:-}" ]]; then stage_result_write "$A/test-output.json" timed_out "the stub test ran out of time"; return 1; fi
    stage_result_write "$A/test-output.json" "${TEST_VERDICT:-pass}" "the stub test"
    [[ -z "${TEST_DAMAGES:-}" ]] || printf "{not json" > "$A/test-output.json"' "answers: [change]"

_ZB_ID="$(zb_test_issue)"
REPO="$(setup_git_temp_repo loop-records-repo)"
mkdir -p "$REPO/.zbuild/templates"; printf '/.zbuild/\n' >> "$REPO/.git/info/exclude"
cp "$TPL" "$REPO/.zbuild/templates/loop-records.yaml"

_run() {   # a real run: the loop's end in _OUTCOME, the run's in _END
    : > "$LOG"; rm -rf "$ZBUILD_STATE_DIR" "$ZBUILD_EVENTS_DIR"; mkdir -p "$ZBUILD_STATE_DIR" "$ZBUILD_EVENTS_DIR"
    ( cd "$REPO" && bash "$REPO_ROOT/core/pipeline/runner.sh" --issue "$_ZB_ID" --template loop-records --no-resume ) \
        > "$TEST_TEMP_DIR/run.out" 2>&1
    _OUTCOME="$(jq -r 'select(.type == "cycle.complete" and .data.cycle_id == "build_loop") | .data.reason' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
    _ITERS="$(jq -r 'select(.type == "cycle.complete" and .data.cycle_id == "build_loop") | .data.iter' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
    _END="$(jq -r 'select(.type == "pipeline.end") | "\(.data.status)|\(.data.reason // "")"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
}
_rounds() { grep -c '^test|' "$LOG" || true; }

print_test_section "LR11: a round that changes nothing ends the loop"
BUILD_IDLE=1 TEST_FAILS=9 _run
assert_eq "[LR11] build changed nothing in round 2: the loop stops there" "2|no_progress" "$(grep -c '^build|' "$LOG" || true)|$_OUTCOME"
assert_eq "[LR11] ...and the run fails" "failed" "${_END%%|*}"
assert_contains "[LR11] ...saying why" "$(cat "$TEST_TEMP_DIR/run.out")" "no progress: same input, same result"

print_test_section "LR12/LR13: the next round's input is the records and the repository"
_lr_plugin build BU change "$_LR_BUILD" "answers: [test]" '  - id: build_log
    path: ${artifact_dir}/build.log
    type: build-log.txt@1
    format: text
    required: false'
BUILD_IDLE=1 BUILD_LOG=1 TEST_FAILS=9 _run
assert_eq "[LR12] build only adds to its log in round 2: the loop stops there" "2|no_progress" "$_ITERS|$_OUTCOME"
_lr_plugin build BU change "$_LR_BUILD" "answers: [test]" 'capabilities:
  writes_repository: true
  produces_commits: true'
BUILD_IDLE=1 BUILD_COMMITS=1 TEST_FAILS=9 _run
assert_eq "[LR13] build only commits in each round: the loop goes on, out of rounds" "3|max_iterations" "$_ITERS|$_OUTCOME"
_lr_plugin build BU change "$_LR_BUILD" "answers: [test]"

print_test_section "LR14/LR15: every round is judged (#2888)"
sed 's/^  max_iterations: 3$/  max_iterations: 2/' "$TPL" > "$REPO/.zbuild/templates/loop-records.yaml"
BUILD_IDLE=1 TEST_FAILS=9 _run
assert_eq "[LR14] the last round changed nothing: the loop stops for no progress" "2|no_progress" "$_ITERS|$_OUTCOME"
awk '{ print } /^build:$/ { print "  blocking: false" }' "$TPL" > "$REPO/.zbuild/templates/loop-records.yaml"
BUILD_BREAKS=1 TEST_FAILS=9 _run
assert_eq "[LR15] a member that need not pass broke, and the round left the same input: the loop stops" "2|no_progress" "$_ITERS|$_OUTCOME"
sed 's/^  max_iterations: 3$/  max_iterations: 4/' "$TPL" > "$REPO/.zbuild/templates/loop-records.yaml"
BUILD_ENDS=1 TEST_BREAKS=1 TEST_FAILS=9 _run
assert_eq "[LR16] test broke in round 1 and no later round reaches it: round 2, the same input, stops the loop (#2888)" "2|no_progress" "$_ITERS|$_OUTCOME"
awk '/^flow:$/ { print; print "  - ask"; print "  - outer_loop"; skip = 1; next }
     skip && /^  - / { next } { skip = 0; print }
     END { print "outer_loop:"; print "  type: cycle"; print "  flow:"; print "    - build_loop"; print "  max_iterations: 4"; print "  on_max: continue" }' "$TPL" > "$REPO/.zbuild/templates/loop-records.yaml"
BUILD_IDLE=1 TEST_FAILS=99 _run
assert_eq "[LR17] an inner loop that stops with no progress finished: the outer round is judged, and the outer loop stops too" "no_progress" \
    "$(jq -r 'select(.type == "cycle.complete" and .data.cycle_id == "outer_loop") | .data.reason' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
assert_eq "[LR18] the outer round runs the inner loop again on the same input: it stops at its round 1" "1|no_progress" \
    "$(jq -r 'select(.type == "cycle.complete" and .data.cycle_id == "build_loop") | "\(.data.iter)|\(.data.reason)"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
cp "$TPL" "$REPO/.zbuild/templates/loop-records.yaml"

print_test_section "LR1: nothing waits after round 1"
TEST_FAILS=0 _run
assert_eq "[LR1] one round, done" "1|converged" "$(_rounds)|$_OUTCOME"
assert_eq "[LR1] ...and the run succeeds" "success" "${_END%%|*}"

print_test_section "LR2: test's finding is closed in round 2"
TEST_FAILS=1 _run
assert_eq "[LR2] two rounds, done" "2|converged" "$(_rounds)|$_OUTCOME"

print_test_section "LR3: the finding stays open"
TEST_FAILS=9 _run
assert_eq "[LR3] every round runs and the loop ends out of rounds" "3|max_iterations" "$(_rounds)|$_OUTCOME"
assert_contains "[LR3] ...and the run fails naming the finding and the stage it waits on" "$_END" "TEFAIL-1 waits on build"

print_test_section "LR4: verdicts are not read"
TEST_FAILS=0 TEST_VERDICT=fail BUILD_VERDICT=fail _run
assert_eq "[LR4] fail verdicts, nothing waiting: one round, done" "1|converged" "$(_rounds)|$_OUTCOME"

print_test_section "LR5: a records file that cannot be read"
TEST_FAILS=0 TEST_DAMAGES=1 _run
# The engine stops a stage whose records file cannot be used, so the loop's own
# check never reads it; the loop's check on records that cannot be read is
# cycle-member-ends-round-test.sh E7.
assert_eq "[LR5] the stage is stopped: the loop does not end done" "stage_stopped" "${_OUTCOME%%:*}"
assert_eq "[LR5] ...and the run fails" "failed" "${_END%%|*}"

print_test_section "LR7: open at the run's end, waiting on a stops_run stage"
# shellcheck disable=SC2016
_lr_plugin pre PR requirement '    printf "pre|\n" >> "$LOG"
    stage_result_write "$A/pre-output.json" pass "the stub pre"' "stops_run: true"
awk '{ print } /^flow:$/ { print "  - pre" }' "$TPL" > "$REPO/.zbuild/templates/loop-records.yaml"
printf 'pre:\n' >> "$REPO/.zbuild/templates/loop-records.yaml"
TEST_FAILS=9 TEST_FIX=requirement _run
assert_eq "[LR7] pre ran once, before the loop" "1" "$(grep -c '^pre|' "$LOG" || true)"
assert_eq "[LR7] the run fails, naming the finding and the stage it waits on" "failed|open: TEFAIL-1 waits on pre" "$_END"
assert_contains "[LR7] ...and the stop line says the issue's words must change" "$(cat "$TEST_TEMP_DIR/run.out")" "stopped: the issue's words must change (no stage can change them)"
sed -i.bak 's/^  on_max: continue$/  on_max: halt/' "$REPO/.zbuild/templates/loop-records.yaml"
TEST_FAILS=9 TEST_FIX=requirement _run
assert_eq "[LR8] the loop is done (nothing waits on its members); the run fails at its end" "converged|failed" "$_OUTCOME|${_END%%|*}"
assert_contains "[LR8] ...and the stop line says the issue's words must change" "$(cat "$TEST_TEMP_DIR/run.out")" "stopped: the issue's words must change (no stage can change them)"
cp "$TPL" "$REPO/.zbuild/templates/loop-records.yaml"; rm -rf "$ZBUILD_PLUGINS_ROOT/agent/pre"

print_test_section "LR9: a linear run ends by the records too"
ZBUILD_CYCLES_ENABLED=0 TEST_FAILS=9 _run
assert_eq "[LR9] each stage ran once, in a line" "1" "$(_rounds)"
assert_eq "[LR9] the run fails at its end, naming the finding and the stage it waits on" "failed|open: TEFAIL-1 waits on build" "$_END"
ZBUILD_CYCLES_ENABLED=0 TEST_FAILS=0 _run
assert_eq "[LR9] ...and with nothing open it succeeds" "success" "${_END%%|*}"

print_test_section "LR10: a member whose last try is unusable"
TEST_FAILS=0 TEST_VERDICT=unusable _run
assert_eq "[LR10] the loop does not end converged" "no" "$([[ "$_OUTCOME" == converged ]] && echo yes || echo no)"
assert_eq "[LR10] ...and the run fails" "failed" "${_END%%|*}"

print_test_section "LR6: a loop's own exit condition is refused"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
for _k in exit_when until abort_when plateau divergence velocity_plateau; do
    awk -v k="$_k" '{ print } /^  on_max: continue$/ { print "  " k ": { stage: test, field: verdict, op: eq, value: pass }" }' "$TPL" > "$TEST_TEMP_DIR/$_k.yaml"
    _TPL_STAGES=(); _TPL_CYCLES=()
    _err="$(load_template "$TEST_TEMP_DIR/$_k.yaml" 2>&1 >/dev/null)"; _rc=$?
    assert_eq "[LR6] $_k: refused" "1" "$(( _rc != 0 ))"
    assert_contains "[LR6] $_k: ...naming it" "$_err" "$_k"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
