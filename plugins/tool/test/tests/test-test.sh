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

NONEXISTENT_PATCH="$ARTIFACT_DIR/nonexistent.patch"
OUT_JSON_2="$ARTIFACT_DIR/test-results-2.json"

set +e
_test_run_inner "$NONEXISTENT_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_2" "printf 'NO-PATCH-SUITE-RAN\\nunit: 1/1 passed\\n'"
rc2=$?
set -e

assert_exit_code "plugin exits 0 with no patch" "0" "$rc2"
assert_eq "[#2364] no patch: the suite ran and passed" "pass" "$(_json_key "$OUT_JSON_2" '.outcome')"
assert_contains "[#2364] no patch: the result carries the suite's own output" \
    "$(_json_key "$OUT_JSON_2" '.data.test_output')" "NO-PATCH-SUITE-RAN"
assert_eq "[#2364] no patch: no missing_diff_patch reason" "false" \
    "$(jq -r '(.reason // "") | test("missing_diff_patch")' "$OUT_JSON_2" 2>/dev/null)"

# An error path for SPEC-5/6/12 below: a command that prints nothing the
# parser recognises is an error (#584 summary_unavailable).
OUT_JSON_2B="$ARTIFACT_DIR/test-results-2b.json"
set +e
_test_run_inner "" "$TEST_TEMP_DIR/repo" "$OUT_JSON_2B" "true" >/dev/null 2>&1
set -e

# ═══════════════════════════════════════════════════════════════════════════════
# Test 3: good diff.patch + passing mock test_cmd → verdict=pass
# #485: test_cmd must produce a parseable "X passed" line — a bare `true`
# triggers the no-op silent-failure guard (verdict=error).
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
_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_3" $'printf \'Tests:       0 failed, 3 passed, 3 total\\n\''
rc3=$?
set -e

assert_exit_code "plugin exits 0 on passing test" "0" "$rc3"
assert_file_exists "test-results.json written for passing test" "$OUT_JSON_3"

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
_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_4" $'printf \'Tests:       1 failed, 2 passed, 3 total\\n\'; exit 1'
rc4=$?
set -e

assert_exit_code "plugin exits 0 even when tests fail" "0" "$rc4"
assert_file_exists "test-results.json written for failing test" "$OUT_JSON_4"

verdict4="$(_json_key "$OUT_JSON_4" '.outcome')"
exit_code4="$(_json_key "$OUT_JSON_4" '.data.exit_code')"

assert_eq "verdict is 'fail' when test_cmd exits 1" "fail" "$verdict4"
assert_eq "exit_code is 1 in artifact" "1" "$exit_code4"

# ═══════════════════════════════════════════════════════════════════════════════
# Test 4b: #485 — no-op test_cmd (exit 0, no pass/fail counts) → verdict=error
# Silent-failure guard: bare `true` exits 0 but produces no "X passed" output.
# Without the guard this would smuggle a "pass" verdict through, letting the
# review stage approve a build that was never actually tested. The guard maps
# this to verdict=error so review fail-closes.
# ═══════════════════════════════════════════════════════════════════════════════
print_test_section "4b. #485: no-op test_cmd → verdict=error (silent-failure guard)"

OUT_JSON_4B="$ARTIFACT_DIR/test-results-4b.json"

set +e
_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_4B" "true"
rc4b=$?
set -e

assert_exit_code "plugin still exits 0 on no-op run" "0" "$rc4b"
assert_file_exists "test-results.json written" "$OUT_JSON_4B"
verdict4b="$(_json_key "$OUT_JSON_4B" '.outcome')"
exit_code4b="$(_json_key "$OUT_JSON_4B" '.data.exit_code')"
passed4b="$(_json_key "$OUT_JSON_4B" '.data.passed')"
failed4b="$(_json_key "$OUT_JSON_4B" '.data.failed')"
assert_eq "#485 no-op: outcome=broken (not pass, #2366)" "broken" "$verdict4b"
assert_eq "#485 no-op: exit_code=0 still recorded" "0" "$exit_code4b"
# #584: fail-safe now records null counts (no fabricated numbers) when the
# parser does not recognize the output. The fail-closed verdict=error remains.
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
# pipeline test stage (ADR-024 Layer 2).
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
_install_mock_test_cmd "Tests:       0 failed, 47 passed, 47 total" 0
set +e
_run_with_banner "$BANNER_6" "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_6" \
    "$TEST_TEMP_DIR/bin/mock_test.sh"
rc6=$?
set -e

