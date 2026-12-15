#!/usr/bin/env bash
# tests/unit/design-check-instead-test.sh — a refused SPEC part names what a
# test could observe instead, and a requirement nothing could observe stops
# the run for the issue's owner (#2565, ADR-073 §5).
#
# Why: on #1764 runs 43959139598 and 44090911022 design's check refused every
# wording of DSCLA-10 ("what a file contains", "how a test checks") without
# saying what would be accepted; design flipped wordings until it ran out of
# tries, though "the event is emitted with no unknown-event warning" was there.
#
# #2569 (ADR-073 §5): INSTEAD became ACCEPTED IF, which every refusal carries;
# an old INSTEAD is still read as ACCEPTED IF.
# I1 [change] the check's prompt asks, on an untestable or how finding, what a
#             test could observe instead (its ACCEPTED IF), and for a
#             requirement nothing could observe, check: none
# I2 [change] an untestable finding with ACCEPTED IF is taken, and reaches
#             design in its records (#2678: design's records)
# I3 [change] an untestable or how finding with no ACCEPTED IF cannot be used,
#             and the re-ask says so
# I7 [change] (#2467 J5) untestable is only for a Then or an And, duplicate only
#             for a When: another line is asked again, then left out
# I4 [change] a none finding about a requirement is taken, not refused
# I5 [change] a requirement found none ends design `fail` (audit C3: no stage
#             stops the run itself; its finding waits on intake), its reason
#             naming the requirement and why, for the issue's owner
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "a refused part names what would be accepted; none stops the run (#2565)"
setup_test_env "design-check-instead"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

# ── I1–I4: the check's answer, read ──────────────────────────────────────────
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-check-instead" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-078)
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e
_P_FILE="$TEST_TEMP_DIR/prompt.txt"
route_to_model() { printf '%s' "$2" >> "$_P_FILE"; printf '%s' "$_REPLY"; return 0; }
XR="$TEST_TEMP_DIR/repo"; mkdir -p "$XR"; export _DESIGN_BASE_DIR="$XR"
DESIGN='DSCLAI: proposed — a refused claim is reported
type: spec
tag: code
requirements: RQCLAM-1
parts: When: a run starts on an issue another runner holds
parts: Then: the run stops
parts: And: pipeline.refused.claimed is registered in config/event-schema.json'
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req/artifacts" '{"requirements":[{"id":"RQCLAM-1","text":"a refused claim is reported as an event"}]}')"
_run() { : > "$_P_FILE"; _REPLY="$1"; REC="$(zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$DESIGN")"
    ZBUILD_REPO_ROOT="$XR" _design_validate "$REC" "$RF" "" "" "" T2
    FX="$(jq -r '[.records[] | select(.kind == "finding" and .state == "open") | "\(.fields.check)|\(.text)"] | join("\n")' "$REC" 2>/dev/null)"; }
_f() { printf '\n\nDSCHCK: open — %s\ncheck: %s\nabout: %s\nquote: %s' "$1" "$2" "$3" "$4"; }
OK=$'RQCLAM-1: holds — covered by DSCLAI-1'

print_test_section "I1: the prompt asks what would be accepted"
_run "$OK"$'\n\nDSCLAI-1: holds — it holds'
_P="$(tr -s '[:space:]' ' ' < "$_P_FILE")"
assert_contains "[I1] an untestable or how finding names what a test could observe instead" "$_P" \
    "For untestable or how, ACCEPTED IF is what a test could observe after the When for the same requirement."
assert_contains "[I1] ...and a requirement nothing could observe is none" "$_P" \
    "When nothing a test could observe would show a requirement met, no SPEC can cover it and the issue must be fixed by its owner: check: none"

print_test_section "I2/I3: ACCEPTED IF reaches design, and is required"
_run "$OK$(_f "And: it is what a file contains — ACCEPTED IF: pipeline.refused.claimed is emitted with no unknown-event warning" untestable DSCLAI-1 "is registered in config/event-schema.json")"
assert_eq "[I2] the untestable finding with ACCEPTED IF is taken" "" "$_DESIGN_VAL_OUTCOME"
assert_contains "[I2] ...design's finding names what a test could observe instead" "$FX" \
    "validator:untestable|And: it is what a file contains — ACCEPTED IF: pipeline.refused.claimed is emitted with no unknown-event warning"
