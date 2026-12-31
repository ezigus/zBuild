#!/usr/bin/env bash
# scripts/lib/record-render.sh — records drawn for a prompt and for people (ADR-067 §4).
# A record's text and fields are stored as written (ADR-077 §1), so each place
# they go masks secrets and escapes them for it:
#   a prompt   the reply form itself (§8): id, state and text, then one line per
#              field and per answer; a text that runs on carries on with "| ",
#              which the parser reads as more text, never as a record or a field
#   markdown   a comment or PR body: HTML and markdown marks escaped, nothing
#              GitHub would link left whole, newlines as " <br> "
#   terminal   a log: control characters replaced, newlines shown as ⏎
# Each draw reads the stages' files it is given, each record with every answer
# to it (record-view.sh). An id reaches people only once its stage's saved file
# holds it: a run killed before its snapshot could give that id again.
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_RENDER_LOADED:-}" ]] && return 0
_ZB_RECORD_RENDER_LOADED=1
# shellcheck source=./record-file.sh
source "${BASH_SOURCE[0]%/*}/record-file.sh"
# shellcheck source=./secret-patterns.sh
source "${BASH_SOURCE[0]%/*}/secret-patterns.sh"

# The rule for a credential's value is secret-patterns.sh's (credvalue).
_ZB_REC_RENDER_JQ="$_ZB_SECRET_CRED_JQ"'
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
def masks($m): gsub($spemblk; $m; "i") | credmask($m; $scred; $sgh; $saws)
  | reduce ($sgh, $saws, $spem) as $re (.; gsub($re; $m; "i")); def pats: masks("<secret>");
# Markdown is masked again once drawn: escaping can lengthen a short value past the credential minimum.
def patsmd: if test("api|secret|token|passw|gh[pousr]_|github_pat|akia|private"; "i") then masks("&lt;secret&gt;") else . end;
# Secrets are looked for with every invisible and control character taken out,
# so none can split one. With none found the text keeps its marks (cleanc
# shows them); with one found, the stripped text is drawn, masked.
def cleanc: explode | map(if ctl then 65533 else . end) | implode;
# Combining marks too: one inside a token breaks the patterns, yet it reads whole.
def combining: (. >= 768 and . <= 879) or (. >= 6832 and . <= 6911) or (. >= 7616 and . <= 7679)
  or (. >= 8400 and . <= 8447) or (. >= 65056 and . <= 65071);
