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
# F2  [guard]  a file of exactly 500 lines passes
# F3  [change] a file the never-shrink list matches passes (docs, *.md anywhere,
#              workflows, test-durations.tsv)
# F4  [change] a listed file grown past its recorded count → fail
# F5  [guard]  a listed file nobody touched passes
# F6  [change] a listed file the change edits, still over 500 → fail (committed
#              on the branch, and uncommitted in the working tree)
# F7  [change] a listed file now under 500 whose entry is still there → fail;
#              with the entry removed → pass
# F8  [change] a listed file that no longer exists → fail
# F9  [change] the own-lint file may shrink while over 500 when edited; it may
#              never grow
# F10 [change] an entry the branch adds → fail; a recorded count the branch
#              raises → fail; an own-lint mark the branch adds → fail
# F11 [guard]  a binary file is not counted; legacy-DoNotUse/ is not counted
# F12 [guard]  the list's first appearance is not judged against a base that
#              has none
# F13 [change] the real lists hold what ADR-076 says, and npm run lint runs the
#              lint (which judges the real tree there)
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
    R="$TEST_TEMP_DIR/$1"
    mkdir -p "$R" && cd "$R" || return 1
    git init -q -b main . && git config user.email t@t && git config user.name t
    _lines core/big.sh 600
    _lines config/test-determinism-baseline.txt 700
    _lines core/small.sh 10
    if [[ "${2:-}" != no-list ]]; then
        printf '%s\n' '# never shrink' 'docs/*' '*.md' '.github/workflows/*' 'tests/test-durations.tsv' \
            > config/file-size-never-shrink.txt
        printf '%s\n' '# always shrink' '600|core/big.sh' '700|config/test-determinism-baseline.txt|own-lint' \
            > config/file-size-always-shrink.txt
    fi
    git add -A && git commit -qm base && git checkout -qb work
    cd - >/dev/null || return 1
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

# ── F3 ───────────────────────────────────────────────────────────────────────
_repo f3
_lines "$R/docs/adr/ADR-900-x.md" 900
_lines "$R/plugins/x/README.md" 900
_lines "$R/.github/workflows/w.yml" 900
_lines "$R/tests/test-durations.tsv" 900
_lint
assert_eq "[F3] files the never-shrink list matches pass" "0" "$rc"

# ── F4 / F5 ──────────────────────────────────────────────────────────────────
_repo f4; _lines "$R/core/big.sh" 601; _lint
assert_eq "[F4] a listed file grown past its count fails" "1" "$rc"
assert_contains "[F4] the failure names the file" "$out" "core/big.sh"
assert_contains "[F4] the failure gives its recorded count" "$out" "600"

_repo f5; _lint
assert_eq "[F5] a listed file nobody touched passes" "0" "$rc"
assert_eq "[F5] and says nothing" "" "$out"

# ── F6 ───────────────────────────────────────────────────────────────────────
_repo f6; _lines "$R/core/big.sh" 550; _commit; _lint
assert_eq "[F6] a listed file the branch edits, still over 500, fails" "1" "$rc"
assert_contains "[F6] the failure says to bring it under 500" "$out" "under 500"
assert_contains "[F6] the failure names the file" "$out" "core/big.sh"

_repo f6b; _lines "$R/core/big.sh" 599; _lint
assert_eq "[F6] an uncommitted edit counts too" "1" "$rc"

# ── F7 ───────────────────────────────────────────────────────────────────────
_repo f7; _lines "$R/core/big.sh" 400; _lint
assert_eq "[F7] a listed file under 500 with its entry kept fails" "1" "$rc"
assert_contains "[F7] the failure says to remove its entry" "$out" "remove its entry"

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
_repo f10; _lines "$R/core/new.sh" 800
printf '800|core/new.sh\n' >> "$R/config/file-size-always-shrink.txt"; _commit; _lint
assert_eq "[F10] an entry the branch adds fails" "1" "$rc"
assert_contains "[F10] the failure names it" "$out" "core/new.sh"

_repo f10b; _lines "$R/core/big.sh" 650
sed 's/^600|core\/big.sh$/650|core\/big.sh/' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" \
    && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_lint
assert_eq "[F10] a recorded count the branch raises fails" "1" "$rc"

_repo f10c
sed 's/^600|core\/big.sh$/600|core\/big.sh|own-lint/' "$R/config/file-size-always-shrink.txt" > "$R/l.tmp" \
    && mv "$R/l.tmp" "$R/config/file-size-always-shrink.txt"
_lines "$R/core/big.sh" 550; _lint
assert_eq "[F10] an own-lint mark the branch adds fails" "1" "$rc"

# ── F11 ──────────────────────────────────────────────────────────────────────
_repo f11
{ for _i in $(seq 1 600); do printf 'a\0b\n'; done; } > "$R/core/blob.bin"
_lines "$R/legacy-DoNotUse/old.sh" 900
_lint
assert_eq "[F11] a binary file and legacy-DoNotUse/ are not counted" "0" "$rc"

# ── F12 ──────────────────────────────────────────────────────────────────────
_repo f12 no-list
printf '%s\n' 'docs/*' > "$R/config/file-size-never-shrink.txt"
printf '%s\n' '600|core/big.sh' '700|config/test-determinism-baseline.txt|own-lint' \
    > "$R/config/file-size-always-shrink.txt"
_commit; _lint
assert_eq "[F12] the lists' first appearance passes" "0" "$rc"

# ── F13 ──────────────────────────────────────────────────────────────────────
_never="$(cat "$REPO_ROOT/config/file-size-never-shrink.txt" 2>/dev/null)"
for _p in 'docs/*' '*.md' '.github/workflows/*' 'tests/test-durations.tsv'; do
    assert_contains "[F13] the never-shrink list holds $_p" "$_never" "$_p"
done
assert_contains "[F13] the determinism baseline is marked own-lint" \
    "$(cat "$REPO_ROOT/config/file-size-always-shrink.txt" 2>/dev/null)" "|config/test-determinism-baseline.txt|own-lint"
assert_eq "[F13] npm run lint runs it" "1" "$(grep -c 'lint-file-size.sh' "$REPO_ROOT/package.json")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