assert_exit_code "_test_run_inner exits 0" "0" "$rc6"
banner6="$(cat "$BANNER_6")"
assert_contains "input banner emitted to fd 3" "$banner6" "seq=1 input"
assert_contains "banner kind is command" "$banner6" "[command]"
assert_contains "banner references stage=test" "$banner6" "stage-io: test"
assert_contains "input banner shows test_cmd path" "$banner6" "mock_test.sh"

# ─── Test 7: pass verdict → output summary "N passed, M failed" ───────────────
print_test_section "7. #497 pass verdict → output summary 'N passed, M failed'"

assert_contains "output summary: jest '47 passed, 0 failed'" "$banner6" "47 passed, 0 failed"
assert_contains "output banner present (seq=1 output)" "$banner6" "seq=1 output"
assert_contains "end stage-io trailer present" "$banner6" "end stage-io: test"

# ─── Test 8: fail verdict → output summary "(exit N)" suffix ──────────────────
print_test_section "8. #497 fail verdict → summary has '(exit N)' suffix"

OUT_JSON_8="$ARTIFACT_DIR/test-results-8.json"
BANNER_8="$TEST_TEMP_DIR/banner-8.txt"
_install_mock_test_cmd "Tests:       3 failed, 44 passed, 47 total" 1
set +e
_run_with_banner "$BANNER_8" "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_8" \
    "$TEST_TEMP_DIR/bin/mock_test.sh"
set -e
banner8="$(cat "$BANNER_8")"
assert_contains "fail summary: jest '44 passed, 3 failed (exit 1)'" "$banner8" "44 passed, 3 failed (exit 1)"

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
_run_with_banner "$BANNER_9A" "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_9A" "true"
set -e
banner9a="$(cat "$BANNER_9A")"
# #584: empty-output (no-op) now falls through fail-safe; the fail-closed
# verdict is preserved but the banner reports the honest "summary unavailable"
# token instead of fabricating a parsed-count summary.
assert_contains "no-op summary: 'summary unavailable'" \
    "$banner9a" "summary unavailable"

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
_install_mock_test_cmd "Tests:       0 failed, 1 passed, 1 total" 0 1.5
T_START="$(date +%s)"
set +e
_run_with_banner "$BANNER_10" "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_10" \
    "$TEST_TEMP_DIR/bin/mock_test.sh"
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
_install_mock_test_cmd "Tests:       0 failed, 9 passed, 9 total" 0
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

_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_11" \
    "$TEST_TEMP_DIR/bin/mock_test.sh"
EOF
set +e
ZBUILD_STAGE_IO_FD=3 bash "$DRIVER_11" >/dev/null 2>/dev/null 3>"$BANNER_11"
rc11=$?
set -e
assert_exit_code "driver subprocess exits 0" "0" "$rc11"
banner11="$(cat "$BANNER_11")"
assert_contains "[subprocess] input banner on fd 3" "$banner11" "seq=1 input"
assert_contains "[subprocess] output banner on fd 3" "$banner11" "seq=1 output"
assert_contains "[subprocess] summary in output banner (jest)" "$banner11" "9 passed, 0 failed"
assert_file_exists "[subprocess] test-results.json still written" "$OUT_JSON_11"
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
_test_run_inner "$PATCH_12" "$REPO_12" "$OUT_JSON_12" $'printf \'Tests:       0 failed, 1 passed, 1 total\\n\''
rc12=$?
set -e

export PATH="$OLD_PATH"
hash -r

assert_exit_code "#548: plugin exits 0 with dirty working tree" "0" "$rc12"
assert_file_exists "#548: test-results.json written" "$OUT_JSON_12"
verdict12="$(_json_key "$OUT_JSON_12" '.outcome')"
diff_applied12="$(_json_key "$OUT_JSON_12" '.data.diff_applied')"
assert_eq "#548: verdict=pass (patch applied against clean HEAD)" "pass" "$verdict12"
assert_eq "W12-C: diff_applied=false (deprecated)" "false" "$diff_applied12"

# ═══════════════════════════════════════════════════════════════════════════════
# Tests T13-T17: ADR-034 / #846 — targeted test re-run helpers
# ═══════════════════════════════════════════════════════════════════════════════

# ─── T13: _test_extract_failing_files — correct paths from FAIL lines ─────────
print_test_section "T13. _test_extract_failing_files extracts FAIL paths"

FAIL_OUTPUT_T13="$(cat <<'EOF'
unit: FAIL /repo/tests/unit/foo-test.sh
+ some extra context line
unit: 108/126 passed
integration: FAIL /repo/tests/integration/bar-test.sh
integration: 75/77 passed
e2e: 7/7 passed
golden: 1/1 passed
EOF
)"

