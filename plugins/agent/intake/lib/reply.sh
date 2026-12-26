#!/usr/bin/env bash
# plugins/agent/intake/lib/reply.sh — intake's two calls, each answered in the
# one record reply form through the one take every stage uses (#2678 R1,
# ADR-067 §5, ADR-069 §2; decided with the user 2026-12-06).
#
# Each call is shown the issue's parts, labelled by the record and part that
# hold them, and intake's own open records drawn by the shared renderer. Its
# reply is read by the shared parser and written by zb_rec_reply_take; intake's
# rules are its hook (_ireq_hold), the same for both calls:
#   - a new requirement names parts the issue has (source), a limit starts
#     "Do not" or "Never", none names one of the issue's own items (R1); not
#     the issue's own words is asked again once, then kept and noted;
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
# The issue-text kind is hydrate's: its reader (audit D2/D3).
# shellcheck source=../../../../scripts/lib/stage-readers.sh
declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"
declare -p ZB_ISSUE_TEXT_JQ >/dev/null 2>&1 || zb_reader_load issue-text
# shellcheck source=../../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"

# _ireq_shown_v <var> <texts_file> — the issue's current texts (hydrate's
# records, audit D2/D3), each part labelled by its record and part
# ([HYTEXT-2:3]), the title marked.
_ireq_shown_v() {
    local -n _isv="$1"
    _isv="$(jq -r "$ZB_ISSUE_TEXT_JQ"'[.records[]? | select(it_current)]
        | map(. as $t | "ISSUE BODY:", (range(0; $t.fields.parts | length) as $i
            | "[\($t.id):\($i + 1)] " + (if $t.fields.form == "body" and $i == 0 then "TITLE: " else "" end) + $t.fields.parts[$i]))
        | join("\n")' "$2" 2>/dev/null)" || _isv=""
}

