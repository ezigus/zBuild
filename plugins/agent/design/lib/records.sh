#!/usr/bin/env bash
# plugins/agent/design/lib/records.sh — design's design as its own records
# (#2678 R3 R5, ADR-077; decided with the user 2026-12-06: design keeps its
# design as records, every reader reads them, design.md goes).
#
# Design's writing call and its validator each reply in the one record reply
# form through the one take every stage uses (zb_rec_reply_take). Its writing
# call makes and changes its design parts (design edits its own: edits: true),
# raises its questions, and answers the findings other stages raise about its
# records or its kind. Its validator states holds on each requirement it covers,
# notes each part it finds right, and raises a finding about what is not; it
# alone closes design's findings it raised. Design's script check (checks.sh)
# keeps its findings beside them (check: design-check), closed when it no
# longer finds them.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"
# shellcheck source=../../../../scripts/lib/record-takes.sh
declare -F zb_rec_call_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-takes.sh"
# shellcheck source=../../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
# shellcheck source=../../../../scripts/lib/stage-record-answers.sh
declare -F zb_stage_msg_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"

# _design_stage_json [validator] — design as the take is given it.
# The validator makes findings (its first kind, so a new record of its is one).
_design_stage_json() {
    if [[ -n "${1:-}" ]]; then printf '{"by":"design","prefix":"%s","creates":["finding","design-part"],"edits":true,"closes":true}' "${_DCK_ID_PREFIX:-DS}"
    else printf '{"by":"design","prefix":"%s","creates":["design-part","finding"],"edits":true}' "${_DCK_ID_PREFIX:-DS}"; fi
}

