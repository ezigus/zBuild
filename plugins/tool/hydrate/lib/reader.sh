#!/usr/bin/env bash
# plugins/tool/hydrate/lib/reader.sh — the issue's texts, read by their fields:
# hydrate's reader for the issue-text kind, declared in its stage file and
# handed by the engine to every stage (zb_reader_load; audit D2/D3: the texts
# are hydrate's, 2026-12-14; was intake's). Every other stage reads these
# records through it, never a copy of its own.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_HYDRATE_READER_LOADED:-}" ]] && return 0
_ZB_HYDRATE_READER_LOADED=1

# As jq definitions another stage puts in its own program (no process of its
# own): it_text an issue-text record; it_current the issue text in force;
# it_words, of a records file, the issue's words (the current text's parts);
# it_held, among answers, a status holds on one; it_about($q), of a list of records,
# the id of the current issue text whose latest words or parts hold $q (spaces
# aside), else the first current one: what a question quoting $q is about
# (audit A2: a finding is about one record).
# shellcheck disable=SC2034  # read by other stages, after zb_reader_load
ZB_ISSUE_TEXT_JQ='def it_text: .kind == "issue-text";
def it_current: it_text and .state == "current";
def it_held: it_text and .state == "holds";
def it_words: [.records[]? | objects | select(it_current)][0].fields.parts // [] | map(tostring) | join("\n\n");
def it_about($q): ($q | tostring | sub("^[a-z]+(-[a-z]+)*:\\s+"; "") | gsub("\\s+"; " ")) as $w | [.[]? | objects | select(it_current)] as $c
  | (([$c[] | select(((([.history[]? | .text // empty] | last) // .text | tostring) + " " + ((.fields.parts // []) | map(tostring) | join(" ")))
        | gsub("\\s+"; " ") | contains($w))][0]) // $c[0]) | .id;
'

# The records file that holds the issue's current text: found by what it
# holds, never by hydrate's file names (ADR-067 §1). Rc 1 when none does.
earlier_issue_texts_file() { earlier_output_with_json '(.output == 1) and ((.records // []) | any(.kind == "issue-text" and .state == "current"))' "$@"; }

# The issue's words, as every stage that reads the issue is shown them (#2680:
# no stage keeps a copy, decided with the user 2026-12-16): the current text's
# parts — for an issue its title first — a blank line between.
# Rc 1 when there are none: an empty text is no issue text.
earlier_issue_text_in() {
    [[ -n "${1:-}" && -r "$1" ]] || return 1
    local _eiw; _eiw="$(jq -r "$ZB_ISSUE_TEXT_JQ"'it_words' "$1" 2>/dev/null)" && [[ -n "${_eiw//[[:space:]]/}" ]] || return 1
    printf '%s\n' "$_eiw"
}
# earlier_issue_text [dir...] — the same, of the records file found by what it holds.
earlier_issue_text() { local f; f="$(earlier_issue_texts_file "$@")" || return 1; earlier_issue_text_in "$f"; }

# earlier_issue_read_v <issue_var> <goal_var> <texts_var> <stand_in_var> [dir...]
# — the issue this run read: only when hydrate's result says it read it
# (data.issue_read) or stood in for it on an offline smoke run
# (data.placeholder: that is the goal, <stand_in_var> 1 — never a text an
# earlier run kept). Read, from hydrate's records: {title, body} (the current text's first
# part, the rest joined), the goal it makes (its words, earlier_issue_text_in)
# and the records file. Rc 1 when neither is found.
earlier_issue_read_v() {
    local -n _eir="$1" _eig="$2" _eit="$3" _eip="$4"; shift 4
    local _eif="" _eio
    _eir=""; _eig=""; _eit=""; _eip=""
    # This run's hydrate result: it read the issue (issue_read), or stood in for
    # it. Neither (its read failed): rc 1, never an earlier run's text (#1804).
    _eo_json_matches_v _eif first '.data.issue_read == true or ((.data.placeholder | type) == "string" and (.data.placeholder | length) > 0)' "$@"
    [[ -n "$_eif" ]] || return 1
    # One jq over that result and the records file hydrate keeps beside it (its
    # own file, named only here): the stand-in, or the current text (ADR-065).
    local _eitf="${_eif%/*}/hydrate-output.json"
    [[ -s "$_eitf" ]] || _eitf=/dev/null
    _eio="$(jq -nj --slurpfile r "$_eif" --slurpfile t "$_eitf" "$ZB_ISSUE_TEXT_JQ"'($r[0].data.placeholder // "") as $ph
        | if ($ph | type) == "string" and $ph != "" then "1\u001f" + ({title: $ph, body: ""} | tojson) + "\u001f" + $ph
          else ($t[0] // {}) | [.records[]? | objects | select(it_current)][0].fields as $f | ($f.parts // [] | map(tostring)) as $p
            | "\u001f" + (if $f.form == "goal" then {title: "", body: ($p | join("\n\n"))} else {title: ($p[0] // ""), body: ($p[1:] | join("\n\n"))} end | tojson)
            + "\u001f" + it_words end' 2>/dev/null)" || return 1
    _eip="${_eio%%$'\x1f'*}"; _eio="${_eio#*$'\x1f'}"
    _eir="${_eio%%$'\x1f'*}"; _eig="${_eio#*$'\x1f'}"
    [[ -n "${_eig//[[:space:]]/}" ]] || { _eir=""; _eig=""; _eip=""; return 1; }
    [[ -n "$_eip" ]] || _eit="$_eitf"
    return 0
}
