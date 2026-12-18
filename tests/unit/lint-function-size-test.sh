#!/usr/bin/env bash
# tests/unit/lint-function-size-test.sh — a function stays short (#2743, ADR-065 §6).
#
# A bash function in the engine's code (core/, scripts/, plugins/ outside their
# tests, and scripts/zbuild) longer than 250 lines fails the lint, unless the
# shrink-only list config/function-size-always-shrink.txt holds it. A listed
# function never grows past its count; one at or under 250, or gone, fails
# until its entry is removed; nothing is added to the list and no count rises.
#
# FS1 [change] a new function of 251 lines fails, named with its file and
#              length; one of 250 passes
# FS2 [change] a function is measured from its first line to its own closing
#              brace: a function defined inside another is measured on its own,
#              and the outer one counts all its lines; a one-line function
#              passes; `function name {`, a comment after the brace and a
#              `name() ( … )` body are read; a heredoc's lines are not code
# FS3 [change] a listed function within its count passes; grown past it fails
# FS4 [change] a listed function now at or under 250, or gone, fails until its
#              entry is removed
# FS5 [change] an entry the branch adds fails; a count the branch raises fails
# FS6 [guard]  tests/, a plugin's tests/ and legacy-DoNotUse/ are not read
# FS7 [change] a malformed entry fails, named
# FS9 [change] a file the lint cannot read fails it, named; a tracked file
#              deleted but not staged is skipped; the rest is still measured
# FS10 [change] with no starting commit found, a warning says the list's
#              shrink rule was not checked
# FS11 [change] a brace on the line after the name is read; a function whose
#              end the lint cannot find fails it, named — never goes unmeasured
# FS12 [change] code after the opening brace, and any name bash accepts, are read
# FS13 [change] a listed file the branch moves (git sees a rename) keeps its
#              entry under its new path; its count still may not rise
# FS8 [change] npm run lint and the CI lint job run it (and so judge the real
#              code and list)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a function stays short (#2743, ADR-065 §6)"
setup_test_env "lint-function-size"

LINT="$REPO_ROOT/scripts/lib/lint-function-size.sh"
LIST=config/function-size-always-shrink.txt

# _fn <file> <name> <body lines> — appends a function of <body lines> + 2 lines.
_fn() {
    mkdir -p "$(dirname "$1")"
    { printf '%s() {\n' "$2"; for ((_i = 0; _i < $3; _i++)); do printf '    : %s\n' "$_i"; done; printf '}\n'; } >> "$1"
}
# _repo <name> — main holds core/big.sh's 300-line big() (listed at 300) and the
# list; the working branch `work` starts there.
_repo() {
    R="$TEST_TEMP_DIR/$1"
    mkdir -p "$R" && git -C "$R" init -q -b main && git -C "$R" config user.email t@t && git -C "$R" config user.name t
    _fn "$R/core/big.sh" big 298
    mkdir -p "$R/config"; printf '%s\n' '# shrink only' '300|core/big.sh|big' > "$R/$LIST"
    git -C "$R" add -A && git -C "$R" commit -qm base && git -C "$R" checkout -qb work
}
_commit() { git -C "$R" add -A && git -C "$R" commit -qm change; }
_lint() { out="$(bash "$LINT" "$R" 2>&1)"; rc=$?; }

# ── FS1 ──────────────────────────────────────────────────────────────────────
_repo fs1; _fn "$R/core/new.sh" long_one 249; _commit; _lint
assert_eq "[FS1] a new function of 251 lines fails" "1" "$rc"
assert_contains "[FS1] ...named with its file, name and length" "$out" "core/new.sh: long_one is 251 lines"
_repo fs1b; _fn "$R/scripts/lib/ok.sh" exactly 248; _commit; _lint
assert_eq "[FS1] a function of 250 lines passes" "0" "$rc"