# Any other mark (the Unicode category), tested one character at a time: a
# global replace would cost the square of the text.
def ismark: . >= 768 and ([.] | implode | test("^\\p{M}$"));
def strip: explode | map(select((invisible or ctl or combining or ismark) | not)) | implode;
def hassecret: strip | pats != .;
# The text as drawn is looked at too: a control first in a value shows as
# U+FFFD, which the patterns take as part of it.
def mask: (explode | map(select(invisible | not)) | implode) as $t | ($t | strip) as $u
  | ($u | pats) as $m | if $m != $u then $m
    else ($t | cleanc) as $c | if $c == $u then $t else ($c | pats) as $mc | if $mc != $c then $mc else $t end end end;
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
# For people: an id no saved copy holds is shown as new, wherever it is
# written, whatever touches it, whoever raised it, and whatever dash it
# is written with (a model writes U+2011 as readily as "-": a look-alike in an
# id is drawn as "-", one pass over the characters). A code is the last
# 5 or 6 characters before a dash and the number the first digits after it, so
# the text is split on dashes, with no scan of every token (a scan costs the
# square of the text in jq 1.7); each unsaved id found is then replaced where it
# is not followed by another digit, and the text masked again: "new test"
# before "oken=" would spell a secret.
# Any character not ASCII before a digit is read as "-" to find ids (hideids
# checks the code before it): a person reads it as a dash, so an id written with
# one is an id, and no list of look-alikes falls short. Only the ids found are
# replaced in the text; the rest is drawn as written.
def iddash: explode as $c | [range(0; $c | length) as $i | $c[$i]
    | if . > 127 and (($c[$i + 1] // 0) >= 48 and ($c[$i + 1] // 0) <= 57) then 45 else . end] | implode;
# A word from a file (a stage, state, kind or field name): masked, on one line.
def word: tostring | mask | gsub("[\\r\\n]+"; " ");
def hideids($kept; $kinds): . as $t | iddash as $x | ($x | split("-")) as $p
  | if ($p | length) < 2 then $t else
    # At each dash the code is the longest an id may be, its last 6 characters
    # when they are a code, else its last 5: the id a person reads, so a token is
    # never shown because a shorter reading of it is another, saved id.
    ([range(1; $p | length) as $k | ($p[$k][0:24] | capture("^(?<d>[0-9]+)").d) as $d
      | $p[$k - 1][-6:] as $s6 | [[$s6, $s6[-5:]][] | select(test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}$"))][0:1] as $v
      | select(($v | length) > 0)
      | if any($v[]; $kept[. + "-" + $d]) then {c: ([$v[] | select($kept[. + "-" + $d])][0]), d: $d, to: null}
        else {c: $v[0], d: $d, to: "new \([$v[] | $kinds[. + "-" + $d] | select(. != null)][0] // "record")"} end]
     | unique_by(.c + "-" + .d)) as $hit
  # Each id found is replaced in the text as written, whichever dash it has: a
  # saved one with its dash a dash, an unsaved one by what it is.
  | if ($hit | length) == 0 then $t
    else reduce $hit[] as $h ($t; gsub($h.c + "(-|[^\\x{0}-\\x{7F}])" + $h.d + "(?![0-9])"; $h.to // "\($h.c)-\($h.d)")) | mask end end;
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
'

# The secret patterns every draw masks with.
_zb_rec_render_pats() {
    _ZB_REC_PATS=(--arg sgh "$_ZB_SECRET_GH_RE" --arg saws "$_ZB_SECRET_AWS_RE" --arg spem "$_ZB_SECRET_PEM_RE"
        --arg scred "(?<k>$_ZB_SECRET_CRED_KEY)(?<v>$_ZB_SECRET_CRED_VAL)" --arg spemblk "${_ZB_SECRET_PEM_RE}[\\s\\S]*?(-----END [A-Z0-9 ]*PRIVATE KEY-----|\\z)")
}

# zb_rec_render_prompt <message> <file…> — what the message shows, drawn in the
# reply form: the records it carries, each once, in the state it holds for
# them, each with every answer to it: open ones, and owed ones. rc 2, nothing
# drawn, when a file cannot be used; rc 3 (the caller's) when a carried record
# is in none, or the message is not one zb_rec_message makes.
zb_rec_render_prompt() {
    local _msg="$1" _res; shift
    _zb_rec_render_pats
    _zb_rec_view_run "$_ZB_REC_RENDER_JQ"'
      def strs: type == "array" and all(.[]; type == "string");
      def viewtail: ($mraw | try fromjson catch null) as $m
        | if ($m | type) != "object" or ($m.carries | strs | not) or (($m.owes // []) | strs | not)
             or ($m.seen | type) != "object" or any($m.seen[]; type != "string")
             or ($m.kinds | type) != "object" or any($m.kinds[]; type != "string")
          then "SETUP the message is not a message (its carried ids, their states and kinds): make it with zb_rec_message"
          else (map({key: .id, value: .}) | from_entries) as $ix
          | (($m.owes // []) | map({key: ., value: true}) | from_entries) as $owed
          | (reduce $m.carries[] as $c ({seen: {}, ids: []}; if .seen[$c] then . else .seen[$c] = true | .ids[.ids | length] = $c end) | .ids) as $ids
          | [$ids[] | select($ix[.] == null)] as $gone
          | if ($gone | length) > 0 then "SETUP no file given holds \($gone | join(" ")) (carried by the message): make the message with zb_rec_message from these files"
            else [$ids[] | $ix[.] | . as $r | ($m.seen[$r.id] // $r.state) as $st
              | select($owed[$r.id] or (($rules[$r.kind].closed // []) | index($st) | not))
              | "\($r.id): \($st | word | cleanc) — \($r.text | onprompt)"
                # A list its kind marks lines: one field line an item (#2678).
                # A quote that is its text is not drawn again (§4); the quote shown is that of its latest words (ADR-077 §9).
                + ([$r | rec_fields | del(.raised) | to_entries[] | . as $f
                    | select($f.key != "quote" or (($f.value | word) != ($r.text | word)))
                    | if ($rules[$r.kind].fields[$f.key].lines == true) and ($f.value | type) == "array"
                      then ($f.value[] | "\n\($f.key | cleanc): \(tostring | onprompt)")
                      else "\n\($f.key | cleanc): \($f.value | val | onprompt)" end] | join(""))
                # A finding several kinds may fix (a failing test: test and
                # change) is shown to a stage of each: each changes only its
                # own kind, and only when that is the right fix (D-3).
                + ([$r | f_kinds[]] as $fk | if ($fk | length) > 1
                   then "\nEither \($fk | map("a \(tostring | cleanc)") | join(" or ")) may fix this. Look only for a change of the kind you keep, and make it only if it is the right fix; if it is not, change nothing and answer not-mine, saying why."
                   else "" end)
                # Its latest three answers, each at most 500 characters, the
                # earlier ones counted (ADR-067 §7'"'"'s caps; review on #2718).
                + (($r.answers | length) as $na | if $na > 3 then "\n(\($na - 3) earlier answers not shown)" else "" end)
                + ([$r.answers[-3:][] | "\nanswered \(.state | word | cleanc) (seen \(.seen | word | cleanc)\(if .current then "" else ", before its latest move" end)) — \(.text | if length > 500 then .[:499] + "…" else . end | onprompt)"] | join(""))]
            | join("\n\n") end end;' "${_ZB_REC_PATS[@]}" --rawfile mraw /dev/fd/5 -- "$@" 5<<< "$_msg" || return
    _res="$_ZB_REC_VIEW_OUT"
    [[ -z "$_res" ]] || printf '%s\n' "$_res"
}

# zb_rec_render_lines_v <var> <kinds> <makers> <file…> — each record of the
# kinds (space-separated) not in one of its kind's closed states, as the line a
# stage answers by id until it moves to the reply form (#2677, decided
# 2026-12-04): `<raiser>` US `<targets>` US `- <id>: <text> — <quote> —
# <failure>`, masked and on one line, in the files' order; left in
# <var>, no subshell. rc 2 or 3, nothing drawn, as the view's.
# <makers> is the run's (zb_records_makers_run_v). A finding's targets (#2677
# step 4) are the stages to show it: for each kind it names (kinds, and those a
# not-mine answer re-points to), the creators of the records of that kind it
# names (about, by their prefix), or with none of that kind named, every
# creator of the kind; "-" when that is no stage. A not-mine answer counts while
# it is its stage's latest, and is drawn after the line. A record of any other
# kind has none: every stage that sees its kind is shown it.
zb_rec_render_lines_v() {
    local -n _zrl="$1"; local _kinds="$2" _makers="$3"; shift 3
    _zrl=""
    _zb_rec_render_pats
    _zb_rec_view_run "$_ZB_REC_RENDER_JQ"'
      def failtail: ((.fields | objects | .failure | strings) // "") | if . != "" then " — \(word | cleanc)" else "" end;
      def viewtail: ($kinds | split(" ") | map(select(. != "")) | map({key: ., value: true}) | from_entries) as $k
        | makermaps($makers) as $m | (map({key: .id, value: .kind}) | from_entries) as $kindof
        | [.[] | . as $r | select($k[$r.kind] and ((($rules[$r.kind].closed // []) | index($r.state)) | not))
            | ($r | rec_quote) as $q
            | ($r | notmine) as $nm
            | (if ($r | isfinding | not) then ""
               else ($r | targets($m; $kindof)) | if length == 0 then "-" else join(" ") end end) as $tg
            | "\($r.by | word | cleanc)\u001f\($tg)\u001f- \($r.id): \($r.text | word | cleanc)"
              + (if $q != "" and ($q | word) != ($r.text | word) then " — \($q | word | cleanc)" else "" end)
              + ($r | failtail)
              + ([$nm[] | "; answered not-mine: \(.text | word | cleanc)"] | join(""))] | join("\n");' \
        "${_ZB_REC_PATS[@]}" --arg kinds "$_kinds" --arg makers "$_makers" -- "$@" || return
    _zrl="$_ZB_REC_VIEW_OUT"
}

# zb_rec_render_sections_v <var> <self> <kinds> <makers> <seen> <kinds-text> <by> <file…>
# — the records a stage (<self>, its manifest id) is shown in Records, grouped by
# kind, each group headed by its kind's description (<kinds-text>) and, holding
# another's, its answer line. The router's choice (stagesel, record-view.sh), so
# its message carries the same. In full, `- <id> (<marks>): <text>` with its fields
# and latest answers: its own open records, findings meant for it, records of the
# kinds it answers (<kinds>: "<answers>|<sees>") with no status from it since they
# changed, open ones of kinds it sees, and what the call answers
# (ZBUILD_CALL_ANSWERS). One line each those it answered; its own done or closed
# as short lists, 40 each, then how many more. <by>: the name
# its records carry (<self> when empty). Left in <var>; rc 2 or 3 as the view's.
zb_rec_render_sections_v() {
    local -n _zrs="$1"; local _self="$2" _sees="$3" _mk="$4" _seen="$5" _kt="$6" _by="${7:-$2}"; shift 7
    _zrs=""
    _zb_rec_render_pats
    _zb_rec_view_run "$_ZB_REC_RENDER_JQ"'
      def capids: (.[0:40] | join(", ")) + (if length > 40 then " (\(length - 40) more)" else "" end);
      def short: .text | word | cleanc | if length > 100 then .[0:100] + "…" else . end;
      def failtail: ((.fields | objects | .failure | strings) // "") | if . != "" then " — \(word | cleanc)" else "" end;
      def fullline($am; $m): . as $r | ($r | rec_quote) as $q
        # Its state past the first, and why; its marks, with its words when this stage answered it (ADR-067 §2); words cut at 1000.
        | ($r | rec_was($by)) as $was
        | [(if $r.state == ($rules[$r.kind].initial // $r.state) then empty else "\($r.state | word | cleanc)\(($r.history // [])[-1] | (.why // .text // "") | if . != "" and . != $r.text then " — \(word | cleanc)" else "" end)" end),
           (if $am[$r.id] then "answer this" else empty end),
           (if $was != null then "changed since you answered it" else empty end)] as $tags
        | "- \($r.id)\(if ($tags | length) > 0 then " (\($tags | join("; ")))" else "" end): \($r.text | word | cleanc | if length > 1000 then "\(.[0:1000]) (cut: 1000 of \(length) characters)" else . end)"
          + (if ($was // "") != "" and ($was | word) != ($r.text | word) then " (when you answered it: \($was | word | cleanc))" else "" end)
          + (if $q != "" and ($q | word) != ($r.text | word) then " — \($q | word | cleanc)" else "" end)
          + ($r | failtail)
          + (if ($r.fields.type // "") != "" then "; type: \($r.fields.type | word | cleanc)" else "" end)
          + ([$r | f_about[] | "; about \(tostring | word | cleanc)"] | join("")) + ([$r | f_kinds[] | "; \(tostring | word | cleanc) must change"] | join(""))   # what it is about, the kind that must change (audit A2)
          # Every other field its kind declares (ADR-067 §4); never who raised it (§3), nor a file where an output is (§1).
          + ([($rules[$r.kind].fields // {}) | keys_unsorted[] | select(IN("quote", "failure", "type", "about", "fix", "raised", "log", "same_as") | not) as $k
              | ($r.fields | objects | .[$k]) | select(. != null and . != false and . != "" and . != [])
              | "; \($k): \(if type == "array" then to_entries | map("[\(.key + 1)] \(.value | tostring)") | join(" ") else tostring end | word | cleanc)"] | join(""))
          + ([$r.fields | objects | .same_as | strings | "; same kind as \(word | cleanc): its fix covered the case, not the outcome — fix both for the outcome"] | join(""))
          + ([($r.answers // []) | map(objects | select(.current != false)) | group_by(.by)[] | last
              | "; answered \(.state | word | cleanc): \(.text | word | cleanc)"] | join(""))
          + (if ($r | toauthorok($m)) and $r.by != $by then "; may also be answered \($rules[$r.kind].to_author // [] | join(" or "))" else "" end);
      # A group holding another'"'"'s records is headed by its kind'"'"'s answer
      # words, from the kind'"'"'s rules (audit B: F9): any kind but a finding may
      # also be answered by a finding about it.
      def answerline($k): (($rules[$k].answers // []) - ($rules[$k].to_author // [])) as $w
        | if ($w | length) == 0 then error("the kind \($k) has no answer words: its rules file must name them") else . end
        | "Answer each by its id: " + (if ($w | length) > 1 then ($w[:-1] | join(", ")) + " or " + $w[-1] else ($w | join("")) end)
          + (if $rules[$k].fields.about.holds == "id" then "" else ", or raise a finding about it" end);
      def viewtail: . as $v | makermaps($makers) as $m
        # What the call answers (ZBUILD_CALL_ANSWERS, else those of a main call): drawn in
        # full whatever its status, with each record it names, and marked (ADR-067 §2 §4);
        # a finding drawn in full draws the earlier one it names as the same kind (same_as).
        | ($v | map({key: .id, value: .}) | from_entries) as $byid | [$answers | splits("\\s+") | select(. != "")] as $al
        | ([$al[], ($al[] | $byid[.] // empty | .fields | objects | .. | strings | select($byid[.] != null))] | map({key: ., value: true}) | from_entries) as $jd
        | ($v | donemap(seenmap($seen); $m)) as $dm
        | ($v | stagesel($by; $self; ($sees | kindlist(0)); ($sees | kindlist(1)); $m; $dm) | map(if $jd[.r.id] then .how = "full" else . end)) as $sel0
        | ([$sel0[] | select(.how == "full") | .r.fields | objects | .same_as | strings | {key: ., value: true}] | from_entries) as $sa
        | ($sel0 | map(if $sa[.r.id] then .how = "full" else . end)) as $sel | ($sel + (([$sel[].r.id | {key: ., value: true}] | from_entries) as $in | [$v[] | select(($jd[.id] or $sa[.id]) and ($in[.id] | not)) | {r: ., how: "full", g: .kind}])) as $items
        | (if $aset == "1" then $al else [($sel | selowes($by; $self; $dm), seldue($by; $self; $dm))[]] end | map({key: ., value: true}) | from_entries) as $am
        | ([$kt | split("\n")[] | capture("^- (?<k>[a-z-]+): (?<d>.*)$")? | {key: .k, value: .d}] | from_entries) as $desc
        | [($items | map(.g) | onceeach)[] as $g | [$items[] | select(.g == $g)] as $gi
            | [$gi[] | select(.how == "full") | .r] as $fu | [$gi[] | select(.how == "index") | .r] as $ix
            # Each kind is described once, by what it is (#2860).
            | ($desc[$g] // "") as $dd
            | "### \($g): \($dd)"
              + (if ($sees | kindlist(1) | index([$g])) != null then "\nYou read these: give them no answer" elif any(($fu + $ix)[]; .by != $by) then "\n" + answerline($g) else "" end)
              + ((first(($rules[$g].fields // {}) | to_entries[] | select(.value.within != null) | .key) // null) as $pk   # pieces: judged, said once (ADR-077 §2)
                  | if $pk != null and ($fu | length) > 0 then "\nJudge each piece of work each of these names (its \($pk) lines, or its words when it has none) against the records it names; a piece, or any part of one, that none of them needs is a finding naming that piece" else "" end)
              + ($fu | map("\n" + fullline($am; $m)) | join(""))
              + ($ix | map("\n  · \(.id) (\(.kind)\(if (.fields.type // "") != "" then ", \(.fields.type | word | cleanc)" else "" end)): \(short)") | join(""))
              # Its own closed records (audit F30): each list 40 at most, then how many more.
              # A judged-wrong reason is the one the move into that state gave, never words said again in it.
              + ([$gi[] | select(.how == "done") | .r.id] | if length > 0 then "\nDone, leave as is: " + capids else "" end)
              + ([$gi[] | select(.how == "author") | .r.id] | if length > 0 then "\nLeft to the issue'"'"'s author (the issue does not ask for them), never raise again: " + capids else "" end)
              # A removed one with its words and why: never made again under a new id.
              + ([$gi[] | select(.how == "gone") | .r] | if length > 0 then "\nRemoved, never bring back:"
                  + (.[0:40] | map("\n  · \(.id) — \(.text | word | cleanc)\(.text as $t | ((.history // [])[-1] | .why // .text // "") | if . != "" and . != $t then " (removed: \(word | cleanc))" else "" end)") | join(""))
                  + (if length > 40 then "\n(\(length - 40) more)" else "" end) else "" end)
              + ([$gi[] | select(.how == "wrong") | .r] | if length > 0 then "\nJudged wrong — raise again only with new evidence:"
                  + (.[0:40] | map(. as $w | "\n  · \($w.id) — \(($w.history // []) as $h | ([range(0; $h | length) as $i | select($h[$i].state == rec_knockedto and ($i == 0 or $h[$i - 1].state != rec_knockedto)) | $h[$i] | .text // .why // empty] | last) // "" | word | cleanc)") | join(""))
                  + (if length > 40 then "\n(\(length - 40) more)" else "" end) else "" end)]
        | join("\n\n");' \
        "${_ZB_REC_PATS[@]}" --arg self "$_self" --arg sees "$_sees" --arg makers "$_mk" --arg seen "$_seen" --arg kt "$_kt" --arg by "$_by" --arg answers "${ZBUILD_CALL_ANSWERS:-}" --arg aset "${ZBUILD_CALL_ANSWERS+1}" -- "$@" || return
    _zrs="$_ZB_REC_VIEW_OUT"
}

# zb_rec_render_people <saved-folder> <markdown|terminal> <file…> — every record
# in the files, with its statuses, fields and answers, escaped for where it
# goes; an id no saved file in <saved-folder> holds is shown as new. A saved
# JSON that is no records file (a result) counts only by the ids it holds as
# objects' ids, unless named like a file drawn. rc 2, nothing drawn, for a file
# that cannot be used; rc 3 (the caller's) for an unknown place or no saved folder
# named, and when the records are drawn with no id because a saved copy cannot
# be used, said why; no saved copy yet is rc 0.
zb_rec_render_people() {
    local _sv="$1" _where="$2" _res _s _i=0 _kb=0 _head
    shift 2
    [[ "$_where" == markdown || "$_where" == terminal ]] || { _zb_rec_fail "records are drawn for markdown or terminal, not ${_where@Q}"; return 3; }
    [[ -n "$_sv" ]] || { _zb_rec_fail "no saved folder was named: name the saved folder, even one not written yet"; return 3; }
    # Every saved copy in the folder: an id any of them holds may be shown.
    local -a _sargs=()
    local _names="" _d
    for _d in "$@"; do _names+="${_d##*/}"$'\n'; done
    for _s in "$_sv"/*.json; do
        [[ -e "$_s" || -L "$_s" ]] || continue
        if [[ ! -f "$_s" || ! -r "$_s" || ! -s "$_s" ]]; then
            _zb_rec_fail "the saved copy $_s cannot be used: zb_rec_check $_s names why; no id is shown"; _kb=1
        else _sargs+=(--rawfile "s$_i" "$_s" --arg "sp$_i" "$_s"); _i=$((_i + 1)); fi
    done
    _zb_rec_render_pats
    _zb_rec_view_run "$_ZB_REC_RENDER_JQ"'
      def viewtail: . as $view
        # A saved file that is no records file (a stage'"'"'s result beside it) is
        # never read as a copy; one named like a file drawn is, and must be sound.
        | ($names | split("\n")) as $drawn
        | [range(0; $ns) as $i | ($ARGS.named["s\($i)"] | parsed(.)) as $pp
            | {path: $ARGS.named["sp\($i)"], d: (if ($pp | length) == 1 and ($pp[0] | sound) then $pp[0] else null end),
               recs: (($pp | length) == 1 and ($pp[0] | type == "object" and has("records"))), pp: $pp}] as $saved
        # Any other saved file is saved output too: an id it holds as an
        # object'"'"'s id (a requirement, a step of the plan) may be shown; an id only
        # named inside a text (the issue'"'"'s own words) is not saved by that.
        | ([$saved[] | select(.recs | not) | .pp[] | .. | objects | .id? | strings
            | select(test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]{1,15}\\z")) | {key: ., value: true}] | from_entries) as $other
        | ([$saved[] | select(.d == null and (.recs or ((.path | split("/") | last) as $n | any($drawn[]; . == $n)))) | .path][0]) as $badsaved
        | [$saved[] | select(.d != null)] as $saved
        | (if $kb == 1 or $badsaved != null then {} else ([$saved[].d.records[] | {key: .id, value: true}] | from_entries) + $other end) as $kept
        | ($view | map({key: .id, value: .kind}) | from_entries) as $kinds
        # A word from a file is drawn as text is: masked, on one line, ids hidden.
        | def w: word | hideids($kept; $kinds); .
        | (if $badsaved != null then "keptbad \($badsaved)" else "ok" end),
          ([$view[] | (if $kept[.id] then .id else "new \(.kind)" end) as $label
            | (if (.statuses | length) == 0 then "" else "; status " + ([.statuses[] | "\(.state) by \(.by)"] | join(", ")) end) as $vd
            | if $where == "markdown"
              then "- **\($label | w | onmd)** (\("\(.state)\($vd)" | w | onmd)): \(.text | mask | hideids($kept; $kinds) | onmd)"
                + ([rec_fields | del(.raised) | to_entries[] | "\n  - \(.key | onmd): \(.value | val | mask | hideids($kept; $kinds) | onmd)"] | join(""))
                + ([.answers[] | "\n  - answer from \(.by | w | onmd) (\(.state | w | onmd), seen \(.seen | w | onmd)): \(.text | mask | hideids($kept; $kinds) | onmd)"] | join(""))
              else "\($label | w | onterm) [\("\(.state)\($vd)" | w | onterm)] \(.text | mask | hideids($kept; $kinds) | onterm)"
                + ([rec_fields | del(.raised) | to_entries[] | "\n    \(.key | onterm): \(.value | val | mask | hideids($kept; $kinds) | onterm)"] | join(""))
                + ([.answers[] | "\n    answer from \(.by | w | onterm) [\(.state | w | onterm), seen \(.seen | w | onterm)]: \(.text | mask | hideids($kept; $kinds) | onterm)"] | join("")) end]
          | join("\n"));' "${_ZB_REC_PATS[@]}" --arg where "$_where" --argjson kb "$_kb" --argjson ns "$_i" --arg names "$_names" "${_sargs[@]+"${_sargs[@]}"}" -- "$@" || return
    _res="$_ZB_REC_VIEW_OUT"
    IFS= read -r _head <<< "$_res"; _res="${_res:${#_head}+1}"
    if [[ "$_head" == "keptbad "* ]]; then
        _zb_rec_fail "the saved copy ${_head#keptbad } cannot be used: zb_rec_check ${_head#keptbad } names why; no id is shown"; _kb=1
    fi
    [[ -z "$_res" ]] || printf '%s\n' "$_res"
    return $(( _kb ? 3 : 0 ))
}

# zb_rec_status_line <rc> <file> <stage> [library's message] [saved folder] —
# what the status line says of a stage's records write or read (the library's
# rc, not a reply take's), not of a draw:
# nothing for rc 0. rc 1 says the call was not carried out, in the library's
# own words (masked); rc 2 that the file cannot be used and what to do; rc 3
# that it could not be written (the disk or the setup); the library's words
# last. Starts no process.
zb_rec_status_line() {
    [[ "$1" == 0 ]] && return 0
    local _m="${4:-}" _sf _a _t
    # Printable ASCII only: an invisible character drops out, so a secret it
    # split is whole again for the mask, and no control or escape passes. Bytes,
    # so the caller's locale does not matter.
    local LC_ALL=C
    # Bounded first, as the dash loop below rescans the message at each run it
    # reads; cut at a space, so never inside an id (with none, nothing is kept).
    if (( ${#_m} > 8000 )); then _m="${_m:0:8000}"; [[ "$_m" == *' '* ]] && _m="${_m% *}" || _m=""; fi
    _a="${_m//[^ -~$'\n']/}"
    # A run of characters not ASCII right after an id's code, before a digit, is
    # read as its dash (as people read it, §9). A dash only splits a token, never
    # makes one, so this copy is used unless the first holds a secret.
    local _dre=$'([A-Z]{2}[A-Z][A-Z0-9]{2,3})[\x80-\xff]+([0-9])'
    while [[ "$_m" =~ $_dre ]]; do _m="${_m/"${BASH_REMATCH[0]}"/"${BASH_REMATCH[1]}-${BASH_REMATCH[2]}"}"; done
    _m="${_m//[^ -~$'\n']/}"
    zbuild_mask_secrets_v _t "$_a"; [[ "$_t" == "$_a" ]] || _m="$_a"
    _m="${_m//$'\n'/; }"; _m="${_m//record-file: /}"
    # A private key goes whole, from its header on: the scan's pattern is its
    # header only, and the library's lines are joined here.
    local _nc=0; shopt -q nocasematch && _nc=1; shopt -s nocasematch
    [[ "$_m" =~ $_ZB_SECRET_PEM_RE ]] && _m="${_m%%"${BASH_REMATCH[0]}"*}<secret>"
    # Ids are matched with case, whatever the caller set; its setting is put
    # back at each return.
    shopt -u nocasematch
    zbuild_mask_secrets_v _m "$_m"
    # An id reaches people only once a saved copy holds it: any other is said as
    # "a new <kind>" (its kind from the stage's file, else "record"), whichever
    # stage's it is. A record starts
    # {"id":..,"kind":..}, which no answer or field may. A token is read as the
    # longest id in it, as a person reads it: never as a shorter one that another
    # stage saved. A few ids are looked up by one regex match per file; more, by
    # indexing each file once.
    local _keep="" _other="" _st="" _rest="$_m" _out="" _id _c _p _n=0 _k
    local -A _said=() _kk=() _sk=() _ok=()
    local _j
    local -a _ids=() _parts=()
    while [[ "$_rest" =~ [A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+ ]]; do
        _ids+=("${BASH_REMATCH[0]}"); _rest="${_rest#*"${BASH_REMATCH[0]}"}"
    done
    if (( ${#_ids[@]} > 0 )); then
        # Every saved copy in the folder: an id any of them holds may be shown.
        if [[ -n "${5:-}" ]]; then
            for _sf in "$5"/*.json; do
                [[ -f "$_sf" && -r "$_sf" ]] || continue
                IFS= read -r -d '' _p < "$_sf" || :
                # A records file holds its records; any other saved file is saved
                # output too: an id it holds as an object's id may be shown, never
                # one only named inside a text (a quote inside a string is escaped).
                if [[ "$_p" == '{"output":1,'*'"records":['* ]]; then _keep+="$_p"; else _other+=" $_p "; fi
            done
        fi
        [[ -f "$2" && -r "$2" ]] && { IFS= read -r -d '' _st < "$2" || :; }
        # The other saved files' object ids: for many ids, indexed once (each
        # piece after a "id" key not escaped inside a string, its byte before
        # no \); for a few, one regex each.
        if [[ -n "$_other" ]] && (( ${#_ids[@]} > 8 )); then
            mapfile -d $'\001' -t _parts <<< "${_other//\"id\"/$'\001'}"
            for (( _j = 1; _j < ${#_parts[@]}; _j++ )); do
                [[ "${_parts[_j-1]: -1}" == '\' ]] && continue
                [[ "${_parts[_j]:0:64}" =~ ^[[:space:]]*:[[:space:]]*\"([A-Z0-9-]{1,40})\" ]] && _ok[${BASH_REMATCH[1]}]=1
            done
        fi
        if (( ${#_ids[@]} > 8 )); then
            mapfile -d '{' -t _parts <<< "$_keep"
            for _p in "${_parts[@]}"; do [[ "$_p" == '"id":"'* && "$_p" =~ ^\"id\":\"([^\"]*)\",\"kind\":\"([^\"]*)\" ]] && _kk[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"; done
            mapfile -d '{' -t _parts <<< "$_st"
            for _p in "${_parts[@]}"; do [[ "$_p" == '"id":"'* && "$_p" =~ ^\"id\":\"([^\"]*)\",\"kind\":\"([a-z][a-z-]{0,30})\" ]] && _sk[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"; done
            _n=1
        fi
        for _id in "${_ids[@]}"; do
            [[ -n "${_said[$_id]+x}" ]] && continue
            _said[$_id]="a new record"
            _c="$_id"
            while [[ "$_c" =~ ^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+$ ]]; do
                if (( ${#_ids[@]} > 8 )); then [[ -n "${_ok[$_c]+x}" ]] && { _said[$_id]="$_id"; break; }
                else local _ore='(^|[^\\])"id"[[:space:]]*:[[:space:]]*"'"$_c"'"'
                    [[ "$_other" =~ $_ore ]] && { _said[$_id]="$_id"; break; }; fi
                if (( _n )); then
                    [[ -n "${_kk[$_c]+x}" ]] && { _said[$_id]="$_id"; break; }
                    [[ -n "${_sk[$_c]+x}" ]] && { _said[$_id]="${_id%"$_c"}a new ${_sk[$_c]}"; break; }
                else
                    # A kind is a kind's word: anything else read here is said as "record".
                    local _re='\{"id":"'"$_c"'","kind":"([^"]*)"'
                    [[ "$_keep" =~ $_re ]] && { _said[$_id]="$_id"; break; }
                    [[ "$_st" =~ $_re ]] && { _k="${BASH_REMATCH[1]}"; [[ "$_k" =~ ^[a-z][a-z-]{0,30}$ ]] || _k=record
                        _said[$_id]="${_id%"$_c"}a new $_k"; break; }
                fi
                break
            done
        done
        _rest="$_m"
        for _id in "${_ids[@]}"; do
            _out+="${_rest%%"$_id"*}${_said[$_id]}"; _rest="${_rest#*"$_id"}"
        done
        # Masked again: "a new test" before "oken=" would spell a secret.
        zbuild_mask_secrets_v _m "$_out$_rest"
    fi
    # One status line: cut to 2,000 characters once ids are hidden (a hidden id
    # is longer), never inside an id.
    if (( ${#_m} > 2000 )); then
        if [[ "${_m:2000:1}" == [A-Z0-9-] ]]; then _m="${_m:0:2000}"; _m="${_m%"${_m##*[!A-Z0-9-]}"}"
        else _m="${_m:0:2000}"; fi
    fi
    local _line="" _first=""
    case "$1" in
        0) ;;
        1) _line="$3: the records file did not carry out the call${_m:+: $_m}"
           [[ -n "$_m" ]] || _line+=" (record-file rc 1)" ;;
        2) [[ -d "$2" ]] && _first="$2 is a folder: move it aside, then "
           [[ -e "$2" && ! -d "$2" && ! -r "$2" ]] && _first="make $2 readable, then "
           _line="$3: the records file $2 cannot be used (record-file rc 2): ${_first}zb_rec_check $2 names why; $_ZB_REC_FIX${_m:+ (the library said: $_m)}" ;;
        3) _line="$3: the records file $2 could not be used as set up (record-file rc 3): fix what the library said (the disk, the folder, the rules, the files given, jq), then try again${_m:+ (the library said: $_m)}" ;;
        *) _line="$3: the records file answered rc $1" ;;
    esac
    # The library's masked words always come last: nothing joined after them can
    # complete a credential their last word began, or be hidden by one.
    # No control character to its end (the caller's path and stage were joined
    # in after the first filter): a letter outside ASCII in a path stays.
    _line="${_line//[$'\001'-$'\037'$'\177']/}"; _line="${_line//$'\302'[$'\200'-$'\237']/}"
    [[ -z "$_line" ]] || printf '%s\n' "$_line"
    (( _nc )) && shopt -s nocasematch
    return 0
}
