#!/usr/bin/env bash
# tests/integration/branch-commit-dispatch-test.sh — the dispatch gives every
# reading of a record the run's repository's commit (ADR-077 §5): the stage
# sees the commit it starts at, and the engine, after the stage, the commit the
# stage left.
#
# JC5 [change] a stage sees the repository's commit as it starts
# JC6 [change] after a stage that commits, the engine reads the new commit
#
# One try through the dispatch's own call (_plugin_hook_call_once).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh"

print_test_header "the dispatch gives records the repository's commit (ADR-077 §5)"
setup_test_env "branch-commit-dispatch"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
zb_test_record_stages bc:BC:finding

JOB="$TEST_TEMP_DIR/state/runs/bc"; SF="$JOB/pipeline-state.json"; ART="$JOB/artifacts"
mkdir -p "$ART" "$JOB/runtime"; echo '{}' > "$SF"
REPO="$(setup_git_temp_repo bc)"
export ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=bc ZBUILD_STAGE_TRY=1 ZBUILD_REPO_ROOT="$REPO"
unset ZBUILD_BRANCH_COMMIT

# A stage that writes down the commit it sees, then commits a file.
FX="$TEST_TEMP_DIR/plugins/bc"; mkdir -p "$FX"
# shellcheck disable=SC2016  # ${artifact_dir} is the manifest's, filled at dispatch
printf 'id: bc\nname: bc\nkind: agent\nversion: 0.0.1\nid_prefix: BC\nhooks:\n  run: bc_run\nprovides:\n  output: 1\nrecords:\n  creates: [finding]\noutputs:\n  - id: bc_output\n    path: ${artifact_dir}/bc-output.json\n' > "$FX/manifest.yaml"
zb_test_stage_of "$FX/manifest.yaml"
cat > "$FX/plugin.sh" <<PEOF
bc_run() {
    source "$REPO_ROOT/scripts/lib/stage-result.sh"
    printf '%s' "\${ZBUILD_BRANCH_COMMIT:-}" > "$TEST_TEMP_DIR/seen"
    printf 'y\n' > "$REPO/y.txt"; git -C "$REPO" add y.txt; git -C "$REPO" commit -q -m y
    stage_result_write "$ART/bc-output.json" pass ok
}
PEOF
_start="$(git -C "$REPO" rev-parse HEAD)"
_plugin_hook_call_once "$FX" run bc "$SF" 2>"$TEST_TEMP_DIR/stderr.txt" || true
assert_eq "[JC5] a stage sees the repository's commit as it starts" "$_start" "$(cat "$TEST_TEMP_DIR/seen" 2>/dev/null)"
assert_eq "[JC6] after a stage that commits, the engine reads the new commit" "$(git -C "$REPO" rev-parse HEAD)" "${ZBUILD_BRANCH_COMMIT:-}"

cleanup_test_env
print_test_results
