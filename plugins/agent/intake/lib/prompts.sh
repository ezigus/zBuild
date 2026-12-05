#!/usr/bin/env bash
# plugins/agent/intake/lib/prompts.sh — the words of intake's two calls: the
# list written from the issue, and its check (moved as is from requirements.sh,
# ADR-076). Their text is part of the list's input fingerprint (declare -f).
#
# Sourced library: no set -euo pipefail.

_ireq_write_own() {
    cat <<EOF
Your job: list every requirement this issue states — each thing the change must
do or deliver, in the issue's own words. A requirement may be written as a
checkbox, a numbered or bulleted item, or a sentence. Context, background,
rationale, links and history are not requirements. Nor is a note about how or
when to do the work — the order to do it in, what not to run it alongside, when
to start it: no change to the code can show it is met.

Answer with one line per requirement, in the order the issue gives them:

REQUIREMENT: <id> <the requirement, in the issue's words>

When the issue says not to do something, decide which it is:
- Something the change must keep doing, which a test can show: write it as a
  requirement. "The old rules stay as they are" is
  REQUIREMENT: ${_IREQ_PX}RULE-1 The old rules keep working
- A note that another issue covers something ("two runs at once is #2534"):
  it is not a requirement. Leave it out.
- Something the change must not build, which no test can show was not built:
  write it as a limit, on its own line, keeping its "Do not". A limit's id
  starts with ${_IREQ_LX}, not ${_IREQ_PX}:
  LIMIT: ${_IREQ_LX}SCOP-1 Do not <what the change must not build, in the issue's words>

The id names the requirement: ${_IREQ_PX}, then a code of 3 or 4 capital letters
or digits, starting with a letter, that says what the requirement is about, a
dash, and a number — ${_IREQ_PX}LOOP-1 for a requirement about loop state.
Requirements about the same thing share the code and count up: ${_IREQ_PX}LOOP-1,
${_IREQ_PX}LOOP-2. Never use an id the issue itself writes.
When a requirement refers to another of the issue's items by the issue's own
name for it (R1, R1–R5), write the ids of the requirements it means instead:
every later stage sees only this list, never the issue's names.

${ZB_UNCLEAR_RULES}
Write the requirement in the issue's own words all the same.
EOF
    # #2460, #2462: a list from the last run is where the work starts, and its
    # ids never move. #2569: a start, not the whole issue — on #1764 run
    # 44530053809 the call copied its 19 old requirements and missed a new one.
    # #2550 (ADR-069 §1): the numbers, counted by the function intake's id
    # check uses.
    local _idl="" _idll=""; zb_ids_highest_line_v _idl "${_IREQ_PREV_IDS:-}" "${_IREQ_PREV_REMOVED:-}" "$_IREQ_PX" requirement
    zb_ids_highest_line_v _idll "${_IREQ_PREV_IDS:-}" "${_IREQ_PREV_REMOVED:-}" "$_IREQ_LX" limit; _idl+=" For limits: $_idll"
    [[ -n "${_IREQ_PREV_SHOWN:-}" ]] && cat <<EOF

Your list from the last run is shown below the issue, each requirement with its
id. It is a starting point, not the whole issue: read the whole issue for every
requirement it states, and add each one the old list does not have.
- Keep each requirement the issue still states, with the same id, in the same words.
- A requirement shown without an id gets one.
- Leave out any the issue no longer asks for, and say why on its own line:
  REMOVED: <id> — <why>
- $_idl Never use a removed id again.
EOF
    return 0
}

_ireq_check_own() {
    # #2629 (ADR-075 §3): the list traces to the issue, in the rule's words.
    local _idl="" _idll="" _trace=""; zb_trace_list_rule_v _trace "a sentence of the issue" "the issue"; zb_ids_highest_line_v _idl "${_IREQ_CHECK_IDS:-}" "${_IREQ_CHECK_RM:-}" "$_IREQ_PX" requirement
    zb_ids_highest_line_v _idll "${_IREQ_CHECK_IDS:-}" "${_IREQ_CHECK_RM:-}" "$_IREQ_LX" limit; _idl+=" For limits: $_idll"
    cat <<EOF
Your job: check a list of requirements against the issue it was taken from.
Name every requirement the issue states that the list misses, in the issue's
words. A requirement may be written as a checkbox, a numbered or bulleted item,
or a sentence. Context, background, rationale, links and history are not
requirements.

Answer with one line for each requirement the list misses, in this form:

MISSING: <id> <a requirement the list misses, in the issue's words>

The issue's words are its own sentences, copied as written: the whole sentence
or item, never a paraphrase and never a part of a sentence.

or the one line "MISSING: none" when it misses nothing. Something the issue
says the change must not build, which the list misses, is a limit: write it as
LIMIT: ${_IREQ_LX}<code>-<n> Do not <what the change must not build, in the
issue's words>, keeping its "Do not" (or "Never"); a limit's id starts with
${_IREQ_LX}, not ${_IREQ_PX}. Something it says the change must keep doing is a
requirement, and a note that another issue covers something is neither. The id is ${_IREQ_PX}, then
a code of 3 or 4 capital letters or digits, starting with a letter, that says
what the requirement is about, a dash, and a number: ${_IREQ_PX}LOOP-1. A requirement about the same
thing as a listed one shares its code. $_idl Never use an id the list or
the issue already writes, or a removed one.
When a requirement refers to another of the issue's items by the issue's own
name for it (R1, R1–R5), write the ids of the requirements it means instead:
every later stage sees only this list, never the issue's names.

Read the issue literally, not charitably: a listed requirement narrower than the issue's words —
fewer of its cases, a weaker condition, some of its files — misses the rest. Name what it misses as
its own requirement.

A listed item that is not a requirement — a note about how or when to do the
work, such as the order to do it in or what not to run it alongside, which no
change to the code can show is met — gets its own line:

NOT-A-REQUIREMENT: <id> — <why>

A listed item the issue does not state — no sentence of the issue asks for
it — is not a requirement either: give it that line, its why saying what it
adds to the issue. $_trace

An item already removed needs no line: it is shown under ALREADY REMOVED, with
its words and why, and it is not a requirement.
EOF
}

_ireq_limits() {
    cat <<'EOF'
- You are given only the issue. Do not read any file, and do not look at the
  code: what the issue asks for is in its words alone.
- Answer only, in the form above.
EOF
}
