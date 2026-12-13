#!/usr/bin/env bash
# tests/unit/status-row-records-words-test.sh — a status row says what the
# records say (audit C4, F33 and F18; ADR-064 §4, ADR-077; decided with the
# user 2026-12-13). A finished try's word is the one rule for failed (audit
# C2): "failed — waiting on it: <ids>" when something open waits on its
# stage, else "finished"; its own pass or fail is never shown. What it raised
# and is still open is "open: …", never "what failed". A try that broke keeps
# its own word. Counts are of records: "<open> of <all> records open".
#
# RW1 [change] a try that judged fail, with nothing waiting on it: finished
# RW2 [change] a try that judged pass, with an open finding waiting on it:
#              failed, naming the saved id
# RW3 [change] what a stage raised and is still open: "open: <it>" for one,
#              "open: N records" for several, folded under "open records";
#              never "what failed"
# RW4 [guard]  a try that broke keeps its own word; one that exited non-zero
#              with a pass or fail word reads failed (review)
# RW5 [change] F18: a records file restored from an earlier run (older than
#              this run's start) is shown
# RW6 [change] a running row counts the run's records, not failing stages
# RW7 [change] an id no saved copy holds yet is counted, not named, and the
#              row is not frozen until it is (review)
# RW8 [guard]  records that cannot be read: failed, saying why — never frozen,
#              so the row is drawn again once they can be (review)
# RW9 [guard]  a run that keeps no records: finished, with nothing read
# RW10 [change] the loop's banner counts the run's records, not failing stages
# RW11 [change] a try the engine failed (stage.fail, whatever the stage judged)
#              reads failed, never finished
# RW12 [change] a result's findings, of a stage that keeps no records, read
#              "found:", never "what failed"
# RW13 [change] (review) a try the engine runs again keeps its exit code: one
#              that broke (rc 1) keeps its own word, never finished
# RW15 [change] (review) the records rule is set up once in the sidecar's
#              shell (rsc_records_warm): a refresh, a subshell, then runs one jq
#              for a running row, not the setup again (ADR-065)
# RW14 [change] (review) a try run again because a finding waits on it
#              (outcome complete) reads failed — waiting on it
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../tests/lib/record-fixtures.sh
source "$REPO_ROOT/tests/lib/record-fixtures.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../scripts/lib/run-status-comment.sh
source "$REPO_ROOT/scripts/lib/run-status-comment.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"

