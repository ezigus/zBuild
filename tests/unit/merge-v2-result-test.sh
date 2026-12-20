#!/usr/bin/env bash
# tests/unit/merge-v2-result-test.sh
# Contract v2 result assertions for the merge plugin (issue #1849).
# SPEC coverage:
#   [SPEC-1]  manifest provides declares output: 1; the merge stage runs the merge plugin (was role:merge_executor; ADR-054)
#   [SPEC-2]  merge/config valid_verdicts updated to [pass, error]
#   [SPEC-3]  the merge result carries output: 1, verdict=pass, disposition:complete, reason
#   [SPEC-4]  the merge result carries output: 1, verdict=pass, data.mode=pr_fallback on fallback paths
#   [SPEC-5]  the merge result carries output: 1, verdict=error, disposition, reason on error paths
#   [SPEC-6]  all exit paths return rc ∈ {0,1} — no rc=2
#   [SPEC-7]  merges only when the engine says every loop passed
#             (ZBUILD_RUN_LOOPS_PASSED=yes, #2368); constructs no
#             gate-aggregator-output.json path
#   [SPEC-29] a PR fallback whose pr_open_run fails is reported as a failure, not a pass
#   [SPEC-30] an outward action that fails (push, gh pr create, gh pr merge) reports
#             disposition=unavailable — its outcome at the remote is unknown (#1849 "Folds in")
#   [SPEC-24] tier_default:T0, no router: block
#   [SPEC-25] outputs.merge_result retains primary: true after v2 migration
#   [SPEC-28] hooks section has only run:, no cleanup:
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "merge plugin: v2 result contract (issue #1849)"
setup_test_env "merge-v2-result"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_RUN_ID="merge-v2-result-test-$$"
mkdir -p "$ZBUILD_EVENTS_DIR"
: > "$ZBUILD_EVENTS_JSONL"

# merge is code inside pr-delivery: the stage that runs it is pr (ADR-054).
MERGE_MANIFEST="$REPO_ROOT/config/stages/pr.yaml"
MERGE_MANIFEST_CODE="$REPO_ROOT/plugins/tool/pr-delivery/manifest.yaml"

# ─── SPEC-1: manifest provides declares output: 1, role ──────────────
# plugin.result is an engine-owned event (ADR-054 §"Declared events"); the
# manifest no longer declares it under provides.events (#1951/SPEC-4).
print_test_section "SPEC-1: manifest provides declares output: 1, role:merge_executor"

_prov_rc="$(awk '/^provides:/{f=1} f && /^[[:space:]]+output:[[:space:]]*[0-9]/{print $2; exit}' "$MERGE_MANIFEST_CODE" || echo '')"
assert_eq "[SPEC-1] manifest provides.output is 1 (#2754)" "1" "$_prov_rc"
assert_eq "[SPEC-1] the pr stage's file runs pr-delivery, which holds the merge code" "pr-delivery" "$(awk '/^runs:/{print $2; exit}' "$MERGE_MANIFEST")"


# ─── SPEC-2: a contract-3 stage declares no verdict words (#2366) ───────────
print_test_section "SPEC-2: no valid_verdicts (#2366)"
assert_eq "[SPEC-2] manifest declares no valid_verdicts" "0" \
    "$(grep -v '^#' "$MERGE_MANIFEST" | grep -c 'valid_verdicts' || true)"

# ─── SPEC-24: tier_default:T0, no router: block ──────────────────────────────
print_test_section "SPEC-24: tier_default:T0 with no router: block"

_td="$(grep -m1 'tier_default:' "$MERGE_MANIFEST" | awk '{print $2}' || echo '')"
assert_eq "[SPEC-24] manifest tier_default is T0" "T0" "$_td"

_has_router="$(grep -v '^#' "$MERGE_MANIFEST" | grep -c '^[[:space:]]*router:' || true)"
assert_eq "[SPEC-24] manifest has no router: block" "0" "$_has_router"

# ─── SPEC-25: outputs.merge_result retains primary: true ─────────────────────
print_test_section "SPEC-25: outputs.merge_result retains primary: true"

