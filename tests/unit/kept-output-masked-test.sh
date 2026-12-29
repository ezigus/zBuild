#!/usr/bin/env bash
# tests/unit/kept-output-masked-test.sh — program output the run keeps is
# masked for secret-looking text when it is written (ADR-004 §6).
#
# Why: the reachability check appended a failing test's whole output to its
# log in the artifacts; a fixture's made-up token, printed by an assertion,
# sat there, persist's scan refused the push and the run's state was lost. A
# real token printed by a failing test would have been uploaded unmasked.
#
# KO1 [change] the one writer of kept output masks what it writes
# KO2 [change] the negative-control and reachability logs hold no token a test
#              printed; the persist scan finds nothing in them
# KO3 [change] the test stage's output log holds no token a test printed
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="kept-output" ZBUILD_STAGE_TRY=1
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"
# shellcheck source=../../scripts/lib/acceptance-reachability.sh
source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../plugins/tool/test/lib/report.sh
source "$REPO_ROOT/plugins/tool/test/lib/report.sh"

print_test_header "program output the run keeps is masked"
setup_test_env "kept-output-masked"
TOKEN="ghp_$(printf 'Q%.0s' {1..36})"
_has_token() { if grep -qF "$TOKEN" "$@" 2>/dev/null; then echo yes; else echo no; fi; }

# ── KO1 ──────────────────────────────────────────────────────────────────────
print_test_section "KO1: the one writer masks"
SRC="$TEST_TEMP_DIR/raw.txt"; OUTF="$TEST_TEMP_DIR/kept.log"
printf 'before\n  ✗ the token %s is read\nafter\n' "$TOKEN" > "$SRC"
zb_keep_output "$OUTF" write "$SRC"; _rc=$?
assert_eq "[KO1] written, the token masked, the rest kept" "0|no|yes" \
    "$_rc|$(_has_token "$OUTF")|$(grep -c 'before\|after\|<secret>' "$OUTF" | sed 's/^3$/yes/')"
zb_keep_output "$OUTF" append "$SRC"
assert_eq "[KO1] appended, masked too" "6|no" "$(wc -l < "$OUTF" | tr -d ' ')|$(_has_token "$OUTF")"

# ── KO2 ──────────────────────────────────────────────────────────────────────
print_test_section "KO2: the negative-control and reachability logs"
COUNT="$TEST_TEMP_DIR/runs.count"; : > "$COUNT"
REPO="$(setup_git_temp_repo kept-output)"
zb_fixture_repo_tests "$REPO" "$COUNT"
(
    cd "$REPO" || exit 1
    git checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nfeature_a() { return 0; }\n' > impl.sh
    cat > tests/one-test.sh <<EOS
#!/usr/bin/env bash
impl="\$(cd "\$(dirname "\$0")/.." && pwd)/impl.sh"
[[ -f "\$impl" ]] && source "\$impl"
if declare -F feature_a >/dev/null; then echo "  ✓ [DSSPEC-1] feature_a reads $TOKEN"; exit 0; fi
echo "  ✗ [DSSPEC-1] feature_a reads $TOKEN"; exit 1
EOS
    chmod +x tests/one-test.sh impl.sh
    git add -A; git commit -q -m "feat: impl + one tagged test file"
)
DM="$TEST_TEMP_DIR/designs/design-output.json"
zb_test_design "${DM%/*}" $'DSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh' > /dev/null
export ZBUILD_NEGCTL_ARTIFACT_DIR="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ZBUILD_NEGCTL_ARTIFACT_DIR"
acceptance_negctl_check "$DM" "$REPO" > /dev/null 2>&1
acceptance_reachability_check "$DM" "$REPO" > /dev/null 2>&1
assert_eq "[setup] the negative-control logs are written" "yes" "$([[ -s "$ZBUILD_NEGCTL_ARTIFACT_DIR/negctl/negctl-base.log" ]] && echo yes || echo no)"
assert_eq "[KO2] the negative-control logs hold no token" "no" "$(_has_token "$ZBUILD_NEGCTL_ARTIFACT_DIR"/negctl/*.log)"
assert_eq "[KO2] ...and keep the result line" "yes" "$(grep -q '\[DSSPEC-1\]' "$ZBUILD_NEGCTL_ARTIFACT_DIR/negctl/negctl-base.log" && echo yes || echo no)"
_rl=("$ZBUILD_NEGCTL_ARTIFACT_DIR"/reachability/*.log)
assert_eq "[setup] a reachability log is written" "yes" "$([[ -s "${_rl[0]}" ]] && echo yes || echo no)"
assert_eq "[KO2] the reachability logs hold no token" "no" "$(_has_token "${_rl[@]}")"
_f=""; _f="$(_artifact_persist_find_secret "$ZBUILD_NEGCTL_ARTIFACT_DIR" "$REPO")"; _rc=$?
assert_eq "[KO2] the persist scan finds nothing in the kept logs" "1|" "$_rc|$_f"

# ── KO3 ──────────────────────────────────────────────────────────────────────
print_test_section "KO3: the test stage's output log"
TL="$TEST_TEMP_DIR/test-art/test-output.log"
_test_write_output_log "$TL" "$(printf '  ✗ [DSSPEC-1] feature_a reads %s\n' "$TOKEN")"
assert_eq "[KO3] the test output log holds no token, and keeps the line" "no|yes" \
    "$(_has_token "$TL")|$(grep -q 'feature_a reads <secret>' "$TL" && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
