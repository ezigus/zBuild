#!/usr/bin/env bash
# Tests: a run stopped before its end is interrupted, never a result (#1660,
# ADR-078 §5).
# [SPEC-3] a run killed by SIGKILL (137) is interrupted in the reachability
# gate, as in the negctl gate.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# _design <repo> <records> — design's records for the run on <repo>, by design's
# own reply path (#2678), kept beside the repo (never in its working tree).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design() { zb_test_design "$TEST_TEMP_DIR/designs/${1##*/}" "$2" > /dev/null || echo "fixture: design refused the records for ${1##*/}" >&2; }
# shellcheck source=../../scripts/lib/acceptance-reachability.sh
source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh"

print_test_header "acceptance reachability — rc=137 timeout classification (#1660)"
setup_test_env "acceptance-reachability-kill"

# ── REACH-KILL-1: [SPEC-3] the exit codes of a stopped run ───────────────────
# A run of the test files that exits 124 (its timer), 137 (SIGKILL, from -k or
# an OOM kill) or 143 (SIGTERM) was stopped before its end: interrupted (rc 2),
# never read as a result. An ordinary exit is not.
GIT="$(command -v git)"
REPO_RC="$(setup_git_temp_repo reach-repo-rc)"
zb_fixture_repo_tests "$REPO_RC"   # its test commands (ADR-078 §5)
mkdir -p "$REPO_RC/tests"; printf '#!/usr/bin/env bash\n# [DSSPEC-1] x\nexit 0\n' > "$REPO_RC/tests/x-test.sh"
_cfg_rc="$(cat "$REPO_RC/.zbuild/config.yaml")"
# _run_rc <rc> — the rc of a run whose run_some exits <rc>.
_run_rc() {
    printf '%s\n' "$_cfg_rc" | sed "s|^  run_some: .*|  run_some: bash -c 'exit $1' {files}|" > "$REPO_RC/.zbuild/config.yaml"
    zb_repo_tests_load "$REPO_RC"
    local rc=0; acceptance_spec_run "$REPO_RC" "$TEST_TEMP_DIR/rc.lines" "" 60 tests/x-test.sh || rc=$?
    printf '%s' "$rc"
}
assert_eq "[SPEC-3] a run that exits 137 (SIGKILL) is interrupted" "2" "$(_run_rc 137)"
assert_eq "REACH-GUARD: a run that exits 124 (its timer) is interrupted" "2" "$(_run_rc 124)"
assert_eq "REACH-GUARD: a run that exits 143 (SIGTERM) is interrupted" "2" "$(_run_rc 143)"
assert_eq "REACH-GUARD: a run that exits 1 is not interrupted" "no" "$([[ "$(_run_rc 1)" == 2 ]] && echo yes || echo no)"
printf '%s\n' "$_cfg_rc" > "$REPO_RC/.zbuild/config.yaml"

# ── REACH-KILL-2: [SPEC-3] rc=137 end-to-end through acceptance_reachability_check
# A run killed by SIGKILL, reverted and at HEAD alike, must not read as "no
# flip" → REACHABILITY FAIL inert_wiring: a correct change condemned by an
# infrastructure kill. It surfaces as ERROR interrupted (non-terminal, #1188).
REPO_K="$(setup_git_temp_repo reach-repo-137)"
zb_fixture_repo_tests "$REPO_K"   # its test commands (ADR-078 §5)
(
    cd "$REPO_K"
    sed -i.bak "s|^  run_some: .*|  run_some: bash -c 'kill -KILL \\$\\$' {files}|" .zbuild/config.yaml && mv .zbuild/config.yaml.bak "$TEST_TEMP_DIR/k.bak"
    "$GIT" commit -qam "a run that is killed"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] sigkill-rc fixture\nexit 137\n' > tests/sigkill-test.sh
    chmod +x tests/sigkill-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: rc=137 fixture"
) >/dev/null 2>&1
_design "$REPO_K" $'DSSPEC: proposed — sigkill-rc fixture\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: sigkill-rc fixture\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'
set +e; OUT_K="$(acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO_K##*/}/design-output.json" "$REPO_K" 2>/dev/null)"; set -e
assert_eq "[SPEC-3] a run killed by SIGKILL → REACHABILITY ERROR interrupted:impl.sh" \
    "REACHABILITY ERROR interrupted:impl.sh" "$(grep 'impl.sh' <<<"$OUT_K")"
