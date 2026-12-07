#!/usr/bin/env bash
# tests/unit/lint-file-size-test.sh — files stay under 500 lines (#2673, ADR-076).
#
# Why: "Keep files under 500 lines" lived in .zbuild/rules.md as prose; nothing
# checked it, and 57 tracked files had grown past it (core/pipeline/runner.sh to
# 4,492). The lint fails a file over 500 lines unless one of two lists holds it:
# the never-shrink list (docs, workflows, the test-durations data — patterns), or
# the always-shrink list (each file over 500 when the rule came in, with its
# count then). A listed file never grows; a change that edits one brings it
# under 500 and removes its entry; nothing is ever added. The determinism
# baseline is marked `own-lint`: it shrinks by its own lint, so editing it does
# not have to bring it under 500.
#
# F1  [change] a new file over 500 lines, on no list → fail, named, with its count
# F2  [guard]  a file of exactly 500 lines passes; a line ends at LF, so a file
#              of 900 CRLF lines is 900 lines
# F3  [change] a file the never-shrink list matches passes (docs, READMEs,
#              workflows, test-durations.tsv), committed or not; a long prompt
#              file is not a doc, and code under docs/ is not a doc
# F4  [change] a listed file grown past its recorded count → fail
# F5  [guard]  a listed file nobody touched passes
# F6  [change] a listed file the change edits must be shorter than its count at
#              the branch's start, and its count lowered to its new length; it
#              need not reach 500 (committed on the branch, and uncommitted)
# F7  [change] a listed file now under 500 whose entry is still there → fail;
#              with the entry removed → pass
# F8  [change] a listed file that no longer exists → fail
# F9  [change] the own-lint file may shrink while over 500 when edited; it may
#              never grow
# F10 [change] an entry the branch adds → fail; a recorded count the branch
#              raises → fail; an own-lint mark the branch adds → fail
# F11 [change] every file is counted as text, a binary one too (one NUL must not
#              hide a script); an ignored file and legacy-DoNotUse/ are not
#              counted (review on #2673)
# F12 [guard]  the list's first appearance is not judged against a base that
#              has none
# F13 [change] the real lists hold what ADR-076 says (the human-review line too),
#              and npm run lint and the CI lint job (with main's history) run it
# F14 [change] with no starting commit found, counts are still judged and the
#              lint says what it did not check (review on #2673)
# F15 [change] a pattern the branch adds to the never-shrink list is named in a
#              warning for its human review; an always-shrink entry wins over a
#              never-shrink pattern (review on #2673)
# F16 [change] git's attributes cannot make a text file binary: a file is
#              binary by its content (review on #2673)
# F17 [change] a git that fails outright fails the lint, saying so (review on #2673)
# F18 [change] a malformed always-shrink entry fails, named
# F19 [change] a git diff, ls-tree or show that fails (real git, its objects made
#              unreadable) fails the lint, with git's own message; a list
#              missing at the starting commit is not a failure, and one whose
#              stored copy cannot be read is not taken for missing
# F20 [change] every line the lint prints starts with its name and holds no
#              control character, so no file name or pattern can forge a CI
#              annotation
# F21 [change] a file name with a non-ASCII letter is read as written
# F22 [change] a count is plain decimal: a leading zero is a malformed entry, so
#              it cannot turn the own-lint file's cap off (review on #2673)
# F23 [change] a colour setting in git's config does not change what is counted
# F24 [change] a % in an added pattern reaches the warning as written
# F25 [change] a file git cannot read fails the lint with git's own words: it is
#              never skipped as uncounted (review on #2673)
# F26 [guard]  a symlink is not read: a link to a long file is not named, and a
#              long file it points to is named by its own path
# F27 [change] a tracked file a .gitignore line matches is still counted: a
#              listed file grown under one, or a new file added past it, fails
#              (review on #2673)
# F28 [change] a tracked file with a filter attribute (Git LFS, any filter) or
#              a working-tree-encoding fails: a checkout holds something other
#              than the file; a file whose filter is unset (-filter) passes
#              (review on #2673)
# F29 [change] a tracked file whose name git quotes (a quote mark, a backslash,
#              a tab) is still asked for its attributes: one with a filter
#              fails; a short one with none passes (review on #2673)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "files stay under 500 lines (#2673, ADR-076)"
setup_test_env "lint-file-size"

