#!/usr/bin/env bash
# scripts/lib/stage-record-answers.sh — a stage's answers to other stages'
# records, as the changes its own records file takes (#2677, ADR-077; decided
# with the user 2026-12-04: "not mine" takes the path "done" takes). One
# helper for every stage that answers records.
#
# A stage answers another stage's record through its take, in the record form
# (ADR-077 §8, #2678): fixed, wrong, or not-mine with a kinds: line naming the
# kind that must change, kept in the answering stage's own records file. Here:
# the findings routed to a stage (zb_stage_routed_v), its check's findings
# (zb_stage_findings_set, zb_stage_validator_close), and — until #2679 moves
# issue-acceptance and the lenses — its answers to their findings, which keep
# no records yet (zb_stage_judge_answers_take).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_STAGE_RECORD_ANSWERS_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_RECORD_ANSWERS_LOADED=1
_SRA_DIR="${BASH_SOURCE[0]%/*}"
# shellcheck source=./record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "$_SRA_DIR/record-file.sh"
# shellcheck source=./record-view.sh
declare -F zb_rec_message >/dev/null 2>&1 || source "$_SRA_DIR/record-view.sh"
# shellcheck source=./stage-answers.sh
declare -F zb_answer_kind_v >/dev/null 2>&1 || source "$_SRA_DIR/stage-answers.sh"

# The kind a stage's word for who must act names (#2677 step 4): what a finding
# or a not-mine answer keeps in its kinds.
_ZB_FIX_KINDS_JQ='def fixkinds: map({"code": "change", "test": "test", "design": "design-part", "requirement": "requirement"}[.] // empty);'

# zb_stage_is_record <artifact_dir> <stage> <id> — rc 0 when another stage's
# records file there holds <id> (read by the shell; the library writes them
# compact).
zb_stage_is_record() {
    local f c
    for f in "${1%/}"/*-records.json; do
        [[ -f "$f" && "${f##*/}" != "$2-records.json" ]] || continue
        c=""; IFS= read -r -d '' c < "$f" || true
        [[ "$c" == *"\"id\":\"$3\""* ]] && return 0
    done
    return 1
}

