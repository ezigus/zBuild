#!/usr/bin/env bash
# Tests: plugins/tool/test — test-stage plugin (issue #342)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/test-harness.sh
source "$REPO_ROOT/tests/lib/test-harness.sh"

print_test_header "plugin: test-stage (tool/test — issue #342)"

setup_test_env "plugin-test-stage"

# Wire up isolated event bus
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

PLUGIN_DIR="$REPO_ROOT/plugins/tool/test"

# ─── Fake state + artifact dirs ──────────────────────────────────────────────
STATE_DIR="$TEST_TEMP_DIR/state"
ARTIFACT_DIR="$TEST_TEMP_DIR/state/artifacts"
mkdir -p "$STATE_DIR" "$ARTIFACT_DIR"

export ZBUILD_ARTIFACT_DIR="$ARTIFACT_DIR"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo"

# ─── Minimal git repo fixture ────────────────────────────────────────────────
# The plugin copies the repo dir and calls `git apply` inside the copy.
# We need a real (or fake) git repo for `git apply` to work.
mkdir -p "$TEST_TEMP_DIR/repo"
git -C "$TEST_TEMP_DIR/repo" init -q
git -C "$TEST_TEMP_DIR/repo" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit --allow-empty -m "init" -q

# ─── Source plugin ────────────────────────────────────────────────────────────
# shellcheck source=../../../../plugins/tool/test/plugin.sh
source "$PLUGIN_DIR/plugin.sh"

# ─── Helper: read a key from a JSON file ─────────────────────────────────────
_json_key() {
    local file="$1"
    local key="$2"
    jq -r "$key" "$file" 2>/dev/null
}

# ═══════════════════════════════════════════════════════════════════════════════
# Test 2: no patch at all → test still runs the suite (#2364)
# test runs the suite on the repo; it needs nothing from the stage that made
# the change, so with no patch it runs and reports what the suite said.
# ═══════════════════════════════════════════════════════════════════════════════
print_test_section "2. no patch → the suite still runs"

# _passed <n> — <n> passed result lines (ADR-078 §2), one test file.
_passed() { local i; for ((i = 1; i <= $1; i++)); do printf 'passed\tt/a-test.sh\tcheck %s\n' "$i"; done; }
# _cmds <run> [lines] — the fixture repository's test commands (ADR-078 §1).
_cmds() { zb_test_repo_commands "$TEST_TEMP_DIR/repo" "$1" "${2-$(_passed 1)}"; }

NONEXISTENT_PATCH="$ARTIFACT_DIR/nonexistent.patch"
OUT_JSON_2="$ARTIFACT_DIR/test-results-2.json"

set +e
_cmds "printf 'NO-PATCH-SUITE-RAN\\n'"
_test_run_inner "$NONEXISTENT_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_2"
rc2=$?
set -e

assert_exit_code "plugin exits 0 with no patch" "0" "$rc2"
assert_eq "[#2364] no patch: the suite ran and passed" "pass" "$(_json_key "$OUT_JSON_2" '.outcome')"
assert_contains "[#2364] no patch: the result carries the suite's own output" \
    "$(_json_key "$OUT_JSON_2" '.data.test_output')" "NO-PATCH-SUITE-RAN"
assert_eq "[#2364] no patch: no missing_diff_patch reason" "false" \
    "$(jq -r '(.reason // "") | test("missing_diff_patch")' "$OUT_JSON_2" 2>/dev/null)"
# [SPEC-11] (from test-plugin-summary-format-test.sh, retired with the pattern
# bank by ADR-078 §4) the run's output is kept in the result.
assert_eq "[SPEC-11] test_output mirrored at top level in v2 result (summary-format)" "true" \
    "$(jq '(.output == 1) and (.data.test_output != null)' "$OUT_JSON_2" 2>/dev/null || echo false)"


# ═══════════════════════════════════════════════════════════════════════════════
# Test 3: good diff.patch + passing mock test_cmd → verdict=pass
# ADR-078 §4: the verdict is the result lines' — three passed lines pass.
# ═══════════════════════════════════════════════════════════════════════════════
print_test_section "3. good diff.patch + passing test_cmd → pass"