LINT="$REPO_ROOT/scripts/lib/lint-file-size.sh"

_lines() { mkdir -p "$(dirname "$1")"; seq 1 "$2" > "$1"; }   # _lines <file> <n>

# _repo <name> [no-list] — a repository whose main commit holds the two lists,
# a listed file (600 lines), the own-lint baseline (700) and a small file; the
# working branch `work` starts there. With no-list, main holds neither list.
_repo() {
    local kind="${2:-list}" tpl
    tpl="$TEST_TEMP_DIR/_tpl-$kind"
    if [[ ! -d "$tpl" ]]; then
        mkdir -p "$tpl" && cd "$tpl" || return 1
        git init -q -b main . && git config user.email t@t && git config user.name t
        _lines core/big.sh 600
        _lines config/test-determinism-baseline.txt 700
        _lines core/small.sh 10
        if [[ "$kind" != no-list ]]; then
            printf '%s\n' '# never shrink' 'docs/*.md' 'README.md' '*/README.md' '.github/workflows/*.yml' 'tests/test-durations.tsv' \
                > config/file-size-never-shrink.txt
            printf '%s\n' '# always shrink' '600|core/big.sh' '700|config/test-determinism-baseline.txt|own-lint' \
                > config/file-size-always-shrink.txt
        fi
        git add -A && git commit -qm base && git checkout -qb work
        cd - >/dev/null || return 1
    fi
    R="$TEST_TEMP_DIR/$1"
    # A copy's files are new to git's index: refresh it, so git diff reads only
    # what really changed.
    cp -R "$tpl" "$R" || return 1
    git -C "$R" update-index -q --refresh >/dev/null || true
}
# _hide_object <rev> — move the starting commit's object for <rev> out of the
# store, so real git cannot read it.
_hide_object() {
    local o; o="$(git -C "$R" rev-parse "$1")" || return 1
    mkdir -p "$TEST_TEMP_DIR/hidden" && mv "$R/.git/objects/${o:0:2}/${o:2}" "$TEST_TEMP_DIR/hidden/$o"
}
_commit() { git -C "$R" add -A && git -C "$R" commit -qm change; }
_lint() { out="$(bash "$LINT" "$R" 2>&1)"; rc=$?; }

# ── F1 / F2 ──────────────────────────────────────────────────────────────────
_repo f1; _lines "$R/core/new.sh" 501; _lint
assert_eq "[F1] a new file over 500 lines fails" "1" "$rc"
assert_contains "[F1] the failure names the file" "$out" "core/new.sh"
assert_contains "[F1] the failure gives its count" "$out" "501 lines"

_repo f2; _lines "$R/core/new.sh" 500; _lint
assert_eq "[F2] a file of exactly 500 lines passes" "0" "$rc"
_repo f2b; { for _i in $(seq 1 900); do printf 'x\r\n'; done; } > "$R/core/crlf.txt"; _lint
assert_contains "[F2] 900 CRLF lines are 900 lines" "$out" "core/crlf.txt: 900 lines"

# ── F3 ───────────────────────────────────────────────────────────────────────
_repo f3
_lines "$R/docs/adr/ADR-900-x.md" 900
_lines "$R/plugins/x/README.md" 900
_lines "$R/.github/workflows/w.yml" 900
_lines "$R/tests/test-durations.tsv" 900
_lint
assert_eq "[F3] files the never-shrink list matches pass" "0" "$rc"
assert_eq "[F3] and the lint says nothing about them" "" "$out"
_repo f3b; _lines "$R/plugins/x/prompts/main.md" 600; _lint
assert_eq "[F3] a long prompt file is not a doc: it fails" "1" "$rc"
_repo f3c; _lines "$R/docs/tools/render.sh" 900; _lint
assert_eq "[F3] code under docs/ is not a doc: it fails" "1" "$rc"
_repo f3d; _lines "$R/docs/adr/ADR-901-x.md" 900; _commit; _lint
assert_eq "[F3] a long new doc, committed, passes" "0" "$rc"
assert_eq "[F3] and the lint says nothing about it" "" "$out"

