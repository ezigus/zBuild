#!/usr/bin/env bash
# plugins/agent/intake/lib/requirements.sh — the issue's requirements as
# intake's records (#2306, ADR-070 §1, §2; #2445; #2678, ADR-077).
#
# Every later stage reads intake's records instead of re-reading the issue's
# prose for itself. The issue's texts are hydrate's records (audit D2/D3); an
# edit of them first moves the requirements whose words it took away to
# rejudge (records.sh); a model call writes the requirements from the issue alone, and a second
# checks them against it, each replying in the one record reply form through
# the one take every stage uses (reply.sh). Each call has one turn and is
# given only the issue, so neither reads the code. Ids come only from intake's
# records file: a new record's number is the next its code has had there.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_REQUIREMENTS_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_REQUIREMENTS_LOADED=1
# shellcheck source=../../../../scripts/lib/helpers.sh
declare -F zbuild_engine_tmpdir_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/helpers.sh"
# shellcheck source=../../../../scripts/lib/item-ids.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/item-ids.sh"
# shellcheck source=../../../../scripts/lib/trace.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh"
# #2477: the engine and fingerprint a kept list is checked against.
# shellcheck source=../../../../scripts/lib/judge.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/judge.sh"
# #2569: a requirement the check adds is held to the issue's words.
# shellcheck source=missing-quote.sh
source "${BASH_SOURCE[0]%/*}/missing-quote.sh"
# #2571 (ADR-070 §1, ADR-069 §12): what intake finds unclear, in the one form.
# shellcheck source=unclear.sh
source "${BASH_SOURCE[0]%/*}/unclear.sh"
# #2482 (ADR-001): intake's id prefix, from its manifest — every requirement
# id starts with it, so no SPEC's id is ever the same.
_IREQ_SF=""; zb_stage_file_v _IREQ_SF; zb_id_prefix_v _IREQ_PX "$_IREQ_SF"

# _ireq_issue_text <issue_json> — the issue as the calls are shown it.
_ireq_issue_text() {
    jq -r '"TITLE: \(.title // "")\n\n\(.body // "")"' <<< "${1:-}" 2>/dev/null
}

# #2678: the issue's texts and intake's records; the two calls in the reply form.
# shellcheck source=records.sh
source "${BASH_SOURCE[0]%/*}/records.sh"
# shellcheck source=reply.sh
source "${BASH_SOURCE[0]%/*}/reply.sh"
# The words of the two calls (ADR-076).
# shellcheck source=prompts.sh
source "${BASH_SOURCE[0]%/*}/prompts.sh"

# _ireq_input_fp_v <var> <issue> — the fingerprint of what the list is written
# from (#2477, ADR-070 §1): the engine, the issue as the calls are shown it, and
# intake's own instructions as written. Comments are not in it: the list never
# reads them. `declare -f` prints a body as the running bash formats it, so a
# new bash makes the calls once more: an extra call, never a missed one.
_ireq_input_fp_v() {
    local -n _iif="$1"; local _iif_e _iif_t
    judge_engine_v _iif_e
    _iif_t="$(declare -f _ireq_write_own _ireq_check_own _ireq_limits)"
    judge_fp_v _iif "$_iif_e"$'\n'"$2"$'\n'"$_iif_t"
}

