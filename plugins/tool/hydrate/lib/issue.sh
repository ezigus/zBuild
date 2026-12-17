#!/usr/bin/env bash
# plugins/tool/hydrate/lib/issue.sh — the issue a run is on, read at the start
# of every run (audit D2/D3, decided with the user 2026-12-14; was intake's):
# its state (a closed one is refused, ADR-015 #456), then its title and body,
# never its comments (decided with the user 2026-12-06), kept as hydrate's
# issue-text records (texts.sh). No model call.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_HYDRATE_ISSUE_LOADED:-}" ]] && return 0
_ZBUILD_HYDRATE_ISSUE_LOADED=1
# shellcheck source=issue-state.sh
source "${BASH_SOURCE[0]%/*}/issue-state.sh"
# shellcheck source=texts.sh
source "${BASH_SOURCE[0]%/*}/texts.sh"

# _hydrate_issue <artifacts_dir> <issue> — the issue read and its texts kept in
# <artifacts_dir>/hydrate-records.json. Sets _HYDRATE_ISSUE_JSON ({title, body})
# on rc 0, and _HYDRATE_PLACEHOLDER, the stand-in's title, for an offline smoke
# run's stand-in. Rc 1 with _HYDRATE_ISSUE_OUTCOME and _HYDRATE_ISSUE_WHY set when the
# issue is closed (misconfigured: the operator's choice), cannot be read
# (unavailable: GitHub is not answering — a run must not go on with a goal
# that says nothing, #1804), or its texts cannot be written (broken).
_hydrate_issue() {
    local art="$1" issue="$2" raw="" rc=0 _had_e=0 msg
    _HYDRATE_ISSUE_JSON=""; _HYDRATE_PLACEHOLDER=""; _HYDRATE_ISSUE_OUTCOME=""; _HYDRATE_ISSUE_WHY=""
    if ! _hydrate_check_issue_state "$issue"; then
        _HYDRATE_ISSUE_OUTCOME=misconfigured
        _HYDRATE_ISSUE_WHY="refused issue #$issue — it is not in an actionable state"
        return 1
    fi
    [[ $- == *e* ]] && _had_e=1
    set +e
    # #491: stderr is not redirected — the stage-io input banner writes to fd 2.
    raw="$(run_captured_command hydrate gh issue view "$issue" --json title,body)"
    rc=$?
    (( _had_e )) && set -e
    # The issue, checked (a title) and kept as {title, body} in one jq (ADR-065).
    (( rc == 0 )) && _HYDRATE_ISSUE_JSON="$(jq -c 'select((.title | type) == "string" and (.title | length) > 0) | {title, body: (.body // "")}' <<< "$raw" 2>/dev/null)"
    if [[ -z "$_HYDRATE_ISSUE_JSON" ]]; then
        if [[ "${ZBUILD_ISSUE_ALLOW_PLACEHOLDER:-0}" == "1" && "$issue" =~ ^[0-9]+$ ]]; then
            # #1804: an offline smoke run may go on, but only when asked to. A
            # placeholder is not the issue's words: it is never kept as a text.
            warn "hydrate: gh issue view #${issue} failed (rc=${rc}); using a placeholder (ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1)"
            _HYDRATE_ISSUE_JSON="{\"title\":\"GitHub issue #$issue\",\"body\":\"\",\"placeholder\":true}"
            _HYDRATE_PLACEHOLDER="GitHub issue #$issue"
            return 0
        else
            error "hydrate: could not read issue #${issue} (gh rc=${rc}) — refusing to run on a goal that says nothing about what to build. Set ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1 for an offline smoke run."
            _HYDRATE_ISSUE_OUTCOME=unavailable   # disposition-ok: GitHub (gh issue view) is not responding
            _HYDRATE_ISSUE_WHY="could not read issue #${issue} from GitHub (gh rc=${rc})"
            return 1
        fi
    fi
    mkdir -p "$art" 2>/dev/null || true
    rc=0; msg="$(_hydrate_texts_write "$art/hydrate-records.json" "$_HYDRATE_ISSUE_JSON" 2>&1)" || rc=$?
    if (( rc != 0 )); then
        _HYDRATE_ISSUE_OUTCOME=broken
        _HYDRATE_ISSUE_WHY="the issue's text could not be kept in hydrate-records.json (rc $rc)${msg:+: ${msg%%$'\n'*}}"
        return 1
    fi
    return 0
}
