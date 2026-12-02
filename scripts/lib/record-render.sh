#!/usr/bin/env bash
# scripts/lib/record-render.sh — records drawn for a prompt and for people
# (#2676 R2, R3, R5–R7, ADR-077 §9).
#
# A record's text and fields are stored as written (ADR-077 §5), so each place
# they go masks secrets and escapes them for it:
#   a prompt   the reply form itself (§8): id, state and text, then one line per
#              field; a text that runs on carries on with "| ", which the parser
#              reads as more text, never as a record or a field
#   markdown   a comment or PR body: HTML and markdown marks escaped, nothing
#              GitHub would link left whole, newlines as " <br> "
#   terminal   a log: control characters replaced, newlines shown as ⏎
# An id reaches people only once the persisted copy of the store holds it
# (R7): a run killed before its snapshot could mint that id again. Wiring these
# into the comment, the PR body and the logs is #2677 and #2680.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_RENDER_LOADED:-}" ]] && return 0
_ZB_RECORD_RENDER_LOADED=1

# shellcheck source=./record-store.sh
source "${BASH_SOURCE[0]%/*}/record-store.sh"
# shellcheck source=./secret-patterns.sh
source "${BASH_SOURCE[0]%/*}/secret-patterns.sh"

_ZB_REC_RENDER_JQ='
# Secrets are masked with the scan patterns themselves, before any escaping
# (an escape would hide a secret from them); a private key goes whole, from its
# header to its end line, or to the end of the text. Control characters but tab and
# newline, and the direction and line-separator marks, become U+FFFD.
# Default-ignorable characters draw as nothing: one inside a secret or an id
# would hide it from the patterns, so they are dropped first (the full Unicode
# list, by hand: jq builds differ in which properties they know). Direction
# marks are left to cleanc, which shows them as U+FFFD.
def invisible: . == 173 or . == 847 or . == 4447 or . == 4448 or . == 6068 or . == 6069
  or (. >= 6155 and . <= 6159) or (. >= 8203 and . <= 8205) or (. >= 8288 and . <= 8293)
  or (. >= 8298 and . <= 8303) or . == 12644 or (. >= 65024 and . <= 65039) or . == 65279
  or . == 65440 or (. >= 65520 and . <= 65528) or (. >= 113824 and . <= 113827)
  or (. >= 119155 and . <= 119162) or (. >= 917504 and . <= 921599);
# What cleanc replaces: controls but tab and newline, direction and
# line-separator marks, and the format characters that are not default-
# ignorable (Arabic number signs, Syriac and Kaithi marks, interlinear
# annotation, Egyptian hieroglyph joiners), which a terminal may draw as nothing.
def ctl: . < 9 or (. > 10 and . < 32) or (. >= 127 and . < 160) or . == 1564
  or . == 8206 or . == 8207 or (. >= 8232 and . <= 8238) or (. >= 8294 and . <= 8297)
  or (. >= 1536 and . <= 1541) or . == 1757 or . == 1807 or . == 2192 or . == 2193 or . == 2274
  or (. >= 65529 and . <= 65531) or . == 69821 or . == 69837 or (. >= 78896 and . <= 78911);
def pats: reduce ($spemblk, $sgh, $saws, $spem, $scred) as $re (.; gsub($re; "<secret>"; "i"));
# Escaping only lengthens a value, so markdown is looked at again once drawn: a
# short value grown past the minimum of the credential pattern is masked.
def patsmd: if test("api|secret|token|passw|gh[pousr]_|github_pat|akia|private"; "i")
  then reduce ($spemblk, $sgh, $saws, $spem, $scred) as $re (.; gsub($re; "&lt;secret&gt;"; "i")) else . end;
