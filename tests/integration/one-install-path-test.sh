#!/usr/bin/env bash
# Tests: install.sh is zBuild's only installer (ADR-023 §1, §3; #1762).
# Everything runs on a clone made in the test's own folder: this repository's
# files as they are now, the legacy tree left aside.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "one install path: install.sh (#1762)"
setup_test_env "one-install-path"

_real_bash="$(command -v bash)"
CLONE="$TEST_TEMP_DIR/clone"
mkdir -p "$CLONE"
_files=()
while IFS= read -r -d '' _f; do
    [[ -e "$REPO_ROOT/$_f" || -L "$REPO_ROOT/$_f" ]] && _files+=("$_f")
done < <(git -C "$REPO_ROOT" ls-files -z --cached --others --exclude-standard -- . ':!legacy-DoNotUse')
printf '%s\0' "${_files[@]}" > "$TEST_TEMP_DIR/clone-files"
tar -C "$REPO_ROOT" --null -T "$TEST_TEMP_DIR/clone-files" -cf - | tar -C "$CLONE" -xf -

# ─── DSONEI-1 ────────────────────────────────────────────────────────────────
print_test_section "DSONEI-1: a clone offers one installer"

# Given — a clone of zBuild, its legacy tree left aside (above); the test
# folders are the ones the repository lists
_test_globs=()
while IFS= read -r _g || [[ -n "$_g" ]]; do
    [[ -z "$_g" || "$_g" == \#* ]] || _test_globs+=("$_g")
done < "$CLONE/.zbuild/test-paths.txt"

# When — someone looks for a shell script that installs zBuild: a script named
# for installing, or whose header calls itself an installer
_installers=""
for _f in "${_files[@]}"; do
    _in_tests=""
    for _g in "${_test_globs[@]}"; do
        # shellcheck disable=SC2053  # a glob, matched as one
        [[ "$_f" == $_g ]] && _in_tests=1
    done
    [[ -z "$_in_tests" && -f "$CLONE/$_f" ]] || continue
    _head=""
    _n=0
    while (( _n < 12 )) && { IFS= read -r _l || [[ -n "$_l" ]]; }; do
        _head+="${_l,,}"$'\n'
        _n=$(( _n + 1 ))
    done < "$CLONE/$_f"
    _first="${_head%%$'\n'*}"
    [[ "$_f" == *.sh || ( "$_first" == '#!'* && "$_first" == *sh* ) ]] || continue
    _base="${_f##*/}"
    if [[ "${_base,,}" == *install* || "$_head" == *installer* || "$_head" == *"installs zbuild"* ]]; then
        _installers+="${_installers:+ }$_f"
    fi
done

# Then — the only one there to run is install.sh
assert_eq "[#1762/DSONEI-1] the only shell script that installs zBuild is install.sh" \
    "install.sh" "$_installers"

# ─── DSTEST-1 ────────────────────────────────────────────────────────────────
print_test_section "DSTEST-1: the removed installer's unit test is gone"

# Given — a clone of zBuild (above)
_old_test="$CLONE/tests/unit/installer-test.sh"

# When — someone runs tests/unit/installer-test.sh
_rc=0
( cd "$CLONE" && "$_real_bash" tests/unit/installer-test.sh ) >/dev/null 2>&1 || _rc=$?

# Then — there is no such test to run
assert_eq "[#1762/DSTEST-1] running tests/unit/installer-test.sh finds nothing to run (rc 127)" "127" "$_rc"
assert_file_not_exists "[#1762/DSTEST-1] the clone holds no tests/unit/installer-test.sh" "$_old_test"

# ─── DSABSN-1 ────────────────────────────────────────────────────────────────
print_test_section "DSABSN-1: nothing names the removed installer"

# Put together here so this file does not itself hold the name it looks for
_name="install-""remote"

# _naming <root> <file>... — each file whose name or text holds the name, the
# legacy tree and the dated audits left out. Fails if a file cannot be searched.
_naming() {
    local root="$1" f rc=0
    shift
    local -a texts=()
    for f in "$@"; do
        [[ "$f" == legacy-DoNotUse/* || "$f" == docs/audits/* ]] && continue
        if [[ "$f" == *"$_name"* ]]; then
            printf '%s\n' "$f"
        elif [[ -f "$root/$f" ]]; then
            texts+=("$f")
        fi
    done
    (( ${#texts[@]} )) || return 0
    ( cd "$root" && grep -lF -e "$_name" -- "${texts[@]}" ) || rc=$?
    (( rc < 2 ))
}

# Given — a clone of zBuild (above); the search is first tried on files of the
# test's own, so that finding nothing in the clone means something
_fx="$TEST_TEMP_DIR/namefx"
mkdir -p "$_fx/docs/audits" "$_fx/legacy-DoNotUse"
printf 'run %s.sh\n' "$_name" > "$_fx/in-text"
printf 'nothing\n' > "$_fx/$_name.sh"
printf 'nothing\n' > "$_fx/other"
printf '%s\n' "$_name" > "$_fx/docs/audits/old.md"
printf '%s\n' "$_name" > "$_fx/legacy-DoNotUse/old.sh"
assert_eq "[#1762/DSABSN-1] setup: the search finds the name in a file's name and its text, and only outside the two left out" \
    "$_name.sh"$'\n'"in-text" \
    "$(_naming "$_fx" "$_name.sh" in-text other docs/audits/old.md legacy-DoNotUse/old.sh)"
assert_gt "[#1762/DSABSN-1] setup: the clone has files to search" "${#_files[@]}" 0

# When — someone searches the names and text of its files for it
_rc=0
_found="$(_naming "$CLONE" "${_files[@]}")" || _rc=$?

# Then — the search finds no match
assert_eq "[#1762/DSABSN-1] the search of the clone's files ran" "0" "$_rc"
assert_eq "[#1762/DSABSN-1] no file's name or text holds the removed installer's name" \
    "" "${_found//$'\n'/ }"

# ─── DSENFC-1 ────────────────────────────────────────────────────────────────
print_test_section "DSENFC-1: the ADR enforcement lint passes without it"

# Given — the removed installer's test is gone (from a copy of the clone)
_lintfx="$TEST_TEMP_DIR/lintfx"
cp -R "$CLONE" "$_lintfx"
rm -f "$_lintfx/tests/unit/installer-test.sh"

# When — someone runs the ADR enforcement lint on the repository
_rc=0
_out="$("$_real_bash" "$_lintfx/scripts/lib/lint-adr-enforced-by.sh" "$_lintfx" 2>&1)" || _rc=$?

# Then — it exits 0
assert_eq "[#1762/DSENFC-1] lint-adr-enforced-by exits 0 with the removed test gone: $_out" "0" "$_rc"

# _path_without <program> — a PATH holding the system's programs and every
# listed one, except the named one and brew; gh and claude reach the network, so
# they are stand-ins that refuse (ADR-012).
_path_without() {
    local hide="$1" d="$TEST_TEMP_DIR/bin-without-${1:-nothing}" f b p
    mkdir -p "$d"
    local -A seen=()
    local -a links=()
    while IFS=$'\t' read -r p _; do
        [[ -z "$p" || "$p" == \#* ]] && continue
        for b in ${p//|/ }; do
            f="$(command -v "$b" 2>/dev/null)" || continue
            [[ "$b" == "$hide" || -n "${seen[$b]:-}" ]] && continue
            seen[$b]=1; links+=("$f")
        done
    done < "$CLONE/config/required-software.txt"
    for f in /bin/* /usr/bin/*; do
        b="${f##*/}"
        [[ "$b" == "$hide" || "$b" == brew || -n "${seen[$b]:-}" ]] && continue
        seen[$b]=1; links+=("$f")
    done
    ln -s "${links[@]}" "$d/"
    for b in gh claude; do
        [[ "$b" == "$hide" ]] && continue
        rm -f "$d/$b"; printf '#!/bin/sh\nexit 1\n' > "$d/$b"; chmod +x "$d/$b"
    done
    printf '%s' "$d"
}

# _run_install <path> <name> — install.sh of the clone, into folders of its own.
_run_install() {
    env -i HOME="$TEST_TEMP_DIR/home-$2" ZBUILD_HOME="$TEST_TEMP_DIR/zhome-$2" \
        ZBUILD_INSTALL_DIR="$TEST_TEMP_DIR/bin-$2" PATH="$1" \
        "$_real_bash" "$CLONE/install.sh" 2>&1
}

# ─── DSLIST-1 ────────────────────────────────────────────────────────────────
print_test_section "DSLIST-1: install.sh refuses to install without gh"

# Given — every listed program is present except gh, and no Homebrew
_pw="$(_path_without gh)"
assert_eq "[#1762/DSLIST-1] setup: gh and brew are not on the PATH" "" \
    "$(PATH="$_pw"; command -v gh; command -v brew)"
_why="" _how=""
while IFS=$'\t' read -r _p _w _mac _lin; do
    [[ "$_p" == gh ]] || continue
    _why="$_w"
    case "$OSTYPE" in darwin*) _how="$_mac" ;; *) _how="$_lin" ;; esac
done < "$CLONE/config/required-software.txt"
assert_gt "[#1762/DSLIST-1] setup: the list gives gh an install command for this system" "${#_how}" 0

# When — someone runs install.sh
_rc=0
_out="$(_run_install "$_pw" nogh)" || _rc=$?

# Then — it exits 1, names gh and how to install it, and writes no shim
assert_eq "[#1762/DSLIST-1] install.sh without gh exits 1" "1" "$_rc"
assert_contains "[#1762/DSLIST-1] its output names gh and how to install it on this system" \
    "$_out" "gh — $_why. Install: $_how"
assert_file_not_exists "[#1762/DSLIST-1] no zbuild shim is written" "$TEST_TEMP_DIR/bin-nogh/zbuild"
assert_file_not_exists "[#1762/DSLIST-1] no zb shim is written" "$TEST_TEMP_DIR/bin-nogh/zb"

# ─── DSKEEP-1 ────────────────────────────────────────────────────────────────
print_test_section "DSKEEP-1: install.sh installs as before"

# Given — every listed program is present
_pw="$(_path_without "")"

# When — someone runs install.sh
_rc=0
_out="$(_run_install "$_pw" all)" || _rc=$?

# Then — the runtime is copied into ZBUILD_HOME, and the zbuild shim is a
# regular file in the install directory
assert_eq "[#1762/DSKEEP-1] install.sh exits 0: $_out" "0" "$_rc"
for _d in scripts core plugins config; do
    _copied=0 _differs=""
    for _f in "${_files[@]}"; do
        [[ "$_f" == "$_d/"* && -f "$CLONE/$_f" ]] || continue
        _copied=$(( _copied + 1 ))
        cmp -s "$CLONE/$_f" "$TEST_TEMP_DIR/zhome-all/$_f" || _differs+="$_f "
    done
    assert_gt "[#1762/DSKEEP-1] the clone has files under $_d/ to copy" "$_copied" 0
    assert_eq "[#1762/DSKEEP-1] every file under $_d/ is copied into ZBUILD_HOME" "" "$_differs"
done
_shim="$TEST_TEMP_DIR/bin-all/zbuild"
assert_file_exists "[#1762/DSKEEP-1] a zbuild shim is written to the install directory" "$_shim"
_kind="regular"
[[ -L "$_shim" ]] && _kind="symlink"
assert_eq "[#1762/DSKEEP-1] the zbuild shim is a regular file, not a symlink" "regular" "$_kind"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