_run "$OK$(_f "And: it is what a file contains" untestable DSCLAI-1 "is registered in config/event-schema.json")"
assert_eq "[I3] an untestable finding with no ACCEPTED IF cannot be used" "unusable" "$_DESIGN_VAL_OUTCOME"
assert_contains "[I3] ...and the re-ask says so" "$(cat "$_P_FILE")" "DSCHCK says no ACCEPTED IF"
_run "$OK$(_f "Then: it says how" how DSCLAI-1 "the run stops for it")"
assert_eq "[I3] a how finding with no ACCEPTED IF cannot be used" "unusable" "$_DESIGN_VAL_OUTCOME"

print_test_section "I7: untestable on a Then, duplicate on a When"
_run "$OK$(_f "When: it is what a file contains — ACCEPTED IF: the event is emitted" untestable DSCLAI-1 "a run starts on an issue")"
assert_eq "[I7] untestable on a When: asked again, then the check is unusable" "unusable" "$_DESIGN_VAL_OUTCOME"
assert_contains "[I7] ...the re-ask says so" "$(cat "$_P_FILE")" "untestable is only for a Then or an And"
_run "$OK$(_f "Then: another SPEC has this action — ACCEPTED IF: one SPEC has it" duplicate DSCLAI-1 "the run stops")"
assert_eq "[I7] duplicate on a Then: asked again, then the check is unusable" "unusable" "$_DESIGN_VAL_OUTCOME"

print_test_section "I4: none is read"
_run $'DSCLAI-1: holds — it holds'"$(_f "nothing anyone could observe shows an event is reported well — ACCEPTED IF: the requirement names the event a test can see" none RQCLAM-1 "a refused claim is reported as an event")"
assert_eq "[I4] a requirement found none is taken" "" "$_DESIGN_VAL_OUTCOME"
assert_contains "[I4] ...kept as a finding about the requirement" "$FX" "validator:none|nothing anyone could observe"

# ── I5: none stops the run ───────────────────────────────────────────────────
print_test_section "I5: none stops design misconfigured"
FIX="$TEST_TEMP_DIR/fix"; ART="$FIX/state/artifacts"; mkdir -p "$ART"
git -C "$FIX" init -q >/dev/null 2>&1
printf 'scope: all\n' > "$FIX/state/scope-manifest.md"
zb_test_stage_index "$FIX/state/stage-inputs.json" "intake_records=$RF"
DRAFT="$DESIGN"$'\n\nDSWIRE: proposed — the runner\ntype: wiring\nfiles: none'
( export ZBUILD_CURRENT_STAGE=design; source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
  route_to_model() {
      if [[ "$2" == *"You are checking whether a DESIGN"* ]]; then
          printf '%s\n' 'DSCLAI-1: holds — it holds' '' 'DSCHCK: open — nothing anyone could observe shows an event is reported well — ACCEPTED IF: the requirement names the event a test can see' 'check: none' 'about: RQCLAM-1' 'quote: a refused claim is reported as an event'
          return 0
      fi
      printf '%s\n' "$DRAFT"; return 0
  }
  _route_loop_close_final_banner() { return 0; }
  export ZBUILD_REPO_ROOT="$FIX" ZBUILD_STAGE_INPUTS="$FIX/state/stage-inputs.json" DRAFT
  _design_stage_run_inner "$FIX/state/scope-manifest.md" "$ART" ) >/dev/null 2>&1
assert_eq "[I5] design ends fail, stopping nothing itself (audit C3)" "fail" "$(jq -r '.outcome // empty' "$ART/design-verdict.json" 2>/dev/null)"
_reason="$(jq -r '.data.reason // .reason // empty' "$ART/design-verdict.json" 2>/dev/null)"
assert_contains "[I5] ...naming the requirement" "$_reason" "RQCLAM-1"
assert_contains "[I5] ...and why no test can observe it" "$_reason" "nothing anyone could observe shows an event is reported well"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
