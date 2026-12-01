# ADR-077 — One record for every statement, with its state, kept as JSON

**Status:** Accepted (2026-12-01)
**Issue:** #2675 (the shared record, 1/7; the stages move in #2676–#2681)
**Related:** ADR-041 (flock; amended: no unlocked fallback here), ADR-060 (JSON between engine and stages), ADR-055 §1 (stages find what they need by content), ADR-068 (findings and their answers), ADR-069 (a requirement's status), ADR-071 (topics), ADR-072 (judging calls), ADR-059 (issue and run keying)

## Context

On #1608 (runs 46318159393 and 46344283170) the stages talked past each other. issue-acceptance was shown answers to findings that were already closed, as "(its text is not kept)", because the answer reader read every result file and could not tell open from closed. build and test-author had no way to tell design "this test must change". A check's reply left out every requirement line it owed. An `ANSWER` naming an unknown id was dropped without a word.

Each stage raised things in a form of its own, about ten line forms, and what was open or closed was spread over each stage's result file, `finding-ids-*.json`, `requirements.json`, `design-steps.json`, the checks' kept verdicts and `run-open-items.sh`. Only finding ids were minted by the engine, under no lock. Requirement and design ids were written by the model and checked afterwards.

## Decision

### §1 — Every statement is a record

A record is `{id, kind, text, by, state, fields, history}`: what was said, who said it (`by`, a stage), where it stands (`state`), what else is known about it (`fields`), and every change of state (`history`: the state, who made the change, the run and the try). A record lives across tries and runs.

### §2 — Six kinds, and their rules in one file

The kinds are **requirement** (limits too), **design part** (a decision, a SPEC, a step, the wiring, the checks it breaks), **test**, **change** (build's work for a step), **finding** (a failing check, a test-stage check, the acceptance check, a secret found, a lens finding or suspicion, a question about the issue's words) and **issue text** (each version of the issue's body, and each comment).

`config/records.json` holds each kind's id prefix, who may create its records (for example, only the engine writes issue text and only intake a requirement), its first state, its states, the moves between them, and its fields. What used to be separate is a state or a field:
- **States:** a requirement's covered, met, untestable, removed and rejudge; a design part's or change's done, wrong and not-mine; a test's held pass; a question's assumed, confirmed and overturned; a finding's answered and closed.
- **Fields:** a finding's severity, score, `proven` and `confirm_by` (a suspicion), its quote and the check that raised it; issue-check's verdict on an issue text; a requirement's limit flag, tag, source and evidence.

Changing what a record may do means changing this file. `scripts/lib/record-store.sh` is the one place it is enforced.

### §3 — Every change names who may make it

Each move between states names who may make it: a stage, `raiser` (the stage that wrote the record), `any` stage, or the `engine`. `raiser` and `any` are words of the rules, not stages: neither may be who writes, moves or sets, and who writes must be a stage name (lower-case letters, digits, `_` and `-`, as `review_lenses`). For example, only the stage that raised a finding closes it. Each field names who may set it, and takes one JSON type. A move the kind does not have, a move by a stage the move does not name, an unknown field, a value of the wrong type, and a field set by a stage it does not name are all refused, saying which; a refused move names the moves there are from the record's state and who may make each, so a stage can correct itself. A refused change leaves the store as it was.

### §4 — Ids are minted by the store and never reused

An id is the kind's prefix and a number (`REQ-12`, `FND-3`). The store keeps each prefix's next number, so a removed record's id is never minted again, and a later run continuing the store goes on from the highest. A counter that is missing or behind the store's ids is not believed: the next id is above both. Only an id the library could have minted (a whole number of at most 15 digits, written as digits) moves a counter; a hand-written `REQ-1.5`, `REQ-1e5` or one of 16 digits never does. Writes are made under `<store>.lock` with flock, which is required: without it nothing is written, so two writers can never mint one id. A store file that is there but is not one JSON object with a list of records, each an object with its own text id, and an object of counters, each a whole number below 10^15 (empty, `null`, two values, cut short, a record that is not an object, an id written twice, a counter past 15 digits) is refused, never started again, and so is a store gone while its copy is there. Each write keeps a copy of the store it writes in `<store>.bak` before it replaces the store (a new store's copy after it, so a reader never finds a copy without its store); a write whose copy cannot be kept writes nothing, and one whose move fails puts the copy back to the store as it is. A store gone beside an empty copy says to move the copy aside to start a new store. A refusal of a broken store names `zb_rec_restore`, which puts the copy back under the lock, copying the broken file aside byte for byte first (`<store>.bad`, an earlier one kept as `.bad.2` and on; a name taken by a link is skipped, never written through) and moving each counter past every id the broken file still shows as a record's own id (`"id":"REQ-12","kind":"`, at most 15 digits; a number in a record's text or fields is never taken), so no write is lost and no id is minted again. A sound store is not restored, and a kept store that is broken too is not put back.

### §5 — One store, one library, checked against the rules

A store is one JSON file, `{schema, next, records}`, read and written only through `scripts/lib/record-store.sh`:
- **Writing:** `zb_rec_new_v`, `zb_rec_move` and `zb_rec_field` make one change; `zb_rec_apply` makes a list of them in one write, all or none, naming the change refused. A change's names (its kind, author, text, id, state, field) are text, or it is refused. Every write is checked against the rules before it lands, written compact to a temporary file beside the store and moved. A write runs three programs (flock, jq, mv) however many changes it makes, and `mkdir` once more when the store's folder is not made yet. A record's text, fields and values reach jq on file descriptors, never as arguments, so text of any length is stored as written.
- **Reading:** `zb_rec_get` and `zb_rec_list`. A store that is not one, is gone while its copy is there, or cannot be read is rc 2, said so (naming `zb_rec_restore` where it would help): never a missing record (rc 1) or an empty list.
- **Checking:** `zb_rec_check` checks a store against the rules (known kinds and states, unique ids, each id below its counter, known fields). `zb_rec_rules_check` checks the rules themselves (every move's states and every kind's first state are its own, prefixes unique, every move and field names who may make it).

Where a store lives is its caller's choice. A stage that moves to it keeps it among the issue's artifacts, which hydrate and persist carry across runs (ADR-059).

### §6 — A message carries records and says what its reply owes

The engine makes every message (`zb_rec_message`): who it comes from, who it goes to, the records it carries, and the records its reply owes an answer for. A stage never names another stage (ADR-055 §1): a stage's reply names records, and the engine decides where a message goes. Ids are taken as written, split on white space, never as file patterns. An unknown record is refused, and so is an owed one the message does not carry. `zb_rec_unanswered` names the owed records a reply leaves unanswered, and `zb_rec_unowed` the ones it answers without owing them, so neither is dropped without a word. A reply it cannot read answers nothing: every owed record stays unanswered, and the call fails.

### §7 — A requirement knows where it came from

A requirement's `source` field names the issue text and the part of it the requirement was taken from. When the issue's text changes from one version to the next in some parts, `zb_rec_issue_changed` moves every requirement taken from those parts of the old version to `rejudge`, by the engine, where its state allows it. A requirement from an unchanged part, from another text (a comment with a part of the same name), or already removed keeps its state; with no changed part, nothing moves.

## Consequences

- No stage moves in #2675. The stages move to the record in #2676–#2681, and each move amends this ADR and the ADR it replaces:
  - #2676: the helpers that turn a model's plain lines into records and back;
  - #2677: the build loop;
  - #2678: intake, issue-check and design;
  - #2679: the judges;
  - #2680: delivery and running;
  - #2681: removing the old forms.
- A model never writes JSON: the engine writes records, and a model's reply stays plain lines (ADR-060, #2676).
- What the engine shows a person (the status comment, the PR body, the logs) is drawn from the records by one helper (#2676), used as each stage moves (#2677–#2680); #2681 removes the readers of the old result files.
- A record's text and free fields are stored as written, newlines, markdown and control characters included. Whatever shows them escapes them for where they go: a prompt, a line a parser reads, a comment or a PR body (#2676's one helper for them), a terminal. Ids and states are safe as they are.
- Left for later issues, each to be named in its text before it is built:
  - #2677 (the first stage to write records; its Scope to name `core/state/artifact-persist-mask.sh`): a stage writes its records in one `zb_rec_apply` per step, not one write per record; the engine turns a refusal (rc 1) and a broken store (rc 2) into an event, and calls `zb_rec_restore` when a store is broken; the secret masking at every snapshot (`core/state/artifact-persist-mask.sh`, which rewrites files without the store's lock) takes `<store>.lock` before rewriting the store.
  - #2676 (the helper that shows records to people): the status line for a refusal or a broken store; and the helper names an id in a comment or PR body only once the persisted copy of the store holds it, so a run killed before its snapshot cannot mint it again.

## Implementation Notes

- `scripts/lib/record-store.sh` runs one `jq` program per write over the whole store (it reads the store with `--rawfile` and parses it once, checks its shape, makes the change and prints a status line and the new store). jq's `-R` is never used on a store: it splits a multi-byte character across its read buffers. The rules come from `config/records.json` (`ZBUILD_RECORD_RULES` names another rules file, for a test). The program returns `{store, out}` or `{error}`; an error is said on stderr, prefixed `record-store:`, and nothing is written.
- A history entry takes the run from `ZBUILD_RUN_ID` and the try from `ZBUILD_STAGE_TRY` (0 when it is not a number). No clock.
- The lock is flock, required software (#2688 will enforce the list at start). A write or restore waits `ZBUILD_RECORD_LOCK_WAIT` seconds for it (30 by default), then is refused, saying so. This library writes nothing without it, rather than fall back to an unlocked write. The temporary file beside the store has one name (`<store>.tmp`), used only under the lock: a failed or killed write leaves at most one, which the next write replaces. A link, a folder or a second name of the store at `<store>.tmp` or `<store>.bak` is refused, never written through.

## Enforced by

- §1 → `tests/unit/record-store-test.sh` R1 (a record holds its id, kind, text, author, state and its history with run and try; a try that is not a number is kept as 0)
- §2 → `tests/unit/record-store-test.sh` R3 (the six kinds and their prefixes; every state and field the section names is in `config/records.json`, issue-check setting the verdict; an unknown kind, an empty text or no author is refused), R5 (a finding's severity, score, `proven` and `confirm_by`; list takes a kind), R10 (only those a kind names create its records)
- §3 → `tests/unit/record-store-test.sh` R4 (only the raiser closes its finding; any stage answers one; a move the rules lack, an unknown state or id is refused, each saying which; a named move by the named stage is taken; untestable back to covered, covered back to open, a done design part said wrong), R5 (an unknown field, a wrong type, a value that is not JSON, or the wrong stage is refused, saying which), R9 (a refused change leaves the store as it was), R10 (`raiser` and `any` may not be who writes)
- §4 → `tests/unit/record-store-test.sh` R2 (a kind's next number; kinds count apart; a removed id never reused; a later run goes on from the highest, its history naming that run; twenty writers at once get twenty ids), R10 (a missing or behind counter is not believed; an empty file or one that is not a store is refused and left; with no flock nothing is written; fields that are not an object are refused; a store named without a folder is the working folder's)
- §5 → `tests/unit/record-store-test.sh` R8 (a store its writers made passes; an unknown kind or state, a duplicate id, an id at its counter, an id not its kind's or a field the kind lacks fails, named; a store that is not JSON fails; the real rules are consistent, and rules naming an unknown state or first state, a shared prefix, a move naming no one or a field type that is not JSON's fail, named)
- §6 → `tests/unit/record-store-test.sh` R6 (a message names sender, receiver, what it carries and what it owes; an unknown id or an owed id it does not carry is refused; the unanswered and the unowed are named; a reply it cannot read leaves every owed id unanswered and fails; ids split the same on a newline; an id is never a file pattern)
- §7 → `tests/unit/record-store-test.sh` R7 (a requirement records its issue text and part; a changed part sends its requirements to rejudge, by the engine; an unchanged part, another text's part of the same name and a removed one keep their state; no changed part moves nothing; an unknown issue text is refused)
- §3, §4, §5 (review on #2675) → `tests/unit/record-store-test.sh` R11 (a write, and a batch of twenty-seven changes, runs flock, jq and mv only; a batch is all or none, naming the change refused; changes that are not a JSON list or an unknown change are refused; the store is one compact line), R12 (each write keeps `.bak`; a broken store is rc 2 to get, list and message, a missing record rc 1; a write to a broken store is refused naming `.bak`; restore puts it back and keeps `.bad`; a broken `.bak` is not put back), R13 (a 1.2 MB text is stored; a last newline is kept; fields that are not JSON are refused, said plainly; a refused move names the moves from its state)
- §3, §4, §5 (review round 2 on #2675) → `tests/unit/record-store-recovery-test.sh` R14 (a batch change whose names are not text is refused as a change, landing nothing; a store holding `null` or two values is broken, not written, not checked sound; restore refuses a sound store, and after a restore no id the broken file shows is minted again; a kept store holding two values is not put back); `tests/unit/record-store-test.sh` R12 (`.bak` is a copy of the store each write wrote; after a restore the next id is past every one minted)
- §2, §3 (the rules as decided) → `tests/unit/record-rules-test.sh` RL1 (each kind's prefix, who may create it, its first state and its states), RL2 (each move and who may make it), RL3 (each field, its type and who may set it); a change to `config/records.json` fails until this file changes with it
- §4, §5 (review round 2 on #2675) → `tests/unit/record-store-test.sh` R11 (a store in a folder not made yet adds `mkdir`, once), R13 (markdown and control characters are stored as written); `tests/unit/record-store-recovery-test.sh` R15 (a restore and a write wait for the lock another writer holds, refused when it is not freed in time; once freed, restore runs)
- §3, §4, §5 (review round 2 on #2675) → `tests/unit/record-store-recovery-test.sh` R16 (a store gone while its `.bak` is there is refused and restored; a write whose `.bak` cannot be kept writes nothing; a read of a broken store names `zb_rec_restore`, one it cannot read says so; `.bad` is byte for byte and an earlier one kept; restore takes ids only from ids' places; who writes must be a stage name)
- §3, §4, §5 (review round 3 on #2675) → `tests/unit/record-store-recovery-test.sh` R16 (a read of a store gone beside its `.bak` is rc 2, naming restore; restore takes no id past 15 digits even in an id's place), R17 (a reader during the first write sees a sound store; a write whose move fails leaves `.bak` as the store; an id of 16 digits, a fraction or an exponent never steers a counter; restore moves a counter past an id only the broken file shows; names that are not lower-case stage names are refused; restore takes no id from inside a record's fields and never writes through a link at `.bad`; failed writes leave at most one temporary file; a record that is not an object, or counters that are not an object, make a store broken, read, written and restored alike; restore says which file it cannot read; an empty `.bak` with no store says to move it aside; a stage name may hold `_`)
- §4, §5 (review round 4 on #2675) → `tests/unit/record-store-recovery-test.sh` R18 (a link at `.tmp` or `.bak`, or a second name of the store at `.tmp`, is refused by a write and by restore, the other file untouched; a counter past 15 digits or an id written twice makes a store broken; a record without a text id reads as broken and is restored; failed restores leave at most one temporary file); `tests/unit/record-store-test.sh` R8 (a counter that is not a whole number below 10^15 fails the check, named)
