#!/usr/bin/env bash
# tests/unit/stage-failed-test.sh — when a stage failed (audit C2, ADR-077;
# decided with the user 2026-12-12): it broke — it did not finish, or its
# output could not be used, after its tries — or something open still waits on
# it after its turn. Its pass or fail outcome is never read. One rule for
# `requires:`, a stage outside any loop ending the run, and `stop_run_on_fail`.
#
# SF1 [change] a stage that finished and judged its work "fail", with nothing
#              waiting on it, did not fail
# SF2 [change] ...one that judged "pass" with an open finding waiting on it
#              failed, naming the record
# SF3 [guard]  a stage that did not finish (status failed) failed
# SF4 [guard]  a stage whose output could not be used (outcome error) failed
# SF5 [guard]  records that cannot be read: failed, never "nothing waits"
# SF6 [change] a loop named as the stage: what waits on any stage in it
# SF7 [change] only "error" is broken: another word (request_changes) is not
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/loop-waits.sh
source "$REPO_ROOT/core/pipeline/loop-waits.sh"

print_test_header "a stage failed when it broke or something waits on it (audit C2)"
setup_test_env "stage-failed"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1 ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
load_template "$REPO_ROOT/config/templates/simple.yaml" > /dev/null 2>&1
SD="$T/state"; A="$SD/artifacts"; mkdir -p "$A"
_failed() { local _rc=0; zb_stage_failed "$ZBUILD_PLUGINS_ROOT" "$SD" "$@" || _rc=$?; printf '%s|%s' "$_rc" "${_ZB_STAGE_FAILED_WHY:-}"; }

assert_eq "[SF1] finished, judged fail, nothing waits on it: not failed" "1|" "$(_failed complete fail test)"

_ch="$(zb_test_change_record "$A" core/flag.sh)"
_fi=""; zb_rec_new_v _fi "$A/test-records.json" test finding TEFAIL "the flag's test fails" \
    "$(jq -cn --arg i "$_ch" '{about: $i, fix: "change"}')" > /dev/null
_r="$(_failed complete pass build)"
assert_eq "[SF2] judged pass, an open finding waits on it: failed" "0" "${_r%%|*}"
assert_contains "[SF2] ...naming the record" "$_r" "$_fi"
assert_eq "[SF1] a stage nothing waits on, with records open for others: not failed" "1|" "$(_failed complete pass design)"

_r="$(_failed failed pass issue-check)"
assert_eq "[SF3] it did not finish: failed" "0" "${_r%%|*}"
assert_contains "[SF3] ...saying so" "$_r" "did not finish"
_r="$(_failed complete error issue-check)"
assert_eq "[SF4] its output could not be used: failed" "0" "${_r%%|*}"
assert_contains "[SF4] ...saying so" "$_r" "could not be used"
# The verdict reader (runner_read_stage_verdict) says `error` for an output
# that could not be used, and nothing else: any other word is the stage's own
# judgement, which is not read.
assert_eq "[SF7] a word other than error is not taken as broken" "1|" "$(_failed complete request_changes design)"

_r="$(_failed complete pass build_test_cycle)"
assert_eq "[SF6] a loop: what waits on a stage in it" "0" "${_r%%|*}"
assert_contains "[SF6] ...naming the record" "$_r" "$_fi"

cp "$A/test-records.json" "$T/keep.json"; printf '{not json' > "$A/test-records.json"
_r="$(_failed complete pass build)"
assert_eq "[SF5] records that cannot be read: failed" "0" "${_r%%|*}"
assert_contains "[SF5] ...naming the file" "$_r" "test-records.json"
cp "$T/keep.json" "$A/test-records.json"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
