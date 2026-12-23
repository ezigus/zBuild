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
_clone_rc=0
tar -C "$REPO_ROOT" --null -T "$TEST_TEMP_DIR/clone-files" -cf - | tar -C "$CLONE" -xf - || _clone_rc=$?
_missing=""
for _f in "${_files[@]}"; do
    [[ -e "$CLONE/$_f" || -L "$CLONE/$_f" ]] || _missing+="$_f "
done
# A partial clone would let every search below pass over files it never saw
assert_eq "[#1762/DSABSN-1] setup: the clone was made in full (archive status, files missing)" \
    "0:" "$_clone_rc:$_missing"

# ─── DSONEI-1 ────────────────────────────────────────────────────────────────
print_test_section "DSONEI-1: a clone offers one installer"

# Given — a clone of zBuild, its legacy tree left aside (above); the test
# folders are the ones the repository lists
_test_globs=()
while IFS= read -r _g || [[ -n "$_g" ]]; do
    [[ -z "$_g" || "$_g" == \#* ]] || _test_globs+=("$_g")
done < "$CLONE/.zbuild/test-paths.txt"

# A script is judged as a whole, never by how one line is laid out. It installs
# zBuild if its code names zBuild and both names a command directory and places
# something, or if it fetches from zBuild's repository and unpacks or runs what
# it got (a library that only downloads a release for its caller does neither).
# A shell script is one ending .sh or whose first line runs a shell. Lines that
# are comments do not count. Not recognised: a directory or command held wholly
# in a variable set elsewhere, and installers not written in shell.
_code='^[[:space:]]*([^#[:space:]].*)?'
_w='(^|[^A-Za-z0-9_.-])'
_zbuild="$_code"'(^|[^A-Za-z_])zbuild([^A-Za-z_]|$)'
# A bin directory under a variable, a home, or a local prefix; or one of the
# variables that hold such a directory
_cmddir="$_code"'((\$[{]?[A-Za-z_][A-Za-z0-9_]*(:-[^}]*)?[}]?|~|/usr/local|/opt/[a-z]+|\.local)["'\'']?/bin([^A-Za-z0-9_.-]|$)|XDG_BIN_HOME|ZBUILD_(INSTALL|BIN)_DIR)'
# Placing counts only where a command can start, so advice such as
# "brew install x" inside a message is not a placement
_places='^[[:space:]]*(([^#[:space:]].*)?([;&|({!)]|[[:space:]](then|do|else|sudo|command))[[:space:]]*)?((then|do|else|sudo|command|if)[[:space:]]+)*(ln|cp|mv|install|chmod|tee)[[:space:]]|'"$_code"'>[[:space:]]*[^[:space:];&|]*bin[^[:space:]]*/zbuild'
_fetches="$_code$_w"'(curl|wget|git[[:space:]]+clone|gh[[:space:]]+(release|repo[[:space:]]+clone))[[:space:]]'
_names_repo="$_code"'ezigus/zbuild'
_unpacks="$_code"'('"$_w"'(tar[[:space:]]+(x[a-z]*[[:space:]]|(.*[[:space:]])?(--extract|-[A-Za-z]*x))|unzip[[:space:]]|git[[:space:]]+clone[[:space:]]|gh[[:space:]]+repo[[:space:]]+clone[[:space:]])|[|][[:space:]]*(sudo[[:space:]]+)?(ba)?sh([[:space:]]|$)|(ba)?sh[[:space:]]+(-c[[:space:]]+)?"?[<$][(])'

