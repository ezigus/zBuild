#!/usr/bin/env bash
# tests/unit/lint-adr-enforced-by-test.sh — every ADR names the tests that
# enforce it (#2268).
#
# Why: #1844 run 37066147994 passed every gate with a stage the engine never
# reads as v2. The rule it broke (ADR-054 §5) existed only as ADR prose — no
# test enforced it. Rule (Eric, 2026-10-03): every ADR statement has a test. This
# lint makes the rule mechanical: a live ADR carries an `## Enforced by` section
# naming its tests, and every test it names exists. The ADRs written before the
# rule are listed in a baseline that may only shrink.
#
# A1 [change] a live ADR with no `## Enforced by` section, not in the baseline → fail, named
# A2 [change] an `## Enforced by` section naming a test file that does not exist → fail, named
# A3 [guard]  a live ADR whose section names existing tests → pass
# A4 [guard]  a Superseded / Deprecated ADR needs no section
# A5 [change] a baseline entry for an ADR that now has its section → fail (the
#             baseline only shrinks — remove the entry)
# A6 [change] an ADR in the baseline but missing from docs/adr → fail (stale entry)
# A7 [guard]  the real tree passes
# A8 [guard]  the issue form requires the ADR § an issue is based on (written
#             after the form, so no red step is claimed)
# A9 [guard]  an `## Enforced by` section that names no test fails (review on #2281)
# A10 [guard] a superseded ADR still listed in the baseline fails (review on #2281)
# A11 [change] a missing `.github/` or `config/` file named in the section fails
#             too (review on #2281: those were silently skipped)
# A12 [change] (#2678) a label named after a test file — L3, a range L1–L4, a tag
#             [#99/R1] or SPEC-4 — must be in that file: a label the file no
#             longer holds fails, named; words in brackets after it are prose,
#             not labels (the lint checked only that the file exists, so 70
#             entries named labels whose tests were gone)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "every ADR names the tests that enforce it (#2268)"
setup_test_env "lint-adr-enforced-by"

LINT="$REPO_ROOT/scripts/lib/lint-adr-enforced-by.sh"
R="$TEST_TEMP_DIR/repo"
mkdir -p "$R/docs/adr" "$R/tests/unit" "$R/config"
: > "$R/tests/unit/real-test.sh"

