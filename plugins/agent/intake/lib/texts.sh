#!/usr/bin/env bash
# plugins/agent/intake/lib/texts.sh — the issue's texts as intake keeps them
# (#2678 R1, ADR-077 §2, ADR-070 §1; decided with the user 2026-12-06): the
# body (its title its first part) and each comment the goal keeps, each split
# into parts — a heading, a list item with the lines that carry it on, a
# paragraph, a code block whole. The calls are shown them as numbered parts;
# each requirement names the parts it came from, and records.sh keeps each
# text as an issue-text record.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_TEXTS_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_TEXTS_LOADED=1

# The comments the goal keeps (#1729): an owner's, member's or collaborator's,
# not a bot's, not minimized, not empty. zbuild posts its own run comments, so
# an unfiltered thread would feed a run its own failure log as a requirement.
_INTAKE_COMMENT_JQ='
def keptcomment: ((.isMinimized // false) | not)
  # Bound first: after the pipe `.` would be the array of roles.
  and ((.authorAssociation // "") as $a | ["OWNER", "MEMBER", "COLLABORATOR"] | index($a) != null)
  and ((.author.login // "") | endswith("[bot]") | not)
  and ((.author.login // "") != "github-actions")
  and ((.body // "") | length > 0);'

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

# _ireq_texts_v <var> <issue_json> <cap> — {texts: [{form, ref, parts}],
# left_out}: the body (form body, its title its first part), then each kept
# comment (form comment, ref its id), whole, while the comments' words stay
# within <cap> bytes; the comments after are left out and counted.
_ireq_texts_v() {
    local -n _itxv="$1"
    _itxv="$(jq -c --argjson cap "${3:-4000}" "$_INTAKE_COMMENT_JQ $_INTAKE_PARTS_JQ"'
        {form: "body", ref: "", parts: ([.title // ""] + ((.body // "") | parts))} as $body
        | (reduce ((.comments // [])[] | select(keptcomment)) as $c ({used: 0, kept: [], out: 0};
            if .out == 0 and .used + ($c.body | utf8bytelength) <= $cap
            then .used += ($c.body | utf8bytelength) | .kept += [{form: "comment", ref: ($c.id // $c.url // "comment-\(.kept | length + 1)"), parts: ($c.body | parts)}]
            else .out += 1 end)) as $r
        | {texts: ([$body] + $r.kept), left_out: $r.out}' <<< "$2" 2>/dev/null)" || _itxv=""
}

# _ireq_texts_shown_v <var> <texts_json> — the texts as the calls see them:
# the body's parts first, each comment under its own heading, every part
# numbered [P1], [P2]… across them all.
_ireq_texts_shown_v() {
    local -n _itsv="$1"
    _itsv="$(jq -r 'reduce .texts[] as $t ({n: 0, c: 0, out: []};
            (if $t.form == "body" then .out += ["ISSUE BODY:"] else .c += 1 | .out += ["", "COMMENT \(.c):"] end)
            | reduce range(0; $t.parts | length) as $i (.;
                .n += 1 | .out += ["[P\(.n)] " + (if $t.form == "body" and $i == 0 then "TITLE: " else "" end) + $t.parts[$i]]))
        | .out | join("\n")' <<< "$2" 2>/dev/null)" || _itsv=""
}
