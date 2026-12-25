#!/usr/bin/env bash
# Tests: ADR-069 (#922) — Level-1 SPEC→assertion tag-presence coverage gate.
# #2508 (ADR-069 §3): design names no test files — a SPEC is covered when a
# file in the repository's test folders holds its tag. The designs below name
# none; the root is a git repository, as the finder lists its files with git.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/acceptance-coverage.sh
source "$REPO_ROOT/scripts/lib/acceptance-coverage.sh"

print_test_header "acceptance coverage — Level-1 SPEC tag-presence (#922)"
setup_test_env "acceptance-coverage"

ROOT="$TEST_TEMP_DIR/repo"     # the repository whose test folders are searched
mkdir -p "$ROOT/tests"
git -C "$ROOT" init -q

# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="acceptance-coverage" ZBUILD_STAGE_TRY=1
# _design <CODE|tag|words[|evidence]>… — design's records (#2678), by design's own
# reply path, beside the repository; echoes their path.
_design() { zb_test_design_specs "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$@"; }

# ── C1: all SPECs tagged → pass, no UNTAGGED output ───────────────────────────
printf 'assert_eq "[DSSPEC-1] foo" 1 1\n'  > "$ROOT/tests/a-test.sh"
printf 'assert_eq "[DSSPEC-2] bar" 1 1\n'  > "$ROOT/tests/b-test.sh"
dm="$(_design "SPEC|code|foo works" "SPEC|code|bar works")"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
assert_eq "C1: all-tagged → rc=0" "0" "$rc"
assert_eq "C1: no UNTAGGED lines" "" "$out"

# ── C2: one SPEC untagged → fail, names SPEC-2 ────────────────────────────────
printf 'assert_eq "[DSSPEC-1] foo" 1 1\n'  > "$ROOT/tests/a-test.sh"
printf 'assert_eq "unrelated label" 1 1\n' > "$ROOT/tests/b-test.sh"
dm="$(_design "SPEC|code|foo works" "SPEC|code|bar works")"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
assert_eq "C2: one untagged → rc=1" "1" "$rc"
assert_eq "C2: names the untagged spec" "UNTAGGED DSSPEC-2" "$out"

# ── C3: a design with no SPEC → no ids → no-op pass ───────────────────────────
dm="$(zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" $'DSDECI: proposed — d.\ntype: decision')"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
assert_eq "C3: no block → rc=0" "0" "$rc"
assert_eq "C3: no UNTAGGED lines" "" "$out"

# ── C4: a SPEC no test file holds the tag of → untagged ───────────────────────
rm -f "$ROOT/tests/a-test.sh" "$ROOT/tests/b-test.sh"
dm="$(_design "SPEC|code|foo works")"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
assert_eq "C4: SPEC no test holds the tag of → rc=1" "1" "$rc"
assert_eq "C4: names the untagged spec" "UNTAGGED DSSPEC-1" "$out"

# ── C5: a tagged file outside the test folders does not cover it ──────────────
printf '[DSSPEC-1] foo\n' > "$ROOT/notes.md"
dm="$(_design "SPEC|code|foo works")"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
rm -f "$ROOT/notes.md"
assert_eq "C5: a tag outside the test folders → rc=1" "1" "$rc"
assert_eq "C5: names the untagged spec" "UNTAGGED DSSPEC-1" "$out"

# (C6, a bare 'SPEC:' line with no id: a record always has its id.)

# ── C7 (#2517, ADR-069): every requirement is proven by a test at the end ─────
# A [done] or [no-code] SPEC used to be exempt; on #1805 run 42817975218 a [done]
# could not be told "still done" from "the branch broke it".
printf 'assert_eq "unrelated label" 1 1\n' > "$ROOT/tests/g-test.sh"
dm="$(_design "SPEC|done|already there|tests/g-test.sh | assert_eq" "SPEC|no-code|the docs say so")"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
assert_eq "C7: done and no-code with no tagged test → rc=1" "1" "$rc"
assert_contains "C7: ...the done SPEC is UNTAGGED" "$out" "UNTAGGED DSSPEC-1"
assert_contains "C7: ...and so is the no-code SPEC" "$out" "UNTAGGED DSSPEC-2"

# ── C8: a code SPEC still REQUIRES a tagged test ───────────────────────────────
dm="$(_design "SPEC|code|new behavior")"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
assert_eq "C8: [change] with no tagged test → rc=1 (no regression)" "1" "$rc"
assert_eq "C8: names the untagged change spec" "UNTAGGED DSSPEC-1" "$out"

