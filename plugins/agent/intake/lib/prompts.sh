#!/usr/bin/env bash
# plugins/agent/intake/lib/prompts.sh — the words of intake's two calls: the
# writing call and its check, each answered in the record reply form (#2678,
# ADR-077 §8; ADR-076). Their text is part of the list's input fingerprint
# (declare -f).
#
# Sourced library: no set -euo pipefail.

# The reply form, as both calls are told it.
_ireq_form_text() {
    cat <<EOF
Answer only with records, one block each, a blank line after each:
- A new record: its code with no number — ${_IREQ_PX}, then 3 or 4 capital
  letters or digits, starting with a letter, that say what it is about — then
  its state and its words; it is given the next number for its code:
  ${_IREQ_PX}LOOP: open — <the issue's own sentence, copied as written>
  source: <each part it came from, as labelled, comma separated>
  Requirements about the same thing share the code. Never write a number for a
  new record, and never use an id that is already removed.
- A change to one of your records shown under INTAKE'S RECORDS: its id, the
  state it moves to and why:
  ${_IREQ_PX}LOOP-2: removed — <why>
- Text that carries on starts with "| ". A record line, a field line
  (<field>: <value>) and a carried-on line are the only lines; write nothing
  else.
EOF
}

_ireq_write_own() {
    local _q=""; zb_question_record_rules_v _q "$_IREQ_PX"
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
  a limit, keeping its "Do not" — a requirement with the line limit: true.

When a requirement refers to another of the issue's items by the issue's own
name for it (R1, R1–R5), write the ids of the requirements it means instead:
every later stage sees only intake's records, never the issue's names.

Your records from earlier runs are shown under INTAKE'S RECORDS. They are a
starting point, not the whole issue: read the whole issue for every requirement
it states, and make each one they miss.
- Leave each requirement the issue still states as it is: write nothing for it.
- Move one the issue no longer asks for to removed, saying why. A limit is
  removed only once the issue no longer states it.
- One in rejudge: the issue's words for it changed. Move it to open with its
  words as the issue now writes them, or to removed, saying why.

${_q}
Write the requirement in the issue's own words all the same.

When nothing needs to change, answer only: LOOP_COMPLETE
EOF
}

_ireq_check_own() {
    # #2629 (ADR-075 §3): the list traces to the issue, in the rule's words.
    local _trace=""; zb_trace_list_rule_v _trace "a sentence of the issue" "the issue"
    cat <<EOF
Your job: check the list of requirements against the issue it was taken from,
and correct the list yourself. A requirement may be written in the issue as a
checkbox, a numbered or bulleted item, or a sentence. Context, background,
rationale, links and history are not requirements.

The list is shown under INTAKE'S RECORDS, one record each: its id, its state
and its words, then source: the parts of the issue it came from, and limit:
true for a limit.

$(_ireq_form_text)

- A requirement the issue states that the list misses: a new record in the
  issue's own words — its whole sentence or item, never a paraphrase and never
  a part of a sentence — with the parts it came from.
- Something the issue says the change must not build, which the list misses,
  is a limit: a new record keeping its "Do not" (or "Never"), with the line
  limit: true. Something it says the change must keep doing is a requirement,
  and a note that another issue covers something is neither.
- A listed item that is not a requirement — a note about how or when to do
  the work, which no change to the code can show is met, or an item no
  sentence of the issue asks for — is moved to removed, saying why. A limit
  is never removed here.
- Each question intake asked about the issue is shown too. When the issue now
  answers it, or it is not needed, close it, saying which:
  ${_IREQ_PX}ASKQ-1: closed — answered: <the issue's words that answer it>
  ${_IREQ_PX}ASKQ-1: closed — not needed: <why>
  Leave it as it is while it stands.

When a requirement refers to another of the issue's items by the issue's own
name for it (R1, R1–R5), write the ids of the requirements it means instead.

Read the issue literally, not charitably: a listed requirement narrower than the issue's words —
fewer of its cases, a weaker condition, some of its files — misses the rest. Name what it misses as
its own requirement. $_trace

When the list misses nothing and holds nothing that is not a requirement,
answer only: LOOP_COMPLETE
EOF
}

_ireq_limits() {
    cat <<'EOF'
- You are given only the issue. Do not read any file, and do not look at the
  code: what the issue asks for is in its words alone.
- Answer only, in the form above.
EOF
}
