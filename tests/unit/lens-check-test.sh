#!/usr/bin/env bash
# tests/unit/lens-check-test.sh — every lens finding names what makes it happen,
# and a separate call tries to knock each lens's findings down before any
# reaches a stage that fixes code (#2552, ADR-069, ADR-067 §6, ADR-054 §8).
#
# Why: on #1700 run 43663836927, 10 of 15 lens findings quoted a real line but
# described a case that cannot happen ("if the load guard is pre-set…"). The
# quote check proves the line, not the claim, and only the lens judged its own.
#
# K1 [change] a finding with no trigger is asked again; still none, it costs
#             only itself: kept, and the lens fails on it (#2598)
# K2 [change] the routed finding shows its trigger
# K3 [change] a lens with findings makes one check call, given each finding's
#             file, severity, message, trigger and quote; none without findings
# K4 [change] a finding overturned with a quote found in the code is not
#             routed (#2679: its record is overturned, with why), and does not
#             fail the lens
# K5 [change] a finding knocked down with a quote not in the code stands; the
#             check that gives it no other answer leaves the lens unusable
# K6 [change] the check call runs as quality-assurance: a map element's persona
#             is its main call's only
# K7 [change] (#2584) the check keeps no answer: the same findings on the same
#             change are checked again
# K8 [change] the lens is asked for each problem it can say what makes happen,
#             with the code that shows it
# K9 [change] a knock-down that quotes the finding's own line shows nothing:
#             the finding stands (lens review on #2552)
# K10 [change] a finding knocked down is named, with why, in the lens's summary
#             — a person sees what no stage is sent
# K11 [change] a knock-down quote must be a whole line of the file, and not
#             overlap the finding's own: a fragment like "return 0" shows nothing
# K12 [change] a check call cut short by a signal or its turn limit ends the
#             lens interrupted / out_of_turns, as the lens's own call does
# K13 [change] a trigger that is filler ("unknown", "n/a") is no trigger
# K14 [change] a knock-down whose line the model wrapped is read whole
# K15 [change] a knock-down with no quote is asked again, not read as confirmed
# K20 [change] the lens is given the rules its check judges a finding by,
#              word for word the check's (ADR-067 §7)
# K17 [change] (#2556, #2569, #2679) a finding the code must fix names the
#              change, one a test must fix names the test: each reaches its stage
# K18 [change] (review on #2556) a lens finding the issue wrong is not a pass,
#              whatever type its message is (audit C3: it fails, saying so; the
#              engine stops the run, not the lens)
# K19 [change] (#2679) a confirmed finding keeps its own words: the stage that
#              fixes it is shown what is wrong, not the check's reason
# (K16 retired, #2679: a finding is a record line with its fields; there is no
#  string form to refuse.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "each lens's findings are checked by a call that tries to knock them down (#2552)"
setup_test_env "lens-check"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
set +e

# A repository whose change adds one line the findings quote.
G="$TEST_TEMP_DIR/repo"; mkdir -p "$G/core"
( cd "$G" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'keep\n' > core/x.sh && git add -A && git commit -q -m base
  git checkout -q -b feature && printf 'keep\nguard_off() { :; }\n[[ -n "$SAFE" ]] || exit 1\n' > core/x.sh && git commit -qam change ) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$G" ZBUILD_CURRENT_STAGE=lens-red-team
export _TPL_STAGE_FAIL_ON_lens_red_team="medium high critical"
ART="$TEST_TEMP_DIR/art/artifacts"; mkdir -p "$ART"
printf 'diff --git a/core/x.sh b/core/x.sh\n+guard_off() { :; }\n' > "$ART/diff.patch"
zb_test_change_record "$ART" > /dev/null