# _ireq_terms_v <var> <issue_text> — the issue's ## Terms section, word for
# word, with no model (#2555, ADR-070): the lines under a `## Terms` or
# `### Terms` heading (any case, a colon allowed), up to the next heading,
# without the blank lines around them. A heading inside a code fence is text,
# and a carriage return (a CRLF body) is dropped.
_ireq_terms_v() {
    local -n _itv="$1"; local _l _in=0 _fence=0 _out="" _re='^##(#)?[[:space:]]+[Tt][Ee][Rr][Mm][Ss]:?[[:space:]]*$'
    _itv=""
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        _l="${_l%$'\r'}"
        if [[ "$_l" == '```'* ]]; then
            _fence=$(( 1 - _fence ))
        elif (( ! _fence )); then
            if (( ! _in )); then [[ "$_l" =~ $_re ]] && _in=1; continue; fi
            [[ "$_l" =~ ^\#{1,3}[[:space:]] ]] && break
        fi
        (( _in )) && _out+="$_l"$'\n'
    done <<< "$2"
    while [[ "$_out" == $'\n'* ]]; do _out="${_out#$'\n'}"; done
    while [[ "$_out" == *$'\n' ]]; do _out="${_out%$'\n'}"; done
    _itv="$_out"
}

# _intake_requirements_take <issue_json> <records_file> <texts_file> — the
# requirements for an issue read as {title, body}, in intake's records (#2678),
# from its texts in <texts_file> (hydrate's records, audit D2/D3): what an edit
# took away moved to rejudge (records.sh), then the writing call and its check
# (reply.sh), then holds stated on each current text (records.sh). An
# unchanged issue under the same engine and instructions (#2477: the input
# fingerprint its last result kept, _INTAKE_PREV_FP) keeps the records as they
# are and asks no model. Sets _INTAKE_REQ_META ({input_fp, terms, issue_ids}:
# what intake's result carries, no requirement), only once the records hold
# what it describes, and _INTAKE_REQ_CHANGES (what
# was added and removed this run, from the records). rc 1, with
# _INTAKE_REQ_OUTCOME set, when a call fails, its reply cannot be used, or a
# records write is refused (broken).
_intake_requirements_take() {
    local file="$2" issue texts _o
    _IREQ_TEXTS="${3:-}"
    _INTAKE_REQ_OUTCOME=""; _INTAKE_REQ_CHANGES=""; _INTAKE_REQ_NOTES=""; _INTAKE_REQ_WHY=""; _INTAKE_REQ_WROTE=""; _INTAKE_REQ_KEPT=""; _INTAKE_REQ_META="{}"
    # The issue's texts (#2678; hydrate's, audit D2/D3): their parts, by id.
    texts="$(jq -c "$ZB_ISSUE_TEXT_JQ"'{texts: [.records[]? | select(it_current) | {id, parts: .fields.parts}]}' "${_IREQ_TEXTS:-/dev/null}" 2>/dev/null)"
    [[ -n "$texts" ]] || texts='{"texts":[]}'
    issue="$(_ireq_issue_text "${1:-}")"
    local _terms=""; _ireq_terms_v _terms "$issue"
    # #2462: the ids the issue's own words write — labels of the issue's, never
    # ours — kept in intake's result, so design refuses them as its ids.
    local _iss="" _s="$issue" _re='[A-Z][A-Z0-9]{2,5}-[0-9]+'
    while [[ "$_s" =~ $_re ]]; do
        [[ "$_iss" == *$'\n'"${BASH_REMATCH[0]}"$'\n'* ]] || _iss+=$'\n'"${BASH_REMATCH[0]}"$'\n'
        _s="${_s#*"${BASH_REMATCH[0]}"}"
    done
    local _ifp=""; _ireq_input_fp_v _ifp "$texts"
    local _meta
    _meta="$(jq -nc --arg iss "$_iss" --arg fp "$_ifp" --arg terms "$_terms" '
        {issue_ids: ($iss | split("\n") | map(select(length > 0)))}
        + (if $fp != "" then {input_fp: $fp} else {} end)
        + (if $terms != "" then {terms: $terms} else {} end)')" || _meta="{}"
    # #2477: an unchanged issue under the same engine and instructions gives the
    # same records, so they are kept and no model is asked.
    if [[ -n "$_ifp" && "$_ifp" == "${_INTAKE_PREV_FP:-}" && -s "$file" ]]; then
        _INTAKE_REQ_KEPT=1; _INTAKE_REQ_META="$_meta"; touch "$file"
        _INTAKE_REQ_CHANGES='{"added":[],"removed":[]}'
        _ireq_texts_hold "$file" "$_IREQ_TEXTS" || return 1
        declare -F emit_event >/dev/null 2>&1 && emit_event "intake.requirements.kept" "plugin=intake" 2>/dev/null
        return 0
    fi
    local _had=""; [[ -s "$file" ]] && _had=1
    local _wrc=0 _wmsg
    _wmsg="$(_ireq_rejudge_write "$file" "$_IREQ_TEXTS" 2>&1)" || _wrc=$?
    (( _wrc == 0 )) || { _ireq_broken "$_wrc" "$file" "$_wmsg"; return 1; }
    _INTAKE_REQ_WROTE=1   # the records now hold this try's texts (plugin.sh)
    _ireq_take write "$file" "$issue" || return 1
    _ireq_take check "$file" "$issue" || return 1
    # F15: the check never changes the list. What it finds, the writing call
    # fixes on a second turn, and the check judges again; still found, the try
    # cannot be used.
    if [[ -n "$_IREQ_OPEN" ]]; then
        _ireq_take write "$file" "$issue" || return 1
        _ireq_take check "$file" "$issue" || return 1
        [[ -z "$_IREQ_OPEN" ]] || { _INTAKE_REQ_OUTCOME=unusable; _INTAKE_REQ_WHY="intake's check still finds the list wrong after the writing call's second turn: $_IREQ_OPEN"; return 1; }
    fi
    _ireq_texts_hold "$file" "$_IREQ_TEXTS" || return 1
    # Only now do the records hold what the fingerprint describes.
    _INTAKE_REQ_META="$_meta"
    # #2460, #2462: what changed this run, by id, read from the records.
    if [[ -n "$_had" ]]; then
        _INTAKE_REQ_CHANGES="$(jq "${ZB_REC_RULES_ARGS[@]}" -c --arg run "${ZBUILD_RUN_ID:-}" "$ZB_REC_JQ"'
            def words: rec_words;
            [.records[]? | select(.kind == "requirement")] as $r
            | {added: [$r[] | select((.history[0].run // "") == $run and .state != "removed") | {id, text: words}],
               removed: [$r[] | select(.state == "removed" and (([.history[] | select(.state == "removed")] | last | .run // "") == $run))
                         | {id, text: words, reason: ([.history[] | select(.state == "removed")] | last | .why // "")}]}' "$file" 2>/dev/null || true)"
    fi
    return 0
}

# _intake_write_requirements <artifact_dir> <issue_json> <texts_file> — the requirements,
# kept as intake's records (<artifact_dir>/intake-records.json, #2678). rc 1
# when they cannot be written; _INTAKE_REQ_OUTCOME then says why (broken: a
# records write, in the library's words).
_intake_write_requirements() {
    local art="${1:-}"
    [[ -n "$art" ]] || return 1
    _IREQ_ERR="${art%/*}/runtime/intake-take.err"; [[ -d "${_IREQ_ERR%/*}" ]] || _IREQ_ERR=/dev/null
    _intake_requirements_take "${2:-}" "$art/intake-records.json" "${3:-}"
}
