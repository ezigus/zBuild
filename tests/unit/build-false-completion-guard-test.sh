#!/usr/bin/env bash
# Unit: _build_guard_false_completion (#1532) — 0-diff + red acceptance testfile
# overrides verdict to inert_build before downstream test+gate run.
#
# Case A: LOOP_COMPLETE with 0-file diff + failing acceptance testfile
#         → helper returns failing path (non-zero exit)
# Case B: LOOP_COMPLETE with 0-file diff + passing acceptance testfile
#         → helper returns empty (zero exit)
# Case C: LOOP_COMPLETE with 0-file diff + no acceptance block
#         → helper returns empty (zero exit, empty testfiles input)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build _build_guard_false_completion — false-completion guard (#1532)"
setup_test_env "build-false-completion-guard"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_RUN_ID="build-false-completion-guard-$$"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR/artifacts"

# Minimal mocks for plugin bootstrap dependencies.
# shellcheck disable=SC2317
route_to_model_loop() {
    _ROUTE_LOOP_ITERATIONS=1
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"
    _ROUTE_LOOP_INPUT_TOKENS=0
    _ROUTE_LOOP_OUTPUT_TOKENS=0
    _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
    return 0
}
# shellcheck disable=SC2317
_route_resolve_max_iterations() { echo 3; }
# shellcheck disable=SC2317
_route_loop_close_final_banner() { return 0; }
# shellcheck disable=SC2317
apply_scope_redaction() { local in="$1" out="$2"; [[ -f "$in" ]] && cp "$in" "$out"; return 0; }

# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"

# ── Fixture repo ──────────────────────────────────────────────────────────────
REPO="$TEST_TEMP_DIR/repo"
mkdir -p "$REPO"
(
    cd "$REPO"
    git init -q
    git config user.email t@t
    git config user.name t
    printf 'seed\n' > seed.txt
    git add seed.txt
    git commit -q -m seed
) >/dev/null

# ── Acceptance testfiles ──────────────────────────────────────────────────────
mkdir -p "$REPO/tests/unit"

# Failing testfile: always exits 1.
cat > "$REPO/tests/unit/failing-test.sh" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$REPO/tests/unit/failing-test.sh"

# Passing testfile: always exits 0.
cat > "$REPO/tests/unit/passing-test.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$REPO/tests/unit/passing-test.sh"

# ── Case A: failing testfile → helper returns path + exits 1 ─────────────────
print_test_section "A: failing acceptance testfile → returns failing path"

TESTFILES_A="tests/unit/failing-test.sh"
failing_out=""
if ! failing_out="$(_build_guard_false_completion "$TESTFILES_A" "$REPO" 2>/dev/null)"; then
    assert_eq "A: failing testfile → helper exits 1" "1" "1"
else
    assert_eq "A: failing testfile → helper exits 1" "0" "1"
fi
assert_eq "A: failing_out is the failing testfile path" \
    "tests/unit/failing-test.sh" "$failing_out"

# ── Case B: passing testfile → helper returns empty + exits 0 ────────────────
print_test_section "B: passing acceptance testfile → no override"

TESTFILES_B="tests/unit/passing-test.sh"
passing_out=""
if passing_out="$(_build_guard_false_completion "$TESTFILES_B" "$REPO" 2>/dev/null)"; then
    assert_eq "B: passing testfile → helper exits 0" "0" "0"
else
    assert_eq "B: passing testfile → helper exits 0" "1" "0"
fi
assert_eq "B: passing_out is empty (no failing testfile)" "" "$passing_out"

# ── Case C: empty testfiles list → helper returns empty + exits 0 ────────────
print_test_section "C: no acceptance block (empty testfiles) → no override"

empty_out=""
if empty_out="$(_build_guard_false_completion "" "$REPO" 2>/dev/null)"; then
    assert_eq "C: empty testfiles → helper exits 0" "0" "0"
else
    assert_eq "C: empty testfiles → helper exits 0" "1" "0"
