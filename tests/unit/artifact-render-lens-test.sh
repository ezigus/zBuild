#!/usr/bin/env bash
# Tests: scripts/lib/artifact-render.sh — lens renderers (Issue OUT, ADR-015/039)
# Covers the human-readable review_lenses output surface (a map's line per
# lens is tests/integration/map-members-reported-test.sh SPEC-9):
#   - render_lens_md + registry: review-lens dispatches to a prose renderer so
#     render_artifact never passes raw JSON through.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "artifact-render lens renderers (Issue OUT)"
setup_test_env "artifact-render-lens"

# shellcheck source=../../scripts/lib/artifact-render.sh
source "$REPO_ROOT/scripts/lib/artifact-render.sh"

# ─── T5: render_lens_md registered for review-lens ───────────────────────────
print_test_section "T5: renderers registered"
assert_eq "T5 review-lens → render_lens_md"   "render_lens_md" "$(artifact_renderer_for review-lens)"

# ─── T6: render_artifact review-lens does NOT passthrough raw JSON ───────────
print_test_section "T6: render_artifact never leaks raw JSON"
_blob='{"score":7,"name":"security","findings":[{"file":"core/b.sh","severity":"high","line":42,"message":"bad"}]}'
out="$(render_artifact review-lens "$_blob")"
if grep -q '{"score"' <<< "$out"; then
    assert_fail "T6 no raw JSON in rendered review-lens" "raw JSON leaked: $out"
else
    assert_pass "T6 render_artifact review-lens does not echo raw JSON"
fi
assert_contains "T6 rendered output has a severity bullet" "$out" "[high]"

# ─── T7: render_lens_md tolerates a result with no score (plugin_id) ────────
print_test_section "T7: a lens result with no score renders without error"
_sec='{"plugin_id":"security","findings":[{"file":"z.sh","severity":"critical","line":1,"message":"eval user input"}]}'
set +e
out="$(render_artifact review-lens "$_sec")"
rc=$?
set -e
assert_eq "T7 render_artifact rc=0" "0" "$rc"
if grep -q '{"plugin_id"' <<< "$out"; then
    assert_fail "T7 no raw JSON for a result with no score" "raw JSON leaked: $out"
else
    assert_pass "T7 a result with no score rendered to prose, no raw JSON"
fi
assert_contains "T7 ...with its finding" "$out" "[critical]"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
