#!/usr/bin/env bash
# tests/unit/stage-requires-test.sh — a stage runs only when the stages it
# requires passed (#2611 R4, ADR-068 §3): the template says so, the engine
# checks it, and no lens-only flag stands in for it.
#
# On #2533 run 45644128060 the only thing between a failed review and a PR was
# ZBUILD_RUN_FLAGGED, a word only a map group set.
#
#   RQ1 [change] a top-level stage's `requires: [<stage>, …]` loads
#   RQ2 [change] a name that is not an earlier stage in the flow refuses the
#                template
#   RQ3 [change] simple.yaml and deployed.yaml give pr `requires: all`: every
#                stage and loop the flow runs before it, not only the lenses'
#   RQ7 [change] (review) a unit a later one requires that did not pass ends the
#                run at once, naming the later unit — not after every stage
#                between has run
#   RQ8 [change] (review) a requires: that cannot be read refuses the template:
#                a bad name, the block-list form, one on a loop member
#   RQ9 [change] a unit another process recorded is read from the state file
#                (the memory of this shell's writes holds only its own)
#   RQ6 [change] `requires: all` means every earlier top-level unit; a stage
#                that failed without ending the run is not met — failed by the
#                one rule (audit C2): it broke, or something open waits on it
#   RQ10 [change] (#2614, ADR-068 §3) a stage marked as not blocking
#                (`blocking: false`, as hydrate is) is not part of `requires:
#                all`: its failure never holds back a later stage
#   RQ4 [change] the gate: every required stage that did not fail → met (audit
#                C2: a stage that judged its work "fail" with nothing waiting
#                on it did not fail; one whose output could not be used, or
#                with an open record waiting on it, did),
#                and the stage is told (ZBUILD_STAGE_REQUIRES_MET=yes); one not
#                → the run ends, failed, naming it; no requires: → nothing to
#                meet, and the stage is not told it was met
#   RQ5 [change] the runner asks the gate before each top-level unit
#   RQ11 [change] (audit C2, ADR-077) `requires: all` is met only when nothing
#                is open in the run — a finding no stage of the run can take
#                holds it too, though it waits on no stage
#   RQ14 [change] (audit D4, ADR-006) on resume a unit is passed over only when
#                it did not fail by the same one rule, never by its saved status
#                alone: complete with nothing waiting → passed over (its word
#                "fail" is not read); something waits on it, its output could
#                not be used, or it did not finish → it runs again
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage requires earlier stages not to have failed (#2611, audit C2)"
setup_test_env "stage-requires"
export ZBUILD_RUN_ID="run-rq" ZBUILD_STAGE_TRY=1 ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../scripts/lib/stage-requires.sh
source "$REPO_ROOT/scripts/lib/stage-requires.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# _waits_on_build — an open finding build's own check raised: it waits on build.
_waits_on_build() {
    local _a="$TEST_TEMP_DIR/artifacts" _c _f=""; mkdir -p "$_a"
    _c="$(zb_test_change_record "$_a" core/x.sh)"
    zb_rec_new_v _f "$_a/build-records.json" build finding BUSTEP "step 2 not done" \
        "$(jq -cn --arg i "$_c" '{about: $i, fix: "change"}')" > /dev/null
}

_tpl() {   # _tpl <file> <requires line for pr>
    cat > "$1" <<EOF
id: rq
name: Requires
defaults:
  strategy: fanout
flow:
  - intake
  - build
  - pr
intake:
build:
pr:
$2
EOF
}

print_test_section "RQ1: requires: loads"
T1="$TEST_TEMP_DIR/rq1.yaml"; _tpl "$T1" "  requires: [intake, build]"
rc=0; load_template "$T1" >/dev/null 2>&1 || rc=$?
assert_eq "[RQ1] the template loads" "0" "$rc"
assert_eq "[RQ1] pr requires intake and build" "intake build" "$(template_stage_requires pr)"
assert_eq "[RQ1] a stage with none requires nothing" "" "$(template_stage_requires build)"

print_test_section "RQ2: a name that is not an earlier stage refuses the template"
T2="$TEST_TEMP_DIR/rq2.yaml"; _tpl "$T2" "  requires: [deploy]"
rc=0; out="$(load_template "$T2" 2>&1)" || rc=$?
assert_eq "[RQ2] not in the flow → refused" "1" "$(( rc != 0 ))"
assert_contains "[RQ2] ...and says which" "$out" "requires 'deploy'"
T3="$TEST_TEMP_DIR/rq3.yaml"
cat > "$T3" <<'EOF'
id: rq
name: Requires
defaults:
  strategy: fanout
flow:
  - intake
  - pr
  - build
intake:
build:
  requires: [intake]
pr:
  requires: [build]
EOF
rc=0; out="$(load_template "$T3" 2>&1)" || rc=$?
assert_eq "[RQ2] a later stage → refused" "1" "$(( rc != 0 ))"
assert_contains "[RQ2] ...and says which" "$out" "requires 'build'"

print_test_section "RQ3: the shipped templates"
# #2614: hydrate is not blocking, so it is not required. Audit D2/D3: intake
# runs in delivery_loop, so pr requires the loop.
for _t in "simple:delivery_loop" "deployed:delivery_loop"; do
    rc=0; load_template "$REPO_ROOT/config/templates/${_t%%:*}.yaml" >/dev/null 2>&1 || rc=$?
    assert_eq "[RQ3] ${_t%%:*}.yaml loads" "0" "$rc"
    assert_eq "[RQ3] ${_t%%:*}.yaml: pr requires every blocking stage before it" "${_t#*:}" "$(template_stage_requires pr)"
done

print_test_section "RQ6: requires: all"
T6="$TEST_TEMP_DIR/rq6.yaml"; _tpl "$T6" "  requires: all"
rc=0; load_template "$T6" >/dev/null 2>&1 || rc=$?
assert_eq "[RQ6] the template loads" "0" "$rc"
assert_eq "[RQ6] all = every unit the flow runs before it" "intake build" "$(template_stage_requires pr)"
SF6="$TEST_TEMP_DIR/state6.json"
jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}}' > "$SF6"
for _s in intake build; do _update_stage_status "$SF6" "$_s" complete >/dev/null 2>&1; done
_zbuild_state_set_stage_verdict "$SF6" intake pass >/dev/null 2>&1
_zbuild_state_set_stage_verdict "$SF6" build fail >/dev/null 2>&1
rc=0; stage_requires_gate "$SF6" pr || rc=$?
assert_eq "[RQ6] a stage that judged its work fail, nothing waiting on it → met" "0|" "$rc|${_STAGE_REQUIRES_UNMET:-}"
_zbuild_state_set_stage_verdict "$SF6" build error >/dev/null 2>&1
rc=0; stage_requires_gate "$SF6" pr || rc=$?
assert_eq "[RQ6] a stage whose output could not be used, not ending the run → not met" "build" "${_STAGE_REQUIRES_UNMET:-}"

