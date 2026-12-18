#!/usr/bin/env bash
# plugins/tool/hydrate/lib/texts.sh — the issue's texts as hydrate keeps them
# (audit D2/D3, decided with the user 2026-12-14; was intake's, #2678 R1;
# ADR-077 §2, ADR-069 §2): the body (its title its first part), never a
# comment, split into parts — a heading, a list item with the lines that carry
# it on, a paragraph, a code block whole. Each version of the body is an
# issue-text record of hydrate's: one unchanged is kept; a changed one is made
# anew and the old one moved to superseded. Intake sees issue-text, so a new
# version is what wakes it; each requirement names the parts it came from.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_HYDRATE_TEXTS_LOADED:-}" ]] && return 0
_ZBUILD_HYDRATE_TEXTS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-file.sh"

# A text's parts, in order: a heading line; a list item and the lines that
# carry it on; a paragraph (lines up to a blank one); a code block whole.
_HYDRATE_PARTS_JQ='
def fenceline: test("^\\s*```");
def parts: gsub("\r"; "") | split("\n")
  | reduce .[] as $l ({out: [], cur: null, fence: false};
      if .fence then .cur += "\n" + $l | (if ($l | fenceline) then .fence = false | .out += [.cur] | .cur = null else . end)
      elif ($l | fenceline) then (if .cur != null then .out += [.cur] else . end) | .cur = $l | .fence = true
      elif ($l | test("^\\s*$")) then (if .cur != null then .out += [.cur] else . end) | .cur = null
      elif ($l | test("^#{1,6}\\s")) then (if .cur != null then .out += [.cur] else . end) | .out += [$l] | .cur = null
      elif ($l | test("^\\s*([-*+]|[0-9]+[.)])\\s")) then (if .cur != null then .out += [.cur] else . end) | .cur = $l
      elif .cur != null then .cur += "\n" + $l
      else .cur = $l end)
  | if .cur != null then .out + [.cur] else .out end;'

# _hydrate_parts_v <var> <text> — the text's parts, a JSON list.
_hydrate_parts_v() {
    local -n _hpv="$1"
    _hpv="$(jq -Rsc "$_HYDRATE_PARTS_JQ"' parts' <<< "$2" 2>/dev/null)" || _hpv="[]"
    # A here-string ends the text with a newline: no part of its own.
    [[ -n "$_hpv" ]] || _hpv="[]"
}

# _hydrate_texts_write <file> <issue_json> [goal] — the issue's body (its title
# its first part) set against hydrate's records in one write: kept when its
# parts are the same as the current text's, else a new current text and the old
# one superseded. With goal, <issue_json>'s body is a --goal run's goal, the
# run's text (form goal, no title). The issue reaches jq on descriptor 3, never as one argument: it
# can be past the system's limit for one (#2592). Rc of the write (2: a file
# that cannot be used; 3: the issue or jq).
_hydrate_texts_write() {
    local file="$1" ops px="${_HYDRATE_PX:-HY}" form=body
    [[ "${3:-}" == goal ]] && form=goal
    local -a cur=(--argjson cur '[]')
    if [[ -e "$file" ]]; then
        # A file that cannot be read as one is the library's to name.
        [[ -f "$file" && -s "$file" ]] || { zb_rec_apply "$file" hydrate "[]" > /dev/null; return; }
        cur=(--slurpfile cur "$file")
    fi
    ops="$(jq -nc "${cur[@]}" --slurpfile issf /dev/fd/3 --arg px "$px" --arg form "$form" "$_HYDRATE_PARTS_JQ"'
        def num: (capture("-(?<n>[0-9]+)$").n | tonumber);
        ((if $form == "goal" then [] else [$issf[0].title // ""] end) + (($issf[0].body // "") | parts)) as $parts
        | ([$cur[0].records[]? | objects | select(.kind == "issue-text")]) as $itx
        | [$itx[] | select(.state == "current")] as $now
        | if ($now | length) == 1 and $now[0].fields.parts == $parts then []
          else ($px + "TEXT") as $cd
            | ([($cur[0].next // {})[$cd] // 1, ([$itx[] | .id | num] | max // 0) + 1] | max) as $nx
            | [{op: "new", kind: "issue-text", code: $cd, num: $nx,
                text: "\(if $form == "goal" then "the run'"'"'s goal" else "the issue body" end): \($parts[0])",
                fields: {form: $form, parts: $parts}}]
              + [$now[] | {op: "move", id, to: "superseded"}] end' 3<<< "$2" 2>/dev/null)" || return 3
    # Nothing to change: the file is still this run's.
    [[ "$ops" == "[]" && -f "$file" ]] && { touch "$file"; return 0; }
    zb_rec_apply "$file" hydrate "$ops" > /dev/null
}