# _installers_in <root> <file>... — the installers among the files, those in
# the test folders left out. Fails if a file cannot be searched.
_installers_in() {
    local root="$1" f g first skip rc
    shift
    local -a shells=() hit=()
    for f in "$@"; do
        skip=""
        for g in "${_test_globs[@]}"; do
            # shellcheck disable=SC2053  # a glob, matched as one
            [[ "$f" == $g ]] && skip=1
        done
        [[ -z "$skip" && -f "$root/$f" ]] || continue
        first=""
        [[ "$f" == *.sh ]] || IFS= read -r first 2>/dev/null < "$root/$f" || true
        [[ "$f" == *.sh || ( "$first" == '#!'* && "$first" == *sh* ) ]] && shells+=("$f")
    done
    (( ${#shells[@]} )) || return 0
    local -A named=() dir=() placed=() fetch=() repo=() unpack=()
    local set pat
    for set in named:"$_zbuild" dir:"$_cmddir" placed:"$_places" fetch:"$_fetches" repo:"$_names_repo" unpack:"$_unpacks"; do
        pat="${set#*:}"
        # shellcheck disable=SC2034  # a name for one of the arrays above
        local -n into="${set%%:*}"
        rc=0
        mapfile -t hit < <(cd "$root" && grep -liE -e "$pat" -- "${shells[@]}"; echo "rc=$?")
        rc="${hit[-1]#rc=}"
        unset 'hit[-1]'
        (( rc < 2 )) || return 1
        # shellcheck disable=SC2034  # written through the name ref
        for f in "${hit[@]}"; do into["$f"]=1; done
        unset -n into
    done
    for f in "${shells[@]}"; do
        if [[ -n "${named[$f]:-}" && -n "${dir[$f]:-}" && -n "${placed[$f]:-}" ]] ||
            [[ -n "${fetch[$f]:-}" && -n "${repo[$f]:-}" && -n "${unpack[$f]:-}" ]]; then
            printf '%s\n' "$f"
        fi
    done
}

# The check is first tried on scripts of the test's own: installers under names,
# headers and layouts that do not say so, and scripts that only look like one
_ifx="$TEST_TEMP_DIR/installerfx"
mkdir -p "$_ifx/tests"
_yes=() _no=()
# _fixture <yes|no> <name> <line>... — a script of those lines, filed by whether
# it installs zBuild
_fixture() {
    local kind="$1" name="$2"
    shift 2
    printf '%s\n' '#!/bin/sh' "$@" > "$_ifx/$name"
    if [[ "$kind" == yes ]]; then _yes+=("$name"); else _no+=("$name"); fi
}
# shellcheck disable=SC2016  # the fixtures hold these expansions as text
{
_fixture yes setup.sh '# Set up zBuild' 'ln -sf "$PWD/scripts/zbuild" "$HOME/.local/bin/zbuild"'
_fixture yes bootstrap 'BIN="${ZBUILD_BIN_DIR:-$HOME/bin}"' 'cp shim "$BIN/zbuild"'
_fixture yes prefix.sh 'PREFIX="${PREFIX:-/usr/local}"' 'cp zbuild "$PREFIX/bin"'
_fixture yes xdg.sh 'ln -s "$src/zbuild" "$XDG_BIN_HOME/"'
_fixture yes quoted-home.sh 'ln -s "$src/zbuild" "$HOME"/bin/'
_fixture yes brewless.sh 'cp zbuild /opt/homebrew/bin/'
_fixture yes continued.sh "ln -sf \"\$src\" \\" '    "$HOME/.local/bin/zbuild"'
_fixture yes chdir.sh 'cd "$HOME/.local/bin"' 'ln -s "$src" zbuild'
_fixture yes hash.sh '[ $# -eq 0 ] && cp zbuild "$HOME/.local/bin/"'
_fixture yes redirect.sh 'echo "exec $src" > "$HOME/.local/bin/zbuild"'
_fixture yes get.sh 'REPO=ezigus/zBuild' 'curl -sSfL "https://github.com/$REPO/archive/main.tar.gz" | tar -xz'
_fixture yes get-dir.sh 'curl -o a.tgz https://github.com/ezigus/zBuild/a.tgz' 'tar -C "$dir" -xzf a.tgz'
_fixture yes get-long.sh 'wget https://github.com/ezigus/zBuild/a.tgz' 'tar --strip-components 1 --extract -f a.tgz'
_fixture yes get-gh.sh 'gh repo clone ezigus/zBuild "$dir"'
_fixture yes get-pipe.sh 'curl -sSfL https://raw.githubusercontent.com/ezigus/zBuild/main/install.sh | bash'
_fixture no install-hooks.sh '# zbuild hooks installer' 'cp hook .git/hooks/zbuild' 'chmod +x .git/hooks/zbuild'
_fixture no advice.sh 'echo "zbuild: export PATH=$HOME/.local/bin:$PATH"' 'echo "Fix: brew install bash"'
_fixture no other-tool.sh '# for zBuild developers' 'cp jq /usr/local/bin/jq'
_fixture no commented.sh '    # ln -s zbuild "$HOME/.local/bin/zbuild"' 'echo zbuild'
_fixture no fetch-release.sh 'gh release download "$1" --repo ezigus/zBuild --dir "$2"'
_fixture no pack.sh 'curl https://github.com/ezigus/zBuild' 'tar -czf out.tgz dist'
}
cp "$_ifx/setup.sh" "$_ifx/tests/fixture.sh"
assert_eq "[#1762/DSONEI-1] setup: an installer is known by what it does, however it is laid out, and nothing else is counted" \
    "$(printf '%s\n' "${_yes[@]}")" \
    "$(_installers_in "$_ifx" "${_yes[@]}" "${_no[@]}" tests/fixture.sh)"

# When — someone looks in the clone for a shell script that installs zBuild
_rc=0
_installers="$(_installers_in "$CLONE" "${_files[@]}")" || _rc=$?

# Then — the only one there to run is install.sh
assert_eq "[#1762/DSONEI-1] the search for installers ran" "0" "$_rc"
assert_eq "[#1762/DSONEI-1] the only shell script that installs zBuild is install.sh" \
    "install.sh" "${_installers//$'\n'/ }"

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
        if [[ "${f,,}" == *"$_name"* ]]; then
            printf '%s\n' "$f"
        elif [[ -f "$root/$f" ]]; then
            texts+=("$f")
        fi
    done
    (( ${#texts[@]} )) || return 0
    ( cd "$root" && grep -liF -e "$_name" -- "${texts[@]}" ) || rc=$?
    (( rc < 2 ))
}

# Given — a clone of zBuild (above); the search is first tried on files of the
# test's own, so that finding nothing in the clone means something
_fx="$TEST_TEMP_DIR/namefx"
mkdir -p "$_fx/docs/audits" "$_fx/legacy-DoNotUse"
printf 'run %s.sh\n' "$_name" > "$_fx/in-text"
printf 'nothing\n' > "$_fx/$_name.sh"
printf 'nothing\n' > "$_fx/other"
printf '# %s\n' "${_name^^}" > "$_fx/in-capitals"
printf 'nothing\n' > "$_fx/${_name^}.md"
printf '%s\n' "$_name" > "$_fx/docs/audits/old.md"
printf '%s\n' "$_name" > "$_fx/legacy-DoNotUse/old.sh"
assert_eq "[#1762/DSABSN-1] setup: the search finds the name, however capitalised, in a file's name and its text, and only outside the two left out" \
    "$_name.sh"$'\n'"${_name^}.md"$'\n'"in-text"$'\n'"in-capitals" \
    "$(_naming "$_fx" "$_name.sh" "${_name^}.md" in-text in-capitals other docs/audits/old.md legacy-DoNotUse/old.sh)"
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
_rc=0
cp -R "$CLONE" "$_lintfx" || _rc=$?
assert_eq "[#1762/DSENFC-1] setup: the copy of the clone was made in full" "0" "$_rc"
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
    ln -s "${links[@]}" "$d/" || { echo "setup: cannot link the programs into $d" >&2; return 1; }
    for b in gh claude; do
        [[ "$b" == "$hide" ]] && continue
        rm -f "$d/$b"; printf '#!/bin/sh\nexit 1\n' > "$d/$b" && chmod +x "$d/$b" || return 1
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
_rc=0
_pw="$(_path_without gh)" || _rc=$?
assert_eq "[#1762/DSLIST-1] setup: the PATH without gh was made in full" "0" "$_rc"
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
_rc=0
_pw="$(_path_without "")" || _rc=$?
assert_eq "[#1762/DSKEEP-1] setup: the PATH of every listed program was made in full" "0" "$_rc"

# When — someone runs install.sh
_rc=0
_out="$(_run_install "$_pw" all)" || _rc=$?

# Then — the runtime is copied into ZBUILD_HOME, and the zbuild shim is a
# regular file in the install directory
assert_eq "[#1762/DSKEEP-1] install.sh exits 0: $_out" "0" "$_rc"
# One diff per directory; what only the installed side holds is not a difference
for _d in scripts core plugins config; do
    _copied=0
    for _f in "${_files[@]}"; do
        [[ "$_f" == "$_d/"* && -f "$CLONE/$_f" ]] && _copied=$(( _copied + 1 ))
    done
    _rc=0
    _diff="$(LC_ALL=C diff -rq "$CLONE/$_d" "$TEST_TEMP_DIR/zhome-all/$_d" 2>&1)" || _rc=$?
    _differs=""
    while IFS= read -r _l; do
        [[ -z "$_l" || "$_l" == "Only in $TEST_TEMP_DIR/zhome-all/"* ]] || _differs+="$_l; "
    done <<< "$_diff"
    (( _rc < 2 )) || _differs+="diff failed ($_rc)"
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