fi
assert_eq "C: empty_out is empty (no testfiles)" "" "$empty_out"

# ── SPEC-7 [change]: inert_build writes verdict=fail + data.build_kind (#1832) ─
# Previously wrote verdict="inert_build"; now writes verdict="fail" +
# data: {build_kind: "inert_build"} + disposition="broken" (ADR-054 §5).
print_test_section "SPEC-7 [change]: inert_build → verdict=fail + data.build_kind=inert_build (#1832)"

_spec7_summary="$TEST_TEMP_DIR/spec7-build-output.json"
# Set up the caller-scope variables that _build_write_build_summary reads.
scope_violation="false"
terminated_reason="done_sentinel"
files_changed_count=0
files_changed_json='[]'
lines_added=0
lines_removed=0
iterations=1
loop_input_tokens=0
loop_output_tokens=0
output_diff_patch=""
output_summary_json="$_spec7_summary"
_acceptance_testfiles="tests/unit/failing-test.sh"
repo_root="$REPO"
scope_violations=()
scope_violations_created=()
_feedback_body=""
plan_files_csv=""
issue=0
router_rc=0
build_verdict=""

# #2677: build's own findings are records in its artifact folder.
artifact_dir="$TEST_TEMP_DIR/spec7-art/artifacts"; mkdir -p "$artifact_dir"
# The test the finding is about, as test-author records it (audit D5/F22).
_tfr=""; zb_rec_new_v _tfr "$artifact_dir/test-author-output.json" test-author test TAFAIL "the failing test" '{"type":"test-file","file":"tests/unit/failing-test.sh","requirements":[]}' > /dev/null
zb_test_index_dir "$artifact_dir"   # its inputs, as the dispatch hands them on (D-3)
ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-spec7-$$}" _build_write_build_summary 2>/dev/null

_s7_verdict="$(jq -r '.outcome // ""' "$_spec7_summary" 2>/dev/null)"
_s7_kind="$(jq -r '.data.build_kind // ""' "$_spec7_summary" 2>/dev/null)"
# #2460: build said done, changed nothing, and its test is still red — its own
# work is unfinished, so the try is `unusable` and the engine runs it again,
# told which test still fails.
assert_eq "[SPEC-7] inert_build summary: outcome=unusable (#2460)" "unusable" "$_s7_verdict"
assert_contains "[SPEC-7] ...with a finding naming the test that still fails (#2460)" \
    "$(jq -r '.records[]? | select(.state == "open") | .text' "$artifact_dir/build-output.json" 2>/dev/null)" "tests/unit/failing-test.sh"
assert_eq "[SPEC-7] ...about that test's record (audit D5/F22, review on #2725)" "$_tfr" \
    "$(jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | .fields.about] | unique | join(" ")' "$artifact_dir/build-output.json" 2>/dev/null)"
assert_eq "[SPEC-7] inert_build summary: data.build_kind=inert_build (#1832)" "inert_build" "$_s7_kind"
assert_eq "[SPEC-7] inert_build summary: no verdict or disposition field (#2366)" "false" \
    "$(jq 'has("verdict") or has("disposition")' "$_spec7_summary" 2>/dev/null)"

unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_RECORDS ZBUILD_STAGE_INPUT_PATHS   # SPEC-7's index is not the later cases'
# SPEC-10: the result contract on the inert_build branch (#2366: contract 3).
_s7_rc="$(jq -r '.output // ""' "$_spec7_summary" 2>/dev/null)"
assert_eq "[SPEC-10] inert_build summary: output: 1 present" "1" "$_s7_rc"

