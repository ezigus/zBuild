#!/usr/bin/env bash
# tests/unit/doc-status-test.sh — a doc change is its own status, [doc], and has
# no test (#2525, ADR-069 §3 §4 §6 §7 §9).
#
# Why: on #1805 run 43093018140 design wrote "ADR-021 … amended with step 3.6"
# as [no-code]. Every requirement needs a test (#2517), and no requirement may
# say what a file contains (#2474): a doc change can meet only one of the two.
# Test-author's check called it "ok" in round 2 and "untestable" in round 3,
# and the run ended.
#
# D1 [change] `[doc]` is a status of its own
# D2 [change] the acceptance check does not run a [doc] requirement
# D3 [change] the acceptance check asks a [doc] requirement for no test;
#    [guard] a [no-code] one still needs one
# D4 [change] design's check accepts a [doc] requirement with no parts and no
#    evidence, does not read it for file contents, and refuses one with parts;
#    [guard] a [no-code] requirement about what a file contains is still refused
# D5 [change] issue-acceptance is told to judge a [doc] requirement by reading
#    the doc
# D6 [change] scripts/lib/acceptance-block.sh, which reads the statuses, is
#    under 500 lines (CLAUDE.md), and sourcing it alone still gives every
#    function it gave before the split
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"

print_test_header "a doc change is its own status, [doc], and has no test (#2525)"
setup_test_env "doc-status"
_test_cleanup_hook() { cleanup_test_env; }
unset ZBUILD_ISSUE 2>/dev/null || true

