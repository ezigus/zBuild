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
- A new record: its code with no number — ${_IREQ_PX}, then 3 or 4 capital
  letters or digits, starting with a letter, that say what it is about — then
  its state and its words; it is given the next number for its code:
  ${_IREQ_PX}LOOP: open — <the issue's own sentence, copied as written>
  source: <each part it came from, as labelled, comma separated>
  Each requirement says which part of the issue it came from; a source names
  only parts the issue has.
  Requirements about the same thing share the code. Never write a number for a
  new record, and never use an id that is already removed.
- A change to one of your records shown under THE RECORDS: its id, the
  state it moves to and why:
  ${_IREQ_PX}LOOP-2: removed — <why>
- ${_rf}
EOF
}

_ireq_write_own() {
    local _q="" _a=""; zb_question_record_rules_v _q "$_IREQ_PX"
    zb_record_answer_form_v _a "requirement" "" own
    cat <<EOF
Your job: list every requirement this issue states — each thing the change must
do or deliver, in the issue's own words. A requirement may be written as a
checkbox, a numbered or bulleted item, or a sentence. Context, background,
rationale, links and history are not requirements. Nor is a note about how or
when to do the work — the order to do it in, what not to run it alongside, when
to start it: no change to the code can show it is met.

The issue is shown in parts, each labelled by the record and part that hold it
([${_IREQ_PX}TEXT-1:3]). Each requirement names the parts it came from.

$(_ireq_form_text)

When the issue says not to do something, decide which it is:
- Something the change must keep doing, which a test can show: a requirement.
- A note that another issue covers something ("two runs at once is #2534"):
  not a requirement. Leave it out.
- Something the change must not build, which no test can show was not built:
  a limit — a requirement with the line limit: true; a limit starts "Do not"
  or "Never".

Copy each requirement from the issue as it is written, whole sentences, never
a paraphrase or a part of a sentence.

When a requirement refers to another of the issue's items by the issue's own
name for it (R1, R1–R5), write the id of the requirement it means instead, for
each one it means: every later stage sees only these records, never the
issue's names.

Your records from earlier runs are shown under THE RECORDS. They are a
starting point, not the whole issue: read the whole issue for every requirement
it states, and make each one they miss.
- Leave each requirement the issue still states as it is: write nothing for it.
- Move one the issue no longer asks for to removed, saying why. A limit is
  removed only once the issue no longer states it.
- One in rejudge: the issue's words for it changed. Move it to open with its
  words as the issue now writes them, or to removed, saying why. Never move one
  to rejudge yourself: only your stage's code moves a requirement to rejudge,
  when the issue's words for it change.

The findings shown under THE RECORDS — your check's, and the repository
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

# _ireq_check_own [owed ids] — the check's own part, naming the requirements it owes a status.
_ireq_check_own() {
    # #2629 (ADR-069 §3): the list traces to the issue, in the rule's words.
    local _trace="" _rf="" _ow _end; zb_trace_list_rule_v _trace "a sentence of the issue" "the issue's text"; zb_record_form_v _rf
    read -r -a _ow <<< "${1:-}"
    _end="When the list misses nothing and holds nothing that is not a requirement,
answer only: LOOP_COMPLETE"
    if (( ${#_ow[@]} )); then
        printf -v _end '%s, ' "${_ow[@]}"
        _end="Each of these is owed an answer: ${_end%, }. Give each <its id>: holds — <why>, or a finding about it."
    fi
    cat <<EOF
Your job: check the list of requirements against the issue it was taken from.
Never change the list yourself: say what is wrong as a finding of type
missing, misread or not-asked, and the writing call changes the list (audit
F15): the check raises a finding about the list, states holds on a requirement,
or closes a question; nothing else. A requirement may be written in the
issue as a checkbox, a numbered or bulleted item, or a sentence. Context,
background, rationale, links and history are not requirements.

The list is shown under THE RECORDS, one record each: its id, its state
and its words, then source: the parts of the issue it came from, and limit:
true for a limit. Your findings from earlier are shown there too, with the
writing call's answers: raise one again only while it still holds.

Answer only with records, one block each, a blank line after each. ${_rf}

A finding is one record, its code ${_IREQ_PX}, then 3 or 4 capital letters or
digits, a letter first, that say what it is about, with no number:
${_IREQ_PX}CODE: open — <what is wrong> — ACCEPTED IF: <what would settle it>
kind: finding
type: <missing, misread or not-asked>
about: <the requirement's id>
quote: <the issue's words it is about, copied as they are>

Its about: a finding of type misread or not-asked is about one requirement in
the list; what the list misses is about no requirement: no about: line.

- missing — a requirement the issue states that the list misses, or something
  the issue says the change must not build (a limit, its "Do not" or
  "Never"). Its quote is the issue's whole sentence or item for it — in the
  issue's own words, never a paraphrase and never a part of a sentence.
- misread — a listed requirement that is not the issue's own words, or is
  narrower than them; its quote is the issue's words it should be. A limit's
  "Do not" or "Never" is never a misread: it is the limit's own wording.
- not-asked — a listed item that is not a requirement: a note about how or
  when to do the work, which no change to the code can show is met, or an item
  no sentence of the issue asks for. It needs no quote. A limit is never
  not-asked while the issue states it.
A quote that is not the issue's words is left out, with a note — copy the issue's own words.

You may state that a requirement holds: <its id>: holds — <why>.

Each question asked about the issue is shown too. When the issue now
answers it, or it is not needed, close it: a question is closed saying
answered: <the issue's words that answer it>, or not needed: <why>; for answered,
quote the issue's own words that answer it:
  ${_IREQ_PX}ASKQ-1: closed — answered: <the issue's words that answer it>
  ${_IREQ_PX}ASKQ-1: closed — not needed: <why>
Leave it as it is while it stands.

A requirement that names another of the issue's items by the issue's own name
for it (R1, R1–R5), not by the ids of the requirements it means, is misread.

Read the issue literally, not charitably: a listed requirement narrower than the issue's words —
fewer of its cases, a weaker condition, some of its files — misses the rest. Name what it misses as
a misread finding. $_trace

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