_has_primary="$(grep -v '^#' "$MERGE_MANIFEST" | grep -c 'primary:[[:space:]]*true' || true)"
[[ "$_has_primary" -gt 0 ]] \
    && assert_pass "[SPEC-25] manifest has primary: true on result output" \
    || assert_fail "[SPEC-25] manifest has primary: true on result output" "missing"

# ─── SPEC-28: hooks has only run:, no cleanup: ───────────────────────────────
print_test_section "SPEC-28: hooks section has only run:, no cleanup:"

_has_cleanup="$(grep -v '^#' "$MERGE_MANIFEST_CODE" | grep -c '^[[:space:]]*cleanup:' || true)"
assert_eq "[SPEC-28] manifest hooks has no cleanup:" "0" "$_has_cleanup"

_has_run="$(grep -v '^#' "$MERGE_MANIFEST_CODE" | grep -c '^[[:space:]]*run:[[:space:]]*pr_stage_run' || true)"
[[ "$_has_run" -gt 0 ]] \
    && assert_pass "[SPEC-28] manifest hooks has run: pr_stage_run" \
    || assert_fail "[SPEC-28] manifest hooks has run: pr_stage_run" "missing"

# ─── Plugin behavior setup ────────────────────────────────────────────────────
# shellcheck source=../../plugins/tool/pr-delivery/lib/merge.sh
source "$REPO_ROOT/plugins/tool/pr-delivery/lib/merge.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=pr
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"

# Every case here is a run whose review ran and flagged nothing: the engine says
# so (#2368); pr-open, on the fallback path, reads only that (#2364).
export ZBUILD_STAGE_REQUIRES_MET=yes

# _make_state <dir> [gate_verdict]
# Sets up a state dir with pipeline-state.json and optional
# gate-aggregator-output.json. Prints path to pipeline-state.json.
# #2368: the engine says whether every loop passed (ZBUILD_RUN_LOOPS_PASSED);
# a helper records the word for its gate outcome beside the state file.
_loops() { cat "$(dirname "$1")/loops-passed" 2>/dev/null; }
_make_state() {
    local d="$1" gate="${2:-}"
    mkdir -p "$d/artifacts"
    printf '{"issue":1849,"branch":"zbuild/issue-1849-test"}\n' > "$d/pipeline-state.json"
    # gate-aggregator's result, by the engine's writer (#2366).
    [[ -n "$gate" ]] && \
        stage_result_write "$d/artifacts/gate-aggregator-output.json" "$gate" "gate roll-up" >/dev/null
    # The engine's index (lifecycle.sh exports ZBUILD_STAGE_INPUTS for every
    # dispatched stage, pr-delivery included) is the only way a declared input
    # reaches the plugin.
    zb_test_stage_index "$d/stage-inputs.json" "$d/artifacts"
    case "${gate:-}" in pass) printf yes ;; "") : ;; *) printf no ;; esac > "$d/loops-passed"
    printf '%s/pipeline-state.json' "$d"
}

# _mk_mocks <bindir> <branch> [push_rc] [create_rc]
# Creates mock git and gh executables in bindir.
# push_rc: exit code for git push (default 0)
# create_rc: exit code for gh pr create (default 0)
_mk_mocks() {
    local bin="$1" branch="$2" push_rc="${3:-0}" create_rc="${4:-0}"
    mkdir -p "$bin"
    cat > "$bin/git" <<GITMOCK
#!/usr/bin/env bash
cmd="\${1:-}"
[[ "\$cmd" == "-C" ]] && { shift 2; cmd="\${1:-}"; }
case "\$cmd" in
    rev-parse)
        [[ "\${2:-}" == "--abbrev-ref" ]] && echo "${branch}" && exit 0
        echo "abc1234"; exit 0 ;;
    checkout|fetch|config|branch|tag) exit 0 ;;
    push) [[ ${push_rc} -ne 0 ]] && echo "mock push error" >&2; exit ${push_rc} ;;
    ls-remote) echo ""; exit 0 ;;
    merge-base|symbolic-ref) echo ""; exit 0 ;;
    cat-file|show-ref) exit 0 ;;
    *) exit 0 ;;