_extracted_t13="$(_test_extract_failing_files "$FAIL_OUTPUT_T13")"
assert_contains "T13: foo-test.sh present" "$_extracted_t13" "foo-test.sh"
assert_contains "T13: bar-test.sh present" "$_extracted_t13" "bar-test.sh"
_t13_count="$(printf '%s\n' "$_extracted_t13" | grep -c '.' || true)"
assert_eq "T13: exactly 2 paths extracted" "2" "$_t13_count"

# ─── T13b: _test_extract_failing_files — empty when no failures ───────────────
print_test_section "T13b. _test_extract_failing_files returns empty on all-pass"

PASS_OUTPUT_T13B="$(cat <<'EOF'
unit: 10/10 passed
integration: 5/5 passed
e2e: 2/2 passed
EOF
)"

_extracted_t13b="$(_test_extract_failing_files "$PASS_OUTPUT_T13B")"
assert_eq "T13b: empty output when no FAIL lines" "" "$_extracted_t13b"

# ─── T14: _test_compute_target_files — unions red-set + affected ──────────────
print_test_section "T14. _test_compute_target_files: red-set ∪ path-matched ∪ plugin-local ∪ the design's tagged tests (#2121, #2508)"
# #2121: selection is by PATH, not basename. Changed `plugins/agent/x/plugin.sh`
# and `manifest.yaml` used to select every test that mentioned the bare words
# `plugin.sh`/`manifest.yaml` — 286 files, 39 minutes, on #1841 — and never the
# plugin's own tests/ directory (only tests/ was scanned).
REPO_T14="$TEST_TEMP_DIR/repo-t14"
mkdir -p "$REPO_T14/tests/unit" "$REPO_T14/tests/integration" \
         "$REPO_T14/plugins/agent/x/tests" "$REPO_T14/plugins/agent/y/tests" "$REPO_T14/core"
printf '#!/bin/bash\n# references: source_module.sh\necho hello\n' \
    > "$REPO_T14/tests/unit/references-source-test.sh"
printf '#!/bin/bash\necho world\n' \
    > "$REPO_T14/tests/integration/unrelated-test.sh"
printf '#!/bin/bash\nexit 1\n' > "$REPO_T14/tests/unit/prev-fail-test.sh"
printf '#!/bin/bash\n# sources plugins/agent/x/plugin.sh by path\n' > "$REPO_T14/tests/unit/path-ref-test.sh"
printf '#!/bin/bash\n# every plugin has a plugin.sh and a manifest.yaml\n' > "$REPO_T14/tests/unit/references-plugin-word-test.sh"
printf '#!/bin/bash\necho x\n' > "$REPO_T14/plugins/agent/x/tests/x-test.sh"
printf '#!/bin/bash\necho y\n' > "$REPO_T14/plugins/agent/y/tests/y-test.sh"
# #2508: the design's test is the test-folder file holding its SPEC's tag.
printf '#!/bin/bash\necho "design-bound %s"\n' "$(acceptance_spec_tag DSTFOR-1)" > "$REPO_T14/tests/unit/design-bound-test.sh"
git -C "$REPO_T14" init -q
: > "$REPO_T14/plugins/agent/x/plugin.sh"; : > "$REPO_T14/plugins/agent/y/plugin.sh"
: > "$REPO_T14/core/source_module.sh"
RED_SET_T14="$TEST_TEMP_DIR/red-set-t14.json"
printf '["tests/unit/prev-fail-test.sh"]\n' > "$RED_SET_T14"
# a design with one SPEC, delivered the #2098 way (ZBUILD_STAGE_INPUTS)
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
DESIGN_T14="$(ZBUILD_RUN_ID=t14 ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design-t14" $'DSTFOR: proposed — x\ntype: spec\ntag: code\nrequirements: RQTFOR-1\nparts: When: it runs\nparts: Then: x')"
SI_T14="$TEST_TEMP_DIR/stage-inputs-t14.json"
printf '{"inputs":{"design":"%s"}}\n' "$DESIGN_T14" > "$SI_T14"
_target_t14="$(ZBUILD_TEST_RED_SET="$RED_SET_T14" \
               ZBUILD_TEST_CHANGED_FILES="core/source_module.sh,plugins/agent/x/plugin.sh" \
               ZBUILD_STAGE_INPUTS="$SI_T14" \
               _test_compute_target_files "$REPO_T14")"
