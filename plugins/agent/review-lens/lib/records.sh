#!/usr/bin/env bash
# plugins/agent/review-lens/lib/records.sh — a lens's findings, as records
# (#2679 R2 R3, ADR-077; decided with the user 2026-12-07/08).
#
# Each lens writes its own records file under its own id prefix (each lens is a
# stage, lens-<lens>, with its own id_prefix). Its call replies in the record
# form: findings of type finding (severity, category, introduced, trigger, the
# kind that must change, a quote), suspicion (the same, proven false, with what
# would confirm it) and question (words of the issue that read two ways).
# _rl_hold holds that reply to the lens's rules; _rl_check_hold holds the
# check's: the check is the lens's validator, which confirms, overturns or
# closes each open finding, and is the only one that closes them.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_REVIEW_LENS_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_REVIEW_LENS_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"
# shellcheck source=../../../../scripts/lib/record-takes.sh
declare -F zb_rec_call_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-takes.sh"

# _rl_stage_file_v <var> <lens> — the lens stage's file (ADR-054): the stage
# being run's, else the lens's own, lens-<lens>.yaml (a lens run by hand).
_rl_stage_file_v() {
    local -n _rlsf="$1"
    zb_stage_file_v _rlsf
    [[ -n "$_rlsf" || -z "${2:-}" ]] && return 0
    declare -F zb_stages_root_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stages-root.sh"
    zb_stages_root_v _rlsf; _rlsf+="/lens-$2.yaml"
    [[ -f "$_rlsf" ]] || _rlsf=""
}

# _rl_prefix_v <var> <lens> — the lens stage's own id prefix, from its stage
# file; empty when it declares none. No process.
_rl_prefix_v() {
    local -n _rlp="$1"; local _rlp_f
    _rlp=""
    _rl_stage_file_v _rlp_f "${2:-}"
    zb_id_prefix_v _rlp "$_rlp_f"
}