# The model: a lens call answers $LENS_REPLY (then $LENS_REPLY2 when asked
# again); the check call answers $CHECK_REPLY, its @1 @2 the ids of the
# findings it is shown, in order. Each call is logged with the call it was
# (ZBUILD_ROUTE_CALL) and the persona it would run as.
CALLS="$TEST_TEMP_DIR/calls"
LENS_REPLY="" LENS_REPLY2="" CHECK_REPLY="" CHECK_RC=0
route_to_model() {
    local kind=lens
    [[ "$2" == *"Your job: for each finding marked answer this under Records, try to show that it cannot happen"* ]] && kind=check
    printf '%s %s %s\n' "$kind" "${ZBUILD_ROUTE_CALL:-main}" "$(basename "$(resolve_persona review_lenses 2>/dev/null)")" >> "$CALLS"
    printf '%s' "$2" > "$TEST_TEMP_DIR/prompt-$kind"
    if [[ "$kind" == check ]]; then
        # The ids it is to judge: those Records marks answer this, in order (ADR-067 §2).
        local _r="$CHECK_REPLY" _ids=() _l _i
        while IFS= read -r _l; do
            [[ "$_l" =~ ^-\ ([A-Z][A-Z0-9]*-[0-9]+)\ \([^\)]*answer\ this ]] && _ids+=("${BASH_REMATCH[1]}")
        done <<< "$2"
        for _i in "${!_ids[@]}"; do _r="${_r//@$((_i + 1))/${_ids[$_i]}}"; done
        printf '%s\n' "$_r"; return "$CHECK_RC"
    elif [[ -n "$LENS_REPLY2" && "$(grep -c '^lens ' "$CALLS")" -gt 1 ]]; then zb_test_lens_lines "$LENS_REPLY2" "$2"
    else zb_test_lens_lines "$LENS_REPLY" "$2"; fi
}
_finding() {  # <severity> <trigger> — a finding about the added guard_off line
    jq -nc --arg s "$1" --arg t "$2" '{file: "core/x.sh", category: "logic", severity: $s,
        message: "guard_off turns the safety check off", quote: "guard_off() { :; }",
        trigger: $t, accepted_if: "the safety check stays on", introduced: true, fix: "code"}'
}
_lens() {  # run the red-team lens once, fresh
    : > "$CALLS"; rm -f "$ART"/lens-red-team*.json "$ART"/*judged*.json
    ( export ZBUILD_CURRENT_STAGE=lens-red-team ZBUILD_PLUGIN_DIR="$PLUGIN_DIR" ZBUILD_ARTIFACT_DIR="$ART"
      zb_test_index_dir "$ART"
      zb_test_dispatch_blocks lens-red-team "${ART%/artifacts}" build
      cd "$G" && _review_lens_run_inner red-team "" "$ART/diff.patch" "$ART/lens-red-team-output.json" "$ART" ) >/dev/null 2>&1
}
_out() { jq -r "$1" "$ART/lens-red-team-output.json" 2>/dev/null; }
# What stands: the lens's open or confirmed findings, which reach the stages
# that fix them (#2679).
_recs() { jq -r "$1" "$ART/lens-red-team-output.json" 2>/dev/null; }
_routed() { _recs '[.records[] | select(.kind == "finding" and (.state == "open" or .state == "confirmed")) | .text] | join("\n")'; }
_n() { grep -c "^$1 " "$CALLS" 2>/dev/null || true; }

# ── K1 ───────────────────────────────────────────────────────────────────────
print_test_section "K1: a finding names what makes it happen"
LENS_REPLY="{\"score\":4,\"findings\":[$(_finding medium "")]}"; LENS_REPLY2="$LENS_REPLY"; CHECK_REPLY='@1: confirmed — it can happen'
_lens
assert_eq "[K1] a finding with no trigger is asked again" "2" "$(_n lens)"
assert_contains "[K1] ...saying it names no trigger" "$(cat "$TEST_TEMP_DIR/prompt-lens")" "has no trigger"
# #2598: still none, the finding costs only itself: the lens fails on it.
assert_eq "[K1] ...and still none: the lens fails on it" "fail" "$(_out .outcome)"

# ── K2 / K3 ──────────────────────────────────────────────────────────────────
print_test_section "K2/K3: the trigger travels; the check is asked"
LENS_REPLY="{\"score\":4,\"findings\":[$(_finding medium "a template turns the guard on through outside config")]}"; LENS_REPLY2=""
CHECK_REPLY='@1: confirmed — it can happen'
_lens
assert_eq "[K3] a lens with findings makes one check call" "1" "$(_n check)"
_cp="$(cat "$TEST_TEMP_DIR/prompt-check" 2>/dev/null)"
assert_contains "[K3] the check is given the finding's message" "$_cp" "guard_off turns the safety check off"
assert_contains "[K3] ...its trigger" "$_cp" "a template turns the guard on through outside config"
assert_contains "[K3] ...its quote" "$_cp" "guard_off() { :; }"
assert_contains "[K3] ...its file and severity" "$_cp" "core/x.sh"
assert_eq "[K2] the finding's record keeps its trigger, for the stage that fixes it" "a template turns the guard on through outside config" \
    "$(_recs '[.records[] | select(.kind == "finding")][0].fields.trigger')"
assert_eq "[K3] the finding stands: the lens fails" "fail" "$(_out .outcome)"
_k19i="$(_recs '[.records[] | select(.kind == "finding")][0].id')"
# The stage that fixes it, build, as its dispatch draws its Records.
_k19="$( export ZBUILD_CURRENT_STAGE=build ZBUILD_ARTIFACT_DIR="$ART"; zb_test_index_dir "$ART"
    zb_test_dispatch_blocks build "${ART%/artifacts}" lens-red-team && cat "$ZBUILD_STAGE_BLOCKS/previous-work.md" )"
assert_contains "[K19] a confirmed finding is shown by its own words" "$(grep -F -- "- $_k19i (confirmed" <<< "$_k19")" "guard_off turns the safety check off"
LENS_REPLY='{"score":10,"findings":[]}'
_lens
assert_eq "[K3] a lens with no findings makes no check call" "0" "$(_n check)"

# ── K4 / K5 ──────────────────────────────────────────────────────────────────
print_test_section "K4/K5: knocked down"
LENS_REPLY="{\"score\":4,\"findings\":[$(_finding medium "a template turns the guard on")]}"
CHECK_REPLY='@1: overturned — the line after it exits when SAFE is unset, so nothing outside can turn the check off
quote: core/x.sh | [[ -n "$SAFE" ]] || exit 1'
_lens
assert_eq "[K4] a knocked-down finding is not routed" "" "$(_routed)"
assert_eq "[K4] ...its record is overturned" "overturned" "$(_recs '[.records[] | select(.kind == "finding")][0].state')"
assert_contains "[K4] ...with why" "$(_recs '[.records[] | select(.kind == "finding")][0].history[-1].text')" "exits when SAFE is unset"
assert_eq "[K4] ...and does not fail the lens" "pass" "$(_out .outcome)"
CHECK_REPLY=$'@1: overturned — it cannot happen\nquote: core/x.sh | a line that is not there'
_lens
assert_contains "[K5] a knock-down whose quote is not in the code: the finding stands" "$(_routed)" "guard_off turns the safety check off"
# Decision: a failed check call maps the same way — the knock-down left out, the finding has no answer from the check: the lens is unusable.
assert_eq "[K5] ...and the check, answering it with nothing it can take, leaves the lens unusable" "unusable" "$(_out .outcome)"

# ── K9 / K10 ─────────────────────────────────────────────────────────────────
print_test_section "K9/K10: knock-downs a person can see, and one that shows nothing"
CHECK_REPLY=$'@1: overturned — already guarded\nquote: core/x.sh | guard_off() { :; }'
_lens
assert_contains "[K9] a knock-down quoting the finding's own line: the finding stands" "$(_routed)" "guard_off turns the safety check off"
CHECK_REPLY='@1: overturned — the line after it exits when SAFE is unset
quote: core/x.sh | [[ -n "$SAFE" ]] || exit 1'
_lens
_sum="$(cat "$ART/lens-red-team-summary.md" 2>/dev/null)"
assert_contains "[K10] the summary names the knocked-down finding" "$_sum" "guard_off turns the safety check off"
assert_contains "[K10] ...and why it was knocked down" "$_sum" "exits when SAFE is unset"

# ── K11 ──────────────────────────────────────────────────────────────────────
print_test_section "K11: a knock-down quotes a whole line, not the finding's own"
CHECK_REPLY=$'@1: overturned — it exits\nquote: core/x.sh | || exit 1'
_lens
assert_contains "[K11] a fragment of a line: the finding stands" "$(_routed)" "guard_off turns the safety check off"
CHECK_REPLY=$'@1: overturned — already guarded\nquote: core/x.sh | guard_off() {'
_lens
assert_contains "[K11] a quote inside the finding's own: the finding stands" "$(_routed)" "guard_off turns the safety check off"

# ── K12 ──────────────────────────────────────────────────────────────────────
print_test_section "K12: the check cut short"
CHECK_REPLY='' CHECK_RC=130
_lens
assert_eq "[K12] a signal during the check: the lens is interrupted" "interrupted" "$(_out .outcome)"
CHECK_RC=10
_lens
assert_eq "[K12] the check's turn limit: out_of_turns" "out_of_turns" "$(_out .outcome)"
CHECK_RC=0

# ── K13 ──────────────────────────────────────────────────────────────────────
print_test_section "K13: a filler trigger"
LENS_REPLY="{\"score\":4,\"findings\":[$(_finding medium "unknown")]}"; LENS_REPLY2="$LENS_REPLY"; CHECK_REPLY='@1: confirmed — it can happen'
_lens
assert_eq "[K13] a trigger of 'unknown' is asked again" "2" "$(_n lens)"
LENS_REPLY="{\"score\":4,\"findings\":[$(_finding medium "a template turns the guard on")]}"; LENS_REPLY2=""

# ── K14 / K15 / K16 ──────────────────────────────────────────────────────────
print_test_section "K14-K16: wrapped, unquoted, and string answers"
CHECK_REPLY='@1: overturned — the line after it exits when SAFE is
| unset, so nothing outside can turn the check off
quote: core/x.sh | [[ -n "$SAFE" ]] || exit 1'
_lens
assert_contains "[K14] a wrapped knock-down is read whole" "$(_recs '[.records[] | select(.kind == "finding")][0].history[-1].text')" "unset, so nothing outside"
CHECK_REPLY='@1: overturned — it cannot happen'
_lens
assert_eq "[K15] a knock-down with no quote is asked again" "2" "$(_n check)"

# ── K6 ───────────────────────────────────────────────────────────────────────
print_test_section "K6: the check runs as quality-assurance"
CHECK_REPLY='@1: confirmed — it can happen'
# The lens's persona is its stage file's (config/stages/lens-red-team.yaml, ADR-054).
( : > "$CALLS"; rm -f "$ART"/lens-red-team*.json "$ART"/*judged*.json
  export ZBUILD_CURRENT_STAGE=lens-red-team ZBUILD_PLUGIN_DIR="$PLUGIN_DIR"
  zb_test_index_dir "$ART"
  cd "$G" && _review_lens_run_inner red-team "" "$ART/diff.patch" "$ART/lens-red-team-output.json" "$ART" ) >/dev/null 2>&1
assert_eq "[K6] the lens's own call runs as its stage's persona" "lens main red-team" "$(grep '^lens ' "$CALLS" | sed -n 1p)"
assert_eq "[K6] the check call runs as quality-assurance" "check check quality-assurance" "$(grep '^check ' "$CALLS" | sed -n 1p)"

# ── K7 ───────────────────────────────────────────────────────────────────────
print_test_section "K7: the check keeps no answer (#2584)"
LENS_REPLY="{\"score\":4,\"findings\":[$(_finding medium "a template turns the guard on")]}"; CHECK_REPLY='@1: confirmed — it can happen'
_lens
: > "$CALLS"
( export ZBUILD_CURRENT_STAGE=lens-red-team ZBUILD_PLUGIN_DIR="$PLUGIN_DIR"
  rm -f "$ART/lens-red-team-judged.json"
  zb_test_index_dir "$ART"
  zb_test_dispatch_blocks lens-red-team "${ART%/artifacts}" build
  cd "$G" && _review_lens_run_inner red-team "" "$ART/diff.patch" "$ART/lens-red-team-output.json" "$ART" ) >/dev/null 2>&1
assert_eq "[K7] the same findings on the same change: checked again" "1" "$(_n check)"

# ── K20 ──────────────────────────────────────────────────────────────────────
print_test_section "K20: the lens and its check are given the same rules"
# shellcheck source=../lib/judged-section.sh
source "$REPO_ROOT/tests/lib/judged-section.sh"
_k20="$(zb_test_judged_section "$TEST_TEMP_DIR/prompt-lens")"
assert_eq "[K20] the lens is given the rules its check judges a finding by" "yes" "$([[ -n "${_k20// }" ]] && echo yes || echo no)"
assert_eq "[K20] ...word for word the check's" "$(zb_test_judged_section "$TEST_TEMP_DIR/prompt-check")" "$_k20"
assert_eq "[K20] neither prompt states one of those rules anywhere else" "|" \
    "$(zb_test_judged_words_outside "$TEST_TEMP_DIR/prompt-lens" worded "cannot on a real run")|$(zb_test_judged_words_outside "$TEST_TEMP_DIR/prompt-check" worded "cannot on a real run")"

# ── K8 ───────────────────────────────────────────────────────────────────────
print_test_section "K8: the lens's wording"
assert_contains "[K8] the lens is asked for each problem it can say what makes happen" \
    "$(_rl_build_lens_prompt red-team "EVIDENCE" 2>/dev/null | tr -s '[:space:]' ' ')" \
    "each problem in the change you can say what makes happen, and quote the code that shows it"

# ── K17 ──────────────────────────────────────────────────────────────────────
print_test_section "K17: one output per topic (#2556, #2569)"
_tfind="$(_finding medium "an operator runs it" | jq -c '.fix = "test" | .message = "the test never checks the guard"')"
LENS_REPLY="{\"score\":4,\"findings\":[$(_finding medium "an operator runs it"),$_tfind]}"; LENS_REPLY2=""; CHECK_REPLY=$'@1: confirmed — it can happen\n\n@2: confirmed — it can happen'
_lens
# Each reaches its stage as that stage's own message builder draws it (#2679).
load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "[K17] simple.yaml loads" "load_template failed"
_k17() { ( source "$REPO_ROOT/plugins/agent/$1/plugin.sh" >/dev/null 2>&1; zb_test_stage_shown "$1" "$ART" ); }
_kb="$(_k17 build)"; _kt="$(_k17 test-author)"
assert_contains "[K17] a finding the code must fix reaches build" "$_kb" "guard_off turns"
if [[ "$_kb" == *"the test never checks"* ]]; then assert_fail "[K17] ...and not the one a test must fix" "build was shown it"; else assert_pass "[K17] ...and not the one a test must fix"; fi
assert_contains "[K17] one a test must fix reaches test-author" "$_kt" "the test never checks"

# ── K18 ──────────────────────────────────────────────────────────────────────
print_test_section "K18: a lens whose routing fails is not a pass (review on #2556)"
_ifind="$(_finding high "always" | jq -c '.fix = "issue" | .message = 42')"
LENS_REPLY="{\"score\":4,\"findings\":[$_ifind]}"; LENS_REPLY2=""; CHECK_REPLY='@1: confirmed — it can happen'
_lens
assert_eq "[K18] an issue finding whose message is a number still fails the lens, saying the issue is wrong" "fail|yes" \
    "$(_out .outcome)|$(grep -q "the issue itself is wrong" <<< "$(_out .reason)" && echo yes)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
