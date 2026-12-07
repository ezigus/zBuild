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
# testing vision, so they must opt out — same hermeticity precedent as
# ZBUILD_CONTRACT_VALIDATOR. Tests that DO exercise the gate set the mode inline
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

assert_pass() {
    local desc="$1"
    TOTAL=$((TOTAL + 1))
    PASS=$((PASS + 1))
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
# location variable the engine reads that is in neither list.
_ZB_TEST_ISOLATED_VARS=(
    ZBUILD_STATE_ROOT ZBUILD_STATE_DIR ZBUILD_ARTIFACT_DIR ZBUILD_STATE_FILE
    ZBUILD_DATA_ROOT ZBUILD_RUN_ROOT ZBUILD_POOL_ROOT ZBUILD_SCRATCH_ROOT
    ZBUILD_WORKTREE_ROOT ZBUILD_STAGE_INPUTS ZBUILD_STAGE_BLOCKS
    ZBUILD_CYCLE_FEEDBACK_DIR ZBUILD_NEGCTL_ARTIFACT_DIR
    ZBUILD_RUN_START_MARKER ZBUILD_EVENTS_DIR ZBUILD_EVENTS_JSONL
    ZBUILD_MEMORY_DB ZBUILD_CACHE_DIR ZBUILD_COST_LEDGER ZBUILD_ROUTER_TOOL_USES_FILE ZBUILD_ROUTER_OPENED_FILE ZBUILD_ROUTE_CALL ZBUILD_ROUTE_BASE_CODE
    ZBUILD_WIKI_ROOT ZBUILD_INSTALL_DIR ZBUILD_BIN_DIR ZBUILD_RSC_REPO_ROOT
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
# Previous work block a later stage receives (ADR-067 §8), from the engine's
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

    # ADR-067 §8: a stage that calls a model composes its prompt with the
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

# ─── Reserved test identity (#1921 follow-up) ───────────────────────────────
# Tests used real issue numbers as identity fixtures — 25 of the 29 in use were
# live issues or PRs, and #42 is still OPEN. A run keyed to one of those writes
# fabricated prior work onto that issue's state branch; measured on this repo,
# zbuild/state/issue-999 held 68 commits of test payloads and issue-698 held 121.
# Now that CI chains and pushes (#1970, #2006), that reaches origin.
#
# 9_0000000+ is unreachable: this repo is ~2000 issues in. A stray
# zbuild/state/issue-9xxxxxxx ref is therefore unmistakably test residue, safe to
# reclaim, and can never be confused with someone's work.
# The floor of the reserved range. Read by lint-test-identity and the hygiene
# test; zb_test_issue composes its ids to always land at or above it.
ZB_TEST_ISSUE_FLOOR=90000000
export ZB_TEST_ISSUE_FLOOR

# Sequential within a test file: 90000001, 90000002, … Files repeat the same ids,
# which is safe because each runs in its own throwaway repo — and if one ever
# escapes, the number identifies it instantly.
# The counter lives in a FILE, not a shell variable: callers use $(zb_test_issue),
# which runs in a subshell, so an in-memory counter would never advance and every
# call would return the same id.
#
# The id is keyed on the PID so two test files running in PARALLEL never mint the
# same one. They otherwise all start at 90000001, and the teardown below deletes
# refs from the SHARED checkout — so one file's cleanup could delete a ref another
# file was still asserting on. The unit tier is parallel by default (#984), and
# more cores make that likelier, which is why it showed on Linux CI first.
#
# Shape: 9 + PID%1000 (3) + seq (4) — always 8 digits, always >= 90000000.
zb_test_issue() {
    local dir="${TEST_TEMP_DIR:-${TMPDIR:-/tmp}}"
    local f="$dir/.zb-test-issue-seq"
    local n=0
    [[ -r "$f" ]] && n="$(cat "$f" 2>/dev/null || printf '0')"
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    n=$(( n + 1 ))
    printf '%d' "$n" > "$f" 2>/dev/null || true
    local id
    id="$(printf '9%03d%04d' "$(( $$ % 1000 ))" "$n")"
    # Record it, so teardown removes exactly the refs THIS file minted rather
    # than every reserved ref it happens to find.
    printf '%s\n' "$id" >> "$dir/.zb-test-issue-minted" 2>/dev/null || true
    printf '%s' "$id"
}

# Goal fixtures get the same treatment: the marker makes zbuild/state/goal-<hash>
# traceable back to a test even though the hash itself is opaque.
#
# The hash is RECORDED as it is handed out, exactly as zb_test_issue records ids.
# Without that, goal refs had no teardown and no guard — which is precisely how
# the leak fixed in this branch survived a full identity sweep unnoticed. The
# derivation mirrors zbuild_goal_key: sha256 of the text with all whitespace
# stripped, truncated to 12 hex.
zb_test_goal() {
    local text; text="$(printf '[zb-test] %s' "${1:-fixture}")"
    local dir="${TEST_TEMP_DIR:-${TMPDIR:-/tmp}}"
    local h
    h="$(printf '%s' "$text" | tr -d '[:space:]' | shasum -a 256 | cut -c1-12)"
    printf '%s\n' "$h" >> "$dir/.zb-test-goal-minted" 2>/dev/null || true
    printf '%s' "$text"
}

# zb_test_repo_spy <log> — git and grep run for real, each first writing a line
# "<working directory> :: <arguments>" to <log> (#2615, ADR-012): a test can then
# show the code under test never read the checkout the suite runs from.
zb_test_repo_spy() {
    local log="$1" bin="$TEST_TEMP_DIR/spy-bin" t real
    mkdir -p "$bin"; : > "$log"
    for t in git grep; do
        real="$(command -v "$t")"
        printf '#!/usr/bin/env bash\nprintf "%%s :: %%s\\n" "$PWD" "$*" >> "%s"\nexec "%s" "$@"\n' "$log" "$real" > "$bin/$t"
        chmod +x "$bin/$t"
    done
    export PATH="$bin:$PATH"
}

# zb_test_repo_spy_hits <log> <dir> — the logged calls that ran in <dir> or
# named it or a path under it. (A call by absolute path, /usr/bin/git, is not
# seen: the spy is on PATH.)
zb_test_repo_spy_hits() {
    local l
    while IFS= read -r l; do
        # Run in it, or naming it or a path under it (-C <dir>, an absolute path).
        [[ "${l%% :: *}" == "$2" || "${l%% :: *}" == "$2/"* || "${l#* :: }" == *"$2 "* || "${l#* :: }" == *"$2" || "${l#* :: }" == *"$2/"* ]] && printf '%s\n' "$l"
    done < "$1"
    return 0
}

# A throwaway repo WITH an origin. setup_git_temp_repo builds the working tree;
# this adds the bare remote a push needs. Promoted out of persist-stage-test.sh,
# where it lived as _mk_repo.
zb_test_repo() {
    local name="${1:-zbrepo}"
    local remote="$TEST_TEMP_DIR/$name-remote.git"
    local repo
    repo="$(setup_git_temp_repo "$name")" || return 1
    local real_git; real_git="$(command -v git 2>/dev/null || echo /usr/bin/git)"
    (
        "$real_git" init -q --bare "$remote"
        cd "$repo" || exit 1
        "$real_git" remote add origin "$remote"
        "$real_git" push -q -u origin main
    ) >/dev/null 2>&1 || return 1
    printf '%s\n' "$repo"
}

# Reserved-range state refs in a repo (default: the real checkout). Used by both
# the teardown below and the suite-wide hygiene guard.
# shellcheck disable=SC2120  # callers live in tests/, which CI's shellcheck step
# does not scan (it covers scripts core plugins), so the optional repo argument
# looks unpassed from inside this file alone.
zb_test_reserved_refs() {
    local repo="${1:-${REPO_ROOT:-$PWD}}"
    # Prefix glob, then a NUMERIC filter — not 'issue-9???????'. That counted
    # characters, so it covered 90000000-99999999 only, while lint-test-identity
    # and _cleanup_issue_ref_decision both gate on >= 90000000. An id above the
    # 8-digit range would have passed both and been invisible here.
    local _ref _n
    while IFS= read -r _ref; do
        [[ -n "$_ref" ]] || continue
        _n="${_ref##*/issue-}"
        [[ "$_n" =~ ^[0-9]+$ ]] || continue
        # An explicit if, not `[[ … ]] && printf`: the && form returns non-zero
        # when the test is false, and as the last command in the loop body that
        # aborts callers running under `set -e`.
        if [[ "$_n" -ge "${ZB_TEST_ISSUE_FLOOR:-90000000}" ]]; then
            printf '%s\n' "$_ref"
        fi
    done < <(git -C "$repo" for-each-ref --format='%(refname)' \
        'refs/heads/zbuild/state/issue-9*' 2>/dev/null || true)
}

cleanup_test_env() {
    # Remove state refs THIS FILE minted and may have written into the real
    # checkout. Deliberately not "every reserved ref present": the unit tier runs
    # in parallel, so deleting another file's in-flight ref would fail its
    # assertions. Reserved-range by construction, so a real issue's branch is
    # never touched — not even one already contaminated.
    local _minted="${TEST_TEMP_DIR:-}/.zb-test-issue-minted"
    if [[ -n "${TEST_TEMP_DIR:-}" && -r "$_minted" ]]; then
        local _id
        while IFS= read -r _id; do
            [[ "$_id" =~ ^9[0-9]{7}$ ]] || continue
            git -C "${REPO_ROOT:-$PWD}" update-ref -d \
                "refs/heads/zbuild/state/issue-$_id" 2>/dev/null || true
        done < "$_minted"
    fi
    local _gminted="${TEST_TEMP_DIR:-}/.zb-test-goal-minted"
    if [[ -n "${TEST_TEMP_DIR:-}" && -r "$_gminted" ]]; then
        local _h
        while IFS= read -r _h; do
            [[ "$_h" =~ ^[0-9a-f]{12}$ ]] || continue
            git -C "${REPO_ROOT:-$PWD}" update-ref -d \
                "refs/heads/zbuild/state/goal-$_h" 2>/dev/null || true
        done < "$_gminted"
    fi

    if [[ -n "$TEST_TEMP_DIR" && -d "$TEST_TEMP_DIR" ]]; then
        rm -rf "$TEST_TEMP_DIR" 2>/dev/null || true
    fi
    [[ -n "${ORIG_HOME:-}" ]] && export HOME="$ORIG_HOME" || true
    [[ -n "${ORIG_PATH:-}" ]] && export PATH="$ORIG_PATH" || true
    # Restore ZBUILD_STATE_DIR and ZBUILD_ARTIFACT_DIR to pre-setup values
    # (or unset them if they were not set before this test sourced the helpers).
    if [[ -n "${ORIG_STATE_DIR_SET:-}" ]]; then
        export ZBUILD_STATE_DIR="$ORIG_STATE_DIR"
    else
        unset ZBUILD_STATE_DIR
    fi
    if [[ -n "${ORIG_ARTIFACT_DIR_SET:-}" ]]; then
        export ZBUILD_ARTIFACT_DIR="$ORIG_ARTIFACT_DIR"
    else
        unset ZBUILD_ARTIFACT_DIR
    fi
}

# ─── Mock Helpers ────────────────────────────────────────────────────────────

mock_binary() {
    local name="$1"
    local script="${2:-exit 0}"
    cat > "$TEST_TEMP_DIR/bin/$name" <<MOCK
#!/usr/bin/env bash
$script
MOCK
    chmod +x "$TEST_TEMP_DIR/bin/$name"
}

mock_git() {
    mock_binary "git" 'case "${1:-}" in
    rev-parse)
        if [[ "${2:-}" == "--show-toplevel" ]]; then echo "/tmp/mock-repo"
        elif [[ "${2:-}" == "--abbrev-ref" ]]; then echo "main"
        else echo "/tmp/mock-repo"
        fi ;;
    remote) echo "https://github.com/testuser/testrepo.git" ;;
    branch) echo "" ;;
    log) echo "" ;;
    *) echo "" ;;
