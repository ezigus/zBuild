#!/usr/bin/env bash
# plugins/agent/build/lib/secrets.sh — build checks its own change for secrets
# (#2371): the engine's scan (scripts/lib/change-secrets.sh) of the files build
# may change, every file outside the test folders (ADR-069 §5).
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_BUILD_SECRETS_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_SECRETS_LOADED=1

# _build_secret_check <repo_root>
# Sets _BUILD_SECRET_FINDINGS (one plain sentence per secret: where, which rule,
# never the value), _BUILD_SECRET_LOCATIONS (file<TAB>line<TAB>rule, the same
# findings as data) and _BUILD_SECRET_OUTCOME/_BUILD_SECRET_WHY (broken, and
# why, when the change could not be scanned). rc 0.
_build_secret_check() {
    local f l r loc
    _BUILD_SECRET_FINDINGS=(); _BUILD_SECRET_LOCATIONS=(); _BUILD_SECRET_OUTCOME=""; _BUILD_SECRET_WHY=""
    # Its code is loaded by plugin.sh, which notes a file that did not load.
    if ! declare -F zb_change_secrets >/dev/null 2>&1 || [[ " ${_ZBUILD_CONTRACT_LOAD_ERRORS:-} " == *" change-secrets.sh "* ]]; then
        _BUILD_SECRET_OUTCOME=broken; _BUILD_SECRET_WHY="the secret scan's code did not load"
        return 0
    fi
    zb_change_secrets "$1" code
    _BUILD_SECRET_OUTCOME="$_ZB_CHANGE_SECRETS_OUTCOME"; _BUILD_SECRET_WHY="$_ZB_CHANGE_SECRETS_WHY"
    for loc in ${_ZB_CHANGE_SECRETS[@]+"${_ZB_CHANGE_SECRETS[@]}"}; do
        IFS=$'\t' read -r f l r <<< "$loc"
        _BUILD_SECRET_LOCATIONS+=("$loc")
        if [[ "$r" == env_file ]]; then
            _BUILD_SECRET_FINDINGS+=("a .env secrets file was added at $f; remove it from the change")
        else
            _BUILD_SECRET_FINDINGS+=("a secret-like value ($r) was added at $f:$l; remove it — read it from the environment or configuration instead")
        fi
    done
    return 0
}

# _build_stage_run_checked <same args as _build_stage_run_inner>  (#2371)
# Build checks its own change: after a pass that finished, it scans the change
# for secrets. #2460 (ADR-021 §4): the engine owns every retry — a secret ends
# the try `unusable`, with where it is (never the value) as its findings —
# build's records (#2677) — and the engine runs build again, the next try
# shown them under Previous work.
# A pass that did not finish ends the stage as it said.
_build_stage_run_checked() {
    local summary_json="$4"
    local repo_root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
    local rc=0
    _BUILD_REC_FAIL=""
    _build_stage_run_inner "$@" || rc=$?
    [[ $rc -eq 0 ]] || return "$rc"
    # #2677: a try its records write broke stays broken, saying why.
    [[ -z "${_BUILD_REC_FAIL:-}" ]] || return 0
    _build_secret_check "$repo_root"
    if [[ -n "$_BUILD_SECRET_OUTCOME" ]]; then
        stage_result_add "$summary_json" "$_BUILD_SECRET_OUTCOME" "the change could not be scanned for secrets: $_BUILD_SECRET_WHY" 2>/dev/null || true
        return 0
    fi
    # #2677: each secret is a record of build's, kept apart as the secret
    # check's: this check alone closes them, once a try's change holds none.
    local _sart="${5:-${summary_json%/*}}" _sb="" _items=""
    if [[ ${#_BUILD_SECRET_FINDINGS[@]} -eq 0 ]]; then
        [[ -s "$_sart/build-output.json" ]] && { IFS= read -r -d '' _sb < "$_sart/build-output.json" || true; }
        [[ "$_sb" == *'"check":"secret"'* ]] || return 0
        _build_findings_set "$_sart" all "" secret && return 0
        stage_result_add "$summary_json" broken "$_BUILD_REC_FAIL" 2>/dev/null || true
        return 1
    fi
    emit_event "build.checks.failed" "plugin=build" "findings=${#_BUILD_SECRET_FINDINGS[@]}" 2>/dev/null || true
    printf -v _items '\x1f%s\n' "${_BUILD_SECRET_FINDINGS[@]}"
    if ! _build_findings_set "$_sart" all "$_items" secret; then
        stage_result_add "$summary_json" broken "$_BUILD_REC_FAIL" 2>/dev/null || true
        return 1
    fi
    stage_result_add "$summary_json" unusable \
        "the change holds ${#_BUILD_SECRET_FINDINGS[@]} secret(s) — the next try removes them" 2>/dev/null || true
    stage_summary_write "$(dirname "$summary_json")/build-summary.md" "build" "fail" \
        "the change holds ${#_BUILD_SECRET_FINDINGS[@]} secret(s) — the next try removes them" \
        "$(printf -- '- %s\n' "${_BUILD_SECRET_FINDINGS[@]}")"
    return 1
}
