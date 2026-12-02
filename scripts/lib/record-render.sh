#!/usr/bin/env bash
# scripts/lib/record-render.sh — records drawn for a prompt and for people
# (#2676 R2, R3, R5–R7, ADR-077 §9).
#
# A record's text and fields are stored as written (ADR-077 §5), so each place
# they go escapes them for it:
#   a prompt   the reply form itself (§8): id, state and text, then one line per
#              field; a text that runs on carries on with "| ", which the parser
#              reads as more text, never as a record or a field
#   markdown   a comment or PR body: HTML and markdown marks escaped, @mentions
#              and #links made inert, newlines as <br>
#   terminal   a log: control characters replaced, newlines shown as ⏎
# An id reaches people only once the persisted copy of the store holds it
# (R7): a run killed before its snapshot could mint that id again.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_RENDER_LOADED:-}" ]] && return 0
_ZB_RECORD_RENDER_LOADED=1

# shellcheck source=./record-store.sh
source "${BASH_SOURCE[0]%/*}/record-store.sh"

_ZB_REC_RENDER_JQ='
# Control characters but tab and newline become U+FFFD: none reaches a model, a
# page or a terminal as written.
def clean: explode | map(if . < 9 or (. > 10 and . < 32) or (. >= 127 and . < 160)
    or . == 8206 or . == 8207 or (. >= 8232 and . <= 8238) or (. >= 8294 and . <= 8297) then 65533 else . end) | implode;
def val: if type == "string" then . elif type == "array" then map(if type == "string" then . else tojson end) | join(", ") else tojson end;
def onprompt: clean | split("\n") | .[0] + (.[1:] | map("\n| " + .) | join(""));
def onterm: clean | split("\n") | join(" ⏎ ");
# One pass over the characters: a regex replace in jq 1.7 miscounts after a
# character of more than one byte. GitHub links nothing drawn: a zero-width
# space breaks @, #, GH-n, the ":" of a URL, "www." and a run of 7 hex digits.
def mdc($c; $prev):
  if $c == "&" then "&amp;" elif $c == "<" then "&lt;" elif $c == ">" then "&gt;"
  elif ("\\`*_[]|~!$" | index($c)) != null then "\\" + $c
  elif $c == "@" or $c == "#" or $c == ":" then $c + "\u200b"
  elif $c == "-" and ($prev | ascii_downcase | endswith("gh")) then "\u200b-"
  elif $c == "." and ($prev | ascii_downcase | endswith("www")) then "\u200b."
  elif $c == "\n" then "<br>" else $c end;
def ishex: (. >= 48 and . <= 57) or (. >= 65 and . <= 70) or (. >= 97 and . <= 102);
def flushhex: if (.run | length) >= 7 then .o += [([.run[0]] | implode) + "\u200b" + (.run[1:] | implode)]
  elif (.run | length) > 0 then .o += [.run | implode] else . end | .run = [];
def onmd: clean | explode | reduce .[] as $u ({o: [], run: [], prev: ""};
    if ($u | ishex) then .run += [$u] | .prev = (.prev + ([$u] | implode))[-3:]
    else flushhex | ([$u] | implode) as $c | .o += [mdc($c; .prev)] | .prev = (.prev + $c)[-3:] end)
  | flushhex | .o | join("");
def readstore($raw): if $raw == "" then {records: []} else store($raw) end;
'

# zb_rec_render_prompt <store> <message> — the open records the message
# carries, in its order, drawn in the reply form; rc 2 when the store cannot
# be read, nothing drawn.
# A store empty, or gone beside its copy, cannot be read (ADR-077 §5, §8).
_zb_rec_render_unreadable() {
    if [[ ! -e "$1" && -e "$1.bak" ]]; then _zb_rec_fail "the record store $1 is gone: zb_rec_restore $1 puts its copy back"; return 0; fi
    if [[ -e "$1" && ! -s "$1" ]]; then _zb_rec_fail "the record store $1 is empty: zb_rec_check $1 names why"; return 0; fi
    return 1
}

