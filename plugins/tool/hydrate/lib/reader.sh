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
# it_held, among answers, a status holds on one; it_about($q), of a list of records,
# the id of the current issue text whose latest words or parts hold $q (spaces
# aside), else the first current one: what a question quoting $q is about
# (audit A2: a finding is about one record).
# shellcheck disable=SC2034  # read by other stages, after zb_reader_load
ZB_ISSUE_TEXT_JQ='def it_text: .kind == "issue-text";
def it_current: it_text and .state == "current";
def it_held: it_text and .state == "holds";
def it_about($q): ($q | tostring | gsub("\\s+"; " ")) as $w | [.[]? | objects | select(it_current)] as $c
  | (([$c[] | select(((([.history[]? | .text // empty] | last) // .text | tostring) + " " + ((.fields.parts // []) | map(tostring) | join(" ")))
        | gsub("\\s+"; " ") | contains($w))][0]) // $c[0]) | .id;
'

# The records file that holds the issue's current text: found by what it
# holds, never by hydrate's file names (ADR-055 §1). Rc 1 when none does.
earlier_issue_texts_file() { earlier_output_with_json '(.schema == 2) and ((.records // []) | any(.kind == "issue-text" and .state == "current"))' "$@"; }

# earlier_issue_read_v <issue_var> <goal_var> <texts_var> <stand_in_var> [dir...]
# — the issue as hydrate read it ({title, body}), found by what hydrate's result
# holds (data.issue); the goal it makes (its title, a blank line, its body);
# hydrate's file of its texts beside that result (empty when it keeps none); and
# 1 when the issue is an offline smoke run's stand-in (placeholder: true). One search and one jq
# (ADR-065). Rc 1 when no earlier output holds the issue.
earlier_issue_read_v() {
    local -n _eir="$1" _eig="$2" _eit="$3" _eip="$4"; shift 4
    local _eif="" _eio
    _eir=""; _eig=""; _eit=""; _eip=""
    _eo_json_matches_v _eif first '(.data.issue | type) == "object" and (.data.issue.title | type) == "string"' "$@"
    [[ -n "$_eif" ]] || return 1
    _eio="$(jq -j '.data.issue | (if .placeholder == true then "1" else "" end) + "\u001f" + tojson + "\u001f" + ((.title // "") as $t | (.body // "") as $b
        | if ($t | length) == 0 then "" elif ($b | length) == 0 then $t else $t + "\n\n" + $b end)' "$_eif" 2>/dev/null)" || return 1
    _eip="${_eio%%$'\x1f'*}"; _eio="${_eio#*$'\x1f'}"
    _eir="${_eio%%$'\x1f'*}"; _eig="${_eio#*$'\x1f'}"
    [[ -s "${_eif%/*}/hydrate-records.json" ]] && _eit="${_eif%/*}/hydrate-records.json"
    return 0
}