# _rl_by_v <var> <lens> — the id of the lens stage being run, which its records
# are by: its stage file's id; empty with no stage file (ADR-054, audit C9).
_rl_by_v() {
    local -n _rlb="$1"; local _rlb_f _rlb_l
    _rlb=""
    _rl_stage_file_v _rlb_f "${2:-}"
    if [[ -r "$_rlb_f" ]]; then
        while IFS= read -r _rlb_l || [[ -n "$_rlb_l" ]]; do
            [[ "$_rlb_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _rlb="${BASH_REMATCH[1]}"; break; }
        done < "$_rlb_f"
    fi
}

# _rl_hold <ops> — a lens's rules on its reply (the take's hook). Reads _RL_REC
# (its records file), _RL_BASE (the commit the change started from), _RL_REPO
# and _RL_PATCH. Each finding is of type finding, suspicion or question; a
# finding or suspicion grades its severity, names its category, whether the
# change introduced it, its trigger and the one kind that must change (change,
# test, design-part, or issue-text when the issue itself is wrong); a suspicion says
# what would confirm it (one that does not is left out, a note saying why,
# #2584); every finding quotes a line of the code now or before the change —
# the take checks each quote where its type's places say (ADR-077 §9). The same claim stands, one closed is
# raised anew, one overturned is never raised again (audit A2). A question (#2571, #2679) quotes the issue's words
# and says the reading it judged by (ASSUMED:); one that does not is asked
# about again, then left out with a note. It closes one by a
# line on it in its state (answered: or not needed:), which this hook makes
# the close.
_rl_hold() {
    local out k f q
    local _src=/dev/null; [[ -s "$_RL_REC" ]] && _src="$_RL_REC"
    # The records files the router read for the lens (the input index's, its
    # own beside them), for what an entry is about: read after the reply by
    # this one jq.
    local -a _rf=(); zb_stage_records_only_v _rf ${_RL_FILES[@]+"${_RL_FILES[@]}"}
    zb_stage_about_load || { _ZB_REC_HOLD_WHY="a records reader cannot be loaded"; return 2; }
    # The template's fail_on, for which findings the lens holds (rl_held).
    local _fo="${ZBUILD_CURRENT_STAGE:-}"; _fo="_TPL_STAGE_FAIL_ON_${_fo//[^A-Za-z0-9_]/_}"
    local _lqf="" _lqq=""; zb_quote_form_v _lqf "${ZBUILD_CURRENT_STAGE:-}" finding.finding; zb_quote_form_v _lqq "${ZBUILD_CURRENT_STAGE:-}" finding.question
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -rn --arg lqf "$_lqf" --arg lqq "$_lqq" --slurpfile f "$_src" --arg on " ${!_fo:-} " --rawfile mraw /dev/fd/4 "$ZB_REC_JQ$ZB_ABOUT_MAP_JQ$_ZB_REC_HOLD_JQ$_RL_HELD_JQ"'
        input as $in | ([inputs] | about_map) as $ab | $in
        | ($f[0] // {records: []}) as $doc
        # The one record a finding is about (audit D5/F22, A2): the quoted
        # file: its first change record, else the issue text.
        | def aboutof($q): (($ab.files[$q | rec_qplain | split(" | ")[0]] // [])[0]) // (($ab.itx // [])[0]);
          [$doc.records[]? | select(rec_isfinding)] as $mine
        | def said: (. // "" | tostring | gsub("^\\s+|\\s+$"; "")) | length > 0;
          def filler: (. // "" | tostring | ascii_downcase | gsub("[[:space:].]"; "")) | test("^(unknown|n/a|na|none|tbd|-+|null)?$");
        reduce .[] as $o ({ops: [], hard: [], soft: [], quotes: [], notes: [], fsaid: []};
            if $o.op != "new" then
              ([$doc.records[]? | select(.id == $o.id)][0] // null) as $r
              # Its question the issue answers: closed, here, once its words are
              # found in the issue (only a validator closes by its reply, ADR-077).
              | if $o.op == "reword" and ($r.fields.type // "") == "question" and (($o.note.text // "") | test("^\\s*(answered|not needed)\\s*:"; "i")) then
                  .ops += [{op: "move", id: $o.id, at: $r.state, to: rec_closeto, note: $o.note, line: $o.line}]
                elif ($o.op == "move" or $o.op == "reword") and $r != null then .ops += [$o]
                # Its status on a record of a kind it sees (#2737, ADR-077 amended):
                # the reader took only a word the kind answers with.
                elif $o.op == "answer" then .ops += [$o]
              else .hard += ["line \($o.line): a lens reports findings of its own, and its status on the records it sees; nothing else"] end
            else
              ($o | if (.fields.severity | type) == "string" then .fields.severity |= ascii_downcase else . end) as $o
              | ($o.fields.type // "") as $t | ($o.fields.fix // "") as $fx | ($o.fields.quote // "") as $q
              | if ($t | IN("finding", "suspicion", "question") | not) then .hard += ["line \($o.line): \($o.code) is of type \($t | if . == "" then "none" else . end): a lens reports a finding, a suspicion or a question"]
                elif $t == "question" and ($q | said | not) then .soft += ["\($o.code) is a question: quote the issue'"'"'s unclear words under it, \($lqq)"]
                elif $t == "question" and ($o.text | test("ASSUMED:"; "i") | not) then .soft += ["\($o.code) is a question and has no ASSUMED: give the readings you see and the one you judged by, ASSUMED: <the reading>"]
                elif ($q | said | not) or ($t != "question" and ($q | contains(" | ") | not)) then .hard += ["line \($o.line): \($o.code) has no quote: \($lqf)"]
                elif $t != "question" and (($o.fields.severity // "") | IN("low", "medium", "high", "critical") | not) then .hard += ["line \($o.line): \($o.code) has no severity: low, medium, high or critical"]
                elif $t != "question" and ($o.fields.introduced | type) != "boolean" then .hard += ["line \($o.line): \($o.code) does not say whether the change introduced it: introduced: true or false"]
                elif $t == "suspicion" and ($o.fields.confirm_by | filler) then .soft += ["\($o.code) is a suspicion that says nothing would confirm it, so it was left out: confirm_by: <what would confirm or rule it out>"]
                elif $t != "question" and $fx == "" then .hard += ["line \($o.line): \($o.code) has no fix: name the kind that must change (the reader holds it to the run'"'"'s kinds)"]
                elif $t != "question" and ($o.fields.outcome | filler) then .hard += ["line \($o.line): \($o.code) has no outcome: outcome: <what this problem threatens, stated so that every case of it is covered>"]
                elif ($o.fields.same_as // "") != "" and ([$mine[].id] | index($o.fields.same_as)) == null then .hard += ["line \($o.line): \($o.code) names \($o.fields.same_as) on same_as: and it is no finding of yours"]
                else
                  (if $t != "question" and ($o.fields.trigger | filler) then .soft += ["\($o.code) has no trigger: say what makes it happen on a real run"] else . end)
                  # #2598: one that does not say what would be accepted costs only itself: kept, unchecked.
                  | ($o.text | test("ACCEPTED IF:")) as $acc
                  | (if $acc then . else .soft += ["\($o.code) does not say what would be accepted: — ACCEPTED IF: <what must be true, in the words of the issue>"] end)
                  | (if $t == "question" then {about: ($ab.itr | it_about($q)), fix: "issue-text"}
                     else {about: (($o | f_about[0]) // aboutof($q)), fix: $fx} end) as $k
                  | (($o.fields + $k + (if $t == "suspicion" then {proven: false} else {} end))
                     | if $acc then . else . + {unchecked: "it does not say what would be accepted"} end
                     # One the lens does not hold against the change is a note (audit C1).
                     | if $t == "finding" and $acc and (($o.fields.unchecked // "") == "") and (rl_held($on) | not) then . + {type: "note", reason: rl_why($on)} else . end) as $fl
                  | if $t == "question" then . else .quotes += [{code: $o.code, q: $q}] end
                  # What the reply says of each record, raised anew or standing.
                  | (if $fl.type == "note" then .notes += [{about: $fl.about, text: $o.text, line: $o.line}]
                     elif $t != "question" then .fsaid += [$fl.about | strings] else . end)
                  # The same claim (its type, record, kind to fix and quote; never
                  # its words, category or severity) stands; a closed one is raised anew;
                  # one overturned is never raised again under its id (audit A2).
                  | .ops += [$o | .fields = $fl | rec_raise($mine) | . + {line: $o.line}] end
            end)
        # A note is the status of the lens on the record it is about: holds, in
        # the words of the note, unless the reply answers it or holds a finding about it
        # (decided with the user 2026-12-14); a note reported again, standing, too.
        | ($mraw | try fromjson catch {}) as $m
        | ([.ops[] | select(.op == "answer") | .id] + .fsaid) as $said
        | .ops += [.notes[] | . as $n | .about | strings
            | select(. as $a | ($said | index([$a]) | not) and ($m.seen[$a] != null))
            | {op: "answer", id: ., kind: $m.kinds[.], state: "holds", seen: $m.seen[.], of: $m.of[.], after: $m.after[.], text: ($n.text | sub(" — ACCEPTED IF:.*$"; "")), note: {}, line: $n.line}]
          | .ops |= (reduce .[] as $x ([]; if $x.op == "answer" and any(.[]; .op == "answer" and .id == $x.id) then . else . + [$x] end))
        | del(.notes, .fsaid)
        | holdout([([.quotes[] | "\(.code)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n"))])' - ${_rf[@]+"${_rf[@]}"} <<< "$1" 4<<< "${_RL_MSG:-}" 2>/dev/null)" || { zb_stage_records_bad ${_rf[@]+"${_rf[@]}"} && _ZB_REC_HOLD_WHY="$_ZB_ABOUT_WHY"; return 2; }
    _zb_rec_hold_split "$out"
    # The take has checked every quote (ADR-077 §9). #2599: a finding about a
    # test file is the tests' to fix, whatever kind it named.
    local tk=""
    while IFS=$'\x1f' read -r k q; do
        [[ -n "$k" ]] && judge_quote_path_v f "$q" "$_RL_REPO" && [[ -n "$f" ]] && zb_is_test_path "$f" "$_RL_REPO" && tk+=" $k"
    done <<< "${_ZB_REC_HOLD_X[0]:-}"
    # Only when one is about a test file does a jq change the ops (ADR-065):
    # raised again as stored (fix: test), so the next try's is the same claim (audit A2).
    [[ -z "$tk" ]] || _ZB_REC_HOLD_OPS="$(jq "${ZB_REC_RULES_ARGS[@]}" -c --slurpfile f "$_src" --arg tk "$tk " "$ZB_REC_JQ"'
        [($f[0] // {}).records[]? | select(rec_isfinding)] as $mine
        | map((.code // .id) as $k
            | if .op == "new" and ($tk | contains(" \($k) ")) then .fields.fix = "test" | .line as $l | rec_raise($mine) | . + {line: $l} else . end)' <<< "$_ZB_REC_HOLD_OPS")" || return 2
    return 0
}

# _rl_check_hold <ops> — the check's rules (the validator's take hook): the
# rules every check holds (zb_check_hold), on _RL_REC and _RL_OPEN (the lens's
# open findings shown); _RL_KNOCKED counts those it knocks down.
# shellcheck source=../../../../scripts/lib/check-hold.sh
declare -F zb_check_hold >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/check-hold.sh"
_rl_check_hold() {
    _ZB_CHK_REC="$_RL_REC" _ZB_CHK_OPEN="$_RL_OPEN" zb_check_hold "$1" || return
    _RL_KNOCKED=$(( ${_RL_KNOCKED:-0} + ${_ZB_CHK_KNOCKED:-0} ))
}

# rl_outcome($on; $now) — the lens's outcome from its records (jq; the
# plugin reads it in the same pass as its result data, ADR-065): fail (`issue`)
# when a finding at a fail_on severity says the issue itself is wrong — it waits
# on intake, and the engine stops the run, not the lens (audit C3); fail when a finding could not be checked (its quote; when the
# template lists any fail_on, #2598 R2), when a finding the change introduced is
# at a fail_on severity, or a suspicion is raised this round (it sends the
# change round once, ADR-069 #2630); pass otherwise. A question fails nothing;
# an unchecked finding, until the check judges it (audit D7).
# shellcheck disable=SC2016
_RL_OUTCOME_JQ='def rl_outcome($on; $now):
    def now: (.history[0] // {}) | "\(.run).\(.try)" == $now;
    # An unchecked finding counts until the check judges it (audit D7).
    [.records[]? | select(rec_isfinding and rec_live)] as $open
    | def failing: (.fields.severity // "") as $s | ($on | contains(" \($s) "));
    ([$open[] | select(.fields.type == "finding" and failing and any(.fields.fix // "" | splits(" +"); . == "issue-text"))] | first // null) as $issue
    | if $issue != null then "issue\u001f\($issue.text | gsub("\n"; " "))"
      elif $on != "  " and any($open[]; (.fields.unchecked // "") != "") then "unchecked\u001f"
      elif any($open[]; .fields.type == "finding" and .fields.introduced == true and failing) then "fail\u001f"
      elif any($open[]; .fields.type == "suspicion" and now) then "fail\u001f"
      else "pass\u001f" end;'

# rl_held($on) — a finding's fields the lens holds against the change: at a
# fail_on severity, and introduced by it or saying the issue is wrong (jq). One
# unchecked is held or not the same way: the check judges it (audit D7).
# shellcheck disable=SC2016
# rl_why($on) — why the lens does not hold a finding against the change, the
# reason its note carries (audit D6); "" when it holds it.
_RL_HELD_JQ='def rl_why($on): if .introduced != true and (any(.fix // "" | splits(" +"); . == "issue-text") | not) then "already there before this change"
    elif ($on | test("^ *$")) then "no bar set"
    elif ((.severity // "") as $s | $on | contains(" \($s) ")) | not then "below the bar" else "" end;
def rl_held($on): rl_why($on) == "";'

# rl_notes($on) — the changes that give each of the lens's live findings the
# type it holds it to be, one JSON list for zb_rec_apply (jq; "" when none): a
# finding of the change at a fail_on severity, the change introduced, or one
# saying the issue is wrong, is a finding; any other is a note (audit C1,
# decided with the user 2026-12-12): it waits on no one and goes to a person.
# A note carries its reason (rl_why); one held again drops it (audit D6).
# shellcheck disable=SC2016
_RL_NOTES_JQ='def rl_notes($on):
    [.records[]? | select(rec_isfinding and rec_live and (.fields.type | IN("finding", "note")) and (.fields.unchecked // "") == "")
      | (.fields | rl_why($on)) as $why
      | (if $why == "" then "finding" else "note" end) as $t
      | select(.fields.type != $t or (.fields.reason // "") != $why)
      | {op: "field", id: .id, field: "type", value: $t} as $ty
      | if $why == "" then {op: "field", id: .id, field: "reason", value: null}, $ty
        else $ty, {op: "field", id: .id, field: "reason", value: $why} end]
    | if length > 0 then tojson else "" end;'

# _rl_outcome_words <outcome-var> <reason-var> <rl_outcome's line> <lens> <fail_on>
_rl_outcome_words() {
    local -n _rlo="$1" _rlr="$2"; local o="$3" on="$5"
    _rlo="${o%%$'\x1f'*}"
    _rlr="found no ${on:+${on// / or } }problem the change introduced that fails it"
    case "$_rlo" in
        pass) ;;
        unchecked) _rlo=fail; _rlr="a finding's quote could not be checked against the change" ;;
        fail) _rlr="found a ${on// / or } problem the change introduced, or raised a suspicion" ;;
        issue) _rlo=fail; _rlr="found that the issue itself is wrong: ${o#*$'\x1f'}" ;;
        *) _rlo=broken; _rlr="the records could not be read" ;;
    esac
    return 0
}