assert_contains "T14: red-set path included" "$_target_t14" "prev-fail-test.sh"
assert_contains "T14: a test that names a UNIQUE basename is included (source_module.sh)" "$_target_t14" "references-source-test.sh"
assert_contains "T14 [#2121]: a test that names the changed PATH is included" "$_target_t14" "path-ref-test.sh"
assert_contains "T14 [#2121]: the changed plugin's own tests/ are included" "$_target_t14" "plugins/agent/x/tests/x-test.sh"
assert_contains "T14 [#2121]: the design's tests, found by tag, are included" "$_target_t14" "design-bound-test.sh"
_t14_word="$(printf '%s\n' "$_target_t14" | grep -c "references-plugin-word" || true)"
assert_eq "T14 [#2121]: a test that merely says the word plugin.sh is NOT included" "0" "$_t14_word"
_t14_other="$(printf '%s\n' "$_target_t14" | grep -c "plugins/agent/y/" || true)"
assert_eq "T14 [#2121]: another plugin's tests are NOT included" "0" "$_t14_other"
_t14_unrelated="$(printf '%s\n' "$_target_t14" | grep -c "unrelated" || true)"
assert_eq "T14: unrelated test not included" "0" "$_t14_unrelated"
RED_SET_T14B="$TEST_TEMP_DIR/red-set-t14b.json"
printf '["tests/unit/gone-fail-test.sh"]\n' > "$RED_SET_T14B"
_target_t14b="$(ZBUILD_TEST_RED_SET="$RED_SET_T14B" \
                ZBUILD_TEST_CHANGED_FILES="" \
                ZBUILD_STAGE_INPUTS="" \
                _test_compute_target_files "$REPO_T14")"
assert_eq "T14b: unresolvable red-set hint dropped (advisory, not a target)" \
    "" "$_target_t14b"

print_test_section "T15. _test_build_targeted_cmd renders the {files} template"

_files_t15="$(printf '%s\n' "tests/unit/foo-test.sh" "tests/unit/bar-test.sh")"
_cmd_t15="$(_test_build_targeted_cmd 'bash scripts/run-tests.sh --files {files}' "$_files_t15")"
assert_contains "T15: {files} replaced with the quoted file list" \
    "$_cmd_t15" "--files 'tests/unit/foo-test.sh' 'tests/unit/bar-test.sh'"
assert_contains "T15: cmd references bar-test.sh" "$_cmd_t15" "bar-test.sh"

# Empty template OR empty file list → empty string (caller falls back to full).
assert_eq "T15: empty template returns empty" "" "$(_test_build_targeted_cmd "" "$_files_t15")"
assert_eq "T15: empty file list returns empty" "" "$(_test_build_targeted_cmd 'x {files}' "")"

# ─── T16: a targeted PASS is confirmed by the full suite in the same invocation ─
print_test_section "T16 [#2144]. targeted pass → full command runs → run_mode=targeted+full"

OUT_JSON_T16="$ARTIFACT_DIR/test-results-t16.json"
REPO_T16="$TEST_TEMP_DIR/repo-t16"
mkdir -p "$REPO_T16"
git -C "$REPO_T16" init -q
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit --allow-empty -m "init" -q

# Create a test file in the repo so the targeted runner can reference it
mkdir -p "$REPO_T16/tests/unit"
cat > "$REPO_T16/tests/unit/targeted-test.sh" <<'TARGETED_EOF'
#!/usr/bin/env bash
printf 'unit: 1/1 passed\n'
exit 0
TARGETED_EOF
chmod +x "$REPO_T16/tests/unit/targeted-test.sh"
# #2573: the full run's failing file is one the repository holds.
printf '#!/usr/bin/env bash\nexit 1\n' > "$REPO_T16/tests/unit/other-test.sh"
git -C "$REPO_T16" add .
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit -m "add test" -q

RED_SET_T16="$TEST_TEMP_DIR/red-set-t16.json"
printf '["tests/unit/targeted-test.sh"]\n' > "$RED_SET_T16"

PATCH_T16="$ARTIFACT_DIR/diff-t16.patch"
printf '' > "$PATCH_T16"

# #2144: a targeted PASS is confirmed by the stage itself — the full command
# runs in the same invocation and its result is the verdict. The orchestrator
# used to hold a targeted pass for a whole extra iteration (test-author +
# spec-correspondence + build) and read the run mode out of this artifact,
# which leaked into a cycle that has no test member (run 35412141973).
FULL_MARK_T16="$TEST_TEMP_DIR/full-ran-t16"
FULL_CMD_T16="printf 'unit: FAIL tests/unit/other-test.sh\\nunit: 1/2 passed\\n'; touch '$FULL_MARK_T16'; exit 1"

set +e
ZBUILD_TEST_RED_SET="$RED_SET_T16" \
    ZBUILD_TEST_CMD_TARGETED='bash {files}' \
    _test_run_inner "$PATCH_T16" "$REPO_T16" "$OUT_JSON_T16" "$FULL_CMD_T16"
rc_t16=$?
set -e

