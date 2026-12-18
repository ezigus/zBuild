#!/usr/bin/env bash
# tests/unit/lint-adr-citations-test.sh — every ADR citation names an ADR, and
# a section, that exist (ADR-066 §5).
#
# Why: the ADRs were merged by topic, and code cites them by number and
# section in about two thousand places. A citation to an ADR that is gone, or
# to a section it no longer has, sends the reader nowhere.
#
# C1 a citation of an existing ADR and section passes
# C2 a citation of an ADR that does not exist fails, naming the file and line
# C3 a citation of a section the ADR does not have fails, naming both
# C4 the frozen legacy tree, the dated audits and the changelog are not read
# C5 a bare ADR number with no section passes when the ADR exists
# C6 npm run lint runs the lint
# C8 every section in a list or range is checked (`§2, §9`, `§1–§9`, `§1/§9`)
# C10 a citation wrapped onto the next line has its section checked
# C11 a citation not in the one form (ADR-nnn §n, §m) fails, naming the form
# C9 a git grep that fails fails the lint; it never reads as no citations
# C7 ADR-900 to ADR-999 are kept for test fixtures and are not checked
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "every ADR citation names an ADR and a section that exist (ADR-066 §5)"
setup_test_env "lint-adr-citations"

LINT="$REPO_ROOT/scripts/lib/lint-adr-citations.sh"
R="$TEST_TEMP_DIR/repo"
A="ADR-"   # fixture citations are built, so this file cites no real ADR
mkdir -p "$R/docs/adr" "$R/scripts" "$R/legacy-DoNotUse" "$R/docs/audits"
printf '# %s001 — X\n\n**Status:** Live\n\n## Decision\n\n### §1 — One\n\n### §2 — Two\n' "$A" > "$R/docs/adr/${A}001-x.md"
git -C "$R" init -q

_cite() {   # _cite <file> <text>: the repo holds only that citation, committed
    rm -f "$R/scripts/"*.sh "$R/legacy-DoNotUse/"* "$R/docs/audits/"* "$R/CHANGELOG.md"
    printf '%s\n' "$2" > "$R/$1"
    git -C "$R" add -A >/dev/null 2>&1
}
_lint() { out="$(bash "$LINT" "$R" 2>&1)"; rc=$?; }

_cite scripts/a.sh "# see ${A}001 §2"; _lint
assert_eq "[C1] an existing ADR and section pass" "0" "$rc"

_cite scripts/a.sh "# see ${A}002 §1"; _lint
assert_eq "[C2] an ADR that does not exist fails" "1" "$rc"
assert_contains "[C2] the failure names the file and line" "$out" "scripts/a.sh:1"
assert_contains "[C2] ...and the citation" "$out" "${A}002"

_cite scripts/a.sh "# see ${A}001 §3"; _lint
assert_eq "[C3] a section the ADR does not have fails" "1" "$rc"
assert_contains "[C3] the failure names the ADR and section" "$out" "${A}001 §3"

_cite legacy-DoNotUse/old.sh "# ${A}099 §9"
printf '%s098 §1\n' "$A" > "$R/docs/audits/a.md"; printf '%s097\n' "$A" > "$R/CHANGELOG.md"
git -C "$R" add -A >/dev/null 2>&1; _lint
assert_eq "[C4] the legacy tree, the audits and the changelog are not read" "0" "$rc"

_cite scripts/a.sh "# ${A}001 decided it"; _lint
assert_eq "[C5] a bare ADR number passes when the ADR exists" "0" "$rc"

mkdir -p "$R/tests"; _cite tests/a-test.sh "# a fixture: ADR-950 §4"; _lint
assert_eq "[C7] a fixture number (ADR-9xx) in a test is not checked" "0" "$rc"
_cite scripts/a.sh "# ADR-950 §4"; _lint
assert_eq "[C7] ...outside the tests it is" "1" "$rc"
_cite scripts/a.sh "# ${A}090 §1"; _lint
assert_eq "[C7] ...but ${A}090 is" "1" "$rc"

for _form in "§2, §9" "§1–§9" "§1/§9" "§1 §9"; do
    _cite scripts/a.sh "# ${A}001 $_form"; _lint
    assert_eq "[C8] a later section that does not exist fails: $_form" "1" "$rc"
    assert_contains "[C8] ...named" "$out" "${A}001 §9"
done
_cite scripts/a.sh "# ${A}001 §1, §2"; _lint
assert_eq "[C8] every section of a list that exists passes" "0" "$rc"

_cite scripts/a.sh "$(printf '# see %s001\n# §9 for why' "$A")"; _lint
assert_eq "[C10] a section on the next line is checked" "1" "$rc"
assert_contains "[C10] ...named" "$out" "${A}001 §9"
_cite scripts/a.sh "$(printf '# see %s001\n# §1 for why' "$A")"; _lint
assert_eq "[C10] ...and passes when it exists" "0" "$rc"
for _form in "${A}001§9" "${A}001 § 9" "${A}001, §9" "${A}001 §§9" "${A}001 §1–9" "${A}001 section 9" "${A}001"$'\xc2\xa0'"§9"; do
    _cite scripts/a.sh "# $_form"; _lint
    assert_eq "[C11] not the one form fails: ${_form@Q}" "1" "$rc"
    assert_contains "[C11] ...saying how to write it" "$out" "write it as"
done

N="$TEST_TEMP_DIR/not-git"; mkdir -p "$N/docs/adr"; cp "$R/docs/adr/${A}001-x.md" "$N/docs/adr/"
out="$(GIT_DIR=/nonexistent bash "$LINT" "$N" 2>&1)"; rc=$?
assert_eq "[C9] a git grep that fails fails the lint" "1" "$rc"

assert_contains "[C6] npm run lint runs the lint" "$(cat "$REPO_ROOT/package.json")" "lint-adr-citations.sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