esac
GITMOCK
    cat > "$bin/gh" <<GHMOCK
#!/usr/bin/env bash
case "\${1:-} \${2:-}" in
    "pr create") [[ ${create_rc} -ne 0 ]] && { echo "gh create error" >&2; exit ${create_rc}; }
                 echo "https://github.com/mock/repo/pull/1849"; exit 0 ;;
    "pr merge")  exit 0 ;;
    "pr list")   echo ""; exit 0 ;;
    *)           exit 0 ;;
esac
GHMOCK
    chmod +x "$bin/git" "$bin/gh"
}

# ─── SPEC-3: squash-merge success path ───────────────────────────────────────
print_test_section "SPEC-3: squash-merge success path — output: 1, verdict=pass, disposition=complete, reason"

_s3_dir="$TEST_TEMP_DIR/spec3"
_s3_sf="$(_make_state "$_s3_dir" "pass")"
_s3_art="$_s3_dir/artifacts"
_mk_mocks "$TEST_TEMP_DIR/bin3" "zbuild/issue-1849-test"

( PATH="$TEST_TEMP_DIR/bin3:$PATH" ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_s3_sf")" ZBUILD_STAGE_INPUTS="$(dirname "$_s3_sf")/stage-inputs.json" merge_run "pr" "$_s3_sf" ) >/dev/null 2>&1; _s3_rc=$?