esac
exit 0'
}

mock_gh() {
    mock_binary "gh" 'case "${1:-}" in
    api) echo "{}" ;;
    issue) echo "[]" ;;
    pr) echo "[]" ;;
    *) echo "" ;;
esac
exit 0'
}

mock_claude() {
    mock_binary "claude" 'echo "Mock claude response"
exit 0'
}

# Install an envelope-aware mock claude binary on PATH ($TEST_TEMP_DIR/bin).
# Branches on argv: when invoked with `--output-format json` (ADR-018 Pattern 1
# decision #8, #476), wraps the payload in a {type:result,result:...} envelope
# so the router's `.result` extraction finds it. Otherwise emits the payload
# as raw text (legacy text-mode callers).
#
# Usage:
#   install_envelope_mock_claude <payload>                        # payload is inline text
#   install_envelope_mock_claude --file <payload_file>            # payload comes from a file at call time
#   install_envelope_mock_claude --record-argv <path> <payload>   # also record argv to <path>
#   install_envelope_mock_claude --record-prompt <path> <payload> # also record `-p <prompt>` to <path>
#
# Flags may be combined (e.g. --file + --record-argv).
install_envelope_mock_claude() {
    local payload="" payload_file="" argv_record="" prompt_record=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --file)          payload_file="$2"; shift 2 ;;
            --record-argv)   argv_record="$2"; shift 2 ;;
            --record-prompt) prompt_record="$2"; shift 2 ;;
            *)               payload="$1"; shift ;;
        esac
    done
    mkdir -p "$TEST_TEMP_DIR/bin"
    local mock_bin="$TEST_TEMP_DIR/bin/claude"
    cat > "$mock_bin" <<MOCK
#!/usr/bin/env bash
# Auto-generated by install_envelope_mock_claude (#476).
if [[ -n "${argv_record:-}" ]]; then
    printf '%s\n' "\$@" > "$argv_record"
fi
envelope_mode=0
prompt_text=""
while [[ \$# -gt 0 ]]; do
    case "\$1" in
        --output-format|json) envelope_mode=1; shift ;;
        -p) prompt_text="\${2:-}"; shift 2 ;;
        *)  shift ;;
    esac
done
# The router sends the prompt on stdin (#1849: argv overflowed at 128 KiB).
[[ -n "\$prompt_text" ]] || prompt_text="\$(cat)"
if [[ -n "${prompt_record:-}" ]]; then
    printf '%s' "\$prompt_text" > "$prompt_record"
fi
if [[ -n "${payload_file:-}" ]]; then
    payload="\$(cat "$payload_file")"
else
    payload=$(printf '%q' "$payload")
fi
if [[ \$envelope_mode -eq 1 ]]; then
    jq -n --arg r "\$payload" '{type:"result",subtype:"success",result:\$r,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
else
    printf '%s\n' "\$payload"
fi
exit 0
MOCK
    chmod +x "$mock_bin"
}