assert_exit_code "T16: plugin exits 0" "0" "$rc_t16"
assert_file_exists "T16: test-results.json written" "$OUT_JSON_T16"
_run_mode_t16="$(_json_key "$OUT_JSON_T16" '.data.run_mode')"
assert_eq "T16 [#2144]: run_mode=targeted+full — the targeted pass was confirmed in the same invocation" \
    "targeted+full" "$_run_mode_t16"
assert_file_exists "T16 [#2144]: the full command ran after the targeted pass" "$FULL_MARK_T16"
assert_eq "T16 [#2144]: the verdict is the FULL run's (it failed)" \
    "fail" "$(_json_key "$OUT_JSON_T16" '.outcome')"
assert_eq "T16 [#2144]: test_cmd records the full command" \
    "$FULL_CMD_T16" "$(_json_key "$OUT_JSON_T16" '.data.test_cmd')"
assert_eq "T16 [#2144]: the targeted result is kept in data.targeted" \
    "pass" "$(_json_key "$OUT_JSON_T16" '.data.targeted.verdict')"
assert_eq "T16 [#2144]: data.targeted names the targeted command" \
    "bash 'tests/unit/targeted-test.sh'" "$(_json_key "$OUT_JSON_T16" '.data.targeted.test_cmd')"
assert_eq "T16 [#2144]: the red-set comes from the FULL run" \
    "tests/unit/other-test.sh" "$(jq -r '.[0]' "$(dirname "$OUT_JSON_T16")/test-red-set.json" 2>/dev/null)"
assert_eq "T16 [#2144]: test.targeted.confirming emitted once" \
    "1" "$(grep -c 'test.targeted.confirming' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)"
_tree_sha_t16="$(_json_key "$OUT_JSON_T16" '.data.tree_sha')"
assert_eq "T16 [#2144]: a confirmed run is authoritative for the tree (tree_sha written)" \
    "$(git -C "$REPO_T16" rev-parse 'HEAD^{tree}')" "$_tree_sha_t16"

# ─── T17: a RED targeted subset does not run the full command ────────────────
print_test_section "T17 [#2144]. a red targeted subset stays run_mode=targeted; the full command does not run"

OUT_JSON_T17="$ARTIFACT_DIR/test-results-t17.json"
FULL_MARK_T17="$TEST_TEMP_DIR/full-ran-t17"
cat > "$REPO_T16/tests/unit/targeted-test.sh" <<'TARGETED_EOF'
#!/usr/bin/env bash
printf 'unit: FAIL tests/unit/targeted-test.sh\nunit: 0/1 passed\n'
exit 1
TARGETED_EOF
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit -qam "make targeted red"

set +e
ZBUILD_TEST_RED_SET="$RED_SET_T16" \
    ZBUILD_TEST_CMD_TARGETED='bash {files}' \
    _test_run_inner "$PATCH_T16" "$REPO_T16" "$OUT_JSON_T17" \
        "printf 'unit: 1/1 passed\\n'; touch '$FULL_MARK_T17'"
rc_t17=$?
set -e

assert_exit_code "T17: plugin exits 0" "0" "$rc_t17"
assert_eq "T17 [#2144]: run_mode=targeted (fast feedback, no confirmation of a failure)" \
    "targeted" "$(_json_key "$OUT_JSON_T17" '.data.run_mode')"
assert_eq "T17 [#2144]: verdict=fail from the targeted run" "fail" "$(_json_key "$OUT_JSON_T17" '.outcome')"
if [[ -e "$FULL_MARK_T17" ]]; then
    assert_fail "T17 [#2144]: the full command did NOT run" "marker exists"
else
    assert_pass "T17 [#2144]: the full command did NOT run"
fi
assert_eq "T17 [#2144]: no tree_sha for an unconfirmed run" "" "$(_json_key "$OUT_JSON_T17" '.data.tree_sha // ""')"
assert_eq "T17 [#2144]: no test.targeted.confirming event for a red subset (still the one from T16)" \
    "1" "$(grep -c 'test.targeted.confirming' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)"

# restore the green fixture for the tests below
cat > "$REPO_T16/tests/unit/targeted-test.sh" <<'TARGETED_EOF'
#!/usr/bin/env bash
printf 'unit: 1/1 passed\n'
exit 0
TARGETED_EOF
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit -qam "targeted green again"

# Unset to avoid bleeding into other tests in this session
unset ZBUILD_TEST_RED_SET ZBUILD_TEST_CHANGED_FILES 2>/dev/null || true