# ── F4 / F5 ──────────────────────────────────────────────────────────────────
_repo f4; _lines "$R/core/big.sh" 601; _lint
assert_eq "[F4] a listed file grown past its count fails" "1" "$rc"
assert_contains "[F4] the failure names the file" "$out" "core/big.sh"
assert_contains "[F4] the failure gives its recorded count" "$out" "600"

_repo f5; _lint
assert_eq "[F5] a listed file nobody touched passes" "0" "$rc"
assert_eq "[F5] and says nothing" "" "$out"

# ── F6 ───────────────────────────────────────────────────────────────────────
# Decided with the user 2026-12-07: a listed file shrinks over time — a change
# that edits one makes it shorter and lowers its count to its new length; it
# need not reach 500 in that change.
_repo f6; sed '1s/.*/x/' "$R/core/big.sh" > "$R/b.tmp" && mv "$R/b.tmp" "$R/core/big.sh"; _commit; _lint
assert_eq "[F6] a listed file the branch edits and leaves no shorter fails" "1" "$rc"
assert_contains "[F6] the failure says to make it shorter" "$out" "shorter than its 600 lines"
assert_contains "[F6] the failure names the file" "$out" "core/big.sh"

_repo f6c; _lines "$R/core/big.sh" 550; _commit; _lint
assert_eq "[F6] shorter, its count left at 600, fails" "1" "$rc"
assert_contains "[F6] the failure says to lower its count" "$out" "lower its count in config/file-size-always-shrink.txt to 550"

_repo f6d; _lines "$R/core/big.sh" 550
sed 's/^600|core\/big.sh$/550|core\/big.sh/' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_commit; _lint
assert_eq "[F6] shorter, its count lowered to its length, passes though over 500" "0" "$rc"

_repo f6b; _lines "$R/core/big.sh" 599; _lint
assert_eq "[F6] an uncommitted edit counts too" "1" "$rc"

# ── F7 ───────────────────────────────────────────────────────────────────────
_repo f7; _lines "$R/core/big.sh" 500; _lint
assert_eq "[F7] a listed file under 500 with its entry kept fails" "1" "$rc"
assert_contains "[F7] the failure says it is under 500 now" "$out" "under 500 now"
_repo f7e; : > "$R/core/big.sh"; _lint
assert_eq "[F7] a listed file emptied, its entry kept, fails" "1" "$rc"
assert_contains "[F7] and says no lines are counted" "$out" "no lines are counted"
_repo f7c; _lines "$R/config/test-determinism-baseline.txt" 400; _lint
assert_eq "[F7] the own-lint file under 500 with its entry kept fails too" "1" "$rc"
assert_contains "[F7] and says it is under 500 now" "$out" "under 500 now"

_repo f7b; _lines "$R/core/big.sh" 400
grep -v 'core/big.sh' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" \
    && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_lint
assert_eq "[F7] with the entry removed it passes" "0" "$rc"

# ── F8 ───────────────────────────────────────────────────────────────────────
_repo f8; git -C "$R" rm -q core/big.sh; _commit; _lint
assert_eq "[F8] a listed file that no longer exists fails" "1" "$rc"
assert_contains "[F8] the failure names it" "$out" "core/big.sh"

# ── F9 ───────────────────────────────────────────────────────────────────────
_repo f9; _lines "$R/config/test-determinism-baseline.txt" 650; _commit; _lint
assert_eq "[F9] the own-lint file may shrink while over 500" "0" "$rc"

_repo f9b; _lines "$R/config/test-determinism-baseline.txt" 701; _lint
assert_eq "[F9] the own-lint file may never grow" "1" "$rc"

# ── F10 ──────────────────────────────────────────────────────────────────────
_repo f10; _lines "$R/core/other.sh" 700; git -C "$R" checkout -q main; _commit; git -C "$R" checkout -q work
git -C "$R" merge -q main
printf '700|core/other.sh\n' >> "$R/config/file-size-always-shrink.txt"; _commit; _lint
assert_eq "[F10] an entry the branch adds fails" "1" "$rc"
assert_contains "[F10] the failure says it was added" "$out" "core/other.sh was added"