assert_file_exists "[SPEC-3] the merge result written on success" "$_s3_art/../merge-result.json"
if [[ -f "$_s3_art/../merge-result.json" ]]; then
    assert_eq "[SPEC-3] output version is 1 (#2754)" "1" \
        "$(jq -r '.output // empty' "$_s3_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-3] outcome is pass" "pass" \
        "$(jq -r '.outcome // empty' "$_s3_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-3] no verdict or disposition field" "false" \
        "$(jq 'has("verdict") or has("disposition")' "$_s3_art/../merge-result.json" 2>/dev/null || true)"
    _s3_reason="$(jq -r '.reason // empty' "$_s3_art/../merge-result.json" 2>/dev/null || true)"
    [[ -n "$_s3_reason" ]] \
        && assert_pass "[SPEC-3] reason field is present" \
        || assert_fail "[SPEC-3] reason field is present" "absent"
fi

# ─── SPEC-4: fallback paths — output: 1, verdict=pass, data.mode=pr_fallback
print_test_section "SPEC-4: fallback paths — output: 1, verdict=pass, data.mode=pr_fallback"

# gate absent
_s4a_dir="$TEST_TEMP_DIR/spec4a"
_s4a_sf="$(_make_state "$_s4a_dir")"
_s4a_art="$_s4a_dir/artifacts"
_mk_mocks "$TEST_TEMP_DIR/bin4a" "zbuild/issue-1849-test"

( PATH="$TEST_TEMP_DIR/bin4a:$PATH" ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_s4a_sf")" ZBUILD_STAGE_INPUTS="$(dirname "$_s4a_sf")/stage-inputs.json" merge_run "pr" "$_s4a_sf" ) >/dev/null 2>&1; _s4a_rc=$?

assert_file_exists "[SPEC-4] gate-absent: the merge result written" "$_s4a_art/../merge-result.json"
if [[ -f "$_s4a_art/../merge-result.json" ]]; then
    assert_eq "[SPEC-4] gate-absent: output version is 1 (#2754)" "1" \
        "$(jq -r '.output // empty' "$_s4a_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-4] gate-absent: outcome is pass" "pass" \
        "$(jq -r '.outcome // empty' "$_s4a_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-4] gate-absent: data.mode is pr_fallback" "pr_fallback" \
        "$(jq -r '.data.mode // empty' "$_s4a_art/../merge-result.json" 2>/dev/null || true)"
fi

# gate verdict=fail
_s4b_dir="$TEST_TEMP_DIR/spec4b"
_s4b_sf="$(_make_state "$_s4b_dir" "fail")"
_s4b_art="$_s4b_dir/artifacts"
_mk_mocks "$TEST_TEMP_DIR/bin4b" "zbuild/issue-1849-test"

( PATH="$TEST_TEMP_DIR/bin4b:$PATH" ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_s4b_sf")" ZBUILD_STAGE_INPUTS="$(dirname "$_s4b_sf")/stage-inputs.json" merge_run "pr" "$_s4b_sf" ) >/dev/null 2>&1; _s4b_rc=$?

assert_file_exists "[SPEC-4] gate-fail: the merge result written" "$_s4b_art/../merge-result.json"
if [[ -f "$_s4b_art/../merge-result.json" ]]; then
    assert_eq "[SPEC-4] gate-fail: output version is 1 (#2754)" "1" \
        "$(jq -r '.output // empty' "$_s4b_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-4] gate-fail: outcome is pass" "pass" \
        "$(jq -r '.outcome // empty' "$_s4b_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-4] gate-fail: data.mode is pr_fallback" "pr_fallback" \
        "$(jq -r '.data.mode // empty' "$_s4b_art/../merge-result.json" 2>/dev/null || true)"
fi

# ─── SPEC-5: error paths — output: 1, verdict=error, disposition, reason
print_test_section "SPEC-5: error paths — output: 1, verdict=error, disposition, reason"

# branch is main
_s5a_dir="$TEST_TEMP_DIR/spec5a"
_s5a_sf="$(_make_state "$_s5a_dir" "pass")"
_s5a_art="$_s5a_dir/artifacts"
_mk_mocks "$TEST_TEMP_DIR/bin5a" "main"

( PATH="$TEST_TEMP_DIR/bin5a:$PATH" ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_s5a_sf")" ZBUILD_STAGE_INPUTS="$(dirname "$_s5a_sf")/stage-inputs.json" merge_run "pr" "$_s5a_sf" ) >/dev/null 2>&1; _s5a_rc=$?

assert_file_exists "[SPEC-5] branch-is-main: the merge result written" "$_s5a_art/../merge-result.json"
if [[ -f "$_s5a_art/../merge-result.json" ]]; then
    assert_eq "[SPEC-5] branch-is-main: output version is 1 (#2754)" "1" \
        "$(jq -r '.output // empty' "$_s5a_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-5] branch-is-main: not finished: neither pass nor fail" "true" \
        "$(jq -r '(.outcome != null) and .outcome != "pass" and .outcome != "fail"' "$_s5a_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-5] branch-is-main: no verdict or disposition field" "false" \
        "$(jq 'has("verdict") or has("disposition")' "$_s5a_art/../merge-result.json" 2>/dev/null || true)"
    _s5a_rsn="$(jq -r '.reason // empty' "$_s5a_art/../merge-result.json" 2>/dev/null || true)"
    [[ -n "$_s5a_rsn" ]] \
        && assert_pass "[SPEC-5] branch-is-main: reason present" \
        || assert_fail "[SPEC-5] branch-is-main: reason present" "absent"
fi

# push failure
_s5b_dir="$TEST_TEMP_DIR/spec5b"
_s5b_sf="$(_make_state "$_s5b_dir" "pass")"
_s5b_art="$_s5b_dir/artifacts"
_mk_mocks "$TEST_TEMP_DIR/bin5b" "zbuild/issue-1849-test" 1

( PATH="$TEST_TEMP_DIR/bin5b:$PATH" ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_s5b_sf")" ZBUILD_STAGE_INPUTS="$(dirname "$_s5b_sf")/stage-inputs.json" merge_run "pr" "$_s5b_sf" ) >/dev/null 2>&1; _s5b_rc=$?

assert_file_exists "[SPEC-5] push-failure: the merge result written" "$_s5b_art/../merge-result.json"
if [[ -f "$_s5b_art/../merge-result.json" ]]; then
    assert_eq "[SPEC-5] push-failure: output version is 1 (#2754)" "1" \
        "$(jq -r '.output // empty' "$_s5b_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-5] push-failure: not finished: neither pass nor fail" "true" \
        "$(jq -r '(.outcome != null) and .outcome != "pass" and .outcome != "fail"' "$_s5b_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-5] push-failure: no verdict or disposition field" "false" \
        "$(jq 'has("verdict") or has("disposition")' "$_s5b_art/../merge-result.json" 2>/dev/null || true)"
    _s5b_rsn="$(jq -r '.reason // empty' "$_s5b_art/../merge-result.json" 2>/dev/null || true)"
    [[ -n "$_s5b_rsn" ]] \
        && assert_pass "[SPEC-5] push-failure: reason present" \
        || assert_fail "[SPEC-5] push-failure: reason present" "absent"
fi

# gh pr create failure
_s5c_dir="$TEST_TEMP_DIR/spec5c"
_s5c_sf="$(_make_state "$_s5c_dir" "pass")"
_s5c_art="$_s5c_dir/artifacts"
_mk_mocks "$TEST_TEMP_DIR/bin5c" "zbuild/issue-1849-test" 0 1

( PATH="$TEST_TEMP_DIR/bin5c:$PATH" ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_s5c_sf")" ZBUILD_STAGE_INPUTS="$(dirname "$_s5c_sf")/stage-inputs.json" merge_run "pr" "$_s5c_sf" ) >/dev/null 2>&1; _s5c_rc=$?

assert_file_exists "[SPEC-5] gh-failure: the merge result written" "$_s5c_art/../merge-result.json"
if [[ -f "$_s5c_art/../merge-result.json" ]]; then
    assert_eq "[SPEC-5] gh-failure: output version is 1 (#2754)" "1" \
        "$(jq -r '.output // empty' "$_s5c_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-5] gh-failure: not finished: neither pass nor fail" "true" \
        "$(jq -r '(.outcome != null) and .outcome != "pass" and .outcome != "fail"' "$_s5c_art/../merge-result.json" 2>/dev/null || true)"
    assert_eq "[SPEC-5] gh-failure: no verdict or disposition field" "false" \
        "$(jq 'has("verdict") or has("disposition")' "$_s5c_art/../merge-result.json" 2>/dev/null || true)"
    _s5c_rsn="$(jq -r '.reason // empty' "$_s5c_art/../merge-result.json" 2>/dev/null || true)"
    [[ -n "$_s5c_rsn" ]] \
        && assert_pass "[SPEC-5] gh-failure: reason present" \
        || assert_fail "[SPEC-5] gh-failure: reason present" "absent"