assert_eq "[SPEC-3] it is not condemned as inert_wiring" \
    "" "$(grep 'inert_wiring' <<<"$OUT_K")"

# ── REACH-NOPATH-1/4: [SPEC-1]/[SPEC-4] WIRING target absent from this commit's diff ─
# #1686: a target not changed here cannot flip when reverted, so inert_wiring
# (build-fixable) is the wrong signal — design named an unrelated file.
GIT_NP="$(command -v git)"
REPO_NP="$(setup_git_temp_repo reach-repo-nopath)"
zb_fixture_repo_tests "$REPO_NP"   # its test commands (ADR-078 §5)
(
    cd "$REPO_NP"
    "$GIT_NP" checkout -q -b feature
    mkdir -p .github/workflows tests
    printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
    # Testfile never mentions ci.yml — nothing can load it.
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] testfile always passes\nexit 0\n' > tests/nopath-test.sh
    chmod +x impl.sh tests/nopath-test.sh
    "$GIT_NP" add impl.sh tests/nopath-test.sh
    "$GIT_NP" commit -q -m "feat: impl only, no ci.yml change"
) >/dev/null 2>&1
_design "$REPO_NP" $'DSSPEC: proposed — wiring-not-on-path fixture\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: wiring-not-on-path fixture\n\nDSWIRE: proposed — .github/workflows/ci.yml\ntype: wiring\nfiles: .github/workflows/ci.yml'
set +e; OUT_NP="$(acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO_NP##*/}/design-output.json" "$REPO_NP" 2>/dev/null)"; set -e
assert_eq "[SPEC-1] target absent from diff → REACHABILITY FAIL wiring_not_on_path" \
    "REACHABILITY FAIL wiring_not_on_path .github/workflows/ci.yml" \
    "$(grep 'wiring_not_on_path\|ci.yml' <<<"$OUT_NP")"
assert_eq "[SPEC-4] wiring_not_on_path does NOT produce inert_wiring" \
    "" "$(grep 'inert_wiring' <<<"$OUT_NP")"

# ── REACH-NOPATH-5: [SPEC-5] genuine inert_wiring still fires when target IS in diff ─
# Guard: a target changed in this commit whose revert flips no testfile is the real
# green-but-inert case (#956) and must still route to build, not to design.
#
# KNOWN GAP (#1711): the #1664 shape — .github/workflows/test.yml WAS in PR #1680's
# diff (+9/-2) yet no shell testfile can load workflow YAML — also lands here, as
# inert_wiring. Statically it is indistinguishable from the fixture below: both are
# "a file in the diff that no test exercises". Separating them needs build to
# attempt a fix and fail, not a static rule. Tracked in #1711.
REPO_INERT="$(setup_git_temp_repo reach-repo-inert)"
zb_fixture_repo_tests "$REPO_INERT"   # its test commands (ADR-078 §5)
(
    cd "$REPO_INERT"
    "$GIT_NP" checkout -q -b feature
    mkdir -p .github/workflows tests
    # Commit BOTH impl.sh AND .github/workflows/ci.yml — ci.yml IS in the diff.
    printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
    printf 'on: [push]\njobs:\n  build:\n    runs-on: ubuntu-latest\n    steps: []\n' \
        > .github/workflows/ci.yml
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] testfile always passes — never flips\nexit 0\n' \
        > tests/inert-test.sh
    chmod +x impl.sh tests/inert-test.sh
    "$GIT_NP" add impl.sh .github/workflows/ci.yml tests/inert-test.sh
    "$GIT_NP" commit -q -m "feat: impl + ci.yml changed (wiring IS in diff)"
) >/dev/null 2>&1
_design "$REPO_INERT" $'DSSPEC: proposed — inert-wiring guard fixture\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: inert-wiring guard fixture\n\nDSWIRE: proposed — .github/workflows/ci.yml\ntype: wiring\nfiles: .github/workflows/ci.yml'
set +e; OUT_INERT="$(acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO_INERT##*/}/design-output.json" "$REPO_INERT" 2>/dev/null)"; set -e
assert_eq "[SPEC-5] target IS in diff but no flip → REACHABILITY FAIL inert_wiring (not wiring_not_on_path)" \
    "REACHABILITY FAIL inert_wiring .github/workflows/ci.yml" \
    "$(grep 'inert_wiring\|ci.yml' <<<"$OUT_INERT")"
