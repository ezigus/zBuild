#!/usr/bin/env bash
# plugins/agent/build/lib/reply.sh — build's records, written by its call in the
# one record reply form through the one take every stage uses (#2677, #2678,
# ADR-067 §5; decided with the user 2026-12-06: every rebuilt stage in the new
# shape).
#
# Build answers each design step with a change record of its own (step: the
# step's id): done, quoting the line this change added that does it (quote:
# <file> | <line>), or done saying "not needed: <why>"; not-mine, raising a
# finding about the step for design. It answers each finding another stage
# raised for it (fixed / wrong / not-mine, fix: what must change). Its tool
# calls write the records to a reply file as it goes (build-reply.txt); the
# take reads that file, and asks again once by running the call again.
#
# After the take, build's step check reads its change records (_build_steps_check):
# a step with no record, or not done, a quote that is no line this branch added
# in the step's areas, is a finding of build's; a done step its validator has
# not judged since its latest change is judged by build's check call, which
# notes the record (holds) or raises a finding about it.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_BUILD_REPLY_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_REPLY_LOADED=1
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"
# shellcheck source=../../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
# shellcheck source=../../../../scripts/lib/stage-record-answers.sh
declare -F zb_stage_msg_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"
# shellcheck source=../../../../scripts/lib/record-takes.sh
declare -F zb_rec_loop_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-takes.sh"