print_test_section "RQ10: a stage that is not blocking is not required by all (#2614)"
T10="$TEST_TEMP_DIR/rq10.yaml"; _tpl "$T10" "  requires: all"
printf '%s\n' '  blocking: false' > "$T10.add"
awk -v f="$T10.add" '{print} /^intake:/ {while ((getline l < f) > 0) print l}' "$T10" > "$T10.new" && mv "$T10.new" "$T10"
rc=0; load_template "$T10" >/dev/null 2>&1 || rc=$?
assert_eq "[RQ10] the template loads" "0" "$rc"
assert_eq "[RQ10] all leaves out the stage that is not blocking" "build" "$(template_stage_requires pr)"
SF10="$TEST_TEMP_DIR/state10.json"
jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}}' > "$SF10"
for _s in intake build; do _update_stage_status "$SF10" "$_s" complete >/dev/null 2>&1; done
_zbuild_state_set_stage_verdict "$SF10" intake fail >/dev/null 2>&1
_zbuild_state_set_stage_verdict "$SF10" build pass >/dev/null 2>&1
rc=0; stage_requires_gate "$SF10" pr || rc=$?
assert_eq "[RQ10] it failed, and the later stage still runs" "0" "$rc"
T10b="$TEST_TEMP_DIR/rq10b.yaml"; _tpl "$T10b" "  requires: [intake, build]"
awk -v f="$T10.add" '{print} /^intake:/ {while ((getline l < f) > 0) print l}' "$T10b" > "$T10b.new" && mv "$T10b.new" "$T10b"
load_template "$T10b" >/dev/null 2>&1
assert_eq "[RQ10] a stage named by hand is still required" "intake build" "$(template_stage_requires pr)"

