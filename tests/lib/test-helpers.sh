#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  zBuild test-helpers — Shared test harness for all unit tests        ║
# ║  Source this from any *-test.sh file to get assert_*, setup, teardown    ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# Usage:
#   SCRIPT_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
#   source "$SCRIPT_DIR/lib/test-helpers.sh"
#
# Provides:
#   Colors, counters, assert_pass/fail/eq/contains/contains_regex/gt/json_key
#   setup_test_env / cleanup_test_env  (temp dir, mock PATH, mock HOME)
#   print_test_header / print_test_results
#   Mock helpers: mock_binary, mock_jq, mock_git, mock_gh, mock_claude

[[ -n "${_TEST_HELPERS_LOADED:-}" ]] && return 0
_TEST_HELPERS_LOADED=1
# #2588 (ADR-012): no test sees a real credential. On a CI runner the job's
# token and the model provider's keys are in the environment; a test that
# printed one (#2532 run 45102665787) had it revoked by push protection.
# Cleared when the harness is sourced (every test sources it, even one that
# never calls setup_test_env) and again by setup_test_env.
_zb_test_clear_credentials() {
    unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN \
        CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_API_KEY
}
_zb_test_clear_credentials

# ─── Re-entrancy guard (#971): refuse a test invoked inside another test run ──
# Every *-test.sh sources this file first, so this is the universal chokepoint.
# A test executed from WITHIN another test run — e.g. the ablation negctl/
# reachability gates run `bash <changed-test>` directly — would re-enter the gate
# logic and fork-bomb the pipeline test stage (the recurring #929/#983/#971 class).
# The #983 guard in run-tests.sh only catches run-tests.sh-mediated nesting; the
# ablation's direct `bash` bypasses it. This guard catches BOTH paths.
# The sentinel has NO leading underscore so env-scrub's ^(ZBUILD_|_TPL_) clears it
# at every fresh-user-shell boundary (the pipeline test stage), avoiding a stale-
# value false refusal. Fixture-isolated nested runs set ZBUILD_TESTS_DIR and are
# exempt (mirrors the #983 guard's exemption). The guard fires ONLY when $0 is a
# `*-test.sh` being EXECUTED (`bash <test>.sh` — the ablation/fork-bomb path), not
# when a script merely sources this file for introspection (`bash -c "source …"`,
# where $0 is `bash`) — so test-helpers' own self-tests are unaffected.
if [[ -n "${ZBUILD_TEST_EXEC_ACTIVE:-}" && -z "${ZBUILD_TESTS_DIR:-}" && "${0##*/}" == *-test.sh ]]; then
    echo "test-helpers.sh: refusing nested test invocation (re-entrancy guard #971)" >&2
    exit 2
fi
export ZBUILD_TEST_EXEC_ACTIVE=1

# The vision admission gate (ADR-049 / #1360) enforces a conforming vision doc by
# default. Fixture-based tests spin up temp repos with no vision doc and are not
# testing vision, so they must opt out. Tests that DO exercise the gate set the mode inline
# per-case, which overrides this default. Real (non-test) runs never source this
# file, so dogfood-on-zbuild still enforces against the real .zbuild/vision.md.
export ZBUILD_VISION_GATE="${ZBUILD_VISION_GATE:-off}"

# ─── Colors ──────────────────────────────────────────────────────────────────
CYAN='\033[38;2;0;212;255m'
GREEN='\033[38;2;74;222;128m'
RED='\033[38;2;248;113;113m'
# shellcheck disable=SC2034
YELLOW='\033[38;2;250;204;21m'
# shellcheck disable=SC2034
PURPLE='\033[38;2;168;85;247m'
DIM='\033[2m'
BOLD='\033[1m'
RESET='\033[0m'

# ─── Counters ────────────────────────────────────────────────────────────────
PASS=0
FAIL=0
TOTAL=0
SKIP=0
FAILURES=()

