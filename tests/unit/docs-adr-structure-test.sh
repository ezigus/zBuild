#!/usr/bin/env bash
# tests/unit/docs-adr-structure-test.sh — every ADR has one form (ADR-066 §1).
#
# An ADR says only what is true today: a title, a Status of Live or Retired,
# `## Decision` with sections `### §1 — …` numbered from 1 with no gap, `## Why`
# and `## Enforced by`, and no amendment or context sections (git keeps the
# history).
#
# F1 a well-formed ADR passes
# F2 an ADR with an `## Amendment` section fails, named
# F3 an ADR whose sections skip a number fails
# F4 an ADR without `## Why` fails
# F5 an ADR whose Status is neither Live nor Retired fails
# F6 every ADR in docs/adr has the form
# F7 an ADR naming an issue (#123, a tag [#123/SPEC-1]) fails: the PR cites it
# F8 a dated amendment note "(Amended 2026-01-01 …)" fails: git keeps the history
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "every ADR has one form (ADR-066 §1)"
setup_test_env "docs-adr-structure"

# _form <file>: prints each way the file breaks the form; prints nothing when it holds.
_form() {
    local f="$1" line want=1 status="" dec=0 why=0 enf=0
    [[ "$(head -n 1 "$f")" =~ ^'# ADR-'[0-9]{3}' — ' ]] || echo "no '# ADR-nnn — Title' first line"
    # An issue: #123 (also owner/repo#123, [#123/SPEC-1]), an issue or pull
    # address, "issue 123", "PR 123". Not ${#1} nor a colour such as #1e90ff.
    local re_issue='(^|[^&{0-9])#[0-9]+([^0-9A-Za-z]|$)|/(issues|pull)/[0-9]|(^|[^A-Za-z])([Ii]ssues?|PRs?|[Pp]ull requests?) #?[0-9]'
    local re_note='[Aa]mended[^.)]*[0-9]{4}-[0-9]{2}'
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ $re_issue ]] && echo "names an issue (${BASH_REMATCH[0]}): $line"
        [[ "$line" =~ $re_note ]] && echo "a dated amendment note: $line"
        case "$line" in
            '**Status:** '*) status="${line#'**Status:** '}" ;;
            '## Decision') dec=1 ;;
            '## Why') why=1 ;;
            '## Enforced by') enf=1 ;;
            '## '*) echo "an unexpected section: $line" ;;
            '### §'*)
                if [[ "$line" =~ ^'### §'([0-9]+)' — ' ]]; then
                    [[ "${BASH_REMATCH[1]}" == "$want" ]] || echo "section §${BASH_REMATCH[1]} where §$want was due"
                    want=$((want + 1))
                else
                    echo "a section heading not in the form '### §n — rule': $line"
                fi ;;
        esac
    done < "$f"
    [[ "$status" == Live || "$status" == Retired ]] || echo "Status is '$status', not Live or Retired"
    (( dec )) || echo "no '## Decision'"
    (( why )) || echo "no '## Why'"
    (( enf )) || echo "no '## Enforced by'"
    (( want > 1 )) || echo "no '### §1 — ' section"
}

D="$TEST_TEMP_DIR"
_good() {
    printf '# ADR-950 — X\n\n**Status:** Live\n\n## Decision\n\n### §1 — One\n\nA.\n\n### §2 — Two\n\nB.\n\n## Why\n\nC.\n\n## Enforced by\n\n- §1 → t\n' > "$D/a.md"
}

_good; out="$(_form "$D/a.md")"
assert_eq "[F1] a well-formed ADR passes" "" "$out"

_good; printf '\n## Amendment 2026-01-01 — more\n\nD.\n' >> "$D/a.md"; out="$(_form "$D/a.md")"
assert_contains "[F2] an amendment section fails, named" "$out" "## Amendment 2026-01-01"

_good; sed -i.bak 's/### §2 — Two/### §3 — Two/' "$D/a.md"; out="$(_form "$D/a.md")"
assert_contains "[F3] a skipped section number fails" "$out" "§3 where §2 was due"

_good; sed -i.bak '/^## Why$/d' "$D/a.md"; out="$(_form "$D/a.md")"
assert_contains "[F4] no Why fails" "$out" "no '## Why'"

_good; sed -i.bak 's/\*\*Status:\*\* Live/**Status:** Accepted/' "$D/a.md"; out="$(_form "$D/a.md")"
assert_contains "[F5] a Status other than Live or Retired fails" "$out" "not Live or Retired"

_good; sed -i.bak 's/^A\.$/A, as #2780 asked./' "$D/a.md"; out="$(_form "$D/a.md")"
assert_contains "[F7] an ADR naming an issue fails" "$out" "names an issue"
_good; sed -i.bak 's/^- §1 → t$/- §1 → t [#2534\/SPEC-1]/' "$D/a.md"; out="$(_form "$D/a.md")"
assert_contains "[F7] ...a tag on a test's label too" "$out" "names an issue"

for _t in "as owner/repo#2780 asked" "see https://github.com/o/r/issues/12" "see https://github.com/o/r/pull/12" \
          "fixed in issue 123" "PR 2780 did it" "(#123)"; do
    _good; printf '%s\n' "$_t" >> "$D/a.md"; out="$(_form "$D/a.md")"
    assert_contains "[F7] ...and in the form: $_t" "$out" "names an issue"
done
# shellcheck disable=SC2016  # the text is literal: an ADR line, not shell
for _t in '`${#1}` is the first length' "a colour #1e90ff" "#### A heading" "an entity &#123;"; do
    _good; printf '%s\n' "$_t" >> "$D/a.md"; out="$(_form "$D/a.md")"
    assert_eq "[F7] (guard) not an issue: $_t" "" "$out"
done

for _t in "B. (Amended 2026-12-18.)" "B. (amended 2026-12-18, see the PR)" "B. Amended: 2026-12-18." "B. Amended on 2026-12-18 for X."; do
    _good; sed -i.bak "s/^B\.\$/$_t/" "$D/a.md"; out="$(_form "$D/a.md")"
    assert_contains "[F8] a dated amendment note fails: $_t" "$out" "a dated amendment note"
done

bad=""
for f in "$REPO_ROOT"/docs/adr/*.md; do
    out="$(_form "$f")"
    [[ -n "$out" ]] && bad+="${f##*/}: ${out//$'\n'/; }"$'\n'
done
assert_eq "[F6] every ADR in docs/adr has the form" "" "$bad"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