print_test_section "RQ4: the gate"
load_template "$T1" >/dev/null 2>&1
SF="$TEST_TEMP_DIR/state.json"
jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}}' > "$SF"
_update_stage_status "$SF" intake complete >/dev/null 2>&1
_zbuild_state_set_stage_verdict "$SF" intake pass >/dev/null 2>&1
_update_stage_status "$SF" build complete >/dev/null 2>&1
_zbuild_state_set_stage_verdict "$SF" build pass >/dev/null 2>&1
unset ZBUILD_STAGE_REQUIRES_MET
rc=0; stage_requires_gate "$SF" pr || rc=$?
assert_eq "[RQ4] both passed → met" "0" "$rc"
assert_eq "[RQ4] ...and the stage is told" "yes" "${ZBUILD_STAGE_REQUIRES_MET:-unset}"
_zbuild_state_set_stage_verdict "$SF" build fail >/dev/null 2>&1
rc=0; stage_requires_gate "$SF" pr || rc=$?
assert_eq "[RQ4] build judged fail, nothing waits on it → met" "0" "$rc"
_zbuild_state_set_stage_verdict "$SF" build pass >/dev/null 2>&1
_waits_on_build
rc=0; stage_requires_gate "$SF" pr || rc=$?
assert_eq "[RQ4] build passed but an open finding waits on it → not met" "1" "$rc"
assert_eq "[RQ4] ...the unmet names it" "build" "${_STAGE_REQUIRES_UNMET:-}"
assert_contains "[RQ4] ...and why: the record" "${_STAGE_REQUIRES_WHY:-}" "BUSTEP-1"
assert_eq "[RQ4] ...and the stage is not told it was met" "unset" "${ZBUILD_STAGE_REQUIRES_MET:-unset}"
mv "$TEST_TEMP_DIR/artifacts" "$TEST_TEMP_DIR/artifacts-rq4"
_update_stage_status "$SF" intake failed >/dev/null 2>&1
rc=0; stage_requires_gate "$SF" pr || rc=$?
assert_eq "[RQ4] intake not complete → not met" "intake" "${_STAGE_REQUIRES_UNMET:-}"
export ZBUILD_STAGE_REQUIRES_MET=yes
rc=0; stage_requires_gate "$SF" build || rc=$?
assert_eq "[RQ4] no requires: → nothing to meet" "0" "$rc"
assert_eq "[RQ4] ...and the stage is not told it was met" "unset" "${ZBUILD_STAGE_REQUIRES_MET:-unset}"

print_test_section "RQ11: requires: all — nothing open in the run (audit C2)"
SF11="$TEST_TEMP_DIR/s11/pipeline-state.json"; mkdir -p "$TEST_TEMP_DIR/s11/artifacts"
jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}}' > "$SF11"
for _s in intake build; do
    _update_stage_status "$SF11" "$_s" complete >/dev/null 2>&1; _zbuild_state_set_stage_verdict "$SF11" "$_s" pass >/dev/null 2>&1
done
# A finding about a test record, where no stage of the run creates tests (no
# test-author): the record-view's targets give it no stage — for a person.
_c11=""; zb_test_record_stages tester:TS:test
zb_rec_new_v _c11 "$TEST_TEMP_DIR/s11/artifacts/tester-records.json" tester test TSFLAG "the flag prints its value" > /dev/null; _f11=""
zb_rec_new_v _f11 "$TEST_TEMP_DIR/s11/artifacts/build-records.json" build finding BUNOTE "the flag has no test" \
    "$(jq -cn --arg i "$_c11" '{about: $i, fix: "test"}')" > /dev/null
assert_eq "[RQ11] (setup) the finding is written" "BUNOTE-1" "$_f11"
load_template "$T1" >/dev/null 2>&1
rc=0; stage_requires_gate "$SF11" pr || rc=$?
assert_eq "[RQ11] (guard) a finding no stage of the run can take waits on no stage: [intake, build] are met" "0" "$rc"
load_template "$T6" >/dev/null 2>&1
rc=0; stage_requires_gate "$SF11" pr || rc=$?
assert_eq "[RQ11] requires: all with that finding open in the run → not met" "1" "$rc"
assert_contains "[RQ11] ...and why: the record" "${_STAGE_REQUIRES_WHY:-}" "BUNOTE-1"

print_test_section "RQ12: a stage with a verdict and no status"
SF12="$TEST_TEMP_DIR/s12/pipeline-state.json"; mkdir -p "$TEST_TEMP_DIR/s12"
jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}}' > "$SF12"
_zbuild_state_set_stage_verdict "$SF12" intake pass >/dev/null 2>&1
load_template "$T1" >/dev/null 2>&1
rc=0; stage_requires_gate "$SF12" pr || rc=$?
assert_eq "[RQ12] it did not finish, said without its verdict taken for its status" "1|intake: it did not finish" \
    "$rc|$(cut -d';' -f1 <<< "${_STAGE_REQUIRES_WHY:-}")"

