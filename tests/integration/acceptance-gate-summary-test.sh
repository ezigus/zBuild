#!/usr/bin/env bash
# Integration: the acceptance-gate plugin (ADR-069 #922) end-to-end through its
# run hook — its NEGCTL summary lines, each enriched with its SPEC's words and
# label (#1684). Split from acceptance-gate-test.sh (ADR-065).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"

print_test_header "acceptance-gate plugin — the NEGCTL summary lines (#1684)"
setup_test_env "acceptance-gate-summary"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
GIT="$(command -v git)"

# build a repo whose `main` lacks impl and whose feature HEAD adds impl + tests
# <impl> (default impl.sh) is the non-test file the branch adds. A done-only
# design that edits production code fails as unclaimed code (#2304, ADR-069 §6),
# so the cases that pin other behaviour add docs/impl.md: the backstop does not
# count docs/ as code, and the negative control still sees a change to run against.
_build_repo() {  # _build_repo <name> <head_test_body> [<impl>]
    local name="$1" body="$2" impl="${3:-impl.sh}"
    local repo; repo="$(setup_git_temp_repo "$name")"
    zb_fixture_repo_tests "$repo"   # its test commands (ADR-078 §5)
    (
        cd "$repo"
        "$GIT" checkout -q -b feature
        mkdir -p tests "$(dirname "$impl")"
        printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > "$impl"
        printf '%s\n' "$body" > tests/feature-test.sh
        chmod +x tests/feature-test.sh "$impl"
        "$GIT" add -A; "$GIT" commit -q -m "feat"
    )
    printf '%s' "$repo"
}

# _design <repo> <records> — design's records for the run on <repo>, by design's
# own reply path (#2678), kept beside the repo (never in its working tree).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-gate}" ZBUILD_STAGE_TRY=1
_design() { zb_test_design "$TEST_TEMP_DIR/designs/${1##*/}" "$2" > /dev/null || echo "fixture: design refused the records for ${1##*/}" >&2; }

# Variant that also captures the operator summary emitted to fd 2.
# Defines template_stage_io_dests to enable summary output. Sets SUMMARY in
# addition to RC, RESULT, EVENTS.
_run_gate_with_summary() {
    local repo="$1"
    local state_dir="$repo/.zbuild-state"
    mkdir -p "$state_dir/artifacts"
    export ZBUILD_EVENTS_DIR="$state_dir/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
    export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    cp "$TEST_TEMP_DIR/designs/${repo##*/}/design-output.json" "$state_dir/artifacts/design-output.json" 2>/dev/null || true
    local _si_json="$state_dir/stage-inputs.json"
    zb_test_stage_index "$_si_json" "$state_dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$_si_json"
    unset _ZBUILD_ACCEPTANCE_GATE_LOADED
    local _sf; _sf="$(mktemp)"
    # Define stub AFTER source so it overrides the template.sh lookup-based version
    # that stage-io.sh transitively loads when the plugin is sourced.
    ( cd "$repo" && source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
          && template_stage_io_dests() { printf 'stdout\n'; } \
          && acceptance_gate_run "acceptance-gate" "$state_dir/pipeline-state.json" ) 2>"$_sf"
    RC=$?
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
    EVENTS="$ZBUILD_EVENTS_JSONL"
    SUMMARY="$(cat "$_sf")"
    rm -f "$_sf"
}

_run_gate() {  # _run_gate <repo> → sets RC, RESULT, EVENTS
    local repo="$1"
    local state_dir="$repo/.zbuild-state"
    mkdir -p "$state_dir/artifacts"
    export ZBUILD_EVENTS_DIR="$state_dir/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
    export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    cp "$TEST_TEMP_DIR/designs/${repo##*/}/design-output.json" "$state_dir/artifacts/design-output.json" 2>/dev/null || true
    local _si_json="$state_dir/stage-inputs.json"
    zb_test_stage_index "$_si_json" "$state_dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$_si_json"
    # fresh plugin load per call (guard var would block re-source)
    unset _ZBUILD_ACCEPTANCE_GATE_LOADED
    # shellcheck disable=SC1090
    ( cd "$repo" && source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
        && acceptance_gate_run "acceptance-gate" "$state_dir/pipeline-state.json" )
    RC=$?
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
    EVENTS="$ZBUILD_EVENTS_JSONL"
}

# ── S16 (#1684): NEGCTL summary lines are enriched with desc and label ─────────
# [SPEC-3] acceptance_gate_run enriches each NEGCTL PASS line with the SPEC
# description from design.md and the [SPEC-n]-tagged assertion label from
# the declared testfile.
# Also verifies <none found> appears when no [SPEC-n] tag exists in the testfile.
REPO16="$(_build_repo gate-enrich-pass '#!/usr/bin/env bash
# [DSSPEC-1] feature works as expected
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1
source "$impl"; my_feature')"
_design "$REPO16" $'DSSPEC: proposed — feature works as expected\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature works as expected\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate_with_summary "$REPO16"; set -e
assert_eq "[SPEC-3] S16: load-bearing enriched → rc=0" "0" "$RC"
assert_eq "[SPEC-3] S16: outcome=pass" "pass" "$(jq -r .outcome <<<"$RESULT")"
assert_contains "[SPEC-3] S16: summary contains SPEC desc enrichment" \
    "$SUMMARY" "design : feature works as expected"