# Install an envelope-aware ERROR mock claude binary on PATH ($TEST_TEMP_DIR/bin).
# Mirrors install_envelope_mock_claude but simulates a failed `claude` run that
# still prints a JSON result envelope to stdout and exits non-zero — the exact
# shape route.sh persists to its diagnostic sidecar
# (${ZBUILD_ARTIFACT_DIR:-…/artifacts}/stage-io/<stage>-sync-error.raw-claude-output.json).
#
# The default envelope simulates the #1052 dogfood failure: the planner burned
# all its turns exploring the repo and hit max_turns before emitting plan.json:
#   {"type":"result","subtype":"error_max_turns","is_error":true,
#    "num_turns":<N>,"result":"<partial reasoning text>",
#    "usage":{input_tokens:…,output_tokens:…}}
# then `exit 1`.
#
# Everything is tunable via env vars read AT MOCK-INVOCATION TIME (not install
# time), so a test can export a different value just before calling plan_run and
# the same installed binary honors it. This lets one installer cover three cases:
#   (a) max_turns exhaustion (defaults).
#   (b) a non-max_turns crash — set ZBUILD_MOCK_SUBTYPE to e.g. "error" and the
#       discriminator (subtype != error_max_turns) stays on the
#       claude_cli_failed path.
#   (c) a max_turns envelope whose .result IS a valid plan.json — set
#       ZBUILD_MOCK_RESULT to the plan JSON; recovery should salvage it.
#
# Env vars (all optional):
#   ZBUILD_MOCK_SUBTYPE    envelope .subtype     (default: error_max_turns)
#   ZBUILD_MOCK_NUM_TURNS  envelope .num_turns   (default: 25)
#   ZBUILD_MOCK_RESULT     envelope .result      (default: a partial-reasoning blurb)
#   ZBUILD_MOCK_RC         process exit code     (default: 1)
#   ZBUILD_MOCK_IS_ERROR   envelope .is_error    (default: true)
#
# Usage:
#   install_envelope_mock_claude_error                       # max_turns defaults
#   install_envelope_mock_claude_error --record-argv <path>  # also record argv
#   install_envelope_mock_claude_error --record-prompt <path> # also record -p prompt
#
# Flags may be combined. Mirrors install_envelope_mock_claude's recording hooks
# so resume/dogfood tests can assert the captured prompt across runs.
install_envelope_mock_claude_error() {
    local argv_record="" prompt_record=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --record-argv)   argv_record="$2"; shift 2 ;;
            --record-prompt) prompt_record="$2"; shift 2 ;;
            *)               shift ;;
        esac
    done
    mkdir -p "$TEST_TEMP_DIR/bin"
    local mock_bin="$TEST_TEMP_DIR/bin/claude"
    cat > "$mock_bin" <<MOCK
#!/usr/bin/env bash
# Auto-generated by install_envelope_mock_claude_error (#1052).
if [[ -n "${argv_record:-}" ]]; then
    printf '%s\n' "\$@" > "$argv_record"
fi
prompt_text=""
while [[ \$# -gt 0 ]]; do
    case "\$1" in
        -p) prompt_text="\${2:-}"; shift 2 ;;
        *)  shift ;;
    esac
done
# The router sends the prompt on stdin (#1849: argv overflowed at 128 KiB).
[[ -n "\$prompt_text" ]] || prompt_text="\$(cat)"
if [[ -n "${prompt_record:-}" ]]; then
    printf '%s' "\$prompt_text" > "$prompt_record"
fi
# Tunable envelope fields — read at invocation time so a test can vary the
# shape per call without reinstalling the mock.
_subtype="\${ZBUILD_MOCK_SUBTYPE:-error_max_turns}"
_num_turns="\${ZBUILD_MOCK_NUM_TURNS:-25}"
_is_error="\${ZBUILD_MOCK_IS_ERROR:-true}"
_rc="\${ZBUILD_MOCK_RC:-1}"
_result="\${ZBUILD_MOCK_RESULT:-Explored core/ and plugins/ but ran out of turns before emitting a complete plan. Partial findings: the change touches the router and the plan plugin.}"
jq -n \\
    --arg st "\$_subtype" \\
    --argjson nt "\$_num_turns" \\
    --argjson ie "\$_is_error" \\
    --arg r "\$_result" \\
    '{type:"result",subtype:\$st,is_error:\$ie,num_turns:\$nt,result:\$r,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
exit "\$_rc"
MOCK
    chmod +x "$mock_bin"
}

# ─── Platform Skip Guards ─────────────────────────────────────────────────────

# Fail loudly on an unknown platform argument. A typo (e.g. `lniux`) must NOT
# silently skip a test forever while still reporting success — that would let CI
# mask a test that never runs. Exits non-zero so the mistake surfaces.
_require_known_platform() {
    case "$1" in
        linux|macos) return 0 ;;
        *)
            echo -e "  ${RED}ERROR${RESET}: unknown platform '$1' (expected: linux|macos)" >&2
            exit 2
            ;;
    esac
}

skip_unless_platform() {
    local required="$1"
    _require_known_platform "$required"
    local current
    current="$(uname -s 2>/dev/null)"
    case "$current" in
        Darwin) current="macos" ;;
        Linux)  current="linux" ;;
    esac
    [[ "$current" == "$required" ]] && return 0
    SKIP=$((SKIP + 1))
    echo -e "  ${YELLOW}SKIP${RESET}: requires '$required', running on '$current'" >&2
    print_test_results
}

skip_on_platform() {
    local excluded="$1"
    _require_known_platform "$excluded"
    local current
    current="$(uname -s 2>/dev/null)"
    case "$current" in
        Darwin) current="macos" ;;
        Linux)  current="linux" ;;
    esac
    [[ "$current" != "$excluded" ]] && return 0
    SKIP=$((SKIP + 1))
    echo -e "  ${YELLOW}SKIP${RESET}: excluded on '$excluded'" >&2
    print_test_results
}

# Capability gate: SKIP cleanly when the platform is right but a required tool is
# absent or lacks a needed feature, so an unexercisable contract is an honest
# SKIP instead of a confusing failure. Args: a human-readable label, then a probe
# command (+args) run with output suppressed — e.g.
#   skip_unless_capable "setsid -w unavailable" setsid -w true
#   skip_unless_capable "flock unavailable" command -v flock
skip_unless_capable() {
    local label="$1"; shift
    "$@" >/dev/null 2>&1 && return 0
    SKIP=$((SKIP + 1))
    echo -e "  ${YELLOW}SKIP${RESET}: $label" >&2
    print_test_results
}

# ─── Output Helpers ──────────────────────────────────────────────────────────

print_test_header() {
    local title="$1"
    echo ""
    echo -e "${CYAN}${BOLD}  ${title}${RESET}"
    echo -e "${DIM}  ══════════════════════════════════════════${RESET}"
    echo ""
}

print_test_section() {
    local title="$1"
    echo ""
    echo -e "  ${CYAN}${title}${RESET}"
}

print_test_results() {
    if [[ "${SKIP:-0}" -gt 0 ]]; then
        echo ""
        echo -e "  ${YELLOW}${BOLD}SKIP${RESET}"
        echo ""
        # #1063 follow-up: record this file as skipped so run-tests.sh can report
        # skips distinctly. A skipped file exits 0 and would otherwise tally as a
        # PASS, hiding platform gating (e.g. #996's skip_on_platform macos shows up
        # as a confusing "172/172 passed" with no indication 8 tests were skipped).
        [[ -n "${ZBUILD_TEST_SKIP_LOG:-}" ]] \
            && printf '%s\n' "${0##*/}" >> "$ZBUILD_TEST_SKIP_LOG" 2>/dev/null || true
        exit 0
    fi
    # #600: in quiet mode, emit a single-line compact summary FIRST so the
    # pipeline operator can scan a 30-line test-stage banner instead of ~150.
    # The full multi-line block follows unchanged (no info loss for humans
    # reviewing failures).
    if [[ "${ZBUILD_TEST_QUIET:-0}" == "1" ]]; then
        if [[ $FAIL -eq 0 ]]; then
            echo -e "  ${GREEN}${BOLD}✓ ${PASS}/${TOTAL} passed${RESET}"
        else
            echo -e "  ${RED}${BOLD}✗ ${PASS}/${TOTAL} passed (${FAIL} FAILED)${RESET}"
        fi
    fi
    echo ""
    echo -e "${DIM}  ──────────────────────────────────────────${RESET}"
    echo ""
    if [[ $FAIL -eq 0 ]]; then
        echo -e "  ${GREEN}${BOLD}All $TOTAL tests passed${RESET}"
    else
        echo -e "  ${RED}${BOLD}$FAIL of $TOTAL tests failed${RESET}"
        echo ""
        for f in "${FAILURES[@]}"; do
            echo -e "  ${RED}✗${RESET} $f"
        done
    fi
    echo ""
    exit "$FAIL"
}