OUT_JSON_3="$ARTIFACT_DIR/test-results-3.json"

# Override git in PATH so `git apply --check` and `git apply` both succeed
# without needing a real diff.  The mock also handles the repo copy step.
cat > "$TEST_TEMP_DIR/bin/git" <<'GITEOF'
#!/usr/bin/env bash
# Mock git: `git apply` and `git -C <dir> apply` always succeed.
# Strip leading `-C <dir>` so the subcommand check works regardless of form.
args=("$@")
# If called as: git -C <dir> <subcmd> [...], skip past -C and the dir arg
if [[ "${args[0]:-}" == "-C" ]]; then
    args=("${args[@]:2}")
fi
case "${args[0]:-}" in
    apply)
        # --check or real apply: succeed silently
        exit 0
        ;;
    *)
        # Delegate to real git for everything else (init, commit, rev-parse…)
        exec "$(PATH=/usr/bin:/usr/local/bin:/opt/homebrew/bin:$PATH command -v git)" "$@"
        ;;
esac
GITEOF
chmod +x "$TEST_TEMP_DIR/bin/git"

# Write a plausible (empty content) diff file so the existence check passes
GOOD_PATCH="$ARTIFACT_DIR/good.patch"
printf '' > "$GOOD_PATCH"

set +e
_cmds true "$(_passed 3)"
_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_3"
rc3=$?
set -e

assert_exit_code "plugin exits 0 on passing test" "0" "$rc3"
assert_file_exists "test-output.json written for passing test" "$OUT_JSON_3"

verdict3="$(_json_key "$OUT_JSON_3" '.outcome')"
exit_code3="$(_json_key "$OUT_JSON_3" '.data.exit_code')"
diff_applied3="$(_json_key "$OUT_JSON_3" '.data.diff_applied')"

assert_eq "verdict is 'pass'" "pass" "$verdict3"
assert_eq "exit_code is 0" "0" "$exit_code3"
assert_eq "diff_applied is false (W12-C deprecated)" "false" "$diff_applied3"

# ═══════════════════════════════════════════════════════════════════════════════
# Test 4: failing test_cmd → verdict=fail, plugin still exits 0
# ═══════════════════════════════════════════════════════════════════════════════
print_test_section "4. failing test_cmd → verdict=fail, plugin exits 0"

OUT_JSON_4="$ARTIFACT_DIR/test-results-4.json"

# Reuse the same mock git + good patch from test 3
set +e
_cmds "exit 1" "$(_passed 2)"$'\nfailed\tt/a-test.sh\tcheck 3'
_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_4"
rc4=$?
set -e

assert_exit_code "plugin exits 0 even when tests fail" "0" "$rc4"
assert_file_exists "test-output.json written for failing test" "$OUT_JSON_4"

verdict4="$(_json_key "$OUT_JSON_4" '.outcome')"
exit_code4="$(_json_key "$OUT_JSON_4" '.data.exit_code')"

assert_eq "verdict is 'fail' when a result line failed" "fail" "$verdict4"
assert_eq "exit_code is the run's 1, kept in the artifact" "1" "$exit_code4"

# ═══════════════════════════════════════════════════════════════════════════════
# Test 4b: #485 — a run with no result line (exit 0) → verdict=error
# Silent-failure guard: `true` exits 0 and the results command prints nothing.
# Without the guard this would smuggle a "pass" verdict through, letting the
# review stage approve a build that was never actually tested. The guard maps
# this to verdict=error so review fail-closes.
# ═══════════════════════════════════════════════════════════════════════════════
print_test_section "4b. #485: no result line → verdict=error (silent-failure guard)"

OUT_JSON_4B="$ARTIFACT_DIR/test-results-4b.json"

set +e
_cmds true ""
_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_4B"
rc4b=$?
set -e

