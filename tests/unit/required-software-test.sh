#!/usr/bin/env bash
# tests/unit/required-software-test.sh — one managed list of the software zbuild
# needs, enforced at start (ADR-023 §3, #2688).
#   R1  config/required-software.txt: each line a program (or alternatives), why,
#       and how to install it on macOS and on Linux
#   R2  zbuild checks the list at start, before any work: a missing program stops
#       it, naming every missing one, why, and the install command for this OS
#   R3  install.sh checks from the same list
#   R4  no run-time branch carries on without a listed program
#   R5  CI's macOS setup installs from the same list
#   R6  bash counts as installed only at 5.3 or later, in this shell or on PATH
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "required software: one list, checked at start (#2688)"
setup_test_env "required-software"

LIST="$REPO_ROOT/config/required-software.txt"
_real_bash="$(command -v bash)"
case "$OSTYPE" in darwin*) _os_col=3 ;; *) _os_col=4 ;; esac

# ─── R1 ──────────────────────────────────────────────────────────────────────
print_test_section "R1: the list"
assert_file_exists "[R1] config/required-software.txt exists" "$LIST"
_bad="" _names=""
if [[ -f "$LIST" ]]; then
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ -z "$_l" || "$_l" == \#* ]] && continue
        IFS=$'\t' read -r _p _why _mac _lin _extra <<< "$_l"
        if [[ -z "$_p" || -z "$_why" || -z "$_mac" || -z "$_lin" || -n "${_extra:-}" ]]; then
            _bad+="$_l"$'\n'
        fi
        _names+=" $_p"
    done < "$LIST"
fi
assert_eq "[R1] every line is: program, why, macOS install, Linux install (tab-separated)" "" "$_bad"
for _need in bash git jq gh rsync flock; do
    assert_contains "[R1] it lists $_need" "$_names " " $_need "
done
assert_eq "[R1] it does not list timeout: every limit is the engine's own timer (ADR-011 §4)" "" "$([[ "$_names" == *timeout* ]] && echo listed)"