print_test_header "a status row says what the records say (audit C4)"
setup_test_env "status-row-records-words"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-c4" ZBUILD_STAGE_TRY=1 ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
load_template "$REPO_ROOT/config/templates/simple.yaml" > /dev/null 2>&1
SD="$T/state"; A="$SD/artifacts"; mkdir -p "$A" "$SD/saved" "$SD/runtime"
: > "$SD/runtime/run-start"
_row() {   # <seq> <stage> <verdict> [rc]
    jq -cn --arg q "$1" --arg s "$2" --arg v "$3" --arg rc "${4:-}" \
        '{key:$q, seq:$q, stage:$s, kind:"agent", started_ts:"2026-12-13T12:00:00.000Z",
          ended_ts:"2026-12-13T12:05:00.000Z", verdict:$v, rc:(if $rc == "" then null else $rc end)}'
}
_absent() {   # <label> <text> <must-not-hold>
    if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "$2"; else assert_pass "$1"; fi
}
_render() { rsc_render_row "$SD" "$(_row "$@")"; }
_save() { cp "$A"/*-records.json "$SD/saved/"; }
_tail() { local l="${1%%$'\n'*}"; printf '**%s' "${l##* · \*\*}"; }   # from the word on

# The test stage's finding about build's change: it waits on build.
_ch="$(zb_test_change_record "$A" core/flag.sh)"
_fi=""; zb_rec_new_v _fi "$A/test-records.json" test finding TEFAIL "the flag's test fails" \
    "$(jq -cn --arg i "$_ch" '{about: $i, fix: "change"}')" > /dev/null
_save
stage_summary_write "$A/test-summary.md" test fail "1 test fails"
stage_summary_write "$A/build-summary.md" build pass "changed core/flag.sh"

# ── RW1 / RW3 ────────────────────────────────────────────────────────────────
stage_summary_write "$A/design-summary.md" design fail "the design fails 1 check"
r="$(_render 5 design fail)"
assert_contains "[RW1] judged fail, nothing waits on it: finished" "$(_tail "$r")" "**finished** — "
_absent "[RW1] ...its own fail is never shown" "$(_tail "$r")" "**fail"
r="$(_render 6.1.2 test fail)"
assert_contains "[RW3] one record it raised, open: named, with what it waits on" "$(_tail "$r")" "— open: **$_fi**"
assert_contains "[RW3] ...waits on build" "$(_tail "$r")" "(waits on build)"
_absent "[RW3] never 'what failed'" "$r" "what failed"

# ── RW2 ──────────────────────────────────────────────────────────────────────
r="$(_render 6.1.1 build pass)"
assert_contains "[RW2] judged pass, a finding waits on it: failed, naming the id" "$(_tail "$r")" "**failed** — waiting on it: $_fi"
_absent "[RW2] ...its own pass is never shown" "$(_tail "$r")" "**pass"

# ── RW3 several ──────────────────────────────────────────────────────────────
_f2=""; zb_rec_new_v _f2 "$A/test-records.json" test finding TEFAIL "the flag's help test fails" \
    "$(jq -cn --arg i "$_ch" '{about: $i, fix: "change"}')" > /dev/null
_save
r="$(_render 6.2.2 test fail)"
assert_contains "[RW3] several: counted" "$(_tail "$r")" "— open: 2 records"
assert_contains "[RW3] ...folded under open records" "$r" "<summary>open records</summary>"
assert_contains "[RW3] ...each listed" "$r" "$_f2"
_absent "[RW3] never 'what failed'" "$r" "what failed"

# ── RW4 ──────────────────────────────────────────────────────────────────────
assert_contains "[RW4] a try that broke keeps its own word" "$(_tail "$(_render 6.3.1 build error 1)")" "**error rc=1**"
assert_contains "[RW4] one that exited 1 reads failed, never its own fail" "$(_tail "$(_render 6.3.3 build fail 1)")" "**failed rc=1**"
assert_contains "[RW4] ...never its own pass" "$(_tail "$(_render 6.3.4 build pass 1)")" "**failed rc=1**"
assert_contains "[RW4] ...and one that timed out" "$(_tail "$(_render 6.3.2 build timed_out 124)")" "**timed_out rc=124**"

# ── RW6 ──────────────────────────────────────────────────────────────────────
run="$(rsc_render_row "$SD" "$(jq -cn '{key:"6.4.1", seq:"6.4.1", stage:"build", kind:"agent",
    started_ts:"2026-12-13T12:00:00.000Z", verdict:null, summaries:"3"}')")"
assert_contains "[RW6] a running row counts the run's records" "$run" "previous work from 3 stage(s) · 3 of 3 records open"
_absent "[RW6] ...not failing stages" "$run" "failing"

# ── RW7 ──────────────────────────────────────────────────────────────────────
_f3=""; zb_rec_new_v _f3 "$A/test-records.json" test finding TEFAIL "the flag's exit test fails" \
    "$(jq -cn --arg i "$_ch" '{about: $i, fix: "change"}')" > /dev/null
r="$(_render 6.5.1 build pass)"
assert_contains "[RW7] a saved id is named" "$(_tail "$r")" "waiting on it: $_fi, $_f2"
assert_contains "[RW7] ...one not saved yet is counted" "$(_tail "$r")" "1 new record"
_RSC_SNAP_RUN="run-c4"; rsc_render_row "$SD" "$(_row 6.5.1 build pass)" > /dev/null
assert_eq "[RW7] ...and the row is not frozen" "" "${_RSC_SNAP[6.5.1]+frozen}"
_absent "[RW7] ...not named" "$r" "$_f3"
_save

# ── RW5 ──────────────────────────────────────────────────────────────────────
touch -t 202001010000 "$A/test-records.json" "$SD/saved/test-records.json"
r="$(_render 6.6.2 test fail)"
assert_contains "[RW5] a records file restored from an earlier run is shown" "$(_tail "$r")" "— open: 3 records"

# ── RW8 ──────────────────────────────────────────────────────────────────────
cp "$A/test-records.json" "$T/keep.json"; printf '{not json' > "$A/test-records.json"
r="$(_render 6.7.1 build pass)"
assert_contains "[RW8] records that cannot be read: failed" "$(_tail "$r")" "**failed** — "
assert_contains "[RW8] ...saying why" "$(_tail "$r")" "test-records.json"
rsc_render_row "$SD" "$(_row 6.7.1 build pass)" > /dev/null
assert_eq "[RW8] ...and the row is not frozen" "" "${_RSC_SNAP[6.7.1]+frozen}"
_RSC_SNAP_RUN=""
cp "$T/keep.json" "$A/test-records.json"

# ── RW9 ──────────────────────────────────────────────────────────────────────
S0="$T/none"; mkdir -p "$S0/artifacts"
stage_summary_write "$S0/artifacts/lint-summary.md" lint pass "lint clean"
r0="$( unset _TPL_SOURCE_FILE; _TPL_STAGES=(); rsc_render_row "$S0" "$(_row 3 lint pass)")"
assert_contains "[RW9] no records in the run: finished" "$r0" "**finished** — lint clean"

# ── RW10 ─────────────────────────────────────────────────────────────────────
# The engine's own writers make the state (core/state/resume.sh, state_helpers.sh).
# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
init_state "$SD/pipeline-state.json" run-c4 1 > /dev/null 2>&1
for _st in test build; do _update_stage_status "$SD/pipeline-state.json" "$_st" complete > /dev/null 2>&1; done
_zbuild_state_set_stage_verdict "$SD/pipeline-state.json" test fail > /dev/null 2>&1
_zbuild_state_set_stage_verdict "$SD/pipeline-state.json" build pass > /dev/null 2>&1
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh" 2>/dev/null || true
zb_rec_move "$A/test-records.json" test "$_f3" closed > /dev/null
dig="$(_cycle_render_summaries_digest "$SD" 2>/dev/null || true)"
assert_contains "[RW10] the banner counts the run's records: open of all" "$dig" ", 3 of 4 records open)"
_absent "[RW10] ...not failing stages" "$dig" "failing"

# ── RW11 ─────────────────────────────────────────────────────────────────────
_ev() {   # <type> <ts> <data> — the event bus's envelope (core/event-bus): seq and stage at the top
    jq -cn --arg t "$1" --arg ts "$2" --argjson d "$3" \
        '{ts:$ts, run_id:"run-c4", issue:1, type:$t, plugin:"", kind:"", data:$d, schema_version:1, stage:$d.stage, seq:"2"}'
}
for _d in '{"stage":"intake","reason":"no_plugin"}' '{"stage":"intake","verdict":"pass","reason":"stage_open:intake"}' \
          '{"stage":"intake","reason":"contract_violation:missing_reason"}' '{"stage":"intake","rc":"1"}'; do
    _evs="$(_ev plugin.run.start 2026-12-13T12:00:00.000Z '{"stage":"intake","seq":"2"}')"$'\n'"$(_ev stage.fail 2026-12-13T12:01:00.000Z "$_d")"
    printf '%s\n' "$_evs" > "$T/ev.jsonl"
    _m="$(rsc_rows_json "$T/ev.jsonl")"
    r="$(rsc_render_row "$SD" "$(jq -c '.rows[.order[0] | tostring]' <<< "$_m")")"
    assert_contains "[RW11] the engine failed it ($_d): failed" "$(_tail "$r")" "**failed"
    _absent "[RW11] ...never finished ($_d)" "$r" "**finished**"
done

# ── RW12 ─────────────────────────────────────────────────────────────────────
stage_result_write "$A/lint-result.json" fail "1 problem" "{\"findings\":$(printf '%s\n' 'the build left a temp file' | stage_findings_json)}"
r="$(_render 7 lint fail)"
assert_contains "[RW12] a result's findings read found:" "$(_tail "$r")" "**finished** — found: the build left a temp file"
_absent "[RW12] ...never what failed" "$r" "what failed"

# ── RW13 / RW14 ──────────────────────────────────────────────────────────────
_retry_row() {   # <stage> <stage.retry data> — a try closed by the engine's retry event
    printf '%s\n%s\n' "$(_ev plugin.run.start 2026-12-13T12:00:00.000Z "{\"stage\":\"$1\",\"plugin\":\"$1\"}")" \
        "$(_ev stage.retry 2026-12-13T12:01:00.000Z "$2")" > "$T/ev.jsonl"
    _m="$(rsc_rows_json "$T/ev.jsonl")"
    rsc_render_row "$SD" "$(jq -c '.rows[.order[0] | tostring]' <<< "$_m")"
}
stage_result_write "$A/design-result.json" unusable "1 problem" "{\"findings\":$(printf '%s\n' 'the design misses a step' | stage_findings_json)}"
r="$(_retry_row design '{"stage":"design","outcome":"unusable","try":"2","of":"2","rc":"1"}')"
assert_contains "[RW13] a try that broke and runs again keeps its word and exit code" "$(_tail "$r")" "**unusable rc=1**"
_absent "[RW13] ...never finished" "$r" "**finished**"
r="$(_retry_row build '{"stage":"build","outcome":"complete","try":"2","of":"2","rc":"0"}')"
assert_contains "[RW14] a try run again for a finding waiting on it: failed" "$(_tail "$r")" "**failed** — waiting on it: $_fi"

# ── RW15 ─────────────────────────────────────────────────────────────────────
_runrow="$(jq -cn '{key:"9.1", seq:"9.1", stage:"build", kind:"agent", started_ts:"2026-12-13T12:00:00.000Z", verdict:null, summaries:"2"}')"
_n15="$( (
    unset ZBUILD_RECORDS_MAKERS; _IR_INDEX_KEY=""
    rsc_records_warm "$SD" 2>/dev/null
    # The setup's own work, counted from here on: the makers list and the index.
    eval "_c15_$(declare -f zb_records_makers_v)"; eval "_c15_$(declare -f manifest_graph_get_outputs)"
    zb_records_makers_v() { printf 'm\n' >> "$T/c15"; _c15_zb_records_makers_v "$@"; }   # determinism-ok: counts calls, then runs the real one
    manifest_graph_get_outputs() { printf 'i\n' >> "$T/c15"; _c15_manifest_graph_get_outputs "$@"; }   # determinism-ok: counts calls, then runs the real one
    : > "$T/c15"
    for _i in 1 2 3; do ( rsc_render_row "$SD" "$_runrow" > "$T/r15" ); done
    printf '%s|%s' "$(grep -c . "$T/c15")" "$(<"$T/r15")" ) )"
assert_eq "[RW15] a refresh after the warm-up builds neither the makers nor the index again" "0" "${_n15%%|*}"
assert_contains "[RW15] ...and still counts the records" "${_n15#*|}" "records open"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