assert_contains "[SPEC-3] S16: summary contains assertion label enrichment" \
    "$SUMMARY" "asserts: # [DSSPEC-1] feature works as expected"
# The verdict token must remain the leading content of its own line — parsers
# (and acceptance-gate-quiet-test.sh's one-NEGCTL-line-per-SPEC count) key on it.
assert_eq "[SPEC-3] S16: verdict token still leads its line" \
    "1" "$(printf '%s\n' "$SUMMARY" | grep -c '^ *NEGCTL PASS DSSPEC-1$')"
# #1684: the pairing must outlive the run. The fd-2 emit is ephemeral and
# io-gated; without the artifact no lens and no post-hoc audit can ever see it.
assert_eq "[SPEC-3] S16: summary persisted to an artifact" \
    "1" "$([[ -f "$REPO16/.zbuild-state/artifacts/acceptance-summary.txt" ]] && echo 1 || echo 0)"
assert_contains "[SPEC-3] S16: persisted artifact carries the design/asserts pair" \
    "$(cat "$REPO16/.zbuild-state/artifacts/acceptance-summary.txt" 2>/dev/null)" \
    "asserts: # [DSSPEC-1] feature works as expected"

# ── S16e (#2856, ADR-069 §4): a SPEC with two tagged assertions shows both ─────
REPO17="$(_build_repo gate-enrich-two '#!/usr/bin/env bash
# [DSSPEC-1] feature works as expected
# [DSSPEC-1] the alert step is there
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1
source "$impl"; my_feature')"
_design "$REPO17" $'DSSPEC: proposed — feature works as expected\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature works as expected\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate_with_summary "$REPO17"; set -e
assert_contains "[#2856/AS2] S16e: the first tagged assertion is shown" "$SUMMARY" "asserts: # [DSSPEC-1] feature works as expected"
assert_contains "[#2856/AS2] S16e: ...and the second, on its own asserts: line" "$SUMMARY" "asserts: # [DSSPEC-1] the alert step is there"

# (S16c, a SPEC with no description text: design's take refuses a record with
#  no words, so none reaches the gate.)

# Verify <none found> when the testfile has no [SPEC-n] tag.
# A done SPEC is not run on the old code, but since #2517 it needs its tagged
# test like every requirement: with none, the gate refuses it.
REPO16B="$(_build_repo gate-enrich-nolabel '#!/usr/bin/env bash
# no spec tag in this file
exit 0' docs/impl.md)"
_design "$REPO16B" $'DSSPEC: proposed — some invariant\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: docs/impl.md | my_feature() { return 0; }\nparts: When: it runs\nparts: Then: some invariant\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate_with_summary "$REPO16B"; set -e
assert_eq "[SPEC-3] S16b: done SPEC with no tagged test → rc=1 (#2517)" "1" "$RC"
assert_contains "[SPEC-3] S16b: summary shows <none found> when no assertion tag" \
    "$SUMMARY" "<none found>"

# ── S16d (#1684): the FAIL line is enriched too, and still classified as FAIL ──
# The enrichment branch is shared by PASS/FAIL/SKIP, but only PASS and SKIP were
# driven end-to-end. A FAIL line is the one where enrichment could do real damage:
# `case "$line"` downstream classifies the failure, and it must keep matching on
# the ORIGINAL line, not the enriched one, or a tautology stops being recorded.
REPO16D="$(_build_repo gate-enrich-fail '#!/usr/bin/env bash
# [DSSPEC-1] always true
exit 0')"
_design "$REPO16D" $'DSSPEC: proposed — this assertion is tautological and must be caught\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: this assertion is tautological and must be caught\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate_with_summary "$REPO16D"; set -e
assert_eq "[SPEC-3] S16d: tautological SPEC → rc=1" "1" "$RC"
assert_eq "[SPEC-3] S16d: outcome=fail (enrichment did not break classification)" \
    "fail" "$(jq -r .outcome <<<"$RESULT")"
assert_event_emitted "[SPEC-3] S16d: tautology still recorded" \
    "$EVENTS" "acceptance.gate.tautology"
assert_eq "[SPEC-3] S16d: FAIL verdict token still leads its own line" \
    "1" "$(printf '%s\n' "$SUMMARY" | grep -c '^ *NEGCTL FAIL DSSPEC-1 tautology$')"
assert_contains "[SPEC-3] S16d: FAIL line carries the design text" \
    "$SUMMARY" "design : this assertion is tautological and must be caught"
assert_contains "[SPEC-3] S16d: FAIL line carries the asserted label" \
    "$SUMMARY" "asserts: # [DSSPEC-1] always true"