# _path_without <program|alts> — a PATH holding every program the system has
# except the named ones: links to /bin and /usr/bin, and to each listed program.
_path_without() {
    local hide="|$1|" d="$TEST_TEMP_DIR/bin-${1//|/-}" f b p
    mkdir -p "$d"
    local -a links=()
    # The listed programs first, as this shell finds them (Bash 5, not /bin/bash).
    while IFS=$'\t' read -r p _; do
        [[ -z "$p" || "$p" == \#* ]] && continue
        for b in ${p//|/ }; do
            [[ "$hide" == *"|$b|"* ]] && continue
            f="$(command -v "$b" 2>/dev/null)" && links+=("$f")
        done
    done < "$LIST"
    for f in /bin/* /usr/bin/*; do
        b="${f##*/}"
        [[ "$hide" == *"|$b|"* ]] || links+=("$f")
    done
    local -A seen=()
    local -a uniq=()
    for f in "${links[@]}"; do
        b="${f##*/}"; [[ -n "${seen[$b]:-}" ]] && continue
        seen[$b]=1; uniq+=("$f")
    done
    ln -s "${uniq[@]}" "$d/" 2>/dev/null
    # gh and claude reach the network: stand-ins that refuse (ADR-012).
    for b in gh claude; do
        [[ "$hide" == *"|$b|"* ]] && continue
        rm -f "$d/$b"; printf '#!/bin/sh\nexit 1\n' > "$d/$b"; chmod +x "$d/$b"
    done
    printf '%s' "$d"
}

_line_of() { local p; while IFS= read -r p; do [[ "${p%%$'\t'*}" == "$1" ]] && { printf '%s' "$p"; return; }; done < "$LIST"; }
_field() { local IFS=$'\t'; local -a a; read -r -a a <<< "$1"; printf '%s' "${a[$(( $2 - 1 ))]}"; }

# ─── R2 ──────────────────────────────────────────────────────────────────────
print_test_section "R2: zbuild checks the list at start"
if [[ -f "$LIST" ]]; then
    _hide=flock
    {
        _pw="$(_path_without "$_hide")"
        _home="$TEST_TEMP_DIR/home-${_hide//|/-}"; mkdir -p "$_home"
        _out="$(cd "$TEST_TEMP_DIR" && env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$_home" PATH="$_pw" "$_real_bash" "$REPO_ROOT/scripts/zbuild" pipeline start --issue 90000001 2>&1)"; _rc=$?
        _line="$(_line_of "$_hide")"
        assert_eq "[R2] without $_hide, zbuild pipeline start stops (rc 1)" "1" "$_rc"
        assert_contains "[R2] ...naming $_hide" "$_out" "$_hide"
        assert_contains "[R2] ...why it is needed" "$_out" "$(_field "$_line" 2)"
        assert_contains "[R2] ...and how to install it on this OS" "$_out" "$(_field "$_line" "$_os_col")"
        assert_file_not_exists "[R2] ...before any work: nothing written under ~/.zbuild" "$_home/.zbuild"
    }
    _pw="$(_path_without 'flock|jq')"
    _out="$(cd "$TEST_TEMP_DIR" && env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$TEST_TEMP_DIR/home-two" PATH="$_pw" "$_real_bash" "$REPO_ROOT/scripts/zbuild" pipeline start --issue 90000001 2>&1)"
    assert_contains "[R2] every missing program is named: flock" "$_out" "flock"
    assert_contains "[R2] ...and jq" "$_out" "$(_field "$(_line_of jq)" 2)"
    _out="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$TEST_TEMP_DIR/home-doc" PATH="$(_path_without jq)" "$_real_bash" "$REPO_ROOT/scripts/zbuild" doctor 2>&1)"; _rc=$?
    assert_eq "[R2] zbuild doctor without jq stops too (rc 1)" "1" "$_rc"
    assert_contains "[R2] ...naming jq and how to install it" "$_out" "$(_field "$(_line_of jq)" "$_os_col")"
    _out="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$TEST_TEMP_DIR" PATH="$(_path_without flock)" "$_real_bash" "$REPO_ROOT/scripts/zbuild" --version 2>&1)"; _rc=$?
    assert_eq "[R2] --version still answers without it" "0" "$_rc"
    _out="$(cd "$REPO_ROOT" && env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$TEST_TEMP_DIR" PATH="$(_path_without flock)" "$_real_bash" scripts/run-tests.sh --unit 2>&1)"; _rc=$?
    assert_eq "[R2] the test runner without flock stops too (rc 1)" "1" "$_rc"
    assert_contains "[R2] ...naming it and how to install it" "$_out" "$(_field "$(_line_of flock)" "$_os_col")"
    # The list cannot be read: the check fails, never passes on nothing.
    _fx2="$TEST_TEMP_DIR/nolist/scripts/lib"; mkdir -p "$_fx2"; cp "$REPO_ROOT/scripts/lib/required-software.sh" "$_fx2/"
    _out="$(cd "$_fx2" && "$_real_bash" required-software.sh 2>&1)"; _rc=$?
    assert_eq "[R2] a list that cannot be read fails the check (rc 1)" "1" "$_rc"
    assert_contains "[R2] ...saying so" "$_out" "required-software.txt"
    # A line written with spaces, not tabs, is one the check cannot read: it fails.
    _fx3="$TEST_TEMP_DIR/spaces"; mkdir -p "$_fx3/scripts/lib" "$_fx3/config"
    cp "$REPO_ROOT/scripts/lib/required-software.sh" "$_fx3/scripts/lib/"
    printf 'flock serialises writes brew install flock sudo apt-get install -y util-linux\n' > "$_fx3/config/required-software.txt"
    _out="$(PATH="$(_path_without flock)" "$_real_bash" "$_fx3/scripts/lib/required-software.sh" 2>&1)"; _rc=$?
    assert_eq "[R2] a list line without tabs fails the check (rc 1)" "1" "$_rc"
    assert_contains "[R2] ...naming the line" "$_out" "flock serialises writes"