fi

# ─── SPEC-6: no exit path returns rc=2 ───────────────────────────────────────
print_test_section "SPEC-6: all exit paths return rc ∈ {0,1} — no rc=2"

assert_eq "[SPEC-6] success path rc=0" "0" "$_s3_rc"
assert_eq "[SPEC-6] gate-absent fallback rc=0" "0" "$_s4a_rc"
assert_eq "[SPEC-6] gate-fail fallback rc=0" "0" "$_s4b_rc"
assert_eq "[SPEC-6] branch-is-main error rc=1" "1" "$_s5a_rc"
assert_eq "[SPEC-6] push-failure error rc=1" "1" "$_s5b_rc"
assert_eq "[SPEC-6] gh-failure error rc=1" "1" "$_s5c_rc"

# ─── SPEC-7: the engine's word decides the merge (#2368) ─────────────────────
print_test_section "SPEC-7: merge reads ZBUILD_RUN_LOOPS_PASSED, not another stage's result"

# SPEC-7a: every loop passed → the merge path is taken.
_s7a_dir="$TEST_TEMP_DIR/spec7a"
_s7a_sf="$(_make_state "$_s7a_dir")"
_s7a_art="$_s7a_dir/artifacts"
_mk_mocks "$TEST_TEMP_DIR/bin7a" "zbuild/issue-1849-test"
( PATH="$TEST_TEMP_DIR/bin7a:$PATH" ZBUILD_RUN_LOOPS_PASSED=yes \
  merge_run "pr" "$_s7a_sf" ) >/dev/null 2>&1; _s7a_rc=$?
