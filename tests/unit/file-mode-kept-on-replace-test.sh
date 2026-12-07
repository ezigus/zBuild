#!/usr/bin/env bash
# tests/unit/file-mode-kept-on-replace-test.sh — a file the engine rewrites
# keeps its permission bits (#2225 §1).
#
# Why: #2219, #2221 and #2223 each flipped test files 100755 → 100644. The
# stale-tag step rewrote every declared testfile as `awk … > f.tmp && mv f.tmp f`
# (plugins/agent/test-author/plugin.sh) and atomic_write has the same temp+mv
# shape: the new file gets default permissions, so an executable loses its bit.
#
# P1 [change] atomic_write over an executable file keeps it executable
# P2 [change] the stale-tag step keeps a testfile executable (and still rewrites it)
# P3 [guard]  a NEW file from atomic_write is not made executable
# P4 [change] replace_keep_mode puts a file in place with the target's mode
# P5 [change] ...with GNU stat (Linux) as well as BSD stat (macOS) — GNU reads
#             `stat -f` as "file-system status" and prints a block to stdout
#             (review #2229); simulated here with coreutils' gstat as `stat`
# P6 [change] atomic_write starts no df, dirname, tail or awk: its directory is
#             a parameter expansion, and the free-space check is gone (a full
#             disk fails the write itself — ADR-065 §5, round 4)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"

print_test_header "a rewritten file keeps its permission bits (#2225 §1)"
setup_test_env "file-mode-kept"
_ID="$(zb_test_issue)"

_is_exec() { [[ -x "$1" ]] && printf 'exec' || printf 'not-exec'; }

print_test_section "P1/P3: atomic_write"
F1="$TEST_TEMP_DIR/run.sh"; printf '#!/usr/bin/env bash\necho old\n' > "$F1"; chmod 755 "$F1"
printf '#!/usr/bin/env bash\necho new\n' | atomic_write "$F1" >/dev/null 2>&1
assert_contains "[P1] atomic_write replaced the content" "$(cat "$F1")" "echo new"
assert_eq "[P1] ...and the file is still executable" "exec" "$(_is_exec "$F1")"
F3="$TEST_TEMP_DIR/new.json"
printf '{}\n' | atomic_write "$F3" >/dev/null 2>&1
assert_eq "[P3] a new file is not made executable" "not-exec" "$(_is_exec "$F3")"

print_test_section "P2: the stale-tag step"
REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO/tests"
# #2508: a SPEC's tests are found in the test folders of a repository.
git -C "$REPO" init -q -b main; git -C "$REPO" config user.email t@t; git -C "$REPO" config user.name t
git -C "$REPO" commit -q --allow-empty -m base; git -C "$REPO" checkout -qb work   # #2520: the step reads the branch's lines
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
DESIGN="$(ZBUILD_RUN_ID=fmode ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design" $'DSKEPT: proposed — kept\ntype: spec\ntag: code\nrequirements: RQKEPT-1\nparts: When: it runs\nparts: Then: it is kept')"
printf '#!/usr/bin/env bash\n# [#%s/DSKEPT-1] kept\n# [#%s/DSKEPT-9] stale\n' "$_ID" "$_ID" > "$REPO/tests/t-test.sh"
chmod 755 "$REPO/tests/t-test.sh"
_ta_emit() { :; }
# shellcheck disable=SC1090
source <(sed -n '/^_ta_drop_stale_tags()/,/^}/p' "$REPO_ROOT/plugins/agent/test-author/plugin.sh")
ZBUILD_ISSUE="$_ID" _ta_drop_stale_tags "$DESIGN" "$REPO" >/dev/null 2>&1 || true
if grep -qF "DSKEPT-9]" "$REPO/tests/t-test.sh"; then
    assert_fail "[P2] fixture: the stale tag was dropped" "it is still there"
else
    assert_pass "[P2] fixture: the stale tag was dropped"