assert_exit_code "plugin still exits 0 on no-op run" "0" "$rc4b"
assert_file_exists "test-output.json written" "$OUT_JSON_4B"
verdict4b="$(_json_key "$OUT_JSON_4B" '.outcome')"
exit_code4b="$(_json_key "$OUT_JSON_4B" '.data.exit_code')"
passed4b="$(_json_key "$OUT_JSON_4B" '.data.passed')"
failed4b="$(_json_key "$OUT_JSON_4B" '.data.failed')"
assert_eq "#485 no-op: outcome=broken (not pass, #2366)" "broken" "$verdict4b"
assert_eq "#485 no-op: exit_code=0 still recorded" "0" "$exit_code4b"
# #584: no usable result records null counts (no fabricated numbers). The
# fail-closed verdict=error remains.
assert_eq "#485/#584 no-op: passed=null (honest)" "null" "$passed4b"
assert_eq "#485/#584 no-op: failed=null (honest)" "null" "$failed4b"

# ═══════════════════════════════════════════════════════════════════════════════
# Tests 6-11: #497 stage-io banner — input/output pair around the eval.
# Stubs template_stage_io_dests so the test stage emits [file,stdout]
# destinations without requiring a full template load. Banners route to fd 3
# via ZBUILD_STAGE_IO_FD; we read the captured stream from a per-test file.
# ═══════════════════════════════════════════════════════════════════════════════

# Stub: emit file+stdout for stage=test, empty otherwise. This overrides the
# implementation sourced from core/pipeline/template.sh in this shell only —
# safe because we don't exercise load_template in these tests.
template_stage_io_dests() {
    case "$1" in
        test) printf 'file\nstdout\n' ;;
        *) return 0 ;;
    esac
}
template_stage_io_tail_lines() { printf '5'; }
template_stage_io_redact() { printf ''; }
export -f template_stage_io_dests template_stage_io_tail_lines template_stage_io_redact 2>/dev/null || true

# Helper: run _test_run_inner with banner stream captured on fd 3.
# Usage: _run_with_banner <banner_out_file> <patch> <repo> <out_json> <test_cmd>
# Wave 14-B / #675: delegate fd-3 setup + ZBUILD_STAGE_IO_FD=3 to the canonical
# test-harness helper. Decouples the helper from inherited parent fd state so
# the assertion holds whether the test file is invoked directly or under the
# pipeline test stage (ADR-058 Layer 2).
_run_with_banner() {
    local banner_out="$1"; shift
    _run_with_banner_inner() { _test_run_inner "$@" 2>/dev/null; }
    zb_test_capture_fd3 _run_with_banner_inner "$@" > "$banner_out"
}

# Mock npm binary that prints a custom line. Reused across tests.
_install_mock_test_cmd() {
    local line="$1" exit_code="${2:-0}" sleep_s="${3:-0}"
    cat > "$TEST_TEMP_DIR/bin/mock_test.sh" <<MOCKEOF
#!/usr/bin/env bash
[[ "$sleep_s" != "0" ]] && sleep "$sleep_s"
printf '%s\n' "$line"
exit $exit_code
MOCKEOF
    chmod +x "$TEST_TEMP_DIR/bin/mock_test.sh"
}

# ─── Test 6: input banner emitted BEFORE eval, kind=command, has test_cmd ────
print_test_section "6. #497 input banner emitted; kind=command; contains test_cmd"

OUT_JSON_6="$ARTIFACT_DIR/test-results-6.json"
BANNER_6="$TEST_TEMP_DIR/banner-6.txt"
_install_mock_test_cmd "the suite ran" 0
_cmds "$TEST_TEMP_DIR/bin/mock_test.sh" "$(_passed 47)"
set +e
_run_with_banner "$BANNER_6" "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_6"
rc6=$?
set -e

assert_exit_code "_test_run_inner exits 0" "0" "$rc6"
banner6="$(cat "$BANNER_6")"
assert_contains "input banner emitted to fd 3" "$banner6" "seq=1 input"
assert_contains "banner kind is command" "$banner6" "[command]"
assert_contains "banner references stage=test" "$banner6" "stage-io: test"
assert_contains "input banner shows the run command" "$banner6" "mock_test.sh"