_repo f10b
sed 's/^600|core\/big.sh$/650|core\/big.sh/' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" \
    && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_lint
assert_eq "[F10] a recorded count the branch raises fails" "1" "$rc"
assert_contains "[F10] the failure says the count rose" "$out" "count rose from 600 to 650"

_repo f10c
sed 's/^600|core\/big.sh$/600|core\/big.sh|own-lint/' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" \
    && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_lines "$R/core/big.sh" 550; _lint
assert_eq "[F10] an own-lint mark the branch adds fails" "1" "$rc"

# ── F11 ──────────────────────────────────────────────────────────────────────
_repo f11
_lines "$R/legacy-DoNotUse/old.sh" 900
printf 'ign/\n' > "$R/.gitignore"; _lines "$R/ign/x.sh" 900
_lint
assert_eq "[F11] an ignored file and legacy-DoNotUse/ are not counted" "0" "$rc"
_repo f11b
{ for _i in $(seq 1 600); do printf 'a\0b\n'; done; } > "$R/core/blob.bin"
{ seq 1 100; printf '# pad \0 here\n'; seq 1 700; } > "$R/core/nul.sh"
_lint
assert_eq "[F11] a file with a NUL is still counted" "1" "$rc"
assert_contains "[F11] a binary file is named" "$out" "core/blob.bin"
assert_contains "[F11] a script with one NUL is named" "$out" "core/nul.sh"

# ── F12 ──────────────────────────────────────────────────────────────────────
_repo f12 no-list
printf '%s\n' 'docs/*' > "$R/config/file-size-never-shrink.txt"
printf '%s\n' '600|core/big.sh' '700|config/test-determinism-baseline.txt|own-lint' \
    > "$R/config/file-size-always-shrink.txt"
_commit; _lint
assert_eq "[F12] the lists' first appearance passes" "0" "$rc"

# ── F13 ──────────────────────────────────────────────────────────────────────
_never="$(cat "$REPO_ROOT/config/file-size-never-shrink.txt" 2>/dev/null)"
for _p in 'docs/*.md' '*/README.md' '.github/workflows/*.yml' 'tests/test-durations.tsv'; do
    assert_contains "[F13] the never-shrink list holds $_p" "$_never" "$_p"
done
assert_contains "[F13] the determinism baseline is marked own-lint" \
    "$(cat "$REPO_ROOT/config/file-size-always-shrink.txt" 2>/dev/null)" "|config/test-determinism-baseline.txt|own-lint"
assert_contains "[F13] the never-shrink list says adding needs a human's review" "$_never" "needs a human's review"
assert_eq "[F13] npm run lint runs it" "1" "$(grep -c 'lint-file-size.sh' "$REPO_ROOT/package.json")"
_ci="$(cat "$REPO_ROOT/.github/workflows/test.yml")"
assert_contains "[F13] the CI lint job runs it" "$_ci" "run: bash scripts/lib/lint-file-size.sh"
_lintjob="${_ci#*$'\n  lint:\n'}"; _lintjob="${_lintjob%%$'\n  unit:'*}"
assert_contains "[F13] the CI lint job checks out main's history" "$_lintjob" "fetch-depth: 0"

# ── F14 ──────────────────────────────────────────────────────────────────────
_repo f14; git -C "$R" branch -q -m main trunk-gone; _lines "$R/core/big.sh" 601; _lint
assert_eq "[F14] with no starting commit, a grown file still fails" "1" "$rc"
assert_contains "[F14] and the lint says what it did not check" "$out" "no commit the branch started from was found"
assert_contains "[F14] as a warning the CI run shows" "$out" "::warning"