# ─── Auto-initialize TEST_TEMP_DIR ──────────────────────────────────────────
# Many test files use TEST_TEMP_DIR in their setup_env() without calling
# setup_test_env(). Auto-create a temp dir so $TEST_TEMP_DIR is never empty.
# Save originals now so cleanup_test_env() can always restore them.
ORIG_HOME="${HOME}"
ORIG_PATH="${PATH}"
# Sandbox ZBUILD_STATE_DIR and ZBUILD_ARTIFACT_DIR so stage-io writes during
# tests never escape to the outer pipeline's state directory (#1713).
# `+set` records SET-ness separately from the value: `${VAR:-}` collapses "unset"
# and "set but empty" into the same "", and cleanup would then unset a variable
# the caller had deliberately exported as empty. `${VAR-}` (no colon) keeps an
# empty value as empty.
ORIG_STATE_DIR_SET="${ZBUILD_STATE_DIR+set}"
ORIG_STATE_DIR="${ZBUILD_STATE_DIR-}"
ORIG_ARTIFACT_DIR_SET="${ZBUILD_ARTIFACT_DIR+set}"
ORIG_ARTIFACT_DIR="${ZBUILD_ARTIFACT_DIR-}"
# Track the auto-created temp dir separately so cleanup always removes it,
# even if individual tests later reassign TEST_TEMP_DIR in their own setup_env.
AUTO_TEST_TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/zb-test-auto.XXXXXX")
TEST_TEMP_DIR="$AUTO_TEST_TEMP_DIR"
# Wave 19-L (#751 Copilot review): freeze the tmp-root at source time so
# the master trap's prefix guard stays valid even when tests re-export
# TMPDIR (e.g., to $TEST_TEMP_DIR/_tmp for sandbox mktemp shims).
_ZB_TEST_TMP_ROOT="${TMPDIR:-/tmp}"
_ZB_TEST_TMP_ROOT="${_ZB_TEST_TMP_ROOT%/}"
mkdir -p "$TEST_TEMP_DIR/home/.zbuild"
mkdir -p "$TEST_TEMP_DIR/bin"
mkdir -p "$TEST_TEMP_DIR/_tmp"
# Sandbox mktemp shim — macOS plain `mktemp`/`mktemp -d` (no template) ignores
# $TMPDIR and uses /var/folders which is write-blocked in the sandbox.
# Route templateless calls through a writable directory.
# Linux mktemp respects $TMPDIR natively so no shim is needed there; installing
# one would break test setup_env() loops that do `ln -sf "$(command -v mktemp)"`
# because command -v resolves to the shim itself (same-file ln error).
if [[ "$(uname -s 2>/dev/null)" == "Darwin" ]]; then
    printf '#!/usr/bin/env bash\n_s="%s"\nif [[ $# -eq 0 ]]; then exec /usr/bin/mktemp "$_s/tmp.XXXXXX"; fi\nif [[ $# -eq 1 && "$1" == "-d" ]]; then exec /usr/bin/mktemp -d "$_s/tmpd.XXXXXX"; fi\nexec /usr/bin/mktemp "$@"\n' \
        "$TEST_TEMP_DIR/_tmp" > "$TEST_TEMP_DIR/bin/mktemp"
    chmod +x "$TEST_TEMP_DIR/bin/mktemp"
fi
export PATH="$TEST_TEMP_DIR/bin:$PATH"
# ─── Child-process killer (used by master trap) ──────────────────────────────
_kill_test_children() {
    local pids
    pids=$(jobs -p 2>/dev/null) || true
    # shellcheck disable=SC2086  # word splitting intentional to pass multiple PIDs
    [[ -n "$pids" ]] && kill $pids 2>/dev/null || true
    pkill -P $$ 2>/dev/null || true
    wait 2>/dev/null || true
}

# ─── Script-level cleanup hook — override in each test script ────────────────
# Default is a no-op; scripts set: _test_cleanup_hook() { cleanup_env; }
_test_cleanup_hook() { :; }

