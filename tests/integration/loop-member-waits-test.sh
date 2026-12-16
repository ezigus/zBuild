#!/usr/bin/env bash
# tests/integration/loop-member-waits-test.sh — a stage in a loop runs only
# when something waits on it (audit D, F11; worded with the user 2026-12-13:
# the same "waits on" that ends a loop and fails a stage).
#
# Why: a loop member ran every round whether or not anything was left for it,
# a model call each time. Something waits on a member when an open finding is
# meant for it, a record of a kind it sees waits for its status since its
# latest change, or a record of its own waits on itself; otherwise the engine
# skips it, with no dispatch, and says so. The runner runs for real and
# dispatches plugins written to disk (ADR-012: our own dispatch is never
# replaced); what they write, they write with the records library.
#
# W1 [change] a record waiting for a member's status: the member runs
# W2 [change] nothing waits on a member: it is not dispatched, the engine says
#     so naming the member (an event, a row of the status comment, and the
#     loop's round summary), and the loop ends with nothing open
# W3 [change] a finding meant for a member brings it back the next round, and
#     the raiser runs after it to close it
# W4 [change] records that cannot be read are never taken as nothing waiting:
#     the engine says no skip (the run stops on the file, naming it), and the
#     skip check itself answers "not skipped"
# W5 [change] a run in which no stage keeps records (the run's who-sees-what and
#     makers empty, as the engine makes them from stages that keep none): every
#     member runs
# W6 [change] (lens review on D-1) --from-stage names a member nothing waits on:
#     it runs, as asked; a member after it nothing waits on is still skipped
# W7 [change] (ADR review on D-1) a member before the --from-stage target is
#     not weighed: it counts with its verdict from the run's state (ADR-021)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage in a loop runs only when something waits on it (audit D)"
setup_test_env "loop-member-waits"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_CYCLES_ENABLED=1
LOG="$TEST_TEMP_DIR/dispatch.log"; export LOG

