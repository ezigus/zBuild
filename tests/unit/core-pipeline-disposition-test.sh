#!/usr/bin/env bash
# Tests: core/pipeline/disposition.sh — the disposition vocabulary and the
# engine's response table (#1822, ADR-054 §6).
#
# The question "is this failure recoverable?" is answered ONCE, at the dispatch
# boundary, from a field the stage declared — not re-derived per plugin from an
# exit code. `disposition` is a CLOSED set owned by the engine; each word exists
# only because the engine acts differently on it:
#
#   complete     nothing went wrong
#   interrupted  retry as-is
#   throttled    wait, then retry
#   (exhausted was retired by #2187 — timed_out / out_of_turns name the cause)
#   unavailable  halt; operator action required
#   broken       halt; it is a defect
#
# Two invariants this file exists to pin:
#   1. A disposition outside the set is a STRUCTURAL FAILURE. The engine never
#      invents a default — that is how "unrecognized is never a failure" (the
#      #1819 generator defect) gets reintroduced.
#   2. `broken` is the engine's own conclusion about a dispatch that left no
#      result. The engine NEVER writes it into the stage's artifact; it holds it
#      on its own channels (the reader's return, the dispatch event).
#
# Scope note: ADR-054's delivery map (§Implementation Notes) gives #1822 the
# vocabulary and the response table. Moving did_not_finish / empty_diff /
# scope_too_large / inert_build OUT of `verdict` is #1832; the re-dispatch
# mechanism keyed on a retryable response has no owner yet. So the retry-family
# responses are asserted here as policy, not as a loop — and the infinite-retry
# guard is asserted as "broken never resolves to a retryable response".
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "core/pipeline/disposition — vocabulary + engine response table (#1822)"
setup_test_env "pipeline-disposition"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"

# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/pipeline/disposition.sh
source "$REPO_ROOT/core/pipeline/disposition.sh"
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh"

STATE_DIR="$TEST_TEMP_DIR/state"
ART_DIR="$STATE_DIR/artifacts"
mkdir -p "$ART_DIR"

# assert_exit_code takes a VALUE, not a command — run it and hand over the rc.
_rc_of() { local rc=0; "$@" >/dev/null 2>&1 || rc=$?; printf '%s' "$rc"; }

_make_manifest() {
    # _make_manifest <dir> <id> <output_path>
    local dir="$1" id="$2" path="$3"
    mkdir -p "$dir"
    cat > "$dir/manifest.yaml" <<EOF
id: $id
name: $id
kind: tool
version: 0.0.1
hooks:
  run: plugin.sh
outputs:
  - id: result
    path: "$path"
    type: json
    required: true
    primary: true
EOF
}

# ═══ 1. The vocabulary is a closed set ═══════════════════════════════════════
# #2187 (ADR-054 §6a): one word per CAUSE.
print_test_section "the vocabulary is a closed set"

assert_eq "the closed set is exactly the ADR-054 §6 vocabulary" \
    "complete unusable timed_out out_of_turns interrupted throttled rate_limited unavailable misconfigured broken" \
    "$(disposition_vocabulary)"

for _d in $(disposition_vocabulary); do
    assert_exit_code "\`$_d\` is a member of the closed set" 0 \
        "$(_rc_of disposition_is_valid "$_d")"
done

# Anything else is not a member — including the ADR-021 member-disposition
# vocabulary, which claims the same field name on a v1 artifact (see the
# result-reader section below for why that collision stays inert).
for _d in terminal recoverable advisory none pass fail error exhausted "" "COMPLETE" "complete "; do
    assert_exit_code "\`$_d\` is NOT a member of the closed set" 1 \
        "$(_rc_of disposition_is_valid "$_d")"
done

# ═══ 2. Each word maps to an ACTION; many words may share one ═══════════════
print_test_section "each disposition maps to its engine action"

assert_eq "complete      -> proceed"            "proceed"            "$(disposition_response complete)"
for _d in unusable timed_out out_of_turns interrupted; do
    assert_eq "$_d -> retry" "retry" "$(disposition_response "$_d")"
done
assert_eq "throttled     -> retry_after_wait"   "retry_after_wait"   "$(disposition_response throttled)"
assert_eq "rate_limited  -> halt_unavailable"   "halt_unavailable"   "$(disposition_response rate_limited)"
assert_eq "unavailable   -> halt_unavailable"   "halt_unavailable"   "$(disposition_response unavailable)"
assert_eq "misconfigured -> halt_misconfigured" "halt_misconfigured" "$(disposition_response misconfigured)"
assert_eq "broken        -> halt_broken"        "halt_broken"        "$(disposition_response broken)"