zb_rec_render_prompt() {
    local _raw=/dev/null _res
    _zb_rec_render_unreadable "$1" && return 2
    [[ -e "$1" ]] && _raw="$1"
    _res="$(jq -n -r --slurpfile rules "$_ZB_REC_RULES" --rawfile zbraw "$_raw" --rawfile mraw /dev/fd/3 \
        "$_ZB_REC_JQ_BASE $_ZB_REC_RENDER_JQ"'
        readstore($zbraw) as $s | ($mraw | fromjson) as $m
        | if $s == null then "BROKEN" else
          ($s.records | map({key: .id, value: .}) | from_entries) as $ix
          | (($m.owes // []) | map({key: ., value: true}) | from_entries) as $owed
          # What the message shows: each record once, its state and set fields as
          # the message holds them; an owed record even if closed.
          | reduce ($m.carries // [])[] as $c ({seen: {}, ids: []}; if .seen[$c] then . else .seen[$c] = true | .ids += [$c] end) | .ids
          | [.[] | $ix[.] // empty | . as $r
             | ($m.seen[$r.id] // $r.state) as $st
             | select($owed[$r.id] or (($rules[0].kinds[$r.kind].closed // []) | index($st) | not))
             | ($m.seenset[$r.id] // ($r.fields | keys)) as $shown
             | ("\($r.id): \($st) — \($r.text | onprompt)"
                + ([$r.fields | to_entries[] | select(.key as $k | $shown | index($k)) | "\n\(.key): \(.value | val | onprompt)"] | join("")))]
          | join("\n\n") end' 3<<< "$2" 2>&1)" \
        || { _zb_rec_fail "the records could not be drawn: ${_res//$'\n'/ }"; return 2; }
    if [[ "$_res" == BROKEN ]]; then
        _zb_rec_fail "the record store $1 cannot be read: zb_rec_check $1 names why"; return 2
    fi
    [[ -z "$_res" ]] || printf '%s\n' "$_res"
}

# zb_rec_render_people <store> <persisted-store> <markdown|terminal> [ids] —
# the records named (all, when none are), escaped for where they go; an id the
# persisted copy does not hold yet is shown as new. rc 2 when the store cannot
# be read.
zb_rec_render_people() {
    local _raw=/dev/null _praw=/dev/null _res
    _zb_rec_render_unreadable "$1" && return 2
    [[ -e "$1" ]] && _raw="$1"
    [[ -r "$2" ]] && _praw="$2"
    _res="$(jq -n -r --slurpfile rules "$_ZB_REC_RULES" --rawfile zbraw "$_raw" --rawfile praw "$_praw" \
        --arg where "$3" --arg ids "${4:-}" "$_ZB_REC_JQ_BASE $_ZB_REC_RENDER_JQ"'
        readstore($zbraw) as $s
        | (readstore($praw) // {records: []} | .records | map({key: .id, value: true}) | from_entries) as $kept
        | if $s == null then "BROKEN" else
          ($ids | split(" ") | map(select(. != ""))) as $want
          | ($want | map({key: ., value: true}) | from_entries) as $wanted
          | [$s.records[] | select(($want | length) == 0 or $wanted[.id])
             | (if $kept[.id] then .id else "new \(.kind)" end) as $label
             | if $where == "markdown"
               then "- **\($label)** (\(.state)): \(.text | onmd)"
                    + ([.fields | to_entries[] | "\n  - \(.key): \(.value | val | onmd)"] | join(""))
               else "\($label) [\(.state)] \(.text | onterm)"
                    + ([.fields | to_entries[] | "\n    \(.key): \(.value | val | onterm)"] | join("")) end]
          | join("\n") end' 2>&1)" \
        || { _zb_rec_fail "the records could not be drawn: ${_res//$'\n'/ }"; return 2; }
    if [[ "$_res" == BROKEN ]]; then
        _zb_rec_fail "the record store $1 cannot be read: zb_rec_check $1 names why"; return 2
    fi
    [[ -z "$_res" ]] || printf '%s\n' "$_res"
}

# zb_rec_status_line <rc> <store> <stage> — what the status line says of a
# stage's record-store result (R6): nothing for rc 0.
zb_rec_status_line() {
    case "$1" in
        0) ;;
        1) printf '%s: the record store refused its write (record-store rc 1)\n' "$3" ;;
        2) printf '%s: the record store %s is broken (record-store rc 2): zb_rec_check %s names why; zb_rec_restore %s puts its copy back\n' "$3" "$2" "$2" "$2" ;;
        *) printf '%s: the record store answered rc %s\n' "$3" "$1" ;;
    esac
}
