#!/usr/bin/env bash
# tests/unit/map-findings-reach-stages-test.sh — every member's output of a map
# group reaches the stages that take its topic (#2480, ADR-067 §1, ADR-067 §1).
#
# Why: on #1805 run 42229975998 the six review lenses failed twice, and build's
# Records held none of their findings — only lens-security's
# summary. An output a map group writes is one file per member, so it reaches
# the input index as an array; the block listed the array's paths but read none
# of them for findings, and read the summary of the first member only. Round
# 1's critical finding (correctness) never reached build or test-author.
#
# M1 [change] build is shown a later member's code finding, labelled by its file
# M2 [change] build is not shown its design finding: it takes only code-findings (#2569)
# M3 [change] design is shown that design finding, and no code finding: each
#             finding still goes by its topic
# M4 [change] no lens summary is shown: it lists the findings again, which
#             already reach the stages as findings (#2491, ADR-067 §1)
# M5 [change] the first member's findings are shown too: today none was, only
#             its summary
# (#2679: a lens's findings are records, routed by the kinds that must change;
#  audit B: a stage is shown them in Records, by their ids, as its
#  take reads them — one router)
# M6 [change] stage_summaries_count counts the group when only a later member
#             wrote a summary
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every member's output of a map group reaches the stages that take it (#2480)"
setup_test_env "map-findings-reach-stages"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW ZBUILD_MAP_ELEMENT 2>/dev/null || true
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"

# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh" 2>/dev/null
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh" 2>/dev/null

# The live template: review_lenses is a map over six lenses, security first.
load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 \
    || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART"
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1

# Each lens's files written by the lens itself (#1799): its model answers with
# one finding the code must fix and one the design must.
printf 'diff --git a/a.sh b/a.sh\n+x=1\n' > "$ART/diff.patch"
zb_test_change_record "$ART" > /dev/null
printf 'scope: all\n' > "$TEST_TEMP_DIR/scope-manifest.md"
_lens() {   # <lens> <code finding words> <design finding words>
    _FINDINGS="[{\"accepted_if\":\"the change no longer does this\",\"trigger\":\"a caller passes this on a normal run\",\"quote\":\"x=1\",\"file\":\"a.sh\",\"category\":\"x\",\"severity\":\"high\",\"line\":1,\"message\":\"$2\",\"introduced\":true,\"fix\":\"code\"},{\"accepted_if\":\"the change no longer does this\",\"trigger\":\"a caller passes this on a normal run\",\"quote\":\"x=1\",\"file\":\"a.sh\",\"category\":\"x\",\"severity\":\"medium\",\"line\":1,\"message\":\"$3\",\"introduced\":true,\"fix\":\"design\"}]"
    zb_test_model _t_model; _t_model() { zb_test_lens_check_answer "$2" && return 0; zb_test_lens_lines "{\"score\":3,\"findings\":$_FINDINGS}" "$2"; return 0; }
    export ZBUILD_CURRENT_STAGE="lens-$1" "_TPL_STAGE_FAIL_ON_lens_${1//-/_}=medium high critical"
    ( ZBUILD_ARTIFACT_DIR="$ART" zb_test_dispatch "lens-$1" "${ART%/*}" build   # its inputs and blocks
        _review_lens_run_inner "$1" "$TEST_TEMP_DIR/scope-manifest.md" "$ART/diff.patch" "$ART/lens-$1-output.json" "$ART" >/dev/null 2>&1 || true )
}
_lens security "SEC-CODE the issue is read unchecked" "SEC-DESIGN the design omits the check"
_lens correctness "CORR-CODE resume starts one round early" "CORR-DESIGN the SPEC names the wrong iteration"
_update_stage_status "$STATE/pipeline-state.json" review_lenses complete
jq '.stage_verdicts.review_lenses = "fail"' "$STATE/pipeline-state.json" > "$STATE/s.tmp" && mv "$STATE/s.tmp" "$STATE/pipeline-state.json"

assert_not_contains() {
    if grep -qF -- "$3" <<< "$2" 2>/dev/null; then assert_fail "$1" "output unexpectedly has: $3"; else assert_pass "$1"; fi
}
# A stage summary's own heading line: "## <stage> — <verdict>" (stage_summary_write).
assert_no_summary() {
    if grep -qE -- "^## $3 — " <<< "$2" 2>/dev/null; then assert_fail "$1" "a summary heading for $3 is shown"; else assert_pass "$1"; fi
}
_pw() {   # <stage> — its Records, from the index the engine writes for it
    local idx; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"
    _stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" ""
}
BUILD="$(_pw build)"
DESIGN="$(_pw design)"

# ── M1 / M2 ──────────────────────────────────────────────────────────────────
print_test_section "M1/M2: build is shown every lens's findings it takes"
assert_contains "[M1] build is shown the correctness lens's code finding" "$BUILD" "CORR-CODE resume starts one round early"
# #2679: by its id, under the correctness lens's prefix (LC).
assert_contains "[M1] …named by its id" "$BUILD" "- LCF000-1 (confirmed; answer this): CORR-CODE"
assert_not_contains "[M2] build is not shown the correctness lens's design finding (#2569)" "$BUILD" "CORR-DESIGN"

# ── M3 ───────────────────────────────────────────────────────────────────────
print_test_section "M3: each finding still goes by its topic"
assert_contains "[M3] design is shown the correctness lens's design finding" "$DESIGN" "CORR-DESIGN the SPEC names the wrong iteration"
assert_not_contains "[M3] …and no code finding: design does not take code-findings" "$DESIGN" "CORR-CODE"

# ── M4 ───────────────────────────────────────────────────────────────────────
print_test_section "M4: no lens summary"
assert_no_summary "[M4] the correctness lens's summary is not shown" "$BUILD" "lens-correctness"
assert_no_summary "[M4] …nor the security lens's" "$BUILD" "lens-security"

# ── M5 ───────────────────────────────────────────────────────────────────────
print_test_section "M5: the first member too"
assert_contains "[M5] build is shown the security lens's code finding as a finding" "$BUILD" \
    "- LYF000-1 (confirmed; answer this): SEC-CODE the issue is read unchecked"

# ── M6 ───────────────────────────────────────────────────────────────────────
print_test_section "M6: the summary count"
rm -f "$ART/lens-security-summary.md"
assert_contains "[M6] the group counts when only a later lens wrote a summary" \
    "$(_summaries_collect "$STATE/pipeline-state.json" "$PROOT")" "review_lenses|fail|"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
