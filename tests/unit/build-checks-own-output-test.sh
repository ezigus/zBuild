#!/usr/bin/env bash
# tests/unit/build-checks-own-output-test.sh — build checks its own change for
# secrets and goes back to its model with what it finds (#2371, ADR-069, ADR-068).
#
# Why: a check that reads one stage's output belongs to that stage. The scan
# that was the secret-scan stage runs inside build, over the change build made.
# A secret found goes back to build's model, with where it is (never the value),
# #2460: build no longer re-asks itself. A secret ends the try `unusable` with
# where it is, and the engine runs build again (its template's retry:).
#
# K1 [change] (#2460) a secret ends the try `unusable` after one pass, the
#             result naming where it is (file and line, never the value)
# K2 [change] (#2460) build runs no rounds of its own
# K3 [guard]  a clean change takes one pass
# K4 [change] (#2460) build's manifest sets no rounds; its template gives the engine retries
# K5 [change] secret-scan is no longer a stage, and the build loop requires
#             build to pass
# K6 [change] (#2677) each secret is a record of build's naming the code, never
#             a findings list in build-output.json
# K7 [change] (#2677) build's other checks, run to the end, close no secret's
#             record; the secret check closes it once a try's change holds it no more
# K8 [change] (#2677) a try already broken by a records write it could not make
#             keeps that outcome and its reason: the secret check does not
#             write over it
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "build checks its own change for secrets (#2371)"
setup_test_env "build-checks-own-output"

# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
export ZBUILD_RUN_ID="build-own-check-$$"

SECRET='aws_key = "AKIAABCDEFGHIJKLMNOP"'
# One build pass: pass n commits ${PASSES[n-1]} as src/app.sh, keeps the prompt
# it was given, and writes a passing result.
PASSES=()
_build_stage_run_inner() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/passes" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/passes"
    printf '%s' "${_BUILD_CHECK_FOUND:-}" > "$TEST_TEMP_DIR/found-$n"
    printf '%s\n' "${PASSES[$((n - 1))]:-${PASSES[${#PASSES[@]}-1]}}" > "$R/src/app.sh"
    git -C "$R" add -A >/dev/null 2>&1; git -C "$R" commit -qm "pass $n" >/dev/null 2>&1
    # As build does: a change record for the file it changed (what a finding about it is about).
    [[ -s "$4" ]] || zb_test_change_record "$5" src/app.sh > /dev/null
    # Its verdict, ahead of its records (#2754). A records write that failed
    # (as the summary's would): broken, and why.
    if [[ -n "${FAKE_REC_FAIL:-}" ]]; then _BUILD_REC_FAIL="$FAKE_REC_FAIL"; stage_result_write "$4" broken "$FAKE_REC_FAIL" '{"schema_version":4,"files_changed_count":1}' >/dev/null 2>&1
    else _BUILD_REC_FAIL=""; stage_result_write "$4" pass "built" '{"schema_version":4,"files_changed_count":1}' >/dev/null 2>&1; fi
    return 0
}

_run() {
    rm -rf "$TEST_TEMP_DIR/run" "$TEST_TEMP_DIR"/passes "$TEST_TEMP_DIR"/found-*
    local d="$TEST_TEMP_DIR/run"; R="$d/repo"; A="$d/state/artifacts"
    mkdir -p "$A" "$R/src"
    ( cd "$R" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
        && printf 'seed\n' > README && git add -A && git commit -q -m seed \
        && git checkout -q -b zbuild/issue-1 ) >/dev/null 2>&1
    export ZBUILD_REPO_ROOT="$R" ZBUILD_EVENTS_JSONL="$d/events.jsonl"
    _build_stage_run_checked "$d/state/scope.md" "$A/plan.json" "$A/diff.patch" "$A/build-output.json" "$A" >/dev/null 2>&1
    RC=$?
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$A/build-output.json" 2>/dev/null || echo MISSING)"
    # #2677: build's own findings are its open records.
    FINDINGS="$(jq -r '.records[]? | select(.state == "open") | .text' "$A/build-output.json" 2>/dev/null || true)"
    N="$(cat "$TEST_TEMP_DIR/passes" 2>/dev/null || echo 0)"
}