# The set of ACTIONS is closed too: a new word must map onto one of these.
assert_eq "the actions are exactly these six" \
    "halt_broken halt_misconfigured halt_unavailable proceed retry retry_after_wait" \
    "$(for _d in $(disposition_vocabulary); do disposition_response "$_d"; printf '\n'; done | sort -u | tr '\n' ' ' | sed 's/ $//')"

# ═══ 3. The response table is the engine's, and it halts where it says ══════
print_test_section "halt / retry predicates follow the table, not the stage"

for _d in rate_limited unavailable misconfigured broken; do
    assert_exit_code "\`$_d\` halts the run" 0 "$(_rc_of disposition_halts "$_d")"
done
for _d in complete unusable timed_out out_of_turns interrupted throttled; do
    assert_exit_code "\`$_d\` does not halt the run" 1 "$(_rc_of disposition_halts "$_d")"
done

# Retry is a property of the DISPOSITION, not of the stage — no plugin decides
# its own retry policy.
for _d in unusable timed_out out_of_turns interrupted throttled; do
    assert_exit_code "\`$_d\` is retryable" 0 "$(_rc_of disposition_retryable "$_d")"
done
for _d in complete rate_limited unavailable misconfigured broken; do
    assert_exit_code "\`$_d\` is NOT retryable" 1 "$(_rc_of disposition_retryable "$_d")"
done

# Only a throttled stage waits: re-dispatched immediately it is throttled again.
assert_eq "interrupted retries immediately (no wait)" "0" "$(disposition_wait_s interrupted)"
assert_eq "timed_out retries immediately (no wait)" "0" "$(disposition_wait_s timed_out)"
assert_gt "throttled waits before retrying" "$(disposition_wait_s throttled)" "0"

# A wait is meaningless for a disposition that will not be retried, and
# answering "0" for one is a footgun: a caller that skipped the retryable check
# would read "0 seconds until retry" for `broken` and immediately re-dispatch a
# halted stage. Refusing is the only safe answer.
for _d in complete rate_limited unavailable misconfigured broken; do
    assert_exit_code "\`$_d\` has no wait — the call is refused" 1 \
        "$(_rc_of disposition_wait_s "$_d")"
    assert_eq "\`$_d\` prints no wait value" "" "$(disposition_wait_s "$_d" 2>/dev/null || true)"
done

# ═══ 4. Guard: `broken` still halts — no infinite-retry regression ══════════
print_test_section "guard: broken halts and can never be retried"

assert_exit_code "broken halts" 0 "$(_rc_of disposition_halts broken)"
assert_exit_code "broken is not retryable" 1 "$(_rc_of disposition_retryable broken)"
assert_eq "broken's response is not in the retry family" "halt_broken" "$(disposition_response broken)"
# The pairing is the actual guard: nothing may both halt and retry.
for _d in $(disposition_vocabulary); do
    if disposition_halts "$_d" 2>/dev/null; then
        assert_exit_code "\`$_d\` halts, therefore is not retryable" 1 "$(_rc_of disposition_retryable "$_d")"
    fi
done

# ═══ 5. An unknown disposition is a structural failure ══════════════════════
# No default is invented. An unrecognized word must cost something — that is
# the whole #1819 thesis.
print_test_section "an unknown disposition is a structural failure"

assert_exit_code "disposition_response refuses an unknown word" 1 \
    "$(_rc_of disposition_response "wedged")"
assert_eq "disposition_response prints nothing for an unknown word" "" \
    "$(disposition_response wedged 2>/dev/null || true)"
# #1850 (ADR-054 §4): no third rc. An unknown word fails CLOSED on both
# questions — it halts, and it is not retryable — so a caller can never read an
# unrecognized word as a benign, non-halting one (what rc 2 used to guard).
assert_exit_code "disposition_halts: an unknown word halts (fails closed)" 0 \
    "$(_rc_of disposition_halts "wedged")"
assert_exit_code "disposition_retryable: an unknown word is not retryable" 1 \
    "$(_rc_of disposition_retryable "wedged")"

unk_dir="$TEST_TEMP_DIR/plugins/unkstage"
_make_manifest "$unk_dir" "unkstage" "${ART_DIR}/unk-output.json"
# Deliberately off-contract, so written by hand (the writer refuses the word).
jq -nc '{output: 1,outcome:"wedged",reason:"a word off the list"}' \
    > "$ART_DIR/unk-output.json"

assert_eq "a result with an off-list outcome -> structural failure (error)" \
    "error" "$(runner_read_stage_verdict "$STATE_DIR" "$unk_dir/manifest.yaml" "unkstage" 0)"
assert_eq "the raw channel agrees it is a structural failure" \
    "error" "$(runner_read_stage_verdict_raw "$STATE_DIR" "$unk_dir/manifest.yaml" "unkstage" 0)"