# Mock route_to_model with parameterizable rc, stdout, and optional delay
# Usage: mock_route_to_model <rc> <stdout_content> [delay_seconds]
mock_route_to_model() {
  local rc="$1"
  local stdout_content="$2"
  local delay="${3:-0}"
  local mock_dir="${ZBUILD_TEST_TMP:-/tmp}/mocks/$$"
  mkdir -p "$mock_dir"
  # Write stdout content to a file so single-quotes in content don't break the script
  printf '%s' "$stdout_content" > "$mock_dir/claude-stdout"
  cat > "$mock_dir/claude" <<MOCKEOF
#!/usr/bin/env bash
[[ "$delay" -gt 0 ]] && sleep "$delay"
cat "$(printf '%s' "$mock_dir")/claude-stdout"
exit $rc
MOCKEOF
  chmod +x "$mock_dir/claude"
  export PATH="$mock_dir:$PATH"
  export ZBUILD_MOCK_CLAUDE_RC="$rc"
}

# fixture_link_personas [plugins_root] — a fixture install that runs a template
# naming personas carries them, as a real install does: the runner refuses a run
# whose template names a persona that exists nowhere (ADR-051 §2).
fixture_link_personas() {
    local root="${1:-$TEST_TEMP_DIR/plugins}" src
    src="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/plugins/persona"
    mkdir -p "$root"
    [[ -e "$root/persona" ]] || ln -s "$src" "$root/persona"
}

# zb_test_id_prefix [plugins_root] — a two-letter id prefix no stage under
# <plugins_root> declares yet (#2482, ADR-001: every stage declares its own, and
# the engine refuses a root where one has none or two share one). Fixture
# prefixes start with X, Y or Z, which no shipped stage uses.
zb_test_id_prefix() {
    local root="${1:-$TEST_TEMP_DIR/plugins}" m l a b used=" "
    for m in "$root"/*/*/manifest.yaml; do
        [[ -f "$m" ]] || continue
        while IFS= read -r l; do
            [[ "$l" =~ ^id_prefix:[[:space:]]*([A-Z][A-Z]) ]] && { used+="${BASH_REMATCH[1]} "; break; }
        done < "$m"
    done
    for a in Z Y X; do
        for b in A B C D E F G H I J K L M N O P Q R S T U V W X Y Z; do
            [[ "$used" == *" $a$b "* ]] || { printf '%s' "$a$b"; return 0; }
        done
    done
    return 1
}