# _design_view_v <msg-var> <view-var> <records> <artifact_dir> <requirements> [validator]
# — what a call is shown of records, drawn by the shared renderer: for the
# writing call, the one router's (zb_stage_msg_v: its parts, its open findings,
# the findings meant for it, the requirements it sees), which it answers; for
# the validator, its parts and open findings and intake's requirements, on
# which it states holds. rc 1 when the records cannot be read.
_design_view_v() {
    local -n _dvm="$1" _dvv="$2"; local rec="$3" rf="$5" val="${6:-}" own="" other="" ids
    local -a files=()
    _dvm=""; _dvv=""
    if [[ -z "$val" ]]; then
        zb_stage_msg_v _dvm files design "${BASH_SOURCE[0]%/*}/../manifest.yaml" "$rec" || return 1
        [[ "$_dvm" == *'"carries":[]'* ]] && return 0
        _dvv="$(zb_rec_render_prompt "$_dvm" "${files[@]}" 2>/dev/null)" || return 1
        return 0
    fi
    [[ -s "$rec" ]] && { own="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select((.kind == "design-part" and .state == "proposed")
            or (rec_isfinding and rec_live)) | .id] | join(" ")' "$rec" 2>/dev/null)" || return 1; files+=("$rec"); }
    [[ -n "$rf" && -s "$rf" ]] && { other="$(jq -r "$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq_listed) | .id] | join(" ")' "$rf" 2>/dev/null)"; files+=("$rf"); }
    ids="$own${other:+ $other}"
    # No records yet: a message that carries none (the take still needs one).
    (( ${#files[@]} )) || files=("$rec")
    _dvm="$(zb_rec_message engine design "$ids" "" "${files[@]}" 2>/dev/null)" || return 1
    [[ -n "${ids// }" ]] || return 0
    _dvv="$(zb_rec_render_prompt "$_dvm" "${files[@]}" 2>/dev/null)" || return 1
    return 0
}

# _design_hold <ops> — design's rules on its writing call's reply (the take's
# hook). Reads _DESIGN_ISSUE (the issue's words), _DESIGN_RECF (its records).
# A new part has a type design makes, and the fields its type needs: a SPEC its
# tag (code, no-code, doc, done) and the requirements it covers; a step its
# areas and the SPECs it serves; the wiring its files (none for none); a check
# it supersedes its path and tag. A question quotes the issue's words; design
# fills its type, fix and about (the issue text holding its quote). A part removed keeps its why.
_design_hold() {
    local out code q _qi=0 _all=1 _qok=""
    # A new part's number is past every one its code has in the repository's
    # tests at the branch's start: a tag is the id alone (#2520, #2550,
    # ADR-069 §1), so an id another piece of work tagged is taken.
    local _taken="{}" _t _tags=""
    if [[ "$1" == *'"op":"new"'* && -n "${ZBUILD_REPO_ROOT:-}" ]]; then
        declare -F zb_test_tag_ids_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/item-ids.sh"
        declare -F zb_test_path_globs_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/test-paths.sh"
        zb_test_tag_ids_v _tags "$ZBUILD_REPO_ROOT" "${_DCK_ID_PREFIX:-DS}"
        local -A _hi=()
        local _n
        for _t in $_tags; do
            _n="${_t##*-}"; [[ ${#_n} -le 15 ]] || continue; _n=$((10#$_n))   # 08 is eight, not octal
            (( _n > ${_hi[${_t%-*}]:-0} )) && _hi[${_t%-*}]="$_n"
        done
        _taken=""; for _t in "${!_hi[@]}"; do _taken+="${_taken:+,}\"$_t\":${_hi[$_t]}"; done; _taken="{$_taken}"
    fi
    # One jq (ADR-065): its ops, problems, then its questions (JSON) and each
    # question's code and quote, a line each.
    local _rqf=/dev/null; [[ -s "${_DESIGN_REQF:-}" ]] && _rqf="$_DESIGN_REQF"
    declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"
    zb_reader_load issue-text || { _ZB_REC_HOLD_WHY="intake's issue-text reader cannot be loaded"; return 2; }
    local _own=/dev/null; [[ -s "${_DESIGN_RECF:-}" ]] && _own="$_DESIGN_RECF"
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --argjson taken "$_taken" --slurpfile rq "$_rqf" --slurpfile own "$_own" "$ZB_REC_JQ$ZB_ISSUE_TEXT_JQ$_ZB_REC_HOLD_JQ"'        def itxs: [$rq[]? | objects | .records[]? | objects | select(it_current) | .id];
        # A part'"'"'s rules, for a new part and for a part as an edit leaves it
        # (#2678: an edit is held as a creation is).
        def partbad($c; $f):
          ($f.type // "") as $t
          | if ($t | IN("spec", "step", "wiring", "supersedes", "decision", "title") | not) then
              "\($c) is of type \(if $t == "" then "none" else $t end): a part is a spec, step, wiring, supersedes, decision or title (type: <it>)"
            elif $t == "spec" and (($f.tag // "") | IN("code", "no-code", "doc", "done") | not) then
              "\($c) is a SPEC with no status: tag: code, no-code, doc or done"
            elif $t == "spec" and (($f.requirements // []) | length) == 0 then
              "\($c) is a SPEC that covers no requirement: requirements: <the ids of the requirements it covers>"
            elif $t == "step" and ((($f.areas // []) | length) == 0 or (($f.serves // []) | length) == 0) then
              "\($c) is a step: areas: <the one file it changes> and serves: <the SPECs it does part of>"
            elif $t == "wiring" and (($f.files // []) | length) == 0 then
              "\($c) is the wiring: files: <the files where the new code joins the system>, or none"
            elif $t == "supersedes" and ((($f.path // "") == "") or (($f.tag // "") == "")) then
              "\($c) is a check it supersedes: path: <the test file> and tag: <its tag>"
            else null end;
        reduce .[] as $o ({ops: [], hard: [], qs: [], qsoft: []};
          if $o.op == "new" and $o.kind == "design-part" then
            partbad($o.code; $o.fields) as $b
            | if $b != null then .hard += ["line \($o.line): \($b)"] else .ops += [$o] end
          elif $o.op == "field" and $o.after.kind == "design-part" then
            partbad($o.id; $o.after.fields) as $b
            | if $b != null then .hard += ["line \($o.line): \($b)"] else .ops += [$o] end
          elif $o.op == "new" and ($o | rec_isfinding) then
            if ($o.fields.quote // "") == "" then .qsoft += ["line \($o.line): \($o.code) is a question: quote the issue'"'"'s unclear words under it, quote: <the words>"]
            elif ($o.text | test("ASSUMED:"; "i") | not) then .qsoft += ["line \($o.line): \($o.code) is a question and has no ASSUMED: give the readings you see and the one you act on, ASSUMED: <the reading>"]
            # A question is about the issue'"'"'s text as it stands (audit D5/F22).
            elif (itxs | length) == 0 then .qsoft += ["line \($o.line): \($o.code) is a question, and no issue text is shown to be about: leave it out"]
            else .qs += [$o | .fields = (.fields + {type: "question", fix: "issue-text", about: ([$rq[]? | objects | .records[]?] | it_about($o.fields.quote // ""))})] end
          elif $o.op == "move" and $o.to == "removed" then .ops += [$o | .note = {why: ($o.note.text // "")}]
          else .ops += [$o] end)
        | def taken: if .op == "new" and $taken[.code] != null then .taken = $taken[.code] else . end;
        .ops |= map(taken) | .qs |= map(taken) | .soft = .qsoft
        # Each question raised as every finding is (audit A2, rec_raise): the
        # same claim asked again stands, or reopens; [] or its one change each.
        | [($own[0] // {}).records[]? | objects | select(rec_isfinding)] as $mine
        | [.qs[] | [rec_raise($mine)]] as $qr
        | holdout([($qr | add // [] | tojson), ([.qs[] | "\(.code)\u001f\(.fields.quote | gsub("[\n\u001f]"; " "))"] | join("\n")), ($qr | tojson)])' <<< "$1" 2>/dev/null)" || {
        [[ "$_rqf" == /dev/null ]] || { zb_stage_records_bad "$_rqf" && _ZB_REC_HOLD_WHY="$_ZB_ABOUT_WHY"; }; return 2; }
    _zb_rec_hold_split "$out"
    local _qs="${_ZB_REC_HOLD_X[0]:-[]}"
    # A question's words are the issue's (#2571): one that quotes others is left out.
    while IFS=$'\x1f' read -r code q; do
        [[ -n "$code" ]] || continue
        if _zb_unclear_words_hold "${_DESIGN_ISSUE:-}" "$q"; then _qok+="${_qok:+,}$_qi"
        else _all=0; _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$code quotes words that are not in the issue: \"${q:0:100}\" — copy the issue's own words"; fi
        _qi=$((_qi + 1))
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    # The questions join the ops: in the shell when every one holds, which is
    # the usual case; a jq picks those that do only when one does not.
    if [[ "$_qs" == "[]" ]]; then :
    elif (( _all )); then
        if [[ "$_ZB_REC_HOLD_OPS" == "[]" ]]; then _ZB_REC_HOLD_OPS="$_qs"; else _ZB_REC_HOLD_OPS="${_ZB_REC_HOLD_OPS%]},${_qs#[}"; fi
    else
        _ZB_REC_HOLD_OPS="$(jq -nc --argjson o "$_ZB_REC_HOLD_OPS" --argjson q "${_ZB_REC_HOLD_X[2]:-[]}" "\$o + (if \"$_qok\" == \"\" then [] else ([\$q[$_qok]] | add // []) end)" 2>/dev/null)"
    fi
    return 0
}

# _design_findings_set <records> <check> <findings> — a check's findings this
# try, as every stage keeps them (zb_stage_findings_set): kind design-part.
_design_findings_set() { zb_stage_findings_set "$1" design "${_DCK_ID_PREFIX:-DS}CHCK" "$2" design-part "${3:-}"; }

# _design_open_findings_v <var> <records> — design's open findings of its own
# checks (not its questions, nor a requirement no test could observe: the
# issue's, audit C3), one a line: "<id>: <text>".
_design_open_findings_v() {
    local -n _dof="$1"; _dof=""
    [[ -s "$2" ]] || return 0
    _dof="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'.records[]? | select(rec_isfinding and rec_live and .fields.type == "own-check" and .fields.check != "validator:none")
        | "\(.id): \(rec_words)"' "$2" 2>/dev/null)"
}
