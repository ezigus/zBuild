#!/usr/bin/env bash
# build-reply-form-test.sh — build answers each design step and each finding
# for it in the one record reply form, through the one take (#2677, #2678,
# ADR-077 §8; decided with the user 2026-12-06: every rebuilt stage in the new
# shape).
#
# BR1 [change] design's steps are design's step records: build's prompt lists
#              each by its id, with its areas
# BR2 [change] build's reply file in the record form makes a change record of
#              build's for a step (step:, quote:), and answers a finding another
#              stage raised for it (fixed, with its quote; not-mine with kinds:,
#              which re-points it); no ANSWER line is read
# BR3 [change] build's rules: a change record names a design step, one a step;
#              a done one quotes its line or says not needed — asked again once
#              (the call run again), then unusable
# BR4 [change] the step check reads the change records: a step with none is a
#              finding of build's; a quote that is no line this branch added in
#              the step's areas is one; a done one is judged by build's check
#              call, which notes it (holds) — not judged again until it changes
#              — or raises a finding about it, which keeps the try from passing
# BR5 [change] a file no step's areas hold and no quote of build's names is a
#              finding of build's (the trace check)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
setup_test_env "build-reply-form"
export ZBUILD_RUN_ID="build-reply-form" ZBUILD_STAGE_TRY=1 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
set +e

R="$TEST_TEMP_DIR/repo"; A="$TEST_TEMP_DIR/art"; mkdir -p "$R/scripts" "$A"
( cd "$R" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'main() { :; }\n' > scripts/zbuild && git add -A && git commit -q -m base
  git checkout -q -b feature && printf 'main() { :; }\nflag="$1"\n' > scripts/zbuild && printf 'x=1\n' > scripts/other.sh ) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$R" ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse main)"
D="$(zb_test_design "$A" $'DSFLAG: proposed — the flag is read\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: run with --flag 7\nparts: Then: 7 is kept\n\nDSSTEP: proposed — read --flag in the argument loop\ntype: step\nareas: scripts/zbuild\nserves: DSFLAG-1\n\nDSWIRE: proposed — the CLI\ntype: wiring\nfiles: scripts/zbuild')"
REC="$A/build-records.json"; RF="$TEST_TEMP_DIR/build-reply.txt"; PF="$TEST_TEMP_DIR/prompt.txt"
# test-author raises a finding for build, by its own writer.
_tf=""; ( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _tf "$A/test-author-records.json" test-author finding TAFAIL "the flag test fails on the new code" '{"kinds": ["change"]}' >/dev/null )
_rec() { jq -r "$1" "$REC" 2>/dev/null; }
_take() {   # <reply> [re-ask reply] — the call already ran and wrote <reply>; a re-ask writes the second
    printf '%s\n' "$1" > "$RF"; printf 'the prompt\n' > "$PF"
    _RE="${2:-$1}"; route_to_model_loop() { printf '%s\n' "$_RE" > "$RF"; printf 'x\n' >> "$TEST_TEMP_DIR/reasks"; return 0; }
    : > "$TEST_TEMP_DIR/reasks"
    _BUILD_REPLY_FILE="$RF" _build_take "$R" "$A" "$PF" T2; printf '%s|%s' "$?" "${_BUILD_TAKE_FAIL:-}"
}

# ── BR1 ──────────────────────────────────────────────────────────────────────
_build_steps_load "$D"
_l=""; _build_steps_list_v _l
assert_eq "[BR1] each design step by its id, with its areas" $'DSSTEP-1: read --flag in the argument loop\n   areas: scripts/zbuild' "${_l%$'\n'}"

