#!/usr/bin/env bash
# Tests (#2163): no plugin knows about another plugin — the engine derives
# obligations and permissions from declared data.
#
# SPEC-1 [change]: the STAGE SUMMARIES heading is the same for every failing
#   stage whatever it declares (#2271: no fault classes, no routing) — its
#   findings, to answer — and every body stays visible.
# SPEC-2 [change]: the build prompt's acceptance section names no other stage;
#   it states the paths that are read-only for THIS stage.
# SPEC-3 [change]: the spawn deny rule is rendered with an absolute path in
#   Claude Code's syntax — `Edit(//…)` — a single leading `/` is project-relative
#   and matches nothing (why the builder could edit the testfile every run).
# SPEC-4 [change]: the gate's tautology finding states the fact, not a remedy
#   addressed to someone ("passes at the baseline, so it asserts no change").
# SPEC-5 [change]: an integrity violation is restorable — test-author's record
#   keeps a copy of each authored testfile, and the build stage restores a
#   modified one from that copy before it starts (the build owns repo writes);
#   assertion-integrity's finding says so.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "stage boundaries — obligations and permissions come from data, not from naming stages (#2163)"
setup_test_env "stage-boundaries"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

# ─── SPEC-1: one heading for every failing stage (#2271) ────────────────────
print_test_section "SPEC-1: every failing stage gets the same heading"
# shellcheck disable=SC1091
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
PROOT="$TEST_TEMP_DIR/plugins"; STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"
mkdir -p "$PROOT/tool/sb-gate" "$PROOT/tool/sb-test" "$ART"
for g in sb-gate sb-test; do
cat > "$PROOT/tool/$g/manifest.yaml" <<EOF
id: $g
name: $g
kind: tool
version: 0.0.1
convergence: gate
hooks:
  run: ${g//-/_}_run
inputs: []
outputs:
  - id: ${g//-/_}_result
    path: \${artifact_dir}/$g-result.json
    type: json
    required: true
    primary: true
  - id: ${g//-/_}_detail
    path: \${artifact_dir}/$g-detail.txt
    type: text
    required: false
    summary: true
EOF
zb_test_stage_of "$PROOT/tool/$g/manifest.yaml"
done
_TPL_STAGES=(sb-gate sb-test)
printf '{"schema_version":1,"run_id":"sb","stage_statuses":{"sb-gate":"failed","sb-test":"failed"},"stage_verdicts":{"sb-gate":"fail","sb-test":"fail"}}\n' > "$STATE/pipeline-state.json"
printf 'SPEC-21 passes at the baseline\n' > "$ART/sb-gate-detail.txt"
printf 'integration: TIMEOUT tests/x-test.sh\n' > "$ART/sb-test-detail.txt"
printf '{"result_contract":3,"outcome":"fail","reason":"x","fault":"specification"}\n' > "$ART/sb-gate-result.json"
printf '{"result_contract":3,"outcome":"fail","reason":"1 of 2 tests failed"}\n' > "$ART/sb-test-result.json"
_blk="$(zb_test_previous_work "$STATE/pipeline-state.json" "$PROOT" 2>/dev/null || true)"
_gate_head="$(grep -E '^### sb-gate' <<< "$_blk" || true)"
_test_head="$(grep -E '^### sb-test' <<< "$_blk" || true)"
assert_contains "[SPEC-1] a stage that still writes a fault gets the common heading" "$_gate_head" "(verdict: fail)"
assert_contains "[SPEC-1] …and its body is still visible (stages see everything)" "$_blk" "SPEC-21 passes at the baseline"
assert_contains "[SPEC-1] a failure with no fault gets the same heading" "$_test_head" "(verdict: fail)"

# ─── SPEC-2: the build prompt names no other stage ───────────────────────────
print_test_section "SPEC-2: the build prompt states read-only paths, names no stage"
# shellcheck disable=SC1091
source "$REPO_ROOT/plugins/agent/build/lib/prompt.sh" 2>/dev/null || true
if declare -F _build_compose_prompt_body >/dev/null 2>&1; then
    P="$TEST_TEMP_DIR/prompt.txt"
    _build_compose_prompt_body "$P" "# task" "plan" "instructions" "" $'tests/unit/a-test.sh\ntests/unit/b-test.sh' $'SPEC-1\nSPEC-2' 1 >/dev/null 2>&1 || true
    _pt="$(cat "$P" 2>/dev/null)"
    assert_contains "[SPEC-2] the prompt states the paths are read-only for this stage" "$_pt" "read-only for this stage"
    if grep -qi 'author stage' <<< "$_pt"; then assert_fail "[SPEC-2] the prompt names no other stage" "mentions the author stage"; else assert_pass "[SPEC-2] the prompt names no other stage"; fi
    assert_contains "[SPEC-2] the listed paths are there" "$_pt" "tests/unit/b-test.sh"
    # #2506: fix the code — unless the test fails the same way without the change.
    assert_contains "[SPEC-2] a failing assertion still means fix the code" "$_pt" "When an assertion fails, fix your code."
else
    assert_fail "[SPEC-2] _build_compose_prompt_body is defined" "missing"
fi

# ─── SPEC-3: the deny rule is absolute in Claude Code's syntax ───────────────
print_test_section "SPEC-3: Edit(//abs) — a single leading slash is project-relative"
# shellcheck disable=SC1091
source "$REPO_ROOT/core/router/permissions.sh" 2>/dev/null || true
if declare -F _zbuild_build_permissions_settings >/dev/null 2>&1; then
    export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo"; mkdir -p "$ZBUILD_REPO_ROOT"
    export ZBUILD_PERMISSION_DENY_EDIT="$ZBUILD_REPO_ROOT/tests/a-test.sh"$'\n'
    export _ZBUILD_PERMISSIONS_SETTINGS_FILE="$TEST_TEMP_DIR/settings.json"
    _zbuild_build_permissions_settings >/dev/null 2>&1 || true
    _deny="$(jq -r '.permissions.deny[]?' "$_ZBUILD_PERMISSIONS_SETTINGS_FILE" 2>/dev/null || true)"
    assert_contains "[SPEC-3] the rule is rendered Edit(//<abs>)" "$_deny" "Edit(/$ZBUILD_REPO_ROOT/tests/a-test.sh)"
    if grep -qE "^Edit\(/[^/]" <<< "$_deny"; then assert_fail "[SPEC-3] no single-slash (project-relative) rule remains" "$_deny"; else assert_pass "[SPEC-3] no single-slash (project-relative) rule remains"; fi
    unset ZBUILD_PERMISSION_DENY_EDIT _ZBUILD_PERMISSIONS_SETTINGS_FILE
else
    assert_fail "[SPEC-3] _zbuild_build_permissions_settings is defined" "missing"
fi

# ─── SPEC-4: the gate states the finding, not the remedy ─────────────────────
print_test_section "SPEC-4: the tautology finding is a fact, not an instruction to someone"
# shellcheck disable=SC1091
source "$REPO_ROOT/plugins/tool/test/plugin.sh" >/dev/null 2>&1 || true
# ADR-078: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test
if declare -F _ag_build_reason >/dev/null 2>&1; then
    _r="$(_ag_build_reason "tautology:SPEC-21")"
    # #2269: the fact in plain words ("already passes on the code from before
    # this change"), not the check's vocabulary ("passes at the baseline").
    assert_contains "[SPEC-4] states the fact" "$_r" "already passes on the code from before this change"
    if grep -q 're-author' <<< "$_r"; then assert_fail "[SPEC-4] no remedy addressed to another stage" "$_r"; else assert_pass "[SPEC-4] no remedy addressed to another stage"; fi
else
    assert_fail "[SPEC-4] _ag_build_reason is defined" "missing"
fi

# ─── SPEC-5: an integrity violation is restored, not just reported ───────────
print_test_section "SPEC-5: the authored copy is kept, and the build restores a modified testfile from it"
# shellcheck disable=SC1091
source "$REPO_ROOT/plugins/agent/test-author/lib/record.sh" >/dev/null 2>&1 || true
REPO5="$TEST_TEMP_DIR/repo5"; ART5="$TEST_TEMP_DIR/art5"; mkdir -p "$REPO5/tests" "$ART5"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
ZBUILD_RUN_ID=boundaries ZBUILD_STAGE_TRY=1 zb_test_design "$ART5" $'DSBNDR: proposed — x\ntype: spec\ntag: code\nrequirements: RQBNDR-1\nparts: When: it runs\nparts: Then: x holds' > /dev/null
# #2508: the record finds the testfile by its tag, in the test folders of a repo.
printf '#!/usr/bin/env bash\n# authored\n# [DSBNDR-1] x\nexit 0\n' > "$REPO5/tests/a-test.sh"
( cd "$REPO5" && git init -q . 2>/dev/null )
assertion_integrity_record "$ART5" "$REPO5" 2>/dev/null || true
assert_file_exists "[SPEC-5] the record keeps a copy of the authored testfile" "$ART5/authored-testfiles/tests/a-test.sh"
printf '#!/usr/bin/env bash\n# MODIFIED BY BUILD\nexit 0\n' > "$REPO5/tests/a-test.sh"
export ZBUILD_REPO_ROOT="$REPO5"
# #2372: test compares the testfiles against the fingerprints an earlier
# output carries (test-author's data.testfiles), and says what happens next.
_TA5="$TEST_TEMP_DIR/run5/artifacts"; mkdir -p "$_TA5"
jq -nc '{result_contract:3, outcome:"pass", reason:"x", data:{testfiles:{"tests/a-test.sh":"0000000000000000000000000000000000000000"}}}' > "$_TA5/test-author-result.json"
zb_test_stage_index "$ART5/idx.json" "test_author_result=$_TA5/test-author-result.json"
_ai="$( source "$REPO_ROOT/plugins/tool/test/plugin.sh" >/dev/null 2>&1
       ZBUILD_STAGE_INPUTS="$ART5/idx.json" _test_assertion_fingerprints "$REPO5" >/dev/null 2>&1
       printf '%s\n' "${_TEST_FP_FINDINGS[@]}" )"
assert_contains "[SPEC-5] the finding says the file will be restored before the next build" "$_ai" "restored"
# the build stage's pre-step restores from the copy
# shellcheck disable=SC1091
source "$REPO_ROOT/plugins/agent/build/lib/summary.sh" >/dev/null 2>&1 || true
# shellcheck disable=SC1091
source "$REPO_ROOT/core/event-bus/event-bus.sh" >/dev/null 2>&1 || true
if declare -F _build_restore_authored_testfiles >/dev/null 2>&1; then
    : > "$ZBUILD_EVENTS_JSONL"
    _n="$(_build_restore_authored_testfiles "$ART5" "$REPO5" 2>/dev/null)"
    grep -q '"build.authored_testfiles.restored"' "$ZBUILD_EVENTS_JSONL" \
        && assert_pass "[SPEC-5] the restoration is an event (build.authored_testfiles.restored)" \
        || assert_fail "[SPEC-5] the restoration is an event (build.authored_testfiles.restored)" "(missing from events.jsonl)"
    assert_eq "[SPEC-5] the build restores the modified testfile to the authored bytes" "# authored" "$(sed -n 2p "$REPO5/tests/a-test.sh")"
    assert_eq "[SPEC-5] …and reports how many it restored" "1" "$_n"
    assert_eq "[SPEC-5] …an unmodified tree restores nothing" "0" "$(_build_restore_authored_testfiles "$ART5" "$REPO5" 2>/dev/null)"
else
    assert_fail "[SPEC-5] _build_restore_authored_testfiles is defined" "missing"
fi

# SPEC-6/SPEC-7 (#2180) tested routing a finding to the owner of the artifact
# it named; #2271 retired ownership routing — every stage answers each finding.

cleanup_test_env
print_test_results
exit $((FAIL > 0))