# ─── Test 7: pass verdict → output summary "N passed, M failed" ───────────────
print_test_section "7. #497 pass verdict → output summary 'N passed, M failed'"

assert_contains "output summary: '47 passed, 0 failed' from the result lines" "$banner6" "47 passed, 0 failed"
assert_contains "output banner present (seq=1 output)" "$banner6" "seq=1 output"
assert_contains "end stage-io trailer present" "$banner6" "end stage-io: test"

# ─── Test 8: fail verdict → output summary counts the failed lines ───────────
print_test_section "8. #497 fail verdict → summary counts the failed result lines"

OUT_JSON_8="$ARTIFACT_DIR/test-results-8.json"
BANNER_8="$TEST_TEMP_DIR/banner-8.txt"
_install_mock_test_cmd "the suite ran" 1
_cmds "$TEST_TEMP_DIR/bin/mock_test.sh" "$(_passed 44)"$'\nfailed\tt/b-test.sh\tx\nfailed\tt/b-test.sh\ty\nnot-built\tt/c-test.sh\tz'
set +e
_run_with_banner "$BANNER_8" "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_8"
set -e
banner8="$(cat "$BANNER_8")"
assert_contains "fail summary: '44 passed, 3 failed'" "$banner8" "44 passed, 3 failed"

# ─── Test 9, 9b removed (#602) ───────────────────────────────────────────────
# Tests 9 and 9b exercised the `git apply --check failed:` and `diff_apply_failed`
# error paths in the test plugin. With #602 the test plugin no longer applies a
# diff — the build's working-tree edits arrive via rsync intact — so these paths
# are unreachable by construction. The empty-diff path (no LLM edits) still
# exists upstream as the `build.empty_diff` / discrepancy events.

# ─── Test 9a: error (no-op #485) → 'no-op: 0 tests detected' summary ─────────
print_test_section "9a. #497 #485 no-op guard → 'no-op: 0 tests detected'"

OUT_JSON_9A="$ARTIFACT_DIR/test-results-9a.json"
BANNER_9A="$TEST_TEMP_DIR/banner-9a.txt"
set +e
_cmds true ""
_run_with_banner "$BANNER_9A" "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_9A"
set -e
banner9a="$(cat "$BANNER_9A")"
# The fail-closed verdict is kept and the banner says plainly that no test ran.
assert_contains "no-op summary: 'no test ran'" "$banner9a" "no test ran"

# ─── Test 9b: error (other) → 'error:' + exit_code metadata ───────────────────
# A command that exits non-zero AND produces no "X passed/failed" line and is
# not a no-op (we use a printf to ensure there's output). Verdict=fail because
# parser finds no counts → exit_code=1 → standard fail path, not error path.
# To force verdict=error with non-empty output, use a passing exit code with
# non-#485-matching output: we use a mock that emits text but the no-op guard
# only triggers on exit==0 AND passed==0 AND failed==0 with output rewritten.
# Instead test the actual error-other branch by trigger via apply-fail-after
# -check (rare); we already cover apply-fail in test 9. The "other" error
# branch is only reachable via the no-op guard with an empty test_output —
# which gets the no-op summary token. Per spec rule, test 9b verifies the
# "error: <first line>" fallback only triggers when test_output exists and
# does NOT start with 'no-op test run:'. Construct that state by directly
# invoking the summary-build code through a custom test_cmd is not feasible —
# the verdict=error + non-no-op test_output state arises only from the apply-
# fail branches (test 9 covers). We assert the more general invariant: when
# the apply-fail path runs, the summary begins with 'error' tokens. (Test 9
# already passes — this case folds into it.)

# ─── Test 10: input-banner emits BEFORE eval start (timing ordering) ─────────
print_test_section "10. #497 input banner timestamp < output banner timestamp"

