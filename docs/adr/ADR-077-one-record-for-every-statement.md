# ADR-077 — One record for every statement, with its state, kept as JSON

**Status:** Accepted (2026-12-01)
**Issue:** #2675 (the shared record, 1/7; the stages move in #2676–#2681)
**Related:** ADR-060 (JSON between engine and stages), ADR-055 §1 (stages find what they need by content), ADR-068 (findings and their answers), ADR-069 (a requirement's status), ADR-071 (topics), ADR-072 (judging calls), ADR-059 (issue and run keying)

## Context

On #1608 (runs 46318159393 and 46344283170) the stages talked past each other. issue-acceptance was shown answers to findings that were already closed, as "(its text is not kept)", because the answer reader read every result file and could not tell open from closed. build and test-author had no way to tell design "this test must change". A check's reply left out every requirement line it owed. An `ANSWER` naming an unknown id was dropped without a word.

Each stage raised things in a form of its own, about ten line forms, and what was open or closed was spread over each stage's result file, `finding-ids-*.json`, `requirements.json`, `design-steps.json`, the checks' kept verdicts and `run-open-items.sh`. Only finding ids were minted by the engine, under no lock. Requirement and design ids were written by the model and checked afterwards.

## Decision

### §1 — Every statement is a record

A record is `{id, kind, text, by, state, fields, history}`: what was said, who said it (`by`, a stage), where it stands (`state`), what else is known about it (`fields`), and every change of state (`history`: the state, who made the change, the run and the try). A record lives across tries and runs.

### §2 — Six kinds, and their rules in one file

The kinds are **requirement** (limits too), **design part** (a decision, a SPEC, a step, the wiring, the checks it breaks), **test**, **change** (build's work for a step), **finding** (a failing check, a test-stage check, the acceptance check, a secret found, a lens finding or suspicion, a question about the issue's words) and **issue text** (each version of the issue's body, and each comment).

`config/records.json` holds each kind's id prefix, its first state, its states, the moves between them, and its fields. What used to be separate is a state or a field:
- **States:** a requirement's covered, met, untestable, removed and rejudge; a design part's or change's done, wrong and not-mine; a test's held pass; a question's assumed, confirmed and overturned; a finding's answered and closed.
- **Fields:** a finding's severity, score, `proven` and `confirm_by` (a suspicion), its quote and the check that raised it; issue-check's verdict on an issue text; a requirement's limit flag, tag, source and evidence.

Changing what a record may do means changing this file. `scripts/lib/record-store.sh` is the one place it is enforced.

### §3 — Every change names who may make it

Each move between states names who may make it: a stage, `raiser` (the stage that wrote the record), `any` stage, or the `engine`. For example, only the stage that raised a finding closes it. Each field names who may set it, and takes one JSON type. A move the kind does not have, a move by a stage the move does not name, an unknown field, a value of the wrong type, and a field set by a stage it does not name are all refused, saying which. A refused change leaves the store as it was.

### §4 — Ids are minted by the store and never reused

An id is the kind's prefix and a number (`REQ-12`, `FND-3`). The store keeps each prefix's next number, so a removed record's id is never minted again, and a later run continuing the store goes on from the highest. Writes are made under `<store>.lock` (flock), so two writers at once get two ids.

### §5 — One store, one library, checked against the rules

A store is one JSON file, `{schema, next, records}`, read and written only through `scripts/lib/record-store.sh`:
- **Writing:** `zb_rec_new_v`, `zb_rec_move` and `zb_rec_field`. Each is checked against the rules before it lands, written to a temporary file beside the store and moved.
- **Reading:** `zb_rec_get` and `zb_rec_list`.
- **Checking:** `zb_rec_check` checks a store against the rules (known kinds and states, unique ids, each id below its counter, known fields). `zb_rec_rules_check` checks the rules themselves (every move's states and every kind's first state are its own, prefixes unique, every move and field names who may make it).

Where a store lives is its caller's choice. A stage that moves to it keeps it among the issue's artifacts, which hydrate and persist carry across runs (ADR-059).

### §6 — A message carries records and says what its reply owes

A message from one stage to another (`zb_rec_message`) names who sends it, to whom, the records it carries, and the records its reply owes an answer for. An unknown record is refused, and so is an owed one it does not carry. `zb_rec_unanswered` names the owed records a reply leaves unanswered, and `zb_rec_unowed` the ones it answers without owing them, so neither is dropped without a word.

### §7 — A requirement knows where it came from

A requirement's `source` field names the issue text and the part of it the requirement was taken from. When parts of the issue change, `zb_rec_issue_changed` moves every requirement taken from a changed part to `rejudge`, by the engine. A requirement from an unchanged part keeps its state.

## Consequences

- No stage moves in #2675. The stages move to the record in #2676–#2681, and each move amends this ADR and the ADR it replaces:
  - #2676: the helpers that turn a model's plain lines into records and back;
  - #2677: the build loop;
  - #2678: intake, issue-check and design;
  - #2679: the judges;
  - #2680: delivery and running;
  - #2681: removing the old forms.
- A model never writes JSON: the engine writes records, and a model's reply stays plain lines (ADR-060, #2676).

## Implementation Notes

- `scripts/lib/record-store.sh` runs one `jq` program per write over the whole store, with the rules from `config/records.json` (`ZBUILD_RECORD_RULES` names another rules file, for a test). The program returns `{store, out}` or `{error}`; an error is said on stderr, prefixed `record-store:`, and nothing is written.
- A history entry takes the run from `ZBUILD_RUN_ID` and the try from `ZBUILD_STAGE_TRY` (0 when it is not a number). No clock.
- The lock is flock, required software. Until #2688 enforces the list at start, a machine without flock writes unlocked, as the engine's other locks do.

## Enforced by

- §1 → `tests/unit/record-store-test.sh` R1 (a record holds its id, kind, text, author, state and its history with run and try)
- §2 → `tests/unit/record-store-test.sh` R3 (the six kinds and their prefixes come from `config/records.json`; an unknown kind, an empty text or no author is refused), R5 (each kind's fields: severity, score, `proven` and `confirm_by` on a finding)
- §3 → `tests/unit/record-store-test.sh` R4 (only the raiser closes its finding; a move the rules lack, an unknown state or id is refused; a named move by the named stage is taken), R5 (an unknown field, a wrong type, a value that is not JSON, or the wrong stage is refused), R9 (a refused change leaves the store as it was)
- §4 → `tests/unit/record-store-test.sh` R2 (a kind's next number; kinds count apart; a removed id never reused; a later run goes on from the highest; twenty writers at once get twenty ids)
- §5 → `tests/unit/record-store-test.sh` R8 (a store its writers made passes; an unknown kind or state, a duplicate id or an id at its counter fails, named; a store that is not JSON fails; the real rules are consistent, and rules naming an unknown state or first state fail, named)
- §6 → `tests/unit/record-store-test.sh` R6 (a message names sender, receiver, what it carries and what it owes; an unknown id or an owed id it does not carry is refused; the unanswered and the unowed are named)
- §7 → `tests/unit/record-store-test.sh` R7 (a requirement records its issue text and part; a changed part sends its requirements to rejudge; an unchanged one keeps its state)