fi
assert_eq "[P2] the testfile is still executable" "exec" "$(_is_exec "$REPO/tests/t-test.sh")"
if compgen -G "$REPO/tests/t-test.sh.*" >/dev/null; then
    assert_fail "[P2] no temp or backup file is left in the repo" "$(ls "$REPO/tests")"
else
    assert_pass "[P2] no temp or backup file is left in the repo"
fi

print_test_section "P4: replace_keep_mode"
T4="$TEST_TEMP_DIR/target.sh"; printf 'old\n' > "$T4"; chmod 750 "$T4"
S4="$TEST_TEMP_DIR/src.tmp"; printf 'new\n' > "$S4"; chmod 600 "$S4"
if declare -F replace_keep_mode >/dev/null 2>&1; then
    replace_keep_mode "$S4" "$T4"
    assert_eq "[P4] the content is the new file's" "new" "$(cat "$T4")"
    _m="$(stat -c '%a' "$T4" 2>/dev/null || stat -f '%Lp' "$T4" 2>/dev/null)"
    assert_eq "[P4] the mode is the target's (750)" "750" "$_m"
else
    assert_fail "[P4] replace_keep_mode exists in helpers.sh" "not defined"
fi

print_test_section "P5: GNU stat"
if command -v gstat >/dev/null 2>&1 || stat --version >/dev/null 2>&1; then
    _gnu="$(command -v gstat 2>/dev/null || command -v stat)"
    mkdir -p "$TEST_TEMP_DIR/gnu-bin"; ln -sf "$_gnu" "$TEST_TEMP_DIR/gnu-bin/stat"
    T5="$TEST_TEMP_DIR/t5.sh"; printf 'old\n' > "$T5"; chmod 755 "$T5"
    S5="$TEST_TEMP_DIR/s5.tmp"; printf 'new\n' > "$S5"; chmod 600 "$S5"
    # The stat form is probed when helpers.sh loads (ADR-009, #1700), so GNU
    # stat is on the PATH from the load on.
    ( PATH="$TEST_TEMP_DIR/gnu-bin:$PATH"; unset _ZBUILD_HELPERS_LOADED _ZBUILD_COMPAT_LOADED
      source "$REPO_ROOT/scripts/lib/helpers.sh"; replace_keep_mode "$S5" "$T5" ) >/dev/null 2>&1
    assert_eq "[P5] with GNU stat the target keeps its mode" "exec" "$(_is_exec "$T5")"
else
    assert_pass "[P5] skipped — no GNU stat available"
fi

print_test_section "P6: no df, dirname, tail or awk"
_CALLS="$TEST_TEMP_DIR/calls"; : > "$_CALLS"
for _c in df dirname tail awk; do eval "$_c() { printf '%s\\n' $_c >> \"\$_CALLS\"; command $_c \"\$@\"; }"; done
F6="$TEST_TEMP_DIR/deep/p6.json"
printf '{"a":1}\n' | atomic_write "$F6"; _rc6=$?
assert_eq "[P6] atomic_write still writes a new file in a new directory" "0|{\"a\":1}" "$_rc6|$(cat "$F6" 2>/dev/null)"
for _c in df dirname tail awk; do
    assert_eq "[P6] …starting no $_c" "0" "$(grep -c "^$_c\$" "$_CALLS" || true)"
done
unset -f df dirname tail awk
# The shell reads df's columns, so a caller's IFS must not change them (intake
# writes its SIGTERM result with IFS set to a newline).
( IFS=$'\n'; printf 'y\n' | atomic_write "$TEST_TEMP_DIR/deep/p6-ifs.json" ) 2>/dev/null
printf 'x\n' | atomic_write "p6-relative.txt" && assert_eq "[P6] a bare file name is written in the current directory" "x" "$(cat p6-relative.txt)"
rm -f p6-relative.txt p6-relative.txt.bak

cleanup_test_env
print_test_results
exit $((FAIL > 0))
