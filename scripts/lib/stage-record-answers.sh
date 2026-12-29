#!/usr/bin/env bash
# scripts/lib/stage-record-answers.sh — a stage's answers to other stages'
# records, as the changes its own records file takes (#2677, ADR-077; decided
# with the user 2026-12-04: "not mine" takes the path "done" takes). One
# helper for every stage that answers records.
#
# A stage answers another stage's record through its take, in the record form
# (ADR-067 §5, #2678): fixed, wrong, or not-mine with a fix: line naming the
# kind that must change, kept in the answering stage's own records file. Here:
# what a stage is shown, may answer and owes (zb_stage_msg_v, the one router),
# its check's findings
# (zb_stage_findings_set, zb_stage_validator_close). Every stage that raises
# findings keeps them as records since #2679, so there is no other path.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_STAGE_RECORD_ANSWERS_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_RECORD_ANSWERS_LOADED=1
_SRA_DIR="${BASH_SOURCE[0]%/*}"
# shellcheck source=./record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "$_SRA_DIR/record-file.sh"
# shellcheck source=./record-view.sh
declare -F zb_rec_message >/dev/null 2>&1 || source "$_SRA_DIR/record-view.sh"

# The kind a stage's word for who must act names (#2677 step 4): what a finding
# or a not-mine answer keeps in its fix.
_ZB_FIX_KINDS_JQ='def fixkinds: map({"code": "change", "test": "test", "design": "design-part", "requirement": "requirement"}[.] // empty);'

# zb_msg_owed_v <var> <message> — the ids a message owes a status (its owes
# and due), space-joined, read in the shell: what its call answers, unless the
# stage's job has it answer more (ADR-067 §2).
zb_msg_owed_v() {
    local -n _zmo="$1"; local _k _l _re _o=""; local -a _zmo_a=()
    for _k in owes due; do
        _re="\"$_k\":\[([^]]*)\]"
        [[ "$2" =~ $_re ]] || continue
        _l="${BASH_REMATCH[1]//\"/}"; _o+=" ${_l//,/ }"
    done
    read -r -a _zmo_a <<< "$_o"; _zmo="${_zmo_a[*]-}"
}