# ─── #2138: the guard reads the design's TESTFILES as the design writes them ──
# The block binds testfiles per SPEC ("SPEC-1: tests/unit/failing-test.sh");
# passed through verbatim, `-f "$repo/SPEC-1: tests/…"` is false and the guard
# silently probes nothing — run 35355623656's build kept verdict=pass with its
# only acceptance testfile red.
print_test_section "#2138: SPEC-n: bound testfiles are probed; a slow green file is not red"
TESTFILES_D="$(printf 'SPEC-1: tests/unit/failing-test.sh\nSPEC-2: tests/unit/failing-test.sh\n')"
set +e; d_out="$(_build_guard_false_completion "$TESTFILES_D" "$REPO" 2>/dev/null)"; d_rc=$?; set -e
assert_eq "[#2138] a SPEC-bound red testfile is reported" "tests/unit/failing-test.sh" "$d_out"
assert_eq "[#2138] …and the guard exits 1" "1" "$d_rc"
# A file slower than the stage bound is bounded by what the test stage
# MEASURED (#2110), not killed at the stage's 60 s and mistaken for red. No file
# is slow here: each waits until its limit (`build-check`) is armed and records
# the seconds; a file measured at 100 s gets 3 × 100 (the ceiling is 900).
TD="$TEST_TEMP_DIR/bfc-timers"; mkdir -p "$TD"
# _bfc_file <name> <rc> — a test file that records its armed limit, then exits <rc>.
_bfc_file() {
    printf '#!/usr/bin/env bash\nfor _i in {1..400}; do [[ -e "%s/build-check.armed" ]] && break; sleep 0.05; done\ncat "%s/build-check.armed" > "%s/%s.seen"; rm -f "%s/build-check.armed"\nexit %s\n' \
        "$TD" "$TD" "$TD" "$1" "$TD" "$2" > "$REPO/tests/unit/$1"
    chmod +x "$REPO/tests/unit/$1"
}
_seen() { local a; a="$(cat "$TD/$1.seen" 2>/dev/null)"; printf '%s' "${a#* }"; }
_bfc_file slow-green-test.sh 0
printf 'file 100000 %s/tests/unit/slow-green-test.sh\n' "$REPO" > "$TEST_TEMP_DIR/timing.log"
set +e; e_out="$(_ZB_TEST_TIMER_DIR="$TD" ZBUILD_NEGCTL_TIMEOUT=60 ZBUILD_TEST_FILE_TIMEOUT=900 ZBUILD_NEGCTL_TIMING_LOG="$TEST_TEMP_DIR/timing.log" _build_guard_false_completion "tests/unit/slow-green-test.sh" "$REPO" 2>/dev/null)"; e_rc=$?; set -e
assert_eq "[#2138] a measured file runs under 3 x its measurement, not the stage bound" "300" "$(_seen slow-green-test.sh)"
assert_eq "[#2138] a slow green testfile is not reported red" "" "$e_out"
assert_eq "[#2138] …and the guard exits 0" "0" "$e_rc"

