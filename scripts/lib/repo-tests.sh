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
    local cfg="$1/.zbuild/config.yaml" line in=0 k v missing=()
    ZB_RT=(); ZB_RT_PROBLEM=""
    if [[ -f "$cfg" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%$'\r'}"
            [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
            if [[ "$line" != [[:space:]]* ]]; then
                [[ "$line" =~ ^test:[[:space:]]*$ ]] && in=1 || in=0
                continue
            fi
            [[ $in -eq 1 && "$line" =~ ^[[:space:]]+(build|run|run_some|results):[[:space:]]*(.*)$ ]] || continue
            k="${BASH_REMATCH[1]}"; v="${BASH_REMATCH[2]}"
            v="${v%"${v##*[![:space:]]}"}"
            if [[ "$v" =~ ^\"(.*)\"$ || "$v" =~ ^\'(.*)\'$ ]]; then v="${BASH_REMATCH[1]}"; fi
            ZB_RT[$k]="$v"
        done < "$cfg"
    fi
    for k in "${_ZB_RT_KEYS[@]}"; do
        # Only build may be declared empty.
        if [[ -z "${ZB_RT[$k]+set}" || ( "$k" != build && -z "${ZB_RT[$k]}" ) ]]; then missing+=("$k"); fi
    done
    [[ ${#missing[@]} -eq 0 ]] && return 0
    local IFS=,; ZB_RT_PROBLEM="$cfg: test: needs ${missing[*]}"
    ZB_RT_PROBLEM="${ZB_RT_PROBLEM//,/, }"  # the keys, as a list
    return 1
}

# zb_repo_tests_cmd <key> <repo> [file...] — runs a declared command in <repo>.
# {files} in run_some becomes the files, each its own word, never shell text.
zb_repo_tests_cmd() {
    local key="$1" repo="$2"; shift 2
    local cmd="${ZB_RT[$key]:-}"
    [[ -n "$cmd" ]] || return 0
    if [[ "$key" == run_some && "$cmd" == *'{files}'* ]]; then
        cmd="${cmd//\{files\}/\"\$@\"}"
        (cd "$repo" && bash -c "$cmd" zb-run-some "$@")
    else
        (cd "$repo" && bash -c "$cmd")
    fi
}

# zb_repo_tests_results <repo> <out> — runs results into <out> and checks every
# line is `<status> TAB <test file> TAB <test id> [TAB <message>]`; rc 1 with ZB_RT_PROBLEM
# quoting the first line that is not, or saying how the command exited (§2).
zb_repo_tests_results() {
    local repo="$1" out="$2" rc=0 line
    ZB_RT_PROBLEM=""
    zb_repo_tests_cmd results "$repo" > "$out" || rc=$?
    if [[ $rc -ne 0 ]]; then
        ZB_RT_PROBLEM="the results command (${ZB_RT[results]:-}) exited $rc"
        return 1
    fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" ]] && continue
        [[ "$line" =~ ^(passed|failed|skipped|not-built)$'\t'[^$'\t']+$'\t'[^$'\t']+($'\t'.*)?$ ]] && continue
        ZB_RT_PROBLEM="the results command printed a line not in the form <status> TAB <test file> TAB <test id> [TAB <message>]: $line"
        return 1
    done < "$out"
    return 0
}
