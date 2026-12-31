#!/usr/bin/env bash
# plugins/agent/build/tests/build-step-removed-test.sh — build's step check
# judges its findings about the change of a step design removed (#2775,
# ADR-068 §6).
#
# Why: on run 50431245069 (#2662) design's check never judged again its
# findings about a part design had removed, so they stayed open and design ran
# out of tries. Build's step check judges the change for each step design has
# now: its finding about the change of a step design removed was never judged
# again either, and kept every later try of build from passing.
#
# BR1 [change] the check is shown the change of a removed step that one of its
#              open findings is about, the step named removed, and the rule
# BR2 [change] ...not raised again, the finding closes and build passes
# BR3 [guard]  ...raised again, it stays open
# BR4 [guard]  design removes every step: the check is still asked
# BR5 [change] a reply that says nothing of the change does not close its finding
# BR6 [change] when the reply asked again is refused and the first kept, what
#              the first said decides what closes
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "build's step check and a removed step (#2775)"
setup_test_env "plugin-build-step-removed"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_RUN_ID="build-step-removed-$$" ZBUILD_STAGE_TRY=1 ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE
# ── The repository: the base, and a branch that added lines ──────────────────
R="$TEST_TEMP_DIR/repo"; P=plugins/claim-coordinator/github-labels
STEP1='Amend plugins/claim-coordinator/github-labels/plugin.sh: change claim_coordinator_claim to use zbuild:claimed (single shared label, no machine suffix); plugin.sh must not source core/claim/claim.sh'
SRC_LINE='source "$_ccgl_plugin_dir/../../../core/claim/claim.sh"'
BASE_LINE='claim_coordinator_claim() { gh issue edit "$1" --add-label "claimed:$(hostname)"; }'
mkdir -p "$R/$P" "$R/core/claim"
(
    cd "$R" && git init -q -b main && git config user.email t@zbuild && git config user.name t
    printf '%s\n' '_ccgl_plugin_dir="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"' "$BASE_LINE" > "$P/plugin.sh"
    git add -A && git commit -q -m base
    git checkout -q -b zbuild/issue-1764
    printf '%s\n' '_ccgl_plugin_dir="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"' "$SRC_LINE" "$BASE_LINE" > "$P/plugin.sh"
    printf '%s\n' 'claim_take() {' '    gh issue edit "$1" --add-label zbuild:claimed' '}' > core/claim/claim.sh
    printf '%s\n' 'claim_release() {' '    gh issue edit "$1" --remove-label zbuild:claimed' '}' > "$P/release.sh"
    git add -A && git commit -q -m "earlier round"
) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$R"
# The design's steps, by design's own reply path.
DESIGN="$(zb_test_design "$TEST_TEMP_DIR/design" "DSCLAI: proposed — the run claims the issue with zbuild:claimed
type: spec
tag: code
requirements: RQCLAI-1
parts: When: a run claims the issue
parts: Then: the issue carries zbuild:claimed

DSAMND: proposed — $STEP1
type: step
areas: $P/plugin.sh
serves: DSCLAI-1
work: the change — serves DSCLAI-1

DSRELS: proposed — add the release helper beside it
type: step
areas: $P/
serves: DSCLAI-1
work: the change — serves DSCLAI-1

DSWIRE: proposed — the claim plugin
type: wiring
files: $P/plugin.sh")"
assert_eq "[setup] design wrote two steps" "2" "$(jq '[.records[] | select(.fields.type == "step")] | length' "$DESIGN" 2>/dev/null)"