# ─── Master trap — kills children, calls hook, removes auto temp dir ─────────
# _HARNESS_SIGNAL: set by dedicated INT/TERM wrappers before calling cleanup,
# so _test_harness_cleanup can re-raise and exit 128+signal instead of
# returning into the interrupted test body (which would produce bogus failures).
# _HARNESS_CLEANED_UP: idempotency guard — prevents double cleanup when both
# a signal handler and the EXIT trap would otherwise call the body.
_HARNESS_SIGNAL=""
_HARNESS_CLEANED_UP=0

_test_harness_cleanup() {
    [[ "${_HARNESS_CLEANED_UP:-0}" == "1" ]] && return 0
    _HARNESS_CLEANED_UP=1
    _kill_test_children
    _test_cleanup_hook
    if [[ -n "${AUTO_TEST_TEMP_DIR:-}" && -d "$AUTO_TEST_TEMP_DIR" ]]; then
        rm -rf "$AUTO_TEST_TEMP_DIR"
    fi
    # Wave 19-L (#749): rm each named TEST_TEMP_DIR setup_test_env created
    # so tests that forgot _test_cleanup_hook / cleanup_test_env stop
    # leaking. Path-prefix guard against accidental rm-rf-/: each tracked
    # path must live under the source-time tmp-root captured in
    # _ZB_TEST_TMP_ROOT. Using the CURRENT $TMPDIR would fail when tests
    # re-export TMPDIR (Copilot review #751); the source-time root is
    # stable for the process lifetime since AUTO_TEST_TEMP_DIR was created
    # there. (mktemp -d always returns an absolute path so the prefix
    # check is meaningful.)
    local _trk
    for _trk in "${_TRACKED_TEST_TEMP_DIRS[@]:-}"; do
        [[ -z "$_trk" ]] && continue
        [[ "$_trk" == "$_ZB_TEST_TMP_ROOT"/* ]] || continue
        [[ -d "$_trk" ]] && rm -rf "$_trk" 2>/dev/null || true
    done
    # Signal-triggered teardown: clear both the signal trap and EXIT so the
    # re-raised signal exits with 128+N (143/130) without running EXIT again.
    if [[ -n "${_HARNESS_SIGNAL:-}" ]]; then
        trap - "${_HARNESS_SIGNAL}" EXIT
        kill -"${_HARNESS_SIGNAL}" $$
    fi
}

# Thin wrappers installed for TERM and INT: record the in-flight signal name
# then call the shared cleanup body. The cleanup body re-raises at the tail
# so the process exits 128+signal instead of returning into the test body.
_harness_signal_handler() {
    local _sig="$1"
    _HARNESS_SIGNAL="$_sig"
    _test_harness_cleanup
}

# Wave 19-L: initialize the tracking array (declared here so setup_test_env
# can += without `unbound variable` under set -u).
_TRACKED_TEST_TEMP_DIRS=()
trap '_test_harness_cleanup' EXIT
trap '_harness_signal_handler INT'  INT
trap '_harness_signal_handler TERM' TERM

# ─── Assertions ──────────────────────────────────────────────────────────────

# A file's result lines are what its own shell counts (ADR-078 §3): the path is
# taken here and hidden from child processes, and only this shell writes to it.
_ZB_RL="${ZBUILD_RESULT_LINES:-}"; _ZB_RL_PID="$BASHPID"; unset ZBUILD_RESULT_LINES

# _zb_result_line <status> <label> [message] — the assertion as one result line
# for scripts/test-results.sh, when run by scripts/run-tests.sh.
_zb_result_line() {
    [[ -n "$_ZB_RL" && "$BASHPID" == "$_ZB_RL_PID" ]] || return 0
    local d="${2//$'\n'/ ⏎ }" m="${3:-}"; d="${d//$'\t'/ }"; m="${m//$'\t'/ }"
    { if [[ -n "$m" ]]; then printf '%s\t%s\t%s\n' "$1" "$d" "${m//$'\n'/ ⏎ }"; else printf '%s\t%s\n' "$1" "$d"; fi; } 2>/dev/null >> "$_ZB_RL" || true
}

assert_pass() {
    local desc="$1"
    TOTAL=$((TOTAL + 1))
    PASS=$((PASS + 1))
    _zb_result_line passed "$desc"
    # #600: ZBUILD_TEST_QUIET=1 suppresses per-assertion echoes to keep the
    # pipeline test-stage banner compact. Counters still update; assert_fail
    # is intentionally NOT gated (failures always surface).
    [[ "${ZBUILD_TEST_QUIET:-0}" == "1" ]] && return 0
    echo -e "  ${GREEN}✓${RESET} ${desc}"
}

assert_fail() {
    # #2460: a label or a message that spans lines is printed on one line, its
    # line breaks shown as ⏎ — a reader of the output keeps a failure's line.
    local desc="${1//$'\n'/ ⏎ }"
    local detail="${2:-}"; detail="${detail//$'\n'/ ⏎ }"
    TOTAL=$((TOTAL + 1))
    FAIL=$((FAIL + 1))
    FAILURES[${#FAILURES[@]}]="$desc"
    _zb_result_line failed "$desc" "$detail"
    echo -e "  ${RED}✗${RESET} ${desc}"
    # An `if`, not `[[ … ]] && …` as the last line: with no detail that returned
    # 1, and under `set -e` the file stopped at its first failure — every later
    # assertion went unmeasured (#2234; 13 SPECs on #1835).
    if [[ -n "$detail" ]]; then echo -e "    ${DIM}${detail}${RESET}"; fi
    return 0
}

assert_eq() {
    local desc="$1"
    local expected="$2"
    local actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        assert_pass "$desc"
    else
        # #2454: a value with a line break is shown quoted, its breaks as ⏎, on
        # the one detail line — the test stage keeps only that line, and
        # "got: 0⏎0" printed over two lines read as "got: 0".
        [[ "$expected" == *$'\n'* ]] && expected="\"${expected//$'\n'/⏎}\""
        [[ "$actual" == *$'\n'* ]] && actual="\"${actual//$'\n'/⏎}\""
        assert_fail "$desc" "expected: $expected, got: $actual"
    fi
}

# assert_contains_lines <desc> <haystack> <needle> — <needle>, of one or more
# lines, is in <haystack> as its words in sequence: spacing and line breaks
# aside, so it does not check line boundaries (#2609: a block answer form; a
# test may have flattened the haystack's spacing).
assert_contains_lines() {
    local -a _acl_h=() _acl_n=()
    read -r -d '' -a _acl_h <<< "$2" || true; read -r -d '' -a _acl_n <<< "$3" || true
    if [[ " ${_acl_h[*]} " == *" ${_acl_n[*]} "* ]]; then assert_pass "$1"; else assert_fail "$1" "output missing: ${3//$'\n'/⏎}"; fi
}

assert_contains() {
    local desc="$1"
    local haystack="$2"
    local needle="$3"
    if grep -qF -- "$needle" <<< "$haystack" 2>/dev/null; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "output missing: $needle"
    fi
}

assert_contains_regex() {
    local desc="$1"
    local haystack="$2"
    local pattern="$3"
    if grep -qE -- "$pattern" <<< "$haystack" 2>/dev/null; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "output missing pattern: $pattern"
    fi
}

assert_gt() {
    local desc="$1"
    local actual="$2"
    local threshold="$3"
    if [[ "$actual" -gt "$threshold" ]] 2>/dev/null; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "expected >$threshold, got: $actual"
    fi
}

assert_json_key() {
    local desc="$1"
    local json="$2"
    local key="$3"
    local expected="$4"
    local actual
    actual=$(echo "$json" | jq -r "$key" 2>/dev/null)
    if [[ "$actual" == "$expected" ]]; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "key $key: expected $expected, got: $actual"
    fi
}

assert_exit_code() {
    local desc="$1"
    local expected="$2"
    local actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        assert_pass "$desc (exit $actual)"
    else
        assert_fail "$desc" "expected exit code: $expected, got: $actual"
    fi
}

assert_file_exists() {
    local desc="$1"
    local filepath="$2"
    if [[ -f "$filepath" ]]; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "file not found: $filepath"
    fi
}

assert_file_not_exists() {
    local desc="$1"
    local filepath="$2"
    if [[ ! -f "$filepath" ]]; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "file should not exist: $filepath"
    fi
}

# ─── Test Environment ────────────────────────────────────────────────────────

# ─── Which engine locations a test may share (#2252 F, #1910) ────────────────
# Every ZBUILD_* variable naming a place the engine WRITES is cleared per test,
# so it falls back to the sandboxed $HOME (below) or whatever the test sets
# after setup. The pipeline's test stage exports ZBUILD_STATE_ROOT, a cost
# ledger and a cache dir for the suite it runs; clearing only STATE_DIR and
# ARTIFACT_DIR let every test file share one stage-io folder and seq counter
# (#2032 run 36969130031). tests/unit/test-env-isolation-test.sh fails on any
# location variable the engine reads that is in neither list. The run's
# deadline is cleared too: a test's own runs have their own (ADR-021 §5).
_ZB_TEST_ISOLATED_VARS=(
    ZBUILD_STATE_ROOT ZBUILD_STATE_DIR ZBUILD_ARTIFACT_DIR ZBUILD_STATE_FILE
    ZBUILD_DATA_ROOT ZBUILD_RUN_ROOT ZBUILD_POOL_ROOT ZBUILD_SCRATCH_ROOT
    ZBUILD_WORKTREE_ROOT ZBUILD_STAGE_INPUTS ZBUILD_STAGE_BLOCKS ZBUILD_STAGE_FILE ZBUILD_STAGES_ROOT
    ZBUILD_CYCLE_FEEDBACK_DIR ZBUILD_NEGCTL_ARTIFACT_DIR
    ZBUILD_RUN_START_MARKER ZBUILD_EVENTS_DIR ZBUILD_EVENTS_JSONL
    ZBUILD_MEMORY_DB ZBUILD_CACHE_DIR ZBUILD_COST_LEDGER ZBUILD_ROUTER_TOOL_USES_FILE ZBUILD_ROUTER_OPENED_FILE ZBUILD_ROUTE_CALL ZBUILD_ROUTE_BASE_CODE
    ZBUILD_WIKI_ROOT ZBUILD_INSTALL_DIR ZBUILD_BIN_DIR ZBUILD_RSC_REPO_ROOT
    ZBUILD_RUN_DEADLINE
)
# Code, config and the test runner's own channels: read, or deliberately shared
# by run-tests.sh across files (the timing file).
_ZB_TEST_INHERITED_VARS=(
    ZBUILD_PLUGINS_ROOT ZBUILD_PLUGINS_DIR ZBUILD_PLUGIN_DIR
    ZBUILD_CONTRACT_LIB_DIR ZBUILD_REPO_ROOT ZBUILD_MAIN_REPO_ROOT ZBUILD_PROJECT_ROOT
    ZBUILD_CONFIG_FILE ZBUILD_MODELS_FILE ZBUILD_DISABLED_FILE
    ZBUILD_SECRET_SCAN_ALLOWLIST_FILE ZBUILD_TESTS_DIR ZBUILD_MUTATION_DIR
    ZBUILD_TEST_TIMING_FILE ZBUILD_TEST_DURATIONS_FILE ZBUILD_DISCOVERY_MEMO_DIR ZBUILD_RELEASE_LOCAL_DIR ZBUILD_RELEASE_VERSION_FILE
)

# _zb_test_stage_blocks <dir> — the engine's three blocks for a stage that has
# no repository settings, no earlier stage and no manifest, written with the
# engine's own writers (#1799: never hand-made).
_zb_test_stage_blocks() {
    local dir="$1"
    (
        # shellcheck source=../../scripts/lib/stage-prompt.sh
        source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-prompt.sh" || exit 1
        mkdir -p "$dir" "$dir/repo" "$dir/state" || exit 1
        _stage_block_from_repo test-stage "$dir/repo" > "$dir/from-repo.md"
        _stage_blocks_write_pw_rules "$dir" test-stage "$dir/state" "$dir/no-manifest.yaml" \
            "$dir/plugins" "" "$dir/repo"
    ) 2>/dev/null
}

# zb_test_previous_work <state_file> <plugins_root> [consumer] — the engine's
# Records block a later stage receives (ADR-067 §2), from the engine's
# own writers. The flow is the caller's _TPL_STAGES.
zb_test_previous_work() {
    local state_file="$1" proot="$2" consumer="${3:-later}" sd
    sd="$(dirname "$state_file")"
    (
        # shellcheck source=../../scripts/lib/stage-prompt.sh
        source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-prompt.sh" || exit 1
        declare -F _inputs_resolve_stage >/dev/null 2>&1 \
            || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/core/pipeline/input-resolve.sh" || exit 1
        _stage_block_previous_work "$consumer" "$sd" "$proot" \
            "$(_inputs_resolve_stage "$consumer" "$proot" "$sd")" "$sd"
    ) 2>/dev/null
}

setup_test_env() {
    local test_name="${1:-zb-test}"
    # Clean up auto-created temp dir and create a named one
    [[ -n "$TEST_TEMP_DIR" && -d "$TEST_TEMP_DIR" ]] && rm -rf "$TEST_TEMP_DIR"
    TEST_TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/${test_name}.XXXXXX")
    # Wave 19-L (#749): register the named TEST_TEMP_DIR for cleanup in the
    # master trap. Without this, tests that forget to set _test_cleanup_hook
    # or call cleanup_test_env leak the named dir. Audit (2026-06-08) found
    # 44 of 245 setup_test_env callsites had this gap → 1,261 leaked dirs.
    # The master trap (_test_harness_cleanup) reads _TRACKED_TEST_TEMP_DIRS
    # and rm -rf's each, in addition to AUTO_TEST_TEMP_DIR.
    _TRACKED_TEST_TEMP_DIRS+=("$TEST_TEMP_DIR")
    _zb_test_clear_credentials
    mkdir -p "$TEST_TEMP_DIR/home/.zbuild"
    mkdir -p "$TEST_TEMP_DIR/bin"
    mkdir -p "$TEST_TEMP_DIR/project"
    mkdir -p "$TEST_TEMP_DIR/logs"

    # ORIG_HOME/ORIG_PATH/ORIG_STATE_DIR already saved at source time.
    export HOME="$TEST_TEMP_DIR/home"
    export PATH="$TEST_TEMP_DIR/bin:$PATH"
    # A test runs this checkout's CLI on purpose, not an install (ADR-023 §1);
    # the engine guards' own test unsets it.
    export ZBUILD_DEV_ENGINE=1
    # Unset ZBUILD_STATE_DIR and ZBUILD_ARTIFACT_DIR so any ambient pipeline
    # values do not leak into this test process (#1713). stage-io falls back to
    # ${HOME}/.zbuild/state (sandboxed above) when both are unset, landing all
    # writes in the sandbox. We unset rather than redirect to avoid perturbing
    # callers that manage their own artifact paths after setup.
    mkdir -p "$TEST_TEMP_DIR/home/.zbuild/state"
    # #2252 F: every written location, not only STATE_DIR / ARTIFACT_DIR.
    unset "${_ZB_TEST_ISOLATED_VARS[@]}"
    # The event bus resolves its paths when it is SOURCED — usually before this
    # call, with the real $HOME — so clearing them would leave it nowhere to
    # write, and leaving them would write under the real ~/.zbuild. Point them
    # into this test's own folder; a test that wants its own sets them after.
    export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
    export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
    mkdir -p "$ZBUILD_EVENTS_DIR"
    export NO_GITHUB=true
    export GIT_TERMINAL_PROMPT=0
    # ADR-005: a run's issue claim never reaches GitHub from a test — NO_GITHUB
    # skips it, and a test that unsets NO_GITHUB still claims on a local store.
    export ZBUILD_CLAIM_BACKEND=local-fs ZBUILD_CLAIM_STORE="$TEST_TEMP_DIR/claim-store"
    # ADR-054: the test's own stages folder, the repository's stage files linked
    # in; a test plugin made later adds its own (zb_test_stages), in any shell.
    zb_test_stages_root

    # ADR-067 §2: a stage that calls a model composes its prompt with the
    # engine's three blocks, which plugin_hook_call writes at dispatch. A test
    # that calls a stage's run function directly gets a minimal set, written by
    # the engine's own code; a test about the blocks sets its own.
    _zb_test_stage_blocks "$TEST_TEMP_DIR/stage-blocks" \
        && export ZBUILD_STAGE_BLOCKS="$TEST_TEMP_DIR/stage-blocks"

    # Prevent CI-environment leakage into the test subprocess.
    # GitHub Actions exports WORKSPACE_BRANCH and (in some workflows) CI_MODE; if
    # those leak into stage-level unit tests they silently divert intake into the
    # CI-workspace-branch path, breaking branch-creation assertions.
    unset WORKSPACE_BRANCH CI_MODE

    # Link real jq if available
    if command -v jq >/dev/null 2>&1; then
        ln -sf "$(command -v jq)" "$TEST_TEMP_DIR/bin/jq"
    fi

    # Mock timeout — macOS doesn't have GNU coreutils timeout by default
    if ! command -v timeout >/dev/null 2>&1; then
        cat > "$TEST_TEMP_DIR/bin/timeout" <<'TIMEOUT_EOF'
#!/usr/bin/env bash
shift  # skip the timeout duration
exec "$@"
TIMEOUT_EOF
        chmod +x "$TEST_TEMP_DIR/bin/timeout"
    fi

    # Sandbox mktemp shim — macOS only (see auto-init comment above for rationale).
    mkdir -p "$TEST_TEMP_DIR/_tmp"
    if [[ "$(uname -s 2>/dev/null)" == "Darwin" ]]; then
        printf '#!/usr/bin/env bash\n_s="%s"\nif [[ $# -eq 0 ]]; then exec /usr/bin/mktemp "$_s/tmp.XXXXXX"; fi\nif [[ $# -eq 1 && "$1" == "-d" ]]; then exec /usr/bin/mktemp -d "$_s/tmpd.XXXXXX"; fi\nexec /usr/bin/mktemp "$@"\n' \
            "$TEST_TEMP_DIR/_tmp" > "$TEST_TEMP_DIR/bin/mktemp"
        chmod +x "$TEST_TEMP_DIR/bin/mktemp"
    fi
}

# ─── The rest, in the order it ran when this was one file ───────────────────
# Split to keep each file under 500 lines (ADR-065); each part is a piece of
# this file, sourced here, never on its own.
# shellcheck source=./test-helpers-mocks.sh
source "${BASH_SOURCE[0]%/*}/test-helpers-mocks.sh"
# shellcheck source=./test-helpers-run.sh
source "${BASH_SOURCE[0]%/*}/test-helpers-run.sh"
# shellcheck source=./test-timer.sh
source "${BASH_SOURCE[0]%/*}/test-timer.sh"
# shellcheck source=./test-helpers-repos.sh
source "${BASH_SOURCE[0]%/*}/test-helpers-repos.sh"
# shellcheck source=./record-fixtures.sh
source "${BASH_SOURCE[0]%/*}/record-fixtures.sh"
# shellcheck source=./stage-fixtures.sh
source "${BASH_SOURCE[0]%/*}/stage-fixtures.sh"
