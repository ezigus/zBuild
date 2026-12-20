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
#     to set, before any test runs; one with {tag} and no {files} is accepted
# PS5 a name holds the issue (I<issue>_DSSPEC_1_): another issue's test of the same
#     id in the same file is not run with this one
# PS6 a file holding a SPEC's tag but no test of its name is not its test: the
#     SPEC has no test file, never a result from a run that picked nothing
# PS7 a run whose output names no test of the SPEC's name, exiting 0, is no
#     pass: at HEAD it is not passing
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
echo "test_${1:-}"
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
ISS="$(zb_test_issue)"
assert_eq "[PS1] ...under an issue, the issue first" "I${ISS}_DSSPEC_1_" "$(ZBUILD_ISSUE="$ISS" acceptance_spec_name DSSPEC-1 2>/dev/null || true)"

# ── PS2 ──────────────────────────────────────────────────────────────────────
DM="$TEST_TEMP_DIR/designs/negctl/design-output.json"
_design_at "$DM" $'DSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSSPEC: proposed — bash runs\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: bash runs\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'
set +e; OUT="$(acceptance_negctl_check "$DM" "$REPO" 2>/dev/null)"; set -e
assert_eq "[PS2] the SPEC whose own test fails on the old code is a control" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'DSSPEC-1' <<< "$OUT" || true)"
assert_eq "[PS2] its sibling in the same file, passing on the old code, is a tautology" \
    "NEGCTL FAIL DSSPEC-2 tautology" "$(grep 'DSSPEC-2' <<< "$OUT" || true)"

# ── PS3 ──────────────────────────────────────────────────────────────────────
# The SPEC red at HEAD comes first, so the check meets it before the flip.
REPO3="$(setup_git_temp_repo per-spec-reach)"
(
    cd "$REPO3"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nfeature_a() { return 0; }\n' > impl.sh
    cat > tests/three-test.sh <<'EOS'
#!/usr/bin/env bash
# [DSSPEC-1] not written yet
# [DSSPEC-2] bash runs
# [DSSPEC-3] feature_a exists
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
echo "test_${1:-}"
case "${1:-}" in
    DSSPEC_1_) false ;;
    DSSPEC_2_) true ;;
    DSSPEC_3_) [[ -f "$impl" ]] ;;
    *) exit 5 ;;
esac
EOS
    chmod +x tests/three-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: impl + one test file"
)
DR="$TEST_TEMP_DIR/designs/reach/design-output.json"
_design_at "$DR" $'DSSPEC: proposed — not written yet\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: not written yet\n\nDSSPEC: proposed — bash runs\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: bash runs\n\nDSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'
set +e; ROUT="$(acceptance_reachability_check "$DR" "$REPO3" 2>/dev/null)"; set -e
assert_contains "[PS3] a SPEC red at HEAD, met first, does not hide its sibling's flip" "$ROUT" "REACHABILITY PASS impl.sh"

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
    "ZBUILD_ACCEPTANCE_RUN_CMD must hold {tag}"
assert_eq "[PS4] ...as one failure, no SPEC's" "1" "$(jq -r '.failures | length' <<< "$RESULT")"
assert_eq "[PS4] ...before any test runs" "0" "$(wc -l < "$RAN" | tr -d ' ')"

_rcp() { local rc=0; ZBUILD_ACCEPTANCE_RUN_CMD="$1" acceptance_run_cmd_problem >/dev/null 2>&1 || rc=$?; printf '%s' "$rc"; }
assert_eq "[PS4] a command with {tag} and no {files} is accepted (rc 1: no problem)" "1" "$(_rcp 'go test ./... -run {tag}')"
assert_eq "[PS4] {tag} joined to another word is refused (rc 0: a problem)" "0" "$(_rcp 'pytest {files} -k={tag}')"
assert_contains "[PS4] the gate's failure is run_command_unusable" "$(jq -r '.failures[0] // ""' <<< "$RESULT")" "run_command_unusable:"

# ── PS5 / PS6 ────────────────────────────────────────────────────────────────
# A runner like go test -run or jest -t: it runs every test whose name holds
# the filter, and exits 0 when none does.
export ZBUILD_ISSUE="$ISS"
REPO5="$(setup_git_temp_repo per-spec-names)"
(
    cd "$REPO5"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nfeature_a() { return 0; }\n' > impl.sh
    cat > tests/names-test.sh <<'EOS'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
# [#ISSUE/DSSPEC-1] feature_a exists
test_IISSUE_DSSPEC_1_feature() { [[ -f "$impl" ]]; }
# an earlier issue's test of the same id, red
test_I3_DSSPEC_1_old() { false; }
# [#ISSUE/DSSPEC-2] only a comment holds it: no test is named for it
rc=0
for t in $(declare -F | awk '{print $3}'); do
    [[ "$t" == *"${1:-}"* ]] || continue
    echo "$t"; "$t" || rc=1
done
exit "$rc"
EOS
    sed -i.bak "s/ISSUE/$ISS/g" tests/names-test.sh && mv tests/names-test.sh.bak "$TEST_TEMP_DIR/"
    chmod +x tests/names-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: impl + named tests"
)
DM5="$TEST_TEMP_DIR/designs/names/design-output.json"
_design_at "$DM5" $'DSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSSPEC: proposed — named nowhere\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: named nowhere\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'
set +e; OUT5="$(acceptance_negctl_check "$DM5" "$REPO5" 2>/dev/null)"; set -e
assert_eq "[PS5] another issue's red test of the same id is not run with this one" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'DSSPEC-1' <<< "$OUT5" || true)"
assert_eq "[PS6] a file with the tag but no test of the SPEC's name: no test file" \
    "NEGCTL FAIL DSSPEC-2 no_testfile" "$(grep 'DSSPEC-2' <<< "$OUT5" || true)"
unset ZBUILD_ISSUE

# ── PS7 ──────────────────────────────────────────────────────────────────────
# The name sits only in a comment; the runner picks no test and exits 0.
REPO7="$(setup_git_temp_repo per-spec-silent)"
(
    cd "$REPO7"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nfeature_a() { return 0; }\n' > impl.sh
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] feature_a exists\n# test DSSPEC_1_: still to be written\nexit 0\n' > tests/silent-test.sh
    chmod +x tests/silent-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: impl + a test file with no test"
)
DM7="$TEST_TEMP_DIR/designs/silent/design-output.json"
_design_at "$DM7" $'DSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'
set +e; OUT7="$(acceptance_negctl_check "$DM7" "$REPO7" 2>/dev/null)"; set -e
assert_eq "[PS7] a run naming no test of the SPEC is no pass on either side" \
    "NEGCTL FAIL DSSPEC-1 not_passing_at_head" "$(grep 'DSSPEC-1' <<< "$OUT7" || true)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