# ── F15 ──────────────────────────────────────────────────────────────────────
_repo f15; printf 'core/*\n' >> "$R/config/file-size-never-shrink.txt"; _lines "$R/core/new.sh" 900; _commit; _lint
assert_contains "[F15] an added never-shrink pattern is named in a warning" "$out" "core/*"
assert_contains "[F15] the warning asks for a human's review" "$out" "human's review"
_repo f15c; printf '%s\n' 'core/*' 'lib/*' >> "$R/config/file-size-never-shrink.txt"; _commit; _lint
assert_contains "[F15] every added pattern is in one warning" "$out" '2 pattern(s) added: "core/*", "lib/*"'
_nwarn=0; while IFS= read -r _ln; do [[ "$_ln" == "::warning file=config/file-size-never-shrink.txt"* ]] && _nwarn=$((_nwarn + 1)); done <<< "$out"
assert_eq "[F15] and only one warning line" "1" "$_nwarn"
_repo f15b; printf 'core/*\n' >> "$R/config/file-size-never-shrink.txt"; _lines "$R/core/big.sh" 601; _lint
assert_eq "[F15] an always-shrink entry wins over a never-shrink pattern" "1" "$rc"

# ── F16 ──────────────────────────────────────────────────────────────────────
_repo f16; printf 'core/** -diff\n' > "$R/.gitattributes"; _lines "$R/core/new.sh" 900; _lint
assert_eq "[F16] a file .gitattributes calls binary is still counted" "1" "$rc"
assert_contains "[F16] and named" "$out" "core/new.sh"

# ── F17 ──────────────────────────────────────────────────────────────────────
_repo f17; _bad_cfg="$TEST_TEMP_DIR/bad.gitconfig"; printf '[core\n' > "$_bad_cfg"
out="$(GIT_CONFIG_GLOBAL="$_bad_cfg" bash "$LINT" "$R" 2>&1)"; rc=$?
assert_eq "[F17] a git that fails outright fails the lint" "1" "$rc"
assert_contains "[F17] and says git failed" "$out" "git grep failed"

# ── F18 ──────────────────────────────────────────────────────────────────────
_repo f18; printf '600 | core/other.sh\n' >> "$R/config/file-size-always-shrink.txt"; _lint
assert_eq "[F18] a malformed entry fails" "1" "$rc"
assert_contains "[F18] and is named" "$out" '"600 | core/other.sh" is not'
_repo f18b; sed 's/^600|core\/big.sh$/600|core\/big.sh|own-lnt/' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" \
    && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_lint
assert_eq "[F18] a misspelt mark is malformed too" "1" "$rc"
assert_contains "[F18] and is named" "$out" '"600|core/big.sh|own-lnt" is not'

# ── F19 ──────────────────────────────────────────────────────────────────────
_repo f19; _lines "$R/core/small.sh" 20; _commit; _hide_object 'main^{tree}'; _lint
assert_eq "[F19] a git diff that fails fails the lint" "1" "$rc"
assert_contains "[F19] and says so" "$out" "git diff failed"
assert_contains "[F19] with git's own message" "$out" "lint-file-size:   "
# The list is unchanged, so git diff never reads its copy: git show is the call
# that meets it (a changed list fails at git diff, also loudly).
_repo f19b; _hide_object 'main:config/file-size-always-shrink.txt'; _lint
assert_eq "[F19] a list whose stored copy cannot be read fails the lint" "1" "$rc"
assert_contains "[F19] and says git show failed" "$out" "git show failed"
# The list folder's tree unreadable while git diff can still use the index's
# cached copy of it: git ls-tree is the call that meets it.
_repo f19d; _hide_object 'main:config'; _lint
assert_eq "[F19] a git ls-tree that fails fails the lint" "1" "$rc"
assert_contains "[F19] and says so" "$out" "git ls-tree failed"
_repo f19c no-list
printf '%s\n' 'docs/*.md' > "$R/config/file-size-never-shrink.txt"
printf '%s\n' '600|core/big.sh' '700|config/test-determinism-baseline.txt|own-lint' > "$R/config/file-size-always-shrink.txt"
_lint
assert_eq "[F19] a list missing at the starting commit is not a failure" "0" "$rc"

# ── F20 ──────────────────────────────────────────────────────────────────────
_repo f20; printf 'foo\r::notice::forged\n' >> "$R/config/file-size-never-shrink.txt"
printf '600|x\r::error::forged\n' >> "$R/config/file-size-always-shrink.txt"
_lines "$R/core/::warning title=ok::hi" 600; _lint
assert_eq "[F20] the long file still fails" "1" "$rc"
assert_contains "[F20] a name with colons is read whole" "$out" "core/::warning title=ok::hi: 600 lines"
_cr=$'\r'
assert_eq "[F20] no line holds a carriage return" "0" "$([[ "$out" == *"$_cr"* ]] && echo 1 || echo 0)"
_stray=""
while IFS= read -r _ln; do
    [[ "$_ln" == "lint-file-size:"* || "$_ln" == "::warning file=config/"* ]] || _stray+="$_ln"$'\n'