# ── K1 ───────────────────────────────────────────────────────────────────────
PASSES=("$SECRET" 'aws_key="${AWS_KEY:?}"')
_run
assert_eq "[K1] a secret ends the try after one pass" "1" "$N"
assert_eq "[K1] ...unusable, for the engine to run build again" "unusable" "$OUTCOME"
assert_eq "[K1] ...rc 1" "1" "$RC"
assert_contains "[K1] the result names where it is" "$FINDINGS" "src/app.sh:1"
assert_eq "[K1] ...never the value" "0" "$(grep -c 'AKIAABCDEFGHIJKLMNOP' "$A/build-output.json" || true)"
assert_eq "[K1] ...never the value, in the records either" "0" "$(grep -c 'AKIAABCDEFGHIJKLMNOP' "$A/build-output.json" || true)"

# ── K6 / K7 ──────────────────────────────────────────────────────────────────
_sec() { jq -r '[.records[]? | select(.text | contains("src/app.sh:1"))][0] | "\(.state)|\(.fields.fix // "")"' "$A/build-output.json" 2>/dev/null; }
assert_eq "[K6] the secret is an open record of build's naming the code" "open|change" "$(_sec)"
assert_eq "[K6] ...never a findings list in build-output.json" "null" "$(jq -c '.data.findings' "$A/build-output.json" 2>/dev/null)"
_build_records_set "$A" all "[]" >/dev/null 2>&1
assert_eq "[K7] build's other checks, run to the end, do not close it" "open|change" "$(_sec)"
_build_stage_run_checked "$TEST_TEMP_DIR/run/state/scope.md" "$A/plan.json" "$A/diff.patch" "$A/build-output.json" "$A" >/dev/null 2>&1
assert_eq "[K7] the next try's change holds it no more: the secret check closes it" "closed|change" "$(_sec)"

# ── K8 ───────────────────────────────────────────────────────────────────────
PASSES=("$SECRET")
FAKE_REC_FAIL="build's records could not be written: test-output.json is not a records file" _run
assert_eq "[K8] a try broken by its records write stays broken" "broken" "$OUTCOME"
assert_contains "[K8] ...with its reason" "$(jq -r '.reason // ""' "$A/build-output.json" 2>/dev/null)" "test-output.json is not a records file"

# ── K2 ───────────────────────────────────────────────────────────────────────
assert_eq "[K2] build no longer re-asks itself" "0" \
    "$(grep -c '_BUILD_CHECK_FOUND\|check_rounds' "$REPO_ROOT/plugins/agent/build/lib/secrets.sh" "$REPO_ROOT/plugins/agent/build/plugin.sh" | awk -F: '{s+=$2} END {print s+0}')"

# ── K3 ───────────────────────────────────────────────────────────────────────
PASSES=('echo hello')
_run
assert_eq "[K3] a clean change takes one pass" "1" "$N"
assert_eq "[K3] ...and passes" "pass" "$OUTCOME"

# ── K4 / K5 ──────────────────────────────────────────────────────────────────
assert_eq "[K4] build's manifest sets no rounds of its own" "" \
    "$(yaml_get "$REPO_ROOT/config/stages/build.yaml" config.check_rounds 2>/dev/null)"
assert_eq "[K4] simple.yaml gives build the engine's retries (retry: 2)" "2" \
    "$(awk '/^build:/{f=1;next} /^[a-z_-]+:/{f=0} f && /^  retry:/{print $2}' "$REPO_ROOT/config/templates/simple.yaml")"
assert_eq "[K5] secret-scan is no longer a plugin" "absent" \
    "$([[ -d "$REPO_ROOT/plugins/tool/secret-scan" ]] && echo present || echo absent)"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1
_req=" "
_lv0=(); _tpl_flow_leaves_v _lv0 build_test_cycle; _req+="${_lv0[*]} "
# Audit C1: the loop ends when nothing open waits on a stage in it, so build's
# open findings hold it while build is one of its stages.
assert_contains "[K5] build is a stage of the build loop" "$_req" " build "
assert_eq "[K5] ...nor in a template" "0" "$(grep -c 'secret-scan' "$REPO_ROOT"/config/templates/*.yaml | awk -F: '{s+=$2} END {print s+0}')"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
