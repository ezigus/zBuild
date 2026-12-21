#!/usr/bin/env bash
# scripts/lib/repo-tests.sh — a repository's test commands and its result lines (ADR-078).
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail here.
[[ -n "${_ZB_REPO_TESTS_LOADED:-}" ]] && return 0
_ZB_REPO_TESTS_LOADED=1

declare -gA ZB_RT=()
ZB_RT_PROBLEM=""
_ZB_RT_KEYS=(build run run_some results)

# zb_repo_tests_load <repo> — reads the test: block of <repo>/.zbuild/config.yaml
# into ZB_RT; rc 1 with ZB_RT_PROBLEM naming every key not declared (ADR-078 §1).
zb_repo_tests_load() {
    local cfg="$1/.zbuild/config.yaml" line in=0 ind="" k v missing=()
    ZB_RT=(); ZB_RT_PROBLEM=""
    if [[ -f "$cfg" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%$'\r'}"
            [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
            if [[ "$line" != [[:space:]]* ]]; then
                [[ "$line" =~ ^test:[[:space:]]*(#.*)?$ ]] && in=1 || in=0
                ind=""; continue
            fi
            # The block's keys are at its first line's indent; deeper lines belong to another key.
            [[ $in -eq 1 && "$line" =~ ^([[:space:]]+)([^[:space:]].*)$ ]] || continue
            [[ -n "$ind" ]] || ind="${BASH_REMATCH[1]}"
            [[ "${BASH_REMATCH[1]}" == "$ind" && "${BASH_REMATCH[2]}" =~ ^(build|run|run_some|results):[[:space:]]*(.*)$ ]] || continue
            k="${BASH_REMATCH[1]}"; v="${BASH_REMATCH[2]}"
            # A quoted scalar loses its quotes and any comment after it; a command
            # that only starts and ends with a quote does not. A comment is a # after a space
            # (or the whole value).
            if [[ "$v" =~ ^\"([^\"]*)\"[[:space:]]*(#.*)?$ || "$v" =~ ^\'([^\']*)\'[[:space:]]*(#.*)?$ ]]; then v="${BASH_REMATCH[1]}"
            elif [[ "$v" == \#* ]]; then v=""
            else v="${v%%[[:space:]]#*}"; v="${v%"${v##*[![:space:]]}"}"; fi
            ZB_RT[$k]="$v"
        done < "$cfg"
    fi
    for k in "${_ZB_RT_KEYS[@]}"; do
        # Only build may be declared empty.
        if [[ -z "${ZB_RT[$k]+set}" || ( "$k" != build && -z "${ZB_RT[$k]}" ) ]]; then missing+=("$k"); fi
    done
    [[ ${#missing[@]} -eq 0 ]] && return 0
    local IFS=,; ZB_RT_PROBLEM=".zbuild/config.yaml: test: needs ${missing[*]}"
    ZB_RT_PROBLEM="${ZB_RT_PROBLEM//,/, }"  # the keys, as a list
    return 1
}

# zb_repo_tests_cmd_v <var> <key> [file...] — the declared command as shell text
# to run in the repository; empty when it is declared empty. {files} in
# run_some becomes the files, each its own word, never shell text.
zb_repo_tests_cmd_v() {
    local -n _zrcv="$1"; local key="$2"; shift 2
    local cmd="${ZB_RT[$key]:-}" q f
    _zrcv=""
    [[ -n "$cmd" ]] || return 0
    if [[ "$key" == run_some && "$cmd" == *'{files}'* ]]; then
        printf -v q '%q' "${cmd//\{files\}/\"\$@\"}"
        _zrcv="bash -c $q zb-run-some"
        for f in "$@"; do printf -v q '%q' "$f"; _zrcv+=" $q"; done
    else
        printf -v q '%q' "$cmd"; _zrcv="bash -c $q"
    fi
}

# zb_repo_tests_cmd <key> <repo> [file...] — runs a declared command in <repo>.
zb_repo_tests_cmd() {
    local key="$1" repo="$2" c; shift 2
    zb_repo_tests_cmd_v c "$key" "$@"
    [[ -n "$c" ]] || return 0
    (cd "$repo" && eval "$c")
}

# zb_repo_tests_check <file> — every line of <file> is `<status> TAB <test file>
# TAB <test id> [TAB <message>]`; rc 1 with ZB_RT_PROBLEM quoting the first that is not (§2).
# ZB_RT_COUNT: the result lines read.
zb_repo_tests_check() {
    local line
    ZB_RT_PROBLEM=""; ZB_RT_COUNT=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" ]] && continue
        [[ "$line" =~ ^(passed|failed|skipped|not-built)$'\t'[^$'\t']+$'\t'[^$'\t']+($'\t'.*)?$ ]] && { ZB_RT_COUNT=$((ZB_RT_COUNT + 1)); continue; }
        ZB_RT_PROBLEM="the results command printed a line not in the form <status> TAB <test file> TAB <test id> [TAB <message>]: $line"
        return 1
    done < "$1"
    return 0
}

# zb_repo_tests_results <repo> <out> — runs results into <out> and checks it;
# rc 1 with ZB_RT_PROBLEM saying how the command exited, or quoting a bad line.
zb_repo_tests_results() {
    local rc=0
    ZB_RT_PROBLEM=""
    zb_repo_tests_cmd results "$1" > "$2" || rc=$?
    if [[ $rc -ne 0 ]]; then
        ZB_RT_PROBLEM="the results command (${ZB_RT[results]:-}) exited $rc"
        return 1
    fi
    zb_repo_tests_check "$2"
}
