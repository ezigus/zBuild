#!/usr/bin/env bash
# plugins/agent/intake/lib/reply.sh — intake's two calls, each answered in the
# one record reply form through the one take every stage uses (#2678 R1,
# ADR-067 §5, ADR-069 §2; decided with the user 2026-12-06).
#
# Each call is shown the issue's parts, labelled by the record and part that
# hold them, and intake's own open records drawn by the shared renderer. Its
# reply is read by the shared parser and written by zb_rec_reply_take; intake's
# rules are its hook (_ireq_hold), the same for both calls:
#   - a new requirement names parts the issue has (source); not the issue's
#     own words, a limit as any other, is asked again once, then kept and
#     noted; one that names one of the issue's own items (R1) is no
#     requirement: intake raises a finding for the issue's author instead
#     (names-item, fix: requirement), and the run stops (ADR-068 §6);
#   - a question is a finding with the issue's words quoted (quote:) and the
#     reading it took (ASSUMED:); intake fills its type, fix and about; one
#     in the wrong form is asked again once, then left out and noted;
#   - a requirement is removed with its why; a limit only once the issue no
#     longer states its words; only intake's edit check moves one to rejudge;
#     new words for one start it over (moved to rejudge and back to open);
#   - the writing call owes each requirement in rejudge a move, to open (its
#     words) or to removed;
#   - the check (intake's validator) never changes the list (audit E, F15): it
#     raises a finding about it (missing, misread, not-asked; fix:
#     requirement), states holds, or closes a question (answered: the issue's
#     words, or not needed:); the writing call answers each of its findings;
#   - an item whose quote is not the issue's words is left out with a note,
#     the rest kept (audit E, F14: the one rule).
#
# Sourced library (by requirements.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_REPLY_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_REPLY_LOADED=1
# The repository check's finding types (repo-check.sh), answered as the check's are.
_IRC_TYPES='"already-true", "contradicts-adr", "gone"'
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"
# shellcheck source=../../../../scripts/lib/record-takes.sh
declare -F zb_rec_call_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-takes.sh"
declare -F zb_check_call_fail_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/check-hold.sh"
# The issue-text kind is hydrate's: its reader (audit D2/D3).
# shellcheck source=../../../../scripts/lib/stage-readers.sh
declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"
declare -p ZB_ISSUE_TEXT_JQ >/dev/null 2>&1 || zb_reader_load issue-text
# shellcheck source=../../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"