done <<< "$out"
assert_eq "[F20] every line starts with the lint's name or is its own warning" "" "$_stray"

# ── F21 ──────────────────────────────────────────────────────────────────────
_repo f21; _lines "$R/core/bé.sh" 600; _lint
assert_eq "[F21] a non-ASCII long code file fails" "1" "$rc"
assert_contains "[F21] named as written" "$out" "core/bé.sh: 600 lines"
_repo f21b; _lines "$R/docs/é.md" 900; _lint
assert_eq "[F21] a non-ASCII doc matches docs/*.md and passes" "0" "$rc"

# ── F22 ──────────────────────────────────────────────────────────────────────
_repo f22
sed 's/^700|config/0900|config/' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" \
    && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_lines "$R/config/test-determinism-baseline.txt" 5000; _lint
assert_eq "[F22] a leading-zero count cannot turn the own-lint cap off" "1" "$rc"
assert_contains "[F22] it is a malformed entry" "$out" '"0900|config/test-determinism-baseline.txt|own-lint" is not'

# ── F23 ──────────────────────────────────────────────────────────────────────
_repo f23; _lines "$R/core/new.sh" 900
out="$(GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=color.grep GIT_CONFIG_VALUE_0=always \
    GIT_CONFIG_KEY_1=color.ui GIT_CONFIG_VALUE_1=always bash "$LINT" "$R" 2>&1)"; rc=$?
assert_eq "[F23] with colour forced, a long file still fails" "1" "$rc"
assert_contains "[F23] named as written" "$out" "lint-file-size: core/new.sh: 900 lines"

# ── F24 ──────────────────────────────────────────────────────────────────────
_repo f24; printf 'x%%0A::error::y\n' >> "$R/config/file-size-never-shrink.txt"; _lint
assert_contains "[F24] a % reaches the warning escaped, as written" "$out" '1 pattern(s) added: "x%250A::error::y"'

# ── F25 ──────────────────────────────────────────────────────────────────────
_repo f25; _lines "$R/core/hidden.sh" 900; chmod 000 "$R/core/hidden.sh"
if [[ -r "$R/core/hidden.sh" ]]; then
    printf '  (F25 skipped: this user can read a mode-000 file)\n'
else
    _lint
    assert_eq "[F25] a file git cannot read fails the lint" "1" "$rc"
    assert_contains "[F25] with git's own words" "$out" "core/hidden.sh"
    assert_contains "[F25] as a git grep problem" "$out" "git grep"
fi
chmod 644 "$R/core/hidden.sh"

# ── F26 ──────────────────────────────────────────────────────────────────────
_repo f26; _lines "$TEST_TEMP_DIR/outside-600.txt" 600; ln -s "$TEST_TEMP_DIR/outside-600.txt" "$R/core/link.sh"
git -C "$R" add core/link.sh; _commit; _lint
assert_eq "[F26] a link to a long file outside is not read" "0" "$rc"
_repo f26b; _lines "$R/core/real.sh" 600; ln -s real.sh "$R/core/link.sh"; _lint
assert_contains "[F26] the long file is named by its own path" "$out" "core/real.sh: 600 lines"
_link_named=0; [[ "$out" == *"core/link.sh"* ]] && _link_named=1
assert_eq "[F26] the link is not named" "0" "$_link_named"

# ── F27 ──────────────────────────────────────────────────────────────────────
_repo f27; printf 'core/big.sh\n' > "$R/.gitignore"; _lines "$R/core/big.sh" 700
grep -v 'core/big.sh' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" \
    && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_commit; _lint
assert_eq "[F27] a listed file grown under a .gitignore line, its entry removed, fails" "1" "$rc"
assert_contains "[F27] named" "$out" "core/big.sh: 700 lines"
_repo f27b; printf 'core/forced.sh\n' > "$R/.gitignore"; _lines "$R/core/forced.sh" 900
git -C "$R" add -f core/forced.sh; _commit; _lint
assert_eq "[F27] a new file added past a .gitignore line fails" "1" "$rc"
assert_contains "[F27] named" "$out" "core/forced.sh: 900 lines"

