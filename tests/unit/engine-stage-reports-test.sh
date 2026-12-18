#!/usr/bin/env bash
# Tests (#2189 part C): engine setup reads what stages REPORTED, never plan.json
# or design.md by path, and never a role name (ADR-067 §1, ADR-021 §7).
#
# SPEC-1 [change]: the member report carries owned_files and wiring_files when
#   the result declares them. #2508: never scope_files — no stage widens a file
#   list for build (ADR-069 §5).
# SPEC-2 [change]: each dispatch's report is merged into the run's record
#   (artifacts/stage-reports.json): wiring files unioned, owned files kept per
#   reporting stage; a scope_files field is not recorded (#2508).
# SPEC-3: retired (#2508) — there is no per-run scope allowlist to export.
# SPEC-4 [change]: "this run changes its own grader" is decided from the reported
#   wiring files — design's records are not read.
# SPEC-5 [change]: a stage is denied edits to files ANOTHER stage reported owning,
#   and never its own — no role name is consulted.
# SPEC-6 [change]: the stages report them — design its WIRING files, test-author
#   the testfiles it owns, found by their tags (#2508). (Plan reported scope
#   files until #2363.)
# SPEC-7 [change]: reports recorded concurrently (parallel members) all land —
#   none is lost to a sibling's read-modify-write.
# SPEC-9 [change] (#2565): the report lock records its holder; a holder that is
#             alive is never broken, however long it holds; a dead one's is
# SPEC-8 [change]: the group dispatch boundary records its report — the
#   cycle's here; a map's in its summary, map-members-reported MR8 (the parallel
#   group's went with it, ADR-021 §1) — so a stage's
#   report is not dropped by the kind of group it ran in. (The linear leaf path runs only for a template with no groups; no
#   shipped template is one, and reading a report there costs ~30 forks per run
#   against the ADR-065 budget.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "engine setup reads stage reports, not plan.json / design.md (#2189)"
setup_test_env "engine-stage-reports"
# shellcheck source=../../tests/lib/engine-parts.sh
source "$REPO_ROOT/tests/lib/engine-parts.sh"
# runner.sh with main's steps read back in at their calls (#2743): main's code
# is read as it runs.
_RUNNER_MAIN_SRC="$TEST_TEMP_DIR/runner-main.sh"
zb_test_runner_main_src "$REPO_ROOT" > "$_RUNNER_MAIN_SRC"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
# shellcheck source=../../core/pipeline/runner.sh
source "$REPO_ROOT/core/pipeline/runner.sh"
# shellcheck source=../../core/plugin-registry/lifecycle.sh
source "$REPO_ROOT/core/plugin-registry/lifecycle.sh" 2>/dev/null
set +e

STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"

print_test_section "SPEC-1: the report carries the setup fields"
# #2366: results are made with the engine's writer.
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
stage_result_write "$ART/r.json" pass r '{"scope_files":["a.sh"],"owned_files":["tests/t.sh"],"wiring_files":["scripts/lib/x.sh"]}'
_r="$(_verdict_report_from_file "$ART/r.json")"
assert_eq "[SPEC-1] scope_files is not carried (#2508)" 'null' "$(jq -c '.scope_files' <<< "$_r")"
assert_eq "[SPEC-1] owned_files" '["tests/t.sh"]' "$(jq -c '.owned_files' <<< "$_r")"
assert_eq "[SPEC-1] wiring_files" '["scripts/lib/x.sh"]' "$(jq -c '.wiring_files' <<< "$_r")"

print_test_section "SPEC-2: reports merge into the run's record"
_runner_record_report "$STATE" plan '{"scope_files":["a.sh","b.sh"]}'
_runner_record_report "$STATE" design '{"scope_files":["b.sh","c.sh"],"wiring_files":["scripts/lib/x.sh"]}'
_runner_record_report "$STATE" author '{"owned_files":["tests/t.sh"]}'
_rec="$ART/stage-reports.json"
assert_eq "[SPEC-2] scope files are not recorded (#2508)" 'null' "$(jq -c '.scope_files' "$_rec" 2>/dev/null)"
assert_eq "[SPEC-2] owned files kept per stage" '["tests/t.sh"]' "$(jq -c '.owned_files.author' "$_rec" 2>/dev/null)"
assert_eq "[SPEC-2] wiring files unioned" '["scripts/lib/x.sh"]' "$(jq -c '.wiring_files' "$_rec" 2>/dev/null)"

print_test_section "SPEC-4: self-grade detection from reported wiring"
LIB="$TEST_TEMP_DIR/lib"; mkdir -p "$LIB"; : > "$LIB/x.sh"
_runner_contract_lib_closure() { printf 'x.sh\n'; }
# A decoy: design's records on disk wire another file; only the reports are read.
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
ZBUILD_RUN_ID=reports ZBUILD_STAGE_TRY=1 zb_test_design "$ART" $'DSWIRE: proposed — unrelated\ntype: wiring\nfiles: scripts/lib/unrelated.sh' > /dev/null
assert_eq "[SPEC-4] a reported wiring file in the grader set is a hit" "scripts/lib/x.sh" \
    "$(_runner_design_targets_contract_lib "$STATE" "$LIB" 2>/dev/null)"

print_test_section "SPEC-5: ownership denies others, never the owner"
export ZBUILD_REPO_ROOT="/repo"
assert_eq "[SPEC-5] another stage is denied the owned file" "/repo/tests/t.sh" \
    "$(_lc_owned_by_others_deny "$STATE" build 2>/dev/null)"