assert_eq "[SPEC-5] wiring_not_on_path must NOT fire when target is in diff" \
    "" "$(grep 'wiring_not_on_path' <<<"$OUT_INERT")"

# ═══ #2109 — reachability says what actually happened ═══════════════════════
_mk_reach_repo() {  # <name> <testfile-body> [head-impl-body] → prints repo path
    local r; r="$(setup_git_temp_repo "$1")"
    zb_fixture_repo_tests "$r"   # its test commands (ADR-078 §5)
    (
        cd "$r"
        "$GIT" checkout -q -b feature
        mkdir -p tests
        printf '%s\n' "${3:-#!/usr/bin/env bash
my_feature() { return 0; }}" > impl.sh
        printf '%s\n' "$2" > tests/t-test.sh
        chmod +x impl.sh tests/t-test.sh
        "$GIT" add -A; "$GIT" commit -q -m "feat"
    ) >/dev/null 2>&1
    printf '%s' "$r"
}
_design1() { _design "$1" $'DSSPEC: proposed — my_feature exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: my_feature exists\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'; }

# ── [#2109-B1] red at HEAD is not_passing_at_head, never inert_wiring ─────────
# The assertion needs my_feature_v2, which HEAD does not define: the file is red
# at HEAD, so no revert can flip it. That is a build defect, not inert wiring.
REPO_B1="$(_mk_reach_repo reach-b1 '#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"; [[ -f "$impl" ]] && source "$impl"
if declare -F my_feature_v2 >/dev/null; then echo "  ✓ [DSSPEC-1] my_feature exists"; exit 0; fi
echo "  ✗ [DSSPEC-1] my_feature exists"; exit 1')"
_design1 "$REPO_B1"
set +e; OUT_B1="$(acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO_B1##*/}/design-output.json" "$REPO_B1" 2>/dev/null)"; set -e
assert_eq "[#2109-B1] a TESTFILE red at HEAD → not_passing_at_head, naming the file" \
    "REACHABILITY FAIL not_passing_at_head impl.sh tests/t-test.sh" "$OUT_B1"
assert_eq "[#2109-B1] and never inert_wiring" "" "$(grep 'inert_wiring' <<<"$OUT_B1" || true)"

# ── [#2109-B2] a test not built when reverted is a failed one ─────────────────
# Under set -e the baseline dies calling a function only HEAD defines (127): the
# runner reports the test not-built, and not-built is failed (ADR-078 §5) — the
# file is what runs the change.
REPO_B2="$(_mk_reach_repo reach-b2 '#!/usr/bin/env bash
set -e
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"; [[ -f "$impl" ]] && source "$impl"
my_feature
echo "  ✓ [DSSPEC-1] my_feature exists"')"
_design1 "$REPO_B2"
set +e; OUT_B2="$(acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO_B2##*/}/design-output.json" "$REPO_B2" 2>/dev/null)"; set -e
assert_eq "[#2109-B2] a test not built when reverted (127), passing at HEAD, is a flip" \
    "REACHABILITY PASS impl.sh" "$OUT_B2"

