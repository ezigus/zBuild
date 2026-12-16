#!/usr/bin/env bash
# tests/unit/lint-function-size-test.sh — a function stays short (#2743, ADR-076 §5).
#
# A bash function in the engine's code (core/, scripts/, plugins/ outside their
# tests, and scripts/zbuild) longer than 150 lines fails the lint, unless the
# shrink-only list config/function-size-always-shrink.txt holds it. A listed
# function never grows past its count; one at or under 150, or gone, fails
# until its entry is removed; nothing is added to the list and no count rises.
#
# FS1 [change] a new function of 151 lines fails, named with its file and
#              length; one of 150 passes
# FS2 [change] a function is measured from its first line to its own closing
#              brace: a function defined inside another is measured on its own,
#              and the outer one counts all its lines; a one-line function
#              passes; `function name {` is read too
# FS3 [change] a listed function within its count passes; grown past it fails
# FS4 [change] a listed function now at or under 150, or gone, fails until its
#              entry is removed
# FS5 [change] an entry the branch adds fails; a count the branch raises fails
# FS6 [guard]  tests/, a plugin's tests/ and legacy-DoNotUse/ are not read
# FS7 [change] a malformed entry fails, named
# FS8 [change] npm run lint runs it, and the real list is clean
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a function stays short (#2743, ADR-076 §5)"
setup_test_env "lint-function-size"

LINT="$REPO_ROOT/scripts/lib/lint-function-size.sh"
LIST=config/function-size-always-shrink.txt

# _fn <file> <name> <body lines> — appends a function of <body lines> + 2 lines.
_fn() {
    mkdir -p "$(dirname "$1")"
    { printf '%s() {\n' "$2"; for ((_i = 0; _i < $3; _i++)); do printf '    : %s\n' "$_i"; done; printf '}\n'; } >> "$1"
}
# _repo <name> — main holds core/big.sh's 200-line big() (listed at 200) and the
# list; the working branch `work` starts there.
_repo() {
    R="$TEST_TEMP_DIR/$1"
    mkdir -p "$R" && git -C "$R" init -q -b main && git -C "$R" config user.email t@t && git -C "$R" config user.name t
    _fn "$R/core/big.sh" big 198
    mkdir -p "$R/config"; printf '%s\n' '# shrink only' '200|core/big.sh|big' > "$R/$LIST"
    git -C "$R" add -A && git -C "$R" commit -qm base && git -C "$R" checkout -qb work
}
_commit() { git -C "$R" add -A && git -C "$R" commit -qm change; }
_lint() { out="$(bash "$LINT" "$R" 2>&1)"; rc=$?; }

# ── FS1 ──────────────────────────────────────────────────────────────────────
_repo fs1; _fn "$R/core/new.sh" long_one 149; _commit; _lint
assert_eq "[FS1] a new function of 151 lines fails" "1" "$rc"
assert_contains "[FS1] ...named with its file, name and length" "$out" "core/new.sh: long_one is 151 lines"
_repo fs1b; _fn "$R/scripts/lib/ok.sh" exactly 148; _commit; _lint
assert_eq "[FS1] a function of 150 lines passes" "0" "$rc"

# ── FS2 ──────────────────────────────────────────────────────────────────────
_repo fs2; mkdir -p "$R/plugins/agent/x"
{ printf 'outer() {\n'
  printf '    inner() {\n'; for _i in $(seq 1 151); do printf '        : %s\n' "$_i"; done; printf '    }\n'
  printf '    short() { :; }\n'
  printf '}\n'
  printf 'one() { :; }\n'
  printf 'function kw {\n'; for _i in $(seq 1 151); do printf '    : %s\n' "$_i"; done; printf '}\n'
} > "$R/plugins/agent/x/plugin.sh"
_commit; _lint
assert_contains "[FS2] a function inside another is measured on its own" "$out" "plugins/agent/x/plugin.sh: inner is 153 lines"
assert_contains "[FS2] ...and the outer one counts all its lines" "$out" "plugins/agent/x/plugin.sh: outer is 156 lines"
assert_contains "[FS2] \`function name {\` is read too" "$out" "plugins/agent/x/plugin.sh: kw is 153 lines"
assert_eq "[FS2] a one-line function is not named" "" "$(grep -E ': (one|short) is' <<< "$out")"

# ── FS3 ──────────────────────────────────────────────────────────────────────
_repo fs3; _lint
assert_eq "[FS3] a listed function within its count passes" "0" "$rc"
_repo fs3b; _fn "$R/core/big.sh" other 1; sed -i.bak '2i\
    : grown' "$R/core/big.sh"; rm -f "$R/core/big.sh.bak"; _commit; _lint
assert_eq "[FS3] a listed function grown past its count fails" "1" "$rc"
assert_contains "[FS3] ...saying so" "$out" "core/big.sh: big is 201 lines, more than the $LIST count of 200"

# ── FS4 ──────────────────────────────────────────────────────────────────────
_repo fs4; : > "$R/core/big.sh"; _fn "$R/core/big.sh" big 100; _commit; _lint
assert_eq "[FS4] a listed function at or under 150 fails while listed" "1" "$rc"
assert_contains "[FS4] ...asking for its entry to go" "$out" "core/big.sh: big is 102 lines, at or under 150 now — remove its entry"
printf '%s\n' '# shrink only' '102|core/big.sh|big' > "$R/$LIST"; _commit; _lint
assert_contains "[FS4] ...lowering the count is not enough" "$out" "remove its entry"
printf '# shrink only\n' > "$R/$LIST"; _commit; _lint
assert_eq "[FS4] ...with the entry removed it passes" "0" "$rc"
_repo fs4b; git -C "$R" rm -q core/big.sh; _commit; _lint
assert_contains "[FS4] a listed function that is gone fails until its entry is removed" "$out" "core/big.sh: big is not there"

# ── FS5 ──────────────────────────────────────────────────────────────────────
_repo fs5; _fn "$R/core/new.sh" added 160; printf '162|core/new.sh|added\n' >> "$R/$LIST"; _commit; _lint
assert_contains "[FS5] an entry the branch adds fails" "$out" "core/new.sh|added was added"
_repo fs5b; printf '%s\n' '# shrink only' '210|core/big.sh|big' > "$R/$LIST"; _commit; _lint
assert_contains "[FS5] a count the branch raises fails" "$out" "big's count rose from 200 to 210"

# ── FS6 ──────────────────────────────────────────────────────────────────────
_repo fs6
_fn "$R/tests/unit/long-test.sh" t_long 300
_fn "$R/plugins/agent/x/tests/x-test.sh" p_long 300
_fn "$R/legacy-DoNotUse/scripts/old.sh" l_long 300
_commit; _lint
assert_eq "[FS6] tests/, a plugin's tests/ and legacy-DoNotUse/ are not read" "0|" "$rc|$(grep -E 'long is' <<< "$out")"

# ── FS7 ──────────────────────────────────────────────────────────────────────
_repo fs7; printf '%s\n' '# shrink only' '200|core/big.sh|big' 'oops' > "$R/$LIST"; _commit; _lint
assert_contains "[FS7] a malformed entry fails, named" "$out" '"oops" is not'

# ── FS8 ──────────────────────────────────────────────────────────────────────
assert_contains "[FS8] npm run lint runs it" "$(jq -r .scripts.lint "$REPO_ROOT/package.json")" "scripts/lib/lint-function-size.sh"
out="$(bash "$LINT" "$REPO_ROOT" 2>&1)"; rc=$?
assert_eq "[FS8] the real code and list are clean" "0" "$rc"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