# _ireq_view_v <msg-var> <view-var> <file> <owes-var> — what a call is shown of
# intake's own records: the message carrying its open requirements (and those
# to judge again) and its open questions, drawn by the shared renderer; the
# removed ones listed apart, never to be used again. <owes-var>: the ids in
# rejudge, and for the writing call [5] its checks' open findings (F15). rc 1
# when intake cannot read its own records.
_ireq_view_v() {
    local -n _ivm="$1" _ivv="$2" _ivo="$4"; local _o _carry _rm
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
           ([.records[]? | select(.kind == "requirement" and .state == "removed")
             | "- \(.id) — \(rec_words) (removed: \([.history[] | select(.state == "removed")] | last | .why // ""))"] | join("\n"))]
        | join("\u001f")' "$3" 2>/dev/null)" || return 1
    IFS=$'\x1f' read -r -d '' _carry _ivo _rm <<< "$_o" || true
    _rm="${_rm%$'\n'}"
    _ivm="$(zb_rec_message engine intake "$_carry" "$_ivo" "$3" 2>/dev/null)" || return 1
    if [[ -n "${_carry// }" ]]; then _ivv="$(zb_rec_render_prompt "$_ivm" "$3" 2>/dev/null)" || return 1; fi
    [[ -n "$_rm" ]] && _ivv+="${_ivv:+$'\n\n'}ALREADY REMOVED (not requirements; never use their ids again):"$'\n'"$_rm"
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
    local call="$1" file="$2" issue="$3" msg view owes shown prompt own rc=0 st
    st="{\"by\":\"intake\",\"prefix\":\"${_IREQ_PX:-RQ}\",\"creates\":[\"requirement\",\"finding\"]"
    # The check is intake's validator: it closes intake's questions (ADR-077 step 8).
    [[ "$call" == check ]] && st+=',"closes":true'
    st+='}'
    _ireq_view_v msg view "$file" owes "$call" || { _INTAKE_REQ_OUTCOME=broken; _INTAKE_REQ_WHY="intake could not read its own records ($file)"; return 1; }
    _ireq_shown_v shown "${_IREQ_TEXTS:-/dev/null}"
    if [[ "$call" == write ]]; then own="$(_ireq_write_own)"; else own="$(_ireq_check_own "$owes")"; fi
    prompt="$(stage_prompt_compose_text --fresh "$own" \
        "ISSUE (each part labelled by the record and part that hold it):"$'\n'"$shown"$'\n\n'"THE RECORDS:"$'\n'"${view:-(none yet)}" "$(_ireq_limits)")" \
        || { _INTAKE_REQ_OUTCOME=misconfigured; return 1; }
    _IREQ_CALL="$call" _IREQ_FILE="$file" _IREQ_ISSUE="$issue" _IREQ_NI=""
    _ireq_issue_labels_v _IREQ_LABELS "$issue"
    local -x ZBUILD_ROUTE_CALL=main
    [[ "$call" == check ]] && ZBUILD_ROUTE_CALL=check
    local _itier=""; _ireq_tier_v _itier
    zb_rec_call_take "$file" "$msg" "$st" _ireq_hold "$prompt" "$_itier" > /dev/null 2> "${_IREQ_ERR:-/dev/null}" || rc=$?
    local _n
    # A requirement not in the issue's words is kept; a question in the wrong
    # form is left out.
    while IFS= read -r _n; do
        [[ -n "$_n" ]] || continue
        if [[ "$_n" == *" quotes words that are not in the issue"* || "$_n" == *" is a question"* || "$_n" == *" has no quote:"* ]]; then _INTAKE_REQ_NOTES+="${_n%% — copy*} — left out"$'\n'
        elif [[ "$_n" == *" is answered with words that are not in the issue"* ]]; then _INTAKE_REQ_NOTES+="${_n%% — quote*} — the close is left out; the question stays open"$'\n'
        else _INTAKE_REQ_NOTES+="${_n%% — copy*} — kept as the model wrote it"$'\n'; fi
    done <<< "$_ZB_REC_TAKE_NOTES"
    case "$rc" in
        0)  [[ "$call" == check ]] || return 0
            if [[ -n "${_ZB_REC_HOLD_X[7]:-}" ]]; then
                _INTAKE_REQ_OUTCOME=unusable; _INTAKE_REQ_WHY="not judged: ${_ZB_REC_HOLD_X[7]} — ${_ZB_REC_TAKE_NOTES//$'\n'/; }"
                return 1
            fi
            _ireq_check_close "$file" && return 0
            _ireq_broken 1 "$file" "the check's findings could not be closed" ;;
        4)  local _rv _rr
            _router_rc_classify "$_ZB_REC_TAKE_ASK_RC" _rv _rr 2>/dev/null || true
            _INTAKE_REQ_OUTCOME="$(router_reason_disposition "${_rr:-}" 2>/dev/null || true)"
            [[ -n "$_INTAKE_REQ_OUTCOME" ]] || _INTAKE_REQ_OUTCOME=unavailable ;;
        2)  _INTAKE_REQ_OUTCOME=unusable; _INTAKE_REQ_WHY="$_ZB_REC_TAKE_WHY" ;;
        *)  _ireq_broken "$_ZB_REC_LIB_RC" "$file" "$_ZB_REC_TAKE_WHY" ;;
    esac
    return 1
}