assert_eq "[SPEC-7] loops passed → merge path taken (not pr_fallback)" "pass merge" \
    "$(jq -r '"\(.outcome // "") \(if .data.mode == "pr_fallback" then "pr_fallback" else "merge" end)"' "$_s7a_art/../merge-result.json" 2>/dev/null)"

# SPEC-7b: the word is not set → the PR fallback, fail-closed.
_s7b_dir="$TEST_TEMP_DIR/spec7b"
_s7b_sf="$(_make_state "$_s7b_dir")"
_s7b_art="$_s7b_dir/artifacts"
_mk_mocks "$TEST_TEMP_DIR/bin7b" "zbuild/issue-1849-test"
( unset ZBUILD_RUN_LOOPS_PASSED; PATH="$TEST_TEMP_DIR/bin7b:$PATH" \
  merge_run "pr" "$_s7b_sf" ) >/dev/null 2>&1; _s7b_rc=$?
assert_eq "[SPEC-7] word not set → PR fallback" \
    "pr_fallback" "$(jq -r '.data.mode // empty' "$_s7b_art/../merge-result.json" 2>/dev/null || true)"
assert_eq "[SPEC-7] plugin.sh constructs no gate-aggregator-output.json path" "0" \
    "$(grep -v '^[[:space:]]*#' "$REPO_ROOT/plugins/tool/pr-delivery/lib/merge.sh" | grep -cF 'gate-aggregator-output.json' || true)"

# ─── #2364: merge says where its result is, for the stage that called it ────
print_test_section "#2364: merge names its result file to its caller"
_r0_dir="$TEST_TEMP_DIR/rev-file"
_r0_sf="$(_make_state "$_r0_dir")"
_mk_mocks "$TEST_TEMP_DIR/binr0" "zbuild/issue-1849-test"
_r0_named="$( PATH="$TEST_TEMP_DIR/binr0:$PATH" ZBUILD_RUN_LOOPS_PASSED=yes
    merge_run "pr" "$_r0_sf" >/dev/null 2>&1; printf '%s' "${MERGE_RESULT_FILE:-}" )"
assert_eq "[#2364] [MR1] MERGE_RESULT_FILE names the result merge wrote" "$_r0_dir/merge-result.json" "$_r0_named"
assert_file_exists "[#2364] [MR1] ...and that file is there" "$_r0_named"
_r0s="$TEST_TEMP_DIR/rev-file-scratch"; mkdir -p "$_r0s"
_r0s_named="$( PATH="$TEST_TEMP_DIR/binr0:$PATH" ZBUILD_RUN_LOOPS_PASSED=yes ZBUILD_STAGE_SCRATCH="$_r0s"
    merge_run "pr" "$_r0_sf" >/dev/null 2>&1; printf '%s' "${MERGE_RESULT_FILE:-}" )"
assert_eq "[#2364] [MR1] with the stage's scratch set, the result is a working file there (ADR-069 §9)" "$_r0s/merge-result.json" "$_r0s_named"

# ─── #2364: the review signal is the engine's word, never a file ────────────
print_test_section "#2364: merge auto-merges only when the engine says a review ran"
_r1_dir="$TEST_TEMP_DIR/rev-noword"
_r1_sf="$(_make_state "$_r1_dir")"
printf '{"schema_version":1,"verdict":"approve","summary":"ok"}\n' > "$_r1_dir/artifacts/review.json"
_mk_mocks "$TEST_TEMP_DIR/binr1" "zbuild/issue-1849-test"
( unset ZBUILD_STAGE_REQUIRES_MET; PATH="$TEST_TEMP_DIR/binr1:$PATH" ZBUILD_RUN_LOOPS_PASSED=yes \
  merge_run "pr" "$_r1_sf" ) >/dev/null 2>&1
assert_eq "[#2364] [MR1] no word that a review ran → PR fallback, whatever review.json says" "pr_fallback" \
    "$(jq -r '.data.mode // empty' "$_r1_dir/merge-result.json" 2>/dev/null || true)"

