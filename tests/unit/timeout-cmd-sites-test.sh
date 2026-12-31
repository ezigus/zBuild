#!/usr/bin/env bash
# Tests: every timeout site bounds its command on a host with no `timeout`
# program at all (#1752, ADR-011 §4). macOS has no `timeout`, and a site that
# called it bare there ran its command unbounded or not at all (#2113); every
# limit is now the engine's own timer (ADR-012 §3), named.
#
# S1 scripts/run-tests.sh          per-file bound, `test-file-<file>`
# S2 scripts/run-mutation.sh       per-mutant bound, `mutant-<spec>`
# S3 core/router/route.sh          _route_call_claude, `call`
# S4 core/router/route.sh          route_to_model_loop, `call`
# S5 (retired 2026-11-29: the GitHub-automation library it bounded was removed)
# S6 scripts/lib/acceptance-run.sh acceptance_spec_run — the run of a SPEC's
#    files (ADR-078 §5), `acceptance`
# S7 build's false-completion guard: a red acceptance testfile is still reported
#    (#1532 → inert_build), and it ran under the bound, `build-check`
#
# The host is a PATH holding every tool on this machine except timeout/gtimeout.
# Each site's command waits until its limit is armed, then the armed seconds are
# read (the grace is proved where it acts: timeout-group-run G1, run-mutation-
# kill-grace, acceptance-negctl-signal S4).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "timeout sites bound their command on a host with no timeout program (#1752)"
setup_test_env "timeout-cmd-sites"
_test_cleanup_hook() { cleanup_test_env; }

# ─── the host with no timeout program ──────────────────────────────────────────────────
FARM="$TEST_TEMP_DIR/farm"
mkdir -p "$FARM"
IFS=: read -r -a _path_dirs <<< "$PATH"
for _d in "${_path_dirs[@]}"; do
    [[ -d "$_d" ]] || continue
    for _f in "$_d"/*; do
        _n="${_f##*/}"
        [[ "$_n" == timeout || "$_n" == gtimeout ]] && continue
        [[ -x "$_f" && ! -e "$FARM/$_n" ]] && ln -s "$_f" "$FARM/$_n" 2>/dev/null || true
    done
done
GT_ONLY="$FARM"
TD="$TEST_TEMP_DIR/timers"
# _fresh — an empty timer folder for the next site.
_fresh() { rm -rf "$TD"; mkdir -p "$TD"; }
# _await <name> — shell text that waits until limit <name> is armed (bounded).
_await() { printf 'for _i in {1..400}; do [[ -e "%s/%s.armed" ]] && break; sleep 0.05; done\n' "$TD" "$1"; }
# _armed <name> — the seconds limit <name> was armed with, or <none>.
_armed() { local a; a="$(cat "$TD/$1.armed" 2>/dev/null)"; if [[ -n "$a" ]]; then printf '%s' "${a#* }"; else printf '<none>'; fi; }
export _ZB_TEST_TIMER_DIR="$TD"
REAL_GIT="$(command -v git)"

# ─── S1: run-tests.sh ────────────────────────────────────────────────────────
print_test_section "S1: scripts/run-tests.sh"
FIX="$TEST_TEMP_DIR/fix"; mkdir -p "$FIX/unit"
_fresh
printf '#!/usr/bin/env bash\n%sexit 0\n' "$(_await test-file-a-test.sh)" > "$FIX/unit/a-test.sh"
env PATH="$GT_ONLY" ZBUILD_TESTS_DIR="$FIX" \
    ZBUILD_PLUGINS_DIR="$TEST_TEMP_DIR/empty" \
    ZBUILD_TEST_FILE_TIMEOUT=170 ZBUILD_TEST_KILL_GRACE=70 ZBUILD_TEST_PARALLEL_JOBS=0 \
    bash "$REPO_ROOT/scripts/run-tests.sh" --tier unit >"$TEST_TEMP_DIR/s1.out" 2>&1 || true
assert_eq "[S1] each test file runs under its bound, with no timeout program" "170" "$(_armed test-file-a-test.sh)"

