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
# shellcheck source=../../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
# shellcheck source=../../../../scripts/lib/stage-record-answers.sh
declare -F zb_stage_routed_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"

# _design_stage_json [validator] — design as the take is given it.
# The validator makes findings (its first kind, so a new record of its is one).
_design_stage_json() {
    if [[ -n "${1:-}" ]]; then printf '{"by":"design","prefix":"%s","creates":["finding","design-part"],"edits":true,"closes":true}' "${_DCK_ID_PREFIX:-DS}"
    else printf '{"by":"design","prefix":"%s","creates":["design-part","finding"],"edits":true}' "${_DCK_ID_PREFIX:-DS}"; fi
}

# _design_view_v <msg-var> <view-var> <records> <artifact_dir> <requirements> [validator]
# — what a call is shown of design's records: its parts and its open findings,
# drawn by the shared renderer; for the writing call, the findings other stages
# raise for design (zb_stage_routed_v), which it answers; for the validator,
# intake's requirements, on which it states holds. rc 1 when the records cannot
# be read.
_design_view_v() {
    local -n _dvm="$1" _dvv="$2"; local rec="$3" art="$4" rf="$5" val="${6:-}" own="" other="" ids
    local -a files=()
    _dvm=""; _dvv=""
    [[ -s "$rec" ]] && { own="$(jq -r '[.records[]? | select((.kind == "design-part" and .state == "proposed")
            or (.kind == "finding" and (.state == "open" or .state == "confirmed"))) | .id] | join(" ")' "$rec" 2>/dev/null)" || return 1; files+=("$rec"); }
    if [[ -n "$val" ]]; then
        [[ -n "$rf" && -s "$rf" ]] && { other="$(jq -r '[.records[]? | select(.kind == "requirement" and (.state == "open" or .state == "rejudge") and .fields.limit != true) | .id] | join(" ")' "$rf" 2>/dev/null)"; files+=("$rf"); }
    else
        zb_stage_routed_v other files "$art" design "design-part finding" "${_DCK_ID_PREFIX:-DS}" || other=""
    fi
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
# fills its type, kinds and about. A part removed keeps its why.
_design_hold() {
    local out code q
    out="$(jq -c '
        reduce .[] as $o ({ops: [], hard: [], qs: [], qsoft: []};
          if $o.op == "new" and $o.kind == "design-part" then
            ($o.fields.type // "") as $t | $o.fields as $f
            | if ($t | IN("spec", "step", "wiring", "supersedes", "decision", "title") | not) then
                .hard += ["line \($o.line): \($o.code) is of type \(if $t == "" then "none" else $t end): a part is a spec, step, wiring, supersedes, decision or title (type: <it>)"]
              elif $t == "spec" and (($f.tag // "") | IN("code", "no-code", "doc", "done") | not) then
                .hard += ["line \($o.line): \($o.code) is a SPEC with no status: tag: code, no-code, doc or done"]
              elif $t == "spec" and (($f.requirements // []) | length) == 0 then
                .hard += ["line \($o.line): \($o.code) is a SPEC that covers no requirement: requirements: <the ids of the requirements it covers>"]
              elif $t == "step" and ((($f.areas // []) | length) == 0 or (($f.serves // []) | length) == 0) then
                .hard += ["line \($o.line): \($o.code) is a step: areas: <the one file it changes> and serves: <the SPECs it does part of>"]
              elif $t == "wiring" and (($f.files // []) | length) == 0 then
                .hard += ["line \($o.line): \($o.code) is the wiring: files: <the files where the new code joins the system>, or none"]
              elif $t == "supersedes" and ((($f.path // "") == "") or (($f.tag // "") == "")) then
                .hard += ["line \($o.line): \($o.code) is a check it supersedes: path: <the test file> and tag: <its tag>"]
              else .ops += [$o] end
          elif $o.op == "new" and $o.kind == "finding" then
            if ($o.fields.quote // "") == "" then .qsoft += ["line \($o.line): \($o.code) is a question: quote the issue'"'"'s unclear words under it, quote: <the words>"]
            elif ($o.text | test("ASSUMED:"; "i") | not) then .qsoft += ["line \($o.line): \($o.code) is a question and has no ASSUMED: give the readings you see and the one you act on, ASSUMED: <the reading>"]
            else .qs += [$o | .fields = (.fields + {type: "question", kinds: ["issue-text"], about: []})] end
          elif $o.op == "move" and $o.to == "removed" then .ops += [$o | .note = {why: ($o.note.text // "")}]
          else .ops += [$o] end)' <<< "$1" 2>/dev/null)" || return 2
    _ZB_REC_HOLD_HARD="$(jq -r '.hard | join("\n")' <<< "$out")"
    _ZB_REC_HOLD_SOFT="$(jq -r '.qsoft | join("\n")' <<< "$out")"
    # A question's words are the issue's (#2571): one that quotes others is left out.
    local _qok="" _qi=0
    while IFS=$'\x1f' read -r code q; do
        [[ -n "$code" ]] || continue
        if _zb_unclear_words_hold "${_DESIGN_ISSUE:-}" "$q"; then _qok+="${_qok:+,}$_qi"
        else _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$code quotes words that are not in the issue: \"${q:0:100}\" — copy the issue's own words"; fi
        _qi=$((_qi + 1))
    done < <(jq -r '.qs[] | "\(.code)\u001f\(.fields.quote)"' <<< "$out")
    _ZB_REC_HOLD_OPS="$(jq -c "[.qs[$_qok]] as \$q | .ops + (if \"$_qok\" == \"\" then [] else \$q end)" <<< "$out")"
    return 0
}

# _design_findings_set <records> <check> <findings> — one write of a check's
# findings this try (<findings>: one a line, "<about id or empty><US><text>"):
# a finding no open record of that check holds (by its text) is made, about the
# part it names, of the kind design-part; a closed one is reopened; each open
# one of that check not found again is closed. Rc of the write.
_design_findings_set() {
    local rec="$1" check="$2" items="${3:-}" ops
    [[ -z "$items" && ! -s "$rec" ]] && return 0
    local -a cur=(--argjson cur 'null')
    [[ -s "$rec" ]] && cur=(--slurpfile cur "$rec")
    ops="$(jq -nc "${cur[@]}" --arg items "$items" --arg check "$check" --arg code "${_DCK_ID_PREFIX:-DS}CHCK" '
        ([($cur // [null])[0].records[]? | objects | select(.kind == "finding" and .fields.check == $check)]) as $have
        | ($have | map({key: .text, value: .}) | from_entries) as $by
        | [$items | split("\n")[] | select(. != "") | split("\u001f") | {about: .[0], text: (.[1:] | join(" "))}] | unique_by(.text) as $want
        | [ ($want[] | . as $w | $by[$w.text] as $r
              | if $r == null then {op: "new", kind: "finding", code: $code, text: $w.text,
                                    fields: ({type: "own-check", check: $check, kinds: ["design-part"]} + (if $w.about != "" then {about: [$w.about]} else {} end))}
                elif ($r.state == "closed" or $r.state == "overturned") then {op: "move", id: $r.id, to: "open", at: $r.state}
                else empty end),
            ($have[] | select(.state == "open" or .state == "confirmed") | . as $r | select(any($want[]; .text == $r.text) | not)
              | {op: "move", id: .id, to: "closed", at: .state}) ]' 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" design "$ops" > /dev/null
}

# _design_open_findings_v <var> <records> — design's open findings of its own
# checks (not its questions), one a line: "<id>: <text>".
_design_open_findings_v() {
    local -n _dof="$1"; _dof=""
    [[ -s "$2" ]] || return 0
    _dof="$(jq -r '.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and .fields.type == "own-check")
        | "\(.id): \(([.history[]? | .text // empty] | last) // .text)"' "$2" 2>/dev/null)"
}
