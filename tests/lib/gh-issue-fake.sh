#!/usr/bin/env bash
# tests/lib/gh-issue-fake.sh — a fake `gh` for a run on an issue: the issue's
# state, its title and body, and the repository's name, from MOCK_GH_* set by
# the test (ADR-012: GitHub is replaced by a fake binary on PATH). Hydrate
# reads the issue (audit D2/D3); the tests of every stage that runs on one
# share this. Sourced after setup_test_env (it writes under $TEST_TEMP_DIR/bin).
# shellcheck disable=SC2016  # the fake's code, expanded when it runs

# ─── gh mock for --issue tests ───────────────────────────────────────────────
# Use the shared mock_binary helper (no string interpolation into the mock
# script — title/body/rc/state/stateReason/repo are read at runtime from env
# vars, so arbitrary content with quotes/backticks/$() is safe). Unrecognized
# invocations exit 2 with a diagnostic so contract drift in the production
# `gh` call fails the test loudly instead of silently succeeding.
#
# Dispatches THREE call shapes (issue #456):
#   1. gh issue view N --json state,stateReason --jq …    → state envelope
#   2. gh issue view N --json title,body --jq …           → title+body (#421)
#   3. gh repo view --json nameWithOwner --jq …           → repo slug
mock_binary "gh" '
[[ -z "${MOCK_GH_LOG:-}" ]] || printf "%s\\n" "$*" >> "$MOCK_GH_LOG"
case "${1:-} ${2:-}" in
    "issue view")
        # Distinguish the two --json shapes by inspecting field list (${5}).
        if [[ "${4:-}" == "--json" && "${5:-}" == "state,stateReason" ]]; then
            # MOCK_GH_STATE_RC overrides; otherwise inherit MOCK_GH_RC so a
            # single fail-switch (#421 compat) flips both call shapes.
            _rc="${MOCK_GH_STATE_RC:-${MOCK_GH_RC:-0}}"
            if [[ "$_rc" -ne 0 ]]; then
                exit "$_rc"
            fi
            payload="$(jq -nc \
                --arg s "${MOCK_GH_STATE:-OPEN}" \
                --arg r "${MOCK_GH_STATE_REASON:-}" \
                "{state:\$s, stateReason:(if \$r == \"\" then null else \$r end)}")"
            if [[ "${6:-}" == "--jq" ]]; then
                printf "%s" "$payload" | jq -r "$7"
            else
                printf "%s" "$payload"
            fi
            exit 0
        elif [[ "${4:-}" == "--json" && ( "${5:-}" == "title,body" || "${5:-}" == "title,body,comments" ) ]]; then
            if [[ "${MOCK_GH_RC:-0}" -ne 0 ]]; then
                exit "${MOCK_GH_RC}"
            fi
            # #1729: comments ride the same call. MOCK_GH_COMMENTS is a JSON
            # array supplied by the test; absent, it is empty.
            # A body past the limit of one argument comes from a file (MOCK_GH_ISSUE_BODY_FILE).
            payload="$(printf "%s" "${MOCK_GH_ISSUE_BODY:-}" | jq -Rsc \
                --arg t "${MOCK_GH_ISSUE_TITLE:-}" \
                --argjson c "${MOCK_GH_COMMENTS:-[]}" \
                --rawfile bf "${MOCK_GH_ISSUE_BODY_FILE:-/dev/null}" \
                "{title:\$t, body:(if \$bf != \"\" then \$bf else . end), comments:\$c}")"
            if [[ "${6:-}" == "--jq" ]]; then
                printf "%s" "$payload" | jq -r "$7"
            else
                printf "%s" "$payload"
            fi
            exit 0
        fi
        printf "mock gh: unexpected issue view args: %s\n" "$*" >&2
        exit 2
        ;;
    "repo view")
        if [[ "${MOCK_GH_REPO_RC:-0}" -ne 0 ]]; then
            exit "${MOCK_GH_REPO_RC}"
        fi
        slug="${MOCK_GH_REPO:-acme/zbuild}"
        if [[ "${2:-}" == "view" && "${3:-}" == "--json" && "${5:-}" == "--jq" ]]; then
            printf "%s\n" "$slug"
        else
            printf "{\"nameWithOwner\":\"%s\"}\n" "$slug"
        fi
        exit 0
        ;;
    *)
        printf "mock gh: unexpected args: %s\n" "$*" >&2
        exit 2
        ;;
esac
'

_set_gh_mock() {
    # $1=title $2=body $3=exit-rc [$4=state] [$5=stateReason]
    export MOCK_GH_ISSUE_TITLE="$1"
    export MOCK_GH_ISSUE_BODY="$2"
    export MOCK_GH_RC="$3"
    export MOCK_GH_STATE="${4:-OPEN}"
    export MOCK_GH_STATE_REASON="${5:-}"
    # When tests want the state-check call to also fail, they set MOCK_GH_STATE_RC.
    export MOCK_GH_STATE_RC="${MOCK_GH_STATE_RC:-0}"
}

_clear_gh_mock() {
    unset MOCK_GH_ISSUE_TITLE MOCK_GH_ISSUE_BODY MOCK_GH_RC \
          MOCK_GH_STATE MOCK_GH_STATE_REASON MOCK_GH_STATE_RC \
          MOCK_GH_REPO MOCK_GH_REPO_RC ZBUILD_ALLOW_CLOSED_ISSUE
    rm -f "$TEST_TEMP_DIR/bin/gh"
}