OUT_JSON_10="$ARTIFACT_DIR/test-results-10.json"
BANNER_10="$TEST_TEMP_DIR/banner-10.txt"
# Slow mock: sleeps 1.5s between input and output banner emit points.
_install_mock_test_cmd "the suite ran" 0 1.5
_cmds "$TEST_TEMP_DIR/bin/mock_test.sh"
T_START="$(date +%s)"
set +e
_run_with_banner "$BANNER_10" "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_10"
set -e
T_END="$(date +%s)"
T_DELTA=$(( T_END - T_START ))
banner10="$(cat "$BANNER_10")"
input_line_10="$(printf '%s\n' "$banner10" | grep -n 'seq=.* input' | sed -n 1p | cut -d: -f1 || true)"
output_line_10="$(printf '%s\n' "$banner10" | grep -n 'seq=.* output' | sed -n 1p | cut -d: -f1 || true)"
[[ -n "$input_line_10"  ]] && assert_pass "input banner found in stream"  || assert_fail "input banner found in stream" "no 'seq=* input' line"
[[ -n "$output_line_10" ]] && assert_pass "output banner found in stream" || assert_fail "output banner found in stream" "no 'seq=* output' line"
if [[ -n "$input_line_10" && -n "$output_line_10" && "$input_line_10" -lt "$output_line_10" ]]; then
    assert_pass "input banner line precedes output banner line"
else
    assert_fail "input banner line precedes output banner line" \
        "input=$input_line_10 output=$output_line_10"
fi
# Wall-time delta proves the action took >= 1s (bracketing window).
if [[ "$T_DELTA" -ge 1 ]]; then
    assert_pass "wall delta >= 1s proves bracketing window (delta=${T_DELTA}s)"
else
    assert_fail "wall delta >= 1s" "delta=${T_DELTA}s"
fi

# ─── Test 11: subprocess-boundary integration — banners survive ZBUILD_STAGE_IO_FD=3
print_test_section "11. #497 subprocess-boundary integration on fd 3"

OUT_JSON_11="$ARTIFACT_DIR/test-results-11.json"
BANNER_11="$TEST_TEMP_DIR/banner-11.txt"
_install_mock_test_cmd "the suite ran" 0
_cmds "$TEST_TEMP_DIR/bin/mock_test.sh" "$(_passed 9)"
DRIVER_11="$TEST_TEMP_DIR/driver-11.sh"
cat > "$DRIVER_11" <<EOF
set -uo pipefail
# Subprocess re-loads helpers + plugin from scratch so we exercise the real
# source path (no in-process state leakage from the parent test shell).
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/core/event-bus/event-bus.sh"
source "$REPO_ROOT/core/pipeline/template.sh"

# Stub destinations in the subprocess too.
template_stage_io_dests() {
    case "\$1" in test) printf 'file\nstdout\n' ;; *) return 0 ;; esac
}
template_stage_io_tail_lines() { printf '5'; }
template_stage_io_redact() { printf ''; }

source "$REPO_ROOT/core/output/stage-io.sh"
source "$PLUGIN_DIR/plugin.sh"

export ZBUILD_EVENTS_DIR="$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_JSONL"
export ZBUILD_EVENT_SCHEMA="$ZBUILD_EVENT_SCHEMA"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state-11"
mkdir -p "\$ZBUILD_STATE_DIR/artifacts/stage-io"
export PATH="$TEST_TEMP_DIR/bin:\$PATH"

_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_11"
EOF
set +e
ZBUILD_STAGE_IO_FD=3 bash "$DRIVER_11" >/dev/null 2>/dev/null 3>"$BANNER_11"
rc11=$?
set -e
assert_exit_code "driver subprocess exits 0" "0" "$rc11"
banner11="$(cat "$BANNER_11")"
assert_contains "[subprocess] input banner on fd 3" "$banner11" "seq=1 input"
assert_contains "[subprocess] output banner on fd 3" "$banner11" "seq=1 output"
assert_contains "[subprocess] summary in output banner" "$banner11" "9 passed, 0 failed"
assert_file_exists "[subprocess] test-output.json still written" "$OUT_JSON_11"
verdict11="$(_json_key "$OUT_JSON_11" '.outcome')"
assert_eq "[subprocess] verdict=pass preserved" "pass" "$verdict11"

