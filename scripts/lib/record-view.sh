#!/usr/bin/env bash
# scripts/lib/record-view.sh — every stage's records seen together, and the
# messages made from them (#2677, ADR-077 §5, §5, §6). Loaded by
# record-file.sh, whose shapes and helpers it uses.
#
# A record is changed only in its raiser's file; other stages answer it in
# theirs. The view joins them: every record with every answer to it, from
# every file it is given. Every answer is shared: none is dropped, none wins.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

# The files, each read whole and checked, then joined. A file that cannot be
# used is named "BAD <why>"; files that disagree (two of one stage, a prefix two
# give, an id two hold: the caller's or the setup's fault; a file holding its
# verdict alone, by "", is no stage's records, #2754) "SETUP <why>"; else
# the view, one line.
_ZB_REC_VIEW_JQ='
[range(0; $nf) as $i | {path: $ARGS.named["p\($i)"], raw: $ARGS.named["f\($i)"]}
    | if .raw == "" then empty else . + {doc: store(.raw)} end] as $fs
| ([$fs[] | select(.doc == null)][0]) as $bad
| if $bad != null then "BAD \($bad.path) is not a records file (not one JSON object of its shape): zb_rec_check \($bad.path) names why; \($fix)"
  else
    ([$fs | map(select(.doc.by != "")) | group_by(.doc.by)[] | select(length > 1) | "\(.[0].path) and \(.[1].path) both hold \(.[0].doc.by)'"'"'s records"][0]) as $twice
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
        # answer says whether it was (current). Its text is its words now
        # (rec_words: its latest text that is not a status, #2678).
        | [$fs[].doc.records[] | birth as $b | lastmove as $lm | [($ans[.id] // [])[] | select(.of == $b) | . + {current: rec_current($lm)}] as $a
            | . + {text0: .text, text: rec_words, answers: $a, statuses: ([$a[] | select(.current)] | group_by(.by) | map(last | {state, by, run, try}))}] as $view
        | $view | viewtail
      end
  end'

# Where a finding goes (#2677 step 4; audit D1), shared by what a stage is
# shown, what its reply may answer and owes, and the done rule. makermaps: the
# run's makers ("kind:id,id … @PX:id"; zb_records_makers_v) as {mk: kind →
# stages, px: prefix → stage}. targets: a finding's stages, in order, each once:
# kinds first — for each kind that must change (fix, and those its stages'
# latest not-mine answers re-point it to, by kind), the creator of the record
# it is about when that record is of the kind (by its prefix), else every
# creator of the kind; with none in the run, the creator of the record it is
# about; with none, no stage: a person.
_ZB_REC_TARGETS_JQ='
def onceeach: reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end);
def makermaps($makers): ($makers | split(" ") | map(select(. != ""))) as $mt
  | {mk: ([$mt[] | select(startswith("@") | not) | split(":") | {key: .[0], value: ((.[1] // "") | split(",") | map(select(. != "")))}] | from_entries),
     px: ([$mt[] | select(startswith("@")) | ltrimstr("@") | split(":") | {key: .[0], value: (.[1] // "")}] | from_entries),
     ce: [$mt[] | select(startswith("^")) | ltrimstr("^")]};
# The latest answer of each stage that re-points the finding (a word in the
# repoints of the kind file): never an answer; it names under fix the kind to change.
# Only a current answer re-points: one given before the raiser last moved the
# finding no longer counts (lens review on D-1).
def notmine: .kind as $k | [(.answers // []) | map(objects | select(.current != false)) | group_by(.by)[] | last
  | select(.state as $s | ($rules[$k].repoints // []) | index([$s]) != null)];
# What a finding points at: the id it is about, and the kinds that must change,
# its own and those its stages'"'"' latest not-mine answers re-point it to.
def pointing($kindof): . as $r | ($r | notmine) as $nm
  | {ids: [$r | f_about[] | strings], kinds: ([($r | f_kinds[]), ($nm[] | .fix | strings | splits(" +") | select(. != ""))] | onceeach)};
# An unchecked finding goes to no other stage: the check of its raiser judges it (audit D7).
def targets($m; $kindof): if (.fields.unchecked // "") != "" then [$m.px[.id[0:2]] // .by] else
  pointing($kindof) as $p | $p.ids as $ids
  | [$p.kinds[] as $kk | [$ids[] | select($kindof[.] == $kk)] as $named
      | if ($named | length) > 0 then $named[] | $m.px[.[0:2]] // empty else ($m.mk[$kk] // [])[] end] | onceeach
  | if length > 0 then . else [$ids[] | $m.px[.[0:2]] // empty] | onceeach end end;
def isopen: .state as $st | ($rules[.kind].closed | index($st)) == null;
# A kind whose records are about another record (about holds an id): a finding.
def isfinding: $rules[.kind].fields.about.holds == "id";
# A finding whose raiser'"'"'s check judges every not-required answer to a finding of its own
# (records: checks_every_finding): only such a one takes a to_author answer (ADR-068 §4).
def toauthorok($m): isfinding and (($m.px[.id[0:2]] // "") as $s | $s != "" and ($m.ce | index([$s])) != null);
# A question or a note: the reported types of the kind (audit C1).
def isreported: ((.fields | objects | .type) // "") as $t | ($rules[.kind].reported // []) | index([$t]) != null;
# A finding closed while an answer its kind leaves to the issue'"'"'s author (to_author) was
# current: given since the entry before its last move from an open state to a closed one (ADR-068 §4).
def toauthor: isfinding and (isopen | not) and (.history as $h | $rules[.kind].closed as $cl
  | ([range(1; $h | length) | . as $k | select(($cl | index([$h[$k].state])) != null and ($cl | index([$h[$k - 1].state])) == null)] | last) as $i
  | (if $i == null then .born else $h[$i - 1].stamp end) as $cf | ($rules[.kind].to_author // []) as $ta
  # The latest answer of each stage given then: a later one of the same stage replaces it.
  | [.answers[] | select((.after | tostring | split("@")[0]) == $cf)] | group_by(.by) | any(.[]; (last | .state) as $w | $ta | index([$w]) != null));
# A type no stage states a status on (the title of a plan, ADR-077 §6): shown, never owed.
def nostatus: ((.fields | objects | .type) // "") as $t | ($rules[.kind].no_status // []) | index([$t]) != null;
# "<answers>|<sees>" (zb_manifest_kinds_v): list 0, the kinds a stage
# answers; 1, those it only sees.
def kindlist($i): (split("|")[$i] // "") | split(" ") | map(select(. != ""));
def seenmap($seen): [$seen | splits(" +") | select(test("^[^:]+:")) | split(":") | {key: .[0], value: [.[1] | splits(",") | select(. != "")]}] | from_entries;
# What each stage has said about a record by its own records: id -> the writers
# of a record that names it whole in a field (the about of an open finding, the
# step of a change); an id inside a sentence never counts, nor a question or a
# note, nor a record in a gone state (ADR-077 §6). An open finding is its word
# while it stands (its raiser judges it again once it is answered); any other
# record only when it changed last after the record it names did (stime: the
# time a stamp starts with; none in a stamp an older engine wrote).
def stime: split(".")[0] | if test("^[0-9]{13,}$") then tonumber else null end;
def saidmap: (map({key: .id, value: (rec_lastmove | stime)}) | from_entries) as $t
  | [.[] | select(((isopen) or (isfinding | not)) and (isreported | not) and (.state as $st | ($rules[.kind].gone // []) | index([$st]) == null))
    | .by as $w | (rec_lastmove | stime) as $at | isfinding as $fd | .fields // {} | .[] | (strings, (arrays | .[] | strings))
    | [splits(" +") | select(. != "")] | select(length > 0 and all(test("^[A-Z][A-Z0-9]*-[0-9]+$"))) | .[]
    | select($fd or ($at != null and $at > ($t[.] // 0))) | {k: ., w: $w}]
  | group_by(.k) | map({key: .[0].k, value: (map(.w) | unique)}) | from_entries;
# The done rule over the view: id -> {done, waits, nobody} for each open record;
# an open finding waits on the stages it is meant for (targets; audit C1).
def donemap($sb; $m): . as $v | ($v | map({key: .id, value: .kind}) | from_entries) as $kindof | ($v | saidmap) as $said
  # An open finding holds back only the record it is about (audit D5/F22,
  # A2): never every record of the kind that must change.
  # A question or a note (the reported types of the kind) waits on no one and holds
  # nothing back: it is for a person (audit C1, decided with the user 2026-12-12).
  | ([$v[] | select(isfinding and isopen and (isreported | not)) | pointing($kindof) | .ids[] | {key: ., value: true}] | from_entries) as $named
  | [$v[] | select(isopen) | . as $r
      # An open finding waits on the stages it is meant for until one of them
      # answers it (since its raiser last moved it), then on its raiser (audit C1):
      # the stage its id prefix names, as a loop names its stages (a map stage
      # element writes under its own name).
      | if isfinding and ($r | isreported) then {key: .id, value: {done: false, waits: [], nobody: null}}
        # A stage that re-pointed it to a kind another stage makes is no longer
        # one it is meant for (one naming no such kind re-points nowhere); it
        # waits on its raiser once one it is meant for answered (2026-12-14).
        elif isfinding then ($r | [notmine[] | . as $a | select(any(($a.fix // "") | strings | splits(" +") | select(. != "");
            any(($m.mk[.] // [])[]; . != $a.by))) | .by]) as $rp
          | ([($r | targets($m; $kindof))[] | select(. as $s | $rp | index([$s]) | not)]) as $t
          | (if any($r.statuses[]; .by as $b | (.state as $st | ($rules[$r.kind].repoints // []) | index([$st]) | not) and ($t | index([$b]))) then [$m.px[$r.id[0:2]] // $r.by] else $t end) as $w
          | {key: .id, value: {done: false, waits: $w, nobody: (if ($t | length) == 0 then ($r | pointing($kindof) | .kinds) else null end)}}
        # A record in a state its raiser owes a move from (raiser_owes: a
        # requirement in rejudge) waits on its raiser first (audit D2/D3).
        else ((if ($rules[$r.kind].raiser_owes // []) | index([$r.state]) then [$m.px[$r.id[0:2]] // $r.by] else [] end)
              + (if ($r | nostatus) then [] else [($sb[.kind] // [])[] | select(. != $r.by) | . as $s | select(any($r.statuses[]; .by == $s) | not) | select(($said[$r.id] // []) | index([$s]) | not)] end)) as $w
        | {key: .id, value: {done: (($w | length) == 0 and ($named[.id] | not)), waits: $w, nobody: null}} end] | from_entries;
# The one router (audit B: F1, D1, F2, F31): what the stage writing as $by (its
# manifest id $self) is shown, over the view, each {r, how, g} (g: the group,
# the record'"'"'s kind, in the view'"'"'s order: every stage'"'"'s records of a kind
# together, ADR-067 §2). how: "full", its own
# open records, the findings meant for it (targets) and the records of the
# kinds it answers ($sv) it has not stated its status on since their latest
# change, and the open records of the kinds it only sees ($ro), whatever
# their status (ro: true; never due its status); "index", those it answers and has
# answered, or every stage that answers them has (done), and the closed records
# of another stage, of either, that are not gone (a step done): every record of
# the kinds it lists is shown, once (ADR-067 §2); "done", "gone", "wrong", "author" and "fixed", its own
# done records, gone records, overturned findings, those left to the author and closed findings (audit
# F30). Nothing is held back: every record of the kinds it lists is drawn
# (ADR-067 §4), those of another stage it has not answered first. Records draws it; the
# stage'"'"'s message carries every record it draws and owes an answer to each
# finding of another stage'"'"'s drawn in full with no current answer of its own.
def stagesel($by; $self; $sv; $ro; $m; $dm): . as $v | ($v | map({key: .id, value: .kind}) | from_entries) as $kindof
  | [$v[] | . as $r | ($r | isopen) as $op | ($r | isfinding) as $f | ((($rules[$r.kind].gone // []) | index([$r.state])) != null) as $gone
      # Its own closed (audit F30): gone (a gone state of the kind), judged wrong (a
      # finding overturned), left to the author (toauthor), fixed (a finding closed: drawn on no list), done.
      | (if $r.by == $by then (if ($op | not) then (if (($rules[$r.kind].gone // []) | index([$r.state])) != null then "gone"
             elif $f then (if $r | toauthor then "author" elif $r.state == rec_knockedto then "wrong" else "fixed" end) else "done" end) elif ($f | not) and ($dm[$r.id].done // false) and ($r | nostatus | not) then "done" else "full" end)
         elif $f then (if $op and ($r | targets($m; $kindof) | index([$self])) then "full" else null end)
         elif ($sv | index([$r.kind])) and ($r | nostatus) then (if $op then "seen" elif $gone then null else "index" end)
         elif ($sv | index([$r.kind])) then (if ($op | not) then (if $gone then null else "index" end)
             elif ($dm[$r.id].done // false) or any($r.statuses[]; .by == $by) then "index" else "full" end)
         elif ($ro | index([$r.kind])) then (if $op then "seen" elif $gone then null else "index" end)
         else null end) as $how
      | select($how != null) | if $how == "seen" then {r: $r, how: "full", g: $r.kind, ro: true} else {r: $r, how: $how, g: $r.kind} end] as $items
  | [($items | map(.g) | onceeach)[] as $g | [$items[] | select(.g == $g)] as $gi
      | ($gi[] | select(.how == "full" and .r.by == $by)),
        ([$gi[] | select(.how == "full" and .r.by != $by)] | (map(select(any(.r.statuses[]; .by == $by) | not)) + map(select(any(.r.statuses[]; .by == $by)))) | .[]),
        ($gi[] | select(.how == "index")),
        ($gi[] | select(.how | IN("done", "gone", "wrong", "author", "fixed")))];
# What the stage owes (one answer, ADR-077 §6): of the records of others drawn
# in full, those the done rule waits on it for ($dm): the findings (owes) and the
# other records (due). A record it only reads is never one.
def owedof($self; $dm): $dm[.r.id].waits // [] | index([$self]) != null;
def selowes($by; $self; $dm): [.[] | select(.how == "full" and .r.by != $by and (.r | isfinding) and owedof($self; $dm)) | .r.id];
def seldue($by; $self; $dm): [.[] | select(.how == "full" and .r.by != $by and (.r | isfinding | not) and (.ro | not) and owedof($self; $dm)) | .r.id];
def selcarries: [.[] | select(.how | IN("full", "index", "done", "gone", "wrong", "author", "fixed")) | .r.id];
# A message over the view (§6): from, to, the records it carries and owes, and
# each carried record'"'"'s state, kind, stamp and its raiser'"'"'s latest move.
def msgof($from; $to; $c; $o; $m): (map({key: .id, value: .}) | from_entries) as $ix
  | {from: $from, to: $to, carries: $c, owes: $o,
     nr: ([$c[] | select($ix[.] | toauthorok($m) and .by != $to) | {key: ., value: true}] | from_entries),
     seen: ($c | map({key: ., value: $ix[.].state}) | from_entries),
     kinds: ($c | map({key: ., value: $ix[.].kind}) | from_entries),
     of: ($c | map({key: ., value: ($ix[.] | birth)}) | from_entries),
     after: ($c | map({key: ., value: ($ix[.] | lastmove)}) | from_entries),
     # What a quote given in the reply is checked against (ADR-077 §9).
     said: ($c | map({key: ., value: {q: ($ix[.] | rec_quote)}}) | from_entries)};'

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
    _res="$(jq "${ZB_REC_RULES_ARGS[@]}" -n -rc --arg fix "$_ZB_REC_FIX" --argjson nf "$_i" "${_raws[@]+"${_raws[@]}"}" "${_jargs[@]+"${_jargs[@]}"}" \
        "$ZB_REC_JQ $_ZB_REC_JQ_RULES $_ZB_REC_JQ_BASE $_ZB_REC_TARGETS_JQ $_defs $_ZB_REC_VIEW_JQ" "${ZB_REC_RULES_FILES[@]}" 2>&1)" \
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

# zb_rec_done_v <done-var> <waits-var> <nobody-var> <seen> <makers> <file…> —
# the done rule (decided with the user, 2026-12-05). <seen>: each kind and the
# stages of the run that see it, "kind:stage,stage kind:stage"
# (zb_records_seen_run_v); <makers>: the run's makers (zb_records_makers_run_v).
# A record of a kind with an `about` field is a finding: open until its raiser
# closes it, and while open it keeps every record its `about` names from being
# done. Any other record is done when every stage that answers its kind, its raiser
# aside, has stated its status on it since its latest change, and no open
# finding names it. A closed record is neither. <done-var>: the done ids,
# space-padded; <waits-var>: one line for each record not done that waits on a
# stage (an open finding: the stages it is meant for, until one of them answers
# it; then its raiser), "<id> <stage> <stage>…";
# <nobody-var>: one line for each open finding
# no stage of the run can take (#2677 step 4), "<id> <kind,kind>". Counts in
# _ZB_REC_OPEN_N (records open and not done) and _ZB_REC_ALL_N (every record;
# audit C4). One jq. Rc as zb_rec_view's.
zb_rec_done_v() {
    local -n _zrd="$1" _zrw="$2" _zrn="$3"; local _seen="$4" _mk="$5" _l; shift 5
    _zrd=" "; _zrw=""; _zrn=""; _ZB_REC_SAID=""; _ZB_REC_TO_AUTHOR=" "
    _zb_rec_view_run 'def viewtail: . as $v | donemap(seenmap($seen); makermaps($makers)) as $dm
      | [$v[] | select(isopen) | {id} + $dm[.id]] as $d
      | "OK \([$d[] | select(.done | not)] | length) \($v | length) " + ([$d[] | select(.done) | .id] | join(" "))
        + ([$d[] | select(.done | not) | select(.waits | length > 0) | "\n\(.id) \(.waits | join(" "))"] | join(""))
        + ([$d[] | select(.nobody != null) | "\n!\(.id) \(.nobody | join(","))"] | join(""))
        + ([$v[] | select(toauthor) | .id] | if length > 0 then "\n^" + join(" ") else "" end)
        + "\n=" + ($v | map({id, kind, state, text, f: (.kind as $kd | (.fields // {}) | del(.judged, .answered) | with_entries(select(.key as $fk | ($rules[$kd].measured // []) | index([$fk]) | not))), s: [.statuses[] | {by, state}]}) | tojson);' \
        --arg seen "$_seen" --arg makers "$_mk" -- "$@" || return
    local _first="${_ZB_REC_VIEW_OUT%%$'\n'*}"; _first="${_first#OK }"
    _ZB_REC_OPEN_N="${_first%% *}"; _first="${_first#* }"; _ZB_REC_ALL_N="${_first%% *}"; _first="${_first#* }"
    _zrd=" ${_first} "; [[ "$_zrd" == "  " ]] && _zrd=" "
    [[ "$_ZB_REC_VIEW_OUT" == *$'\n'* ]] || return 0
    while IFS= read -r _l; do
        [[ -n "$_l" ]] || continue
        if [[ "$_l" == '!'* ]]; then _zrn+="${_zrn:+$'\n'}${_l#!}"
        elif [[ "$_l" == '='* ]]; then _ZB_REC_SAID="${_l#=}"
        elif [[ "$_l" == '^'* ]]; then _ZB_REC_TO_AUTHOR=" ${_l#^} "
        else _zrw+="${_zrw:+$'\n'}$_l"; fi
    done <<< "${_ZB_REC_VIEW_OUT#*$'\n'}"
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
    local _from="$1" _to="$2" _cs="$3" _os="$4" _zrm_f _zrm_none=1 _zrm_mk="${ZBUILD_RECORDS_MAKERS:-}"
    shift 4
    declare -F zb_records_makers_run_v >/dev/null 2>&1 && { zb_records_makers_run_v _zrm_mk 2>/dev/null || _zrm_mk="${ZBUILD_RECORDS_MAKERS:-}"; }
    # A message that carries nothing, over files none of which is written yet,
    # is the same every time: made here, with no jq (ADR-065).
    if [[ -z "${_cs//[[:space:]]/}" && -z "${_os//[[:space:]]/}" && "$_from$_to" =~ ^[a-z0-9_-]+$ ]]; then
        for _zrm_f in "$@"; do [[ -e "$_zrm_f" || -L "$_zrm_f" ]] && { _zrm_none=0; break; }; done
        if (( _zrm_none )); then
            printf '{"from":"%s","to":"%s","carries":[],"owes":[],"seen":{},"kinds":{},"of":{},"after":{}}\n' "$_from" "$_to"
            return 0
        fi
    fi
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
        else msgof($from; $to; $c; $o; makermaps($makers)) end;' \
        --arg from "$_from" --arg to "$_to" --arg cs "$_cs" --arg os "$_os" --arg makers "$_zrm_mk" -- "$@" || return
    printf '%s\n' "$_ZB_REC_VIEW_OUT"
}

# zb_stage_message_v <var> <by> <self> <kinds> <makers> <seen> <extra> <file…> —
# the message the stage writing as <by> (its manifest id <self>) reads its
# reply against, made by the one router (stagesel): it carries every record
# Records draws for it and owes an answer to each finding of another
# stage's drawn in full with no current answer of its own. <kinds>: the kinds
# its manifest answers and sees, "<answers>|<sees>" (zb_manifest_kinds_v); <makers>, <seen>: the run's (zb_records_makers_run_v,
# zb_records_seen_run_v); <extra>: ids
# the stage's own job has it judge besides (issue-acceptance: every open
# requirement, each run), carried too, owed nothing. One jq; left in <var>, no
# subshell. Rc as zb_rec_view's.
zb_stage_message_v() {
    local -n _zsm="$1"; local _by="$2" _self="$3" _sees="$4" _mk="$5" _seen="$6" _ex="$7"; shift 7
    _zsm=""
    _zb_rec_view_run 'def viewtail: . as $v | makermaps($makers) as $m
      | ($v | donemap(seenmap($seen); $m)) as $dm
      | stagesel($by; $self; ($sees | kindlist(0)); ($sees | kindlist(1)); $m; $dm) as $sel
      | ($v | map({key: .id, value: true}) | from_entries) as $has
      | $v | msgof("engine"; $by; ($sel | selcarries) + [$extra | splits("\\s+") | select(. != "" and $has[.])] | onceeach; ($sel | selowes($by; $self; $dm)); $m) + {due: ($sel | seldue($by; $self; $dm))}
      # A stage that answers the change (a kind its rules call the_change) answers at the branch'"'"'s commit (ADR-077 §5).
      | if any($sees | kindlist(0)[]; $rules[.].the_change == true) then .after |= map_values(rec_at_commit) else . end | tojson;' \
        --arg by "$_by" --arg self "$_self" --arg sees "$_sees" --arg makers "$_mk" --arg seen "$_seen" --arg extra "$_ex" -- "$@" || return
    _zsm="$_ZB_REC_VIEW_OUT"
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
