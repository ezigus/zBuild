#!/usr/bin/env bash
# plugins/agent/issue-check/plugin.sh — does the issue still make sense against
# the system as it is today? (#2614, ADR-074)
#
# Kind: agent  Tier: T2. One read-only call judges each of intake's
# requirements, shown as intake's records, in the record reply form (#2678,
# ADR-077 §8): holds (still needed), or a finding of issue-check's own about
# it — already true, contradicts an ADR, or about something that no longer
# exists. Any finding ends the run (misconfigured: the operator rewrites the
# issue), saying what is wrong, with the line that shows it, and a better set
# of requirements.
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_ISSUE_CHECK_LOADED:-}" ]] && return 0
_ZBUILD_ISSUE_CHECK_LOADED=1

# shellcheck source=../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]}"
_IC_ROOT="$_ZBUILD_PLUGIN_ROOT"
# shellcheck source=../../../scripts/lib/stage-summary.sh
source "$_IC_ROOT/scripts/lib/stage-summary.sh"
# shellcheck source=../../../scripts/lib/stage-result.sh
source "$_IC_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../../core/event-bus/event-bus.sh
source "$_IC_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../../core/router/route.sh
source "$_IC_ROOT/core/router/route.sh"
# shellcheck source=../../../scripts/lib/acceptance-block.sh
source "$_IC_ROOT/scripts/lib/acceptance-block.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/earlier-output.sh
source "$_IC_ROOT/scripts/lib/earlier-output.sh"
# shellcheck source=../../../scripts/lib/judge.sh
source "$_IC_ROOT/scripts/lib/judge.sh"
# shellcheck source=../../../scripts/lib/stage-handoff.sh
source "$_IC_ROOT/scripts/lib/stage-handoff.sh"
# shellcheck source=../../../scripts/lib/merge-base.sh
declare -F zbuild_resolve_merge_base_v >/dev/null 2>&1 || source "$_IC_ROOT/scripts/lib/merge-base.sh"
# shellcheck source=../../../scripts/lib/llm-agent.sh
source "$_IC_ROOT/scripts/lib/llm-agent.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/router-rc-classify.sh
source "$_IC_ROOT/scripts/lib/router-rc-classify.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/persona-resolve.sh
source "$_IC_ROOT/scripts/lib/persona-resolve.sh" 2>/dev/null || true
# shellcheck source=../../../core/plugin-registry/persona.sh
source "$_IC_ROOT/core/plugin-registry/persona.sh" 2>/dev/null || true

# shellcheck source=./lib/records.sh
source "${BASH_SOURCE[0]%/*}/lib/records.sh"
zb_id_prefix_v _IC_PREFIX "${BASH_SOURCE[0]%/*}/manifest.yaml" 2>/dev/null || _IC_PREFIX=IC

_ic_emit() { declare -f eb_emit_event >/dev/null 2>&1 && eb_emit_event "$@" || true; }
# shellcheck source=../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "$_IC_ROOT/scripts/lib/record-render.sh"

# _ic_prompt <issue> <requirements as records> <starting commit or empty> — the call's text.
_ic_prompt() {
    local start="the repository as it is now"
    [[ -n "$3" ]] && start="the repository at commit $3, where this run's branch began on the default branch. The branch's own commits after it are earlier work on this issue, not the system: read files as they are at that commit (git show $3:<path>, git log $3)"
    cat <<EOF
You are checking whether an ISSUE still makes sense against the system as it is
today, before anyone designs or builds anything for it.

## What you own
One judgement for every requirement in ISSUE REQUIREMENTS, by its id: does the
system as it is now still need it? Answer only with records, one block each, a
blank line after each.

A requirement still needed — the system does not do it yet, and no ADR forbids
it — gets its status:
<the requirement's id>: holds — <why it is still needed>

A requirement that does not hold is a finding of yours about it, its code
${_IC_PREFIX:-IC}, then 3 or 4 capital letters or digits that say what it is
about, with no number:
${_IC_PREFIX:-IC}CODE: open — <what is wrong> — ACCEPTED IF: <what the issue could ask instead, or: the requirement is dropped>
type: <already-true, contradicts-adr or gone>
about: <the requirement's id>
quote: <file> | <the line that shows it>

- already-true — the system already does what it asks.
- contradicts-adr — a live ADR decided otherwise, and the issue does not say it
  changes that decision. A requirement that would reverse a recorded decision
  contradicts it: only the person who wrote the issue may reverse it. An issue
  that names the ADR and says it amends or supersedes that statement is still
  needed: its author is the one changing the decision.
- gone — it is about code, a check, an event or a file that has been removed
  or replaced, so it cannot be built as written.

When any requirement does not hold, end with a better set of requirements for
the issue — what it should ask for, given the system as it is — one record each:
${_IC_PREFIX:-IC}SUGG: open — <a requirement>
type: suggest

Keep the requirements that are still needed in it, in their own words. Text
that carries on starts with "| "; write nothing but records.

## What you judge against
ISSUE — what was asked for, in the requester's own words.
ISSUE REQUIREMENTS — intake's requirements, as its records.
THE SYSTEM — $start. Read it yourself: its code, its tests, its ADRs
(docs/adr/, each with its amendments; a later amendment overrides an earlier
statement), and its history (git log). Read the ADRs the issue cites, and the
ones about the code it names. An issue written long ago may name files or
behaviour that later changes removed: look for them, and when they are gone,
find out with git log what removed or replaced them.

A QUOTE is <file> | <one line from it, at least three words>, copied as it
is, with no quote marks around it: it is checked, and one that is not in that
file makes the answer unusable. A contradicts-adr quote is an ADR's line, from
docs/adr/. A holds needs no quote.

ISSUE:
$1

ISSUE REQUIREMENTS:
$2

## What you must not do
- Do not change any file: you read only.
- Do not judge whether the issue is a good idea: only whether it still holds
  against the system as it is.
- Do not raise a finding about a requirement without a quote that shows it.
- Answer only, in the form above.
EOF
}

