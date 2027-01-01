#!/usr/bin/env bash
# Tests: every model call is started so that it ends with its answer and loads
# no personal setup (ADR-003 §5, ADR-058 §4).
#
# RI1 [sync] a call through route_to_model: background tasks off, no
#     auto-memory, only the repository's settings — whatever the caller's
#     environment says
# RI2 [loop] a stage's call through route_to_model_loop: the same
# Each also sets both in the settings it passes with --settings, which win
# over a repository's own .claude/settings.json.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a model call ends with its answer and loads no personal setup"
setup_test_env "router-call-isolation"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_RUN_ID="call-isolation-$$"
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR/artifacts/stage-io" "$ZBUILD_STAGE_SCRATCH"
export HOME="$TEST_TEMP_DIR/home"
mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1

REPO="$TEST_TEMP_DIR/repo"
mkdir -p "$REPO"
( cd "$REPO" && git init -q && git config user.email t@t && git config user.name t \
    && echo seed > seed.txt && git add seed.txt && git commit -q -m seed ) >/dev/null
export ZBUILD_REPO_ROOT="$REPO"

# The model, at its binary: it writes down how it was started.
SEEN="$TEST_TEMP_DIR/seen"
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
{
    prev=""
    for a in "$@"; do
        printf 'arg=%s\n' "$a"
        [[ "$prev" == --settings && -f "$a" ]] && jq -r '"sbg=\(.env.CLAUDE_CODE_DISABLE_BACKGROUND_TASKS // "unset")", "smem=\(.env.CLAUDE_CODE_DISABLE_AUTO_MEMORY // "unset")"' "$a"
        prev="$a"
    done
    printf 'bg=%s\n' "${CLAUDE_CODE_DISABLE_BACKGROUND_TASKS-unset}"
    printf 'mem=%s\n' "${CLAUDE_CODE_DISABLE_AUTO_MEMORY-unset}"
} > "$SEEN"
cat > /dev/null
jq -nc --arg r $'done\nLOOP_COMPLETE' '{type:"result",result:$r,usage:{input_tokens:5,output_tokens:3}}'
exit 0
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"
export PATH="$TEST_TEMP_DIR/bin:$PATH" SEEN
# The caller's own environment says otherwise; the call must not inherit it.
export CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=0 CLAUDE_CODE_DISABLE_AUTO_MEMORY=0

_started_right() {   # <label> — the call's argv and environment, as the model saw them
    local s; s="$(cat "$SEEN" 2>/dev/null)"
    assert_contains "[$1] background tasks are off" "$s" "bg=1"
    assert_contains "[$1] auto-memory is off" "$s" "mem=1"
    assert_contains "[$1] only the repository's settings are loaded" "$s" $'arg=--setting-sources\narg=project'
    assert_contains "[$1] the engine's own settings turn background tasks off" "$s" "sbg=1"
    assert_contains "[$1] ...and auto-memory off, over the repository's" "$s" "smem=1"
}

# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh"

# ─── RI1 ─────────────────────────────────────────────────────────────────────
print_test_section "RI1: a call through route_to_model"
: > "$SEEN"
# The operator override names no run: this call is outside one.
( cd "$REPO" && unset ZBUILD_RUN_ID && route_to_model "T2" "ping" --skip-precondition ) >/dev/null 2>&1 || true
_started_right RI1

# ─── RI2 ─────────────────────────────────────────────────────────────────────
print_test_section "RI2: a stage's call through route_to_model_loop"
: > "$SEEN"
printf 'a prompt\n' > "$TEST_TEMP_DIR/prompt.txt"
cat > "$TEST_TEMP_DIR/template.yaml" <<'YAML'
id: standard
name: Standard Pipeline
extends: null
defaults:
  strategy: fanout
stages:
  - id: build
YAML
DRIVER="$TEST_TEMP_DIR/driver.sh"
cat > "$DRIVER" <<EOF
set -euo pipefail
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/core/event-bus/event-bus.sh"
source "$REPO_ROOT/core/pipeline/template.sh"
source "$REPO_ROOT/core/output/stage-io.sh"
source "$REPO_ROOT/core/router/route.sh"
load_template "$TEST_TEMP_DIR/template.yaml"
export ZBUILD_CURRENT_STAGE=build
route_to_model_loop T2 "$TEST_TEMP_DIR/prompt.txt" "$REPO"
EOF
bash "$DRIVER" >/dev/null 2>&1 || true
_started_right RI2

print_test_results
exit $((FAIL > 0))