print_test_section "RQ13: the records are read once for all the names the gate asks about"
# The performance review: each name read every records file again, so a run's
# checks grew with its stages squared. Counted by calling through the real one.
_srq_load; eval "_rq13_real_$(declare -f zb_loop_waits_v)"; RQ13_N=0
# shellcheck disable=SC2329  # called by the gate
zb_loop_waits_v() { RQ13_N=$(( RQ13_N + 1 )); _rq13_real_zb_loop_waits_v "$@"; }
load_template "$T1" >/dev/null 2>&1
rc=0; stage_requires_gate "$SF11" pr || rc=$?
assert_eq "[RQ13] [intake, build] met, the records read once" "0|1" "$rc|$RQ13_N"
_bu13=""; _ch13="$(zb_test_change_record "$TEST_TEMP_DIR/s11/artifacts" core/x.sh)"
zb_rec_new_v _bu13 "$TEST_TEMP_DIR/s11/artifacts/build-records.json" build finding BUWAIT "step 2 not done" \
    "$(jq -cn --arg i "$_ch13" '{about: $i, fix: "change"}')" > /dev/null
RQ13_N=0; rc=0; stage_requires_gate "$SF11" pr || rc=$?
assert_eq "[RQ13] ...one waiting on build: build alone unmet, named, records read once" "1|build|1" "$rc|${_STAGE_REQUIRES_UNMET:-}|$RQ13_N"
assert_contains "[RQ13] ...and why: the record" "${_STAGE_REQUIRES_WHY:-}" "build: still waiting on it: BUWAIT-1"
eval "$(declare -f _rq13_real_zb_loop_waits_v | sed '1s/^_rq13_real_//')"

print_test_section "RQ7: a required unit that did not pass ends the run at once"
load_template "$T6" >/dev/null 2>&1
SF7="$TEST_TEMP_DIR/state7.json"
jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}}' > "$SF7"
_update_stage_status "$SF7" intake complete >/dev/null 2>&1
_zbuild_state_set_stage_verdict "$SF7" intake error >/dev/null 2>&1
rc=0; stage_requires_ahead "$SF7" 1 || rc=$?
assert_eq "[RQ7] before build: intake failed, and pr requires it → stop now" "1" "$rc"
assert_eq "[RQ7] ...naming the unit that requires it" "pr" "${_STAGE_REQUIRES_HELD:-}"
assert_eq "[RQ7] ...and what it requires" "intake" "${_STAGE_REQUIRES_UNMET:-}"
_zbuild_state_set_stage_verdict "$SF7" intake fail >/dev/null 2>&1
rc=0; stage_requires_ahead "$SF7" 1 || rc=$?
assert_eq "[RQ7] intake judged fail, nothing waits on it → go on" "0" "$rc"
rc=0; stage_requires_ahead "$SF7" 0 || rc=$?
assert_eq "[RQ7] nothing has run yet → go on" "0" "$rc"

print_test_section "RQ9: a unit another process recorded is read from the file"
load_template "$T6" >/dev/null 2>&1
SF9="$TEST_TEMP_DIR/state9.json"
jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}}' > "$SF9"
( _update_stage_status "$SF9" intake complete; _zbuild_state_set_stage_verdict "$SF9" intake pass
  _update_stage_status "$SF9" build complete; _zbuild_state_set_stage_verdict "$SF9" build error ) >/dev/null 2>&1
rc=0; stage_requires_gate "$SF9" pr || rc=$?
assert_eq "[RQ9] written elsewhere: build failed → not met" "build" "${_STAGE_REQUIRES_UNMET:-}"
( _zbuild_state_set_stage_verdict "$SF9" build pass ) >/dev/null 2>&1
rc=0; stage_requires_gate "$SF9" pr || rc=$?
assert_eq "[RQ9] ...and passed → met" "0" "$rc"

print_test_section "RQ8: a requires: that cannot be read refuses the template"
for _bad in "  requires: [deliv.ery]" "  requires:
    - intake"; do
    T8="$TEST_TEMP_DIR/rq8.yaml"; _tpl "$T8" "$_bad"
    rc=0; out="$(load_template "$T8" 2>&1)" || rc=$?
    assert_eq "[RQ8] refused: ${_bad//$'\n'/ }" "1" "$(( rc != 0 ))"
done
T8b="$TEST_TEMP_DIR/rq8b.yaml"
cat > "$T8b" <<'YAML'
id: rq
name: Requires
defaults:
  strategy: fanout
