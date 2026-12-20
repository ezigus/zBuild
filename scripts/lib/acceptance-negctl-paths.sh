#!/usr/bin/env bash
# scripts/lib/acceptance-negctl-paths.sh — what the negative control judges a
# path to be (a test, production code), the check for code no requirement
# claims (ADR-069 §6), and the exit codes that are a timer's, a signal's or the
# harness's rather than a test's (ADR-069). Split from acceptance-negctl.sh,
# which sources it, to keep each file under 500 lines (ADR-065).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ACCEPTANCE_NEGCTL_PATHS_LOADED:-}" ]] && return 0
_ACCEPTANCE_NEGCTL_PATHS_LOADED=1
_ACCEPTANCE_NEGCTL_PATHS_DIR="${BASH_SOURCE[0]%/*}"
[[ "$_ACCEPTANCE_NEGCTL_PATHS_DIR" == "${BASH_SOURCE[0]}" ]] && _ACCEPTANCE_NEGCTL_PATHS_DIR="."

# _acceptance_is_test_path <path> — a test file: in one of the repository's
# test folders (ADR-069 §4, scripts/lib/test-paths.sh; was hard-coded, #2300).
# shellcheck source=test-paths.sh
source "$_ACCEPTANCE_NEGCTL_PATHS_DIR/test-paths.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" test-paths.sh"
_acceptance_is_test_path() {
    zb_is_test_path "${1:-}"
}

# _acceptance_is_production_path <path> — production code (ADR-069 §6): any
# path except tests (above), docs/ and Markdown files.
_acceptance_is_production_path() {
    local p="${1:-}"
    [[ -n "$p" ]] || return 1
    _acceptance_is_test_path "$p" && return 1
    [[ "$p" == docs/* || "$p" == *.md ]] && return 1
    return 0
}

# acceptance_unclaimed_code_check <design_md> <repo_root>  (#2304, ADR-069 §6)
# A requirement marked no-code or done is never run against the old code, so
# a change could ship code under those labels with nothing showing its tests
# fail without it. When the branch (merge-base..HEAD) changes production code
# and the block declares requirements but none of them is code, print one line
# per production path:
#   UNCLAIMED_CODE <path>
# and return 1. Otherwise print nothing and return 0. An untagged requirement
# counts as code: the negative control checks it as one (design-gate C3 rejects
# it before it gets here). A block with no requirement ids has no status to
# read, and a baseline that does not resolve has no diff to judge — both are
# silent here (the gate's preconditions and Level 1 own those cases).
acceptance_unclaimed_code_check() {
    local design_md="${1:-}" repo_root="${2:-}"
    [[ -n "$design_md" && -n "$repo_root" && -f "$design_md" ]] || return 0
    zb_design_has_contract "$design_md" || return 0
    local _sid
    for _sid in "${_ZBD_SPECS[@]}"; do
        case "${_ZBD_TAG[$_sid]}" in ""|code) return 0 ;; esac
    done
    local base_sha; base_sha="$(zbuild_resolve_merge_base "$repo_root")"
    [[ -n "$base_sha" ]] || return 0
    local p found=0
    while IFS= read -r p; do
        if _acceptance_is_production_path "$p"; then
            printf 'UNCLAIMED_CODE %s\n' "$p"
            found=1
        fi
    done < <(git -C "$repo_root" diff --name-only "$base_sha" HEAD 2>/dev/null || true)
    [[ "$found" -eq 0 ]]
}

# A timeout leaves the run's true pass/fail unknown, so it is an INFRASTRUCTURE
# signal, never a control/violation (ADR-069 #1188). Only the TIMER's own exit
# codes mean that: GNU `timeout` exits 124 when its timer fires (whatever signal
# then ended the child — it does not pass 143 through without --preserve-status),
# and 137 when its -k kill-after SIGKILL lands. These are OS conventions, the
# same in every repository and test runner.
#
# 143 (128+15) is NOT on the list: it means "a SIGTERM killed it", from anyone.
# #1847 run 20260928144733-57620: a TESTFILE stubbed the model call as
# `kill -TERM "$$"`, died at the merge-base after ~1s, and every SPEC after that
# point was reported `timeout:` — infra, owned by nobody — under a 60s timer
# that never fired. See _negctl_is_signal_rc.
_negctl_is_timeout_rc() {
    [[ "$1" -eq 124 ]] && return 0
    [[ "$1" -eq 137 && "${_ACCEPTANCE_TIMEOUT_KILL_OK:-}" == "yes" ]]
}

# rc 0 when the run was ended by a signal (128+N) and the timer did not send it:
# the test process was killed — often by itself. That is the test file's defect,
# not infrastructure, and the finding names the class so its author can act.
_negctl_is_signal_rc() {
    [[ "$1" =~ ^[0-9]+$ ]] && (( $1 > 128 && $1 <= 192 )) \
        && ! _negctl_is_timeout_rc "$1" && ! _negctl_is_sigkill_rc "$1"
}

# rc 0 for a SIGKILL (137) the timer did not send. Nothing inside a test
# normally sends SIGKILL; the usual sender is the OOM killer or an operator, so
# it is INFRASTRUCTURE (`NEGCTL ERROR sigkill:`), not the test's defect — and
# "signal a child instead" would be the wrong advice (review #2220). Before
# #1847's fix it read `timeout`, which was also infra; only the word changed.
_negctl_is_sigkill_rc() {
    [[ "$1" == "137" ]] && ! _negctl_is_timeout_rc "$1"
}

# #1670: rc classes meaning "the runner could not execute the file" rather than
# "an assertion failed" — 126 (found, not executable) and 127 (command not
# found). These are POSIX shell conventions, so the discrimination holds for any
# {files} runner configured via ZBUILD_ACCEPTANCE_RUN_CMD (#1478), not just bash.
_negctl_is_harness_rc() { [[ "$1" -eq 126 || "$1" -eq 127 ]]; }

# acceptance_spec_verdict <capture> <rc> <spec_id> — one SPEC's result from one
# run, read the same way by the before-run check, negctl and reachability
# (ADR-069 §4, §6): rc 0 it failed, 1 it passed, 2 no verdict. The default
# runner: the SPEC's own ✓/✗ lines. The repository's own command ran only this
# SPEC's tests: its exit code — unless the run timed out, died on a signal or
# could not start, which the caller classifies from the exit code.
acceptance_spec_verdict() {
    local cap="$1" rc="$2" sid="$3" v=0
    if [[ -n "${ZBUILD_ACCEPTANCE_RUN_CMD:-}" ]]; then
        if _negctl_is_timeout_rc "$rc" || _negctl_is_signal_rc "$rc" \
            || _negctl_is_sigkill_rc "$rc" || _negctl_is_harness_rc "$rc"; then
            return 2
        fi
        [[ "$rc" -eq 0 ]] && return 1
        return 0
    fi
    _negctl_spec_log_check "$cap" "$sid" || v=$?
    return "$v"
}