# ── C9: mixed design — every status gated ─────────────────────────────────────
printf 'assert_eq "[DSSPEC-2] tagged" 1 1\n' > "$ROOT/tests/c-test.sh"
dm="$(_design "SPEC|done|an existing behaviour|tests/c-test.sh | assert_eq" "SPEC|code|new behavior with a tagged test" "SPEC|code|new behavior WITHOUT a tagged test")"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
assert_eq "C9: mixed → rc=1" "1" "$rc"
assert_eq "C9: flags the untagged done SPEC-1 and code SPEC-3" "UNTAGGED DSSPEC-1 UNTAGGED DSSPEC-3" "$(tr '\n' ' ' <<< "$out" | sed 's/ $//')"
printf 'assert_eq "[DSSPEC-1] it holds" 1 1\nassert_eq "[DSSPEC-2] tagged" 1 1\n' > "$ROOT/tests/c-test.sh"
set +e; out="$(acceptance_coverage_check "$dm" "$ROOT")"; rc=$?; set -e
assert_eq "C9: ...and a done SPEC with its tagged test passes" "UNTAGGED DSSPEC-3" "$out"

# ── C10: [SPEC-2] acceptance_find_assertion_label — label found in testfile ────
printf '#!/usr/bin/env bash\n# [SPEC-1] the feature works correctly\nassert_eq "ok" 1 1\n' \
    > "$ROOT/tests/labeled-test.sh"
set +e
c10_label="$(acceptance_find_assertion_label "$ROOT" "SPEC-1" "tests/labeled-test.sh")"
set -e
assert_eq "[SPEC-2] C10: label extracted from testfile" \
    "# [SPEC-1] the feature works correctly" "$c10_label"

# ── C11: [SPEC-2] acceptance_find_assertion_label — empty when tag absent ──────
printf '#!/usr/bin/env bash\n# no tag here\nassert_eq "ok" 1 1\n' \
    > "$ROOT/tests/untagged-test.sh"
set +e
c11_label="$(acceptance_find_assertion_label "$ROOT" "SPEC-1" "tests/untagged-test.sh")"
c11_rc=$?
set -e
assert_eq "[SPEC-2] C11: no tag returns 0" "0" "$c11_rc"
assert_eq "[SPEC-2] C11: no tag returns empty string" "" "$c11_label"

# ── C12: [SPEC-2] acceptance_find_assertion_label — truncates at 100 chars ─────
# [SPEC-1] line body is 120 chars, comfortably past the 100-char bound.
printf '#!/usr/bin/env bash\n# [SPEC-1] %s\nassert_eq "ok" 1 1\n' \
    "$(printf 'x%.0s' $(seq 1 120))" > "$ROOT/tests/long-label-test.sh"
set +e
c12_label="$(acceptance_find_assertion_label "$ROOT" "SPEC-1" "tests/long-label-test.sh")"
set -e
c12_len="$(printf '%s' "$c12_label" | wc -c | tr -d ' ')"
assert_eq "[SPEC-2] C12: long label truncated (len <= 103 bytes: 100 chars + 3-byte ellipsis)" \
    "1" "$(( c12_len <= 103 ? 1 : 0 ))"
assert_contains "[SPEC-2] C12: truncated label ends with ellipsis" "$c12_label" "…"

# ── C13: [SPEC-2] acceptance_find_assertion_label — every match, across files (#2856)
printf '#!/usr/bin/env bash\n# [SPEC-1] first file match\n' > "$ROOT/tests/first-test.sh"
printf '#!/usr/bin/env bash\n# [SPEC-1] second file match\n' > "$ROOT/tests/second-test.sh"
set +e
c13_label="$(acceptance_find_assertion_label "$ROOT" "SPEC-1" \
    "tests/first-test.sh" "tests/second-test.sh")"
set -e
assert_eq "[SPEC-2] C13: every file's match returned, one a line (#2856)" \
    $'# [SPEC-1] first file match\n# [SPEC-1] second file match' "$c13_label"

# ── C14 (#2856): every tagged assertion, whatever form its check takes, once ──
cat > "$ROOT/tests/forms-test.sh" <<'FORMS'
assert_eq "[SPEC-1] lint excludes legacy" "0" "$rc"
grep -qF 'if: failure()' "$wf" \
    && assert_pass "[SPEC-1] the workflow has the alert step" \
    || assert_fail "[SPEC-1] the workflow has the alert step" "missing"
