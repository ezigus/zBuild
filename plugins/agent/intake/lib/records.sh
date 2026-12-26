#!/usr/bin/env bash
# plugins/agent/intake/lib/records.sh — what an edit of the issue does to
# intake's requirements (#2678 R1, ADR-077 §2 §4 §7, ADR-069 §2; decided with
# the user 2026-12-06), and intake's status on the issue's texts.
#
# The issue's texts are hydrate's issue-text records (audit D2/D3, decided with
# the user 2026-12-14): each version of the body, split into parts. Each
# requirement names the parts it came from (its source, `<text id>:<part>`).
# After an edit, one whose words are still in the issue is left as it is (its
# statuses still count); one whose words are gone is moved to rejudge, for the
# writing call to judge again: intake moves it itself, since only the raiser
# changes its record. Once its calls are done, intake states holds on each
# current text, so the loop waits on it again only when the text changes.
# Intake's models write every other change, in the reply form (reply.sh):
# nothing here turns text into records.
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZBUILD_INTAKE_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-file.sh"
# The issue-text kind is hydrate's: its reader (audit D2/D3).
# shellcheck source=../../../../scripts/lib/stage-readers.sh
declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"
declare -p ZB_ISSUE_TEXT_JQ >/dev/null 2>&1 || zb_reader_load issue-text

# _ireq_rejudge_write <file> <texts_file> — each open requirement in <file>
# set against the issue's texts in <texts_file> (hydrate's records) in one
# write (above): one whose words are gone is moved to rejudge, its source
# pointed at the parts in the same places of the current text. Rc of the write
# (2: a file that cannot be used; 3: the texts or jq).
_ireq_rejudge_write() {
    local file="$1" texts="${2:-}" ops
    local -a cur=(--argjson cur '[]')
    if [[ -e "$file" ]]; then
        # A file that cannot be read as one is the library's to name.
        [[ -f "$file" && -s "$file" ]] || { zb_rec_apply "$file" intake "[]" > /dev/null; return; }
        cur=(--slurpfile cur "$file")
    fi
    [[ -n "$texts" && -f "$texts" ]] || return 3
    ops="$(jq -nc "${cur[@]}" --slurpfile tf "$texts" "$ZB_ISSUE_TEXT_JQ"'
        ([$tf[0].records[]? | objects | select(it_text)]) as $itx
        | ([$itx[] | select(.state == "current")] | first // null) as $now
        # Every text a part ref may name, old or new: its parts by id.
        | ([$itx[] | {key: .id, value: (.fields.parts // [])}] | from_entries) as $parts
        # The parts of the text now, in order: {ref, words}.
        | [if $now != null then ($now | . as $t | range(0; $t.fields.parts | length) | {ref: "\($t.id):\(. + 1)", words: $t.fields.parts[.]}) else empty end] as $nowp
        | def words($ref): ($ref | capture("^(?<t>.+):(?<p>[0-9]+)$")) as $c | ($parts[$c.t] // [])[($c.p | tonumber) - 1];
          def renow($ref): words($ref) as $w | if $w == null then null else [$nowp[] | select(.words == $w) | .ref][0] end;
        [$cur[0].records[]? | objects | select(.kind == "requirement" and .state == "open" and ((.fields.source // []) | length) > 0)
          | . as $r | [($r.fields.source)[] | renow(.)] as $ns
          | if any($ns[]; . == null) then {op: "move", id: $r.id, to: "rejudge"},
              (if $now != null then
                 [($r.fields.source)[] | (capture(":(?<p>[0-9]+)$").p | tonumber) as $k
                  | if $k <= ($now.fields.parts | length) then "\($now.id):\($k)" else "\($now.id):1" end] | unique as $pos
                 | if $pos != $r.fields.source then {op: "field", id: $r.id, field: "source", value: $pos} else empty end
               else empty end)
            else empty end]' 2>/dev/null)" \
        || { local _r=0; [[ -e "$file" ]] && { zb_rec_apply "$file" intake "[]" > /dev/null || _r=$?; }; (( _r )) && return "$_r"; return 3; }
    # Nothing to change: the file is still this run's (made, when it was not).
    [[ "$ops" == "[]" && -f "$file" ]] && { touch "$file"; return 0; }
    zb_rec_apply "$file" intake "$ops" > /dev/null
}

# _ireq_texts_hold <file> <texts_file> — intake's status on each current issue
# text it has not yet stated one on: holds (it took the text in). A text's id
# is never given new words (an edit is a new text), so one stated stays. rc 1,
# intake broken, when the write is refused.
_ireq_texts_hold() {
    local file="$1" texts="${2:-}" ids msg id rc=0 err
    local -a mf=(--argjson mf '[{}]')
    [[ -n "$texts" && -f "$texts" ]] || return 0
    [[ -s "$file" ]] && mf=(--slurpfile mf "$file")
    ids="$(jq -rn --slurpfile tf "$texts" "${mf[@]}" "$ZB_ISSUE_TEXT_JQ"'
        ([$mf[0].answers[]? | select(it_held) | .id]) as $held
        | [$tf[0].records[]? | select(it_current) | .id | select(. as $i | $held | index([$i]) | not)] | join(" ")' 2>/dev/null)" || ids=""
    [[ -n "${ids// }" ]] || return 0
    msg="$(zb_rec_message engine intake "$ids" "" "$file" "$texts" 2>/dev/null)" || { _ireq_broken 2 "$file" "the issue's texts could not be read ($texts)"; return 1; }
    for id in $ids; do
        rc=0; err="$(zb_rec_answer "$file" intake "$msg" "$id" holds "the issue's text, taken in" 2>&1 > /dev/null)" || rc=$?
        (( rc == 0 )) || { _ireq_broken "$rc" "$file" "$err"; return 1; }
    done
    return 0
}

# _ireq_records_apply <file> <ops> — one write of intake's changes; a write
# that fails ends intake broken, in the library's words (zb_rec_status_line):
# _INTAKE_REQ_OUTCOME and _INTAKE_REQ_WHY set, rc 1. The library's message is
# taken from its stderr, its ids on stdout dropped.
_ireq_records_apply() {
    local rc=0 msg
    msg="$(zb_rec_apply "$1" intake "$2" 2>&1 > /dev/null)" || rc=$?
    (( rc == 0 )) && return 0
    _ireq_broken "$rc" "$1" "$msg"
    return 1
}

# _ireq_broken <rc> <file> <library message> — intake ends broken, in the
# library's words.
_ireq_broken() {
    declare -F zb_rec_status_line >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
    _INTAKE_REQ_OUTCOME=broken
    _INTAKE_REQ_WHY="$(zb_rec_status_line "$1" "$2" intake "$3")"
    [[ -n "$_INTAKE_REQ_WHY" ]] || _INTAKE_REQ_WHY="its records could not be written (rc $1)"
}