# _ic_write <dir> <outcome> <reason> [data_json] [body] — the result and report.
_ic_write() {
    local dir="$1" o="$2" r="$3" d="${4:-}" b="${5:-}"
    [[ -n "$d" ]] || d='{"findings":[]}'
    stage_result_write "$dir/issue-check-result.json" "$o" "$r" "$d" >/dev/null 2>&1 \
        || _ic_emit "issue_check.result.write_failed" "dir=$dir"
    stage_summary_write "$dir/issue-check-summary.md" "issue-check" "$o" "$r" "${b:-- $r}"
}

# _ic_finish <dir> <requirements-records> — the result and the report, drawn
# from issue-check's open records. rc 1 when the issue needs rewriting, so the
# runner names the stop with its reason (ADR-054 §6).
_ic_finish() {
    local dir="$1" rf="$2" o n total body ids sj
    o="$(jq -c --slurpfile rq "$rf" '
        {"already-true": "is already true today", "contradicts-adr": "contradicts an ADR", "gone": "is about something that no longer exists"} as $w
        | ([$rq[0].records[]? | select(.kind == "requirement") | {key: .id, value: (([.history[]? | .text // empty] | last) // .text)}] | from_entries) as $words
        | ([$rq[0].records[]? | select(.kind == "requirement" and (.state == "open" or .state == "rejudge"))] | length) as $total
        | [.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed"))] as $open
        | [$open[] | select(.fields.type != "suggest") | (.fields.about[0] // "") as $a
            # Its latest words name the requirement first (_ic_hold): the
            # words of the requirement follow its id.
            | ((([.history[]? | .text // empty] | last) // .text) | ltrimstr($a + " ")) as $t
            | {line: "\($a) (\($words[$a] // "")) \($t) — \(.fields.quote // "")", name: "\($a) \($w[.fields.type] // "does not hold")"}] as $p
        | {total: $total, n: ($p | length), body: ([$p[] | "- \(.line)"] | join("\n")), ids: ([$p[].name] | join(", ")),
           suggested: [$open[] | select(.fields.type == "suggest") | .text]}' "$dir/issue-check-records.json" 2>/dev/null)" \
        || o='{"total":0,"n":0,"body":"","ids":"","suggested":[]}'
    [[ -n "$o" ]] || o='{"total":0,"n":0,"body":"","ids":"","suggested":[]}'
    n="$(jq -r '.n' <<< "$o")"; total="$(jq -r '.total' <<< "$o")"
    if (( n == 0 )); then
        _ic_emit "issue_check.judged" "verdict=pass" "problems=0"
        _ic_write "$dir" pass "every requirement still holds against the system as it is ($total checked)" \
            '{"findings":[]}' "- every requirement the issue states is still needed by the system as it is"
        return 0
    fi
    body="$(jq -r '.body + "\n\nA better set of requirements for the issue:\n" + ([.suggested[] | "- \(.)"] | join("\n"))' <<< "$o")"
    ids="$(jq -r '.ids' <<< "$o")"; sj="$(jq -c '.suggested' <<< "$o")"
    _ic_emit "issue_check.judged" "verdict=misconfigured" "problems=$n"
    _ic_write "$dir" misconfigured \
        "the issue needs rewriting: $n of $total requirement(s) no longer hold against the system as it is — $ids; issue-check's report suggests a better set" \
        "$(jq -nc --argjson s "$sj" --argjson n "$n" '{findings: [], suggested: $s, problems: $n}')" "$body"
    return 1
}

# ─── issue_check_run <stage_id> <state_file> ─────────────────────────────────
issue_check_run() {
    local IFS=$' \t\n'
    local stage_id="${1:-issue-check}" state_file="${2:-}"; : "$stage_id"
    local art="${ZBUILD_ARTIFACT_DIR:-}"
    [[ -n "$art" ]] || { [[ -n "$state_file" ]] && art="$(dirname "$state_file")/artifacts"; }
    [[ -n "$art" ]] && mkdir -p "$art" 2>/dev/null || { printf 'issue-check: no artifact directory to write to\n' >&2; return 1; }
    local issue="" req_f="" reqs="" msg="" ids=""
    issue="$(earlier_issue_text "$art" 2>/dev/null || true)"
    req_f="$(earlier_requirements "$art" 2>/dev/null || true)"
    # #2678 R2: every requirement record it sees, a limit too, drawn by the
    # shared renderer; the message carries them.
    if [[ -n "$req_f" && -s "$req_f" ]]; then
        ids="$(jq -r '[.records[]? | select(.kind == "requirement" and (.state == "open" or .state == "rejudge")) | .id] | join(" ")' "$req_f" 2>/dev/null)"
        if [[ -n "$ids" ]]; then
            msg="$(zb_rec_message engine issue-check "$ids" "" "$req_f" 2>/dev/null)" \
                && reqs="$(zb_rec_render_prompt "$msg" "$req_f" 2>/dev/null)" \
                || { _ic_write "$art" broken "issue-check could not read intake's requirement records ($req_f)"; return 1; }
        fi
    fi
    if [[ -z "$reqs" ]]; then
        # A goal run has no issue; an issue run whose list is missing is broken.
        if [[ -n "$issue" && -z "$req_f" ]]; then
            _ic_write "$art" broken "the issue's requirements were not written by intake — the issue was not checked"
            return 1
        fi
        _ic_emit "issue_check.judged" "verdict=pass" "problems=0"
        _ic_write "$art" pass "no issue requirements to check"
        return 0
    fi
    local root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}" base="" head=""
    zbuild_resolve_merge_base_v base "$root"
    head="$(git -C "$root" rev-parse HEAD 2>/dev/null || true)"
    [[ "$base" == "$head" ]] && base=""
    local tier="T2"
    declare -f resolve_tier >/dev/null 2>&1 \
        && tier="$(resolve_tier issue-check "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null || printf 'T2')"
    local framed
    if ! framed="$(stage_prompt_compose_parts --fresh "$(_ic_prompt "$issue" "$reqs" "$base")")"; then
        _ic_write "$art" misconfigured "the prompt could not be composed — the engine's blocks are missing; the issue was not checked"
        return 1
    fi
    # ADR-060 §6, ADR-077 §8: the reply in the record form, through the one
    # take: a reply that cannot be used is asked again once, with what was
    # wrong; a failed call is not.
    local rc=0 rec="$art/issue-check-records.json"
    _IC_REC="$rec" _IC_REQS="$ids" _IC_REPO="$root" _IC_SAID="" _IC_TIER="$tier"
    zb_rec_reply_take "$rec" "$msg" "{\"by\":\"issue-check\",\"prefix\":\"${_IC_PREFIX:-IC}\",\"creates\":[\"finding\"]}" \
        _ic_ask "$framed" _ic_hold > /dev/null 2>&1 || rc=$?
    case "$rc" in
        0) ;;
        4)  local _v="" _reason="" _disp="broken"
            declare -f _llm_router_classify >/dev/null 2>&1 && _llm_router_classify "$_ZB_REC_TAKE_ASK_RC" _v _reason 2>/dev/null
            declare -f router_reason_disposition >/dev/null 2>&1 \
                && _disp="$(router_reason_disposition "${_reason:-router_rc_nonzero}")"
            _ic_write "$art" "$_disp" "the model call failed (${_reason:-rc=$_ZB_REC_TAKE_ASK_RC}) — the issue was not checked"
            return 1 ;;
        # ADR-054 §6a: the stage ran but its answer cannot be used — retry.
        2)  _ic_write "$art" unusable "the answer could not be used, even when asked again: ${_ZB_REC_TAKE_WHY#unusable: } — the issue was not checked"
            return 0 ;;
        *)  _ic_write "$art" broken "issue-check could not write its records: ${_ZB_REC_TAKE_WHY:-the records write failed}"
            return 1 ;;
    esac
    local _rm=""
    if ! _rm="$(_ic_records_close "$rec" "$req_f" "$_IC_SAID" 2>&1)"; then
        _ic_write "$art" broken "issue-check could not write its records: ${_rm:-the records write failed}"
        return 1
    fi
    _ic_finish "$art" "$req_f"
}

# _ic_ask <prompt> — the one call, its reply printed: the take's ask.
_ic_ask() { declare -f route_to_model >/dev/null 2>&1 || return 1; route_to_model "${_IC_TIER:-T2}" "$1"; }

issue_check_cleanup() { return 0; }