if [[ -f "$out" ]]; then assert_pass "[SPEC-1] the alert file is written"; else assert_fail "[SPEC-1] the alert file is written" "none"; fi
FORMS
c14_label="$(acceptance_find_assertion_label "$ROOT" "SPEC-1" "tests/forms-test.sh")"
assert_contains "[#2856/AS2] C14: a check that starts its line is shown" "$c14_label" "lint excludes legacy"
assert_contains "[#2856/AS2] C14: ...one whose assertion is on a continued line" "$c14_label" "the workflow has the alert step"
assert_contains "[#2856/AS2] C14: ...one inside a one-line if" "$c14_label" "the alert file is written"
assert_eq "[#2856/AS2] C14: ...each check once, one a line" "3" "$(grep -c . <<< "$c14_label")"

# ── C14: [SPEC-2] an asserting line BEATS an earlier fixture line ──────────────
# The defect this pass ordering exists for. A tests-of-the-gate file carries the
# tag as fixture text (a sandbox repo body it writes out) BEFORE any real
# assertion. First-textual-match reports the fixture — a label that was never
# asserted, which reads as confirmation. Pass 1 must skip it.
cat > "$ROOT/tests/fixture-first-test.sh" <<'C14EOF'
#!/usr/bin/env bash
_build_repo gate-x '#!/usr/bin/env bash
# [SPEC-1] fixture body, never asserted
exit 0'
printf 'assert_eq "[SPEC-1] also a fixture" 1 1\n' > "$ROOT/tests/generated.sh"
assert_eq "[SPEC-1] the real assertion" 1 1
C14EOF
set +e
c14_label="$(acceptance_find_assertion_label "$ROOT" "SPEC-1" "tests/fixture-first-test.sh")"
set -e
assert_eq "[SPEC-2] C14: asserting line wins over earlier fixture lines" \
    'assert_eq "[SPEC-1] the real assertion" 1 1' "$c14_label"
assert_eq "[SPEC-2] C14: the fixture comment is not reported" \
    "0" "$(printf '%s' "$c14_label" | grep -c 'fixture body' || true)"
assert_eq "[SPEC-2] C14: the printf-generated fixture is not reported" \
    "0" "$(printf '%s' "$c14_label" | grep -c 'also a fixture' || true)"

# ── C15: [SPEC-2] assert-pass spans ALL files before falling back ──────────────
# The asserting line may live in a later declared testfile than the fixture.
# Pass 1 must exhaust every file before pass 2 accepts a non-asserting line.
printf '#!/usr/bin/env bash\n# [SPEC-1] fixture only, no assertion here\n' \
    > "$ROOT/tests/c15-first.sh"
printf '#!/usr/bin/env bash\nassert_eq "[SPEC-1] real one in the second file" 1 1\n' \
    > "$ROOT/tests/c15-second.sh"
set +e
c15_label="$(acceptance_find_assertion_label "$ROOT" "SPEC-1" \
    "tests/c15-first.sh" "tests/c15-second.sh")"
set -e
assert_eq "[SPEC-2] C15: later file's assertion beats earlier file's fixture" \
    'assert_eq "[SPEC-1] real one in the second file" 1 1' "$c15_label"

# ── C16: [SPEC-2] fallback still reports when NO file has an asserting line ────
set +e
c16_label="$(acceptance_find_assertion_label "$ROOT" "SPEC-1" "tests/c15-first.sh")"
set -e
assert_eq "[SPEC-2] C16: falls back to the tagged line when no assertion exists" \
    "# [SPEC-1] fixture only, no assertion here" "$c16_label"

# ── #2134: an early return must not leave a producer writing into a
# closed pipe. Under the daemon SIGPIPE is ignored, so every remaining line
# became "printf: write error: Broken pipe" on the run's stderr (16× on run
# 35355623656). Larger than the pipe buffer so the producer is guaranteed to
# be mid-write when the reader used to return.
print_test_section "#2134: the producer is drained before the early return"
_bp_repo="$TEST_TEMP_DIR/bp"; mkdir -p "$_bp_repo/tests"; git -C "$_bp_repo" init -q
printf 'echo "✓ [DSSPEC-1] ok"\n' > "$_bp_repo/tests/x-test.sh"
# (#2678: design's records are read whole, by jq; a design of many SPECs still.)
_bp_specs=(); for i in $(seq 1 60); do _bp_specs+=("SPEC|code|thing $i"); done
_bp_design="$(_design "${_bp_specs[@]}")"
_bp_err="$TEST_TEMP_DIR/bp.err"
( trap '' PIPE; acceptance_coverage_spec_tagged "$_bp_design" "$_bp_repo" DSSPEC-1 2>"$_bp_err" ); _bp_rc=$?
assert_eq "[#2134] the tagged SPEC is still found" "0" "$_bp_rc"
assert_eq "[#2134] nothing is written to stderr (no Broken pipe)" "0" "$(grep -c 'Broken pipe' "$_bp_err" 2>/dev/null; true)"

cleanup_test_env
print_test_results  # exits with $FAIL
