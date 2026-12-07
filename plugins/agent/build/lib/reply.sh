#!/usr/bin/env bash
# plugins/agent/build/lib/reply.sh — build's records, written by its call in the
# one record reply form through the one take every stage uses (#2677, #2678,
# ADR-077 §8; decided with the user 2026-12-06: every rebuilt stage in the new
# shape).
#
# Build answers each design step with a change record of its own (step: the
# step's id): done, quoting the line this change added that does it (quote:
# <file> | <line>), or done saying "not needed: <why>"; not-mine, raising a
# finding about the step for design. It answers each finding another stage
# raised for it (fixed / wrong / not-mine, kinds: what must change). Its tool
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
declare -F zb_stage_routed_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"


# _build_records_instructions_v <var> <reply file> — what build's prompt says
# about its records.
_build_records_instructions_v() {
    local -n _bri="$1"; local px _bri_steps="" _rf=""; px="${_BUILD_PX:-BU}"; zb_record_form_v _rf
    # #2565: design's steps, when it wrote any, are each answered.
    (( ${#_BUILD_STEP_DESC[@]} > 0 )) && _bri_steps="Answer every design step with a change record of yours, by the step's id:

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

When a step cannot be done as written, say so as a finding for design, and move
its change record to not-mine:
${px}FIND: open — <what design must settle, and why>
kind: finding
about: <the step's id>
kinds: design-part

"
    _bri="### Your records: each design step, and each finding for you
Write your records to this file as you go — a record line, its fields, a blank
line after each — and keep it up to date: it is your answer, and what it holds
when your time runs out still counts:
  $2

${_bri_steps}Answer each finding shown under FINDINGS FOR YOU, by its id:
<its id>: fixed — <what you changed>
quote: <file> | <a line you added for it>
<its id>: wrong — <why it does not hold>
<its id>: not-mine — <why your job cannot fix it>
kinds: <the kind that must change: test, design-part>
A test that cannot pass on code that already does what its requirement says is
not yours to change: answer not-mine, kinds: test, saying why. A finding with no
answer stays open, and is shown to you again.
${_rf}"
}

# _build_msg_v <msg-var> <art> — the message build's take reads its reply
# against: its own records (its change records, its open findings) and the
# findings other stages raised for it (zb_stage_routed_v) — what the engine's
# Previous work shows it. rc 1 when they cannot be read.
_build_msg_v() {
    local -n _bvm="$1"; local art="${2%/}" rec="${2%/}/build-records.json" own="" other="" owed=""
    local -a files=()
    _bvm=""
    [[ -s "$rec" ]] && { own="$(jq -r '[.records[]? | select(.kind == "change" or (.kind == "finding" and (.state == "open" or .state == "confirmed"))) | .id] | join(" ")' "$rec" 2>/dev/null)" || return 1; files+=("$rec"); }
    zb_stage_routed_v other files "$art" build "change finding" "${_BUILD_PX:-BU}" owed || other=""
    (( ${#files[@]} )) || files=("$rec")
    # ADR-068 §6: each finding raised for build with no current answer is owed one.
    _bvm="$(zb_rec_message engine build "$own${other:+ $other}" "$owed" "${files[@]}" 2>/dev/null)" || return 1
}

# _build_hold <ops> — build's rules on its reply (the take's hook). A change
# record names a design step (step:), one record a step; one done quotes a line
# (<file> | <line>) or says "not needed: <why>". A finding of build's is about a
# design step, for design. Reads _BUILD_RECF and _BUILD_STEP_IDS (" <ids> ").
_build_hold() {
    local out _rf="$_BUILD_RECF"
    [[ -s "$_rf" ]] || _rf=/dev/null
    out="$(jq -r --arg steps "${_BUILD_STEP_IDS:- }" --slurpfile f "$_rf" "$_ZB_REC_HOLD_JQ"'
        ([($f[0] // {}).records[]? | select(.kind == "change") | {key: (.fields.step // ""), value: .id}] | from_entries) as $have
        | ([($f[0] // {}).records[]? | {key: .id, value: .}] | from_entries) as $by
        | ([.[] | select(.op == "field" and .field == "quote") | {key: .id, value: .value}] | from_entries) as $qf
        | def isstep($s): ($steps | contains(" \($s) "));
          def untraced($s): (($by[$s].fields.check // "") == "build-check") and ($by[$s].text // "" | contains(" traces to no design step"));
          def doneok($t; $q): ($q // "") != "" or ($t | test("^\\s*not needed\\s*:"; "i"));
        reduce .[] as $o ({ops: [], hard: [], seen: {}};
          if $o.op == "new" and $o.kind == "change" then
            ($o.fields.step // "") as $s
            | if (isstep($s) | not) then .hard += ["line \($o.line): \($o.code) names no design step: step: <one of the steps shown>"]
              elif $have[$s] != null then .hard += ["line \($o.line): step \($s) has your change record \($have[$s]): change it by its id"]
              elif .seen[$s] then .hard += ["line \($o.line): step \($s) has two change records in this reply: one a step"]
              elif ($o.to // $o.state) == "done" and (doneok($o.text; $o.fields.quote) | not) then .hard += ["line \($o.line): \($o.code) is done: quote the line that does it, quote: <file> | <line>, or say not needed: <why>"]
              else .seen[$s] = true | .ops += [$o | .fields.type = "step-work"] end
          elif ($o.op == "move" or $o.op == "note") and ($by[$o.id].kind // "") == "change"
               and (($o.to // $by[$o.id].state) == "done")
               and (doneok($o.note.text // ""; $qf[$o.id] // $by[$o.id].fields.quote) | not) then
            .hard += ["line \($o.line): \($o.id) is done: quote the line that does it, quote: <file> | <line>, or say not needed: <why>"]
          elif $o.op == "new" and $o.kind == "finding" then
            if ((($o.fields.about // []) | length) == 0) or (($o.fields.about // []) | all(isstep(.) or untraced(.)) | not) then
              .hard += ["line \($o.line): \($o.code): a finding of yours is about a design step, or a file of yours that traces to no step, for design: about: <the step id, or that finding'"'"'s id>, kinds: design-part"]
            else .ops += [$o | .fields = (.fields + {type: "handed", kinds: ["design-part"]})] end
          else .ops += [$o] end) | holdout([])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    return 0
}

# _build_ask <prompt> — the take's ask. Its first ask is the call that already
# ran (its reply file, or its last answer); a re-ask runs the call again with the
# re-ask prompt, then reads the reply file.
# (The take asks in a subshell: the first ask is told apart by its prompt.)
_build_ask() {
    local _r="" _c=0
    if [[ "$1" != "${_BUILD_FIRST_PROMPT:-}" ]]; then
        printf '%s\n' "$1" > "$_BUILD_PROMPT_FILE"
        route_to_model_loop "${_BUILD_TIER:-T2}" "$_BUILD_PROMPT_FILE" "$_BUILD_REPO" >/dev/null 2>&1 || _c=$?
        (( _c == 0 || _c == 1 )) || return "$_c"
    fi
    [[ -s "$_BUILD_REPLY_FILE" ]] && { IFS= read -r -d '' _r < "$_BUILD_REPLY_FILE" || true; }
    # Its reply is the file it writes: one left empty is no answer — the
    # call's last words are prose, never records.
    [[ -n "${_r//[[:space:]]/}" ]] || _r="LOOP_COMPLETE"
    # Answers to findings of stages that keep no records yet go to build's result (#2679).
    zb_stage_judge_answers_take "$_r" "${_BUILD_JUDGE_IDS:-}" "$_BUILD_JUDGE_FILE"
}

# _build_take <repo> <art> <prompt_file> <tier> — build's reply, held to its
# rules and written to build-records.json. rc 0; rc 1 with _BUILD_TAKE_FAIL its
# outcome (unusable, broken, or the failed call's) and _BUILD_TAKE_WHY.
_build_take() {
    local repo="$1" art="${2%/}" msg rc=0
    _BUILD_TAKE_FAIL="" _BUILD_TAKE_WHY=""
    _build_msg_v msg "$art" || { _BUILD_TAKE_FAIL=broken; _BUILD_TAKE_WHY="build could not read its records file $art/build-records.json: move it aside if it is not one"; return 1; }
    local -x _BUILD_RECF="$art/build-records.json" _BUILD_PROMPT_FILE="$3" _BUILD_TIER="$4" _BUILD_REPO="$repo" _BUILD_JUDGE_IDS="" _BUILD_JUDGE_FILE="$art/build-judge-answers.txt"
    zb_stage_judge_ids_v _BUILD_JUDGE_IDS "$art"
    : > "$_BUILD_JUDGE_FILE" 2>/dev/null || true
    # Read in place, as $( cat ) would give it: no cat (ADR-065).
    local _BUILD_FIRST_PROMPT=""; IFS= read -r -d '' _BUILD_FIRST_PROMPT < "$3" || true
    while [[ "$_BUILD_FIRST_PROMPT" == *$'\n' ]]; do _BUILD_FIRST_PROMPT="${_BUILD_FIRST_PROMPT%$'\n'}"; done
    zb_rec_reply_take "$art/build-records.json" "$msg" "{\"by\":\"build\",\"prefix\":\"${_BUILD_PX:-BU}\",\"creates\":[\"change\",\"finding\"],\"edits\":true}" \
        _build_ask "$_BUILD_FIRST_PROMPT" _build_hold > /dev/null 2>&1 || rc=$?
    case "$rc" in
        0) return 0 ;;
        2) _BUILD_TAKE_FAIL=unusable; _BUILD_TAKE_WHY="${_ZB_REC_TAKE_WHY#unusable: }" ;;
        4) local _rv _rr; _router_rc_classify "$_ZB_REC_TAKE_ASK_RC" _rv _rr 2>/dev/null || true
           _BUILD_TAKE_FAIL="$(router_reason_disposition "${_rr:-router_rc_nonzero}" 2>/dev/null)"; [[ -n "$_BUILD_TAKE_FAIL" ]] || _BUILD_TAKE_FAIL=unavailable ;;
        *) _BUILD_TAKE_FAIL=broken; _BUILD_TAKE_WHY="$_ZB_REC_TAKE_WHY" ;;
    esac
    return 1
}