# zb_stage_routed_v <ids-var> <files-array-var> <artifact_dir> <stage> <kinds>
# <prefix> [owes-var] — the findings other stages raised that are <stage>'s to answer
# (ADR-077 §4, decided with the user 2026-12-05): open in another stage's
# records file there, and about a record of <stage>'s (an id with its <prefix>)
# or, when about none of its records, naming one of <kinds> (the kinds it
# creates, space separated) among those that must change. <ids-var> gets their
# ids, space separated; each file that holds one is added to <files-array-var>.
# [owes-var] gets those <stage> owes an answer (ADR-068 §6): each with no answer
# of <stage>'s that is current (given after the finding's latest change, in
# <stage>'s own records file). One jq for every file; rc 0 always.
zb_stage_routed_v() {
    local -n _zsr_i="$1" _zsr_f="$2"; local art="${3%/}" st="$4" kinds="$5" px="$6" f out id fl lm own="{}"
    local _zsr_dummy=""; [[ -n "${7:-}" ]] || set -- "$@" _zsr_dummy
    local -n _zsr_o="$7"
    local -a fs=()
    _zsr_i="" _zsr_o=""
    # Only a file that holds a finding can route one: read in bash, so a run
    # whose records hold none costs no jq (ADR-065; records files are compact JSON).
    local _c
    for f in "$art"/*-records.json; do
        [[ -f "$f" && "${f##*/}" != "$st-records.json" ]] || continue
        _c=""; IFS= read -r -d '' _c < "$f" || true
        _c="${_c%"${_c##*[![:space:]]}"}"
        # A finding, or a file not whole (not a records object's start and end): jq reads it, and names a bad one.
        [[ "$_c" == *'"kind":"finding"'* || "$_c" != '{"schema":'* || "$_c" != *'}' ]] && fs+=("$f")
    done
    (( ${#fs[@]} )) || return 0
    # <stage>'s latest answer to each record, with the change it saw.
    [[ -s "$art/$st-records.json" ]] && own="$(jq -c --arg st "$st" '[.answers[]? | select(.by == $st)] | group_by(.id) | map({key: .[0].id, value: (last | .after)}) | from_entries' "$art/$st-records.json" 2>/dev/null)"
    [[ -n "$own" ]] || own="{}"
    local prog="$ZB_REC_JQ"'
        ($kinds | split(" ") | map(select(. != ""))) as $k
        | input_filename as $fn
        | [.records[]? | objects | select(.kind == "finding" and (.state == "open" or .state == "confirmed"))
            | select(((.fields.about // []) | any(startswith($px)))
                     or (((.fields.about // []) | length) == 0 and ((.fields.kinds // []) | any(. as $x | $k | index($x)))))
            | "\($fn)\u001f\(.id)\u001f\(if ($own[.id] // "") == rec_lastmove then "" else "owed" end)"] | .[]'
    # One jq for every file; one that cannot be read hides no other's findings:
    # each is read alone, and the bad one named (only when one is bad).
    if ! out="$(jq -r --arg px "$px" --arg kinds "$kinds" --argjson own "$own" "$prog" "${fs[@]}" 2>/dev/null)"; then
        local o1; out=""
        for f in "${fs[@]}"; do
            if o1="$(jq -r --arg px "$px" --arg kinds "$kinds" --argjson own "$own" "$prog" "$f" 2>/dev/null)"; then out+="$o1"$'\n'
            else printf 'zb_stage_routed_v: %s is not a records file: its findings are not shown\n' "$f" >&2; fi
        done
    fi
    while IFS=$'\x1f' read -r fl id lm; do
        [[ -n "$id" ]] || continue
        _zsr_i+="${_zsr_i:+ }$id"
        [[ " ${_zsr_f[*]-} " == *" $fl "* ]] || _zsr_f+=("$fl")
        [[ -n "$lm" ]] && _zsr_o+="${_zsr_o:+ }$id"
    done <<< "$out"
    return 0
}

# zb_stage_findings_set <records> <stage> <code> <check> <kinds> <findings> [keep] —
# one write of a check's findings this try (#2678; the same for every stage):
# <findings> one a line, "<about id or empty><US><text>". A finding no record
# of that check holds (by its text) is made under <code>, of type own-check,
# naming <kinds> (space separated) and the record it is about; a closed one is
# reopened; each open one of that check not found again is closed — unless
# [keep] (a try whose check did not run to the end: what it did not find, it did
# not look for). Rc of the write; 0 with nothing to change.
zb_stage_findings_set() {
    local rec="$1" st="$2" code="$3" check="$4" kinds="$5" items="${6:-}" keep="${7:-}" ops
    [[ -z "$items" && ! -s "$rec" ]] && return 0
    # Nothing to raise, and no finding of this check to close (the writer's
    # compact line names each as "check":"<check>"): no jq (ADR-065).
    if [[ -z "$items" ]]; then
        local _zfs=""; IFS= read -r -d '' _zfs < "$rec" || true
        [[ "$_zfs" == *"\"check\":\"$check\""* ]] || return 0
    fi
    local -a cur=(--argjson cur 'null')
    [[ -s "$rec" ]] && cur=(--slurpfile cur "$rec")
    ops="$(jq -nc "${cur[@]}" --arg items "$items" --arg check "$check" --arg code "$code" --arg kinds "$kinds" --arg keep "$keep" '
        ($kinds | split(" ") | map(select(. != ""))) as $k
        | ([($cur // [null])[0].records[]? | objects | select(.kind == "finding" and .fields.check == $check)]) as $have
        | ($have | map({key: .text, value: .}) | from_entries) as $by
        | [$items | split("\n")[] | select(. != "") | split("\u001f") | {about: .[0], text: (.[1:] | join(" "))}] | unique_by(.text) as $want
        | [ ($want[] | . as $w | $by[$w.text] as $r
              | if $r == null then {op: "new", kind: "finding", code: $code, text: $w.text,
                                    fields: ({type: "own-check", check: $check, kinds: $k} + (if $w.about != "" then {about: [$w.about]} else {} end))}
                elif ($r.state == "closed" or $r.state == "overturned") then {op: "move", id: $r.id, to: "open", at: $r.state}
                else empty end),
            (if $keep != "" then empty else
              $have[] | select(.state == "open" or .state == "confirmed") | . as $r | select(any($want[]; .text == $r.text) | not)
              | {op: "move", id: .id, to: "closed", at: .state} end) ]' 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" "$st" "$ops" > /dev/null
}

# zb_stage_validator_close <records> <stage> <check-prefix> <raised-json> [judged] —
# after a validator's take (#2678; the same for every stage): each open finding
# of the stage whose check starts with <check-prefix>, about a record it judged
# ([judged]: their ids; all when none is given), and that the validator did not
# raise again (<raised-json>: [{about, check}]) is closed — the validator closes
# its own (ADR-077 step 8). Rc of the write; 0 with nothing to change.
zb_stage_validator_close() {
    local ops _zvc=""
    [[ -s "$1" ]] || return 0
    # A file that names no check of this prefix holds none of its findings: no jq (ADR-065).
    IFS= read -r -d '' _zvc < "$1" || true
    [[ "$_zvc" == *"\"check\":\"$3"* ]] || return 0
    ops="$(jq -c --arg cp "$3" --argjson raised "${4:-[]}" --arg judged " ${5:-} " '[.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and ((.fields.check // "") | startswith($cp)))
        | . as $r | select(any($raised[]; .about == ($r.fields.about[0] // "") and .check == $r.fields.check) | not)
        | select($judged == "  " or ($judged | contains(" \($r.fields.about[0] // "") ")))
        | {op: "move", id, to: "closed", at: .state}]' "$1" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$1" "$2" "$ops" > /dev/null
}

# zb_stage_validator_judged <records> <stage> <check-prefix> <raised-json> <about-file>… —
# after a validator's take (#2678; the same for every stage): each open finding
# of the stage whose check starts with <check-prefix> and that the validator
# raised this take (<raised-json>: [{about, check}]) records, in its judged
# field, the stamp of the latest change of the record it is about (found in
# <records> or an <about-file>), so it stands as that record's judgement until
# the record changes (rec_held). Rc of the write; 0 with nothing to change.
zb_stage_validator_judged() {
    local rec="$1" st="$2" cp="$3" raised="${4:-[]}" ops
    shift 4
    [[ -s "$rec" && "$raised" != "[]" ]] || return 0
    ops="$(jq -sc --arg cp "$cp" --argjson raised "$raised" "$ZB_REC_JQ"'
        .[0] as $d0 | ([.[1:][] | .records[]?] + .[0].records) as $all
        | [.[0].records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and ((.fields.check // "") | startswith($cp)))
          | . as $f | select(any($raised[]; .about == ($f.fields.about[0] // "") and .check == $f.fields.check))
          | ([$all[] | select(.id == ($f.fields.about[0] // "")) | rec_lastmove][0] // "") as $lm
          # The stage'"'"'s latest answer to it, which this check was shown (ADR-072 §5).
          | (([$d0.answers[]? | select(.id == $f.id and .by == $d0.by)] | last) | if . == null then "" else "\(.state)|\(.text)" end) as $ak
          | (if $lm != "" and ($f.fields.judged // "") != $lm then {op: "field", id: .id, field: "judged", value: $lm} else empty end),
            (if $ak != "" and ($f.fields.answered // "") != $ak then {op: "field", id: .id, field: "answered", value: $ak} else empty end)]' "$rec" "$@" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" || -z "$ops" ]] && return 0
    zb_rec_apply "$rec" "$st" "$ops" > /dev/null
}

# ─── Answers to the findings of stages that keep no records yet ──────────────
# Issue-acceptance and the lenses keep their findings in their results until
# #2679 makes them records. A stage answers one in the one reply form, by its
# id (<id>: fixed|wrong|not-mine — why); the answer is not a record of the
# answering stage's: it goes in its result's data.answers, where that stage's
# check reads it (judge_answers_to, ADR-068 §6). Removed with #2679.

# zb_stage_judge_ids_v <var> <artifact_dir> — the ids of the findings earlier
# results hold (data.findings[].id), space separated. One jq.
zb_stage_judge_ids_v() {
    local -n _zsj="$1"; local -a fs=(); local f _b
    _zsj=""
    # Only a result that names findings and ids can hold one: the jq runs only
    # when one does (ADR-065).
    for f in "${2%/}"/*.json; do
        [[ -f "$f" && "$f" != *-records.json ]] || continue
        _b=""; IFS= read -r -d '' _b < "$f" || true
        [[ "$_b" == *'"findings"'* && "$_b" == *'"id"'* ]] && fs+=("$f")
    done
    (( ${#fs[@]} )) || return 0
    local prog='[inputs | (.data.findings // [])[]? | objects | .id? | strings] | unique | join(" ")' o1
    if ! _zsj="$(jq -rn "$prog" "${fs[@]}" 2>/dev/null)"; then
        _zsj=""
        for f in "${fs[@]}"; do
            if o1="$(jq -rn "$prog" "$f" 2>/dev/null)"; then _zsj+="${_zsj:+ }$o1"
            else printf 'zb_stage_judge_ids_v: %s cannot be read: its findings are not shown\n' "$f" >&2; fi
        done
    fi
    return 0
}

# zb_stage_judge_answers_take <reply> <ids> <file> — prints <reply> without its
# answers to <ids>; each is appended to <file> as "<id>: done|wrong|not mine —
# <why>" (its "| " lines joined), in the words that check reads. A kinds: line
# under an answer is its own. A reply that held only such answers is printed as
# LOOP_COMPLETE. A not mine naming a kind is handed to the stages that fix it
# (_zb_stage_judge_route).
zb_stage_judge_answers_take() {
    local _zja_ids=" $2 " _zja_file="$3" _zja_l _zja_cur="" _zja_rest="" _zja_w _zja_n=0 _zja_id="" _zja_route="" _zja_k="" _zja_v
    # A judge's id is <code>-<n>, its code 3 to 24 capitals or digits (zb_finding_code_v).
    local _zja_re='^([A-Z][A-Z0-9]{2,23}-[0-9]+):[[:space:]]*(fixed|wrong|not-mine|not mine)[[:space:]]*(—|–|--?)[[:space:]]*(.*)$'
    while IFS= read -r _zja_l || [[ -n "$_zja_l" ]]; do
        if [[ -n "$_zja_cur" && "$_zja_l" == "| "* ]]; then _zja_cur+=" ${_zja_l#| }"; continue; fi
        # The lines an answer may hold (ADR-077 §8), in any case: kinds: hands a
        # not mine on; why, accepted if and quote are kept with the answer.
        if [[ -n "$_zja_cur" && "${_zja_l,,}" =~ ^kinds:[[:space:]]*(.+)$ ]]; then
            [[ "$_zja_cur" == *": not mine — "* ]] && _zja_k+="${BASH_REMATCH[1]}"
            continue
        fi
        if [[ -n "$_zja_cur" && "${_zja_l,,}" =~ ^(why|accepted[\ _]if|quote):[[:space:]]*(.*)$ ]]; then
            _zja_v="${_zja_l#*:}"; _zja_v="${_zja_v#"${_zja_v%%[![:space:]]*}"}"
            _zja_cur+=" — ${BASH_REMATCH[1]}: $_zja_v"
            continue
        fi
        if [[ -n "$_zja_cur" ]]; then
            [[ -n "$_zja_k" ]] && _zja_route+="$_zja_id"$'\t'"$_zja_k"$'\t'"${_zja_cur#*: not mine — }"$'\n'
            printf '%s\n' "$_zja_cur" >> "$_zja_file"
        fi
        _zja_cur=""; _zja_k=""
        if [[ "$_zja_l" =~ $_zja_re && "$_zja_ids" == *" ${BASH_REMATCH[1]} "* ]]; then
            _zja_w="${BASH_REMATCH[2]}"; [[ "$_zja_w" == fixed ]] && _zja_w="done"; [[ "$_zja_w" == not-mine ]] && _zja_w="not mine"
            _zja_id="${BASH_REMATCH[1]}"; _zja_cur="$_zja_id: $_zja_w — ${BASH_REMATCH[4]}"; _zja_n=$((_zja_n + 1)); continue
        fi
        _zja_rest+="$_zja_l"$'\n'
    done <<< "$1"
    if [[ -n "$_zja_cur" ]]; then
        [[ -n "$_zja_k" ]] && _zja_route+="$_zja_id"$'\t'"$_zja_k"$'\t'"${_zja_cur#*: not mine — }"$'\n'
        printf '%s\n' "$_zja_cur" >> "$_zja_file"
    fi
    # A try that answers none of them hands nothing on: an earlier try's
    # hand-off goes too (the engine clears them only before its first try).
    _zb_stage_judge_route "$_zja_file" "$_zja_route"
    # A reply that was only such answers raises nothing more; an empty one stays empty.
    (( _zja_n == 0 )) && { printf '%s' "$1"; return 0; }
    [[ -n "${_zja_rest//[[:space:]]/}" ]] || _zja_rest="LOOP_COMPLETE"
    printf '%s' "$_zja_rest"
}

# _zb_stage_judge_route <answers-file> <routes> — the not mine answers of this
# reply that name a kind ("<id><TAB><kinds><TAB><why>" a line), handed on as
# build's build-tests output did before records (ADR-068 §6): each to the
# answering stage's output on that kind's findings topic (test → test-findings,
# change → code-findings, design-part → design-findings; stage_findings_route,
# <dir>/<stage>-<word>-result.json beside <answers-file>), holding the finding,
# its text read from its stage's result, and the answer. A reply with none
# removes those of an earlier try. One jq for the texts.
_zb_stage_judge_route() {
    local dir="${1%/*}" name="${1##*/}" id k why lines="" t
    name="${name%-judge-answers.txt}"
    declare -F stage_findings_route >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-summary.sh" 2>/dev/null || return 0
    local -A txt=()
    if [[ -n "$2" ]]; then
        local -a fs=(); local f
        for f in "$dir"/*.json; do [[ -f "$f" && "$f" != *-records.json ]] && fs+=("$f"); done
        while IFS=$'\t' read -r id t; do [[ -n "$id" ]] && txt[$id]="$t"; done < <(jq -rn \
            '[inputs | (.stage // "") as $s | (.data.findings // [])[]? | objects | select(.id | type == "string")
              | "\(.id)\t\(.text | tostring | gsub("[\\t\\n]"; " "))"] | .[]' ${fs[@]+"${fs[@]}"} 2>/dev/null)
    fi
    while IFS=$'\t' read -r id k why; do
        [[ -n "$id" ]] || continue
        for t in ${k//,/ }; do
            case "$t" in
                test) t="test-findings" ;; change) t="code-findings" ;; design-part) t="design-findings" ;; *) continue ;;
            esac
            lines+="$t"$'\t'"$id: ${txt[$id]:-(its text is not kept)} — $name answered not mine: $why"$'\n'
        done
    done <<< "$2"
    stage_findings_route "$dir" "$name" code-findings <<< "$lines" > /dev/null
}

# zb_stage_judge_answers_json_v <var> <file> — the answers <file> holds as a
# JSON array of strings, the latest for each id.
zb_stage_judge_answers_json_v() {
    local -n _zsjj="$1"; _zsjj="[]"
    [[ -s "$2" ]] || return 0
    _zsjj="$(jq -Rnc '[inputs | select(length > 0)] | reverse | unique_by(split(":")[0]) | sort' 2>/dev/null < "$2")" || _zsjj="[]"
}