assert_eq "[SPEC-5] the owner is not denied its own file" "" \
    "$(_lc_owned_by_others_deny "$STATE" author 2>/dev/null)"


print_test_section "SPEC-6: the stages report the fields"
S6="$TEST_TEMP_DIR/s6"; mkdir -p "$S6"
# Design's records (#2678), by design's own reply path.
ZBUILD_RUN_ID=reports ZBUILD_STAGE_TRY=1 zb_test_design "$S6" $'DSWIRD: proposed — x\ntype: spec\ntag: code\nrequirements: RQWIRD-1\nparts: When: it runs\nparts: Then: x holds\n\nDSWIRE: proposed — wired\ntype: wiring\nfiles: scripts/lib/wired.sh' > /dev/null
R6="$TEST_TEMP_DIR/r6"; mkdir -p "$R6/tests"
printf 'assert "[DSWIRD-1] x" 1 1\n' > "$R6/tests/acc-test.sh"
git -C "$R6" init -q >/dev/null 2>&1
_d6="$( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
        declare -F _design_write_outcome >/dev/null || { echo "design plugin.sh did not load"; exit; }
        _design_write_outcome "$S6" pass "ok" >/dev/null 2>&1
        jq -c '.data.wiring_files' "$S6/design-output.json" 2>/dev/null )"
assert_eq "[SPEC-6] design reports its WIRING files" '["scripts/lib/wired.sh"]' "$_d6"
_t6="$( export ZBUILD_REPO_ROOT="$R6"; unset ZBUILD_ISSUE
        source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
        declare -F _ta_write_result >/dev/null || { echo "test-author plugin.sh did not load"; exit; }
        _ta_write_result "$S6" pass "ok" 1 >/dev/null 2>&1
        jq -c '.data.owned_files' "$S6/test-author-output.json" 2>/dev/null )"
assert_eq "[SPEC-6] test-author reports the testfiles it owns" '["tests/acc-test.sh"]' "$_t6"
# Plan no longer reports scope files (#2363): its work items name areas, and the
# scope is design's — plan-work-items-test W7.

print_test_section "SPEC-7: concurrent records all land"
S7="$TEST_TEMP_DIR/s7"; mkdir -p "$S7/artifacts"
for _i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    _runner_record_report "$S7" "m$_i" "{\"owned_files\":[\"t$_i.sh\"],\"wiring_files\":[\"s$_i.sh\"]}" &
done
wait
assert_eq "[SPEC-7] every member's owned files are kept" "12" \
    "$(jq '.owned_files | length' "$S7/artifacts/stage-reports.json" 2>/dev/null)"
assert_eq "[SPEC-7] every member's wiring files are unioned" "12" \
    "$(jq '.wiring_files | length' "$S7/artifacts/stage-reports.json" 2>/dev/null)"

print_test_section "SPEC-8: the group dispatch boundary records its report"
_rn="$_RUNNER_MAIN_SRC"
_b='_runner_record_report "$state_dir" "$_cd_stage"'
_n="$(/usr/bin/grep -cF "$_b" "$_rn" 2>/dev/null)" || _n=0
assert_eq "[SPEC-8] $_b" "1" "$_n"

print_test_section "SPEC-9: a live holder's lock is never broken"
S9="$TEST_TEMP_DIR/s9"; mkdir -p "$S9/artifacts"
# A holder takes the record's lock, as _runner_record_report does, says so, and
# lets go only when told (no clock: it reads a fifo).
mkfifo "$S9/release"
flock "$S9/.stage-reports.flock" -c "printf held > '$S9/held'; read -r _ < '$S9/release'" & _live=$!
wait_for_event "$S9/held" held 600 0.05 || assert_fail "[SPEC-9] the holder took the lock" "no marker"
# While it holds, a record waits for it: nothing is merged under it.
( _runner_record_report "$S9" m0 '{"owned_files":["z.sh"]}' ) & _rec=$!
# A bounded wait for a merge that must not come (a broken lock merges at once).
assert_eq "[SPEC-9] a lock whose holder is alive is not broken: nothing merged under it" "no" \
    "$(wait_for_event "$S9/artifacts/stage-reports.json" z.sh 40 0.05 && echo merged || echo no)"
printf 'go\n' > "$S9/release"; wait "$_live" 2>/dev/null; wait "$_rec"
assert_eq "[SPEC-9] ...the record waits, and lands once the holder lets go" "z.sh" \
    "$(jq -r '.owned_files.m0[0] // empty' "$S9/artifacts/stage-reports.json" 2>/dev/null)"
flock "$S9/.stage-reports.flock" -c "printf held > '$S9/held2'; exec sleep 600" & _live=$!
wait_for_event "$S9/held2" held 600 0.05 || assert_fail "[SPEC-9] the second holder took the lock" "no marker"
# Its holder dies: the kernel frees the lock, and the record goes through.
zb_test_kill_tree "$_live"; wait "$_live" 2>/dev/null
_runner_record_report "$S9" m1 '{"owned_files":["a.sh"]}'
assert_eq "[SPEC-9] a dead holder's lock does not block: the record lands" "a.sh" \
    "$(jq -r '.owned_files.m1[0] // empty' "$S9/artifacts/stage-reports.json" 2>/dev/null)"

print_test_results
exit $((FAIL > 0))
