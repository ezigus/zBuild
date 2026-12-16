#!/usr/bin/env bash
# tests/lib/engine-parts.sh — an engine file and its parts: the files it
# sources from its own folder (runner.sh, cycle-orchestrator.sh, template.sh,
# 2026-12-13). A test that reads an engine file by path for what it must or
# must not contain reads all of them, so a function moved out stays checked.
# Found from the file's own source lines, never from a header a part could drop.
# Sourced library: no set -euo pipefail.

# zb_test_engine_parts <repo_root> <repo-relative path> — the file, then each
# file it sources as `source "$<dir var>/<name>.sh"` that is in its folder, one
# absolute path per line.
zb_test_engine_parts() {
    local root="$1" rel="$2" l d
    d="$root/${rel%/*}"
    printf '%s\n' "$root/$rel"
    while IFS= read -r l; do
        if [[ "$l" =~ ^[[:space:]]*source\ \"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/([A-Za-z0-9._-]+\.sh)\" ]] \
           && [[ -f "$d/${BASH_REMATCH[1]}" ]]; then
            printf '%s\n' "$d/${BASH_REMATCH[1]}"
        fi
    done < "$root/$rel"
}

# zb_test_engine_loads <repo_root> <repo-relative path> — every file the file
# loads from its own folder, one absolute path per line: its parts and the
# libraries it shares with other files. What bash loads when the file is
# sourced (traced, so a path in a variable, a loop or a continued line is
# seen), and what a load inside a function names on its line (read, since the
# function does not run here).
zb_test_engine_loads() {
    local root="$1" rel="$2" l d p tf re='(^|[[:space:];&|{])(source|\.)[[:space:]]+(.*)/([A-Za-z0-9._-]+\.sh)"?([[:space:];)]|$)'
    local -A seen=()
    d="$root/${rel%/*}"
    tf="$(mktemp "${TMPDIR:-/tmp}/zb-loads.XXXXXX")"
    ( cd "${TMPDIR:-/tmp}" && PS4='+@ ' BASH_XTRACEFD=9 bash -c 'set -x; source "$1"' _ "$root/$rel" 9>"$tf" >/dev/null 2>&1 ) || true
    while IFS= read -r l; do
        [[ "$l" =~ ^\+*@\ (source|\.)\ (.+)$ ]] || continue
        p="${BASH_REMATCH[2]}"
        [[ "$p" == */* && -f "$p" && "${p%/*}" -ef "$d" ]] && seen["${p##*/}"]=1
    done < "$tf"
    rm -f "$tf"
    while IFS= read -r l; do
        [[ "$l" =~ ^[[:space:]]*# ]] && continue
        if [[ "$l" =~ $re ]] && [[ "${BASH_REMATCH[3]}" != *..* ]] && [[ -f "$d/${BASH_REMATCH[4]}" ]]; then
            seen["${BASH_REMATCH[4]}"]=1
        fi
    done < "$root/$rel"
    unset 'seen[${rel##*/}]'
    for p in "${!seen[@]}"; do printf '%s\n' "$d/$p"; done
}

# zb_test_runner_main_src <repo_root> — runner.sh with main's steps read back
# in (#2743): each step call becomes its body, at the call's place, and a step's
# `_rn_next=… ; return 0` its `return N` / `continue` again. A test that reads
# main's code by its text reads this, so it reads the code in the order it runs.
zb_test_runner_main_src() {
    local root="$1" files=()
    mapfile -t files < <(zb_test_engine_parts "$root" core/pipeline/runner.sh)
    awk '
        function back(l,   s) {
            # A step returns a literal code (return:0, return:1); a code in a
            # variable would be left as written here.
            while (match(l, /_rn_next="return:[0-9]+"; return 0/)) {
                s = substr(l, RSTART + 17, RLENGTH - 17 - 11)
                l = substr(l, 1, RSTART - 1) "return " s substr(l, RSTART + RLENGTH)
            }
            gsub(/_rn_next="continue"; return 0/, "continue", l)
            gsub(/_rn_next="break"; return 0/, "break", l)
            return l
        }
        function emit(fn, pre,   i) {
            for (i = 1; i <= nb[fn]; i++)
                print (body[fn, i] == "" ? "" : pre back(body[fn, i]))
        }
        FNR == 1 { file++ }
        file == 1 { src[++n] = $0; next }
        /^_runner_(main|unit|stage)_[a-z_]+\(\) \{$/ { fn = $1; sub(/\(\).*/, "", fn); nb[fn] = 0; next }
        fn != "" && /^\}$/ { if (body[fn, nb[fn]] == "    return 0") nb[fn]--; fn = ""; next }
        fn != "" { body[fn, ++nb[fn]] = $0 }
        END {
            for (i = 1; i <= n; i++) {
                l = src[i]; t = l; sub(/^ +/, "", t); ind = substr(l, 1, length(l) - length(t))
                if (t == "_rn_next=\"\"" || t ~ /^case "\$_rn_next" in/) continue
                c = t; sub(/ "\$@"$/, "", c)
                if (c in nb) { emit(c, substr(ind, 5)); continue }
                if (match(t, /^[a-z]+:\*\) _runner_unit_[a-z_]+ ;;$/)) {
                    split(t, w, " ")
                    print ind w[1]; emit(w[2], ind); print ind "    ;;"
                    continue
                }
                print l
            }
        }' "${files[0]}" "${files[@]:1}"
}
