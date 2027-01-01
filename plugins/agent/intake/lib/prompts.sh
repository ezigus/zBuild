#!/usr/bin/env bash
# plugins/agent/intake/lib/prompts.sh — the words of intake's two calls: the
# writing call and its check, each answered in the record reply form (#2678,
# ADR-067 §5; ADR-065). Their text is part of the list's input fingerprint
# (declare -f).
#
# Sourced library: no set -euo pipefail.

# The reply form, as both calls are told it.
_ireq_form_text() {
    local _rf=""; zb_record_form_v _rf
    cat <<EOF
Answer only with records, one block each, a blank line after each:
- A new record: its code — ${_IREQ_PX}, then 3 or 4 capital letters or
  digits, starting with a letter, that say what it is about — then its state
  and its words:
  ${_IREQ_PX}LOOP: open — <the issue's own sentence, copied as written>
  source: <each part it came from, as labelled, comma separated>
  Each requirement says which part of the issue it came from; a source names
  only parts the issue has.
  Requirements about the same thing share the code. Never use an id that is
  already removed.
- A change to one of your records under Records: its id, the
  state it moves to and why:
  <its id>: removed — <why>
- ${_rf}
EOF
}

# The rules intake's check judges the list by, written once: both calls are
# given this text (ADR-067 §7). No blank line inside: the section ends at its first.
IFS= read -r -d '' _IREQ_JUDGED <<'EOF2' || true
### The rules each record is judged by
A requirement is a thing the issue states the change must do or deliver, written in the issue as a checkbox, a numbered or bulleted item, or a sentence. Context, background, rationale, links and history are not requirements; nor is a note about how or when to do the work — the order to do it in, what not to run it alongside, when to start it: no change to the code can show it is met.
The list holds every requirement the issue states, and every limit: something the issue says the change must not build, which no test can show was not built. A limit stays listed while the issue states it.
Each listed requirement is copied from the issue as it is written, whole sentences, never a paraphrase or a part of a sentence. Read the issue literally, not charitably: a listed requirement narrower than the issue's words — fewer of its cases, a weaker condition, some of its files — misses the rest.
EOF2

# _ireq_judged_v <var> — that text, the shared trace rule last.
_ireq_judged_v() {
    local -n _ijr="$1"; local _t=""
    zb_trace_list_rule_v _t "a sentence of the issue" "the issue's text"
    _ijr="${_IREQ_JUDGED}${_t}"
}

_ireq_write_own() {
    local _q="" _a="" _c="" _jr=""; zb_question_record_rules_v _q "$_IREQ_PX" intake; zb_question_close_form_v _c intake; _ireq_judged_v _jr
    zb_record_answer_form_v _a "requirement" "" own "A question of yours is never answered fixed or wrong. When the issue now answers it, or it is not needed, close it. $_c"
    cat <<EOF
Your job: list every requirement this issue states. Your check judges the list
by these rules:
${_jr}

The issue's text records are under Records, each part numbered; a body's part
[1] is the issue's title. Each requirement names the parts it came from, by the
record and the part's number (${_IREQ_PX}TEXT-1:3).

$(_ireq_form_text)

When the issue says not to do something, decide which it is:
- Something the change must keep doing, which a test can show: a requirement.
- A note that another issue covers something ("two runs at once is #2534"):
  not a requirement. Leave it out.
- Something the change must not build, which no test can show was not built:
  a limit — a requirement with the line limit: true.

When a sentence refers to another of the issue's items by the issue's own name
for it (R1, R1–R5), copy it as written all the same: no requirement names the issue's items, so it is raised for the issue's author to reword, and the run stops.

Your records from earlier runs are under Records. They are a
starting point, not the whole issue: read the whole issue for every requirement
it states, and make each one they miss.
- Leave each requirement the issue still states as it is: write nothing for it.
- Move one the issue no longer asks for to removed, saying why. A limit is
  removed only once the issue no longer states it.
- One in rejudge: the issue's words for it changed. Move it to open with its
  words as the issue now writes them, or to removed, saying why. Never move one
  to rejudge yourself: only your stage's code moves a requirement to rejudge,
  when the issue's words for it change.

Your findings under Records — your check's, and the repository
check's — never change the list themselves (audit F15). A finding of type
missing, misread or not-asked is the check's; the writing call answers it by
its id, and so each of the repository check's (already-true, contradicts-adr,
gone). For each: make the change it asks for, then answer it by its id:
${_a}