# ─── S2: run-mutation.sh ─────────────────────────────────────────────────────
print_test_section "S2: scripts/run-mutation.sh"
SB="$TEST_TEMP_DIR/sandbox"
mkdir -p "$SB/scripts/lib" "$SB/core" "$SB/tests/unit" "$SB/tests/mutation"
cp "$REPO_ROOT/scripts/run-mutation.sh" "$SB/scripts/run-mutation.sh"
cp "$REPO_ROOT/scripts/lib/timeout-cmd.sh" "$SB/scripts/lib/timeout-cmd.sh" 2>/dev/null || true
printf 'widget_ok() {\n    return 0\n}\n' > "$SB/core/widget.sh"
_fresh
printf '%ssource core/widget.sh\nwidget_ok\n' "$(_await mutant-flip.md)" > "$SB/tests/unit/widget-test.sh"
{
    printf '## File\n`core/widget.sh` — widget_ok.\n\n'
    printf '## Mutation\nFlip widget_ok'"'"'s return.\n\n'
    printf '## Patch\n```bash\n'
    printf "sed -i.bak 's/return 0/return 1/' core/widget.sh && rm -f core/widget.sh.bak\n"
    printf '```\n\n'
    printf '## Expected failing test\n`tests/unit/widget-test.sh` — runs widget_ok.\n\n'
    printf '## Result\nCaught.\n\n'
    printf '## Test\n```bash\nbash tests/unit/widget-test.sh\n```\n'
} > "$SB/tests/mutation/flip.md"
( cd "$SB" && "$REAL_GIT" init -q && "$REAL_GIT" config user.email t@t \
    && "$REAL_GIT" config user.name t && "$REAL_GIT" config commit.gpgsign false \
    && "$REAL_GIT" add -A && "$REAL_GIT" commit -q -m seed ) >/dev/null 2>&1
( cd "$SB" && env PATH="$GT_ONLY" TMPDIR="$TEST_TEMP_DIR/_tmp" \
    ZBUILD_MUTATION_TEST_TIMEOUT=90 ZBUILD_MUTATION_KILL_GRACE=70 ZBUILD_MUTATION_PARALLEL_JOBS=1 \
    bash scripts/run-mutation.sh ) >"$TEST_TEMP_DIR/s2.out" 2>&1 || true
assert_contains "[S2] premise: the tier scored the mutant" "$(cat "$TEST_TEMP_DIR/s2.out")" "mutation: 1/1"
assert_eq "[S2] each mutant's test runs under its bound, with no timeout program" "90" "$(_armed mutant-flip.md)"

# ─── S3/S4: route.sh, both paths ─────────────────────────────────────────────
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$HOME/.zbuild"; printf 'bootstrap' > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1
CLBIN="$TEST_TEMP_DIR/claude-bin"; mkdir -p "$CLBIN"
{ printf '#!/usr/bin/env bash\n'; _await call; cat <<'MOCK'
cat >/dev/null
jq -n '{type:"result",result:"done\nLOOP_COMPLETE",usage:{input_tokens:1,output_tokens:1}}'
MOCK
} > "$CLBIN/claude"
chmod +x "$CLBIN/claude"
REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO"
( cd "$REPO" && "$REAL_GIT" init -q && "$REAL_GIT" config user.email t@t && "$REAL_GIT" config user.name t \
    && echo seed > seed.txt && "$REAL_GIT" add seed.txt && "$REAL_GIT" commit -q -m seed ) >/dev/null 2>&1
printf 'Do the work.\n' > "$TEST_TEMP_DIR/prompt.txt"
cat > "$TEST_TEMP_DIR/template.yaml" <<'YAML'
id: standard
name: Standard Pipeline
extends: null
defaults:
  strategy: fanout
stages:
  - id: build
YAML