# _wp <id> <PX> <records block or ""> <body> — a plugin the runner dispatches.
_wp() {
    local d="$ZBUILD_PLUGINS_ROOT/agent/$1"; mkdir -p "$d"
    {
        printf 'id: %s\nname: Waits test %s\nkind: agent\nversion: 0.0.1\nid_prefix: %s\n' "$1" "$1" "$2"
        [[ -z "$3" ]] || printf 'records:\n%s\n' "$3"
        # shellcheck disable=SC2016  # ${artifact_dir} is the manifest's
        printf 'hooks:\n  run: w_%s_run\nrequires:\n  core:\n    - redaction\nprovides:\n  result_contract: 3\noutputs:\n  - id: %s_result\n    path: ${artifact_dir}/%s-result.json\n    type: %s-result.json@1\n    format: json\n    required: true\n    primary: true\n  - id: %s_summary\n    path: ${artifact_dir}/%s-summary.md\n    type: %s-summary.md@1\n    format: markdown\n    required: false\n    summary: true\n' \
            "${1//-/_}" "${1//-/_}" "$1" "$1" "${1//-/_}" "$1" "$1"
        # shellcheck disable=SC2016
        [[ -z "$3" ]] || printf '  - id: %s_records\n    path: ${artifact_dir}/%s-records.json\n    type: records.json@2\n    format: json\n    required: false\n' "$1" "$1"
    } > "$d/manifest.yaml"
    zb_test_stage_of "$d/manifest.yaml"
    # shellcheck disable=SC2016  # the plugin's code, expanded when it runs
    { printf 'w_%s_run() {\n    local A; A="${ZBUILD_ARTIFACT_DIR:-$(dirname "$2")/artifacts}"; mkdir -p "$A"\n' "${1//-/_}"
      printf '    source "%s/scripts/lib/stage-result.sh"; source "%s/scripts/lib/record-file.sh"\n' "$REPO_ROOT" "$REPO_ROOT"
      printf '    printf "%s|%%s\\n" "${ZBUILD_CYCLE_ITER:-0}" >> "$LOG"\n' "$1"
      printf '%s\n    stage_result_write "$A/%s-result.json" pass "the stub %s"\n    return 0\n}\n' "$4" "$1" "$1"; } > "$d/plugin.sh"
}
# What each does when dispatched, with the library's writers. _ans <file>
# <stage> <id> <word> <its file> — <stage>'s answer to another's record.
# shellcheck disable=SC2016  # the plugins' code, expanded when they run
_ANS='_ans() { zb_rec_answer "$1" "$2" "$(zb_rec_message engine "$2" "$3" "$3" "$5")" "$3" "$4" "checked" "{}" "$5" > /dev/null; }'
# intake: its requirement, once.
# shellcheck disable=SC2016
_wp intake RQ '  creates: [requirement]' '    local _r; [[ -s "$A/intake-records.json" ]] || zb_rec_new_v _r "$A/intake-records.json" intake requirement RQFLAG "the tool reads the flag once" > /dev/null'
# design: its status on the requirement; a part, once; build's open finding answered fixed.
# shellcheck disable=SC2016
_wp design DS $'  creates: [design-part, finding]\n  sees: [requirement]' "    $_ANS"'
    local _d _f; _ans "$A/design-records.json" design RQFLAG-1 holds "$A/intake-records.json"
    jq -e "any(.records[]?; .kind == \"design-part\")" "$A/design-records.json" > /dev/null 2>&1 \
        || zb_rec_new_v _d "$A/design-records.json" design design-part DSPART "the flag is read once" "{}" > /dev/null
    _f="$(jq -r "[.records[]? | select(.kind == \"finding\" and .state == \"open\") | .id][0] // \"\"" "$A/build-records.json" 2>/dev/null)"
    [[ -z "$_f" ]] || _ans "$A/design-records.json" design "$_f" fixed "$A/build-records.json"'
# build: its status on the part; its own answered finding closed; in the rounds
# BUILD_FINDS names, a finding meant for design.
# shellcheck disable=SC2016
_wp build BU $'  creates: [finding, change]\n  sees: [design-part]' "    $_ANS"'
    local _f _i; _ans "$A/build-records.json" build DSPART-1 holds "$A/design-records.json"
    _f="$(jq -r "[.records[]? | select(.kind == \"finding\" and .state == \"open\") | .id][0] // \"\"" "$A/build-records.json" 2>/dev/null)"
    [[ -z "$_f" ]] || zb_rec_move "$A/build-records.json" build "$_f" closed > /dev/null
    if [[ " ${BUILD_FINDS:-} " == *" ${ZBUILD_CYCLE_ITER:-0} "* ]]; then
        zb_rec_new_v _i "$A/build-records.json" build finding BUFIX "the part misses the default of the flag" \
            "{\"about\": \"DSPART-1\", \"fix\": \"design-part\"}" > /dev/null
    fi'
# W5's: two stages that keep no records.
_wp plain-a PA '' '    :'
_wp plain-b PB '' '    :'
zb_test_end_stages

_tpl() {   # _tpl <file> <first member> <second member> [stage before the loop]
    local _id; _id="$(basename "$1" .yaml)"
    {
        printf 'id: %s\nname: A loop whose members run when something waits on them\nextends: simple\n' "$_id"
        printf 'defaults:\n  strategy: fanout\nflow:\n'
        [[ -z "${4:-}" ]] || printf '  - %s\n' "$4"
        printf '  - work_loop\nwork_loop:\n  type: cycle\n  flow:\n    - %s\n    - %s\n  max_iterations: 3\n  on_max: halt\n' "$2" "$3"
        printf '%s:\n  gate: auto\n' "$2" "$3" ${4:+"$4"}
    } > "$1"
}
_ZB_ID="$(zb_test_issue)"
REPO="$(setup_git_temp_repo loop-waits-repo)"
mkdir -p "$REPO/.zbuild/templates"; printf '/.zbuild/\n' >> "$REPO/.git/info/exclude"
_tpl "$REPO/.zbuild/templates/waits-loop.yaml" design build intake
_tpl "$REPO/.zbuild/templates/plain-loop.yaml" plain-a plain-b

ART="$ZBUILD_STATE_DIR/artifacts"
_run() {   # _run <template> [keep [runner flags…]] — a real run; keep: the records of the last one stay
    : > "$LOG"; rm -rf "$ZBUILD_EVENTS_DIR"; mkdir -p "$ZBUILD_EVENTS_DIR"
    if [[ -z "${2:-}" ]]; then rm -rf "$ZBUILD_STATE_DIR"; fi
    mkdir -p "$ZBUILD_STATE_DIR"
    local -a _fl=(--no-resume); [[ $# -gt 2 ]] && _fl=("${@:3}")
    ( cd "$REPO" && bash "$REPO_ROOT/core/pipeline/runner.sh" --issue "$_ZB_ID" --template "$1" "${_fl[@]}" ) \
        > "$TEST_TEMP_DIR/run.out" 2>&1
    RUN_RC=$?
}
_ran() { grep -c "^$1|$2\$" "$LOG" || true; }
_skipped() { jq -r --arg m "$1" --arg i "$2" 'select(.type == "cycle.member.skipped" and .data.stage == $m and .data.iter == $i) | .data.reason' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; }
_loop_end() { jq -r 'select(.type == "cycle.complete" and .data.cycle_id == "work_loop") | .data.reason' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1; }

print_test_section "W1: something waits on each member"
_run waits-loop
assert_eq "[W1] design runs: intake's requirement waits for its status" "1" "$(_ran design 1)"
assert_eq "[W1] build runs: design's part waits for its status" "1" "$(_ran build 1)"
assert_eq "[W1] the loop ends after the round, nothing open" "1|1|converged|0" "$(grep -c '^design|' "$LOG")|$(grep -c '^build|' "$LOG")|$(_loop_end)|$RUN_RC"

print_test_section "W2: nothing waits on a member"
_run waits-loop keep
assert_eq "[W2] the same records again: design is not dispatched" "0" "$(_ran design 1)"
assert_eq "[W2] ...nor build" "0" "$(_ran build 1)"
assert_eq "[W2] the engine says design was skipped, and why" "nothing waits on it" "$(_skipped design 1)"
assert_eq "[W2] ...and build" "nothing waits on it" "$(_skipped build 1)"
assert_eq "[W2] the loop ends with nothing open" "converged|0" "$(_loop_end)|$RUN_RC"
# shellcheck source=../../scripts/lib/run-status-comment.sh
source "$REPO_ROOT/scripts/lib/run-status-comment.sh"
_row="$(rsc_rows_json "$ZBUILD_EVENTS_JSONL" | jq -c '[.order[] as $k | .rows[$k] | select(.kind == "skipped" and .stage == "design")] | first // empty')"
assert_contains "[W2] the status comment has a row for design, saying why it did not run" "$(rsc_render_row "$ZBUILD_STATE_DIR" "${_row:-{\}}")" "design** · skipped — nothing waits on it"
assert_contains "[W2] the loop's round summary says design was skipped" "$(cat "$ART/work_loop-summary.md" 2>/dev/null)" "- design: skipped — nothing waits on it"

print_test_section "W3: a finding brings back the member it is meant for"
BUILD_FINDS="1" _run waits-loop
assert_eq "[W3] round 2: design runs, build's finding is meant for it" "1" "$(_ran design 2)"
assert_eq "[W3] ...build runs after it: the answered finding waits on its raiser" "1" "$(_ran build 2)"
assert_eq "[W3] round 3 does not run: nothing waits after build closed it" "00" "$(_ran design 3)$(_ran build 3)"
assert_eq "[W3] the loop ends with nothing open" "converged|0" "$(_loop_end)|$RUN_RC"

print_test_section "W6: --from-stage names a member nothing waits on"
_run waits-loop
_run waits-loop keep --resume --from-stage design
assert_eq "[W6] (fixture) the run went on" "0" "$RUN_RC"
assert_eq "[W6] design runs, as asked" "1" "$(_ran design 1)"
assert_eq "[W6] ...build, after it, nothing waits on: skipped" "0|nothing waits on it" "$(_ran build 1)|$(_skipped build 1)"

print_test_section "W7: a member before the --from-stage target counts from the state"
_run waits-loop
_run waits-loop keep --resume --from-stage build
assert_eq "[W7] (fixture) the run went on" "0" "$RUN_RC"
assert_eq "[W7] design, before build, is not dispatched and not said skipped" "0|" "$(_ran design 1)|$(_skipped design 1)"
assert_eq "[W7] ...build runs, as asked" "1" "$(_ran build 1)"

print_test_section "W4: records that cannot be read"
_run waits-loop
printf 'not json' > "$ART/design-records.json"
_run waits-loop keep
assert_eq "[W4] a records file that cannot be read: no skip is said for design" "" "$(_skipped design 1)"
assert_contains "[W4] ...the run stops on the file, naming it" "$(cat "$TEST_TEMP_DIR/run.out")" "design-records.json cannot be read"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
_TPL_STAGES=(); _TPL_CYCLES=(); load_template "$REPO/.zbuild/templates/waits-loop.yaml" > /dev/null 2>&1
_u="unset"; unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
state_dir="$ZBUILD_STATE_DIR" _cycle_member_unwaited_v _u design
assert_eq "[W4] ...and the skip check answers: not skipped" "" "$_u"

print_test_section "W5: a run whose stages keep no records"
_run plain-loop
assert_eq "[W5] (fixture) no stage keeps records: the lists are empty" "" \
    "$( source "$REPO_ROOT/scripts/lib/records-seen.sh"; _v=""; zb_records_seen_v _v "$ZBUILD_PLUGINS_ROOT" plain-a plain-b; printf '%s' "$_v")"
assert_eq "[W5] each member is dispatched" "1|1" "$(_ran plain-a 1)|$(_ran plain-b 1)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
