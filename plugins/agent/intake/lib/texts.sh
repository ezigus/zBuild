#!/usr/bin/env bash
# plugins/agent/intake/lib/texts.sh — the issue's texts as intake keeps them
# (#2678 R1, ADR-077 §2, ADR-070 §1; decided with the user 2026-12-06): the
# body (its title its first part), never a comment, split into parts — a
# heading, a list item with the lines that carry it on, a paragraph, a code
# block whole. The calls are shown them as numbered parts; each requirement
# names the parts it came from, and records.sh keeps each version of the body
# as an issue-text record.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_TEXTS_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_TEXTS_LOADED=1

# A text's parts, in order: a heading line; a list item and the lines that
# carry it on; a paragraph (lines up to a blank one); a code block whole.
_INTAKE_PARTS_JQ='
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

# _ireq_parts_v <var> <text> — the text's parts, a JSON list.
_ireq_parts_v() {
    local -n _ipv="$1"
    _ipv="$(jq -Rsc "$_INTAKE_PARTS_JQ"' parts' <<< "$2" 2>/dev/null)" || _ipv="[]"
    # A here-string ends the text with a newline: no part of its own.
    [[ -n "$_ipv" ]] || _ipv="[]"
}

# _ireq_texts_v <var> <issue_json> — {texts: [{form, ref, parts}]}: the body
# (form body, its title its first part). No stage reads the issue's comments
# (decided with the user 2026-12-06).
_ireq_texts_v() {
    local -n _itxv="$1"
    _itxv="$(jq -c "$_INTAKE_PARTS_JQ"'
        {texts: [{form: "body", ref: "", parts: ([.title // ""] + ((.body // "") | parts))}]}' <<< "$2" 2>/dev/null)" || _itxv=""
}

# _ireq_texts_shown_v <var> <texts_json> — the body as the calls see it, every
# part numbered [P1], [P2]…, the title first.
_ireq_texts_shown_v() {
    local -n _itsv="$1"
    _itsv="$(jq -r 'reduce .texts[] as $t ({n: 0, out: []};
            .out += ["ISSUE BODY:"]
            | reduce range(0; $t.parts | length) as $i (.;
                .n += 1 | .out += ["[P\(.n)] " + (if $t.form == "body" and $i == 0 then "TITLE: " else "" end) + $t.parts[$i]]))
        | .out | join("\n")' <<< "$2" 2>/dev/null)" || _itsv=""
}