# ── mock_plugin_factory ───────────────────────────────────────────────────────
# Creates a minimal valid stage plugin directory under $TEST_TEMP_DIR/plugins/.
# Prints the directory path to stdout.
#
# #1850/#2366: a stage that leaves no readable result has failed. So the mock
# declares result_contract 3 and a JSON primary, and writes its result with the
# engine's writer (stage_result_write) before returning <exit_code>: `pass` on 0,
# `broken` otherwise (a stage that fails still says so).
#
# Usage: mock_plugin_factory <id> [kind=agent] [exit_code=0] [platform=] [role=] [version=0.0.1]
mock_plugin_factory() {
    local id="$1" kind="${2:-agent}" exit_code="${3:-0}" platform="${4:-}" role="${5:-}" version="${6:-0.0.1}"
    local dir="$TEST_TEMP_DIR/plugins/$kind/$id"
    mkdir -p "$dir"
    fixture_link_personas "$TEST_TEMP_DIR/plugins"
    local fn; fn="${id//-/_}_run"
    local _px; _px="$(zb_test_id_prefix "$TEST_TEMP_DIR/plugins")"
    cat > "$dir/manifest.yaml" <<EOF
id: $id
name: Test $id
kind: $kind
id_prefix: $_px
version: $version
hooks:
  run: $fn
requires:
  core:
    - redaction
EOF
    [[ -n "$platform" ]] && printf 'platform: %s\n' "$platform" >> "$dir/manifest.yaml"
    printf 'provides:\n  result_contract: 3\n' >> "$dir/manifest.yaml"
    [[ -n "$role" ]] && printf '  role: %s\n' "$role" >> "$dir/manifest.yaml"
    # #2507 (ADR-017 §12): an agent's model call is listed, or the router refuses it.
    [[ "$kind" == agent ]] && printf 'calls:\n  main: [read-files, edit-files, run-commands]\n' >> "$dir/manifest.yaml"
    cat >> "$dir/manifest.yaml" <<EOF
outputs:
  - id: ${id//-/_}_result
    path: \${artifact_dir}/${id}-result.json
    type: ${id}-result.json@1
    format: json
    required: true
    primary: true
EOF
    local _outcome=pass _srl
    [[ "$exit_code" -ne 0 ]] && _outcome=broken
    _srl="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-result.sh"
    cat > "$dir/plugin.sh" <<EOF
${fn}() {
    local _art; _art="\${ZBUILD_ARTIFACT_DIR:-\$(dirname "\$2")/artifacts}"
    mkdir -p "\$_art"
    source "$_srl"
    stage_result_write "\$_art/${id}-result.json" "$_outcome" "mock $id"
    return $exit_code
}
EOF
    printf '%s\n' "$dir"
}

# ── zb_engine_loop_state ──────────────────────────────────────────────────────
# Writes one loop's record into a pipeline-state.json with the ENGINE's own
# writers (_cycle_state_init / _cycle_state_write_iter_atomic,
# core/pipeline/cycle-orchestrator.sh): <rounds> rounds, then <final status>.
# #1799: a hand-written `cycle_iterations` holds whatever its author assumed —
# a field the engine never writes passed a test that wrote it itself.
# scripts/lib/lint-test-engine-state.sh refuses a hand-written one.
#
# Usage: zb_engine_loop_state <state_file> <loop id> <rounds> <limit> <final status>
zb_engine_loop_state() {
    local sf="$1" id="$2" rounds="$3" limit="$4" final="$5" root
    root="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)"
    ( source "$root/core/pipeline/cycle-orchestrator.sh" >/dev/null 2>&1
      _cycle_state_init "$sf" "$id" "$(dirname "$sf")/$id-history.jsonl" "$limit" || exit 1
      local n
      for (( n = 1; n <= rounds; n++ )); do
          _cycle_state_write_iter_atomic "$sf" "$id" "$n" fail failed 1 in_progress || exit 1
      done
      _cycle_state_write_iter_atomic "$sf" "$id" "$rounds" fail failed 1 "$final" )
}

# ── mock_result_line ──────────────────────────────────────────────────────────
# Prints one shell line that writes the result mock_plugin_factory's manifest
# declares (`${artifact_dir}/<id>-result.json`), with the engine's own writer
# (stage_result_write, contract 3). For a test that replaces the factory's
# plugin.sh with its own body: embed `$(mock_result_line <id>)` in the unquoted
# heredoc, or the stage exits 0 with no readable result — which #1850 makes a
# failure.
#
# Usage: mock_result_line <id> [outcome=pass]
mock_result_line() {
    local id="$1" outcome="${2:-pass}" srl
    srl="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-result.sh"
    # shellcheck disable=SC2016  # the $-expressions are for the stub, not here
    printf '%s' 'local _art; _art="${ZBUILD_ARTIFACT_DIR:-$(dirname "$2")/artifacts}"; mkdir -p "$_art"; '
    printf 'source "%s"; stage_result_write "$_art/%s-result.json" %s "mock %s"' "$srl" "$id" "$outcome" "$id"
}

# ── Standard-pipeline roster: REMOVED (#979, EPIC #1277) ──────────────────────
# The _ZBUILD_STANDARD_ROSTER array + standard_stage_ids / standard_stage_count /
# register_standard_pipeline_stubs helpers were deleted when standard.yaml (the
# compound-quality lattice) was retired. They enumerated the now-deleted roster
# (test_assessment, cq-preflight/-audit-plan/-cycle/-backtrack, the old `review`
# stage) and had no remaining callers — the last one (runner-exports-state-dir-test)
# migrated to a minimal owned fixture in #1097. Tests that need a multi-stage stub
# set now build their own stubs inline or install a tests/fixtures/templates/*.yaml
# overlay (the #978/#1270 pattern).

# ── wait_for_event ────────────────────────────────────────────────────────────
# ─── zb_test_readers_through_stubs <reader>... ───────────────────────────────
# A test that replaces runner_read_stage_<reader> to steer a dispatch must also
# steer the runner's in-shell reads (ADR-065 §5, round 9): this makes each named
# reader's _v form ask the test's stub. Only stubbed readers: the real printing
# form calls its _v form, so routing an unstubbed one would loop.
zb_test_readers_through_stubs() {
    local r
    for r; do
        eval "runner_read_stage_${r}_v() { local -n _zbt_o=\"\$1\"; shift; _zbt_o=\"\$(runner_read_stage_${r} \"\$@\")\"; }"
    done
}

# ─── zb_test_work <trace_file> <cmd...> ──────────────────────────────────────
# Runs <cmd> in THIS shell with every shell command it runs traced into
# <trace_file> (ADR-065 §5: work the shell itself does, which a count of the
# programs started does not see). Then:
#   zb_test_work_cmds <trace_file>   the shell commands it ran
#   zb_test_work_procs <trace_file>  the subshells it ran in besides this one
# <cmd>'s output is discarded; run it again for its answer.
zb_test_work() {
    local _zw_f="$1" _zw_ps4="${PS4-}" _zw_fd; shift
    printf 'shell %s\n' "$BASHPID" > "$_zw_f"
    exec {_zw_fd}>>"$_zw_f"
    BASH_XTRACEFD=$_zw_fd; PS4='+#${BASHPID}# '
    set -x
    "$@" >/dev/null 2>&1
    { set +x; } 2>/dev/null
    unset BASH_XTRACEFD; PS4="$_zw_ps4"
    exec {_zw_fd}>&-
    return 0
}
# The closing `set +x` is traced too, and is not <cmd>'s.
zb_test_work_cmds()  { local n; n="$(grep -c '^+*#[0-9]*# ' "$1" 2>/dev/null)"; printf '%s' "$(( ${n:-1} - 1 ))"; }
zb_test_work_procs() {
    local me n; me="$(sed -n '1s/^shell //p' "$1" 2>/dev/null)"
    n="$(sed -n 's/^+*#\([0-9]*\)# .*/\1/p' "$1" 2>/dev/null | sort -u | grep -vxc "${me:-x}")"
    printf '%s' "${n:-0}"
}

# ─── zb_test_kill_tree <pid> ─────────────────────────────────────────────────
# KILL <pid> and every process under it. KILL cannot be caught, so a runner
# killed alone cleans up nothing: its forked stage and the stage's time-limit
# watchdog (copies of its shell, so they show as runner.sh) ran on, the watchdog
# for up to the stage's limit.
#
# Deepest first, so no parent dies before its children (a child whose parent is
# gone is re-parented away and can no longer be found), and read again until
# nothing is left, for a child forked while the tree was being read. Nothing is
# STOPped on the way: a stopped process whose parent dies leaves an orphaned
# process group with a stopped member, and the kernel hangs up that whole group
# — on macOS CI, the test's own. A process already gone is no error, under
# set -e too: an abort test's runner has usually exited on its TERM by then.
_zb_test_tree() { local c; printf '%s\n' "$1"; for c in $(pgrep -P "$1" 2>/dev/null || true); do _zb_test_tree "$c"; done; }
zb_test_kill_tree() {
    local -a t
    local i r
    for (( r = 0; r < 5; r++ )); do
        mapfile -t t < <(_zb_test_tree "$1")
        for (( i = ${#t[@]} - 1; i >= 0; i-- )); do kill -KILL "${t[i]}" 2>/dev/null || true; done
        kill -0 "$1" 2>/dev/null || (( ${#t[@]} > 1 )) || break
    done
    return 0
}

# zb_test_clip <n> <text> — the first <n> characters of <text>, for a failure
# message. `… | head -c <n>` exits before its writer finishes, and the writer
# takes SIGPIPE (#2639: no `| head` in any .sh file).
zb_test_clip() { printf '%s' "${2:0:$1}"; }

# wait_for_exit <pid> [max_iters=600] [interval=0.05] — waits for a process a
# test started (and usually signalled), with a limit (#2639): its exit status
# once it is gone; 124 once the limit passes, when it and everything under it
# are killed. A bare `wait` on a process that ignores its signal hangs the test
# until CI kills the job, with nothing saying why. Call it from the shell that
# started the process: `wait` knows only its own children (127 for any other).
wait_for_exit() {
    local pid="$1" max_iters="${2:-600}" interval="${3:-0.05}" i rc=0
    for (( i = 0; i < max_iters; i++ )); do
        if ! kill -0 "$pid" 2>/dev/null; then
            wait "$pid" 2>/dev/null || rc=$?
            return "$rc"
        fi
        sleep "$interval"
    done
    zb_test_kill_tree "$pid"
    wait "$pid" 2>/dev/null || true
    return 124
}

# Bounded poll for a grep pattern to appear in an events/state file (#619's
# "wait-for-event-content" pattern; reused by #887/#1127/#1149). Replaces the
# anti-pattern of a fixed `sleep N` followed by a single-shot read of an
# event/state file — that races a slow CI box (the writer may not have flushed
# the line yet). This polls the file until the content appears, bounded by a
# generous timeout so a genuinely-never-emitted event still fails fast-enough
# instead of hanging.
#
# Usage: wait_for_event <file> <grep_pattern> [max_iters=600] [interval=0.1]
#   - <grep_pattern> is a basic-regex passed to `grep -q` (quote JSON fragments,
#     e.g. '"pipeline.start"').
#   - Default bound: 600 × 0.1s = 60s — generous enough for a loaded shared CI
#     runner, short enough to never wedge the suite.
# Returns 0 as soon as the pattern is present; 1 if the bound elapses first.
# Does NOT assert — callers decide whether a timeout is fatal so the failure
# message stays test-specific.
wait_for_event() {
    local file="$1" pattern="$2" max_iters="${3:-600}" interval="${4:-0.1}" i
    for (( i = 0; i < max_iters; i++ )); do
        if [[ -f "$file" ]] && grep -q "$pattern" "$file" 2>/dev/null; then
            return 0
        fi
        sleep "$interval"
    done
    return 1
}

# ── assert_event_emitted ──────────────────────────────────────────────────────
# Asserts that an event of the given type appears in the JSONL events log.
#
# Usage: assert_event_emitted <desc> <events_jsonl_path> <event_type>
assert_event_emitted() {
    local desc="$1" events_file="$2" event_type="$3"
    if [[ ! -f "$events_file" ]]; then
        assert_fail "$desc" "events file not found: $events_file"
        return
    fi
    local found
    if found="$(jq -r --arg t "$event_type" 'select(.type == $t) | .type' "$events_file" 2>/dev/null)"; then
        found="${found%%$'\n'*}"
    else
        found=""
    fi
    if [[ "$found" == "$event_type" ]]; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "event '$event_type' not found in $events_file"
    fi
}

# ─── setup_git_temp_repo ─────────────────────────────────────────────────────
# Creates a real, minimal git repo under $TEST_TEMP_DIR/<name> with one
# initial commit. Returns its absolute path on stdout. Used by integration
# tests that exercise real `git checkout`/`git symbolic-ref` against an
# isolated repo (issue #484).
#
# Usage:
#   repo="$(setup_git_temp_repo myrepo)"
#   (cd "$repo" && some_test)
setup_git_temp_repo() {
    local name="${1:-gitrepo}"
    local repo="$TEST_TEMP_DIR/$name"
    mkdir -p "$repo" 2>/dev/null || return 1
    (
        # #2103 / ADR-024: the cd MUST be fatal. `set -e` is inert inside this
        # subshell because its status is tested by `|| return 1` below, so a
        # failed cd would otherwise run every git command in the CALLER'S
        # checkout — which is exactly what committed seed.txt into a real
        # worktree and pushed a branch to the real origin on 2026-09-15.
        cd "$repo" || exit 1
        # Use the real git binary (not whatever PATH shim may be present).
        local real_git
        real_git="$(command -v git 2>/dev/null || true)"
        # If a shim like the parity-fixture mock is on PATH, fall back to
        # well-known absolute locations.
        if [[ -z "$real_git" ]]; then
            for c in /usr/bin/git /usr/local/bin/git /opt/homebrew/bin/git; do
                [[ -x "$c" ]] && real_git="$c" && break
            done
        fi
        [[ -z "$real_git" ]] && return 1
        "$real_git" init -q -b main 2>/dev/null || "$real_git" init -q
        "$real_git" config user.email "test@zbuild.local"
        "$real_git" config user.name "zbuild-test"
        "$real_git" config commit.gpgsign false
        echo "seed" > seed.txt
        "$real_git" add seed.txt
        "$real_git" commit -q -m "seed"
        # Normalize default branch name to 'main' for predictable tests.
        local cur
        cur="$("$real_git" symbolic-ref --short HEAD 2>/dev/null || echo main)"
        if [[ "$cur" != "main" ]]; then
            "$real_git" branch -m "$cur" main 2>/dev/null || true
        fi
    ) >/dev/null 2>&1 || return 1
    printf '%s\n' "$repo"
}

# ── setup_git_master_origin (#2103) ──────────────────────────────────────────
# A bare origin whose default branch is `master` (not `main`), seeded with one
# commit, plus a working clone of it whose origin/HEAD → origin/master. Prints
# the clone's path; prints nothing and returns 1 on any setup failure. Extracted
# from tests/integration/intake-branch-ahead-count-test.sh, where a failed seed
# clone let the seeding subshell run — and `git push origin HEAD:master` — in
# the caller's checkout against the caller's origin. Every cd here is fatal
# because each subshell's status is tested (see setup_git_temp_repo).
#
# Usage:
#   clone="$(setup_git_master_origin a)" || fail "setup"
setup_git_master_origin() {
    local label="${1:-m}"
    local bare="$TEST_TEMP_DIR/bare-${label}.git"
    local work="$TEST_TEMP_DIR/work-${label}"
    local tmp_init="$TEST_TEMP_DIR/init-${label}"

    git init --bare "$bare" >/dev/null 2>&1 || { printf ''; return 1; }
    git -C "$bare" symbolic-ref HEAD "refs/heads/master" 2>/dev/null || { printf ''; return 1; }

    # Seed via a throwaway clone. The clone's OWN rc is checked before the
    # subshell so a clone failure never reaches the cd; the cd is fatal anyway.
    git clone "$bare" "$tmp_init" >/dev/null 2>&1 || { printf ''; return 1; }
    (
        cd "$tmp_init" || exit 1
        git config user.email "test@zbuild.local" || exit 1
        git config user.name "zbuild-test" || exit 1
        git config commit.gpgsign false || exit 1
        # Unborn HEAD: -b names the branch regardless of init.defaultBranch.
        git checkout -q -b master 2>/dev/null || git symbolic-ref HEAD refs/heads/master || exit 1
        echo "seed" > seed.txt || exit 1
        git add seed.txt || exit 1
        git commit -q -m "seed" || exit 1
        git push -q origin HEAD:"refs/heads/master" || exit 1
    ) >/dev/null 2>&1 || { printf ''; return 1; }
    rm -rf "$tmp_init"

    # The bare repo MUST now carry master; a bare `.git` check downstream cannot
    # tell "seeded" from "empty", and an unborn HEAD makes `checkout master` a no-op.
    git -C "$bare" show-ref --verify --quiet refs/heads/master || { printf ''; return 1; }

    git clone "$bare" "$work" >/dev/null 2>&1 || { printf ''; return 1; }
    (
        cd "$work" || exit 1
        git config user.email "test@zbuild.local" || exit 1
        git config user.name "zbuild-test" || exit 1
        git config commit.gpgsign false || exit 1
    ) >/dev/null 2>&1 || { printf ''; return 1; }

    printf '%s\n' "$work"
}

# ── install_template_overlay (#1270) ─────────────────────────────────────────
# Copy one or more template fixtures into a repo's per-repo override dir
# (<repo>/.zbuild/templates/<id>.yaml), the generic ADR-016 overlay seam. A test
# that then runs the engine with CWD = <repo> resolves the fixture WITHOUT any
# env var and WITHOUT writing into the tracked config/templates/ — the overlay
# lives entirely inside the test's temp repo (reaped by the master EXIT/INT/TERM
# trap). This replaces the #1268 ZBUILD_TEMPLATES_DIR seam (reverted in #1270):
# no ambient env, no global state; hermeticity comes from CWD isolation.
#
# Each fixture is a `.zbuild/templates/` overlay, so it MUST carry `extends: <id>`
# (ADR-016). The shipped base it extends (usually `simple`) is read from the
# engine tree unchanged — only the overlay id needs a fixture.
#
# Usage: install_template_overlay <repo> <id> [<id> ...]
# install_simple_loop_continue <repo> — overlay template `simple-loop-continue`:
# the shipped simple.yaml with delivery_loop set to on_max: continue, and without
# its stop_run_on_fail (which ends the run when the build loop does not pass).
# #2241: simple.yaml's outer loop is on_max: halt, and the runner honours it.
# Tests whose subject is the CONTINUE path past an exhausted loop (#766, #1217)
# drive this instead — generated from the real template at test time, so it
# never drifts from it. (#2369: the design loop it once also changed is retired.)
install_simple_loop_continue() {
    local _repo="${1:?install_simple_loop_continue: <repo> required}" _src_root
    _src_root="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)"
    mkdir -p "$_repo/.zbuild/templates"
    awk '
        /^id: simple$/ { print "id: simple-loop-continue"; print "extends: simple"; next }
        /^delivery_loop:/ { in_dl = 1; print; next }
        in_dl && /^[a-z_-]+:/ { in_dl = 0 }
        in_dl && /^  on_max: halt$/ { print "  on_max: continue"; next }
        in_dl && /^  stop_run_on_fail:/ { next }
        { print }
    ' "$_src_root/config/templates/simple.yaml" > "$_repo/.zbuild/templates/simple-loop-continue.yaml"
    grep -q '^id: simple-loop-continue$' "$_repo/.zbuild/templates/simple-loop-continue.yaml" || return 1
    # Committed, as install_template_overlay_committed does: an untracked
    # overlay leaves the tree dirty and intake refuses to start on it.
    local _git; _git="$(command -v git 2>/dev/null || echo /usr/bin/git)"
    "$_git" -C "$_repo" add .zbuild/templates >/dev/null 2>&1 || return 1
    "$_git" -C "$_repo" commit -q -m "add test template overlay" >/dev/null 2>&1 || return 1
}

install_template_overlay() {
    local _repo="$1"; shift
    # Fail fast on an empty repo arg (e.g. an unset OVERLAY_REPO): otherwise we'd
    # mkdir/cp into /.zbuild/templates and fail later with a confusing error.
    if [[ -z "$_repo" ]]; then
        echo "install_template_overlay: <repo> argument required (got empty)" >&2
        return 1
    fi
    mkdir -p "$_repo/.zbuild/templates"
    # The overlay is test setup, not work: kept out of `git status` so the
    # engine's dirty-tree check (#2367) does not refuse the run.
    if [[ -d "$_repo/.git/info" ]] && ! grep -qxF '/.zbuild/' "$_repo/.git/info/exclude" 2>/dev/null; then
        printf '/.zbuild/\n' >> "$_repo/.git/info/exclude"
    fi
    # Repo root derived from THIS helper's location (…/tests/lib → repo root),
    # not the caller's cwd, so it resolves regardless of where the test runs.
    local _hdir _src_root
    _hdir="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
    _src_root="$(cd "$_hdir/../.." && pwd)"
    local _id _src
    for _id in "$@"; do
        _src="$_src_root/tests/fixtures/templates/${_id}.yaml"
        if [[ ! -f "$_src" ]]; then
            echo "install_template_overlay: fixture not found: $_src" >&2
            return 1
        fi
        cp "$_src" "$_repo/.zbuild/templates/${_id}.yaml"
    done
}

# install_template_overlay_committed <repo> <id> [<id> ...]
# Like install_template_overlay, but COMMITS the overlay into the repo's git
# HEAD. Needed when the runner (or a nested runner) rsyncs the repo and runs
# `git checkout HEAD -- . && git clean -fdq`, which would wipe an untracked
# overlay (state-root-isolation section F, SPEC-7).
install_template_overlay_committed() {
    local _repo="$1"
    install_template_overlay "$@" || return 1
    local real_git
    real_git="$(command -v git 2>/dev/null || true)"
    if [[ -z "$real_git" ]]; then
        for c in /usr/bin/git /usr/local/bin/git /opt/homebrew/bin/git; do
            [[ -x "$c" ]] && real_git="$c" && break
        done
    fi
    [[ -z "$real_git" ]] && { echo "install_template_overlay_committed: git not found" >&2; return 1; }
    "$real_git" -C "$_repo" add .zbuild/templates >/dev/null 2>&1 || return 1
    "$real_git" -C "$_repo" commit -q -m "add test template overlay" >/dev/null 2>&1 || return 1
}

# ── install_cycle_mock_stages (ADR-021, #512) ─────────────────────────────────
# Generate plugins for a cycle whose per-stage verdict depends on ZBUILD_CYCLE_ITER.
#
# Usage:
#   install_cycle_mock_stages <plugins_root> <cycle_id> <stage_id> <iter1:iter2:...>
#
# Each stage emits the verdict declared at index (iter-1). Trailing iters reuse
# the last declared verdict. The plugin also writes the primary artifact to
# state/artifacts/<stage>/primary.txt so feedback wiring has something to copy.
install_cycle_mock_stages() {
    # shellcheck disable=SC2034
    local plugins_root="$1" cycle_id="$2" stage_id="$3" verdicts="$4"
    local dir="$plugins_root/agent/$stage_id"
    mkdir -p "$dir"
    local fn="${stage_id//-/_}_run"
    local _px; _px="$(zb_test_id_prefix "$plugins_root")"
    cat > "$dir/manifest.yaml" <<EOF
id: $stage_id
name: Cycle Mock $stage_id
kind: agent
id_prefix: $_px
version: 0.0.1
hooks:
  run: $fn
provides:
  artifact_type: primary.txt
outputs:
  - path: $stage_id/primary.txt
requires:
  core:
    - redaction
EOF
    cat > "$dir/plugin.sh" <<PLUGIN
${fn}() {
    local stage_id="\$1" state_file="\$2"
    local iter="\${ZBUILD_CYCLE_ITER:-1}"
    local verdicts="$verdicts"
    local IFS_save="\$IFS"; IFS=':'
    # shellcheck disable=SC2206
    local -a vs=(\$verdicts)
    IFS="\$IFS_save"
    local idx=\$(( iter - 1 ))
    [[ \$idx -ge \${#vs[@]} ]] && idx=\$(( \${#vs[@]} - 1 ))
    local v="\${vs[\$idx]:-pass}"
    local sdir="\${ZBUILD_STATE_DIR:-\${ZBUILD_STATE_ROOT:-\$HOME/.zbuild/state}}"
    mkdir -p "\$sdir/artifacts/$stage_id"
    printf 'iter=%s verdict=%s\n' "\$iter" "\$v" > "\$sdir/artifacts/$stage_id/primary.txt"
    # Persist verdict where runner_read_stage_verdict can find it. The simplest
    # path: write to state via jq inline (we lack the verdict.sh API surface in
    # this stub). cycle_dispatch_stage reads _CYCLE_DISPATCH_VERDICT, so set it
    # via the state file mechanism the orchestrator scrapes.
    export _CYCLE_DISPATCH_VERDICT="\$v"
    export _CYCLE_DISPATCH_STATUS="complete"
    [[ "\$v" == "fail" ]] && return 1
    return 0
}
PLUGIN
    printf '%s\n' "$dir"
}

# Assert no direct anthropic API calls were made (chokepoint enforcement)
mock_anthropic_api() {
  local mock_dir="${ZBUILD_TEST_TMP:-/tmp}/mocks/$$"
  mkdir -p "$mock_dir"
  cat > "$mock_dir/curl" <<'MOCKEOF'
#!/usr/bin/env bash
if grep -q 'anthropic' <<< "$(printf '%s\n' "$@")"; then
  echo "[mock] ERROR: direct anthropic API call detected — must go through core/redaction" >&2
  exit 1
fi
exec /usr/bin/curl "$@"
MOCKEOF
  chmod +x "$mock_dir/curl"
  export PATH="$mock_dir:$PATH"
}

# ─── zb_expected_run_state_dir <repo_dir> <issue> <goal> <run_id> ────────────
# The state dir a run WILL use, derived from the SAME resolver the writer uses
# (#141, ADR-059 §1) rather than by hardcoding a layout shape.
#
# Six integration tests pinned `<state_root>/runs/<run_id>` as a literal. That
# made them assertions about the SHAPE of the layout rather than about the
# isolation property each was actually written to prove — so the #141 move broke
# all six at once while none of them was testing the thing that moved. Deriving
# the path keeps each test pinned to its own property and lets the layout change
# again without a six-file sweep.
#
# Honours the caller's HOME / ZBUILD_*_ROOT, and runs with cwd = <repo_dir>
# because the repo segment comes from that repo's git remote.
zb_expected_run_state_dir() {
    local repo="${1:-}" issue="${2:-}" goal="${3:-}" rid="${4:-}"
    local root; root="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)"
    (
        cd "$repo" 2>/dev/null || exit 1
        # shellcheck source=../../core/state/layout.sh
        source "$root/core/state/layout.sh" || exit 1
        # shellcheck source=../../scripts/lib/identity.sh
        source "$root/scripts/lib/identity.sh" || exit 1
        local key=""
        key="$(zbuild_run_key "$issue" "$goal" 2>/dev/null || true)"
        zbuild_layout_run_state_dir "$key" "$rid"
    )
}

# zb_test_issue_output <dir> <issue text> — the issue as intake hands it on: a
# result carrying data.issue_text (#2364), written with the engine's result
# writer, so a stage finds it by what it is. Prints the file's path.
zb_test_issue_output() {
    local dir="$1" text="$2"
    mkdir -p "$dir"
    declare -F stage_result_write >/dev/null 2>&1 \
        || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-result.sh"
    stage_result_write "$dir/intake-result.json" pass "took in the goal" \
        "$(jq -nc --arg t "$text" '{goal_len: ($t | length), platform_count: 1, issue_text: $t}')" >/dev/null
    printf '%s\n' "$dir/intake-result.json"
}

# zb_test_deploy_output <dir> <outcome> <reason> [pr_url] [tag] [deployed] — a
# deploy result written by deploy's own writer (_deploy_write_result), in a
# subshell so the plugin's definitions stay out of the caller. Prints its path.
zb_test_deploy_output() {
    local dir="$1"
    mkdir -p "$dir"
    (
        source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/plugins/agent/deploy/plugin.sh" >/dev/null 2>&1
        _deploy_write_result "$dir" "$2" "$3" "${4:-}" "${5:-}" "" "${6:-}"
    ) >/dev/null 2>&1 && [[ -s "$dir/deploy-result.json" ]] \
        || { printf 'zb_test_deploy_output: deploy wrote no result in %s\n' "$dir" >&2; return 1; }
    printf '%s\n' "$dir/deploy-result.json"
}

# zb_test_test_run_output <dir> <pass|fail> [passed] [failed] — a test run's
# result written by the test stage's own writer (_test_write_result), in a
# subshell. Prints its path.
zb_test_test_run_output() {
    local dir="$1" v="$2" p="${3:-1}" f="${4:-0}" ec=0 d=complete
    [[ "$v" == pass ]] || { ec=1; }
    mkdir -p "$dir"
    (
        source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/plugins/tool/test/plugin.sh" >/dev/null 2>&1
        _test_write_result "$dir/test-results.json" "$v" "$d" "$ec" "$p" "$f" \
            "unit: $p/$((p + f)) passed" "false" "npm test" "" "full"
    ) >/dev/null 2>&1 && [[ -s "$dir/test-results.json" ]] \
        || { printf 'zb_test_test_run_output: test wrote no result in %s\n' "$dir" >&2; return 1; }
    printf '%s\n' "$dir/test-results.json"
}

# zb_test_coverage_ok <prompt> — design's coverage check answering that it
# finds nothing (#2464, ADR-072 §3): every requirement it is asked about
# covered, and every SPEC it is shown in full ok — one line each (#2470) —
# read off the prompt it was asked, as the real judge reads them.
zb_test_coverage_ok() {
    local l sec=""
    while IFS= read -r l; do
        case "$l" in
            REQUIREMENTS:) sec=r; continue ;;
            ACCEPTANCE:)   sec=a; continue ;;
            "OTHER SPECS —"*|TESTFILES:) sec=""; continue ;;
        esac
        if [[ "$sec" == r && "$l" =~ ^-[[:space:]]+([A-Za-z0-9]+-[0-9]+): ]]; then
            printf '%s: covered\n' "${BASH_REMATCH[1]}"
        elif [[ "$sec" == a && "$l" =~ ^([A-Z][A-Z0-9][A-Z0-9][A-Z0-9]?[A-Z0-9]?[A-Z0-9]?-[0-9]+)(\[[a-z-]+\])?: ]]; then
            printf '%s: ok\n' "${BASH_REMATCH[1]}"
        fi
    done <<< "$1"
}

# zb_test_acceptance_ok <prompt> — issue-acceptance answering that every
# requirement the prompt lists under ISSUE REQUIREMENTS is met (#2464).
zb_test_acceptance_ok() {
    local l sec=""
    while IFS= read -r l; do
        case "$l" in
            "ISSUE REQUIREMENTS:") sec=r; continue ;;
            REQUIREMENTS:|DIFF:) sec=""; continue ;;
        esac
        [[ "$sec" == r && "$l" =~ ^-[[:space:]]+([A-Za-z0-9]+-[0-9]+): ]] && printf 'MET: %s\n' "${BASH_REMATCH[1]}"
    done <<< "$1"
    return 0
}

# zb_test_check_ok <prompt> — test-author's check answering that every test
# holds: in the record form (#2678), a holds note on each test record the
# prompt shows; in the older forms, one ok line per SPEC (#2470), and each
# untagged line no assertion (#2575). rc 1 when <prompt> is not that check's.
zb_test_check_ok() {
    local l
    # #2678: test-author's check in the record form — each test record holds.
    if [[ "$1" == *"judge each of test-author's test records"* ]]; then
        while IFS= read -r l; do
            [[ "$l" =~ ^(TA[A-Z0-9]+-[0-9]+):\ written\ — ]] && printf '%s: written — holds\n\n' "${BASH_REMATCH[1]}"
        done <<< "$1"
        return 0
    fi
    if [[ "$1" == *"carry no requirement's tag"* ]]; then
        while IFS= read -r l; do
            [[ "$l" =~ ^-\ (.+\ line\ [0-9]+):\  ]] && printf -- '- %s: not an assertion\n' "${BASH_REMATCH[1]}"
        done <<< "$1"
        return 0
    fi
    [[ "$1" == *"judge every part of it against its test"* ]] || return 1
    while IFS= read -r l; do
        [[ "$l" =~ ^\#\#\#\ ([A-Z][A-Z0-9_]*-[0-9]+)$ ]] && printf '%s: ok\n' "${BASH_REMATCH[1]}"
    done <<< "$1"
    return 0
}

# zb_test_prompt_write_path <prompt text> — the file a stage's prompt tells its
# model to write: the path on the line after "EXACT absolute path:". A fake
# model writes there, as the real one does, so a test never assumes which file
# the stage hands its model (ADR-068 §8: design's is its working copy).
zb_test_prompt_write_path() {
    awk '/EXACT absolute path:/ { getline; sub(/^[[:space:]]+/, ""); print; exit }' <<< "${1-}"
}

# zb_test_lens_jobs <lens>... — a job text for each made-up lens a test runs,
# beside the shipped ones (#2548: a lens with no job reviews nothing). Points
# the review-lens stage's job folder at a copy in the test's temp dir.
zb_test_lens_jobs() {
    local _d="${TEST_TEMP_DIR:?}/lens-jobs" _id
    local _src="${BASH_SOURCE[0]%/*}/../../plugins/agent/review-lens/lenses"
    mkdir -p "$_d"
    cp "$_src"/*.md "$_d/" 2>/dev/null || true
    for _id in "$@"; do
        printf 'What this lens looks for: anything the change gets wrong (the %s test lens).\n' "$_id" > "$_d/$_id.md"
    done
    _RL_LENSES_DIR="$_d"
}

# zb_test_lens_lines <answer> — a lens answer written as the JSON object the
# lens used to give, as the lines it gives now (#2598): SCORE, each FINDING and
# SUSPICION with its fields, each UNCLEAR line. An answer that is not a JSON
# object is printed as it is, so a test of a bad answer stays one.
zb_test_lens_lines() {
    local _j="${1:-}"
    jq -e 'type == "object"' <<< "$_j" >/dev/null 2>&1 || { printf '%s' "$_j"; return 0; }
    jq -r 'def q: (if (.file // "") != "" then "\(.file) | " else "" end) + ((.quote // "") | tostring);
        "SCORE: \(.score // 10)",
        ((.findings // [])[] | if type == "object" then
            "FINDING",
            (if .severity then "severity: \(.severity)" else empty end),
            (if .category then "category: \(.category)" else empty end),
            (if .fix then "fix: \(.fix)" else empty end),
            (if .introduced != null then "introduced: \(if .introduced then "yes" else "no" end)" else empty end),
            (if (.quote // "") != "" or (.file // "") != "" then "quote: \(q)" else empty end),
            (if .message then "message: \(.message)" else empty end),
            (if .trigger then "trigger: \(.trigger)" else empty end),
            (if .accepted_if then "accepted if: \(.accepted_if)" else empty end),
            ((.also_at // [])[] | "also at: \(.)")
          else "FINDING", "message: \(.)" end),
        ((.unclear // [])[] | if type == "object" then
            "SUSPICION",
            (if (.quote // "") != "" or (.file // "") != "" then "quote: \(q)" else empty end),
            (if .suspicion then "suspicion: \(.suspicion)" else empty end),
            (if .confirm_by then "confirm by: \(.confirm_by)" else empty end),
            (if .fix then "fix: \(.fix)" else empty end)
          else tostring end),
        ((.unclear_answers // [])[] | tostring)' <<< "$_j"
}

# zb_test_lens_check_answer <prompt> — when <prompt> is a lens's check call
# (#2552), print "<n>: stands" for each finding it lists, so every finding
# stands, and return 0; return 1 for any other prompt. A lens stub calls it
# first: `zb_test_lens_check_answer "$2" && return 0`.
zb_test_lens_check_answer() {
    [[ "${1:-}" == *"Your job: for each finding below, try to show that it cannot happen"* ]] || return 1
    local _l
    while IFS= read -r _l; do
        [[ "$_l" =~ ^\#\#\#\ ([0-9]+)$ ]] && printf '%s: stands\n' "${BASH_REMATCH[1]}"
    done <<< "$1"
    return 0
}