# _ireq_view_v <msg-var> <view-var> <file> <owes-var> — what a call is shown of
# intake's own records: the message carrying its open requirements (and those
# to judge again) and its open questions, named by id (Records draws
# them, and lists the removed ones apart, ADR-067 §2). <owes-var>: the ids in
# rejudge, and for the writing call [5] its checks' open findings (F15). rc 1
# when intake cannot read its own records.
_ireq_view_v() {
    local -n _ivm="$1" _ivv="$2" _ivo="$4"; local _o _carry
    _ivm=""; _ivv=""; _ivo=""
    _o="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg call "${5:-}" "$ZB_REC_JQ"'[.answers[]? | select(.state == "holds" and (.text | startswith("the repository: ") | not))] as $ans
        | [.records[]? | select((.kind == "requirement" and (.state == "open" or .state == "rejudge"))
                    or (rec_isfinding and rec_live))] as $c
        # A requirement its check'"'"'s live finding is about has its status (#2800).
        | ([$c[] | select(rec_isfinding and ((.fields.type // "") | IN("missing", "misread", "not-asked"))) | .fields.about | strings | splits(" +")]) as $fa
        | [($c | map(.id) | join(" ")),
           # F15: the check owes a status on each open requirement it has not
           # said holds on since its latest move (the holds of the repository check
           # are its own).
           ([$c[] | select(.state == "rejudge" or ($call == "write" and rec_isfinding and ((.fields.type // "") | IN("missing", "misread", "not-asked", '"$_IRC_TYPES"')))
               or ($call == "check" and .kind == "requirement" and .state == "open" and (.id as $i | $fa | index([$i]) | not)
                   and (. as $r | any($ans[]; .id == $r.id and .after == ($r | rec_lastmove)) | not))) | .id] | join(" ")),
           # Its findings kept unchecked (ADR-068 §6): the check judges them, by the rules every check holds.
           (if $call == "check" then [$c[] | select(rec_isfinding and ((.fields.type // "") | IN("missing", "misread", "not-asked")) and (.fields.unchecked // "") != "") | .id] | join(" ") else "" end)]
        | join("\u001f")' "$3" 2>/dev/null)" || return 1
    IFS=$'\x1f' read -r -d '' _carry _ivo _IREQ_UNC <<< "$_o" || true
    _IREQ_UNC="${_IREQ_UNC%$'\n'}"; _ivo+="${_IREQ_UNC:+ $_IREQ_UNC}"
    _ivm="$(zb_rec_message engine intake "$_carry" "$_ivo" "$3" 2>/dev/null)" || return 1
    # Drawn under Records (ADR-067 §2): whether there are any.
    _ivv="$_carry"
    return 0
}

# _ireq_tier_v <var> — intake's tier, from its manifest (T1 when none).
_ireq_tier_v() {
    local -n _itv="$1"; _itv=T1
    declare -F resolve_tier >/dev/null 2>&1 \
        && _itv="$(resolve_tier intake "$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)" 2>/dev/null || printf 'T1')"
    return 0
}

# _ireq_take <write|check> <file> <issue> — the call, its reply held to
# intake's rules and written. rc 1 with _INTAKE_REQ_OUTCOME set when the call
# fails, its reply cannot be used, or the write is refused (broken, in the
# library's words).
_ireq_take() {
    local call="$1" file="$2" issue="$3" msg view owes prompt own rc=0 st cf=""
    st="{\"by\":\"intake\",\"prefix\":\"${_IREQ_PX:-RQ}\",\"creates\":[\"requirement\",\"finding\"]"
    # The check is intake's validator: it closes intake's questions (ADR-077 step 8).
    [[ "$call" == check ]] && { st+=',"closes":true'; cf=--check; }
    st+='}'
    _ireq_view_v msg view "$file" owes "$call" || { _INTAKE_REQ_OUTCOME=broken; _INTAKE_REQ_WHY="its own records could not be read"; return 1; }
    if [[ "$call" == write ]]; then own="$(_ireq_write_own)"; else own="$(_ireq_check_own "$owes")"; fi
    # Set before the prompt: Records shows the call the types it writes (ADR-067 §5).
    local -x ZBUILD_ROUTE_CALL=main
    [[ "$call" == check ]] && ZBUILD_ROUTE_CALL=check
    if [[ -n "${_IREQ_UNC:-}" ]]; then
        local _ZB_CHK_FORM _r; zb_quote_form_v _ZB_CHK_FORM intake finding.misread; zb_check_rules_text_v _r
        own+=$'\n\n'"YOUR FINDINGS MARKED UNCHECKED, under Records:"$'\n'"$_r"
    fi
    # The issue's text and its records are under Records, each part numbered;
    # the call answers what its message owes (ADR-067 §2).
    prompt="$(stage_prompt_compose_text --fresh ${cf:+"$cf"} --answers "$owes" "$own" \
        "THE ISSUE and the requirements taken from it: their records under Records${view:+, yours among them}." "$(_ireq_limits)")" \
        || { _INTAKE_REQ_OUTCOME=misconfigured; return 1; }
    _IREQ_FILE="$file" _IREQ_ISSUE="$issue" _IREQ_NI=""; zb_quote_where issue="$issue"
    _ireq_issue_labels_v _IREQ_LABELS "$issue"
    local _itier=""; _ireq_tier_v _itier
    _ZB_CHK_REC="$file" _ZB_CHK_OPEN="${_IREQ_UNC:-}" _ZB_CHK_STAGE_HOLD=_ireq_hold _ZB_CHK_KNOCKED=0
    zb_rec_call_take "$file" "$msg" "$st" zb_check_split_hold "$prompt" "$_itier" > /dev/null 2> "${_IREQ_ERR:-/dev/null}" || rc=$?
    local _n
    # A requirement not in the issue's words is kept; a question in the wrong
    # form is left out.
    while IFS= read -r _n; do
        [[ -n "$_n" ]] || continue
        if [[ "$_n" == *" — left out" || "$_n" == *" — kept, marked unchecked" ]]; then _INTAKE_REQ_NOTES+="$_n"$'\n'
        elif [[ "$_n" == *" is a question"* || "$_n" == *" has no quote:"* ]]; then _INTAKE_REQ_NOTES+="${_n%% — copy*} — left out"$'\n'
        # A line the reader could not use: its record is left out (#2887).
        elif [[ "$_n" =~ ^line\ [0-9]+:\  ]]; then _INTAKE_REQ_NOTES+="$_n — left out"$'\n'
        else _INTAKE_REQ_NOTES+="${_n%% — copy*} — kept as the model wrote it"$'\n'; fi
    done <<< "$_ZB_REC_TAKE_NOTES"
    case "$rc" in
        0)  [[ "$call" == check ]] || return 0
            # A finding of the check's left out for its form is not judged (F14, F15).
            local _nj="${_ZB_REC_HOLD_X[5]:-}"
            if [[ -n "${_nj# }" ]]; then
                _INTAKE_REQ_OUTCOME=unusable; _INTAKE_REQ_WHY="not judged: ${_nj# } — ${_ZB_REC_TAKE_NOTES//$'\n'/; }"
                return 1
            fi
            _ireq_check_close "$file" || { _ireq_broken 1 "$file" "the check's findings could not be closed"; return 1; }
            # One kept unchecked its check overturned leaves its requirement unjudged: the next check judges it.
            [[ -z "${_IREQ_UNC:-}" || "${_ZB_CHK_KNOCKED:-0}" == 0 ]] && return 0
            _INTAKE_REQ_OUTCOME=unusable; _INTAKE_REQ_WHY="not judged: a finding kept unchecked did not stand, so its requirement is judged again"
            return 1
            ;;
        # One mapping for every stage's check call (ADR-068 §6).
        4|2) zb_check_call_fail_v _INTAKE_REQ_OUTCOME "$rc"; _INTAKE_REQ_WHY="$_ZB_REC_TAKE_WHY" ;;
        *)  zb_check_call_fail_v _INTAKE_REQ_OUTCOME "$rc"; _ireq_broken "$_ZB_REC_LIB_RC" "$file" "$_ZB_REC_TAKE_WHY" ;;
    esac
    return 1
}

# _ireq_hold <ops> — intake's rules on a reply's changes (the take's hook): the
# changes to write in _ZB_REC_HOLD_OPS, hard and soft problems one a line.
# Reads ZBUILD_ROUTE_CALL (check, or the writing call), _IREQ_FILE,
# _IREQ_TEXTS (the issue's texts, hydrate's records), _IREQ_ISSUE and
# _IREQ_LABELS. rc 2 when intake's own records cannot be read.
_ireq_hold() {
    local out code text q l
    # One jq (ADR-065): its ops and problems, then its questions (JSON) and, a
    # line each, each limit's words, each requirement's words and each check
    # finding's quote. The take has checked every quote (ADR-077 §9).
    local _qq="" _qm="" _ic=write; zb_quote_form_v _qq intake finding.question; zb_quote_form_v _qm intake finding.missing
    [[ "${ZBUILD_ROUTE_CALL:-main}" == check ]] && _ic=check
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --slurpfile f "${_IREQ_FILE:-/dev/null}" --slurpfile tf "${_IREQ_TEXTS:-/dev/null}" --arg call "$_ic" --arg qq "$_qq" --arg labels "${_IREQ_LABELS:-}" --arg px "${_IREQ_PX:-RQ}" "$ZB_REC_JQ $ZB_ISSUE_TEXT_JQ $_ZB_REC_HOLD_JQ"'
        [$f[0].records[]? | objects] as $recs
        | ($recs | map({key: .id, value: .}) | from_entries) as $by
        | ([$tf[0].records[]? | objects | select(it_current)]) as $tx
        | ([$tx[] | . as $t | range(0; $t.fields.parts | length) | "\($t.id):\(. + 1)"]) as $refs
        | ($labels | split(" ") | map(select(. != ""))) as $labs
        | def named($t): [$labs[] as $v | select($t | test("(^|[^A-Za-z0-9])" + $v + "([^A-Za-z0-9]|$)")) | $v];
          def words($r): ($r | rec_words);
          def named_add($l; $c; $t): (named($t) | join(", ")) as $n | if $n == "" then . else .named += ["\($l)\u001f\($c)\u001f\($n)\u001f\($t | gsub("[\n\u001f]"; " "))"] end;
          def ctype: (.fields.type // "") | IN("missing", "misread", "not-asked");
          # The repository check'"'"'s findings are answered as the check'"'"'s are (ADR-068 §4).
          def answerable: ctype or ((.fields.type // "") | IN('"$_IRC_TYPES"'));
        ([$recs[] | select(rec_isfinding and ctype)]) as $mine
        | "the check never changes the list: say what is wrong as a finding of type missing, misread or not-asked" as $never
        | reduce .[] as $o ({ops: [], hard: [], words: [], qs: [], qsoft: [], cq: [], claims: [], named: []};
          ($by[$o.id // ""] // null) as $r
          # F15: the writing call answers its check'"'"'s findings; the check may
          # state holds on a requirement. Each is the take'"'"'s answer op.
          | if $o.op == "answer" and $r != null and ($r | rec_isfinding) and ($r | answerable) and $call == "write" then .ops += [$o]
            # Its holds never read as the repository check'"'"'s (their mark, audit E).
            elif $o.op == "answer" and $r != null and $r.kind == "requirement" and $call == "check" and $o.state == "holds" then .ops += [$o | .text |= ((. // "") | sub("^\\s*the repository:\\s*"; ""; "i"))]
            elif $call == "check" and ($o.op == "new" and $o.kind == "requirement" or ($o.op | IN("field", "reword")) or ($o.op == "move" and ($r.kind // "") == "requirement")) then
              .hard += ["line \($o.line): \($o.code // $o.id): \($never)"]
            elif $call == "check" and $o.op == "new" and ($o | rec_isfinding) and ($o | ctype) then
              ($o.fields.type) as $t | ($o.fields.quote // "") as $q | ($o | f_about[0] // "") as $ab
              | if $t != "missing" and (($by[$ab].kind // "") != "requirement" or (($by[$ab].state // "") | IN("open", "rejudge") | not)) then
                  .hard += ["line \($o.line): \($o.code) is \($t) and about \($ab | if . == "" then "nothing" else . end): a finding of type misread or not-asked is about one requirement in the list: about: <its id>"]
                elif $t == "missing" and $ab != "" then .hard += ["line \($o.line): \($o.code) is missing and about \($ab): what the list misses is about no requirement: no about: line"]
                else ($o | .fields += {type: $t, fix: "requirement", about: (if $t == "missing" then (($tx | it_about($q)) // ($tx[0].id // "")) else $ab end)}) as $n
                  | .claims += [$n | f_claim]
                  | .ops += [$n | rec_raise($mine) | . + {line: $o.line}]
                  | .cq += [{line: $o.line, code: $o.code, t: $t, q: $q, u: ($o.fields.unchecked // "")}] end
            # A type its call does not write never reaches here: the take refuses it (ADR-067 §5).
            elif $o.op == "new" and $o.kind == "requirement" then
              ($o.fields.source // []) as $src
              | if ($src | length) == 0 then .hard += ["line \($o.line): \($o.code) does not say which part of the issue it came from: source: <each part it came from, as labelled, comma separated>"]
                elif any($src[]; . as $s | $refs | index($s) | not) then .hard += ["line \($o.line): \($o.code) names \([$src[] | select(. as $s | $refs | index($s) | not)] | join(", ")), which the issue does not have: a source names only parts the issue has"]
                # One naming an item label is judged in the shell: the issue'"'"'s own sentence stops the run (ADR-068 §6).
                else .ops += [$o] | .words += [{code: $o.code, text: $o.text}] | named_add($o.line; $o.code; $o.text) end
            # A question in the wrong form is left out, and asked again once
            # (soft): a bad question never stops intake (#2571).
            elif $o.op == "new" and ($o | rec_isfinding) then
              if ($o.fields.quote // "") == "" then .qsoft += ["line \($o.line): \($o.code) is a question: \($qq)"]
              elif ($o.text | test("ASSUMED:"; "i") | not) then .qsoft += ["line \($o.line): \($o.code) is a question and has no ASSUMED: <the readings you see>; ASSUMED: <the reading you act on>"]
              else ($tx | it_about($o.fields.quote)) as $ab
                # A question is about the issue text it quotes (audit D5/F22, A2: one, never none).
                | if $ab == null then .qsoft += ["line \($o.line): \($o.code) is a question, and there is no issue text for it to be about: leave it out"]
                  else .qs += [$o | .fields = (.fields + {type: "question", fix: "issue-text", about: $ab})] end end
            elif $o.op == "move" and $r != null and $r.kind == "requirement" and $o.to == "removed" then
              if $call == "check" and $r.fields.limit == true then .hard += ["line \($o.line): \($o.id) is a limit — something the change must not do — and the check never removes one"]
              else .ops += [$o | .note = {why: ($o.note.text // "")}]
                | if $r.fields.limit == true then .limits += [{id: $o.id, text: words($r)}] else . end end
            elif $o.op == "move" and $r != null and $r.kind == "requirement" and $o.to == "rejudge" then
              .hard += ["line \($o.line): \($o.id): only your stage'"'"'s code moves a requirement to rejudge, when the issue'"'"'s words for it change"]
            elif $call == "write" and $o.op == "move" and $r != null and $r.kind == "requirement" and $o.to == "open" then .ops += [$o]
            # New words for a held requirement: a change, which starts it over
            # (ADR-077; audit A2: a rewording is a change of its own); the
            # same words change nothing.
            elif $call == "write" and $o.op == "reword" and $r != null and $r.kind == "requirement" then .ops += [$o]
              | ($o.note.text // "") as $t | if (named($t) | length) > 0 then .words += [{code: $o.id, text: $t}] | named_add($o.line; $o.id; $t) else . end
            # Either call closes a finding of its own (ADR-077 §5: one rule), in the one form.
            elif $o.op == "move" and $r != null and ($r | rec_isfinding) and $o.to == rec_closeto then
              if (($o.note.text // "") | test("^\\s*(answered|not needed)\\s*:"; "i") | not) then
                  .hard += ["line \($o.line): \($o.id) is closed saying answered: <how the issue answers it>, or not needed: <why>"]
                else .ops += [$o] end
            elif $o.op == "field" and $r != null then .ops += [$o]
            elif $call == "write" then .hard += ["line \($o.line): nothing else: the writing call makes requirements, limits and questions, moves a requirement to open or removed, rewords one, answers a finding of its checks (missing, misread, not-asked, already-true, contradicts-adr, gone) by its id, or closes a finding of its own"]
            else .hard += ["line \($o.line): the check raises a finding about the list, states holds on a requirement, or closes a question; nothing else"] end)
        | def one: tostring | gsub("[\n\u001f]"; " ");
        .soft = .qsoft
        | holdout([(.qs | tojson),
            ([(.limits // [])[] | "\(.id)\u001f\(.text | one)"] | join("\n")),
            ([.words[] | "\(.code)\u001f\(.text | one)"] | join("\n")),
            ([.cq[] | "\(.line)\u001f\(.code)\u001f\(.t)\u001f\(.u | one)\u001f\(.q | one)"] | join("\n")),
            ({claims, open: ([$mine[] | select(rec_live)] | length)} | tojson), "", (.named | join("\n"))])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    local _qs="${_ZB_REC_HOLD_X[0]:-[]}"
    # The questions join the ops, in the shell.
    if [[ "$_qs" == "[]" ]]; then :
    elif [[ "$_ZB_REC_HOLD_OPS" == "[]" ]]; then _ZB_REC_HOLD_OPS="$_qs"; else _ZB_REC_HOLD_OPS="${_ZB_REC_HOLD_OPS%]},${_qs#[}"; fi
    # A limit is removed only once the issue no longer states its words (#1608).
    while IFS=$'\x1f' read -r code text; do
        [[ -n "$code" ]] || continue
        [[ -n "$_IREQ_NI" ]] || _ireq_issue_norm_v _IREQ_NI "$_IREQ_ISSUE"
        _ireq_in_norm "$text" "$_IREQ_NI" \
            && _ZB_REC_HOLD_HARD+="${_ZB_REC_HOLD_HARD:+$'\n'}$code is a limit, and the issue still states it (\"${text:0:80}\"): a limit is removed only once the issue no longer states it"
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    # A requirement is the issue's own words: asked again once, then kept (#2569).
    while IFS=$'\x1f' read -r code text; do
        [[ -n "$code" ]] || continue
        [[ -n "$_IREQ_NI" ]] || _ireq_issue_norm_v _IREQ_NI "$_IREQ_ISSUE"
        _ireq_in_norm "$text" "$_IREQ_NI" \
            || _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$code is not in the issue's words: \"${text:0:100}\" — copy the requirement from the issue as it is written, whole sentences, never a paraphrase or a part of a sentence"
    done <<< "${_ZB_REC_HOLD_X[2]:-}"
    # The check's findings quote the issue's words (F14: one with none is left
    # out, with a note; not-asked needs no quote). One kept unchecked (its quote
    # not found, ADR-077 §9) is kept, and not judged.
    local left="" u
    while IFS=$'\x1f' read -r l code text u q; do
        [[ -n "$code" ]] || continue
        [[ -n "$u" ]] && { left+="${left:+ }$code"; continue; }
        [[ -z "$q" && "$text" != not-asked ]] || continue
        zb_rec_hold_leave "$l" "$code has no quote: $_qm"; left+="${left:+ }$code"
    done <<< "${_ZB_REC_HOLD_X[3]:-}"
    zb_rec_hold_leave_apply
    # F14, F15: a finding of the check's left out or kept unchecked is not
    # judged: the try cannot pass, and closes nothing (kept with the reply, [5]).
    _ZB_REC_HOLD_X[5]="$left"
    _ireq_named_hold || return 2
    return 0
}

# _ireq_named_hold — a requirement, new or reworded, that is the issue's own
# sentence naming another item by its label (_ZB_REC_HOLD_X[6], from the hold's
# jq) is no requirement: a finding for the issue's author takes its place, and
# the run stops whatever else the reply got wrong, so nothing is asked again
# (ADR-068 §6). Words the issue never wrote stay a requirement not in its words.
# The reasons ([6], and _IREQ_NAMED_WHY for every reply of the run) and the
# findings (_IREQ_NAMED_OPS) are kept should a later reply leave them out. One
# jq, only when such a sentence is read.
_ireq_named_hold() {
    local l code labs text lines="" w; local -a args=()
    while IFS=$'\x1f' read -r l code labs text; do
        [[ -n "$code" ]] || continue
        [[ -n "$_IREQ_NI" ]] || _ireq_issue_norm_v _IREQ_NI "$_IREQ_ISSUE"
        _ireq_in_norm "$text" "$_IREQ_NI" || continue
        w="the issue's sentence \"$text\" names another item by its label ($labs): reword it to say what it means"
        lines+=" $l"; args+=("$l" "$text" "$w")
        [[ $'\n'"${_IREQ_NAMED_WHY:-}"$'\n' == *$'\n'"$w"$'\n'* ]] || _IREQ_NAMED_WHY+="${_IREQ_NAMED_WHY:+$'\n'}$w"
    done <<< "${_ZB_REC_HOLD_X[6]:-}"
    _ZB_REC_HOLD_X[6]=""
    [[ -n "$lines" ]] || return 0
    local out
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -c --slurpfile f "$_IREQ_FILE" --slurpfile tf "${_IREQ_TEXTS:-/dev/null}" --arg ls "$lines " --arg px "${_IREQ_PX:-RQ}" \
        "$ZB_REC_JQ $ZB_ISSUE_TEXT_JQ"'
        ([$f[0].records[]? | objects | select(rec_isfinding)]) as $mine | ([$tf[0].records[]? | objects | select(it_current)]) as $tx
        | ([$ARGS.positional | range(0; length; 3) as $i | {key: .[$i], value: {t: .[$i + 1], w: .[$i + 2]}}] | from_entries) as $n
        | ([.[] | (.line | tostring) as $l | select($ls | contains(" \($l) ") | not)]) as $keep
        | ([.[] | (.line | tostring) as $l | select($ls | contains(" \($l) ")) | $n[$l] as $x
            | {op: "new", kind: rec_findkind, code: "\($px)NAME", text: $x.w,
               fields: {type: "names-item", fix: "requirement", quote: $x.t, about: (($tx | it_about($x.t)) // ($tx[0].id // ""))}}
            | rec_raise($mine) | . + {line: ($l | tonumber)}]) as $new
        | ($keep + $new), $new' --args "${args[@]}" <<< "$_ZB_REC_HOLD_OPS" 2>/dev/null)" || return 1
    _ZB_REC_HOLD_OPS="${out%%$'\n'*}"; _IREQ_NAMED_OPS="${out#*$'\n'}"
    _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT="" _ZB_REC_HOLD_STALE=""
    _ZB_REC_HOLD_X[6]="$_IREQ_NAMED_WHY"
}

# _ireq_named_write <file> — the findings a labelled sentence raised this run
# (_IREQ_NAMED_OPS), written when the reply the take kept left them out.
_ireq_named_write() {
    [[ -n "${_IREQ_NAMED_OPS:-}" && "$_IREQ_NAMED_OPS" != "[]" ]] || return 0
    local ops
    ops="$(jq -c --slurpfile f "$1" '[$f[0].records[]? | select(.fields.type == "names-item" and .state == "open") | .fields.quote] as $have
        | [.[] | select(.fields.quote as $q | $have | index($q) | not)]' <<< "$_IREQ_NAMED_OPS" 2>/dev/null)" || return 1
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$1" intake "$ops" > /dev/null 2>&1
}

# _ireq_issue_labels_v <var> <issue> — the issue's own names for its items: a
# line that starts, after any bullet, number or heading mark and any bold, with
# 1 to 3 capital letters and a number, then a stop ("- **R1.** …", "R2: …").
# Space separated; empty when it names none.
_ireq_issue_labels_v() {
    local -n _iil="$1"; local _l re='^[[:space:]]*(#+[[:space:]]+|[-*+][[:space:]]+|[0-9]+[.)][[:space:]]+)?(\*\*|__)?([A-Z]{1,3}[0-9]{1,3})(\*\*|__)?([.:)]|[[:space:]]+[—–-][[:space:]])'
    _iil=" "
    while IFS= read -r _l; do
        [[ "$_l" =~ $re && "$_iil" != *" ${BASH_REMATCH[3]} "* ]] && _iil+="${BASH_REMATCH[3]} "
    done <<< "$2"
    [[ "$_iil" == " " ]] && _iil=""
    return 0
}

# _ireq_labels_close <file> <issue> — each open names-item finding whose
# sentence the issue no longer holds is closed; no process when it has none.
_ireq_labels_close() {
    local c="" ops="" _ni="" id st to q
    [[ -s "$1" ]] && { IFS= read -r -d '' c < "$1" || true; }
    [[ "$c" == *'"names-item"'* ]] || return 0
    _ireq_issue_norm_v _ni "$2"
    while IFS=$'\x1f' read -r id st to q; do
        [[ -n "$id" ]] && ! _ireq_in_norm "$q" "$_ni" || continue
        ops+="${ops:+,}{\"op\":\"move\",\"id\":\"$id\",\"to\":\"$to\",\"at\":\"$st\",\"note\":{\"text\":\"the issue no longer says it\"}}"
    done < <(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'.records[]? | select(rec_isfinding and rec_live and .fields.type == "names-item")
        | "\(.id)\u001f\(.state)\u001f\(rec_closeto)\u001f\(rec_quote | gsub("[\n\u001f]"; " "))"' "$1" 2>/dev/null)
    [[ -z "$ops" ]] || zb_rec_apply "$1" intake "[$ops]" > /dev/null
}

# _ireq_check_close <file> — after the check's take (audit E, F15): each open
# finding of the check's that it did not raise again is closed — it no longer
# finds it — and _IREQ_OPEN holds the ids of those it raised, still open. No
# jq when it raised none and none was open (ADR-065).
_ireq_check_close() {
    local said="${_ZB_REC_HOLD_X[4]:-}" ops
    _IREQ_OPEN=""
    [[ -n "$said" && "$said" != '{"claims":[],"open":0}' || -n "${_IREQ_UNC:-}" ]] || return 0
    [[ -n "$said" ]] || said='{"claims":[]}'
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --argjson said "$said" --arg unc " ${_IREQ_UNC:-} " "$ZB_REC_JQ"'
        [.records[]? | select(rec_isfinding and rec_live and ((.fields.type // "") | IN("missing", "misread", "not-asked")))
            | .id as $i | {id, state, k: f_claim, u: ($unc | contains(" \($i) "))}]
        # One kept unchecked is moved only by the check, never closed so; still standing, it is open.
        | [([.[] | select((.u | not) and (.k as $k | $said.claims | index([$k]) | not)) | {op: "move", id, to: rec_closeto, at: .state}] | tojson),
           ([.[] | select(.u or (.k as $k | $said.claims | index([$k]) != null)) | .id] | join(" "))]
        | join("\u001e")' "$1" 2>/dev/null)" || return 1
    _IREQ_OPEN="${ops#*$'\x1e'}"; ops="${ops%%$'\x1e'*}"
    [[ "$ops" == "[]" ]] || zb_rec_apply "$1" intake "$ops" > /dev/null
}
