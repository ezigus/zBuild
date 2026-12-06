#!/usr/bin/env bash
# scripts/lib/record-view.sh — every stage's records seen together, and the
# messages made from them (#2677, ADR-077 §3, §5, §6). Loaded by
# record-file.sh, whose shapes and helpers it uses.
#
# A record is changed only in its raiser's file; other stages answer it in
# theirs. The view joins them: every record with every answer to it, from
# every file it is given. Every answer is shared: none is dropped, none wins.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

# The files, each read whole and checked, then joined. A file that cannot be
# used is named "BAD <why>"; files that disagree (two of one stage, a prefix two
# give, an id two hold: the caller's or the setup's fault) "SETUP <why>"; else
# the view, one line.
_ZB_REC_VIEW_JQ='
[range(0; $nf) as $i | {path: $ARGS.named["p\($i)"], raw: $ARGS.named["f\($i)"]}
    | if .raw == "" then empty else . + {doc: store(.raw)} end] as $fs
| ([$fs[] | select(.doc == null)][0]) as $bad
| if $bad != null then "BAD \($bad.path) is not a records file (not one JSON object of its shape): zb_rec_check \($bad.path) names why; \($fix)"
  else
    ([$fs | group_by(.doc.by)[] | select(length > 1) | "\(.[0].path) and \(.[1].path) both hold \(.[0].doc.by)'"'"'s records"][0]) as $twice
    | ([[$fs[] | select(.doc | fprefix != null) | {p: (.doc | fprefix), by: .doc.by}] | group_by(.p)[] | select(length > 1)
        | "\(.[0].by) and \(.[1].by) both give ids starting \(.[0].p)"][0]) as $shared
    | ([[$fs[] | .path as $p | .doc.records[] | {id, path: $p}] | group_by(.id)[] | select(length > 1)
        | "\(.[0].id) is held by \(.[0].path) and \(.[1].path)"][0]) as $dup
    | if $twice != null then "SETUP \($twice)" elif $shared != null then "SETUP \($shared)" elif $dup != null then "SETUP \($dup)"
      else ([$fs[].doc.answers[]] | group_by(.id) | map({key: .[0].id, value: .}) | from_entries) as $ans
        # group_by sorts by id, keeping each group in the files'"'"' order.
        # An answer joins the record it named: an id given again is another
        # record. Its statuses are each stage'"'"'s latest answer (a stage'"'"'s own
        # answers are in time order) given after the latest move of the raiser
        # (named by the stamp of that move), kept apart, never merged; each
        # answer says whether it was (current).
        | [$fs[].doc.records[] | birth as $b | lastmove as $lm | [($ans[.id] // [])[] | select(.of == $b) | . + {current: (.after == $lm)}] as $a
            | . + {answers: $a, statuses: ([$a[] | select(.current)] | group_by(.by) | map(last | {state, by, run, try}))}] as $view
        | $view | viewtail
      end
  end'

# _zb_rec_view_run <defs> [jq args…] -- <file…> — the view program, with
# <defs> defining `viewtail`, applied to the view; its output is left in
# _ZB_REC_VIEW_OUT (no subshell for the caller). The
# kinds' rules are its inputs ($rules). rc 2 when a file cannot be used, or on
# a tail's "BAD <why>" (said so); rc 1 on its "ERR <why>"; rc 3 when the files
# disagree or jq fails.
_zb_rec_view_run() {
    local _defs="$1" _res _i=0 _f
    shift
    local -a _jargs=() _raws=()
    while (( $# )) && [[ "$1" != -- ]]; do _jargs+=("$1"); shift; done
    shift
    for _f in "$@"; do
        if [[ -d "$_f" ]]; then _zb_rec_fail "$_f is a folder: move it aside, then $_ZB_REC_FIX"; return 2; fi
        if [[ -L "$_f" ]]; then _zb_rec_broken "$_f" "it is a link: a records file is a plain file"; return 2; fi
        if [[ -e "$_f" && ! -f "$_f" ]]; then _zb_rec_fail "$_f is not a plain file: move it aside, then $_ZB_REC_FIX"; return 2; fi
        if [[ -e "$_f" && ! -r "$_f" ]]; then _zb_rec_fail "cannot read $_f: make $_f readable"; return 2; fi
        if [[ -e "$_f" && ! -s "$_f" ]]; then _zb_rec_broken "$_f" "it is empty"; return 2; fi
        if [[ -e "$_f" ]]; then _raws+=(--rawfile "f$_i" "$_f"); else _raws+=(--arg "f$_i" ""); fi
        _raws+=(--arg "p$_i" "$_f")
        _i=$((_i + 1))
    done
    _res="$(jq -n -rc --arg fix "$_ZB_REC_FIX" --argjson nf "$_i" "${_raws[@]+"${_raws[@]}"}" "${_jargs[@]+"${_jargs[@]}"}" \
        "$_ZB_REC_JQ_RULES $_ZB_REC_JQ_BASE $_defs $_ZB_REC_VIEW_JQ" "$_ZB_REC_RULES"/*.json 2>&1)" \
        || { _zb_rec_fail "jq: ${_res//$'\n'/ }"; return 3; }
    case "$_res" in
        "BAD "*) _zb_rec_fail "${_res#BAD }"; return 2 ;;
        "SETUP "*) _zb_rec_fail "${_res#SETUP }"; return 3 ;;
        "ERR "*) _zb_rec_fail "${_res#ERR }"; return 1 ;;
    esac
    _ZB_REC_VIEW_OUT="$_res"
}

# zb_rec_view <file…> — every record in the files, in their order, each with
# every answer to it from every file (each naming its stage) and its statuses
# (each stage's latest answer given since the raiser last moved it, {state, by,
# run, try}, kept apart), as a JSON array.
# A file not there is a stage with no records. rc 2 when a file cannot be used;
# rc 3 when two files are one stage's, two give one prefix or two hold one id,
# or jq fails.
_ZB_REC_VIEW_OUT=""
zb_rec_view() {
    _zb_rec_view_run 'def viewtail: .;' -- "$@" || return
    printf '%s\n' "$_ZB_REC_VIEW_OUT"
}

# zb_rec_done_v <done-var> <waits-var> <seen> <file…> — the done rule (decided
# with the user, 2026-12-05). <seen>: each kind and the stages of the run that
# see it, "kind:stage,stage kind:stage" (ZBUILD_RECORDS_SEEN). A record of a
# kind with an `about` field is a finding: open until its raiser closes it, and
# while open it keeps every record its `about` names from being done. Any other
# record is done when every stage that sees its kind, its raiser aside, has
# stated its status on it since its latest change, and no open finding names it.
# A closed record is neither. <done-var>: the done ids, space-padded;
# <waits-var>: one line for each record not done that waits on a stage, "<id>
# <stage> <stage>…". One jq. Rc as zb_rec_view's.
zb_rec_done_v() {
    local -n _zrd="$1" _zrw="$2"; local _seen="$3"; shift 3
    _zrd=" "; _zrw=""
    _zb_rec_view_run 'def isopen: .state as $st | ($rules[.kind].closed | index($st)) == null;
      def isfinding: $rules[.kind].fields.about != null;
      def viewtail: . as $v
      | ([$seen | splits(" +") | select(test("^[^:]+:")) | split(":") | {key: .[0], value: [.[1] | splits(",") | select(. != "")]}] | from_entries) as $sb
      | ([$v[] | select(isfinding and isopen) | (.fields.about // [])[] | strings | {key: ., value: true}] | from_entries) as $named
      | [$v[] | select(isopen) | . as $r
          | if isfinding then {id, done: false, waits: []}
            else [($sb[.kind] // [])[] | select(. != $r.by) | . as $s | select(any($r.statuses[]; .by == $s) | not)] as $w
            | {id, done: (($w | length) == 0 and ($named[.id] | not)), waits: $w} end] as $d
      | "OK " + ([$d[] | select(.done) | .id] | join(" "))
        + ([$d[] | select(.done | not) | select(.waits | length > 0) | "\n\(.id) \(.waits | join(" "))"] | join(""));' \
        --arg seen "$_seen" -- "$@" || return
    local _first="${_ZB_REC_VIEW_OUT%%$'\n'*}"
    _zrd=" ${_first#OK } "; [[ "$_zrd" == "  " ]] && _zrd=" "
    [[ "$_ZB_REC_VIEW_OUT" == *$'\n'* ]] && _zrw="${_ZB_REC_VIEW_OUT#*$'\n'}"
    return 0
}

# zb_rec_message <from> <to> <carries> <owes> <file…> — a message from one stage
# to another (the engine decides where it goes): the records it carries and those
# its reply owes an answer for (ids split on white space, never globbed; owed
# ones must be carried), and each carried record's state, kind, stamp (`of`) and
# the stamp of its raiser's latest move (`after`) as the view holds them. An
# unknown id and an owed one not carried are refused, rc 1; a file that cannot be used, rc 2; files that
# disagree, or a carried record of a kind or state the rules lack, rc 3.
zb_rec_message() {
    local _from="$1" _to="$2" _cs="$3" _os="$4"
    shift 4
    _zb_rec_view_run 'def viewtail: (map({key: .id, value: .}) | from_entries) as $ix
      # White space made spaces in one pass, then a plain split: linear.
      | def ids($s): [$s | explode | map(if . == 9 or . == 10 or . == 13 then 32 else . end) | implode | split(" ")[] | select(. != "")];
      ids($cs) as $c | ids($os) as $o
      | ([$c[] | select($ix[.] == null)][0]) as $u
      | ($c | map({key: ., value: true}) | from_entries) as $ctab
      | ([$o[] | select($ctab[.] | not)][0]) as $x
      # A message carries only records zb_rec_check takes: a kind the rules have,
      # in one of its states. Else the file and the rules disagree (the rules
      # changed, or the file by hand): the setup, never a file to put back.
      | ([$c[] | select($u == null and $rules[$ix[.].kind] == null)][0]) as $nk
      | ([$c[] | select($u == null and $nk == null) | $ix[.] as $r | select(($rules[$r.kind].states | index($r.state)) == null)
          | "the rules have no state \($r.state) for a \($r.kind) (\(.)): put the state back in the rules, or the record in one of its states (zb_rec_check names each)"][0]) as $ns
      | if $u != null then "ERR a message carries no unknown record: \($u)"
        elif $nk != null then "SETUP the rules have no kind \($ix[$nk].kind) (\($nk)): put the kind back in the rules (\($rules | keys | join(", ")) are there)"
        elif $ns != null then "SETUP \($ns)"
        elif $x != null then "ERR a reply may owe only what the message carries: \($x)"
        else {from: $from, to: $to, carries: $c, owes: $o,
              seen: ($c | map({key: ., value: $ix[.].state}) | from_entries),
              kinds: ($c | map({key: ., value: $ix[.].kind}) | from_entries),
              of: ($c | map({key: ., value: ($ix[.] | birth)}) | from_entries),
              after: ($c | map({key: ., value: ($ix[.] | lastmove)}) | from_entries)} end;' \
        --arg from "$_from" --arg to "$_to" --arg cs "$_cs" --arg os "$_os" -- "$@" || return
    printf '%s\n' "$_ZB_REC_VIEW_OUT"
}

# zb_rec_unanswered <message> <reply> — the owed ids the reply ({answers:[{id}]})
# leaves unanswered, in the message's order. A reply it cannot read answers
# nothing: every owed id is printed, and rc is 1.
_ZB_REC_REPLY='def reply($r): parsed($r) | if length == 1 and (.[0] | type == "object" and (.answers | type) == "array"
    and all(.answers[]; type == "object" and (.id | type) == "string")) then .[0] else null end;
def isid: test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]{1,15}\\z");'
zb_rec_unanswered() {
    local _res
    _res="$(jq -rn --rawfile mr /dev/fd/4 --rawfile r /dev/fd/3 "$_ZB_REC_JQ_BASE $_ZB_REC_REPLY"'
      ($mr | try fromjson catch null) as $m | reply($r) as $p
      | if ($m | type) != "object" or ($m.owes | type) != "array" or any($m.owes[]; type != "string")
        then "NOMSG" else $m.owes as $ow
      | if $p == null then "BAD " + ($ow | join(" "))
        else "OK " + ([$p.answers[].id] as $a | [$ow[] | . as $o | select(($a | index($o)) == null)] | join(" ")) end end' 3<<< "$2" 4<<< "$1" 2>&1)" \
        || { _zb_rec_fail "jq: ${_res//$'\n'/ }"; return 3; }
    [[ "$_res" == NOMSG ]] && { _zb_rec_fail "the message is not one zb_rec_message makes (no list of owed ids): make it with zb_rec_message"; return 1; }
    printf '%s\n' "${_res#* }"
    [[ "$_res" == "OK "* ]] && return 0
    _zb_rec_fail "a reply it cannot read answers nothing: every owed record stays unanswered"
}

# zb_rec_unowed <message> <reply> — ids the reply answers that the message does
# not owe; rc 1 on a reply it cannot read.
zb_rec_unowed() {
    local _res
    _res="$(jq -rn --rawfile mr /dev/fd/4 --rawfile r /dev/fd/3 "$_ZB_REC_JQ_BASE $_ZB_REC_REPLY"'
      ($mr | try fromjson catch null) as $m | reply($r) as $p
      | if ($m | type) != "object" or ($m.owes | type) != "array" or any($m.owes[]; type != "string") then "NOMSG"
        elif $p == null then "BAD"
        else "OK " + ([$p.answers[].id | select(isid) | . as $o | select(($m.owes | index($o)) == null)] | unique | join(" ")) end' 3<<< "$2" 4<<< "$1" 2>&1)" \
        || { _zb_rec_fail "jq: ${_res//$'\n'/ }"; return 3; }
    [[ "$_res" == NOMSG ]] && { _zb_rec_fail "the message is not one zb_rec_message makes (no list of owed ids): make it with zb_rec_message"; return 1; }
    [[ "$_res" == "OK "* ]] || { _zb_rec_fail "a reply it cannot read"; return 1; }
    printf '%s\n' "${_res#OK }"
}