export ZBUILD_CURRENT_STAGE=build   # ADR-054: the stage it runs as, whose file it reads
# shellcheck source=../../../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# Build's call, the claude program on PATH, writes MOCK_REPLY to its reply
# file; a re-ask writes it again (the model faked as the outside program it is).
export MOCK_REPLY="" AD=""
printf '%s\n' 'printf "%s\n" "$MOCK_REPLY" > "$AD/build-reply.txt"' > "$TEST_TEMP_DIR/loop-hook.sh"
install_loop_mock_claude "$TEST_TEMP_DIR/loop-hook.sh"
# The check call: each call's name and prompt are kept; it answers JUDGE_REPLY.
CALLS="$TEST_TEMP_DIR/calls"; JPROMPT="$TEST_TEMP_DIR/judge-prompt"; JUDGE_REPLY=""
# Faked at the model's wrapper, under the router and redaction (ADR-012).
_route_call_claude() {
    printf '%s\n' "${ZBUILD_ROUTE_CALL:-main}" >> "$CALLS"
    printf '%s' "$2" > "$JPROMPT"
    # JR_<n>, when set, answers the check's n-th call of this run.
    local _n; _n="$(_ncalls)"; local _v="JR_$_n"
    _ROUTE_RESPONSE="${!_v:-$JUDGE_REPLY}"
    return "${JUDGE_RC:-0}"
}
# One build try in the case's run folder (<case>/artifacts, design's output
# beside build's), its stages' outputs indexed as the engine hands them on.
# Each try is a process of its own, as the engine runs it: nothing one case's
# tries leave in the shell reaches another case.
_run() {   # <case> <build reply>
    AD="$TEST_TEMP_DIR/$1/artifacts"; : > "$CALLS"; rm -f "$JPROMPT"
    # Build owes a status on each design part it is shown (ADR-067 §2).
    MOCK_REPLY="$2$(jq -r '.records[] | select(.kind == "design-part" and .state == "proposed") | "\n\n\(.id): holds — it holds"' "$DESIGN" 2>/dev/null)"
    ( zb_test_index_dir "$AD" "ix-$1" || echo "fixture: the run's outputs could not be indexed" >&2
      # Its blocks as its dispatch writes them: what it is shown is drawn in Records (ADR-067 §2).
      export ZBUILD_ARTIFACT_DIR="$AD"; zb_test_dispatch_blocks build "${AD%/*}" design || echo "fixture: no blocks" >&2
      _build_stage_run_inner "" "$DESIGN" "$AD/diff.patch" "$AD/build-output.json" "$AD" >"$AD/log" 2>&1 ) || true
}
_outcome() { jq -r '.outcome // "none"' "$AD/build-output.json" 2>/dev/null || echo none; }
# Build's open findings: "<about>|<text>", one a line.
_findings() { jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | "\(.fields.about // "")|\(.text)"] | join("\n")' "$AD/build-output.json" 2>/dev/null; }
_ncalls() { local n=0 l; while IFS= read -r l; do [[ -n "$l" ]] && n=$((n + 1)); done < "$CALLS"; printf '%s' "$n"; }
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_chk() {   # <code> <about> <why> — a finding of the check call's
    printf 'BUCHCK: open — %s — ACCEPTED IF: the step, in its own words\nabout: %s' "$3" "$2"
}
DONE1=$'BUAMND: done — the claim plugin\nstep: DSAMND-1\nquote: '"$P/plugin.sh | $SRC_LINE"
DONE2=$'BURELS: done — the release helper\nstep: DSRELS-1\nquote: '"$P/release.sh | claim_release() {"
OK2=$'BURELS-1: holds — it holds'
DESIGN0="$DESIGN"
REFUSE="$(_chk x BUAMND-1 "the line sources core/claim/claim.sh, which the step says plugin.sh must not do")"$'\n\n'"$OK2"
_removed() {   # <case> — try 1 refuses step 1's change; design then removes the step
    # Each case is a run of its own, its tries numbered from 1.
    export ZBUILD_RUN_ID="build-step-removed-$1-$$" ZBUILD_STAGE_TRY=1
    mkdir -p "$TEST_TEMP_DIR/$1/artifacts"; DESIGN="$TEST_TEMP_DIR/$1/artifacts/design-output.json"; cp "$DESIGN0" "$DESIGN"
    JUDGE_REPLY="$REFUSE"; _run "$1" "$DONE1"$'\n\n'"$DONE2"
    _rid="$(jq -r '[.records[] | select(.kind == "finding" and .state == "open" and .fields.check == "validator:step")][0].id' "$AD/build-output.json")"
    export ZBUILD_STAGE_TRY=2
    DESIGN="$(zb_test_design "$TEST_TEMP_DIR/$1/artifacts" "DSAMND-1: removed — the plugin keeps its own label call")"
}
_state() { jq -r --arg i "$_rid" '.records[] | select(.id == $i) | .state' "$AD/build-output.json"; }

print_test_section "BR1-BR2: the change of a removed step"
_removed br1
assert_eq "[BR1] try 1: the check's finding about step 1's change is open" "open" "$(_state)"
JUDGE_REPLY=$'BUAMND-1: holds — its step was removed from the design'
_run br1 "$_rid: fixed — step DSAMND-1 was removed from the design"
_jp="$(tr -s '[:space:]' ' ' < "$JPROMPT" 2>/dev/null)"
assert_eq "[BR1] the check is asked" "1" "$(_ncalls)"
assert_contains "[BR1] ...the step, in full in Records, saying it is removed" "$_jp" "- DSAMND-1 (removed"
assert_contains "[BR1] ...shown the change and build's answer" "$_jp" "step DSAMND-1 was removed from the design"
assert_contains "[BR1] ...and told when its finding stands" "$_jp" "The finding stands only if removing the record left the problem in place"
assert_eq "[BR2] not raised again: the finding closes and build passes" "closed|pass" "$(_state)|$(_outcome)"

print_test_section "BR3: raised again"
_removed br3
JUDGE_REPLY="$(_chk x BUAMND-1 "the source line is still in plugin.sh, though its step is gone")"
_run br3 "$_rid: fixed — step DSAMND-1 was removed from the design"
assert_eq "[BR3] raised again: it stays open, build unusable" "open|unusable" "$(_state)|$(_outcome)"

print_test_section "BR4: design removes every step"
_removed br4
DESIGN="$(zb_test_design "$TEST_TEMP_DIR/br4/artifacts" "DSRELS-1: removed — the plugin keeps its own release call")"
JUDGE_REPLY=$'BUAMND-1: holds — its step was removed from the design'
_run br4 "$_rid: fixed — step DSAMND-1 was removed from the design"
assert_eq "[BR4] no step left: the check is still asked, and the finding closes" "1|closed" "$(_ncalls)|$(_state)"

print_test_section "BR5: a reply silent on the removed step"
_removed br5
JUDGE_REPLY="LOOP_COMPLETE"
_run br5 "$_rid: fixed — step DSAMND-1 was removed from the design"
assert_eq "[BR5] a reply that says nothing of the change does not close its finding" "open" "$(_state)"

print_test_section "BR6: the reply asked again is refused; the first is kept"
_removed br6
# The first reply's finding names no ACCEPTED IF (asked again); the second
# holds the change but adds a record the check may not make (refused).
JR_1=$'BUCHCK: open — something else\nabout: BUAMND-1' \
JR_2=$'BUAMND-1: holds — its step was removed\n\nBUNEWW: open — a new change\nkind: change\nstep: DSRELS-1' \
    _run br6 "$_rid: fixed — step DSAMND-1 was removed from the design"
assert_eq "[BR6] the kept reply gave no verdict on the change: its finding stays open" "2|open" "$(_ncalls)|$(_state)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