# ── FS2 ──────────────────────────────────────────────────────────────────────
_repo fs2; mkdir -p "$R/plugins/agent/x"
{ printf 'outer() {\n'
  printf '    inner() {\n'; for _i in $(seq 1 251); do printf '        : %s\n' "$_i"; done; printf '    }\n'
  printf '    short() { :; }\n'
  printf '}\n'
  printf 'one() { :; }\n'
  printf 'function kw {\n'; for _i in $(seq 1 251); do printf '    : %s\n' "$_i"; done; printf '}\n'
} > "$R/plugins/agent/x/plugin.sh"
_commit; _lint
assert_contains "[FS2] a function inside another is measured on its own" "$out" "plugins/agent/x/plugin.sh: inner is 253 lines"
assert_contains "[FS2] ...and the outer one counts all its lines" "$out" "plugins/agent/x/plugin.sh: outer is 256 lines"
assert_contains "[FS2] \`function name {\` is read too" "$out" "plugins/agent/x/plugin.sh: kw is 253 lines"
assert_eq "[FS2] a one-line function is not named" "" "$(grep -E ': (one|short) is' <<< "$out")"
# Other first lines and bodies the engine writes: a comment after the brace, a
# heredoc holding a bare `}`, a body in a subshell `( … )`.
_repo fs2b; mkdir -p "$R/core"
{ printf 'cmt() {   # <arg>\n'; for _i in $(seq 1 251); do printf '    : %s\n' "$_i"; done; printf '}\n'
  printf 'hd() {\n    cat <<EOF\n}\nEOF\n'; for _i in $(seq 1 251); do printf '    : %s\n' "$_i"; done; printf '}\n'
  printf 'hq() {\n    cat <<-'"'"'X'"'"'\n}\n\tX\n'; for _i in $(seq 1 251); do printf '    : %s\n' "$_i"; done; printf '}\n'
  printf 'sub() (\n'; for _i in $(seq 1 251); do printf '    : %s\n' "$_i"; done; printf ')\n'
} > "$R/core/forms.sh"; _commit; _lint
assert_contains "[FS2] a first line with a comment after the brace is read" "$out" "core/forms.sh: cmt is 253 lines"
assert_contains "[FS2] a heredoc holding a bare } does not end the function" "$out" "core/forms.sh: hd is 256 lines"
assert_contains "[FS2] ...nor does a quoted <<- heredoc" "$out" "core/forms.sh: hq is 256 lines"
assert_contains "[FS2] a body in a subshell ( … ) is read" "$out" "core/forms.sh: sub is 253 lines"

# ── FS3 ──────────────────────────────────────────────────────────────────────
_repo fs3; _lint
assert_eq "[FS3] a listed function within its count passes" "0" "$rc"
_repo fs3b; _fn "$R/core/big.sh" other 1; sed -i.bak '2i\
    : grown' "$R/core/big.sh"; rm -f "$R/core/big.sh.bak"; _commit; _lint
assert_eq "[FS3] a listed function grown past its count fails" "1" "$rc"
assert_contains "[FS3] ...saying so" "$out" "core/big.sh: big is 301 lines, more than the $LIST count of 300"

# ── FS4 ──────────────────────────────────────────────────────────────────────
_repo fs4; : > "$R/core/big.sh"; _fn "$R/core/big.sh" big 100; _commit; _lint
assert_eq "[FS4] a listed function at or under 250 fails while listed" "1" "$rc"
assert_contains "[FS4] ...asking for its entry to go" "$out" "core/big.sh: big is 102 lines, at or under 250 now — remove its entry"
printf '%s\n' '# shrink only' '102|core/big.sh|big' > "$R/$LIST"; _commit; _lint
assert_contains "[FS4] ...lowering the count is not enough" "$out" "remove its entry"
printf '# shrink only\n' > "$R/$LIST"; _commit; _lint
assert_eq "[FS4] ...with the entry removed it passes" "0" "$rc"
_repo fs4b; git -C "$R" rm -q core/big.sh; _commit; _lint
assert_contains "[FS4] a listed function that is gone fails until its entry is removed" "$out" "core/big.sh: big is not there"

# ── FS5 ──────────────────────────────────────────────────────────────────────
_repo fs5; _fn "$R/core/new.sh" added 260; printf '262|core/new.sh|added\n' >> "$R/$LIST"; _commit; _lint
assert_contains "[FS5] an entry the branch adds fails" "$out" "core/new.sh|added was added"
_repo fs5b; printf '%s\n' '# shrink only' '310|core/big.sh|big' > "$R/$LIST"; _commit; _lint
assert_contains "[FS5] a count the branch raises fails" "$out" "big's count rose from 300 to 310"

# ── FS13 ─────────────────────────────────────────────────────────────────────
_repo fs13; mkdir -p "$R/plugins/tool"; git -C "$R" mv core/big.sh plugins/tool/big.sh
printf '%s\n' '# shrink only' '300|plugins/tool/big.sh|big' > "$R/$LIST"; _commit; _lint
assert_eq "[FS13] a moved listed file keeps its entry" "0" "$rc"
_repo fs13b; mkdir -p "$R/plugins/tool"; git -C "$R" mv core/big.sh plugins/tool/big.sh
printf '%s\n' '# shrink only' '310|plugins/tool/big.sh|big' > "$R/$LIST"; _commit; _lint
assert_contains "[FS13] ...but its count still may not rise" "$out" "big's count rose from 300 to 310"