# zb_stage_msg_v <msg-var> <files-var> <by> <stage-file> <own-file> [extra] — the message
# a stage's take reads its reply against, made by the one router (audit B: F1,
# F2, F29; zb_stage_message_v): what Records draws for it, every finding
# meant for it, the records of the kinds its manifest sees and its own. The
# records files are those the input index names (zb_stage_index_records_v;
# with no index, none: a stage run by hand is told so) and <own-file> (written yet or
# not), each once, into <files-var>; the stage's manifest id and sees from <manifest>; the run's
# makers and who sees each kind as the engine has them (records-seen.sh);
# [extra]: ids its own job has it judge besides (zb_stage_message_v). rc 1
# when the records cannot be read, _ZB_ABOUT_WHY naming why.
zb_stage_msg_v() {
    local -n _zsm_m="$1" _zsm_f="$2"; local _by="$3" _man="$4" _own="$5" _self="" _sees="" _mk="" _seen="" _l
    _zsm_m=""; _zsm_f=()
    declare -F zb_records_makers_run_v >/dev/null 2>&1 || source "$_SRA_DIR/records-seen.sh"
    # ADR-054: no stage file given, the one of the stage being run; no <by>,
    # that stage's id.
    if [[ -z "$_man" ]]; then
        declare -F zb_stage_file_v >/dev/null 2>&1 || source "$_SRA_DIR/item-ids.sh"
        zb_stage_file_v _man
    fi
    [[ -r "$_man" ]] || { _ZB_ABOUT_WHY="this stage's own file cannot be read"; return 1; }
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _self="${BASH_REMATCH[1]}"; break; }
    done < "$_man"
    _by="${_by:-$_self}"
    zb_manifest_kinds_v _sees "$_man" 2>/dev/null || _sees=""
    # The run's makers; not known (no template), the stage's own: it is
    # meant what it creates, as Records does.
    zb_records_makers_run_v _mk || zb_records_makers_v _mk "" "$_man"
    zb_records_seen_run_v _seen || _seen=""
    local -a _ix=()
    zb_stage_index_records_v _ix "${_own%/*}" || return 1
    # Its own file always, though not written yet: what it writes this try is
    # read against the same files.
    # Built in a name of its own, then handed over: a caller's array of any
    # name (one a helper's local shadows) gets the list.
    local -a _zsm_fl=()
    zb_stage_records_only_v _zsm_fl ${_ix[@]+"${_ix[@]}"}
    local _zo=0 _zx1
    for _zx1 in ${_zsm_fl[@]+"${_zsm_fl[@]}"}; do [[ "$_zx1" == "$_own" ]] && _zo=1; done
    (( _zo )) || _zsm_fl+=("$_own")
    _zsm_f=("${_zsm_fl[@]}")
    _ZB_ABOUT_WHY=""
    # Nothing of its own, no record of a kind it sees (compact JSON:
    # "kind":"<kind>"), nothing besides, and no finding or
    # answer in any file naming a kind it creates (compact JSON: "fix":"<kinds>")
    # or one no stage of the run creates (that goes by what it is about): nothing
    # to carry or owe, made here with no jq (ADR-065). A file that is not whole
    # JSON — empty, or not ending as it began — goes to the view, which names it.
    if [[ ! -s "$_own" && -z "${6:-}" && "$_by" =~ ^[a-z0-9_-]+$ ]]; then
        local _zc _zf _zr _zk _zx _zany=0 _cr=""
        zb_manifest_records_v _cr "$_man" creates 2>/dev/null || _cr=""
        for _zf in "${_zsm_fl[@]}"; do
            [[ "$_zf" == "$_own" ]] && continue
            _zc=""; IFS= read -r -d '' _zc < "$_zf" || true
            _zx="${_zc%"${_zc##*[![:space:]]}"}"
            [[ "$_zx" == '{"output":1,'*'}' ]] || { _zany=1; break; }
            for _zk in ${_sees//|/ }; do [[ "$_zc" == *"\"kind\":\"$_zk\""* ]] && { _zany=1; break 2; }; done
            [[ "$_zc" == *'"fix":"'* ]] || continue
            # Split once on each fix (one pass, no process): each part after
            # the first begins with that fix's kinds.
            local -a _zp=()
            IFS=$'\x1f' read -r -d '' -a _zp <<< "${_zc//\"fix\":\"/$'\x1f'}" || true
            for _zr in "${_zp[@]:1}"; do
                for _zk in ${_zr%%\"*}; do
                    [[ " $_cr " == *" $_zk "* || " $_mk " != *" $_zk:"* ]] && { _zany=1; break 3; }
                done
            done
        done
        if (( ! _zany )); then
            _zsm_m='{"from":"engine","to":"'"$_by"'","carries":[],"owes":[],"seen":{},"kinds":{},"of":{},"after":{}}'
            return 0
        fi
    fi
    _ZB_REC_ERR=""
    zb_stage_message_v _zsm_m "$_by" "${_self:-$_by}" "$_sees" "$_mk" "$_seen" "${6:-}" "${_zsm_fl[@]}" 2>/dev/null && return 0
    # The view names the file it could not read and why (_ZB_REC_ERR).
    _ZB_ABOUT_WHY="${_ZB_REC_ERR#record-file: }"
    [[ -n "$_ZB_ABOUT_WHY" ]] || zb_stage_records_bad "${_zsm_fl[@]}" || _ZB_ABOUT_WHY="the records files ${_zsm_fl[*]} cannot be read together"
    return 1
}

# zb_stage_findings_set <records> <stage> <code> <check> <fix> <findings> [keep] [was] —
# one write of a check's findings this try (#2678; the same for every stage):
# <findings> one a line, "<about ids, space separated><US><text>". Each id a
# line names is its own finding (audit A2, 2026-12-11): one no record of that
# check holds (the same claim, f_same) is made under <code>, of type own-check,
# about that id, with <fix> the kind that must change and the text its quoted
# line (a line naming no id is refused by the record library, rc 1); a closed one is
# raised anew; each open one of that check not found again is closed — unless
# [keep] (a try whose check did not run to the end: what it did not find, it did
# not look for). [was] is the check's former name: what it raised under that
# name, in records written before, is its own. Rc of the write; 0 with nothing to change.
zb_stage_findings_set() {
    local rec="$1" st="$2" code="$3" check="$4" fix="$5" items="${6:-}" keep="${7:-}" was="${8:-$4}" ops
    [[ -z "$items" && ! -s "$rec" ]] && return 0
    # Nothing to raise, and no finding of this check to close (the writer's
    # compact line names each as "check":"<check>"): no jq (ADR-065).
    if [[ -z "$items" ]]; then
        local _zfs=""; IFS= read -r -d '' _zfs < "$rec" || true
        [[ "$_zfs" == *"\"check\":\"$check\""* || "$_zfs" == *"\"check\":\"$was\""* ]] || return 0
    fi
    local -a cur=(--argjson cur 'null')
    [[ -s "$rec" ]] && cur=(--slurpfile cur "$rec")
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -nc "${cur[@]}" --arg items "$items" --arg check "$check" --arg code "$code" --arg fix "$fix" --arg keep "$keep" --arg was "$was" "$ZB_REC_JQ"'
        ([($cur // [null])[0].records[]? | objects | select(rec_isfinding and (.fields.check == $check or .fields.check == $was))]) as $have
        # What a check found is its quoted line: its words are what it saw
        # (audit A2: one same-claim key, f_same).
        | [$items | split("\n")[] | select(. != "") | split("\u001f") | (.[1:] | join(" ")) as $t
           | ((.[0] | split(" ") | map(select(. != ""))) | if length == 0 then [""] else . end)[]
           | {op: "new", kind: rec_findkind, code: $code, text: $t, fields: {type: "own-check", check: $check, quote: $t, about: ., fix: $fix}}]
          | unique_by(f_claim) as $want
        | [ ($want[] | rec_raise($have)),
            (if $keep != "" then empty else
              $have[] | select(rec_live) | . as $r | select(any($want[]; f_same([$r]) != null) | not)
              | {op: "move", id: .id, to: rec_closeto, at: .state} end) ]' 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" "$st" "$ops" > /dev/null
}

# What a check is told of a removed record one of its findings is about: it
# judges that finding, the engine never closes it (#2775, ADR-068 §6). A
# heredoc, so the plain-words lint reads it (tests/model-facing-sources.txt).
# shellcheck disable=SC2034  # read by the checks' prompts
IFS= read -r -d '' ZB_CHECK_GONE_RULE <<'EOF' || true
A record shown as removed is to be judged because a finding of yours is about it. The finding stands only if removing the record left the problem in place: then raise it again. Otherwise answer <its id>: holds, and the finding is closed.
EOF
ZB_CHECK_GONE_RULE="${ZB_CHECK_GONE_RULE%$'\n'}"

# zb_stage_validator_close <records> <stage> <check-prefix> <raised-json> [judged] [left] [kept] —
# after a validator's take (#2678; the same for every stage): each open finding
# of the stage whose check starts with <check-prefix>, about a record it judged
# ([judged]: their ids; all when none is given), and whose claim the validator
# did not raise again (<raised-json>: [{about, check, claim}]; f_claim) is closed — the validator closes
# its own (ADR-077 step 8). One about a record its reply left unanswered ([left]:
# their ids) stands: saying nothing of a record is no verdict on it (#2775).
# One the check judged as kept unchecked ([kept]: their ids) is its answer's to
# move, never closed for not being raised again (ADR-077 §9).
# Rc of the write; 0 with nothing to change.
zb_stage_validator_close() {
    local ops _zvc=""
    [[ -s "$1" ]] || return 0
    # A file that names no check of this prefix holds none of its findings: no jq (ADR-065).
    IFS= read -r -d '' _zvc < "$1" || true
    [[ "$_zvc" == *"\"check\":\"$3"* ]] || return 0
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -c --arg cp "$3" --argjson raised "${4:-[]}" --arg judged " ${5:-} " --arg left " ${6:-} " --arg kept " ${7:-} " "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and rec_live and ((.fields.check // "") | startswith($cp)))
        | .id as $i | select($kept | contains(" \($i) ") | not)
        | . as $r | ($r | f_about[0] // "") as $ab | ($r | f_claim) as $cl | select(any($raised[]; .claim == $cl) | not)
        | select($judged == "  " or ($judged | contains(" \($ab) ")))
        | select($left | contains(" \($ab) ") | not)
        | {op: "move", id, to: rec_closeto, at: .state}]' "$1" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$1" "$2" "$ops" > /dev/null
}

# zb_stage_validator_judged <records> <stage> <check-prefix> <raised-json> <about-file>… —
# after a validator's take (#2678; the same for every stage): each open finding
# of the stage whose check starts with <check-prefix> and whose claim the
# validator raised this take (<raised-json>: [{about, check, claim}]) records, in its judged
# field, the stamp of the latest change of the record it is about (found in
# <records> or an <about-file>), so it stands as that record's judgement until
# the record changes (rec_held). Rc of the write; 0 with nothing to change.
zb_stage_validator_judged() {
    local rec="$1" st="$2" cp="$3" raised="${4:-[]}" ops
    shift 4
    [[ -s "$rec" && "$raised" != "[]" ]] || return 0
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -sc --arg cp "$cp" --argjson raised "$raised" "$ZB_REC_JQ"'
        .[0] as $d0 | ([.[1:][] | .records[]?] + .[0].records) as $all
        | [.[0].records[]? | select(rec_isfinding and rec_live and ((.fields.check // "") | startswith($cp)))
          | . as $f | ($f | f_about[0] // "") as $ab | ($f | f_claim) as $cl | select(any($raised[]; .claim == $cl))
          | ([$all[] | select(.id == $ab) | rec_lastmove][0] // "") as $lm
          # The stage'"'"'s latest answer to it, which this check was shown (ADR-067 §7).
          | (([$d0.answers[]? | select(.id == $f.id and .by == $d0.by)] | last) | if . == null then "" else "\(.state)|\(.text)" end) as $ak
          | (if $lm != "" and ($f.fields.judged // "") != $lm then {op: "field", id: .id, field: "judged", value: $lm} else empty end),
            (if $ak != "" and ($f.fields.answered // "") != $ak then {op: "field", id: .id, field: "answered", value: $ak} else empty end)]' "$rec" "$@" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" || -z "$ops" ]] && return 0
    zb_rec_apply "$rec" "$st" "$ops" > /dev/null
}

# What a finding whose writer names no record is about (audit D5/F22, never
# none): the quoted file's records (its changes, or its test), else the issue's
# current texts. zb_stage_about_load loads the readers that say so (ADR-077:
# which files a change or a test is about, and which issue texts are current,
# are their makers' to say) and sets ZB_ABOUT_MAP_JQ: `about_map` over a list
# of records files' contents gives {files: {<file>: ids}, itx: ids}. A hook
# computes it in the jq it already runs, the files given after its reply
# (ADR-065: no process of its own).
zb_stage_about_load() {
    declare -F zb_reader_load >/dev/null 2>&1 || source "$_SRA_DIR/stage-readers.sh"
    zb_reader_load change && zb_reader_load test && zb_reader_load issue-text || return 1
    # shellcheck disable=SC2034  # read by the hooks that take it
    ZB_ABOUT_MAP_JQ="$ZB_CHANGE_JQ$ZB_TEST_JQ$ZB_ISSUE_TEXT_JQ"'def about_map: [.[] | objects | (.records // [])[]? | objects] as $all
        | {files: ([$all[] | select((ch or ts) and .state != "removed") | .id as $i | (if ch then ch_files else [ts_file | select(. != "")] end)[] | {f: ., i: $i}]
                    | group_by(.f) | map({key: .[0].f, value: (map(.i) | unique)}) | from_entries),
           itx: [$all[] | select(it_current) | .id], itr: [$all[] | select(it_current)]};'
}

# zb_stage_records_only_v <var> [file...] — the <file>s that are there, each
# once (an index and a folder can name one twice). No process.
zb_stage_records_only_v() {
    local -n _zro="$1"; shift; local _f; local -A _zrs=()
    _zro=()
    for _f in "$@"; do
        [[ -n "$_f" && -e "$_f" && -z "${_zrs[$_f]:-}" ]] && { _zrs[$_f]=1; _zro+=("$_f"); }
    done
    return 0
}

# zb_stage_index_records_v <var> [dir...] — the records files the input index
# names: the one output file of each stage that creates records, handed on by the
# dispatch a path a line (ZBUILD_STAGE_RECORDS), each once; a file the index
# does not list does not exist for the stage. With no index and no list (a
# stage run by hand), no records, said on stderr: never the folders (D-3,
# decided with the user 2026-12-15). An index handed on without its list, or a list with no
# index (the engine could not write it), is rc 1, _ZB_ABOUT_WHY saying so:
# never read as no records, nor from the folders. No process (ADR-065).
zb_stage_index_records_v() {
    local -n _zir="$1"; shift; local _l
    local -a _zic=()
    _zir=()
    if [[ -n "${ZBUILD_STAGE_INPUTS:-}" && -s "$ZBUILD_STAGE_INPUTS" ]]; then
        [[ -n "${ZBUILD_STAGE_RECORDS+x}" ]] || { _ZB_ABOUT_WHY="the input index came without its records files"; return 1; }
        while IFS= read -r _l; do [[ -n "$_l" ]] && _zic+=("$_l"); done <<< "${ZBUILD_STAGE_RECORDS:-}"
    elif [[ -n "${ZBUILD_STAGE_RECORDS+x}" ]]; then
        # Dispatched (the list is handed on, empty or not) with no index: the
        # engine could not write it. Never the folders: a file the index does
        # not list does not exist for the stage.
        _ZB_ABOUT_WHY="the engine wrote no input index for this stage: its records files cannot be known"; return 1
    else
        printf 'record-file: no input index was handed on (a stage run by hand): no records are read\n' >&2
    fi
    zb_stage_records_only_v _zir ${_zic[@]+"${_zic[@]}"}
}

# zb_stage_records_bad <file...> — after a jq over records files failed: the
# one it cannot read, named in _ZB_ABOUT_WHY, never read as "about nothing".
# rc 1, _ZB_ABOUT_WHY empty, when each reads: the failure was not theirs.
zb_stage_records_bad() {
    local _f
    _ZB_ABOUT_WHY=""
    for _f in "$@"; do jq -e 'objects' "$_f" >/dev/null 2>&1 || { _ZB_ABOUT_WHY="the records file $_f cannot be read"; return 0; }; done
    return 1
}
