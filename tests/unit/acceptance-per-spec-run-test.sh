#!/usr/bin/env bash
# tests/unit/acceptance-per-spec-run-test.sh — a SPEC's test result is its own
# on any repository (ADR-069 §4, §6). A repository whose tests are not zBuild's
# bash tests sets ZBUILD_ACCEPTANCE_RUN_CMD, holding {files} and {tag}: one run
# of only that SPEC's tests, whose exit code is the SPEC's result.
#
# PS1 the name form of a SPEC's id, which {tag} is replaced by: its id with "-"
#     as "_", then "_" (DSSPEC-1 → DSSPEC_1_), so DSSPEC-1 never picks DSSPEC-10
# PS2 negctl: two SPECs in one file, one failing on the old code and one not —
#     each is judged by its own run
# PS3 reachability: a file holding a SPEC red at HEAD and a SPEC that flips
#     when the wiring file is put back — the flip is seen
# PS4 the gate: a run command without {tag} stops the gate, broken, saying what
#     to set, before any test runs
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design_at() { rm -f "$1"; zb_test_design "${1%/*}" "$2" > /dev/null || echo "fixture: design refused the records for $1" >&2; }
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"
# shellcheck source=../../scripts/lib/acceptance-reachability.sh
source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh"

print_test_header "a SPEC's test result is its own, on any repository (ADR-069 §4, §6)"
setup_test_env "acceptance-per-spec-run"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
GIT="$(command -v git)"

# A test file the way a non-bash runner works: it runs only the tests whose
# name holds the filter it is given, and says nothing but its exit code. No
# ✓ or ✗ is printed. Tags sit in the file, one per line, as test-author writes.
REPO="$(setup_git_temp_repo per-spec)"   # main @ seed (the code before)
(
    cd "$REPO"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nfeature_a() { return 0; }\n' > impl.sh
    cat > tests/two-test.sh <<'EOS'
#!/usr/bin/env bash
# [DSSPEC-1] feature_a exists
# [DSSPEC-2] bash runs
# [DSSPEC-3] not written yet
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
case "${1:-}" in
    DSSPEC_1_) [[ -f "$impl" ]] ;;
    DSSPEC_2_) true ;;
    DSSPEC_3_) false ;;
    *) exit 5 ;;
esac
EOS
    chmod +x tests/two-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: impl + one test file"
)
export ZBUILD_ACCEPTANCE_RUN_CMD='bash {files} {tag}'

# ── PS1 ──────────────────────────────────────────────────────────────────────
assert_eq "[PS1] {tag} is the id's name form" "DSSPEC_1_" "$(acceptance_spec_name DSSPEC-1 2>/dev/null || true)"

# ── PS2 ──────────────────────────────────────────────────────────────────────
DM="$TEST_TEMP_DIR/designs/negctl/design-output.json"
_design_at "$DM" $'DSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSSPEC: proposed — bash runs\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: bash runs\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'
set +e; OUT="$(acceptance_negctl_check "$DM" "$REPO" 2>/dev/null)"; set -e
assert_eq "[PS2] the SPEC whose own test fails on the old code is a control" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'DSSPEC-1' <<< "$OUT" || true)"
assert_eq "[PS2] its sibling in the same file, passing on the old code, is a tautology" \
    "NEGCTL FAIL DSSPEC-2 tautology" "$(grep 'DSSPEC-2' <<< "$OUT" || true)"

# ── PS3 ──────────────────────────────────────────────────────────────────────
DR="$TEST_TEMP_DIR/designs/reach/design-output.json"
_design_at "$DR" $'DSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSSPEC: proposed — bash runs\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: bash runs\n\nDSSPEC: proposed — not written yet\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: not written yet\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'
set +e; ROUT="$(acceptance_reachability_check "$DR" "$REPO" 2>/dev/null)"; set -e
assert_contains "[PS3] a SPEC red at HEAD does not hide its sibling's flip" "$ROUT" "REACHABILITY PASS impl.sh"

# ── PS4 ──────────────────────────────────────────────────────────────────────
_run_gate() {
    local repo="$1" state_dir="$TEST_TEMP_DIR/gate-state"
    rm -rf "$state_dir"; mkdir -p "$state_dir/artifacts"
    export ZBUILD_EVENTS_JSONL="$state_dir/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    cp "$DM" "$state_dir/artifacts/design-output.json"
    zb_test_stage_index "$state_dir/stage-inputs.json" "$state_dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$state_dir/stage-inputs.json"
    # shellcheck disable=SC1090
    ( cd "$repo" && source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
        && acceptance_gate_run "acceptance-gate" "$state_dir/pipeline-state.json" ) >/dev/null 2>&1 || true
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
}
RAN="$TEST_TEMP_DIR/ran"; : > "$RAN"
printf '#!/usr/bin/env bash\necho x >> "%s"\nexec bash "$@"\n' "$RAN" > "$TEST_TEMP_DIR/runner"; chmod +x "$TEST_TEMP_DIR/runner"
ZBUILD_ACCEPTANCE_RUN_CMD="$TEST_TEMP_DIR/runner {files}" _run_gate "$REPO"
assert_eq "[PS4] a run command without {tag}: the gate is broken" "broken" "$(jq -r '.outcome // "MISSING"' <<< "$RESULT")"
assert_contains "[PS4] ...saying what to set" "$(jq -r '.reason // ""' <<< "$RESULT")" \
    "ZBUILD_ACCEPTANCE_RUN_CMD must hold {files} and {tag}"
assert_eq "[PS4] ...before any test runs" "0" "$(wc -l < "$RAN" | tr -d ' ')"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