# _ireq_hold <ops> — intake's rules on a reply's changes (the take's hook): the
# changes to write in _ZB_REC_HOLD_OPS, hard and soft problems one a line.
# Reads _IREQ_CALL, _IREQ_FILE, _IREQ_TEXTS (the issue's texts, hydrate's
# records), _IREQ_ISSUE and _IREQ_LABELS. rc 2 when
# intake's own records cannot be read.
_ireq_hold() {
    local out code text q l _qi=0 _all=1 _qok=""
    # One jq (ADR-065): its ops and problems, then its questions (JSON) and, a
    # line each, each question's quote, each limit's words, each answer's quote
    # and each requirement's words.
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --slurpfile f "$_IREQ_FILE" --slurpfile tf "${_IREQ_TEXTS:-/dev/null}" --arg call "$_IREQ_CALL" --arg labels "${_IREQ_LABELS:-}" "$ZB_REC_JQ $ZB_ISSUE_TEXT_JQ $_ZB_REC_HOLD_JQ"'
        [$f[0].records[]? | objects] as $recs
        | ($recs | map({key: .id, value: .}) | from_entries) as $by
        | ([$tf[0].records[]? | objects | select(it_current)]) as $tx
        | ([$tx[] | . as $t | range(0; $t.fields.parts | length) | "\($t.id):\(. + 1)"]) as $refs
        | ($labels | split(" ") | map(select(. != ""))) as $labs
        | def named($t): [$labs[] as $v | select($t | test("(^|[^A-Za-z0-9])" + $v + "([^A-Za-z0-9]|$)")) | $v];
          def words($r): ($r | rec_words);
          def ctype: (.fields.type // "") | IN("missing", "misread", "not-asked");
          # The repository check'"'"'s findings are answered as the check'"'"'s are (ADR-068 §4).
          def answerable: ctype or ((.fields.type // "") | IN('"$_IRC_TYPES"'));
        ([$recs[] | select(rec_isfinding and ctype)]) as $mine
        | "the check never changes the list: say what is wrong as a finding of type missing, misread or not-asked" as $never
        | reduce .[] as $o ({ops: [], hard: [], words: [], qs: [], qsoft: [], answers: [], cq: [], claims: []};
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
                  | .cq += [{line: $o.line, code: $o.code, t: $t, q: $q}] end
            elif $call == "check" and $o.op == "new" and ($o | rec_isfinding) and (($o.fields.type // "question") | IN("question") | not) then
              .hard += ["line \($o.line): \($o.code) is of type \($o.fields.type): say what is wrong as a finding of type missing, misread or not-asked"]
            elif $o.op == "new" and ($o | rec_isfinding) and (($o.fields.type // "question") | IN("question") | not) then
              .hard += ["line \($o.line): \($o.code): a finding of type \($o.fields.type) is a check'"'"'s; the writing call answers it by its id"]
            elif $o.op == "new" and $o.kind == "requirement" then
              ($o.fields.source // []) as $src
              | if ($src | length) == 0 then .hard += ["line \($o.line): \($o.code) does not say which part of the issue it came from: source: <each part it came from, as labelled, comma separated>"]
                elif any($src[]; . as $s | $refs | index($s) | not) then .hard += ["line \($o.line): \($o.code) names \([$src[] | select(. as $s | $refs | index($s) | not)] | join(", ")), which the issue does not have: a source names only parts the issue has"]
                elif $o.fields.limit == true and (($o.text | ascii_downcase | test("^(do not|don.t|never)\\s")) | not) then
                  .hard += ["line \($o.line): \($o.code) is a limit, and a limit starts \"Do not\" or \"Never\": say what the change must not do"]
                elif (named($o.text) | length) > 0 then .hard += ["line \($o.line): \($o.code) writes \(named($o.text) | join(", ")), the issue'"'"'s own name for one of its items: write the id of the requirement it means instead"]
                # A limit ("Do not …") is in the words of the change, which the issue may not write.
                else .ops += [$o] | if $o.fields.limit == true then . else .words += [{code: $o.code, text: $o.text}] end end
            # A question in the wrong form is left out, and asked again once
            # (soft): a bad question never stops intake (#2571).
            elif $o.op == "new" and ($o | rec_isfinding) then
              if ($o.fields.quote // "") == "" then .qsoft += ["line \($o.line): \($o.code) is a question: quote: <the issue'"'"'s unclear words, copied as they are>"]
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
            # Either call closes a finding of its own (ADR-077 §5: one rule), in the one form.
            elif $o.op == "move" and $r != null and ($r | rec_isfinding) and $o.to == rec_closeto then
              (($o.note.text // "") | capture("^\\s*answered\\s*:\\s*(?<q>.*)$"; "i").q // null) as $q
              | if $q == null and (($o.note.text // "") | test("^\\s*not needed\\s*:"; "i") | not) then
                  .hard += ["line \($o.line): \($o.id) is closed saying answered: <the issue'"'"'s words that answer it>, or not needed: <why>"]
                else .ops += [$o] | if $q != null then .answers += [{id: $o.id, q: $q, line: $o.line}] else . end end
            # An edit is held as a creation is (#2678): a requirement an edit
            # makes a limit is held to the limit'"'"'s rule.
            elif $o.op == "field" and $r != null and $o.after.kind == "requirement" and $o.after.fields.limit == true
                 and ((($o.after.text // "") | ascii_downcase | test("^(do not|don.t|never)\\s")) | not) then
              .hard += ["line \($o.line): \($o.id) is a limit, and a limit starts \"Do not\" or \"Never\": say what the change must not do"]
            elif $o.op == "field" and $r != null then .ops += [$o]
            elif $call == "write" then .hard += ["line \($o.line): nothing else: the writing call makes requirements, limits and questions, moves a requirement to open or removed, rewords one, answers a finding of its checks (missing, misread, not-asked, already-true, contradicts-adr, gone) by its id, or closes a finding of its own"]
            else .hard += ["line \($o.line): the check raises a finding about the list, states holds on a requirement, or closes a question; nothing else"] end)
        | def one: tostring | gsub("[\n\u001f]"; " ");
        .soft = .qsoft
        | holdout([(.qs | tojson),
            ([.qs[] | "\(.code)\u001f\(.fields.quote | one)"] | join("\n")),
            ([(.limits // [])[] | "\(.id)\u001f\(.text | one)"] | join("\n")),
            ([.answers[] | "\(.id)\u001f\(.q | one)\u001f\(.line)"] | join("\n")),
            ([.words[] | "\(.code)\u001f\(.text | one)"] | join("\n")),
            ([.cq[] | "\(.line)\u001f\(.code)\u001f\(.t)\u001f\(.q | one)"] | join("\n")),
            ({claims, open: ([$mine[] | select(rec_live)] | length)} | tojson)])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    local _qs="${_ZB_REC_HOLD_X[0]:-[]}"
    # A question's words are the issue's (#2571): one that quotes others is left out.
    while IFS=$'\x1f' read -r code q; do
        [[ -n "$code" ]] || continue
        if _zb_unclear_words_hold "$_IREQ_ISSUE" "$q"; then _qok+="${_qok:+,}$_qi"
        else _all=0; _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$code quotes words that are not in the issue: \"${q:0:100}\" — copy the issue's own words"; fi
        _qi=$((_qi + 1))
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    # The questions join the ops: in the shell when every one holds; a jq picks
    # those that do only when one does not.
    if [[ "$_qs" == "[]" ]]; then :
    elif (( _all )); then
        if [[ "$_ZB_REC_HOLD_OPS" == "[]" ]]; then _ZB_REC_HOLD_OPS="$_qs"; else _ZB_REC_HOLD_OPS="${_ZB_REC_HOLD_OPS%]},${_qs#[}"; fi
    else
        _ZB_REC_HOLD_OPS="$(jq -nc --argjson o "$_ZB_REC_HOLD_OPS" --argjson q "$_qs" "\$o + (if \"$_qok\" == \"\" then [] else [\$q[$_qok]] end)" 2>/dev/null)"
    fi
    # A limit is removed only once the issue no longer states its words (#1608).
    while IFS=$'\x1f' read -r code text; do
        [[ -n "$code" ]] || continue
        [[ -n "$_IREQ_NI" ]] || _ireq_issue_norm_v _IREQ_NI "$_IREQ_ISSUE"
        _ireq_in_norm "$text" "$_IREQ_NI" \
            && _ZB_REC_HOLD_HARD+="${_ZB_REC_HOLD_HARD:+$'\n'}$code is a limit, and the issue still states it (\"${text:0:80}\"): a limit is removed only once the issue no longer states it"
    done <<< "${_ZB_REC_HOLD_X[2]:-}"
    # The words that answer a question are the issue's (#2571); a close whose
    # words are not is left out with a note, the question still open (F14).
    while IFS=$'\x1f' read -r code q l; do
        [[ -n "$code" ]] || continue
        _zb_unclear_words_hold "$_IREQ_ISSUE" "$q" \
            || zb_rec_hold_leave "$l" "$code is answered with words that are not in the issue: \"${q:0:100}\" — quote the issue's own words that answer it"
    done <<< "${_ZB_REC_HOLD_X[3]:-}"
    # A requirement is the issue's own words: asked again once, then kept (#2569).
    while IFS=$'\x1f' read -r code text; do
        [[ -n "$code" ]] || continue
        [[ -n "$_IREQ_NI" ]] || _ireq_issue_norm_v _IREQ_NI "$_IREQ_ISSUE"
        _ireq_in_norm "$text" "$_IREQ_NI" \
            || _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$code is not in the issue's words: \"${text:0:100}\" — copy the requirement from the issue as it is written, whole sentences, never a paraphrase or a part of a sentence"
    done <<< "${_ZB_REC_HOLD_X[4]:-}"
    # The check's findings quote the issue's words (F14: one that does not is
    # left out, with a note; not-asked needs no quote).
    local left=""
    while IFS=$'\x1f' read -r l code text q; do
        [[ -n "$code" ]] || continue
        if [[ -z "$q" && "$text" != not-asked ]]; then zb_rec_hold_leave "$l" "$code has no quote: quote: <the issue's words it is about, copied as they are>"; left+="${left:+ }$code"
        elif [[ -n "$q" ]] && ! _zb_unclear_words_hold "$_IREQ_ISSUE" "$q"; then
            zb_rec_hold_leave "$l" "$code quotes words that are not in the issue: \"${q:0:100}\" — copy the issue's own words"; left+="${left:+ }$code"
        fi
    done <<< "${_ZB_REC_HOLD_X[5]:-}"
    zb_rec_hold_leave_apply
    # F14, F15: a finding of the check's left out is not judged: the try
    # cannot pass, and closes nothing (kept with the reply, [7]).
    _ZB_REC_HOLD_X[7]="$left"
    return 0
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

# _ireq_check_close <file> — after the check's take (audit E, F15): each open
# finding of the check's that it did not raise again is closed — it no longer
# finds it — and _IREQ_OPEN holds the ids of those it raised, still open. No
# jq when it raised none and none was open (ADR-065).
_ireq_check_close() {
    local said="${_ZB_REC_HOLD_X[6]:-}" ops
    _IREQ_OPEN=""
    [[ -n "$said" && "$said" != '{"claims":[],"open":0}' ]] || return 0
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --argjson said "$said" "$ZB_REC_JQ"'
        [.records[]? | select(rec_isfinding and rec_live and ((.fields.type // "") | IN("missing", "misread", "not-asked")))
            | {id, state, k: f_claim}]
        | [([.[] | select(.k as $k | $said.claims | index([$k]) | not) | {op: "move", id, to: rec_closeto, at: .state}] | tojson),
           ([.[] | select(.k as $k | $said.claims | index([$k]) != null) | .id] | join(" "))]
        | join("\u001e")' "$1" 2>/dev/null)" || return 1
    _IREQ_OPEN="${ops#*$'\x1e'}"; ops="${ops%%$'\x1e'*}"
    [[ "$ops" == "[]" ]] || zb_rec_apply "$1" intake "$ops" > /dev/null
}