Nothing else: the writing call makes requirements, limits and questions, moves
a requirement to open or removed, rewords one, answers a finding of its checks
(missing, misread, not-asked, already-true, contradicts-adr, gone) by its id,
or closes a finding of its own.

A question quotes the issue: one whose quote is not the issue's words is left
out, with a note — copy the issue's own words. A question the issue's texts do
not hold — there is no issue text for it to be about: leave it out.

${_q}
Write the requirement in the issue's own words all the same.

When nothing needs to change, answer only: LOOP_COMPLETE
EOF
}

# _ireq_check_own [owed ids] — the check's own part; with ids owed, it asks an answer on each record marked.
_ireq_check_own() {
    # #2629 (ADR-069 §3): the list traces to the issue, in the rule's words.
    local _trace="" _rf="" _end _c; _ireq_judged_v _trace; zb_record_form_v _rf; zb_question_close_form_v _c intake
    local _qm="" _q=""; zb_quote_form_v _qm intake finding.missing; zb_question_record_rules_v _q "$_IREQ_PX" intake
    _end="When the list misses nothing and holds nothing that is not a requirement,
answer only: LOOP_COMPLETE"
    local _ow="${1:-}"; [[ -n "${_ow// }" ]] && _end="Each record marked answer this under Records is owed an answer."
    cat <<EOF
Your job: check the list of requirements against the issue it was taken from.
Never change the list yourself: say what is wrong as a finding of type
missing, misread or not-asked, and the writing call changes the list (audit
F15): the check raises a finding about the list, states holds on a requirement,
or closes a question; nothing else. Judge the list by the rules below.

The list is under Records, one record
each: its id, its state once it is no longer open, and its words, then source:
the parts of the issue it came from, and limit: true for a limit. Your findings
from earlier are drawn there too, with the writing call's answers: raise one
again only while it still holds.

Answer only with records, one block each, a blank line after each. ${_rf}

A finding is one record, its code ${_IREQ_PX}, then 3 or 4 capital letters or
digits, a letter first, that say what it is about, with no number:
${_IREQ_PX}CODE: open — <what is wrong> — ACCEPTED IF: <what would settle it>
kind: finding
type: <missing, misread or not-asked>
about: <the requirement's id>
${_qm}

Its about: a finding of type misread or not-asked is about one requirement in
the list; what the list misses is about no requirement: no about: line.

- missing — a requirement the issue states that the list misses, or something
  the issue says the change must not build (a limit). Its quote is the
  issue's whole sentence or item for it — in the issue's own words, never a
  paraphrase and never a part of a sentence.
- misread — a listed requirement that is not the issue's own words, or is
  narrower than them; its quote is the issue's words it should be.
- not-asked — a listed item that is not a requirement: a note about how or
  when to do the work, which no change to the code can show is met, or an item
  no sentence of the issue asks for. It needs no quote: a not-asked has no
  field quote, so it has no quote: line. A limit is never
  not-asked while the issue states it.
A quote that is not the issue's words is left out, with a note — copy the issue's own words.

You may state that a requirement holds.

Each question asked about the issue is shown too. When the issue now
answers it, or it is not needed, close it. $_c
Leave it as it is while it stands.

${_q}

A listed requirement narrower than the issue's words is a misread finding, naming what it misses.

$_trace

${_end}
EOF
}

_ireq_limits() {
    cat <<'EOF'
- You are given only the issue. Do not read any file, and do not look at the
  code: what the issue asks for is in its words alone.
- Answer only, in the form above.
EOF
}