# ─── T18: a clean run clears a STALE red-set (#846 Copilot review) ────────────
print_test_section "T18. clean run removes a stale test-red-set.json"
OUT_JSON_T18="$ARTIFACT_DIR/test-results-t18.json"
STALE_RED_T18="$(dirname "$OUT_JSON_T18")/test-red-set.json"
printf '["tests/unit/already-fixed-test.sh"]\n' > "$STALE_RED_T18"
set +e
_test_run_inner "$PATCH_T16" "$REPO_T16" "$OUT_JSON_T18" $'printf \'unit: 1/1 passed\\n\''
set -e
assert_file_not_exists "T18: stale red-set removed after a no-failure run" "$STALE_RED_T18"

# ═══════════════════════════════════════════════════════════════════════════════
# SPEC-1 through SPEC-10: v2 result contract acceptance assertions (#1836)
# Reuse artifacts already written by earlier tests — no extra plugin runs needed.
# CHANGE assertions (SPEC-1..8) check new top-level fields (test_output, run_mode,
# exit_code) that were absent in the ca3fbc5 intake baseline. Each pairs the
# `result_contract == 2` version check with a top-level/`data` VALUE-EQUALITY
# check, so the assertion reddens two ways: at the v1 baseline (no
# result_contract) and on a partial regression that keeps result_contract:2 but
# drops the field back to data-only placement.
# GUARD assertions (SPEC-9..10) stay tagged but must not be contorted to fail at baseline.
# ═══════════════════════════════════════════════════════════════════════════════
print_test_section "SPEC. v2 result contract (#1836)"

# [SPEC-1] test_output mirrored at top level with the SAME value as data.test_output.
# `!= null` defeats the both-absent case, where null == null would pass vacuously.
_spec1_has_to="$(jq '(.result_contract == 3) and (.data.test_output != null) and (.test_output == .data.test_output)' "$OUT_JSON_3" 2>/dev/null || echo false)"
assert_eq "[SPEC-1] test_output mirrored at top level, value-equal to data.test_output" "true" "$_spec1_has_to"

# [SPEC-2] run_mode mirrored at top level with the SAME value as data.run_mode.
_spec2_has_rm="$(jq '(.result_contract == 3) and (.data.run_mode != null) and (.run_mode == .data.run_mode)' "$OUT_JSON_3" 2>/dev/null || echo false)"
assert_eq "[SPEC-2] run_mode mirrored at top level, value-equal to data.run_mode" "true" "$_spec2_has_rm"

# [SPEC-3] exit_code=0 at top level on pass path AND disposition=complete (CHANGE: exit_code absent at top level in baseline)
_spec3_ec="$(_json_key "$OUT_JSON_3" '.exit_code')"
_spec3_disp="$(_json_key "$OUT_JSON_3" '.outcome')"
assert_eq "[SPEC-3] exit_code=0 at top level on pass path" "0" "$_spec3_ec"
assert_eq "[SPEC-3] outcome=pass on the pass path (#2366)" "pass" "$_spec3_disp"

# [SPEC-4] exit_code=1 at top level on fail path AND disposition=complete (CHANGE: exit_code absent at top level in baseline)
_spec4_ec="$(_json_key "$OUT_JSON_4" '.exit_code')"
_spec4_disp="$(_json_key "$OUT_JSON_4" '.outcome')"
assert_eq "[SPEC-4] exit_code=1 at top level on fail path" "1" "$_spec4_ec"
assert_eq "[SPEC-4] outcome=fail on the fail path (#2366)" "fail" "$_spec4_disp"

# [SPEC-5] test_output at top level in v2 result on error path AND disposition=broken
_spec5_has_to="$(jq '(.result_contract == 3) and (.data.test_output != null) and (.test_output == .data.test_output)' "$OUT_JSON_2B" 2>/dev/null || echo false)"
_spec5_disp="$(_json_key "$OUT_JSON_2B" '.outcome')"
assert_eq "[SPEC-5] test_output mirrored at top level on error (unreadable suite output)" "true" "$_spec5_has_to"
assert_eq "[SPEC-5] outcome=broken on error (unreadable suite output)" "broken" "$_spec5_disp"

# [SPEC-6] run_mode at top level in v2 result on the error path, and its reason
_spec6_has_rm="$(jq '(.result_contract == 3) and (.data.run_mode != null) and (.run_mode == .data.run_mode)' "$OUT_JSON_2B" 2>/dev/null || echo false)"
_spec6_reason="$(_json_key "$OUT_JSON_2B" '.reason')"
assert_eq "[SPEC-6] run_mode mirrored at top level on the error path" "true" "$_spec6_has_rm"
assert_eq "[SPEC-6] reason names the unreadable suite output" "summary_unavailable" "$_spec6_reason"

