#!/usr/bin/env bash
# tests/unit/acceptance-gate-stdin-test.sh — #2108
# A test file that reads stdin must not eat the gate's SPEC-id stream: every
# SPEC gets a verdict, and reachability still sees the flip.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# _design_at <records-file> <records> — design's records, by design's own reply
# path (#2678), written afresh at <records-file> (beside the repo, never in it).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design_at() { rm -f "$1"; zb_test_design "${1%/*}" "$2" > /dev/null || echo "fixture: design refused the records for $1" >&2; }
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"
# shellcheck source=../../scripts/lib/acceptance-reachability.sh
source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh"

print_test_header "acceptance gate — a stdin-reading TESTFILE does not truncate the SPEC roster (#2108)"
setup_test_env "acceptance-gate-stdin"
GIT="$(command -v git)"

REPO="$(setup_git_temp_repo gate-stdin)"   # main @ seed (baseline)
zb_fixture_repo_tests "$REPO"   # its test commands (ADR-078 §5)
(
    cd "$REPO"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nfeature_a() { return 0; }\n' > impl.sh
    # The FIRST thing the file does is drain stdin — exactly what a plugin test
    # that pipes a prompt into a mocked model does.
    cat > tests/drain-test.sh <<'EOS'
#!/usr/bin/env bash
cat >/dev/null
# #2508: the file holds each SPEC's tag, which is how it is found: [DSSPEC-1] [DSSPEC-2] [DSSPEC-3] [DSSPEC-4]
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
FAIL=0
ok() { printf '  ✓ %s\n' "$1"; }; bad() { printf '  ✗ %s\n' "$1"; FAIL=1; }
if [[ -f "$impl" ]]; then source "$impl"; fi
for n in 1 2 3 4; do
    if declare -F feature_a >/dev/null; then ok "[DSSPEC-$n] feature_a exists"; else bad "[DSSPEC-$n] feature_a exists"; fi
done
exit "$FAIL"
EOS
    chmod +x tests/drain-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: impl + stdin-draining test"
)
DM="$TEST_TEMP_DIR/designs/${REPO##*/}/design-output.json"
_design_at "$DM" $'DSSPEC: proposed — feature_a exists (1)\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists (1)\n\nDSSPEC: proposed — feature_a exists (2)\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists (2)\n\nDSSPEC: proposed — feature_a exists (3)\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists (3)\n\nDSSPEC: proposed — feature_a exists (4)\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists (4)\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'

# Bounded: before #2108 a stdin-draining TESTFILE run outside a read loop
# blocks on the engine's own stdin (a TTY locally) — a hang, not a verdict.
_TOUT=""; command -v gtimeout >/dev/null 2>&1 && _TOUT=gtimeout; [[ -z "$_TOUT" ]] && command -v timeout >/dev/null 2>&1 && _TOUT=timeout
_bounded() { if [[ -n "$_TOUT" ]]; then "$_TOUT" 60 bash -c "$1"; else bash -c "$1"; fi; }
export DM REPO REPO_ROOT
set +e; OUT="$(_bounded 'source "$REPO_ROOT/scripts/lib/helpers.sh"; source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"; acceptance_negctl_check "$DM" "$REPO"')"; RC=$?; set -e
assert_eq "[#2108] negctl completes (no hang on the caller stdin)" "not-124" "$([[ $RC -eq 124 ]] && echo 124 || echo not-124)"
n_verdicts="$(grep -c '^NEGCTL \(PASS\|FAIL\|ERROR\) ' <<<"$OUT" || true)"
assert_eq "[#2108] every SPEC gets a verdict when the TESTFILE drains stdin" "4" "$n_verdicts"
for n in 1 2 3 4; do
    assert_eq "[#2108] SPEC-$n is a valid control" "NEGCTL PASS DSSPEC-$n" "$(grep "SPEC-$n\$" <<<"$OUT" || true)"
done
assert_eq "[#2108] negctl rc=0" "0" "$RC"

set +e; ROUT="$(_bounded 'source "$REPO_ROOT/scripts/lib/helpers.sh"; source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh"; acceptance_reachability_check "$DM" "$REPO"')"; RRC=$?; set -e
assert_eq "[#2108] reachability completes (no hang on the caller stdin)" "not-124" "$([[ $RRC -eq 124 ]] && echo 124 || echo not-124)"
assert_eq "[#2108] reachability judges the WIRING target with a stdin-draining TESTFILE" \
    "REACHABILITY PASS impl.sh" "$ROUT"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
