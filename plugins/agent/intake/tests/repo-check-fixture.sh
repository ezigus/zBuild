#!/usr/bin/env bash
# plugins/agent/intake/tests/repo-check-fixture.sh — the repository check's
# test fixture, shared by intake-repo-check-test.sh and
# intake-repo-check-cites-test.sh (split to keep each under 500 lines, ADR-065).
# Sourced after test-helpers.sh, intake-records-fixture.sh and intake-test-lib.sh.
# shellcheck disable=SC2034  # read by the tests that source it

# The model is faked at the router's innermost wrapper (ADR-012); everything
# else, the router and redaction included, is our own code: the shared test
# environment's stand-in router is put back. The repository check's calls each
# leave a line; its answer for call N is _IC_ANSWER_N (else _IC_ANSWER). The
# other two calls answer as a model that finds nothing wrong.
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json" ZBUILD_RUN_ID="intake-repo-check"
: > "$ZBUILD_EVENTS_JSONL"   # the router emits its redaction event here
unset _ZBUILD_ROUTER_LOADED
# shellcheck source=../../../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh"
_IC_PROMPT="$TEST_TEMP_DIR/prompt.txt"; _IC_CALLS="$TEST_TEMP_DIR/repo-calls"
_IC_ANSWER="" _IC_ANSWER_2=""
_WRITE_REPLY=$'RQEVNT: open — every shape_floor event has a reason.\nsource: HYTEXT-1:2\n\nRQSKIP: open — a skip says it was a skip.\nsource: HYTEXT-1:2'
_model() {
    if [[ "$1" == *"THE REPOSITORY —"* ]]; then
        printf 'x\n' >> "$_IC_CALLS"; printf '%s' "$1" > "$_IC_PROMPT"
        local n; n="$(grep -c x "$_IC_CALLS")"
        if [[ "$n" -ge 2 && -n "$_IC_ANSWER_2" ]]; then printf '%s\n' "$_IC_ANSWER_2"; else printf '%s\n' "$_IC_ANSWER"; fi
    elif [[ "$1" == *"check the list of requirements"* ]]; then
        if [[ -n "${_CK_SAY:-}" ]]; then zb_test_intake_holds "$1" | sed "s/: holds — .*/: holds — $_CK_SAY/"; else zb_test_intake_holds "$1"; fi
    else printf '%s\n' "${_IR:-$_WRITE_REPLY}"; fi
}
_route_call_claude() { _ROUTE_RESPONSE="$(_model "$2")"; return 0; }

ISSUE_TEXT="Shape-floor events carry the result's reason. R1: every shape_floor event has a reason. R2: a skip says it was a skip."
ISSUE_JSON="$(jq -nc --arg b "$ISSUE_TEXT" '{title: "Shape-floor events", body: $b}')"

# _setup <name> [goal|no-reqs] — the issue's texts made by hydrate's writer and
# the requirements by intake's own (its writing call and words check); the
# repository holds the lines a quote may name.
_setup() {
    _S="$TEST_TEMP_DIR/$1"; _A="$_S/artifacts"; _R="$_A/intake-output.json"
    mkdir -p "$_A" "$_S/repo/docs/adr" "$_S/repo/lib"
    if [[ "${2:-}" == goal ]]; then
        _T="$_A/hydrate-output.json"
        ( export ZBUILD_CURRENT_STAGE=hydrate; source "$REPO_ROOT/plugins/tool/hydrate/lib/texts.sh" >/dev/null 2>&1
          _HYDRATE_PX=HY _hydrate_texts_write "$_T" "$(jq -nc --arg b "$ISSUE_TEXT" '{body: $b}')" goal ) >/dev/null 2>&1
    else
        _T="$(zb_test_issue_texts "$_A" "$ISSUE_JSON")"
        [[ "${2:-}" == no-reqs ]] || _intake_write_requirements "$_A" "$ISSUE_JSON" "$_T" >/dev/null 2>&1 \
            || echo "fixture: intake could not write the requirements: ${_INTAKE_REQ_OUTCOME:-} ${_INTAKE_REQ_WHY:-}" >&2
    fi
    printf '%s\n' '# ADR-069' '- **The shape floor is removed**, with its check and its `shape_floor.*` events.' > "$_S/repo/docs/adr/ADR-069.md"
    printf '%s\n' 'skip_reason="precondition_unmet" written with the skip' > "$_S/repo/lib/check.sh"
    export ZBUILD_ARTIFACT_DIR="$_A" ZBUILD_REPO_ROOT="$_S/repo"
    : > "$_IC_PROMPT"; : > "$_IC_CALLS"; _IC_ANSWER=""; _IC_ANSWER_2=""
}
# _run — the check as its dispatch runs it: the folder's outputs handed on and
# the engine's blocks written first (ADR-067 §2).
_run() {
    _RC=0; local -x ZBUILD_CURRENT_STAGE=intake ZBUILD_STAGE_INPUTS="" ZBUILD_STAGE_BLOCKS=""
    zb_test_index_dir "$_A"; zb_test_dispatch_blocks intake "$_S" hydrate
    _intake_repo_check "$_R" "$_T" >/dev/null 2>&1 || _RC=$?
}
_out() { printf '%s' "${_INTAKE_REPO_OUTCOME:-MISSING}"; }
_why() { printf '%s' "${_INTAKE_REPO_REASON:-}"; }
_sum() { printf '%s' "${_INTAKE_REPO_BODY:-}"; }
_calls() { grep -c x "$_IC_CALLS"; }
# Its records: the open findings of the repository check's types.
_open() { jq -r '[.records[]? | select(.kind == "finding" and .state == "open" and ((.fields.type // "") | IN("already-true", "contradicts-adr", "gone")))] | '"${1:-length}" "$_R" 2>/dev/null || echo 0; }
# Its statuses: the holds the repository check stated.
_holds() { jq -r '[.answers[]? | select(.state == "holds" and (.text | startswith("the repository: "))) | .id] | '"${1:-join(\" \")}" "$_R" 2>/dev/null; }
# _intake_reply <reply> — a later intake writing reply on its records,
# through intake's own take (the model stubbed), as a later run's intake makes it.
_intake_reply() {
    ( _IR="$1"
      _IREQ_TEXTS="$_T"; _ireq_take write "$_R" "$(_ireq_issue_text "$ISSUE_JSON")" ) >/dev/null 2>&1
}

H_E='RQEVNT-1: holds — still needed' H_S='RQSKIP-1: holds — still needed'
DONE_S=$'RQDONE: open — the skip already says it was a skip, with its reason — ACCEPTED IF: the requirement is dropped\ntype: already-true\nabout: RQSKIP-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'
ADR_E=$'RQADR: open — ADR-069 removed the shape floor and its events — ACCEPTED IF: the acceptance check\'s own events carry the reason\ntype: contradicts-adr\nabout: RQEVNT-1\nquote: docs/adr/ADR-069.md | - **The shape floor is removed**, with its check and its `shape_floor.*` events.'