fi

# ─── R3b: installing from the list ───────────────────────────────────────────
# brew is an outside program: a fake on PATH notes each call.
print_test_section "R3b: the installer installs what is missing, from the list"
if [[ -f "$LIST" ]]; then
    _mac_flock="$(_field "$(_line_of flock)" 3)"
    _pw="$(_path_without flock)"; _fb="$TEST_TEMP_DIR/fake-brew"; mkdir -p "$_fb"
    printf '#!/bin/sh\necho "$*" >> "%s/calls"\n' "$_fb" > "$_fb/brew"; chmod +x "$_fb/brew"
    if [[ "$OSTYPE" == darwin* ]]; then
        env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$TEST_TEMP_DIR" PATH="$_fb:$_pw" "$_real_bash" "$REPO_ROOT/scripts/lib/required-software.sh" --install >/dev/null 2>&1
        assert_eq "[R3b] brew is asked for the list's macOS command for flock" "${_mac_flock#brew }" \
            "$(cat "$_fb/calls" 2>/dev/null)"
    fi
    _out="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$TEST_TEMP_DIR/home-lx" ZBUILD_HOME="$TEST_TEMP_DIR/zbh2" ZBUILD_INSTALL_DIR="$TEST_TEMP_DIR/zbbin2" PATH="$_pw" "$_real_bash" "$REPO_ROOT/install.sh" 2>&1)"
    _n="$(grep -c 'needs software that is not installed' <<< "$_out")"
    assert_eq "[R3b] install.sh names what is missing once" "1" "$_n"
fi

# ─── R3 ──────────────────────────────────────────────────────────────────────
print_test_section "R3: install.sh checks the same list"
if [[ -f "$LIST" ]]; then
    _pw="$(_path_without flock)"
    _out="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$TEST_TEMP_DIR/home-inst" ZBUILD_HOME="$TEST_TEMP_DIR/zbh" ZBUILD_INSTALL_DIR="$TEST_TEMP_DIR/zbbin" PATH="$_pw" "$_real_bash" "$REPO_ROOT/install.sh" 2>&1)"; _rc=$?
    assert_eq "[R3] install.sh without flock refuses (rc 1)" "1" "$_rc"
    assert_contains "[R3] ...naming it and how to install it on this OS" "$_out" "$(_field "$(_line_of flock)" "$_os_col")"
    assert_file_not_exists "[R3] ...and installs nothing" "$TEST_TEMP_DIR/zbbin/zbuild"
    # Run by the system's bash (3.2 on a clean Mac) with Bash 5 on PATH: the list
    # is reached, and bash counts as installed.
    _out="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" HOME="$TEST_TEMP_DIR/home-inst" ZBUILD_HOME="$TEST_TEMP_DIR/zbh" ZBUILD_INSTALL_DIR="$TEST_TEMP_DIR/zbbin" PATH="$_pw" /bin/bash "$REPO_ROOT/install.sh" 2>&1)"
    assert_contains "[R3] install.sh under the system's bash reaches the list" "$_out" "$(_field "$(_line_of flock)" "$_os_col")"
    if grep -qF -- "$(_field "$(_line_of bash)" "$_os_col")" <<< "$_out"; then
        assert_fail "[R3] ...and a Bash 5 on PATH counts as installed" "bash was named missing: $_out"
    else
        assert_pass "[R3] ...and a Bash 5 on PATH counts as installed"
    fi
fi