# ── S17 [SPEC-1]: a timed-out run's NEGCTL ERROR line is enriched with desc and label ─
# A test that times out previously appeared as a bare ERROR line with no pairing.
# After this change the operator sees the design description and assertion label
# below it — the same enrichment PASS/FAIL/SKIP lines already carry.
if command -v timeout >/dev/null 2>&1; then
    REPO17="$(_build_repo gate-timeout-enrich "#!/usr/bin/env bash
# [DSSPEC-1] slow feature that times out
: > '$TEST_TEMP_DIR/s17-hung'
exec sleep 600")"
    _design "$REPO17" $'DSSPEC: proposed — slow feature that times out\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: slow feature that times out\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
    # Each run's limit (`acceptance`) is fired once the test hangs: the negative
    # control's base and head, then the reachability check's two.
    export ZBUILD_NEGCTL_TIMEOUT=600
    _s17() { _run_gate_with_summary "$REPO17"; printf '%s' "$SUMMARY" > "$TEST_TEMP_DIR/s17.summary"; return "$RC"; }
    set +e; zb_test_run_firing "$TEST_TEMP_DIR/s17-hung" acceptance,acceptance,acceptance,acceptance _s17; RC=$?; set -e
    unset ZBUILD_NEGCTL_TIMEOUT
    SUMMARY="$(cat "$TEST_TEMP_DIR/s17.summary" 2>/dev/null)"
    assert_eq "[SPEC-1] S17: timeout → rc=0 (#2368: does not block; not the test's bound 124, nor a missed fire 125)" "0" "$RC"
    assert_contains "[SPEC-1] S17: summary contains ERROR timeout line" \
        "$SUMMARY" "NEGCTL ERROR interrupted:DSSPEC-1"
    assert_contains "[SPEC-1] S17: timeout line carries design enrichment" \
        "$SUMMARY" "design : slow feature that times out"
    assert_contains "[SPEC-1] S17: timeout line carries assertion label" \
        "$SUMMARY" "asserts: # [DSSPEC-1] slow feature that times out"
else
    assert_pass "[SPEC-1] S17: skipped (no 'timeout' binary available)"
fi

# ── S18 [SPEC-2]: no_impl_delta path emits per-SPEC SKIP with enrichment ─────────
# When merge-base == HEAD the gate previously emitted a single bare SKIP line.
# Now it emits one NEGCTL SKIP DSSPEC-n no_impl_delta per declared SPEC, which the
# enrichment regex already matches — giving the operator the design/asserts pair.
REPO18="$(setup_git_temp_repo gate-no-impl-delta)"
zb_fixture_repo_tests "$REPO18"   # its test commands (ADR-078 §5)
(
    cd "$REPO18"
    mkdir -p tests
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] feature is implemented\nexit 0\n' \
        > tests/feature-test.sh
    chmod +x tests/feature-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "on main (no impl delta)"
)
_design "$REPO18" $'DSSPEC: proposed — feature is implemented\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature is implemented\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate_with_summary "$REPO18"; set -e
assert_eq "[SPEC-2] S18: no_impl_delta gate → rc=0" "0" "$RC"
assert_contains "[SPEC-2] S18: summary contains per-SPEC SKIP line" \
    "$SUMMARY" "NEGCTL SKIP DSSPEC-1 no_impl_delta"
assert_contains "[SPEC-2] S18: SKIP line carries design enrichment" \
    "$SUMMARY" "design : feature is implemented"

# ── S19 [SPEC-3]: no_prod_delta path emits per-SPEC SKIP with enrichment ─────────
# The no_prod_delta twin of S18. NC-K/NC-K2 prove the emitter's per-SPEC lines,
# but the acceptance criterion is about what the GATE SUMMARY renders — that the
# lines survive the plugin's enrichment pass — and only an end-to-end run shows it.
REPO19="$(setup_git_temp_repo gate-no-prod-delta)"
zb_fixture_repo_tests "$REPO19"   # its test commands (ADR-078 §5)
(
    cd "$REPO19"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] test hygiene only\nexit 0\n' \
        > tests/hygiene-test.sh
    chmod +x tests/hygiene-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "test: test-only diff"
)
_design "$REPO19" $'DSSPEC: proposed — test hygiene only\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: test hygiene only\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate_with_summary "$REPO19"; set -e
assert_eq "[SPEC-3] S19: no_prod_delta gate → rc=0" "0" "$RC"
assert_contains "[SPEC-3] S19: summary contains per-SPEC SKIP line" \
    "$SUMMARY" "NEGCTL SKIP DSSPEC-1 no_prod_delta"
assert_contains "[SPEC-3] S19: SKIP line carries design enrichment" \
    "$SUMMARY" "design : test hygiene only"
assert_contains "[SPEC-3] S19: SKIP line carries assertion label" \
    "$SUMMARY" "asserts: # [DSSPEC-1] test hygiene only"

cleanup_test_env
print_test_results