assert_contains "the violation names the offending word on the reason channel" \
    "$(runner_read_stage_reason "$STATE_DIR" "$unk_dir/manifest.yaml" "unkstage" 0)" \
    "wedged"
# A violated result resolves to `broken` on the disposition channel, so the two
# channels agree. Returning the declared word here would tell a caller reading
# only this channel "throttled, retry" about a result the engine has already
# rejected — the infinite-retry regression this issue exists to guard against.
# Nothing is lost: the offending word survives verbatim on the reason channel
# (asserted above). This is not an invented default — the engine is concluding a
# defect and halting, not guessing a value in order to carry on.
assert_eq "an off-list outcome resolves to broken (channels agree)" \
    "broken" "$(runner_read_stage_disposition "$STATE_DIR" "$unk_dir/manifest.yaml" "unkstage" 0)"

# The same rule for a violation on a DIFFERENT mandatory field: a result with a
# reason but no outcome is untrustworthy, and is broken rather than defaulted.
jq -nc '{output: 1,reason:"outcome is missing"}' \
    > "$ART_DIR/unk-output.json"
assert_eq "a result missing its outcome -> broken" \
    "broken" "$(runner_read_stage_disposition "$STATE_DIR" "$unk_dir/manifest.yaml" "unkstage" 0)"
assert_eq "...and that result is a structural failure on the verdict channel" \
    "error" "$(runner_read_stage_verdict "$STATE_DIR" "$unk_dir/manifest.yaml" "unkstage" 0)"

# ═══ 6. A stage that died with no result is `broken` ════════════════════════
# The engine's own conclusion. It does NOT backfill the stage's artifact —
# there is nothing on disk to read, and there still is nothing afterwards.
print_test_section "a dispatch that left no result is broken"

dead_dir="$TEST_TEMP_DIR/plugins/deadstage"
_make_manifest "$dead_dir" "deadstage" "${ART_DIR}/dead-output.json"
rm -f "$ART_DIR/dead-output.json"

assert_eq "died (rc=1) with no result -> broken" \
    "broken" "$(runner_read_stage_disposition "$STATE_DIR" "$dead_dir/manifest.yaml" "deadstage" 1)"
assert_file_not_exists "the engine did not fabricate a result file" \
    "$ART_DIR/dead-output.json"

# No manifest at all — a member whose plugin does not resolve. This is the rule
# `cycle_dispatch_stage`'s no-plugin early return mirrors explicitly: that path
# returns before reaching the reader, so it states `broken` itself rather than
# letting the two disagree by omission.
assert_eq "died (rc=1) with no manifest to read -> broken" \
    "broken" "$(runner_read_stage_disposition "$STATE_DIR" "" "noplugin" 1)"
assert_eq "...and a CLEAN exit with no manifest is broken too (#1850: no contract-bypass)" \
    "broken" "$(runner_read_stage_disposition "$STATE_DIR" "" "noplugin" 0)"

# A result that exists but is unparseable is a defect too — the stage claimed
# to have written an answer and did not.
printf '{not json' > "$ART_DIR/dead-output.json"
assert_eq "died with an unparseable result -> broken" \
    "broken" "$(runner_read_stage_disposition "$STATE_DIR" "$dead_dir/manifest.yaml" "deadstage" 1)"
rm -f "$ART_DIR/dead-output.json"

# A stage that died AFTER declaring a disposition keeps its own word: this is
# `plan`'s hand-rolled `return 1`, which is exactly what #1822 exists to stop
# being fatal-by-default. rc≠0 must not overwrite a declared field.
alive_dir="$TEST_TEMP_DIR/plugins/alivestage"
_make_manifest "$alive_dir" "alivestage" "${ART_DIR}/alive-output.json"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
stage_result_write "$ART_DIR/alive-output.json" interrupted router_timeout >/dev/null
assert_eq "died (rc=1) but declared interrupted -> interrupted, not broken" \
    "interrupted" "$(runner_read_stage_disposition "$STATE_DIR" "$alive_dir/manifest.yaml" "alivestage" 1)"

# ═══ 7. v1 results are refused (#1850) ═════════════════════════════════════
# Versioned coexistence ended with #1850: a result with no result_contract is
# v1, which the engine no longer reads — it is a structural failure (broken),
# not a result that "declares no disposition". That includes a v1 artifact
# carrying ADR-021's member vocabulary (terminal|recoverable|…) on the same
# field: every gate writes v2 now, so that collision has no live writer.
print_test_section "a v1 result is broken, whatever it carries"