_adr() {   # _adr <name> <status> [enforced-by body]
    {
        printf '# %s\n\n**Status:** %s\n\n## Decision\n\nThe engine MUST do X.\n' "$1" "$2"
        [[ $# -ge 3 ]] && printf '\n## Enforced by\n\n%s\n' "$3"
    } > "$R/docs/adr/$1.md"
}
_lint() { out="$(bash "$LINT" "$R" 2>&1)"; rc=$?; }
_reset() { rm -f "$R/docs/adr/"*.md; : > "$R/config/adr-enforcement-baseline.txt"; }

_reset; _adr ADR-901-x "Accepted"; _lint
assert_eq "[A1] a live ADR with no section fails" "1" "$rc"
assert_contains "[A1] the failure names the ADR" "$out" "ADR-901-x"

_reset; _adr ADR-902-x "Accepted" '- §1 → `tests/unit/missing-test.sh`'; _lint
assert_eq "[A2] a named test that does not exist fails" "1" "$rc"
assert_contains "[A2] the failure names the missing file" "$out" "tests/unit/missing-test.sh"

_reset; _adr ADR-903-x "Accepted" '- §1 → `tests/unit/real-test.sh`'; _lint
assert_eq "[A3] a section naming existing tests passes" "0" "$rc"

_reset; _adr ADR-904-x "Superseded by ADR-903"; _adr ADR-905-x "Deprecated"; _lint
assert_eq "[A4] superseded and deprecated ADRs need no section" "0" "$rc"

_reset; _adr ADR-906-x "Accepted" '- §1 → `tests/unit/real-test.sh`'
printf 'ADR-906-x.md\n' > "$R/config/adr-enforcement-baseline.txt"; _lint
assert_eq "[A5] a baseline entry for an ADR that now has its section fails" "1" "$rc"
assert_contains "[A5] it says to remove the entry" "$out" "ADR-906-x.md"

_reset; _adr ADR-907-x "Accepted"
printf 'ADR-907-x.md\nADR-999-gone.md\n' > "$R/config/adr-enforcement-baseline.txt"; _lint
assert_eq "[A6] a baseline entry with no ADR fails" "1" "$rc"
assert_contains "[A6] it names the stale entry" "$out" "ADR-999-gone.md"

assert_contains "[A7] npm run lint runs it over the tree (#2615: never this test)" \
    "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "bash scripts/lib/lint-adr-enforced-by.sh"

# A8: within the form's `id: adr` entry (up to the next `- type:`), `required: true`.
# Plain awk — no YAML library the suite does not already depend on.
FORM="$REPO_ROOT/.github/ISSUE_TEMPLATE/change.yml"
_a8="$(awk '/^[[:space:]]*- type:/{inb=0} /^[[:space:]]*id:[[:space:]]*adr[[:space:]]*$/{inb=1} inb&&/^[[:space:]]*required:[[:space:]]*true/{print "yes"; exit}' "$FORM" 2>/dev/null)"
assert_eq "[A8] the issue form requires the ADR § field" "yes" "$_a8"

# ── SPEC-7 (#1801): ADR-011 and ADR-017 have Enforced by sections, not in baseline
# Verifies: (a) each ADR file carries an `## Enforced by` section, and
#           (b) neither file appears in config/adr-enforcement-baseline.txt.
# "must pass after this change; it need not fail before."
ADR_011="$REPO_ROOT/docs/adr/ADR-011-pluggable-backends.md"
ADR_017="$REPO_ROOT/docs/adr/ADR-017-per-stage-router-config.md"
BASELINE="$REPO_ROOT/config/adr-enforcement-baseline.txt"
if grep -q '## Enforced by' "$ADR_011" 2>/dev/null; then
    assert_pass "[#1801/SPEC-7] ADR-011 carries an ## Enforced by section"
else
    assert_fail "[#1801/SPEC-7] ADR-011 must carry an ## Enforced by section" \
        "no '## Enforced by' found in $ADR_011"
fi
if grep -q '## Enforced by' "$ADR_017" 2>/dev/null; then
    assert_pass "[#1801/SPEC-7] ADR-017 carries an ## Enforced by section"
else
    assert_fail "[#1801/SPEC-7] ADR-017 must carry an ## Enforced by section" \
        "no '## Enforced by' found in $ADR_017"
fi
if ! grep -q 'ADR-011' "$BASELINE" 2>/dev/null; then
    assert_pass "[#1801/SPEC-7] ADR-011.md is not in the enforcement baseline (it has its section)"
else
    assert_fail "[#1801/SPEC-7] ADR-011.md must be removed from config/adr-enforcement-baseline.txt" \
        "ADR-011 still listed in $BASELINE; remove the entry once the ## Enforced by section is added"
fi
if ! grep -q 'ADR-017' "$BASELINE" 2>/dev/null; then
    assert_pass "[#1801/SPEC-7] ADR-017.md is not in the enforcement baseline (it has its section)"
else
    assert_fail "[#1801/SPEC-7] ADR-017.md must be removed from config/adr-enforcement-baseline.txt" \
        "ADR-017 still listed in $BASELINE; remove the entry once the ## Enforced by section is added"
fi

# Verify each ADR's ## Enforced by section maps every individual § statement to
# a test file. A section that exists but has § lines without tests/ references
# does not satisfy the per-statement coverage the requirement specifies.
# awk reads the file directly — no pipeline, no SIGPIPE risk.
_adr011_unmapped="$(awk '/^## Enforced by/{p=1; next} /^## /{p=0} p && /^- §/ && !/tests\//{print}' "$ADR_011" 2>/dev/null || true)"
_adr011_stmt_count="$(awk '/^## Enforced by/{p=1; next} /^## /{p=0} p && /^- §/{c++} END{print c+0}' "$ADR_011" 2>/dev/null || printf '0')"
if [[ "${_adr011_stmt_count}" -gt 0 ]] && [[ -z "$_adr011_unmapped" ]]; then
    assert_pass "[#1801/SPEC-7] ADR-011 ## Enforced by: every § statement maps to a test file (${_adr011_stmt_count} statement(s))"
else
    assert_fail "[#1801/SPEC-7] ADR-011 ## Enforced by: every § statement must name a test file" \
        "§ count: ${_adr011_stmt_count}; unmapped lines: '${_adr011_unmapped:-none found}'"
fi

_adr017_unmapped="$(awk '/^## Enforced by/{p=1; next} /^## /{p=0} p && /^- §/ && !/tests\//{print}' "$ADR_017" 2>/dev/null || true)"
_adr017_stmt_count="$(awk '/^## Enforced by/{p=1; next} /^## /{p=0} p && /^- §/{c++} END{print c+0}' "$ADR_017" 2>/dev/null || printf '0')"
if [[ "${_adr017_stmt_count}" -gt 0 ]] && [[ -z "$_adr017_unmapped" ]]; then
    assert_pass "[#1801/SPEC-7] ADR-017 ## Enforced by: every § statement maps to a test file (${_adr017_stmt_count} statement(s))"
else
    assert_fail "[#1801/SPEC-7] ADR-017 ## Enforced by: every § statement must name a test file" \
        "§ count: ${_adr017_stmt_count}; unmapped lines: '${_adr017_unmapped:-none found}'"
fi

_reset; _adr ADR-908-x "Accepted" 'Covered by the unit tests, see the suite.'; _lint
assert_eq "[A9] a section that names no test fails" "1" "$rc"
assert_contains "[A9] it says the section names no test" "$out" "names no test"

_reset; _adr ADR-910-x "Accepted" '- §1 → `tests/unit/real-test.sh`, `.github/ISSUE_TEMPLATE/gone.yml`'; _lint
assert_eq "[A11] a missing .github file named in the section fails" "1" "$rc"
assert_contains "[A11] it names the missing file" "$out" ".github/ISSUE_TEMPLATE/gone.yml"

printf 'assert_eq "[L1] a" 1 1\nassert_eq "[L2] b" 1 1\nassert_eq "[L3] c" 1 1\nassert_eq "[#99/R1] d" 1 1\nassert_eq "[SPEC-4] e" 1 1\n' > "$R/tests/unit/labeled-test.sh"
_reset; _adr ADR-911-x "Accepted" '- §1 → `tests/unit/labeled-test.sh` L1–L3, [#99/R1] (was L8 in old-test.sh), SPEC-4; `tests/unit/real-test.sh`'; _lint
assert_eq "[A12] labels the file holds, a range, a tag; words in brackets are prose: pass" "0|" "$rc|$(grep -o 'L8' <<< "$out" || true)"
_reset; _adr ADR-914-x "Accepted" '- §1 → `tests/unit/labeled-test.sh` L1 (refused in `tests/unit/real-test.sh` too), L2'; _lint
assert_eq "[A12] a path named inside brackets: its labels end at the bracket" "0" "$rc"
_reset; _adr ADR-915-x "Accepted" '- §1 → `tests/unit/labeled-test.sh` L1 (was L9 — now `tests/unit/real-test.sh`)'; _lint
assert_eq "[A12] a bracket that holds a path: the words before the path are prose too" "0" "$rc"
printf '# (L7, L8: retired, now in other-test.sh)\nassert_eq "[L1] a" 1 1\n' > "$R/tests/unit/noted-test.sh"
_reset; _adr ADR-916-x "Accepted" '- §1 → `tests/unit/noted-test.sh` L1, L7'; _lint
assert_contains "[A12] a label named only in the test's note on what it retired is not held" "$out" "names L7 in tests/unit/noted-test.sh"
_reset; _adr ADR-912-x "Accepted" '- §1 → `tests/unit/labeled-test.sh` L1, L9'; _lint
assert_eq "[A12] a label the file does not hold fails" "1" "$rc"
assert_contains "[A12] ...named, with its file" "$out" "names L9 in tests/unit/labeled-test.sh, which it does not hold"
_reset; _adr ADR-913-x "Accepted" '- §1 → `tests/unit/labeled-test.sh` L2–L4, [#99/R2]'; _lint
assert_contains "[A12] a range's missing end fails" "$out" "names L4 in tests/unit/labeled-test.sh"
assert_contains "[A12] ...and a missing tag" "$out" "names [#99/R2] in tests/unit/labeled-test.sh"

_reset; _adr ADR-909-x "Superseded by ADR-903"; printf 'ADR-909-x.md\n' > "$R/config/adr-enforcement-baseline.txt"; _lint
assert_eq "[A10] a superseded ADR left in the baseline fails" "1" "$rc"
assert_contains "[A10] it says to remove the entry" "$out" "ADR-909-x.md"

# ── [#1951/SPEC-5] ADR-001 carries an ## Enforced by section naming the coverage test,
# and is removed from the enforcement baseline.
# Must pass after the change; it is expected to fail before.
ADR_001_PC="$REPO_ROOT/docs/adr/ADR-001-plugin-contract.md"
if grep -q '## Enforced by' "$ADR_001_PC" 2>/dev/null; then
    assert_pass "[#1951/SPEC-5] ADR-001-plugin-contract.md carries an ## Enforced by section"
else
    assert_fail "[#1951/SPEC-5] ADR-001-plugin-contract.md must carry an ## Enforced by section" \
        "no '## Enforced by' found in $ADR_001_PC"
fi
# Extract only the ## Enforced by section body; search within it so a mention
# elsewhere in the document does not produce a false pass.
_1951_adr001_enforced_body="$(awk '/^## Enforced by/{p=1; next} /^## /{p=0} p{print}' "$ADR_001_PC" 2>/dev/null || true)"
if grep -q 'event-schema-emitted-coverage-test.sh' <<< "$_1951_adr001_enforced_body"; then
    assert_pass "[#1951/SPEC-5] ADR-001 ## Enforced by names tests/unit/event-schema-emitted-coverage-test.sh"
else
    assert_fail "[#1951/SPEC-5] ADR-001 ## Enforced by must name tests/unit/event-schema-emitted-coverage-test.sh" \
        "the coverage test is not referenced within the ## Enforced by section of $ADR_001_PC"
fi
if ! grep -q 'ADR-001' "$BASELINE" 2>/dev/null; then
    assert_pass "[#1951/SPEC-5] ADR-001-plugin-contract.md is not in config/adr-enforcement-baseline.txt"
else
    assert_fail "[#1951/SPEC-5] ADR-001-plugin-contract.md must be removed from config/adr-enforcement-baseline.txt" \
        "ADR-001 still listed in $BASELINE; remove the entry once the ## Enforced by section is added"
fi

# ── [#1764/DSADR-7] ADR-005 carries an ## Enforced by section and is removed
# from the enforcement baseline.
# Must fail on base code (ADR-005 is in baseline, lacks ## Enforced by section);
# must pass after this change (section added, baseline entry removed).
ADR_005_CC="$REPO_ROOT/docs/adr/ADR-005-claim-coordinator.md"
if grep -q '## Enforced by' "$ADR_005_CC" 2>/dev/null; then
    assert_pass "[#1764/DSADR-7] ADR-005-claim-coordinator.md carries an ## Enforced by section"
else
    assert_fail "[#1764/DSADR-7] ADR-005-claim-coordinator.md must carry an ## Enforced by section" \
        "no '## Enforced by' found in $ADR_005_CC"
fi
if ! grep -q 'ADR-005' "$BASELINE" 2>/dev/null; then
    assert_pass "[#1764/DSADR-7] ADR-005-claim-coordinator.md is not in config/adr-enforcement-baseline.txt"
else
    assert_fail "[#1764/DSADR-7] ADR-005-claim-coordinator.md must be removed from config/adr-enforcement-baseline.txt" \
        "ADR-005 still listed in $BASELINE; remove the entry once the ## Enforced by section is added"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