# [SPEC-7] exit_code is carried in BOTH places and the two never diverge. SPEC-3
# already pins the top-level value, so a bare has() here would add no signal;
# the non-redundant property is that the two paths agree, since a code path that
# updates one and not the other splits downstream consumers silently.
_spec7_data_ec="$(jq '.data | has("exit_code")' "$OUT_JSON_3" 2>/dev/null || echo false)"
_spec7_agree="$(jq '(.exit_code != null) and (.exit_code == .data.exit_code)' "$OUT_JSON_3" 2>/dev/null || echo false)"
assert_eq "[SPEC-7] exit_code also under data block" "true" "$_spec7_data_ec"
assert_eq "[SPEC-7] top-level exit_code agrees with data.exit_code" "true" "$_spec7_agree"

# [SPEC-8] _test_disposition_from_rc signal mapping, and the v2 shape it belongs to.
# Kept as two assertions rather than one pipe-joined composite: the two check
# unrelated things (a pure function vs. an artifact), and a joined form reports
# `interrupted|` on a missing artifact without saying which half went wrong.
_spec8_term="$(_test_disposition_from_rc 143 "error")"
assert_eq "[SPEC-8] rc=143 (SIGTERM) → disposition=interrupted" "interrupted" "$_spec8_term"
_spec8_rc2="$(jq '.result_contract == 3' "$OUT_JSON_3" 2>/dev/null || echo false)"
assert_eq "[SPEC-8] result_contract=3 (#2366)" "true" "$_spec8_rc2"
_spec8_kill="$(_test_disposition_from_rc 137 "error")"
assert_eq "[SPEC-8] rc=137 (SIGKILL) → disposition=interrupted" "interrupted" "$_spec8_kill"
_spec8_int="$(_test_disposition_from_rc 130 "error")"
assert_eq "[SPEC-8] rc=130 (SIGINT) → disposition=interrupted" "interrupted" "$_spec8_int"
_spec8_broken="$(_test_disposition_from_rc 1 "error")"
assert_eq "[SPEC-8] rc=1 (non-signal error) → disposition=broken (not interrupted)" "broken" "$_spec8_broken"
# ADR-054 §6 table row `124 timeout` → interrupted. The router absorbs a timeout
# today, so this rc does not reach the plugin through the normal path — but the
# mapping is part of the declared contract and must not silently classify a
# timeout as a defect if the router ever hands one down.
_spec8_timeout="$(_test_disposition_from_rc 124 "error")"
assert_eq "[SPEC-8] rc=124 (timeout) → disposition=interrupted (ADR-054 §6)" "interrupted" "$_spec8_timeout"

# [SPEC-9] The plugin never invents an artifact location (GUARD).
# The acceptance criterion is "constructs no artifact paths in code". #1826
# landed engine-side resolution for declared INPUTS only, and this plugin
# declares `inputs: []`; there is no engine mechanism for OUTPUT paths yet, and
# every migrated plugin (persist, hydrate, teardown) still derives its own from
# ZBUILD_ARTIFACT_DIR. So the enforceable invariant today is narrower than the
# criterion's wording, and this guard states it exactly rather than passing
# vacuously: the writer is path-agnostic, and the one path root the plugin does
# build comes from the engine's env var — never a literal baked into the code.
_spec9_fn="$(awk '/^_test_write_result\(\)/,/^\}/' "$PLUGIN_DIR/plugin.sh" 2>/dev/null)"
_spec9_artdir="$(grep -c 'artifact_dir' <<< "$_spec9_fn" || true)"
assert_eq "[SPEC-9] _test_write_result takes its path as an argument (no artifact_dir inside)" "0" "$_spec9_artdir"
# Exactly one artifact_dir derivation, and it reads ZBUILD_ARTIFACT_DIR.
_spec9_assigns="$(grep -cE '(^|[^_[:alnum:]])artifact_dir=' "$PLUGIN_DIR/plugin.sh" || true)"
assert_eq "[SPEC-9] artifact_dir is derived in exactly one place" "1" "$_spec9_assigns"
_spec9_unrooted="$(grep -E '(^|[^_[:alnum:]])artifact_dir=' "$PLUGIN_DIR/plugin.sh" 2>/dev/null | grep -vc 'ZBUILD_ARTIFACT_DIR' || true)"
assert_eq "[SPEC-9] every artifact_dir derivation is rooted in engine-provided ZBUILD_ARTIFACT_DIR" "0" "$_spec9_unrooted"

# [SPEC-12] ADR-055 §9: the summary is published on EVERY terminal verdict,
# an error included. A FRESH artifact dir: $ARTIFACT_DIR already holds a
# summary from an earlier test, and asserting presence there passes on that
# stale file no matter what the error path does.
_spec12_dir="$TEST_TEMP_DIR/spec12-artifacts"; mkdir -p "$_spec12_dir"
_spec12_sum="$_spec12_dir/test-failures-summary.md"
set +e
_test_run_inner "" "$TEST_TEMP_DIR/repo" \
    "$_spec12_dir/test-results.json" "true" >/dev/null 2>&1
