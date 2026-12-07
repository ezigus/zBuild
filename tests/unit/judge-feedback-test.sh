#!/usr/bin/env bash
# tests/unit/judge-feedback-test.sh — design and test-author are told exactly
# which part to fix and where, and the judges answer and keep answers per SPEC
# (#2470, ADR-073, ADR-072 §3 §4, ADR-067 §8).
#
# Why: on #1805 run 41845438073 design used its three tries and never reached
# test-author. Try 1 kept nine old one-line SPECs that only the failing check
# named; findings named parts `Then 1` / `Then 2`, labels design never wrote;
# each finding was shown twice; the coverage judge opened the old design.md
# while judging the draft; and one unchanged part was `ok` in try 2 and `how` in
# try 3, because a one-line edit re-judged everything.
#
# F2 every model sees a SPEC's parts by the words design wrote — never
#    `Then 1` (#2678: drawn from design's records by the shared reader)
# F4 a judge never sees its own stage's earlier output
# F5 Previous work shows a finding whole, line by line
# (F1, F3, F5's marks and F6: design's and test-author's checks keep their
#  findings as records, each about the part it names, and keep their verdicts
#  per record — design-records-test.sh, design-check-every-part-test.sh E9 P1,
#  design-one-call-test.sh D2, test-author-reply-form-test.sh TR3 TR5.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="judge-feedback" ZBUILD_STAGE_TRY=1
print_test_header "each part to fix is shown where it is, and judges answer per SPEC (#2470)"
setup_test_env "judge-feedback"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export _RUNNER_ENGINE_SHA="engine-a"

_N="$TEST_TEMP_DIR/n"; _P="$TEST_TEMP_DIR/p"
_l() { grep "^$2|" "$1" | sed -n 1p | cut -d'|' -f2-; }
assert_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }

print_test_section "F2: parts are shown by the words design wrote"
(
    # shellcheck source=../../scripts/lib/acceptance-block.sh
    source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
    D="$(zb_test_design "$TEST_TEMP_DIR/f2" 'DSFRSH: proposed — a new run starts from the first stage
type: spec
tag: code
requirements: RQRQST-1
parts: Given: a run whose stages all completed
parts: When: it is started again
parts: Then: every stage is dispatched
parts: And: no stage is skipped')"
    r=""; acceptance_spec_render_v r "$D" DSFRSH-1; echo "F2a|$(tr '\n' '~' <<< "$r")"
) > "$TEST_TEMP_DIR/f2.out" 2>/dev/null
F="$TEST_TEMP_DIR/f2.out"
assert_contains "[F2] a SPEC is shown with the And as written" "$(_l "$F" F2a)" "And: no stage is skipped"
assert_contains "[F2] ...and the Then as written" "$(_l "$F" F2a)" "Then: every stage is dispatched"
assert_lacks "[F2] ...never renumbered" "$(_l "$F" F2a)" "Then 2"
assert_lacks "[F2] ...not even the first" "$(_l "$F" F2a)" "Then 1"

print_test_section "F3-F5: what the next stage is shown"
(
    # shellcheck source=../../scripts/lib/stage-prompt.sh
    source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
    # shellcheck source=../../scripts/lib/stage-result.sh
    source "$REPO_ROOT/scripts/lib/stage-result.sh"
    # shellcheck source=../../scripts/lib/stage-summary.sh
    source "$REPO_ROOT/scripts/lib/stage-summary.sh"
    # shellcheck source=../../core/pipeline/state_helpers.sh
    source "$REPO_ROOT/core/pipeline/state_helpers.sh"
    sd="$TEST_TEMP_DIR/pw-state"; mkdir -p "$sd/artifacts"
    _TPL_STAGES=(design)
    init_state "$sd/pipeline-state.json" run-1 7 >/dev/null 2>&1
    _update_stage_status "$sd/pipeline-state.json" design complete
    _f=$'DSFRSH-1: 1 part to fix\x1eFRSH-1[code]: a new run starts from the first stage\x1e  Then: every stage is dispatched [FIX IN DESIGN: say what a test can see]'
    stage_result_write "$sd/artifacts/design-verdict.json" unusable "the design fails 1 of its checks" \
        "$(jq -nc --argjson f "$(printf '%s\n' "$_f" | stage_findings_json)" '{findings: $f}')" >/dev/null
    # shellcheck source=../../core/pipeline/input-resolve.sh
    source "$REPO_ROOT/core/pipeline/input-resolve.sh"
    # The producer index, as the engine resolves it for a dispatch of design.
    idx="$(_inputs_resolve_stage design "$REPO_ROOT/plugins" "$sd")"
    b=""; stage_blocks_write_v b design "$sd" "$REPO_ROOT/plugins/agent/design/manifest.yaml" "$REPO_ROOT/plugins" "$idx" "$TEST_TEMP_DIR" >/dev/null 2>&1
    full="$(cat "$b/previous-work.md" 2>/dev/null)"; fresh="$(cat "$b/previous-work-fresh.md" 2>/dev/null)"
    echo "F5c|$(tr '\n' '~' <<< "$full")"
    echo "F4b|$([[ "$full" == *"### design"* ]] && echo full-has)|$([[ "$fresh" == *"### design"* ]] && echo fresh-has)|$([[ "$fresh" == *"FIX IN DESIGN"* ]] && echo fresh-finding)"
) > "$TEST_TEMP_DIR/pw.out" 2>/dev/null
W="$TEST_TEMP_DIR/pw.out"
assert_contains "[F5] Previous work shows a finding whole, line by line" "$(_l "$W" F5c)" "DSFRSH-1: 1 part to fix~"
assert_contains "[F5] ...its marked line on a line of its own" "$(_l "$W" F5c)" "~      Then: every stage is dispatched [FIX IN DESIGN: say what a test can see]"
assert_eq "[F4] a building call sees its stage's earlier output; a judging call does not" "full-has||" "$(_l "$W" F4b)"

cleanup_test_env
print_test_results