# ─── SPEC-29: PR fallback whose pr_open_run fails ─────────────────────────────
print_test_section "SPEC-29: a PR fallback that fails is reported as a failure"
_s29_dir="$TEST_TEMP_DIR/spec29"
_s29_sf="$(_make_state "$_s29_dir")"          # gate absent → fallback
_mk_mocks "$TEST_TEMP_DIR/bin29" "zbuild/issue-1849-test" 0 1   # gh pr create fails
( PATH="$TEST_TEMP_DIR/bin29:$PATH" ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_s29_dir/x")" ZBUILD_STAGE_INPUTS="$_s29_dir/stage-inputs.json" \
  merge_run "pr" "$_s29_sf" ) >/dev/null 2>&1; _s29_rc=$?
assert_eq "[SPEC-29] rc=1" "1" "$_s29_rc"
assert_eq "[SPEC-29] the merge result is not a pass" "true" \
    "$(jq -r '.outcome != "pass"' "$_s29_dir/merge-result.json" 2>/dev/null || true)"
assert_eq "[SPEC-29] …carrying pr-open's own outcome" \
    "$(jq -r '.outcome // empty' "$_s29_dir/artifacts/pr-output.json" 2>/dev/null || echo none)" \
    "$(jq -r '.outcome // empty' "$_s29_dir/merge-result.json" 2>/dev/null || true)"

# ─── SPEC-30: outward failures are `unavailable` ──────────────────────────────
print_test_section "SPEC-30: a failed outward action reports unavailable"
assert_eq "[SPEC-30] push failure → unavailable" "unavailable" \
    "$(jq -r '.outcome // empty' "$_s5b_art/../merge-result.json" 2>/dev/null || true)"
assert_eq "[SPEC-30] gh pr create failure → unavailable" "unavailable" \
    "$(jq -r '.outcome // empty' "$_s5c_art/../merge-result.json" 2>/dev/null || true)"
_s30_dir="$TEST_TEMP_DIR/spec30"
_s30_sf="$(_make_state "$_s30_dir" "pass")"
_mk_mocks "$TEST_TEMP_DIR/bin30" "zbuild/issue-1849-test"
# gh could not reach GitHub: the outcome at the remote is unknown.
sed -i.bak 's#"pr merge")  exit 0 ;;#"pr merge")  echo "error connecting to api.github.com" >\&2; exit 1 ;;#' "$TEST_TEMP_DIR/bin30/gh"
( PATH="$TEST_TEMP_DIR/bin30:$PATH" ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_s30_dir/x")" ZBUILD_STAGE_INPUTS="$_s30_dir/stage-inputs.json" \
  merge_run "pr" "$_s30_sf" ) >/dev/null 2>&1
assert_eq "[SPEC-30] gh pr merge that cannot reach GitHub → unavailable" "unavailable" \
    "$(jq -r '.outcome // empty' "$_s30_dir/merge-result.json" 2>/dev/null || true)"

# ─── R1 (#2582, ADR-054 §5): a merge GitHub refuses is the setup's ───────────
# #1764 run 44910536811: the repository has auto-merge off, so GitHub refused
# `gh pr merge --auto`. The merge code threw gh's words away and ended
# `unavailable`, which the engine read as "the model could not be reached".
print_test_section "R1: a refused gh pr merge is misconfigured, with gh's error, and keeps the PR link"
_r1m_dir="$TEST_TEMP_DIR/r1-refused"
_r1m_sf="$(_make_state "$_r1m_dir" "pass")"
_mk_mocks "$TEST_TEMP_DIR/binr1m" "zbuild/issue-1849-test"
_R1_GH_ERR='GraphQL: Auto merge is not allowed for this repository (enablePullRequestAutoMerge)'
sed -i.bak "s#\"pr merge\")  exit 0 ;;#\"pr merge\")  echo '$_R1_GH_ERR' >\\&2; exit 1 ;;#" "$TEST_TEMP_DIR/binr1m/gh"
( PATH="$TEST_TEMP_DIR/binr1m:$PATH" ZBUILD_RUN_LOOPS_PASSED=yes merge_run "pr" "$_r1m_sf" ) >/dev/null 2>&1; _r1m_rc=$?
_r1m_res="$_r1m_dir/merge-result.json"
assert_eq "[R1] rc=1" "1" "$_r1m_rc"
assert_eq "[R1] a refused merge ends misconfigured" "misconfigured" \
    "$(jq -r '.outcome // empty' "$_r1m_res" 2>/dev/null || true)"