# ── F28 ──────────────────────────────────────────────────────────────────────
_repo f28; printf '%s\n' 'core/new.sh filter=lfs diff=lfs merge=lfs -text' 'core/c.sh filter=crypt' \
    'core/*.txt filter=lfs working-tree-encoding=ISO-8859-1' 'core/small.txt -filter -working-tree-encoding' 'core/e.sh working-tree-encoding=ISO-8859-1' \
    'legacy-DoNotUse/l.sh filter=crypt' > "$R/.gitattributes"
printf 'a\n' > "$R/core/c.sh"; printf 'a\n' > "$R/core/small.txt"; printf 'a\n' > "$R/core/e.sh"
mkdir -p "$R/legacy-DoNotUse"; printf 'a\n' > "$R/legacy-DoNotUse/l.sh"
printf 'version https://git-lfs.github.com/spec/v1\noid sha256:%064d\nsize 9000\n' 0 > "$R/core/new.sh"
git -C "$R" -c filter.lfs.clean=cat -c filter.lfs.smudge=cat -c filter.crypt.clean=cat -c filter.crypt.smudge=cat \
    add .gitattributes core/new.sh core/c.sh core/small.txt core/e.sh legacy-DoNotUse/l.sh; _commit; _lint
assert_eq "[F28] a tracked file with a filter attribute fails" "1" "$rc"
assert_contains "[F28] named, with its filter" "$out" "core/new.sh: has the git attribute filter=lfs"
assert_contains "[F28] any filter, not only LFS" "$out" "core/c.sh: has the git attribute filter=crypt"
assert_contains "[F28] a working-tree-encoding too" "$out" "core/e.sh: has the git attribute working-tree-encoding=ISO-8859-1"
_small_named=0; [[ "$out" == *"core/small.txt"* ]] && _small_named=1
assert_eq "[F28] a file whose filter and encoding are unset passes" "0" "$_small_named"
_legacy_named=0; [[ "$out" == *"legacy-DoNotUse/l.sh"* ]] && _legacy_named=1
assert_eq "[F28] legacy-DoNotUse/ is not read for attributes either" "0" "$_legacy_named"
assert_contains "[F28] the message names where an attribute can come from" "$out" "core.attributesFile"

# ── F29 ──────────────────────────────────────────────────────────────────────
_repo f29; printf '%s\n' 'core/q* filter=crypt' 'core/b* filter=crypt' 'core/t* filter=crypt' > "$R/.gitattributes"
printf 'a\n' > "$R/core/q\"uote.sh"; printf 'a\n' > "$R/core/b\\sl.sh"; printf 'a\n' > "$R/core/t"$'\t'"ab.sh"
printf 'a\n' > "$R/core/plain\"name.sh"
git -C "$R" -c filter.crypt.clean=cat -c filter.crypt.smudge=cat add -A; _commit; _lint
assert_eq "[F29] quoted names with a filter fail" "1" "$rc"
assert_contains "[F29] a quote mark in the name" "$out" 'uote.sh": has the git attribute filter=crypt'
assert_contains "[F29] a backslash in the name" "$out" 'sl.sh": has the git attribute filter=crypt'
assert_contains "[F29] a tab in the name" "$out" 'ab.sh": has the git attribute filter=crypt'
_plain_named=0; [[ "$out" == *plain* ]] && _plain_named=1
assert_eq "[F29] a short quoted name with no filter passes" "0" "$_plain_named"
_repo f29b; _lines "$R/docs/q\"x.md" 600; _lines "$R/docs/plain.md" 600; _lint
assert_contains "[F29] a long doc whose name git quotes matches no pattern: it fails" "$out" '"docs/q\"x.md": 600 lines'
_pd=0; [[ "$out" == *"docs/plain.md"* ]] && _pd=1
assert_eq "[F29] a long plain doc still passes" "0" "$_pd"


cleanup_test_env
print_test_results
exit $((FAIL > 0))