# ─── #2142: a slow RED file is caught even with no measurement ───────────────
# #2138 made a probe killed at its bound "inconclusive" (a false inert_build
# blocks a good build). Build declares no test_timing input, so on run
# 35412141973 the probe ran at the 60 s default, was killed at 60 s on a
# 139 s file, and a red acceptance testfile went unreported. With no
# measurement the bound is ZBUILD_TEST_FILE_TIMEOUT (480 s), not 60.
print_test_section "#2142: unmeasured → the file-timeout ceiling; measured via the declared input"
_bfc_file slow-red-test.sh 1
set +e; f_out="$(_ZB_TEST_TIMER_DIR="$TD" ZBUILD_NEGCTL_TIMEOUT=60 ZBUILD_TEST_FILE_TIMEOUT=900 ZBUILD_NEGCTL_TIMING_LOG="" _build_guard_false_completion "tests/unit/slow-red-test.sh" "$REPO" 2>/dev/null)"; f_rc=$?; set -e
assert_eq "[#2142] an unmeasured file runs under the file-timeout ceiling, not the stage bound" "900" "$(_seen slow-red-test.sh)"
assert_eq "[#2142] an unmeasured slow red file is reported red" "tests/unit/slow-red-test.sh" "$f_out"
assert_eq "[#2142] …and the guard exits 1" "1" "$f_rc"
# The measurement reaches the probe through the DECLARED test_timing input
# (ZBUILD_STAGE_INPUTS), as it reaches the gate — not an ambient env var.
mkdir -p "$TEST_TEMP_DIR/t2/artifacts" "$TEST_TEMP_DIR/t3/artifacts"
printf 'file 100000 %s/tests/unit/slow-red-test.sh\n' "$REPO" > "$TEST_TEMP_DIR/t2/artifacts/test-timing.log"
zb_test_stage_index "$TEST_TEMP_DIR/si-2142.json" "test_timing=$TEST_TEMP_DIR/t2/artifacts/test-timing.log"
set +e; g_out="$(_ZB_TEST_TIMER_DIR="$TD" ZBUILD_NEGCTL_TIMEOUT=60 ZBUILD_TEST_FILE_TIMEOUT=900 ZBUILD_NEGCTL_TIMING_LOG="" ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/si-2142.json" _build_guard_false_completion "tests/unit/slow-red-test.sh" "$REPO" 2>/dev/null)"; g_rc=$?; set -e
assert_eq "[#2142] a file measured through the test_timing input runs under 3 x its measurement" "300" "$(_seen slow-red-test.sh)"
assert_eq "[#2142] a measured slow red file (via test_timing input) is reported red" "tests/unit/slow-red-test.sh" "$g_out"
# review on PR #2147: the case above passes on the floor alone. What the
# measurement buys is a TIGHTER bound: a file measured at 1 s that now hangs
# is killed at 3x its measurement, not held to the ceiling. The file records its
# armed limit, then hangs; the limit is fired.
printf '#!/usr/bin/env bash\na="$(cat "%s/dir")/build-check.armed"\nfor _i in {1..400}; do [[ -e "$a" ]] && break; sleep 0.05; done\ncp "$a" "%s/hang.seen"; : > "%s/hang.started"\nexec sleep 600\n' "$TD" "$TD" "$TD" > "$REPO/tests/unit/hang-test.sh"
chmod +x "$REPO/tests/unit/hang-test.sh"
printf 'file 100000 %s/tests/unit/hang-test.sh\n' "$REPO" > "$TEST_TEMP_DIR/t3/artifacts/test-timing.log"
zb_test_stage_index "$TEST_TEMP_DIR/si-2142b.json" "test_timing=$TEST_TEMP_DIR/t3/artifacts/test-timing.log"
# The test file runs in a scrubbed environment: it is told the timer folder.
_h() { printf '%s' "$_ZB_TEST_TIMER_DIR" > "$TD/dir"; ZBUILD_NEGCTL_TIMEOUT=60 ZBUILD_TEST_FILE_TIMEOUT=900 ZBUILD_NEGCTL_TIMING_LOG="" ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/si-2142b.json" _build_guard_false_completion "tests/unit/hang-test.sh" "$REPO" > "$TD/h.out" 2>/dev/null; }
set +e; zb_test_run_firing "$TD/hang.started" build-check _h; h_rc=$?; set -e
h_out="$(cat "$TD/h.out" 2>/dev/null)"
assert_eq "[#2142] a measured file that hangs is bounded by 3x its measurement, not the ceiling" "300" "$(_seen hang)"
assert_eq "[#2142] …and a kill at the bound is UNKNOWN, not red (rc 0, nothing reported; not 124/125 from the test)" "0|" "${h_rc}|${h_out}"
assert_eq "[#2142] the probe leaves no ZBUILD_NEGCTL_TIMING_LOG behind in the caller's environment" "" "${ZBUILD_NEGCTL_TIMING_LOG:-}"
# Declared inputs are retired (ADR-067 §1, amended 2026-10-12): build reads
# test_timing from the index of every stage's latest output, undeclared.
assert_eq "[#2142] build declares no inputs: — test_timing comes from the index of every output" "" \
    "$(grep -E '^inputs:' "$REPO_ROOT/config/stages/build.yaml" || true)"

cleanup_test_env

print_test_results
exit $((FAIL > 0))