# ─── R4 ──────────────────────────────────────────────────────────────────────
print_test_section "R4: no run-time branch on a listed program"
_lint="$REPO_ROOT/scripts/lib/lint-required-software.sh"
assert_file_exists "[R4] the lint exists" "$_lint"
if [[ -f "$_lint" ]]; then
    _fx="$TEST_TEMP_DIR/fx"; mkdir -p "$_fx/core" "$_fx/config"
    cp "$LIST" "$_fx/config/required-software.txt"
    printf 'f() {\n    if command -v flock >/dev/null 2>&1; then flock 9; else :; fi\n}\n' > "$_fx/core/a.sh"
    bash "$_lint" "$_fx" >/dev/null 2>&1; _rc=$?
    assert_eq "[R4] a branch on whether flock is installed fails the lint" "1" "$_rc"
    printf 'timeout|gtimeout\tw\tm\tl\n' >> "$_fx/config/required-software.txt"
    printf 'f() {\n    command -v gtimeout >/dev/null 2>&1 && bin=gtimeout\n}\n' > "$_fx/core/a.sh"
    bash "$_lint" "$_fx" >/dev/null 2>&1; _rc=$?
    assert_eq "[R4] ...and one on an alternative (gtimeout)" "1" "$_rc"
    printf 'f() {\n    flock -w 5 9\n}\n' > "$_fx/core/a.sh"
    bash "$_lint" "$_fx" >/dev/null 2>&1; _rc=$?
    assert_eq "[R4] using a listed program is not a branch on it" "0" "$_rc"
    printf 'python(3\tx\ty\tz\n' >> "$_fx/config/required-software.txt"
    bash "$_lint" "$_fx" >/dev/null 2>&1; _rc=$?
    assert_eq "[R4] a list name the lint cannot match exactly fails the lint" "1" "$_rc"
fi
# A removed fallback fails closed: with gh not installed, an issue's state is
# unknown (cleanup skips it), never missing (cleanup would prune by age).
_empty="$TEST_TEMP_DIR/emptybin"; mkdir -p "$_empty"
# shellcheck disable=SC2016  # $1 expands in the child bash
_st="$(PATH="$_empty" "$_real_bash" -c 'source "$1"; _cleanup_issue_state 90000001' _ "$REPO_ROOT/scripts/lib/cleanup-issues.sh" 2>/dev/null)"
assert_eq "[R4] without gh, an issue's state is unknown, not missing" "unknown" "$_st"

# ─── R5 ──────────────────────────────────────────────────────────────────────
print_test_section "R5: CI's macOS setup installs from the list"
_wf="$REPO_ROOT/.github/workflows/test.yml"
_steps="$(awk '/- name: .*\(macOS\)/{f=1} f&&/- name: /&&!/\(macOS\)/{f=0} f' "$_wf")"
assert_contains "[R5] the macOS setup runs the list's installer" "$_steps" "scripts/lib/required-software.sh --install"
_brew=""
while IFS= read -r _l; do
    [[ "$_l" == *"brew install"* ]] && _brew+="$_l"$'\n'
done <<< "$_steps"
assert_eq "[R5] ...and names no program of its own to brew install" "" "$_brew"

# ─── R6 ──────────────────────────────────────────────────────────────────────
print_test_section "R6: bash at 5.3 or later"
# A shell older than the floor asks the bash on PATH: here one that answers as
# Bash 5.2 does, for any version it is asked.
_fb="$TEST_TEMP_DIR/bash52"; mkdir -p "$_fb"
cat > "$_fb/bash" <<'EOF'
#!/bin/sh
s=$(printf '%s' "$2" | sed -e 's/\${BASH_VERSINFO\[0\]}/5/g' -e 's/\${BASH_VERSINFO\[1\]}/2/g')
exec /bin/sh -c "$s"
EOF
chmod +x "$_fb/bash"
if /bin/bash -c '(( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 3) ))'; then
    assert_pass "[R6] (this host's /bin/bash meets the floor itself: the PATH case runs on macOS)"
else
    _miss="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" PATH="$_fb:/usr/bin:/bin" /bin/bash -c 'source "$1"; zb_required_software_missing; printf "%s" "$_ZB_REQSW_MISSING"' _ "$REPO_ROOT/scripts/lib/required-software.sh")"
    assert_contains "[R6] a Bash 5.2 on PATH, under an older shell, is named missing" "$_miss" "$(_line_of bash)"
fi

cleanup_test_env
print_test_results
