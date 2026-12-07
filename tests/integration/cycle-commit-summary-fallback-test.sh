#!/usr/bin/env bash
# Integration test (#608): when LLM forgets to emit COMMIT_SUMMARY, the build
# stage falls back to the plan's title — design's title record (#2678) — as the commit message.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build #608: COMMIT_SUMMARY missing → plan.title fallback"
setup_test_env "build-608-commit-fallback"

# #1921 follow-up: reserved test identity — the QUOTED assignment form.
# These were real issue numbers used as run identity.
_ZB_ID="$(zb_test_issue)"

export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_RUN_ID="build-608-fb-$$"
export ZBUILD_ISSUE="$_ZB_ID"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR/artifacts/stage-io"

export HOME="$TEST_TEMP_DIR/home"
mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1

REPO="$(setup_git_temp_repo build608fb)"
# #2508: the build mock writes outside the test folders — a build change
# inside them is put back (ADR-030 §8).
mkdir -p "$REPO/fixtures"
( cd "$REPO" \
    && echo "seed" > fixtures/seed.txt \
    && git add fixtures/seed.txt \
    && git commit -q -m "seed" ) >/dev/null

PRE_HEAD="$(cd "$REPO" && git rev-parse HEAD)"

# Stub claude: edit in scope but DO NOT emit COMMIT_SUMMARY
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
mkdir -p "$PWD/fixtures"
printf 'fb-content\n' > "$PWD/fixtures/build-608-fb.txt"
jq -n --arg r $'wrote file but forgot the marker\nLOOP_COMPLETE' \
    '{result:$r, usage:{input_tokens:5, output_tokens:5}}'
exit 0
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"
export PATH="$TEST_TEMP_DIR/bin:$PATH"

cat > "$TEST_TEMP_DIR/template.yaml" <<'YAML'
id: standard
name: Standard
defaults:
  strategy: fanout
stages:
  - id: build
    gate: auto
    roles: [builder]
    io:
      destinations: [file]
      tail_lines: 40
YAML

STATE_DIR="$TEST_TEMP_DIR/state-build"
mkdir -p "$STATE_DIR/artifacts"
# Design's records (#2678): its title, a SPEC and a step, by design's own reply path.
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
ZBUILD_RUN_ID=fb608 ZBUILD_STAGE_TRY=1 zb_test_design "$STATE_DIR/artifacts" $'DSTITL: proposed — wave7 608 plan title\ntype: title\n\nDSFBK: proposed — the fixture is written\ntype: spec\ntag: code\nrequirements: RQFBK-1\nparts: When: build runs\nparts: Then: the fixture is written\n\nDSSTEP: proposed — d\ntype: step\nareas: fixtures/build-608-fb.txt\nserves: DSFBK-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null
cat > "$STATE_DIR/scope-manifest.md" <<'EOF'
+ fixtures/
EOF
STATE_FILE="$STATE_DIR/state.json"
printf '{"issue":$_ZB_ID,"branch":"feat/608"}' > "$STATE_FILE"

STAGE_INPUTS_DRIVER="$TEST_TEMP_DIR/stage-inputs-driver.json"
jq -n \
    --arg sm "$STATE_DIR/scope-manifest.md" \
    --arg pl "$STATE_DIR/artifacts/design-records.json" \
    '{"schema_version":1,"stage":"build","inputs":{"scope_manifest":$sm,"plan":$pl}}' \
    > "$STAGE_INPUTS_DRIVER"

DRIVER="$TEST_TEMP_DIR/driver.sh"
cat > "$DRIVER" <<EOF
set -euo pipefail
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/core/event-bus/event-bus.sh"
source "$REPO_ROOT/core/pipeline/template.sh"
source "$REPO_ROOT/core/output/stage-io.sh"
source "$REPO_ROOT/plugins/agent/build/plugin.sh"

export ZBUILD_EVENTS_DIR="$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_JSONL"
export ZBUILD_EVENT_SCHEMA="$ZBUILD_EVENT_SCHEMA"
export ZBUILD_STATE_DIR="$ZBUILD_STATE_DIR"
export ZBUILD_MODELS_FILE="$ZBUILD_MODELS_FILE"
export ZBUILD_RUN_ID="$ZBUILD_RUN_ID"
export ZBUILD_ISSUE="$ZBUILD_ISSUE"
export ZBUILD_REPO_ROOT="$REPO"
export HOME="$HOME"
export ZBUILD_SCOPE_OVERRIDE=1
export PATH="$PATH"
export ZBUILD_STAGE_INPUTS="$STAGE_INPUTS_DRIVER"

load_template "$TEST_TEMP_DIR/template.yaml"
export ZBUILD_CURRENT_STAGE=build
build_stage_run "ignored" "$STATE_FILE"
EOF

bash "$DRIVER" >/dev/null 2>/dev/null || true

POST_HEAD="$(cd "$REPO" && git rev-parse HEAD)"
if [[ "$POST_HEAD" != "$PRE_HEAD" ]]; then
    assert_pass "HEAD advanced (commit happened despite missing marker)"
else
    assert_fail "HEAD advanced" "no commit"
fi

SUBJECT="$(cd "$REPO" && git log -1 --format='%s' 2>/dev/null || echo '')"
assert_eq "commit subject = plan.title (fallback)" "wave7 608 plan title" "$SUBJECT"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