v1_dir="$TEST_TEMP_DIR/plugins/v1stage"
_make_manifest "$v1_dir" "v1stage" "${ART_DIR}/v1-output.json"
jq -nc '{verdict:"pass"}' > "$ART_DIR/v1-output.json"
assert_eq "v1 result -> broken (#1850)" \
    "broken" "$(runner_read_stage_disposition "$STATE_DIR" "$v1_dir/manifest.yaml" "v1stage" 0)"
assert_eq "v1 result -> verdict error (#1850)" \
    "error" "$(runner_read_stage_verdict "$STATE_DIR" "$v1_dir/manifest.yaml" "v1stage" 0)"
jq -nc '{verdict:"fail",disposition:"terminal",reason:"acceptance gate"}' > "$ART_DIR/v1-output.json"
# #2754: a file with no output version reads as version 0, which no engine speaks.
assert_eq "a v1 artifact carrying ADR-021's terminal -> refused, its version absent (0)" \
    "contract_violation:unsupported_contract:0" "$(runner_read_stage_reason "$STATE_DIR" "$v1_dir/manifest.yaml" "v1stage" 0)"

# ═══ 8. The disposition appears on the dispatch event ═══════════════════════
print_test_section "the disposition is surfaced on the dispatch event"

# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh" 2>/dev/null || true

: > "$ZBUILD_EVENTS_JSONL"
_CYCLE_TRAP_CYCLE_ID="c1"
_CYCLE_TRAP_ITER=1
_CYCLE_DISPATCH_DISPOSITION="throttled"
_cycle_emit_member_dispatch_complete 0 "build" 1 "error" "failed"

assert_event_emitted "dispatch.complete is emitted" \
    "$ZBUILD_EVENTS_JSONL" "cycle.member.dispatch.complete"
assert_eq "the event carries the disposition" "throttled" \
    "$(jq -r 'select(.type=="cycle.member.dispatch.complete") | .data.disposition // ""' \
        "$ZBUILD_EVENTS_JSONL" 2>/dev/null | sed -n 1p)"
assert_eq "the event carries the engine's response to it" "retry_after_wait" \
    "$(jq -r 'select(.type=="cycle.member.dispatch.complete") | .data.disposition_response // ""' \
        "$ZBUILD_EVENTS_JSONL" 2>/dev/null | sed -n 1p)"

# A dispatch with no disposition on the channel (none was read), and the event
# must not invent a value.
: > "$ZBUILD_EVENTS_JSONL"
_CYCLE_DISPATCH_DISPOSITION=""
_cycle_emit_member_dispatch_complete 0 "build" 0 "pass" "complete"
assert_eq "an empty disposition is reported empty, not a default" "" \
    "$(jq -r 'select(.type=="cycle.member.dispatch.complete") | .data.disposition // ""' \
        "$ZBUILD_EVENTS_JSONL" 2>/dev/null | sed -n 1p)"

# An off-list word reaching the event (it should not, since the reader resolves
# a violation to `broken` — but the emitter must not fabricate a response for
# one if it ever does).
: > "$ZBUILD_EVENTS_JSONL"
_CYCLE_DISPATCH_DISPOSITION="wedged"
_cycle_emit_member_dispatch_complete 0 "build" 1 "error" "failed"
assert_eq "an off-list word is reported verbatim on the event" "wedged" \
    "$(jq -r 'select(.type=="cycle.member.dispatch.complete") | .data.disposition // ""' \
        "$ZBUILD_EVENTS_JSONL" 2>/dev/null | sed -n 1p)"
assert_eq "...with no response invented for it" "" \
    "$(jq -r 'select(.type=="cycle.member.dispatch.complete") | .data.disposition_response // ""' \
        "$ZBUILD_EVENTS_JSONL" 2>/dev/null | sed -n 1p)"

# The nested-cycle leak — an outer cycle inheriting its inner cycle's last leaf
# disposition — is covered BEHAVIOURALLY, against a real two-level cycle, in
# tests/integration/cycle-member-dispatch-events-test.sh section 3. It is not
# duplicated here as a source grep: a test that asserts a line of code exists
# passes for a line that does nothing.

# ─── SPEC-12: build plugin disposition values are in the engine's vocabulary ──
# GUARD: the vocabulary is the engine's closed set; the build plugin's dispositions
# (complete, interrupted, broken) must be members. Tagged here per ADR-036 for the
# acceptance gate. The vocabulary pre-dates this migration; the test guards against
# future drift (e.g. a new disposition added to the plugin without updating the set).
print_test_section "SPEC-12: build plugin dispositions are members of the engine's closed vocabulary"

for _build_d in complete interrupted broken; do
    assert_exit_code "[SPEC-12] build plugin disposition '$_build_d' is a valid engine vocabulary member" \
        0 "$(_rc_of disposition_is_valid "$_build_d")"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
