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
# KO4 [change] a byte that is no text in the locale hides no secret after it
# KO5 [change] output is masked before it is cut to its cap: a secret the cut
#              would split never survives
# KO6 [change] a NUL byte loses nothing after it
# KO7 [change] output nothing keeps is not written: a run whose log is
#              /dev/null leaves no file of its output
# KO8 [change] a long line with no newline is masked whole: a token in it is
#              never split
# KO9 [change] a credential written with spaces (`token = value`) is never
#              split at a space
# KO10 [change] the whole output is masked before the cut: a token longer
#              than any margin, at the cut, leaves no piece
# KO11 [change] a private key is masked from its first line through its last:
#              no line of its body survives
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
zb_keep_output "$OUTF" write 0 "$SRC"; _rc=$?
assert_eq "[KO1] written, the token masked, the rest kept" "0|no|yes" \
    "$_rc|$(_has_token "$OUTF")|$(grep -c 'before\|after\|<secret>' "$OUTF" | sed 's/^3$/yes/')"
zb_keep_output "$OUTF" append 0 "$SRC"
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

# ── KO4 ──────────────────────────────────────────────────────────────────────
print_test_section "KO4: an invalid byte hides nothing"
printf 'x \xe9t\xe9\nassert failed: got %s\n' "$TOKEN" > "$SRC"
for _loc in en_US.UTF-8 C.UTF-8; do
    LC_ALL="$_loc" zb_keep_output "$OUTF" write 0 "$SRC"
    assert_eq "[KO4] under $_loc the token after an invalid byte is masked, its line kept" "no|yes" \
        "$(_has_token "$OUTF")|$(grep -q 'assert failed: got <secret>' "$OUTF" && echo yes || echo no)"
done

# ── KO5 ──────────────────────────────────────────────────────────────────────
print_test_section "KO5: masked before the cut"
# The cap's cut falls four bytes into the secret's line, inside "password".
{ for i in $(seq 1 30); do printf 'filler line %02d ...........................\n' "$i"; done
  printf 'password=hunter2secretvalue\n'
  for i in $(seq 1 5); do printf 'tail line %02d ......................\n' "$i"; done; } > "$SRC"
_cap=$(( 5 * 36 + 24 ))
zb_keep_output "$OUTF" write "$_cap" "$SRC"
assert_eq "[KO5] the writer's cut keeps no piece of the secret, keeps the end, says it cut" "no|yes|yes" \
    "$(grep -q 'hunter2' "$OUTF" && echo yes || echo no)|$(grep -q 'tail line 05' "$OUTF" && echo yes || echo no)|$(grep -q 'truncated' "$OUTF" && echo yes || echo no)"
assert_eq "[KO5] ...and the kept text is within the cap, its note aside" "yes" \
    "$( (( $(grep -v truncated "$OUTF" | wc -c) <= _cap )) && echo yes || echo no)"
ZBUILD_TEST_OUTPUT_MAX_BYTES="$_cap" _test_write_output_log "$TL" "$(cat "$SRC")"
assert_eq "[KO5] the test output log's cut keeps no piece of the secret" "no|yes" \
    "$(grep -q 'hunter2' "$TL" && echo yes || echo no)|$(grep -q 'tail line 05' "$TL" && echo yes || echo no)"

# ── KO6 ──────────────────────────────────────────────────────────────────────
print_test_section "KO6: a NUL byte"
printf 'before\0after %s end\n' "$TOKEN" > "$SRC"
zb_keep_output "$OUTF" write 0 "$SRC"
assert_eq "[KO6] what follows a NUL is kept, masked" "yes|no" \
    "$(grep -q 'after <secret> end' "$OUTF" && echo yes || echo no)|$(_has_token "$OUTF")"