# ═══════════════════════════════════════════════════════════════════════════════
# Test 12: #602 — dirty working tree rsyncs into temp dir intact
#
# Pre-#602 scenario (#548): the test plugin reset the temp dir to HEAD then
# `git apply`'d diff.patch, so the build's WT edits had to be re-applied.
# Post-#602: the build's edits ARE the WT (no stash dance), so rsync just
# copies them and tests run directly. Verdict still resolves to pass via
# the mock test_cmd. Wave 12-C (#662): diff_applied is now always false
# (deprecated field, no apply step runs).
# ═══════════════════════════════════════════════════════════════════════════════
print_test_section "12. #602: dirty WT rsyncs intact (no reset, no apply)"

# Create a file at HEAD in the repo fixture, then make an uncommitted change.
REPO_12="$TEST_TEMP_DIR/repo-12"
mkdir -p "$REPO_12"
git -C "$REPO_12" init -q
git -C "$REPO_12" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit --allow-empty -m "init" -q

# Add a tracked file at HEAD.
printf 'line1\n' > "$REPO_12/tracked.txt"
git -C "$REPO_12" add tracked.txt
git -C "$REPO_12" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit -m "add tracked.txt" -q

zb_test_repo_commands "$REPO_12" true
# Dirty the working tree: modify the tracked file WITHOUT committing.
printf 'line1\nline2-dirty\n' > "$REPO_12/tracked.txt"

# Build a patch that applies cleanly against HEAD (adds a comment line).
PATCH_12="$ARTIFACT_DIR/diff-12.patch"
cat > "$PATCH_12" <<'PATCHEOF'
diff --git a/tracked.txt b/tracked.txt
index 84d55c5..abc1234 100644
--- a/tracked.txt
+++ b/tracked.txt
@@ -1 +1,2 @@
 line1
+# added by patch
PATCHEOF

OUT_JSON_12="$ARTIFACT_DIR/test-results-12.json"

# Use the real git (no mock) and a test_cmd that reports a passing count.
# The mock git in PATH only stubs `apply`; for this test we want real git to
# exercise the actual checkout+clean reset path, so temporarily remove the
# mock git from PATH.
OLD_PATH="$PATH"
_filtered_path="$(printf '%s' "$PATH" | tr ':' '\n' | grep -v "$TEST_TEMP_DIR/bin" | tr '\n' ':' | sed 's/:$//')"
export PATH="$_filtered_path"
hash -r

set +e
_test_run_inner "$PATCH_12" "$REPO_12" "$OUT_JSON_12"
rc12=$?
set -e

export PATH="$OLD_PATH"
hash -r

assert_exit_code "#548: plugin exits 0 with dirty working tree" "0" "$rc12"
assert_file_exists "#548: test-output.json written" "$OUT_JSON_12"
verdict12="$(_json_key "$OUT_JSON_12" '.outcome')"
diff_applied12="$(_json_key "$OUT_JSON_12" '.data.diff_applied')"
assert_eq "#548: verdict=pass (patch applied against clean HEAD)" "pass" "$verdict12"
assert_eq "W12-C: diff_applied=false (deprecated)" "false" "$diff_applied12"

# ═══════════════════════════════════════════════════════════════════════════════
# Tests T13-T17: ADR-069 / #846 — targeted test re-run helpers
# ═══════════════════════════════════════════════════════════════════════════════

# (T13 … #2138 — the targeted runs, the red set, the v2 contract and the summary
#  lines — are in test-targeted-test.sh, split to keep each file under 500 lines, ADR-065.)

# ─── Teardown ────────────────────────────────────────────────────────────────
_test_cleanup_hook() { cleanup_test_env; }

print_test_results
exit $((FAIL > 0))
