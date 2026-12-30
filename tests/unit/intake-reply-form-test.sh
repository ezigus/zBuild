#!/usr/bin/env bash
# tests/unit/intake-reply-form-test.sh — intake's two calls reply in the one
# record reply form, through the one take every stage uses, and intake keeps
# no list of its own (#2678 R1, ADR-067 §5, ADR-069 §2; decided with the user
# 2026-12-06: every rebuilt stage in the new shape).
#
# Why: intake's writing call wrote REQUIREMENT: / LIMIT: / REMOVED: lines that
# its own parser turned into a list, the list into records, and the records
# back into the list for the next run. Each model now writes records in the
# shared form, and intake's rules are held on them as the shared take's hook.
#
# IR1 [change] the writing call is shown the issue's parts, each numbered in
#              the record that holds it, under Records (HYTEXT-1:2), never a
#              comment, and intake's own open records drawn by the shared
#              renderer in the reply form
# IR2 [change] its reply in the reply form makes requirement records under the
#              next number for their code, each its source and, for a limit,
#              limit: true; a line in the old form (REQUIREMENT: …) is a form
#              problem, asked again
# IR3 [change] each new requirement, from either call, is held to intake's
#              rules: its source names parts the issue has — asked again
#              once, naming it, then unusable (an item label: IR16); not the
#              issue's own words, a limit as any other — asked again once,
#              then kept and noted
# IR13 [change] (#2887) a requirement left out for a line the reader cannot use
#              is noted as left out, never as kept
# IR12 [change] (#2678) an edit is held as a creation is: a requirement made a
#              limit by a later reply (limit: true under its line), its words
#              the issue's, is taken as a new limit in those words would be
# IR4 [change] a removal moves a record to removed with its why; a limit is
#              removed only once the issue no longer states its words; new
#              words for a held requirement are a change that starts it over
#              (ADR-077; audit A2)
# IR5 [change] an edited issue: a changed body is a new text record and the
#              old one superseded; a requirement whose words are still in the
#              issue is left as it is (its statuses still count), one whose
#              words are gone is
#              moved to rejudge, and the writing call owes it a move — to open
#              with its words, or to removed
# IR6 [change] a question is a finding the call writes in the reply form
#              (kind: finding, quote: the issue's words); its quote is held to
#              the issue — asked again once, then left out and noted, never
#              stopping intake; intake fills its type, fix (issue-text) and
#              about: the one current issue text holding its quote, else the
#              first (it_about, intake's reader, read by every stage that
#              raises a question; audit A2); the check alone closes it
# IR7 [change] the check replies in the same form through the same take: it
#              may close a question or raise a finding, and nothing else — a
#              check that makes or removes a requirement is asked again (audit
#              E, F15: the check never changes the list)
# IR14 [change] the check is shown the question form, in the words its reader
#              holds a question to; a question it writes so is kept, and
#              intake goes on
# IR15 [change] a source written as a record is shown (with its list marker,
#              [1] HYTEXT-1:2) is the source it names
# IR16 [change] an issue sentence that names another of its items by its label
#              (R1) cannot become a requirement: the first reply that writes it
#              ends the take, asking nothing again and calling no check; intake
#              raises a finding whose words name the sentence and the label, for
#              the issue's author (its fix a kind only the author can settle,
#              waiting on intake), and its reason says so; a later run on the
#              reworded issue closes it
# IR17 [change] only the issue's own sentence stops the run: a requirement
#              naming a label in words the issue never wrote is an ordinary
#              one not in its words (asked again once, then kept); a reworded
#              requirement is held the same; and once a labelled sentence is
#              read the run stops whatever else the reply got wrong, asking
#              nothing again; an item's own leading label (R1: ...) names no
#              other item
# IR8 [change] nothing builds or reads a list: the summary and what changed
#              are drawn from the records; the stop word alone changes nothing
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
setup_test_env "intake-reply-form"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" ZBUILD_RUN_ID="intake-reply-form" ZBUILD_STAGE_TRY=1 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../plugins/agent/intake/plugin.sh
source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
set +e