# ── KO7 ──────────────────────────────────────────────────────────────────────
print_test_section "KO7: output nothing keeps"
_o="$TEST_TEMP_DIR/unkept-lines"
acceptance_spec_run "$REPO" "$_o" /dev/null 60 tests/one-test.sh > /dev/null 2>&1
_k="$TEST_TEMP_DIR/kept-lines"; _kl="$TEST_TEMP_DIR/kept-run.log"
acceptance_spec_run "$REPO" "$_k" "$_kl" 60 tests/one-test.sh > /dev/null 2>&1
_files() { local f; for f in "$1".*; do [[ -e "$f" && "$f" != *.rc ]] && { echo yes; return; }; done; echo no; }   # a file of its output, its rc file aside
# A kept run's working copy sits beside its lines; the callers remove that folder (ADR-065: no rm a run).
assert_eq "[KO7] a run whose log is /dev/null leaves no file of its output; a kept run's log holds it" "no|yes" \
    "$(_files "$_o")|$(grep -q 'DSSPEC-1' "$_kl" && echo yes || echo no)"

_x() { local _s; printf -v _s '%*s' "$2" ''; printf '%s' "${_s// /$1}"; }

# ── KO8 ──────────────────────────────────────────────────────────────────────
print_test_section "KO8: a long line with no newline"
# 15000 bytes of lines, then one line of about 6 KiB, its token near 20 KiB.
{ _x a 99; printf '\n'; for i in $(seq 1 149); do _x a 99; printf '\n'; done
  _x x 5470; printf '%s' "$TOKEN"; _x - 600; printf '\n'; } > "$SRC"
zb_keep_output "$OUTF" write 0 "$SRC"
assert_eq "[KO8] the token in the long line is masked, its line kept" "no|yes" \
    "$(_has_token "$OUTF")|$(grep -q 'x<secret>-' "$OUTF" && echo yes || echo no)"

# ── KO9 ──────────────────────────────────────────────────────────────────────
print_test_section "KO9: a credential with spaces"
{ for i in $(seq 1 150); do _x a 99; printf '\n'; done
  _x x 1480; printf 'xtoken = s3cretvalue123456 '; _x y 6000; printf '\n'; } > "$SRC"
zb_keep_output "$OUTF" write 0 "$SRC"
assert_eq "[KO9] token = <value> is masked whole" "no|yes" \
    "$(grep -q 's3cretvalue' "$OUTF" && echo yes || echo no)|$(grep -q 'x<secret> y' "$OUTF" && echo yes || echo no)"

# ── KO10 ─────────────────────────────────────────────────────────────────────
print_test_section "KO10: a long token at the cut"
{ _x z 100; printf 'ghp_'; _x Q 5000; printf ' end'; } > "$SRC"
zb_keep_output "$OUTF" write 200 "$SRC"
assert_eq "[KO10] no piece of the token survives the cut; the end is kept" "no|yes" \
    "$(grep -q 'QQQQQQQQQQ' "$OUTF" && echo yes || echo no)|$(grep -q '<secret> end' "$OUTF" && echo yes || echo no)"

# ── KO11 ─────────────────────────────────────────────────────────────────────
print_test_section "KO11: a private key"
_B="-----""BEGIN RSA PRIVATE"" KEY-----"; _E="-----""END RSA PRIVATE"" KEY-----"
printf 'before\n%s\nMIIEbodylineONE\nMIIEbodylineTWO\n%s\nafter\n' "$_B" "$_E" > "$SRC"
zb_keep_output "$OUTF" write 0 "$SRC"
assert_eq "[KO11] no body line survives; what follows its last line is kept" "no|yes|yes" \
    "$(grep -q 'MIIEbody' "$OUTF" && echo yes || echo no)|$(grep -q '^after$' "$OUTF" && echo yes || echo no)|$(grep -q '^before$' "$OUTF" && echo yes || echo no)"
printf 'before\n%s\nMIIEbodylineONE\nMIIEbodylineTWO\n' "$_B" > "$SRC"
zb_keep_output "$OUTF" write 0 "$SRC"
assert_eq "[KO11] a key with no last line is masked to the end" "no|yes" \
    "$(grep -q 'MIIEbody' "$OUTF" && echo yes || echo no)|$(grep -q '^before$' "$OUTF" && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