# ── BR2 / BR3 ────────────────────────────────────────────────────────────────
_r="$(_take 'ANSWER TAFAIL-1: done — fixed it' $'BUSTEP: done — read the flag\nstep: DSSTEP-1\nquote: scripts/zbuild | flag="$1"\n\nTAFAIL-1: fixed — the flag is kept now\nquote: scripts/zbuild | flag="$1"')"
assert_eq "[BR2] an ANSWER line is a form problem: the call is run again once; the record-form reply is written" "0||1" "$_r|$(grep -c x "$TEST_TEMP_DIR/reasks")"
assert_eq "[BR2] a change record of build's for the step, its quote" 'BUSTEP-1|done|DSSTEP-1|scripts/zbuild | flag="$1"' \
    "$(_rec '.records[] | select(.kind == "change") | "\(.id)|\(.state)|\(.fields.step)|\(.fields.quote)"')"
assert_eq "[BR2] its answer to the finding raised for it, with its quote" 'fixed|scripts/zbuild | flag="$1"' "$(_rec '[.answers[] | select(.id == "TAFAIL-1")][0] | "\(.state)|\(.quote)"')"
_r="$(_take $'BUSTEP: done — again\nstep: DSSTEP-1\nquote: scripts/zbuild | flag="$1"' $'BUNOPE: done — nothing\nstep: DSNONE-1')"
assert_eq "[BR3] a second record for a step, then one naming no step: unusable" "1|unusable" "$_r"
_take $'BUSTEP-1: done — read the flag, kept in flag\nquote: scripts/zbuild | flag="$1"' > /dev/null

# ── BR4 ──────────────────────────────────────────────────────────────────────
: > "$TEST_TEMP_DIR/judged"
route_to_model() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; printf '%s\n' "$_JUDGE"; }
_JUDGE='BUSTEP-1: done — holds'
_build_steps_check "$R" "$A" T2
assert_eq "[BR4] a done step whose quote is a line this branch added: judged once, noted holds; no finding" "1|0|0" \
    "$(grep -c x "$TEST_TEMP_DIR/judged")|${#_BUILD_STEP_FINDINGS[@]}|$_BUILD_STEP_VAL"
_build_steps_check "$R" "$A" T2
assert_eq "[BR4] ...not judged again until it changes" "1" "$(grep -c x "$TEST_TEMP_DIR/judged")"
_take $'BUSTEP-1: done — read it again\nquote: scripts/zbuild | main() { :; }' > /dev/null
_build_steps_check "$R" "$A" T2
assert_contains "[BR4] a quote that is no line this branch added is a finding of build's" "${_BUILD_STEP_FINDINGS[*]:-}" "BUSTEP-1's quote is no line this branch added in scripts/zbuild"
_take $'BUSTEP-1: done — read it once more\nquote: scripts/zbuild | flag="$1"' > /dev/null
_JUDGE=$'BUCHCK: open — the line keeps the flag but the step reads it in the argument loop — ACCEPTED IF: the flag is read in the argument loop\nabout: BUSTEP-1'
_build_steps_check "$R" "$A" T2
assert_eq "[BR4] the check call's finding about it keeps the try from passing" "1|open|validator:step|BUSTEP-1" \
    "$_BUILD_STEP_VAL|$(_rec '[.records[] | select(.kind == "finding" and .fields.check == "validator:step")][0] | "\(.state)|\(.fields.check)|\(.fields.about[0])"')"
D2="$(zb_test_design "$A" $'DSSEC: proposed — print it\ntype: step\nareas: scripts/zbuild\nserves: DSFLAG-1')"
_build_steps_load "$D2"; _build_steps_check "$R" "$A" T2
assert_contains "[BR4] a step with no change record of build's is a finding" "${_BUILD_STEP_FINDINGS[*]:-}" "step DSSEC-1 has no change record of yours"

# ── BR5 ──────────────────────────────────────────────────────────────────────
_BUILD_STEP_FINDINGS=(); _BUILD_STEP_ABOUT=()
artifact_dir="$A" _build_trace_check $'scripts/zbuild\nscripts/other.sh' "$R"
assert_eq "[BR5] a file no step holds and no quote names is a finding; one a step holds is not" "1|yes" \
    "${#_BUILD_STEP_FINDINGS[@]}|$([[ "${_BUILD_STEP_FINDINGS[0]:-}" == *scripts/other.sh* ]] && echo yes || echo no)"

print_test_results
exit $((FAIL > 0))
