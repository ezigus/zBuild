#!/usr/bin/env bash
# tests/unit/numbered-findings-test.sh — each check lists its findings as
# numbered items, and later stages see each one with who opened it (#2271).
#
# Why: every stage will answer every finding it receives (`done` / `nothing to
# do`), and only the stage that opened a finding can close it (`satisfied`).
# That needs findings to be separate items with a stable reference. Today a
# check's findings reach later stages as one block of text, so one acceptance-
# gate report holding a design-owned problem and a test-author-owned one could
# only be answered as a whole. Identity comes from where the finding already
# lives (Eric, 2026-10-04): the stage's result, item n — "acceptance-gate
# finding 2".
#
# N1 [change] stage_findings_json turns one finding per line into
#             [{n, text}], skipping blank lines
# (N2, N4 retired, #2678: design's checks write their findings as its records,
#  each numbered by its id — design-check-every-part-test.sh,
#  design-status-check-test.sh; N5 below holds every check to it.)
# N3 [change] later stages see each finding on its own line, naming the stage
#             that opened it: "- design-gate finding 1 (opened by design-gate): …"
# N5 [change] every check in the default design and build loops writes its
#             findings through stage_findings_json (or, #2556, stage_findings_route;
#             #2677: or as records, zb_rec_apply)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "each check lists its findings as numbered items (#2271)"
setup_test_env "numbered-findings"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"

print_test_section "N1: the helper"
_j="$(printf 'first problem\n\n  \nsecond problem\n' | stage_findings_json 2>/dev/null)"
assert_eq "[N1] two findings, numbered from 1" \
    '[{"n":1,"text":"first problem"},{"n":2,"text":"second problem"}]' "$(jq -c . <<< "$_j" 2>/dev/null)"
assert_eq "[N1] no input → an empty list" "[]" "$(printf '' | stage_findings_json 2>/dev/null | jq -c . 2>/dev/null)"

print_test_section "N3: later stages see each finding and who opened it"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh" >/dev/null 2>&1 || true
S="$TEST_TEMP_DIR/state"; PR="$TEST_TEMP_DIR/plugins"; mkdir -p "$S/artifacts" "$PR/tool/chk"
cat > "$PR/tool/chk/manifest.yaml" <<'MF'
id: chk
kind: tool
provides:
  role: chk
  result_contract: 3
outputs:
  - id: chk-result
    path: ${artifact_dir}/chk-result.json
    format: json
    required: true
    primary: true
  - id: chk-summary
    path: ${artifact_dir}/chk-summary.md
    format: markdown
    required: false
    summary: true
MF
zb_test_stage_of "$PR/tool/chk/manifest.yaml"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
stage_result_write "$S/artifacts/chk-result.json" fail "two problems" \
    '{"findings":[{"n":1,"text":"config/event-schema.json is not the file that calls the new code"},{"n":2,"text":"SPEC-3s test already passes on the old code"}]}' >/dev/null
printf '## chk — fail\n\n- two problems\n' > "$S/artifacts/chk-summary.md"
printf '{"stage_statuses":{"chk":"failed"},"stage_verdicts":{"chk":"fail"}}\n' > "$S/pipeline-state.json"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh" >/dev/null 2>&1 || true
_blk="$( _TPL_STAGES=(chk)
         _stage_block_previous_work later "$S" "$PR" "$(_inputs_resolve_stage later "$PR" "$S")" "$S" 2>/dev/null )"
assert_contains "[N3] finding 1 is listed with who opened it" "$_blk" \
    "- chk finding 1 (opened by chk): config/event-schema.json is not the file that calls the new code"
assert_contains "[N3] finding 2 is listed on its own line" "$_blk" \
    "- chk finding 2 (opened by chk): SPEC-3s test already passes on the old code"

print_test_section "N5: every check writes numbered findings"
_missing=""
for _p in plugins/agent/design plugins/agent/test-author \
          plugins/tool/test plugins/agent/issue-acceptance; do
    _hit=0
    for _f in "$REPO_ROOT/$_p"/*.sh "$REPO_ROOT/$_p"/lib/*.sh; do
        [[ -f "$_f" ]] && grep -qE 'stage_findings_(json|route)|zb_rec_apply' "$_f" && { _hit=1; break; }
    done
    [[ $_hit -eq 1 ]] || _missing+="$_p "
done
assert_eq "[N5] every check uses stage_findings_json" "" "$_missing"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