# Secrets are looked for with every invisible and control character taken out,
# so none can split one. With none found the text keeps its marks (cleanc
# shows them); with one found, the stripped text is drawn, masked.
def cleanc: explode | map(if ctl then 65533 else . end) | implode;
def strip: explode | map(select((invisible or ctl) | not)) | implode;
def hassecret: strip | pats != .;
# The text as drawn is looked at too: a control first in a value shows as
# U+FFFD, which the patterns take as part of it.
def mask: (explode | map(select(invisible | not)) | implode) as $t | ($t | strip) as $u
  | ($u | pats) as $m | if $m != $u then $m
    else ($t | cleanc) as $c | ($c | pats) as $mc | if $mc != $c then $mc else $t end end;
def clean: mask | cleanc;
# A list of strings is joined, then masked as one text, so a secret split
# across its lines is still whole. Anything else is written out only if its keys
# and strings, joined, hold no secret: an escaped quote would hide one, and a
# per-string mask would miss one split across strings; else all of it is masked.
def val: if type == "string" then .
  elif type == "array" and all(.[]; type == "string") then join(", ")
  else (([.. | objects | keys_unsorted[]] + [.. | strings]) | join("\n")) as $flat
    | if ($flat | hassecret) then "<secret>"
      elif type == "array" then map(if type == "string" then . else tojson end) | join(", ") else tojson end end;