# ── [#2109-B4] every declared TESTFILE absent on disk → no_testfiles ──────────
REPO_B4="$(_mk_reach_repo reach-b4 '#!/usr/bin/env bash
exit 0')"
_design "$REPO_B4" $'DSSPEC: proposed — my_feature exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: my_feature exists\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'
set +e; OUT_B4="$(acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO_B4##*/}/design-output.json" "$REPO_B4" 2>/dev/null)"; set -e
assert_eq "[#2109-B4] no declared TESTFILE on disk → no_testfiles, not inert_wiring" \
    "REACHABILITY FAIL no_testfiles impl.sh" "$OUT_B4"

# ── [#2109-B5] one unrelated untagged ✗ does not hide a tagged flip ───────────
# [SPEC-1] is ✓ at HEAD and ✗ reverted (a real flip); an untagged assertion is ✗
# in both. Per-file rc says "red at HEAD"; per-SPEC evidence says load-bearing.
REPO_B5="$(_mk_reach_repo reach-b5 '#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"; [[ -f "$impl" ]] && source "$impl"
if declare -F my_feature >/dev/null; then echo "  ✓ [DSSPEC-1] my_feature exists"; else echo "  ✗ [DSSPEC-1] my_feature exists"; fi
echo "  ✗ unrelated legacy assertion"
exit 1')"
_design1 "$REPO_B5"
set +e; OUT_B5="$(acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO_B5##*/}/design-output.json" "$REPO_B5" 2>/dev/null)"; set -e
assert_eq "[#2109-B5] a tagged ✓→✗ flip is PASS even when an untagged line is ✗ in both runs" \
    "REACHABILITY PASS impl.sh" "$OUT_B5"

# ── [#2429-R3] a target that is also a TESTFILE stays at the merge-base ───────
# The TESTFILE overlay used to copy HEAD's version back over the reverted
# target, so the "reverted" run ran the new file and could never flip (#1951).
# Design's checks now refuse this design (WIRING_IS_TEST); this checks the
# reachability layer's own defence for a design that reaches it anyway.
REPO_TT="$(setup_git_temp_repo reach-tt)"
zb_fixture_repo_tests "$REPO_TT"   # its test commands (ADR-078 §5)
(
    cd "$REPO_TT"
    mkdir -p tests
    printf '#!/usr/bin/env bash\necho "  ✓ [DSSPEC-1] marker OLD"\n' > tests/t-test.sh
    chmod +x tests/t-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "base"
    "$GIT" checkout -q -b feature
    printf '#!/usr/bin/env bash\necho "  ✓ [DSSPEC-1] marker NEW"\n' > tests/t-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat"
) >/dev/null 2>&1
_design "$REPO_TT" $'DSSPEC: proposed — the marker is new\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the marker is new\n\nDSWIRE: proposed — tests/t-test.sh\ntype: wiring\nfiles: tests/t-test.sh'
_tt_logs="$TEST_TEMP_DIR/reach-tt-logs"
set +e; ZBUILD_NEGCTL_ARTIFACT_DIR="$_tt_logs" acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO_TT##*/}/design-output.json" "$REPO_TT" >/dev/null 2>&1; set -e
# The log holds the reverted run's result lines, then HEAD's.
_tt_rev="$(grep -m1 '\[DSSPEC-1\] marker' "$_tt_logs/reachability/reachability-tests_t-test.sh.log" 2>/dev/null || true)"
assert_contains "[#2429-R3] the reverted run sees the target's merge-base content" "$_tt_rev" "marker OLD"
assert_eq "[#2429-R3] the TESTFILE overlay does not undo the revert" "" "$(grep 'marker NEW' <<<"$_tt_rev" || true)"

cleanup_test_env
print_test_results