P="$TEST_TEMP_DIR/prompts"
W=() C=()
# The model, at our innermost wrapper (ADR-012): the writing call answers W[n]
# on its n-th ask, the check C[n] (the last one again when asked more).
_route_call_claude() {
    local n
    printf '%s\n\x1e\n' "$2" >> "$P"
    if [[ "$2" == *"Your job: check the list"* ]]; then
        n="$(grep -c 'Your job: check the list' "$P")"; (( n > ${#C[@]} )) && n=${#C[@]}
        # F15: holds on each requirement the reply does not name.
        _ROUTE_RESPONSE="${C[n-1]}"$'\n\n'"$(zb_test_intake_holds "$2" | grep -v -F -f <(grep -o '^RQ[A-Z0-9]*-[0-9]*' <<< "${C[n-1]}"; echo '@none@'))"
    else
        n="$(grep -c 'Your job: list every requirement' "$P")"; (( n > ${#W[@]} )) && n=${#W[@]}
        _ROUTE_RESPONSE="${W[n-1]}"
    fi
    return 0
}
ISSUE="$(jq -nc '{title: "Add a flag", body: "- R1: Add a --flag option.\n\nPrint its value when set.\n\n- Do not change the exit code\n\nSee R1 above.", comments: [
    {id: "C1", author: {login: "ann"}, authorAssociation: "OWNER", body: "A comment no stage reads."}]}')"
_go() {   # <dir> [issue] — intake's requirements for the issue; rc|outcome
    : > "$P"; mkdir -p "$1"
    zb_test_intake_blocks "$1" "${2:-$ISSUE}"; _intake_write_requirements "$1" "${2:-$ISSUE}" "$1/hydrate-output.json"; printf '%s|%s' "$?" "${_INTAKE_REQ_OUTCOME:-}"
    printf '%s' "${_INTAKE_REQ_NOTES:-}" > "$TEST_TEMP_DIR/notes"
}
_prompt() { awk -v n="$1" 'BEGIN{RS="\x1e\n"} NR==n' "$P"; }
_asks() { grep -c "$1" "$P"; }
_rec() { jq -r "$1" "$2/intake-output.json" 2>/dev/null; }
assert_not_contains() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi; }

# ── IR1 / IR2 / IR8 ──────────────────────────────────────────────────────────
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQPRNT: open — Print its value when set.\nsource: HYTEXT-1:3\n\nRQCODE: open — Do not change the exit code\nsource: HYTEXT-1:4\nlimit: true')
C=('LOOP_COMPLETE')
A1="$TEST_TEMP_DIR/a1"; _r="$(_go "$A1")"
assert_eq "[IR8] the list is written from the replies; the stop word alone changes nothing" "0|" "$_r"
_p1="$(_prompt 1)"
assert_contains "[IR1] the writing call sees each part numbered in its record, under Records: the title first" "$_p1" "- HYTEXT-1: the issue body: Add a flag; form: body; parts: [1] Add a flag [2]"
assert_contains "[IR1] ...each part of the body" "$_p1" " [3] Print its value when set. [4]"
assert_not_contains "[IR1] ...never a comment" "$_p1" "A comment no stage reads."
assert_eq "[IR2] each new requirement a record under the next number, its source and words" \
    "RQFLAG-1 open HYTEXT-1:2 Add a --flag option.|RQPRNT-1 open HYTEXT-1:3 Print its value when set.|RQCODE-1 open HYTEXT-1:4 Do not change the exit code" \
    "$(_rec '[.records[] | select(.kind == "requirement") | "\(.id) \(.state) \(.fields.source | join(",")) \(.text)"] | join("|")' "$A1")"
assert_eq "[IR2] ...a limit's limit true" "true" "$(_rec '.records[] | select(.id == "RQCODE-1") | .fields.limit' "$A1")"
_p2="$(_prompt 2)"
assert_contains "[IR1] the check sees intake's records drawn in the reply form" "$_p2" $'RQCODE-1: open — Do not change the exit code\nlimit: true\nsource: HYTEXT-1:4'
_intake_pass_summary_write "$TEST_TEMP_DIR/s1.md" 1 "$A1/intake-output.json" "" "Add a flag" > /dev/null 2>&1
assert_contains "[IR8] the summary is drawn from the records" "$(cat "$TEST_TEMP_DIR/s1.md" 2>/dev/null)" "2 requirement(s): RQFLAG-1, RQPRNT-1; 1 limit(s): RQCODE-1"

# The second run on the same records: the writing call sees them in the reply form.
W=('LOOP_COMPLETE'); C=('LOOP_COMPLETE')
ISSUE2="$(jq -c '.body += "\n\nAlso print it in hex."' <<< "$ISSUE")"
_r="$(_go "$A1" "$ISSUE2")"
assert_contains "[IR1] a later run's writing call is shown intake's own records in the reply form" "$(_prompt 1)" "- RQFLAG-1: Add a --flag option.; source: [1] HYTEXT-1:2"

# ── IR2: the old form is a form problem ─────────────────────────────────────
W=('REQUIREMENT: RQFLAG-1 Add a --flag option (from P2)' $'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2')
C=('LOOP_COMPLETE')
A2="$TEST_TEMP_DIR/a2"; _r="$(_go "$A2")"
assert_eq "[IR2] a line in the old form is asked again, naming it; the record-form reply is written" "0||2|yes|RQFLAG-1" \
    "$_r|$(_asks 'Your job: list every requirement')|$(grep -qF 'line 1: not in the form' <<< "$(_prompt 2)" && echo yes || echo no)|$(_rec '[.records[] | select(.kind == "requirement") | .id] | join(" ")' "$A2")"

# ── IR3 ──────────────────────────────────────────────────────────────────────
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:9\n\nRQCODE: open — Keep the exit code\nsource: HYTEXT-1:4\nlimit: true')
C=('LOOP_COMPLETE')
A3="$TEST_TEMP_DIR/a3"; _r="$(_go "$A3")"
_p2="$(_prompt 2)"
assert_eq "[IR3] still against intake's rules after the one re-ask: unusable, nothing of it written" "1|unusable|0" \
    "$_r|$(_rec '[.records[] | select(.kind == "requirement")] | length' "$A3")"
assert_contains "[IR3] ...a part the issue does not have is named" "$_p2" "RQFLAG names HYTEXT-1:9, which the issue does not have"
assert_contains "[IR3] ...a limit not in the issue's words, as any requirement" "$_p2" "RQCODE is not in the issue's words"
A12="$TEST_TEMP_DIR/a12"; cp -R "$A1" "$A12"
W=($'RQFLAG-1: open — Add a --flag option.\nlimit: true'); C=('LOOP_COMPLETE')
_r="$(_go "$A12" "$ISSUE2")"
assert_eq "[IR12] a requirement made a limit by a later reply, in the issue's words: taken at once, a limit" "0||true|1" \
    "$_r|$(_rec '.records[] | select(.id == "RQFLAG-1") | .fields.limit' "$A12")|$(_asks 'Your job: list every requirement')"
W=($'RQFLAG: open — Add a flag that prints\nsource: HYTEXT-1:2')
C=('LOOP_COMPLETE')
A3b="$TEST_TEMP_DIR/a3b"; _r="$(_go "$A3b")"
assert_eq "[IR3] not the issue's own words: asked again once, then kept and noted" "0||2|yes|RQFLAG-1" \
    "$_r|$(_asks 'Your job: list every requirement')|$(grep -qF 'RQFLAG' "$TEST_TEMP_DIR/notes" && echo yes || echo no)|$(_rec '[.records[] | select(.kind == "requirement") | .id] | join(" ")' "$A3b")"

# ── IR4 ──────────────────────────────────────────────────────────────────────
W=('RQCODE-1: removed — not wanted' 'RQPRNT-1: removed — the issue no longer asks for it')
C=('LOOP_COMPLETE')
_r="$(_go "$A1" "$ISSUE2")"
assert_contains "[IR4] a limit whose words the issue still states is not removed: asked again, naming it" "$(_prompt 2)" "RQCODE-1 is a limit"
assert_eq "[IR4] ...the requirement removed with its why; the limit kept" "removed|the issue no longer asks for it|open" \
    "$(_rec '.records[] | select(.id == "RQPRNT-1") | "\(.state)|\([.history[] | select(.state == "removed")] | last | .why // .text)"' "$A1")|$(_rec '.records[] | select(.id == "RQCODE-1") | .state' "$A1")"
ISSUE3="$(jq -c '.body = "- R1: Add a --flag option.\n\nPrint its value when set.\n\nSee R1 above."' <<< "$ISSUE")"
W=('RQCODE-1: removed — the issue no longer says it'); C=('LOOP_COMPLETE')
_r="$(_go "$A1" "$ISSUE3")"
assert_eq "[IR4] once the issue no longer states it, the limit is removed" "removed" "$(_rec '.records[] | select(.id == "RQCODE-1") | .state' "$A1")"

# ── IR5 ──────────────────────────────────────────────────────────────────────
A5="$TEST_TEMP_DIR/a5"
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQPRNT: open — Print its value when set.\nsource: HYTEXT-1:3'); C=('LOOP_COMPLETE')
_go "$A5" > /dev/null
# The body's parts move (a new first paragraph) and one requirement's words change.
ISSUE5="$(jq -c '.body = "Some context first.\n\n- R1: Add a --flag option.\n\nPrint its value in hex when set."' <<< "$ISSUE")"
W=('LOOP_COMPLETE' $'RQPRNT-1: open — Print its value in hex when set.') C=('LOOP_COMPLETE')
_r="$(_go "$A5" "$ISSUE5")"
assert_eq "[IR5] a changed body: a new text record, the old one superseded" "HYTEXT-1 superseded|HYTEXT-2 current" \
    "$(jq -r '[.records[] | select(.kind == "issue-text") | "\(.id) \(.state)"] | join("|")' "$A5/hydrate-output.json" 2>/dev/null)"
assert_eq "[IR5] a requirement whose words are still in the issue is left as it is (its source still names those words; its statuses still count)" "open|HYTEXT-1:2|1" \
    "$(_rec '.records[] | select(.id == "RQFLAG-1") | "\(.state)|\(.fields.source | join(","))|\(.history | length)"' "$A5")"
assert_contains "[IR5] one whose words are gone is owed a move: left alone, asked again, naming it" "$(_prompt 2)" "RQPRNT-1 is owed"
assert_eq "[IR5] ...moved back to open with its new words" "open|Print its value in hex when set." \
    "$(_rec '.records[] | select(.id == "RQPRNT-1") | "\(.state)|\(([.history[] | .text // empty] | last) // .text)"' "$A5")"

# New words for a held requirement start it over: a change of their own
# (audit A2: a rewording is a change), its latest.
_n4="$(_rec '.records[] | select(.id == "RQFLAG-1") | .history | length' "$A5")"
W=('RQFLAG-1: open — Some context first.') C=('LOOP_COMPLETE')
_r="$(_go "$A5" "$ISSUE5")"
assert_eq "[IR4] new words for a held requirement are a change, its latest, the state kept" "0||open|Some context first.|open Some context first.|$((_n4 + 1))" \
    "$_r|$(_rec '.records[] | select(.id == "RQFLAG-1") | "\(.state)|\(([.history[] | .text // empty] | last) // .text)|\(.history[-1] | "\(.state) \(.text)")|\(.history | length)"' "$A5")"

# ── IR6 / IR7 ────────────────────────────────────────────────────────────────
A6="$TEST_TEMP_DIR/a6"
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQASKQ: open — a number or a name; ASSUMED: a number\nkind: finding\ntype: question\nquote: Add a --flag option.')
C=($'RQFLAG-1: removed — the check removes it\n\nRQASKQ-1: closed — not needed: the flag takes a number\n\nRQEXTR: open — Print its value when set.\nsource: HYTEXT-1:3'
   $'RQASKQ-1: closed — not needed: the flag takes a number')
_r="$(_go "$A6")"
assert_eq "[IR6] a question is a finding of type question: intake fills its fix and about; the check closed it" "question|issue-text|HYTEXT-1|closed" \
    "$(_rec '.records[] | select(.id == "RQASKQ-1") | "\(.fields.type)|\(.fields.fix)|\(.fields.about)|\(.state)"' "$A6")"
_itab() {   # <quote> — it_about over two current issue texts and a superseded one
    ( source "$REPO_ROOT/plugins/agent/intake/lib/reader.sh"
      jq "${ZB_REC_RULES_ARGS[@]}" -rn --arg q "$1" "$ZB_REC_JQ$ZB_ISSUE_TEXT_JQ"'[{id: "HYTEXT-1", kind: "issue-text", state: "superseded", text: "Print the flag.", history: []},
          {id: "HYTEXT-2", kind: "issue-text", state: "current", text: "Add a flag", history: []},
          {id: "HYTEXT-3", kind: "issue-text", state: "current", text: "x", history: [{text: "Print   its value\nwhen set."}]}] | it_about($q)' )
}
assert_eq "[IR6] it_about: the current issue text holding the quote (its latest words, spaces aside)" "HYTEXT-3" "$(_itab 'its value when set')"
assert_eq "[IR6] ...a superseded one never; none holding it: the first current" "HYTEXT-2" "$(_itab 'Print the flag.')"
assert_eq "[IR7] a check that removes a requirement and makes one is asked again; the list stays as written" "open|" \
    "$(_rec '.records[] | select(.id == "RQFLAG-1") | .state' "$A6")|$(_rec '.records[] | select(.id == "RQEXTR-1") | .state' "$A6")"
assert_contains "[IR7] ...told the check never changes the list" "$(cat "$P")" "the check never changes the list"
A6b="$TEST_TEMP_DIR/a6b"
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQASKQ: open — a number or a name; ASSUMED: a number\nkind: finding\ntype: question\nquote: words the issue never wrote')
C=('LOOP_COMPLETE')
_r="$(_go "$A6b")"
# Decision: kept unchecked — the question is kept, marked unchecked, and noted.
assert_eq "[IR6] a question whose quote is not the issue's words: asked again, then kept unchecked and noted; the requirement kept" "0||2|1|yes|RQFLAG-1" \
    "$_r|$(_asks 'Your job: list every requirement')|$(_rec '[.records[] | select(.kind == "finding")] | length' "$A6b")|$(grep -qF "RQASKQ's quote is not in the issue's words" "$TEST_TEMP_DIR/notes" && echo yes || echo no)|$(_rec '[.records[] | select(.kind == "requirement") | .id] | join(" ")' "$A6b")"
A6c="$TEST_TEMP_DIR/a6c"
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQASKQ: open — a number or a name; ASSUMED: a number\nkind: finding\ntype: question\nquote: Add a --flag option.')
C=('LOOP_COMPLETE')
_go "$A6c" > /dev/null
W=('RQASKQ-1: closed — not needed: the writer closes it' 'LOOP_COMPLETE')
_r="$(_go "$A6c" "$ISSUE2")"
assert_eq "[IR6] the writing call may close its question (one rule, #2863)" "closed" "$(_rec '.records[] | select(.id == "RQASKQ-1") | .state' "$A6c")"

# IR13 (#2887): a requirement on a line the reader cannot use is left out, and its note says so.
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQPRNT: open — Print its value when set.\nsource: HYTEXT-1:3\nnokey: y')
C=('LOOP_COMPLETE')
_r="$(_go "$TEST_TEMP_DIR/a13")"
assert_eq "[IR13] a requirement with a line the reader cannot use is left out, its note saying so" "yes|no" \
    "$(grep -q 'has no field nokey — left out' "$TEST_TEMP_DIR/notes" && echo yes || echo no)|$(grep -q 'kept as the model wrote it' "$TEST_TEMP_DIR/notes" && echo yes || echo no)"

# ── IR14 / IR15 ──────────────────────────────────────────────────────────────
W=($'RQFLAG: open — Add a --flag option.\nsource: [1] HYTEXT-1:2')
C=($'RQCKQ: open — a number or a name; ASSUMED: a number\nkind: finding\ntype: question\nquote: Add a --flag option.')
A14="$TEST_TEMP_DIR/a14"; _r="$(_go "$A14")"
assert_contains "[IR14] the check is shown the question form, as its reader holds it" "$(_prompt 2)" "ASKQ: open — <the readings you see>; ASSUMED: <the reading you act on>"
assert_eq "[IR14] a question the check writes as shown is kept, and intake goes on" "0||question|open" \
    "$_r|$(_rec '.records[] | select(.id == "RQCKQ-1") | "\(.fields.type)|\(.state)"' "$A14")"
assert_eq "[IR15] a source written as a record is shown, its list marker in front, names that part" "HYTEXT-1:2" \
    "$(_rec '.records[] | select(.id == "RQFLAG-1") | .fields.source | join(",")' "$A14")"

# ── IR16 ─────────────────────────────────────────────────────────────────────
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQSEER: open — See R1 above.\nsource: HYTEXT-1:5')
C=('LOOP_COMPLETE')
A16="$TEST_TEMP_DIR/a16"; _r="$(_go "$A16"; printf '|%s' "${_INTAKE_REQ_LABELLED:-}")"
_why16="the issue's sentence \"See R1 above.\" names another item by its label (R1): reword it to say what it means"
assert_eq "[IR16] a sentence naming an item label ends intake after one writing call: no ask again, no check" "0||1|0|$_why16" \
    "${_r%%|*}|$(cut -d'|' -f2 <<< "$_r")|$(_asks 'Your job: list every requirement')|$(_asks 'Your job: check the list')|${_r#*|*|}"
assert_eq "[IR16] ...intake raises a finding for the issue's author: its words name the sentence and the label" "open|names-item|requirement|HYTEXT-1|$_why16" \
    "$(_rec '[.records[] | select(.fields.type == "names-item")][0] | "\(.state)|\(.fields.type)|\(.fields.fix)|\(.fields.about)|\(.text)"' "$A16")"
assert_eq "[IR16] ...one finding, and nothing else of that reply is written" "1|0" \
    "$(_rec '[.records[] | select(.fields.type == "names-item")] | length' "$A16")|$(_rec '[.records[] | select(.kind == "requirement")] | length' "$A16")"
_au16="$( zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" hydrate intake design; _a=""
    zb_records_author_v _a requirement HYTEXT-1; printf '%s' "$_a" )"
assert_eq "[IR16] ...its fix is a kind only the author settles (flagged: needs you)" "1" "$_au16"
_intake_labelled_result "$A16" "${_r#*|*|}" 2>/dev/null
assert_eq "[IR16] ...intake's result says why, naming the sentence and the label" "fail|$_why16" \
    "$(jq -r '"\(.outcome)|\(.reason)"' "$A16/intake-output.json")"
assert_contains "[IR16] the writing call is told such a sentence is copied as written, for the issue's author to reword" "$(_prompt 1)" \
    "copy it as written all the same: no requirement names the issue's items, so it is raised for the issue's author to reword, and the run stops"
assert_eq "[IR16] ...and no call is told to write a requirement's id in its place, or that such a sentence is misread" "no" \
    "$(grep -qE "write the id of the requirement it means instead|not by the ids of the requirements it means, is misread" "$P" && echo yes || echo no)"
ISSUE16="$(jq -c '.body = "- R1: Add a --flag option.\n\nPrint its value when set.\n\n- Do not change the exit code\n\nSee the flag above."' <<< "$ISSUE")"
W=('LOOP_COMPLETE'); C=('LOOP_COMPLETE')
_go "$A16" "$ISSUE16" > /dev/null
assert_eq "[IR16] a later run on the reworded issue closes the finding" "closed" \
    "$(_rec '[.records[] | select(.fields.type == "names-item")][0].state' "$A16")"

# ── IR17 ─────────────────────────────────────────────────────────────────────
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQPARA: open — Do everything R1 asks, and print nothing else.\nsource: HYTEXT-1:3')
C=('LOOP_COMPLETE')
A17="$TEST_TEMP_DIR/a17"; _r="$(_go "$A17"; printf '|%s' "${_INTAKE_REQ_LABELLED:-}")"
assert_eq "[IR17] a label in words the issue never wrote does not stop the run: asked again once, no finding" "|2|0" \
    "${_r#*|*|}|$(_asks 'Your job: list every requirement')|$(_rec '[.records[] | select(.fields.type == "names-item")] | length' "$A17")"
assert_contains "[IR17] ...it is asked about as not the issue's words" "$(_prompt 2)" "RQPARA is not in the issue's words"
A17b="$TEST_TEMP_DIR/a17b"
W=($'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2'); C=('LOOP_COMPLETE'); _go "$A17b" > /dev/null
W=('RQFLAG-1: open — See R1 above.'); C=('LOOP_COMPLETE')
_r="$(_go "$A17b"; printf '|%s' "${_INTAKE_REQ_LABELLED:-}")"
assert_eq "[IR17] a requirement reworded to the issue's labelled sentence stops the run, raising its finding" "$_why16|open" \
    "${_r#*|*|}|$(_rec '[.records[] | select(.fields.type == "names-item")][0].state' "$A17b")"
# Whatever finds the other problem: intake's own rules (a part the issue lacks),
# the shared reader (a field no requirement has), or the call's types (a type
# the writing call does not write).
_n17=0
for _other in $'RQPRNT: open — Print its value when set.\nsource: HYTEXT-1:9' $'RQPRNT: open — Print its value when set.\nsource: HYTEXT-1:3\ncolour: red' \
    $'RQMISS: open — a part is left out; ASSUMED: none — ACCEPTED IF: it is listed\nkind: finding\ntype: missing\nquote: issue: Print its value when set.'; do
    A17c="$TEST_TEMP_DIR/a17c$((++_n17))"
    W=($'RQSEER: open — See R1 above.\nsource: HYTEXT-1:5\n\n'"$_other" $'RQPRNT: open — Print its value when set.\nsource: HYTEXT-1:3')
    C=('LOOP_COMPLETE')
    _r="$(_go "$A17c"; printf '|%s' "${_INTAKE_REQ_LABELLED:-}")"
    assert_eq "[IR17] a labelled sentence beside another problem ($_n17): the run stops at once, its finding raised, nothing asked again" "$_why16|open|1" \
        "${_r#*|*|}|$(_rec '[.records[] | select(.fields.type == "names-item")][0].state' "$A17c")|$(_asks 'Your job: list every requirement')"
done

A17d="$TEST_TEMP_DIR/a17d"
W=($'RQFLAG: open — R1: Add a --flag option.\nsource: HYTEXT-1:2'); C=('LOOP_COMPLETE')
_r="$(_go "$A17d"; printf '|%s' "${_INTAKE_REQ_LABELLED:-}")"
assert_eq "[IR17] an item copied with its own leading label names no other item: kept, the run goes on" "|0|1" \
    "${_r#*|*|}|$(_rec '[.records[] | select(.fields.type == "names-item")] | length' "$A17d")|$(_rec '[.records[] | select(.kind == "requirement")] | length' "$A17d")"

print_test_results
exit $((FAIL > 0))