# For people: an id the persisted copy does not hold is shown as new, wherever
# it is written (R7), whatever touches it. A code is the last 5 or 6
# characters before a dash and the number the first digits after it, so the
# text is split on dashes, with no scan of every token (a scan costs the square
# of the text in jq 1.7); each unpersisted id found is then replaced where it
# is not followed by another digit, and the text masked again: "new test"
# before "oken=" would spell a secret.
def hideids($unk): if ($unk | length) == 0 then . else . as $x | ($x | split("-")) as $p
  | ([range(1; $p | length) as $k | ($p[$k][0:24] | capture("^(?<d>[0-9]+)").d) as $d
      | $p[$k - 1][-6:] | (., .[-5:]) | select(test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}$")) | . + "-" + $d]
     | unique | map(select($unk[.]))) as $hit
  | if ($hit | length) == 0 then $x
    else reduce $hit[] as $id ($x; gsub($id + "(?![0-9])"; "new \($unk[$id])")) | mask end end;
def onprompt: clean | split("\n") | .[0] + (.[1:] | map("\n| " + .) | join(""));
# The people path masks before it hides ids, so these only clean.
def onterm: cleanc | split("\n") | join(" ⏎ ");
# One pass over the characters: a regex replace in jq 1.7 miscounts after a
# character of more than one byte. GitHub links nothing drawn: a zero-width
# space breaks @, #, GH-n, the ":" of a URL, "www." and every six hex digits.
def mdc($c; $prev):
  if $c == "&" then "&amp;" elif $c == "<" then "&lt;" elif $c == ">" then "&gt;"
  elif ("\\`*_[]|~!$" | index($c)) != null then "\\" + $c
  elif $c == "@" or $c == "#" or $c == ":" then $c + "​"
  elif $c == "-" and ($prev | ascii_downcase | endswith("gh")) then "​-"
  elif $c == "." and ($prev | ascii_downcase | endswith("www")) then "​."
  else $c end;
def ishex: (. >= 48 and . <= 57) or (. >= 65 and . <= 70) or (. >= 97 and . <= 102);
# Appended by index, and built without join: "+=", or a join (its "// \"\""
# holds the state), copies the list each time, the square of the text.
def flushhex: if (.run | length) > 0
  then .run as $r | .o[.o | length] = (reduce range(0; $r | length; 6) as $i (""; (if $i > 0 then . + "​" else . end) + ($r[$i:$i + 6] | implode)))
  else . end | .run = [];
def onmdline: explode | reduce .[] as $u ({o: [], run: [], prev: ""};
    if ($u | ishex) then .run[.run | length] = $u | .prev = (.prev + ([$u] | implode))[-3:]
    else flushhex | ([$u] | implode) as $c | .o[.o | length] = mdc($c; .prev) | .prev = (.prev + $c)[-3:] end)
  | flushhex | .o | join("") | patsmd;
# Each line on its own, so the mask never runs across the break between two;
# the break has a space each side, so no value on either side runs into it.
def onmd: cleanc | split("\n") | map(onmdline) | join(" <br> ");
def readstore($raw): if $raw == "" then {records: []} else store($raw) end;
'

# Says why on stderr and returns 0, so a caller under set -e gets the rc the
# draw returns next, not the 1 of the store's own _zb_rec_fail.
_zb_rec_render_say() { printf 'record-store: %s\n' "$1" >&2; }

# _zb_rec_render_fix_v <var> <store> [persisted] — what to do about a store
# that cannot be used: a folder is moved aside, an unreadable file made
# readable; else the store's own advice, unless that is to start a new store
# while the persisted copy holds records — a new store would mint their ids
# again, so the persisted copy is copied back instead. No subshell.
_zb_rec_render_fix_v() {
    local -n _zrf="$1"; local _zrk=false _zrc=""
    # Whether the copy is sound only zb_rec_check can say (bash cannot tell
    # whole JSON from a copy cut short), so the advice names it: a copy that
    # names a record is copied back once zb_rec_check finds it sound. Read in
    # bash, a regular file only, so no draw runs a second jq and the status line
    # starts no process.
    if [[ -n "${3:-}" && ( ! -s "$2.bak" || ! -d "$2" ) ]]; then
        if [[ -d "$3" || ( -e "$3" && ! -s "$3" ) ]]; then _zrk=lost
        elif [[ -f "$3" && -r "$3" ]]; then
            IFS= read -r -d '' _zrc < "$3" || :
            [[ "$_zrc" == *'"id":"'* ]] && _zrk=true
        fi
    fi
    local _back="copy $3 to $2 once zb_rec_check $3 finds it sound, to carry on from the persisted copy"
    # A persisted copy there but not readable may hold records too: it is
    # made readable first, never passed over for a new store.
    local _unr="make ${3:-} readable, then run this again: it may hold records a new store would mint again"
    [[ -n "${3:-}" && -e "$3" && ! -d "$3" && ! -r "$3" && ( ! -s "$2.bak" || ! -d "$2" ) ]] && _zrk=unreadable
    # A persisted copy empty or a folder holds nothing to carry on from, yet a
    # new store would mint again the ids it should have held.
    local _lost="find the last good copy of the store before going on; a new store would mint its ids again"
    if [[ -d "$2" ]]; then
        _zrf="$2 is a folder: move it aside"
        [[ -s "$2.bak" ]] && return 0
        [[ "$_zrk" == true ]] && _zrf+=", then $_back"
        [[ "$_zrk" == unreadable ]] && _zrf+=", then $_unr"
        [[ "$_zrk" == lost ]] && _zrf+=", then $_lost"
        return 0
    fi
    if [[ -e "$2" && ! -r "$2" ]]; then _zrf="make $2 readable"; return 0; fi
    zb_rec_kept_hint_v _zrf "$2"
    # A backup kept is tried first; bash cannot tell whether it is sound, so if
    # zb_rec_restore refuses it, the persisted copy's advice comes next.
    local _then=""
    [[ "$_zrk" == true ]] && _then="$_back"
    [[ "$_zrk" == unreadable ]] && _then="$_unr"
    [[ "$_zrk" == lost ]] && _then="$_lost"
    if [[ -n "$_then" ]]; then
        if [[ "$_zrf" == zb_rec_restore* ]]; then _zrf+="; if it refuses, $_then"; else _zrf="$_then"; fi
    fi
    return 0
}

# A store a folder, unreadable, empty, or gone beside its copy cannot be read
# (ADR-077 §5, §8); the message says what to do.
_zb_rec_render_unreadable() {
    local _fx
    if [[ -d "$1" || ( -e "$1" && ! -r "$1" ) ]]; then _zb_rec_render_fix_v _fx "$1" "${2:-}"; _zb_rec_render_say "the record store $1 cannot be opened: $_fx"; return 0; fi
    if [[ ! -e "$1" && -e "$1.bak" ]]; then _zb_rec_render_fix_v _fx "$1" "${2:-}"; _zb_rec_render_say "the record store $1 is gone: $_fx"; return 0; fi
    if [[ -e "$1" && ! -s "$1" ]]; then _zb_rec_render_fix_v _fx "$1" "${2:-}"; _zb_rec_render_say "the record store $1 is empty: $_fx"; return 0; fi
    return 1
}

# The jq every draw runs: the store, the rules and the secret patterns.
_zb_rec_render_jq() {
    jq -n -r --slurpfile rules "$_ZB_REC_RULES" --arg sgh "$_ZB_SECRET_GH_RE" --arg saws "$_ZB_SECRET_AWS_RE" \
        --arg spem "$_ZB_SECRET_PEM_RE" --arg scred "$_ZB_SECRET_CRED_RE" \
        --arg spemblk "${_ZB_SECRET_PEM_RE}[\\s\\S]*?(-----END [A-Z0-9 ]*PRIVATE KEY-----|\\z)" "$@"
}

# zb_rec_render_prompt <store> <message> [persisted copy] — what the message
# shows, drawn in the reply form: the records it carries, each once, with the
# state and set fields it holds for them, open ones and owed ones. rc 2 when
# the store cannot be read or lacks a record the message carries, nothing
# drawn; given the persisted copy, it is read as the people draw reads it (a
# store gone while it holds records is rc 2, not a new store), and rc 3 when
# the records are drawn but that copy cannot be used.
zb_rec_render_prompt() {
    local _raw=/dev/null _praw=/dev/null _res _absent=false _head _kb=0
    _zb_rec_render_unreadable "$1" "${3:-}" && return 2
    if [[ ! -e "$1" && -n "${3:-}" && -e "$3" && ! -d "$3" && ! -r "$3" ]]; then
        local _gu; _zb_rec_render_fix_v _gu "$1" "$3"
        _zb_rec_render_say "the record store $1 is gone, and its persisted copy $3 cannot be read: $_gu"; return 2
    fi
    # Gone beside a copy that is empty or a folder: nothing to carry on from, but
    # a new store would mint again the ids that copy should have held.
    if [[ ! -e "$1" && -n "${3:-}" && ( -d "$3" || ( -e "$3" && ! -s "$3" ) ) ]]; then
        local _gk="empty"; [[ -d "$3" ]] && _gk="a folder"
        _zb_rec_render_say "the record store $1 is gone, and its persisted copy $3 is $_gk: find the last good copy of the store before going on; a new store would mint its ids again"; return 2
    fi
    if [[ -e "$1" ]]; then _raw="$1"; else _absent=true; fi
    # The persisted copy, when given, is read as the people draw reads it, in
    # this one jq: a store gone while it holds records is not a new store.
    if [[ -n "${3:-}" ]]; then
        if [[ -d "$3" ]]; then _zb_rec_render_say "the persisted copy $3 is a folder: move it aside"; _kb=1
        elif [[ -e "$3" && ! -r "$3" ]]; then _zb_rec_render_say "the persisted copy $3 cannot be read: make $3 readable"; _kb=1
        elif [[ -e "$3" && ! -s "$3" ]]; then _zb_rec_render_say "the persisted copy $3 is empty: zb_rec_check $3 names why"; _kb=1
        elif [[ -e "$3" ]]; then _praw="$3"; fi
    fi
    _res="$(_zb_rec_render_jq --rawfile zbraw "$_raw" --rawfile praw "$_praw" --argjson absent "$_absent" \
        --rawfile mraw /dev/fd/3 "$_ZB_REC_JQ_BASE $_ZB_REC_RENDER_JQ"'
        readstore($zbraw) as $s | readstore($praw) as $p | ($mraw | try fromjson catch null) as $m
        # A message is what zb_rec_message makes: a list of carried ids, and if
        # there, a list of owed ids and objects of states and set fields.
        | def strs: type == "array" and all(.[]; type == "string");
          if ($m | type) != "object" or ($m.carries | strs | not) or (($m.owes // []) | strs | not)
             or (($m.seen // {}) | type != "object" or any(.[]; type != "string"))
             or (($m.seenset // {}) | type != "object" or any(.[]; strs | not)) then "NOTMSG"
          elif $s == null then "BROKEN"
          elif $absent and (($p // {records: []}).records | length) > 0 then "GONE"
          elif $absent and $p == null then "GONEBAD" else
          (if $p == null then "keptbad" else "ok" end),
          (($s.records | map({key: .id, value: .}) | from_entries) as $ix
          | (($m.owes // []) | map({key: ., value: true}) | from_entries) as $owed
          | reduce ($m.carries // [])[] as $c ({seen: {}, ids: []}; if .seen[$c] then . else .seen[$c] = true | .ids[.ids | length] = $c end) | .ids
          | [.[] | select($ix[.] == null)] as $gone
          | if ($gone | length) > 0 then "MISSING \($gone | join(" "))" else
            [.[] | $ix[.] | . as $r
             | ($m.seen[$r.id] // $r.state) as $st
             | select($owed[$r.id] or (($rules[0].kinds[$r.kind].closed // []) | index($st) | not))
             | ($m.seenset[$r.id] // ($r.fields | keys)) as $shown
             | ("\($r.id): \($st) — \($r.text | onprompt)"
                + ([$r.fields | to_entries[] | select(.key as $k | $shown | index($k)) | "\n\(.key): \(.value | val | onprompt)"] | join("")))]
            | join("\n\n") end) end' 3<<< "$2" 2>&1)" \
        || { _zb_rec_render_say "the records could not be drawn: ${_res//$'\n'/ }"; return 2; }
    if [[ "$_res" == BROKEN ]]; then
        local _fx; _zb_rec_render_fix_v _fx "$1" "${3:-}"
        _zb_rec_render_say "the record store $1 cannot be read: zb_rec_check $1 names why; $_fx"; return 2
    elif [[ "$_res" == NOTMSG ]]; then
        _zb_rec_render_say "the message is not a message (an object with a list of carried ids): make it with zb_rec_message"; return 2
    elif [[ "$_res" == GONEBAD ]]; then
        local _gb; _zb_rec_render_fix_v _gb "$1" "$3"
        _zb_rec_render_say "the record store $1 is gone, and its persisted copy $3 is not a record store: zb_rec_check $3 names why; $_gb"; return 2
    elif [[ "$_res" == GONE ]]; then
        local _gx; _zb_rec_render_fix_v _gx "$1" "$3"
        _zb_rec_render_say "the record store $1 is gone, though its persisted copy $3 holds records: $_gx"; return 2
    fi
    IFS= read -r _head <<< "$_res"; _res="${_res:${#_head}+1}"
    [[ "$_head" == keptbad ]] && { _zb_rec_render_say "the persisted copy $3 is not a record store: zb_rec_check $3 names why"; _kb=1; }
    if [[ "$_res" == "MISSING "* ]]; then
        _zb_rec_render_say "the record store $1 does not hold: ${_res#MISSING } (carried by the message): make the message with zb_rec_message from this store"; return 2
    fi
    [[ -z "$_res" ]] || printf '%s\n' "$_res"
    return $(( _kb ? 3 : 0 ))
}

# zb_rec_render_people <store> <persisted-store> <markdown|terminal> [ids] —
# the records named (all, when none are), escaped for where they go; an id the
# persisted copy does not hold yet is shown as new. rc 2, nothing drawn, when
# the store cannot be read, lacks an id asked for, or is gone while the
# persisted copy holds records, and for an unknown place. rc 3 when the records
# are drawn but no id is shown because the persisted copy cannot be used (not
# readable, not a store, a folder, empty), said why; no persisted copy yet is
# rc 0.
zb_rec_render_people() {
    local _raw=/dev/null _praw=/dev/null _res _absent=false _head _kb=0
    [[ "$3" == markdown || "$3" == terminal ]] || { _zb_rec_render_say "records are drawn for markdown or terminal, not ${3@Q}"; return 2; }
    [[ -n "$2" ]] || { _zb_rec_render_say "no persisted copy was named: name the snapshot's store, even one not written yet"; return 2; }
    _zb_rec_render_unreadable "$1" "$2" && return 2
    if [[ ! -e "$1" && -n "${2:-}" && -e "$2" && ! -d "$2" && ! -r "$2" ]]; then
        local _gu; _zb_rec_render_fix_v _gu "$1" "$2"
        _zb_rec_render_say "the record store $1 is gone, and its persisted copy $2 cannot be read: $_gu"; return 2
    fi
    # Gone beside a copy that is empty or a folder: nothing to carry on from, but
    # a new store would mint again the ids that copy should have held.
    if [[ ! -e "$1" && -n "${2:-}" && ( -d "$2" || ( -e "$2" && ! -s "$2" ) ) ]]; then
        local _gk="empty"; [[ -d "$2" ]] && _gk="a folder"
        _zb_rec_render_say "the record store $1 is gone, and its persisted copy $2 is $_gk: find the last good copy of the store before going on; a new store would mint its ids again"; return 2
    fi
    if [[ -e "$1" ]]; then _raw="$1"; else _absent=true; fi
    if [[ -d "$2" ]]; then _zb_rec_render_say "the persisted copy $2 is a folder: move it aside; no id is shown"; _kb=1
    elif [[ -e "$2" && ! -r "$2" ]]; then _zb_rec_render_say "the persisted copy $2 cannot be read: make $2 readable; no id is shown"; _kb=1
    elif [[ -e "$2" && ! -s "$2" ]]; then _zb_rec_render_say "the persisted copy $2 is empty: zb_rec_check $2 names why; no id is shown"; _kb=1
    elif [[ -e "$2" ]]; then _praw="$2"; fi
    _res="$(_zb_rec_render_jq --rawfile zbraw "$_raw" --rawfile praw "$_praw" --argjson absent "$_absent" \
        --arg where "$3" --arg ids "${4:-}" "$_ZB_REC_JQ_BASE $_ZB_REC_RENDER_JQ"'
        readstore($zbraw) as $s | readstore($praw) as $p
        | ($p // {records: []} | .records | map({key: .id, value: true}) | from_entries) as $kept
        | ($ids | split(" ") | map(select(. != ""))) as $want
        | if $s == null then "BROKEN"
          elif $absent and ($kept | length) > 0 then "GONE"
          elif $absent and $p == null then "GONEBAD"
          else ($s.records | map({key: .id, value: true}) | from_entries) as $have
          | ([$s.records[] | select($kept[.id] | not) | {key: .id, value: .kind}] | from_entries) as $unk
          | [$want[] | select($have[.] | not)] as $gone
          | if ($gone | length) > 0 then "MISSING \($gone | join(" "))"
            else (if $p == null then "keptbad" else "ok" end),
            (($want | map({key: ., value: true}) | from_entries) as $wanted
            | [$s.records[] | select(($want | length) == 0 or $wanted[.id])
               | (if $kept[.id] then .id else "new \(.kind)" end) as $label
               | if $where == "markdown"
                 then "- **\($label)** (\(.state)): \(.text | mask | hideids($unk) | onmd)"
                      + ([.fields | to_entries[] | "\n  - \(.key): \(.value | val | mask | hideids($unk) | onmd)"] | join(""))
                 else "\($label) [\(.state)] \(.text | mask | hideids($unk) | onterm)"
                      + ([.fields | to_entries[] | "\n    \(.key): \(.value | val | mask | hideids($unk) | onterm)"] | join("")) end]
            | join("\n")) end end' 2>&1)" \
        || { _zb_rec_render_say "the records could not be drawn: ${_res//$'\n'/ }"; return 2; }
    case "$_res" in
        BROKEN) local _fx; _zb_rec_render_fix_v _fx "$1" "$2"
            _zb_rec_render_say "the record store $1 cannot be read: zb_rec_check $1 names why; $_fx"; return 2 ;;
        GONE) local _gh; _zb_rec_render_fix_v _gh "$1" "$2"
            _zb_rec_render_say "the record store $1 is gone, though its persisted copy $2 holds records: $_gh"; return 2 ;;
        GONEBAD) local _gb; _zb_rec_render_fix_v _gb "$1" "$2"
            _zb_rec_render_say "the record store $1 is gone, and its persisted copy $2 is not a record store: zb_rec_check $2 names why; $_gb"; return 2 ;;
        "MISSING "*) _zb_rec_render_say "the record store $1 does not hold: ${_res#MISSING } (asked to draw): ask only for ids this store holds"; return 2 ;;
    esac
    IFS= read -r _head <<< "$_res"; _res="${_res:${#_head}+1}"
    [[ "$_head" == keptbad ]] && { _zb_rec_render_say "the persisted copy $2 is not a record store: zb_rec_check $2 names why; no id is shown"; _kb=1; }
    [[ -z "$_res" ]] || printf '%s\n' "$_res"
    return $(( _kb ? 3 : 0 ))
}

# zb_rec_status_line <rc> <store> <stage> [store's message] [persisted copy] —
# what the status
# line says of a stage's record write or read (R6), not of a draw: nothing for
# rc 0. rc 1 means a refused change, a store a write could not use, or no such
# record for a read, so it says only that the call was not carried out, in the
# store's own words (masked). For rc 2, a store that cannot be opened is to be
# made readable; otherwise the store's own advice (restore its copy, or what to
# move aside).
zb_rec_status_line() {
    local _m="${4:-}" _fix
    # Printable ASCII only: an invisible character drops out, so a secret it
    # split is whole again for the mask, and no control or escape passes.
    local LC_ALL=C
    _m="${_m//[^ -~$'\n']/}"
    _m="${_m//$'\n'/; }"; _m="${_m//record-store: /}"
    # A private key goes whole, from its header on: the scan's pattern is its
    # header only, and the store's lines are joined here.
    local _nc=0; shopt -q nocasematch && _nc=1; shopt -s nocasematch
    [[ "$_m" =~ $_ZB_SECRET_PEM_RE ]] && _m="${_m%%"${BASH_REMATCH[0]}"*}<secret>"
    # Ids are matched with case, whatever the caller set; its setting is put
    # back at each return.
    shopt -u nocasematch
    zbuild_mask_secrets_v _m "$_m"
    # The words go on one status line: cut to 2,000 characters, never inside
    # an id (a trailing part of one is dropped).
    if (( ${#_m} > 2000 )); then
        if [[ "${_m:2000:1}" == [A-Z0-9-] ]]; then _m="${_m:0:2000}"; _m="${_m%"${_m##*[!A-Z0-9-]}"}"
        else _m="${_m:0:2000}"; fi
    fi
    # An id reaches people only once the persisted copy holds it (R7): a record
    # the store holds but that copy does not (any, when no copy is given) is
    # said as "a new <kind>"; an id in no store was never minted, so it is
    # named. A record starts {"id":..,"kind":..}, which no field may hold. A
    # capital before a 5-character code makes a 6-character token: the id is
    # tried whole, then as its last 5 before the dash. A few ids are looked up
    # by one regex match per file; more, by indexing each file once (a match
    # per id over a large file, or a glob, would cost ids times its size).
    local _keep="" _st="" _rest="$_m" _out="" _id _c _p _n=0
    local -A _said=() _kk=() _sk=()
    local -a _ids=() _parts=()
    while [[ "$_rest" =~ [A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+ ]]; do
        _ids+=("${BASH_REMATCH[0]}"); _rest="${_rest#*"${BASH_REMATCH[0]}"}"
    done
    if (( ${#_ids[@]} > 0 )); then
        [[ -n "${5:-}" && -f "$5" && -r "$5" ]] && { IFS= read -r -d '' _keep < "$5" || :; }
        [[ -f "$2" && -r "$2" ]] && { IFS= read -r -d '' _st < "$2" || :; }
        if (( ${#_ids[@]} > 8 )); then
            mapfile -d '{' -t _parts <<< "$_keep"
            for _p in "${_parts[@]}"; do [[ "$_p" =~ ^\"id\":\"([^\"]*)\",\"kind\":\"([^\"]*)\" ]] && _kk[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"; done
            mapfile -d '{' -t _parts <<< "$_st"
            for _p in "${_parts[@]}"; do [[ "$_p" =~ ^\"id\":\"([^\"]*)\",\"kind\":\"([^\"]*)\" ]] && _sk[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"; done
            _n=1
        fi
        for _id in "${_ids[@]}"; do
            [[ -n "${_said[$_id]+x}" ]] && continue
            _said[$_id]="$_id"
            for _c in "$_id" "${_id:1}"; do
                [[ "$_c" =~ ^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+$ ]] || continue
                if (( _n )); then
                    [[ -n "${_kk[$_c]+x}" ]] && break
                    [[ -n "${_sk[$_c]+x}" ]] && { _said[$_id]="${_id%"$_c"}a new ${_sk[$_c]}"; break; }
                else
                    local _re='\{"id":"'"$_c"'","kind":"([^"]*)"'
                    [[ "$_keep" =~ $_re ]] && break
                    [[ "$_st" =~ $_re ]] && { _said[$_id]="${_id%"$_c"}a new ${BASH_REMATCH[1]}"; break; }
                fi
            done
        done
        _rest="$_m"
        for _id in "${_ids[@]}"; do
            _out+="${_rest%%"$_id"*}${_said[$_id]}"; _rest="${_rest#*"$_id"}"
        done
        # Masked again: "a new test" before "oken=" would spell a secret.
        zbuild_mask_secrets_v _m "$_out$_rest"
    fi
    # A write returns rc 1 for a store it could not use too: then the advice is
    # the persisted copy's, never the store's own "start a new store".
    # The store's own sentence is matched with its path, never the phrase
    # anywhere: a refusal may quote words a model wrote.
    if [[ "$1" == 1 && -n "${5:-}" && ( ! -e "$2" || -d "$2" || ! -r "$2" || ! -s "$2" || "$_m" == *"$2 is not a record store ("* ) ]]; then
        local _own=""; _zb_rec_render_fix_v _fix "$2" "$5"; zb_rec_kept_hint_v _own "$2"
        if [[ "$_fix" != "$_own" ]]; then
            # The store's reason stays; only its "start a new store" goes.
            local _nre='^(.*)(: |\()move [^;)]*to start a new store\)?(.*)$'
            while [[ "$_m" =~ $_nre ]]; do
                _m="${BASH_REMATCH[1]}${BASH_REMATCH[3]}"
            done
            printf '%s: the record store did not carry out the call: %s; %s\n' "$3" "$_m" "$_fix"
            (( _nc )) && shopt -s nocasematch
            return 0
        fi
    fi
    case "$1" in
        0) ;;
        1) if [[ -n "$_m" ]]; then printf '%s: the record store did not carry out the call: %s\n' "$3" "$_m"
           else printf '%s: the record store did not carry out the call (record-store rc 1)\n' "$3"; fi ;;
        2) _zb_rec_render_fix_v _fix "$2" "${5:-}"
           printf '%s: the record store %s is broken (record-store rc 2)%s: zb_rec_check %s names why; %s\n' \
               "$3" "$2" "${_m:+: $_m}" "$2" "$_fix" ;;
        *) printf '%s: the record store answered rc %s\n' "$3" "$1" ;;
    esac
    (( _nc )) && shopt -s nocasematch
    return 0
}