print_test_section "S3: core/router/route.sh _route_call_claude"
_fresh
(
    export PATH="$CLBIN:$GT_ONLY" ZBUILD_ROUTER_TIMEOUT=600 ZBUILD_CALL_GRACE_S=0
    unset ZBUILD_ROUTER_MAX_TURNS ZBUILD_CURRENT_STAGE ZBUILD_ROUTER_JSON_OUTPUT
    source "$REPO_ROOT/core/pipeline/template.sh"
    source "$REPO_ROOT/core/router/route.sh"
    route_to_model "T2" "ping" --skip-precondition
) >"$TEST_TEMP_DIR/s3.out" 2>&1 || true
assert_eq "[S3] the model call runs under its bound, with no timeout program" "600" "$(_armed call)"

print_test_section "S4: core/router/route.sh route_to_model_loop"
_fresh
_s4="$TEST_TEMP_DIR/s4"; mkdir -p "$_s4/events" "$_s4/state/artifacts/stage-io"; : > "$_s4/events/events.jsonl"
(
    export PATH="$CLBIN:$GT_ONLY" ZBUILD_ROUTER_TIMEOUT=600 ZBUILD_CALL_GRACE_S=0
    export ZBUILD_EVENTS_DIR="$_s4/events" ZBUILD_EVENTS_JSONL="$_s4/events/events.jsonl"
    export ZBUILD_STATE_DIR="$_s4/state" ZBUILD_RUN_ID="timeout-sites-$$" ZBUILD_CURRENT_STAGE=build
    source "$REPO_ROOT/core/event-bus/event-bus.sh"
    source "$REPO_ROOT/core/pipeline/template.sh"
    source "$REPO_ROOT/core/output/stage-io.sh"
    source "$REPO_ROOT/core/router/route.sh"
    load_template "$TEST_TEMP_DIR/template.yaml" >/dev/null 2>&1
    route_to_model_loop T2 "$TEST_TEMP_DIR/prompt.txt" "$REPO"
) >"$TEST_TEMP_DIR/s4.out" 2>&1 || true
assert_eq "[S4] each loop call runs under its bound, with no timeout program" "600" "$(_armed call)"

# ─── S6: the acceptance gate's own runner ────────────────────────────────────
print_test_section "S6: scripts/lib/acceptance-run.sh acceptance_spec_run"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
REPO6="$(setup_git_temp_repo timeout-sites-repo6)"
zb_fixture_repo_tests "$REPO6"   # its test commands (ADR-078 §5)
_fresh
printf '#!/usr/bin/env bash\n# [DSOK-1] ok\n%sexit 0\n' "$(_await acceptance)" > "$REPO6/ok-test.sh"
(
    export PATH="$GT_ONLY" ZBUILD_NEGCTL_KILL_GRACE=60 ZBUILD_NEGCTL_TIMING_LOG=""
    source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"
    zb_repo_tests_load "$REPO6"
    acceptance_spec_run "$REPO6" "$TEST_TEMP_DIR/s6.lines" "" 13 ok-test.sh
) >/dev/null 2>&1 || true
assert_eq "[S6] the run of the test files is under its bound, with no timeout program" "13" "$(_armed acceptance)"

# ─── S7: build's false-completion guard (#1532 unregressed) ──────────────────
print_test_section "S7: a red acceptance testfile still yields inert_build"
mkdir -p "$REPO/tests/unit"
_fresh
printf '#!/usr/bin/env bash\n%sexit 1\n' "$(_await build-check)" > "$REPO/tests/unit/red-test.sh"
_s7="$(
    export PATH="$GT_ONLY" ZBUILD_NEGCTL_TIMING_LOG="" ZBUILD_NEGCTL_TIMEOUT=60 ZBUILD_TEST_FILE_TIMEOUT=110
    source "$REPO_ROOT/plugins/agent/build/lib/summary.sh" >/dev/null 2>&1
    _build_guard_false_completion "tests/unit/red-test.sh" "$REPO" 2>/dev/null
)" || true
assert_eq "[S7] the red testfile is reported (the inert_build trigger)" "tests/unit/red-test.sh" "$_s7"
assert_eq "[S7] ...and it ran under its bound, with no timeout program" "110" "$(_armed build-check)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