# _build_records_instructions_v <var> <reply file> — what build's prompt says
# about its records.
_build_records_instructions_v() {
    local -n _bri="$1"; local px _bri_steps="" _rf="" _bri_ans=""; px="${_BUILD_PX:-BU}"; zb_record_form_v _rf
    zb_record_answer_form_v _bri_ans "change finding" "quote: <file> | <a line you added for it>"
    # #2565: design's steps, when it wrote any, are each answered.
    (( ${#_BUILD_STEP_DESC[@]} > 0 )) && _bri_steps="Answer every step of the plan with a change record of yours, by the step's id:

${px}STEP: done — <what you did>
step: <the step's id>
quote: <file> | <a line this change added that does the step>

${px}STEP: done — not needed: <why, in terms the code shows: the file and what in it already does the step>
step: <the step's id>

The quote is a line this branch added, in a file in that step's areas, copied as
it is. It is checked, and a check call reads the file around it: a line this
branch did not add, a file outside the step's areas, a line that does not do what
the step says, or a reason the code does not bear out sends you round again. A
change record you already have (shown under YOUR RECORDS) you change by its id —
${px}STEP-1: done — <what you did now>, with its new quote: under it — never a
second record for one step. A step accepted before stands until you change it;
it is judged again when the code in the step's areas changes, its line is gone,
or the step or a SPEC it serves changes.

When a step is wrong, or cannot be done as written, say so as a finding about it,
and move its change record to not-mine:
${px}FIND: open — <what is wrong with the step, and why>
kind: finding
about: <the step's id>
fix: design-part

"
    _bri="### Your records: each step of the plan, and each finding for you
Write your records to this file as you go — a record line, its fields, a blank
line after each — and keep it up to date: it is your answer, and what it holds
when your time runs out still counts:
  $2

${_bri_steps}Answer each finding shown under FINDINGS FOR YOU, by its id:
${_bri_ans}
A test that cannot pass on code that already does what its requirement says is
not yours to change: answer not-mine, fix: test, saying why. A finding with no
answer stays open, and is shown to you again.
${_rf}"
}

# _build_msg_v <msg-var> <art> — the message build's take reads its reply
# against, made by the one router (zb_stage_msg_v): what the engine's Previous
# work shows it — its own records, the findings meant for it and the design
# parts and tests it sees. rc 1 when they cannot be read.
_build_msg_v() {
    local -a _bmf=()
    zb_stage_msg_v "$1" _bmf "" "" "${2%/}/build-output.json"
}

# _build_hold <ops> — build's rules on its reply (the take's hook). A change
# record names a design step (step:), one record a step; one done quotes a line
# (<file> | <line>) or says "not needed: <why>": one that does neither is left
# out with a note, the rest kept, so its step is still owed (audit E, F14: the
# one rule). A finding of build's is about a design step, for design. Reads _BUILD_RECF and _BUILD_STEP_IDS (" <ids> ").
_build_hold() {
    local out _rf="$_BUILD_RECF" l w
    [[ -s "$_rf" ]] || _rf=/dev/null
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg steps "${_BUILD_STEP_IDS:- }" --slurpfile f "$_rf" "$ZB_REC_JQ$_ZB_REC_HOLD_JQ"'
        ([($f[0] // {}).records[]? | select(.kind == "change") | {key: (.fields.step // ""), value: .id}] | from_entries) as $have
        | ([($f[0] // {}).records[]? | {key: .id, value: .}] | from_entries) as $by
        | ([.[] | select(.op == "field" and .field == "quote") | {key: .id, value: .value}] | from_entries) as $qf
        | def isstep($s): ($steps | contains(" \($s) "));
          def untraced($s): (($by[$s].fields.check // "") | . == "change-check" or . == "build-check") and ($by[$s].text // "" | test(" traces to no (design )?step"));
          def doneok($t; $q): ($q // "") != "" or ($t | test("^\\s*not needed\\s*:"; "i"));
        reduce .[] as $o ({ops: [], hard: [], seen: {}, left: []};
          if $o.op == "new" and $o.kind == "change" then
            ($o.fields.step // "") as $s
            | if (isstep($s) | not) then .hard += ["line \($o.line): \($o.code) names no step of the plan: step: <one of the steps shown>"]
              elif $have[$s] != null then .hard += ["line \($o.line): step \($s) has your change record \($have[$s]): change it by its id"]
              elif .seen[$s] then .hard += ["line \($o.line): step \($s) has two change records in this reply: one a step"]
              elif ($o.to // $o.state) == "done" and (doneok($o.text; $o.fields.quote) | not) then .left += ["\($o.line)\u001f\($o.code) is done: quote the line that does it, quote: <file> | <line>, or say not needed: <why> — left out"]
              else .seen[$s] = true | .ops += [$o | .fields.type = "step-work"] end
          elif ($o.op == "move" or $o.op == "reword") and ($by[$o.id].kind // "") == "change"
               and (($o.to // $by[$o.id].state) == "done")
               and (doneok($o.note.text // ""; $qf[$o.id] // $by[$o.id].fields.quote) | not) then
            .left += ["\($o.line)\u001f\($o.id) is done: quote the line that does it, quote: <file> | <line>, or say not needed: <why> — left out"]
          elif $o.op == "new" and ($o | rec_isfinding) then
            # For design (audit D5/F22, A2): about one design step, or one
            # finding of build'"'"'s about a file that traces to no step.
            ($o | f_about[0] // "") as $a
            | if ($o | f_kinds) != ["design-part"] or $a == "" or ((isstep($a) or untraced($a)) | not) then
              .hard += ["line \($o.line): \($o.code): a finding of yours is about a step of the plan, or a file of yours that traces to no step: about: <the step id, or that finding'"'"'s id>, fix: design-part"]
            else .ops += [$o | .fields.type = "handed"] end
          else .ops += [$o] end) | holdout([.left | map(gsub("\n"; " ")) | join("\n")])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    while IFS=$'\x1f' read -r l w; do [[ -n "$l" ]] && zb_rec_hold_leave "$l" "line $l: $w"; done <<< "${_ZB_REC_HOLD_X[0]:-}"
    zb_rec_hold_leave_apply
    return 0
}

# _build_take <repo> <art> <prompt_file> <tier> — build's reply, held to its
# rules and written to build-output.json. rc 0; rc 1 with _BUILD_TAKE_FAIL its
# outcome (unusable, broken, or the failed call's) and _BUILD_TAKE_WHY.
_build_take() {
    local repo="$1" art="${2%/}" msg
    _BUILD_TAKE_FAIL="" _BUILD_TAKE_WHY="" _BUILD_TAKE_NOTES=""
    _ZB_ABOUT_WHY=""
    _build_msg_v msg "$art" || { _BUILD_TAKE_FAIL=broken; _BUILD_TAKE_WHY="build could not read the records it is shown: ${_ZB_ABOUT_WHY:-$art/build-output.json}"; return 1; }
    local -x _BUILD_RECF="$art/build-output.json"
    zb_rec_loop_take "$art/build-output.json" "$msg" "{\"by\":\"build\",\"prefix\":\"${_BUILD_PX:-BU}\",\"creates\":[\"change\",\"finding\"],\"edits\":true}" \
        _build_hold "$repo" "$art" "$3" "$4" "$_BUILD_REPLY_FILE" && { _BUILD_TAKE_NOTES="${_ZB_REC_TAKE_NOTES%$'\n'}"; return 0; }
    _BUILD_TAKE_FAIL="$_ZB_LOOP_TAKE_FAIL" _BUILD_TAKE_WHY="$_ZB_LOOP_TAKE_WHY"
    return 1
}