assert_contains "[R1] its reason is gh's own error" \
    "$(jq -r '.reason // empty' "$_r1m_res" 2>/dev/null || true)" "Auto merge is not allowed for this repository"
assert_eq "[R1] the PR link is kept in its result" "https://github.com/mock/repo/pull/1849" \
    "$(jq -r '.data.pr_url // empty' "$_r1m_res" 2>/dev/null || true)"

# ─── Review round 1 (#2582): short-lived GitHub refusals stay resumable ───────
print_test_section "R1b: a rate limit, a 'try again', an outage page or no error output stays unavailable"
for _r1b in "API rate limit exceeded for installation ID 1" \
            "You have exceeded a secondary rate limit. Please wait a few minutes before you try again." \
            "GraphQL: Something went wrong while executing your query. Please try again" \
            "something went wrong" ""; do
    if _merge_gh_unreached "$_r1b"; then assert_pass "[R1b] unavailable: '${_r1b:-<no output>}'"
    else assert_fail "[R1b] unavailable: '${_r1b:-<no output>}'" "read as a refusal"; fi
done
if _merge_gh_unreached "GraphQL: Auto merge is not allowed for this repository (enablePullRequestAutoMerge)"; then
    assert_fail "[R1b] a real refusal is still a refusal" "read as unavailable"
else assert_pass "[R1b] a real refusal is still a refusal"; fi
_r1e_dir="$TEST_TEMP_DIR/r1-empty"; _r1e_sf="$(_make_state "$_r1e_dir" "pass")"
_mk_mocks "$TEST_TEMP_DIR/binr1e" "zbuild/issue-1849-test"
sed -i.bak 's#"pr merge")  exit 0 ;;#"pr merge")  exit 1 ;;#' "$TEST_TEMP_DIR/binr1e/gh"
( PATH="$TEST_TEMP_DIR/binr1e:$PATH" ZBUILD_RUN_LOOPS_PASSED=yes merge_run "pr" "$_r1e_sf" ) >/dev/null 2>&1
assert_eq "[R1b] gh pr merge failing with no output → unavailable" "unavailable" \
    "$(jq -r '.outcome // empty' "$_r1e_dir/merge-result.json" 2>/dev/null || true)"

# merge_run itself, on a short-lived refusal: the call site reads the rule.
_r1r_dir="$TEST_TEMP_DIR/r1-ratelimit"; _r1r_sf="$(_make_state "$_r1r_dir" "pass")"
_mk_mocks "$TEST_TEMP_DIR/binr1r" "zbuild/issue-1849-test"
sed -i.bak 's#"pr merge")  exit 0 ;;#"pr merge")  echo "API rate limit exceeded for installation ID 1" >\&2; exit 1 ;;#' "$TEST_TEMP_DIR/binr1r/gh"
( PATH="$TEST_TEMP_DIR/binr1r:$PATH" ZBUILD_RUN_LOOPS_PASSED=yes merge_run "pr" "$_r1r_sf" ) >/dev/null 2>&1
assert_eq "[R1b] merge_run on a rate limit → unavailable" "unavailable" \
    "$(jq -r '.outcome // empty' "$_r1r_dir/merge-result.json" 2>/dev/null || true)"
assert_contains "[R1b] ...its reason is gh's own words" \
    "$(jq -r '.reason // empty' "$_r1r_dir/merge-result.json" 2>/dev/null || true)" "API rate limit exceeded"

# ─── Teardown ─────────────────────────────────────────────────────────────────
cleanup_test_env
print_test_results
exit $((FAIL > 0))