set -e
assert_file_exists "[SPEC-12] summary published on the error path" "$_spec12_sum"
assert_contains "[SPEC-12] the summary records the verdict" "$(cat "$_spec12_sum" 2>/dev/null)" "verdict: error"

# [SPEC-10] manifest valid_verdicts covers every verdict the plugin emits (GUARD)
if grep -q 'valid_verdicts' "$PLUGIN_DIR/manifest.yaml" 2>/dev/null; then
    assert_fail "[SPEC-10] a contract-3 manifest declares no valid_verdicts (#2366)" "found"
else
    assert_pass "[SPEC-10] a contract-3 manifest declares no valid_verdicts (#2366)"
fi

# ─── #2124: the ✗ line is never the part that is cut ─────────────────────────
# The extractor took the first 60 lines matching a broad pattern; a replayed
# nested run puts dozens of FAIL/Error lines ahead of the one assertion that
# matters, and the builder read a summary with no ✗ in it. Assertion failures
# (✗/✘ with their detail line) and the tier's FAIL/TIMEOUT markers come first.
_spec13_dir="$TEST_TEMP_DIR/spec13-artifacts"; mkdir -p "$_spec13_dir"
_spec13_sum="$_spec13_dir/test-failures-summary.md"
_spec13_raw="$(for i in $(seq 1 70); do printf 'Error: nested replay noise line %s\n' "$i"; done
printf 'integration: FAIL plugins/agent/security-lens/tests/security-lens-test.sh\n'
printf '  ✗ [SPEC-3] router-fatal path writes OUTPUT_R7\n    expected: present, got: OUTPUT_R7 missing\n')"
_test_emit_failures_summary "$_spec13_sum" "fail" "1" "1" "$_spec13_raw" "40"
assert_contains "[#2124] the ✗ line is in the summary" "$(cat "$_spec13_sum" 2>/dev/null)" "[SPEC-3] router-fatal path writes OUTPUT_R7"
assert_contains "[#2124] its detail line follows it" "$(cat "$_spec13_sum" 2>/dev/null)" "got: OUTPUT_R7 missing"
assert_contains "[#2124] the tier's FAIL marker names the file" "$(cat "$_spec13_sum" 2>/dev/null)" "integration: FAIL plugins/agent/security-lens/tests/security-lens-test.sh"
_spec13_first="$(grep -n 'router-fatal\|nested replay noise' "$_spec13_sum" 2>/dev/null | sed -n 1p)"
assert_contains "[#2124] the ✗ line precedes the noise" "$_spec13_first" "router-fatal"

# ─── #2138: the REASON a file died reaches the summary ────────────────────────
# Run 35355623656's builder was told "review-lens-test.sh FAIL" and nothing
# else; the raw output ended "line 557: _route_resolve_max_turns: command not
# found" after 60 ✓ lines. Bash's reason for a death is the tail of the
# file's output, not a ✗ line, and the old pattern never matched it.
_s38_dir="$TEST_TEMP_DIR/spec38-artifacts"; mkdir -p "$_s38_dir"
_s38_sum="$_s38_dir/test-failures-summary.md"
_s38_raw="$(printf 'unit: FAIL plugins/agent/review-lens/tests/review-lens-test.sh\n'
for i in $(seq 1 60); do printf '  ✓ [#1140-%s] something fine\n' "$i"; done
printf 'plugins/agent/review-lens/tests/review-lens-test.sh: line 557: _route_resolve_max_turns: command not found\n'
printf 'lint: FAIL (npm run lint)\n'
printf 'In plugins/agent/review-lens/plugin.sh line 331:\n    local json prose\n          ^--^ SC2034 (warning): prose appears unused.\n'
printf 'unit: 0/1 passed\n')"
_test_emit_failures_summary "$_s38_sum" "fail" "2" "1" "$_s38_raw" "60"
assert_contains "[#2138] the bash runtime error at the file's tail is in the summary" "$(cat "$_s38_sum" 2>/dev/null)" "_route_resolve_max_turns: command not found"
assert_contains "[#2138] the lint finding is in the summary" "$(cat "$_s38_sum" 2>/dev/null)" "SC2034 (warning): prose appears unused"
assert_contains "[#2138] the lint finding's location is in the summary" "$(cat "$_s38_sum" 2>/dev/null)" "plugin.sh line 331"

# ─── Teardown ────────────────────────────────────────────────────────────────
_test_cleanup_hook() { cleanup_test_env; }

print_test_results
exit $((FAIL > 0))