flow:
  - intake
  - loop
loop:
  type: cycle
  flow:
    - build
  max_iterations: 1
  on_max: halt
intake:
build:
  requires: [intake]
YAML
rc=0; out="$(load_template "$T8b" 2>&1)" || rc=$?
# #2640 (ADR-068 §3): a loop member may require members its loop runs before
# it; one that names a stage outside its loop is still refused.
assert_eq "[RQ8] refused: a loop member requiring a stage outside its loop" "1" "$(( rc != 0 ))"
assert_contains "[RQ8] ...and says so" "$out" "stage 'build' requires 'intake', which is not a member its loop runs before it"

print_test_section "RQ14: resume passes over a unit only when it did not fail"
SF12="$TEST_TEMP_DIR/state12/pipeline-state.json"; mkdir -p "${SF12%/*}"
jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}}' > "$SF12"
_update_stage_status "$SF12" build complete >/dev/null 2>&1
_zbuild_state_set_stage_verdict "$SF12" build pass >/dev/null 2>&1
rc=0; stage_resume_done "$SF12" build || rc=$?
assert_eq "[RQ14] complete, nothing waits → passed over" "0" "$rc"
_zbuild_state_set_stage_verdict "$SF12" build fail >/dev/null 2>&1
rc=0; stage_resume_done "$SF12" build || rc=$?
assert_eq "[RQ14] its word fail is not read → passed over" "0" "$rc"
_zbuild_state_set_stage_verdict "$SF12" build error >/dev/null 2>&1
rc=0; stage_resume_done "$SF12" build || rc=$?
assert_eq "[RQ14] complete but its output could not be used → runs again" "1" "$rc"
_zbuild_state_set_stage_verdict "$SF12" build pass >/dev/null 2>&1
_update_stage_status "$SF12" build failed >/dev/null 2>&1
rc=0; stage_resume_done "$SF12" build || rc=$?
assert_eq "[RQ14] did not finish → runs again" "1" "$rc"
_update_stage_status "$SF12" build complete >/dev/null 2>&1
mkdir -p "${SF12%/*}/artifacts"
_c12="$(zb_test_change_record "${SF12%/*}/artifacts" core/x.sh)"
zb_rec_new_v _f12 "${SF12%/*}/artifacts/build-records.json" build finding BUSTEP "step 2 not done" \
    "$(jq -cn --arg i "$_c12" '{about: $i, fix: "change"}')" > /dev/null
rc=0; stage_resume_done "$SF12" build || rc=$?
assert_eq "[RQ14] complete but something waits on it → runs again" "1" "$rc"
rc=0; stage_resume_done "$SF12" intake || rc=$?
assert_eq "[RQ14] a unit with no saved status → runs" "1" "$rc"

print_test_section "RQ5: the runner asks the gate before each top-level unit"
# main's loops call their steps by name (#2743): each step's call is read as
# its body, from runner.sh's own files, so the order is the order they run in.
_rq5_main="$(awk '
    FNR == 1 { file++ }
    file == 1 { src[++n] = $0; next }
    /^_runner_[a-z_]+\(\) \{$/ { fn = $1; sub(/\(\).*/, "", fn); next }
    fn != "" && /^\}$/ { fn = ""; next }
    fn != "" { body[fn] = body[fn] $0 "\n" }
    END {
        for (i = 1; i <= n; i++) {
            w = src[i]; gsub(/^ +| +$/, "", w)
            if (w in body) printf "%s", body[w]; else print src[i]
        }
    }' "$REPO_ROOT/core/pipeline/runner.sh" "$REPO_ROOT"/core/pipeline/runner*.sh)"
_loop="$(awk '/for \(\( _ui = 0; _ui < \$\{#_TPL_DISPATCH_UNITS\[@\]\}/{p=1} p{print} p&&/case "\$_unit" in/{exit}' <<< "$_rq5_main")"
assert_contains "[RQ5] the gate is asked before the unit's case" "$_loop" "stage_requires_gate"
assert_contains "[RQ5] ...a later unit's requires are asked too" "$_loop" "stage_requires_ahead"
_lin="$(awk '/for stage in "\$\{active_stages\[@\]\}"; do/{b=""; p=1} p{b=b $0 "\n"} p&&/When resuming, skip stages/{printf "%s", b; exit}' <<< "$_rq5_main")"
assert_contains "[RQ5] the linear loop asks the gate too" "$_lin" "stage_requires_gate"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