# ── FS6 ──────────────────────────────────────────────────────────────────────
_repo fs6
_fn "$R/tests/unit/long-test.sh" t_long 300
_fn "$R/plugins/agent/x/tests/x-test.sh" p_long 300
_fn "$R/legacy-DoNotUse/scripts/old.sh" l_long 300
_commit; _lint
assert_eq "[FS6] tests/, a plugin's tests/ and legacy-DoNotUse/ are not read" "0|" "$rc|$(grep -E 'long is' <<< "$out")"

# ── FS7 ──────────────────────────────────────────────────────────────────────
_repo fs7; printf '%s\n' '# shrink only' '300|core/big.sh|big' 'oops' > "$R/$LIST"; _commit; _lint
assert_contains "[FS7] a malformed entry fails, named" "$out" '"oops" is not'

# ── FS11 ─────────────────────────────────────────────────────────────────────
_repo fs11; mkdir -p "$R/core"
{ printf 'nl()\n{\n'; for _i in $(seq 1 251); do printf '    : %s\n' "$_i"; done; printf '}\n'; } > "$R/core/nl.sh"
{ printf 'tail_close() {\n'; for _i in $(seq 1 3); do printf '    : %s\n' "$_i"; done; printf '    return 0; }\n'; } > "$R/core/tc.sh"
_commit; _lint
assert_contains "[FS11] a brace on the line after the name is read" "$out" "core/nl.sh: nl is 254 lines"
assert_contains "[FS11] a function whose end the lint cannot find fails it, named" "$out" "core/tc.sh: tail_close has no closing brace the lint can find"

# ── FS12 ─────────────────────────────────────────────────────────────────────
_repo fs12; mkdir -p "$R/core"
{ printf 'same_line() { local x=1\n'; for _i in $(seq 1 251); do printf '    : %s\n' "$_i"; done; printf '}\n'
  printf 'odd@name() {\n'; for _i in $(seq 1 251); do printf '    : %s\n' "$_i"; done; printf '}\n'
  printf 'one_liner() { a; b; }\n'
  printf 'prog=%s\n' "'"; printf '    function awk_fn(    i, k) {\n        return 1\n    }\n'; printf '%s\n' "'"
} > "$R/core/shapes.sh"; _commit; _lint
assert_contains "[FS12] code after the opening brace is read" "$out" "core/shapes.sh: same_line is 253 lines"
assert_contains "[FS12] any name bash accepts is read" "$out" "core/shapes.sh: odd@name is 253 lines"
assert_eq "[FS12] a one-line function is still not measured, nor left open" "" "$(grep -E 'one_liner' <<< "$out")"
assert_eq "[FS12] an awk \`function name(\` in a string is not read as bash" "" "$(grep -E 'awk_fn' <<< "$out")"

# ── FS9 ──────────────────────────────────────────────────────────────────────
_repo fs9; _fn "$R/core/a.sh" a_fn 5; _fn "$R/core/b.sh" huge 400; _commit
chmod 000 "$R/core/a.sh"; _lint; chmod 644 "$R/core/a.sh"
assert_eq "[FS9] a file the lint cannot read fails it, named, and the rest is still measured" "1|yes|yes" \
    "$rc|$(grep -q 'core/a.sh: cannot be read' <<< "$out" && echo yes)|$(grep -q 'core/b.sh: huge is 402 lines' <<< "$out" && echo yes)"
mv "$R/core/a.sh" "$TEST_TEMP_DIR/a.sh.away"; _lint
assert_eq "[FS9] a tracked file deleted but not staged is skipped; the rest is still measured" "1|yes" \
    "$rc|$(grep -q 'core/b.sh: huge is 402 lines' <<< "$out" && echo yes)"

# ── FS10 ─────────────────────────────────────────────────────────────────────
_repo fs10; _fn "$R/core/new.sh" added 260; printf '262|core/new.sh|added\n' >> "$R/$LIST"; _commit
git -C "$R" branch -qm main trunkx; _lint
assert_contains "[FS10] with no starting commit found, the lint says what it did not check" "$out" "no commit the branch started from was found"

# ── FS8 ──────────────────────────────────────────────────────────────────────
assert_contains "[FS8] npm run lint runs it" "$(jq -r .scripts.lint "$REPO_ROOT/package.json")" "scripts/lib/lint-function-size.sh"
_ci="$(cat "$REPO_ROOT/.github/workflows/test.yml")"
assert_contains "[FS8] the CI lint job runs it" "$_ci" "run: bash scripts/lib/lint-function-size.sh"
assert_contains "[FS8] ...under a name with the limit it enforces" "$_ci" "Functions stay under 250 lines"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
