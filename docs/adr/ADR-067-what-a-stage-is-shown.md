# ADR-067 — What a stage is shown, and how its reply is read

**Status:** Live
**Design:** Engine → What a stage is shown

What goes into a stage's prompt, how much of it, and how a model's reply is read back into records.

## Decision

### §1 — Inputs

Every stage is handed every earlier stage's latest output, its own included, from any earlier try or run, through the input index (`ZBUILD_STAGE_INPUTS`), nearest stage first. A stage finds what it needs by what an output contains, never by a stage's or a file's name.

A stage run again after a try that was unusable is shown why that try could not be used. (Amended 2026-12-18, #2773.)

A stage's guidance is read only from a regular file under the repository's own `.zbuild/prompts/`, named `<stage>-overrides.md` for a stage name with no path in it; a path that leaves the repository (absolute, `../`, a link or hard link out, a linked folder) or lands on the security floor (`legacy-DoNotUse/`, secrets) is refused, and guidance over the size cap is cut with a mark saying so.

### §2 — Six sections, in one order

| Section | Written by | Holds |
| --- | --- | --- |
| From the repo | engine | The target repository's intent (`.zbuild/vision.md`) and rules (`.zbuild/rules.md`, else zBuild's defaults), and its guidance for this stage when present (`.zbuild/prompts/<stage>-overrides.md`). |
| What you own | stage | Its job, first. |
| What you judge against | stage | Its standard. |
| Previous work | engine | Earlier outputs; the records of the kinds the stage sees, each with every answer to it; the findings meant for it; the kinds and types in this run, with what each is and when to raise a finding about it. |
| What you must not do | stage | Its limits. |
| Rules for this stage | engine | What is true for every stage: the read-only rule for a stage that may not change the repository, its notes file, its time and turn budget per call, the reply form, and the status it owes on what it sees. |

A stage writes only its three sections; the library puts every prompt in this order. Before each call the router checks the order and refuses a prompt that breaks it. The engine never edits a stage's text, and its blocks hold only what is true for every stage.

### §3 — Plain words

Model-facing text names no internal check, label, code, ADR or issue number, and no stage: it names the kind of record or output it means. Feedback says what was tried, what happened and what to change, in words the reader was given. Examples obey the rule they show. A prompt never tells a stage to skip part of its own job or to do what it may not do. A lint reads every file listed in `config/model-facing-sources.txt`.

### §4 — How much is shown

- **In full:** the stage's own open records with every answer (never capped); the findings meant for it; the records it sees and has not stated its status on since their latest change — of another stage's group, 25, those it has not answered first. The rest wait, with a line saying so; they are neither carried nor owed until shown.
- **As a one-line index** (id, kind, type, short text): every other record it sees, 40 a group, then "N more not shown".
- **Its own closed records, as three lists** (40 each): removed, never bring back; done, leave as is; judged wrong — raise again only with new evidence, each with its check's reason.
- **Grouped** by creating stage and kind, each group headed by that stage's description of the kind and by the kind's answer words, open items first.

### §5 — The reply form

A model never writes JSON. It replies in plain lines, in one form for every stage, read by one parser into changes to the stage's own records:

- `<CODE>: <state> — <text>` makes a record; the file gives its number.
- `<ID>: <state> — <text>` moves or rewords one of the stage's own records; on another stage's record it is an answer.
- `<field>: <value>` sets a field of the item above; `| <text>` carries on its text.

Any other line is a problem, named with what to do. A **hard** problem makes the whole reply unusable; a **soft** one makes one item doubtful. Either is asked again once, saying what was wrong and showing the reply. What was wrong is named, not only the line: a code that is no code says what a code is, and the lines under it are not refused one by one; a `| ` line under a one-word field (`type:`, `kind:`) or under nothing says where a record's words go. The form a stage is shown says it too: a `| ` line carries on the line just above it. Every prompt that asks for a code states the reader's rule. (Amended 2026-12-18, #2773.) A reply holds only records: the form says to write no sentence of one's own, not even to say nothing was found (with nothing to raise or answer, `LOOP_COMPLETE` alone), and a line not in the form is told so with the form and that a sentence of one's own is left out. (Amended 2026-12-19, #2778.) If the first reply had only soft problems and the second is unusable, the first is kept and its doubtful records are marked `unchecked` for the stage's check to judge. Still wrong, the try is `unusable`.

### §6 — Quotes

Every quote (`<file> | <line>`, or the issue's words) is checked by script the moment it is written, under one rule: a bad quote is asked about again once, naming it; still bad, that one item is left out, a note says why, and the rest is kept. A left-out item never passes: what it was about stays owed.

### §7 — A judge reads the code itself

A check call reads the code and git for itself, is pointed at the change, and is never shown its own stage's reasoning or earlier verdict. It quotes what it complains about.

### §8 — Notes

Every stage has a notes file, written as it works and handed back to it under Previous work. Notes hold only what is true now; notes written for an earlier version of what the stage made are marked so.

## Why

One prompt shape and one reply form let every stage be held to the same rules, and keep the engine's words and the stage's words from ever being mixed.

## Enforced by

- §1 → `tests/unit/earlier-output-by-content-test.sh`; `tests/unit/retry-own-outcome-test.sh` H14; `tests/unit/stage-readers-test.sh`; `tests/unit/prompt-overrides-load-test.sh` L4, L5, L6, L8, L11, L12, L13, L14; `tests/unit/scope-governance-test.sh`
- §2 → `tests/unit/stage-prompt-contract-test.sh`; `tests/unit/prompt-contract-every-stage-test.sh`; `tests/unit/engine-blocks-shared-only-test.sh`; `tests/unit/prompt-overrides-load-test.sh`
- §3 → `tests/unit/lint-plain-prompts-test.sh`; `tests/unit/prompts-name-no-stage-test.sh`
- §4 → `tests/unit/record-view-test.sh`; `tests/unit/own-record-lists-test.sh`; `tests/unit/records-previous-work-test.sh`
- §5 → `tests/unit/record-reply-test.sh`; `tests/unit/record-forms-test.sh` RF6, RF7, RF8; `tests/unit/record-reply-take-test.sh`; `tests/unit/stage-prompt-reask-test.sh`
- §6 → `tests/unit/quote-left-out-test.sh`; `tests/unit/judge-quotes-test.sh`; `tests/unit/quote-closest-line-test.sh`
- §7 → `tests/unit/judge-tools-test.sh`; `tests/unit/fresh-judge-prompt-test.sh`
- §8 → `tests/unit/notes-earlier-version-test.sh`