GIT="$(command -v git)"
REPO="$(setup_git_temp_repo doc-status)"
zb_fixture_repo_tests "$REPO"   # its test commands (ADR-078 §5)
MARK="$TEST_TEMP_DIR/ran"; mkdir -p "$MARK"
(
    cd "$REPO" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p tests docs
    printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
    printf 'The feature is described here.\n' > docs/feature.md
    cat > tests/new-test.sh <<EOF
#!/usr/bin/env bash
[[ -f "\$(dirname "\$0")/../impl.sh" ]] && echo "✓ [DSFEAT-1] works" || { echo "✗ [DSFEAT-1] works"; exit 1; }
EOF
    # A test tagged for the doc requirement, which would fail if it were run.
    cat > tests/doc-test.sh <<EOF
#!/usr/bin/env bash
: > "$MARK/doc"
echo "✗ [DSFDOC-1] x"; exit 1
EOF
    chmod +x tests/*.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feature"
) >/dev/null 2>&1

# Design's records (#2678), by design's own reply path.
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="doc-status" ZBUILD_STAGE_TRY=1
DM="$(zb_test_design "$TEST_TEMP_DIR/dm" $'DSFEAT: proposed — the feature works\ntype: spec\ntag: code\nrequirements: RQFEAT-1\nparts: When: it runs\nparts: Then: it works\n\nDSFDOC: proposed — the feature doc says how to turn the feature on\ntype: spec\ntag: doc\nrequirements: RQFEAT-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"

print_test_section "D1: [doc] is a status of its own"
assert_eq "[D1] a [doc] requirement's status is doc" "doc" "$(acceptance_spec_status "$DM" DSFDOC-1)"

print_test_section "D2: the acceptance check does not run a [doc] requirement"
OUT="$(acceptance_negctl_check "$DM" "$REPO" 2>&1)"
assert_eq "[D2] a [doc] requirement → NEGCTL SKIP SPEC-2 doc" \
    "NEGCTL SKIP DSFDOC-1 doc" "$(grep 'DSFDOC-1' <<< "$OUT" || true)"
assert_eq "[D2] ...and no test of it ran" "absent" \
    "$([[ -e "$MARK/doc" ]] && echo present || echo absent)"
assert_eq "[D2] the [code] requirement is still checked" "NEGCTL PASS DSFEAT-1" "$(grep 'DSFEAT-1' <<< "$OUT" || true)"

print_test_section "D3: a [doc] requirement needs no test; a [no-code] one still does"
CV="$TEST_TEMP_DIR/cov"; mkdir -p "$CV/tests"; "$GIT" -C "$CV" init -q
printf 'echo "[DSTAGD-1] tagged"\n' > "$CV/tests/a-test.sh"
CVD="$(zb_test_design "$TEST_TEMP_DIR/cvd" $'DSTAGD: proposed — tagged\ntype: spec\ntag: code\nrequirements: RQTAGD-1\nparts: When: it runs\nparts: Then: it is tagged\n\nDSTDOC: proposed — the doc says how to turn it on\ntype: spec\ntag: doc\nrequirements: RQTAGD-1\n\nDSRFCT: proposed — a refactor with no test\ntype: spec\ntag: no-code\nrequirements: RQTAGD-1\nparts: When: it runs\nparts: Then: it behaves as before')"
COV="$(acceptance_coverage_check "$CVD" "$CV" 2>&1 || true)"
assert_eq "[D3] only the [no-code] requirement is reported as having no test" \
    "UNTAGGED DSRFCT-1" "$(tr '\n' ' ' <<< "$COV" | sed 's/ $//')"

print_test_section "D4: design's check reads a [doc] requirement as a doc"
ROOT="$TEST_TEMP_DIR/repo"; mkdir -p "$ROOT/scripts"; : > "$ROOT/scripts/wire.sh"
export ZBUILD_REPO_ROOT="$ROOT"
_n=0
_gate() {   # <the requirement's tag> <its words> [its parts] — sets _V, the violations, one per line
    _n=$((_n + 1)); local d
    d="$(zb_test_design "$TEST_TEMP_DIR/g$_n" "$(printf 'DSWORK: proposed — it works\ntype: spec\ntag: code\nrequirements: RQWORK-1\nparts: When: it runs\nparts: Then: it is done\n\nDSDOCS: proposed — %s\ntype: spec\ntag: %s\nrequirements: RQWORK-1%s\n\nDSWIRE: proposed — wire\ntype: wiring\nfiles: scripts/wire.sh' "$2" "$1" "${3:-}")")"
    _design_checks "$d" "$ROOT" "" >/dev/null 2>&1 || true
    _V="$(printf '%s\n' ${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"})"
}
_gate doc 'docs/adr/ADR-021.md says a resume puts back what every finished stage wrote'
assert_eq "[D4] a [doc] requirement with no parts and no evidence is accepted" "" "$_V"
_gate doc 'docs/adr/ADR-021.md contains the new resume step'
assert_eq "[D4] ...and is not read for file contents: a doc is about what a file says" "" "$_V"
_gate doc 'the ADR says how a resume works' $'\nparts: When: it runs\nparts: Then: it is done'
assert_contains "[D4] a [doc] requirement with Given/When/Then is refused: no test runs it" "$_V" "DOC_HAS_PARTS DSDOCS-1"
_gate no-code 'docs/adr/ADR-021.md contains the new resume step' $'\nparts: When: it runs\nparts: Then: it holds'
assert_contains "[D4] guard: a [no-code] requirement about what a file contains is still refused" "$_V" \
    "CONTENTS_NOT_BEHAVIOUR DSDOCS-1"
assert_contains "[D4] a requirement with no status is told about [doc] too" \
    "$(zb_test_design "$TEST_TEMP_DIR/nostatus" $'DSDOCS: proposed — the ADR says how a resume works\ntype: spec\nrequirements: RQWORK-1' 2>&1 >/dev/null)" "tag: code, no-code, doc or done"

print_test_section "D5: issue-acceptance judges a [doc] requirement by reading the doc"
_J="$(zb_test_records_of issue-acceptance "$DM" 2>/dev/null)"
assert_contains "[D5] the doc requirement is in its Records, with its tag" "$(grep -F -- '- DSFDOC-1' <<< "$_J")" "the feature doc says how to turn the feature on; type: spec; tag: doc"
# shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
assert_contains "[D5] ...and its own text says how a doc change is judged" \
    "$(source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null; _ia_prompt CHANGE pass | tr -s '[:space:]' ' ')" \
    "For a doc change, read the doc on the branch: no test checks it."

print_test_section "D6: acceptance-block.sh is split under 500 lines"
for _f in "$REPO_ROOT"/scripts/lib/acceptance-block.sh "$REPO_ROOT"/scripts/lib/acceptance-run.sh "$REPO_ROOT"/scripts/lib/acceptance-testfiles.sh; do
    _lc=$(wc -l < "$_f" 2>/dev/null || echo 9999); _lc=${_lc// /}
    assert_eq "[D6] ${_f##*/} is under 500 lines" "yes" "$([[ $_lc -lt 500 ]] && echo yes || echo "no ($_lc)")"
done
_missing="$(bash -c 'source "$1/scripts/lib/acceptance-block.sh"
    for fn in acceptance_spec_status acceptance_list_wiring acceptance_spec_run acceptance_spec_result_v \
        _acceptance_file_timeout _acceptance_files_timeout _acceptance_run_cache_begin acceptance_list_supersedes \
        acceptance_spec_files_v acceptance_list_testfiles acceptance_spec_desc acceptance_list_testfiles_for_spec; do declare -F "$fn" >/dev/null || printf "%s " "$fn"; done' _ "$REPO_ROOT")"
assert_eq "[D6] sourcing acceptance-block.sh alone still gives every function" "" "$_missing"

print_test_results
exit $((FAIL > 0))
