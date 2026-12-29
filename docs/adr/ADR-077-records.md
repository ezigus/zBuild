# ADR-077 — Records: every statement a stage makes is a record

**Status:** Live
**Design:** Engine → Records and kinds

Every statement a stage makes — a requirement, a design part, a test, a change, a finding, a version of the issue's text — is a record, kept by the stage that made it. The engine knows no stage and nothing about what a record means; it holds every record to the same rules, mechanically.

## Decision

### §1 — A record and where it lives

A record is `{id, kind, text, by, state, fields, history, born}`: its id, one of the kinds, its latest words, the stage that made it (its **raiser**), its state, its typed fields, every change to it (who, which run, which try; no notes), and a stamp no other record shares. A record lives across tries and runs.

A stage's records live in its one output file, `<stage>-output.json` (type `stage-output.json@1`), after its verdict: `{output: 1, outcome, reason, data, by, next, records, answers}`. `next` holds each code's next number; `answers` holds the stage's answers to other stages' records. No other stage writes that file.

### §2 — Six kinds, one file each

The kinds are issue-text, requirement, design-part, test, change and finding. Each is defined by one file, named for the kind, that names no stage: its first state, its states, which are closed, which are gone (never to come back), the moves between states, the words another stage may answer with, its fields with their JSON types, and which of them a check measures again on every run. `finding`, which every stage raises, is the engine's: its file is in `config/records/`, and it alone describes the finding and each of its words; a stage file declares only its own types of it. Every other kind's file sits in the folder of the stage that makes it, beside its stage file, and only that stage file names it (`records: kinds: <kind>: rules: <stage>/<kind>.json`); the engine learns a kind from nowhere else. Adding a kind is adding its file and naming it in its stage file.

### §3 — Types

A type is a variety of a kind with its own fields; a limit is a type of requirement. The stage that creates a type declares it in its stage file: its fields (each required or optional), what it is, and when another stage should raise a finding about it. Types are scoped to their stage and kind. The record library refuses a type the stage did not declare, a missing required field and a field the type does not list. A kind file may name fields any type may carry because the engine sets them (`every_type`). A field marked `field!` is required of every record a write makes new, while a record written before it was asked for still holds; the field list a prompt shows names it required, never optional (a lens finding's `outcome`, ADR-068 §2).

### §4 — Ids

An id is the raiser's two-letter prefix, a code of 3–4 capitals or digits, a dash and a number (`TELOCK-1`).

Design is told the code each part's type gives, the same for each part of that type: the title `TITL`, a decision `DECI`, a step `STEP`, the wiring `WIRE`, a check it supersedes `SUPR` (`DSSTEP-1`, `DSSTEP-2`). It names its own code only for a SPEC and a question.

- A number is never given twice: a new record's number is one more than the highest its code has had in the stage's file, open, closed or removed.
- Each stage numbers only from its own file. Nothing else sets a number.
- Prefixes are unique: the engine refuses to start a run in which two stages share one.
- A test tag names the issue: `[#<issue>/DS-3]`.

### §5 — Only its raiser changes a record

1. Only the raiser creates, moves (along its kind's moves), rewords and sets fields, in its own file.
2. Any other stage answers it, in its own file, with one of the kind's answer words and why. An answer never changes the record; the raiser reads every answer and decides. A check that still finds what its finding says moves the finding, so an answer that it was fixed no longer stands and the finding waits on its fixer again.
3. A stage never answers its own record, except a finding: any finding of its own it answers fixed or wrong, saying why, or closes once it no longer finds it, however it was raised; a question of its own is never answered fixed or wrong: it is confirmed or closed (ADR-068 §3). Every finding names its raiser in `raised`, set by the records library like its other fields: the stage, when its writing call raised it; the check, when a check raised it (the check it names in `check:`, or the check call's); a question or a note names the check. No reply sets it, and a finding written before the field is read by the same rule. No check reads an answer to a finding the stage raised itself, so fixed or wrong on one closes it, the answer its reason; a line under that answer (a `quote:`) is the close's note, never the finding's field. A check that still finds a problem after its finding was closed raises a new one; a closed finding is never opened again. A stage that closes the finding it handed on about a step has that step back to do.
4. A change starts it over: a move, a new wording or a field change voids every status given before it (a field its kind measures again on every run is written over and is no change, §2), except a stage's own open finding about the record, which stands until it is closed (§6). A status given by a stage that answers the change (a kind whose rules say its records are the change the branch commits, `the_change`) also names the branch's commit it was given at, and a new commit voids it, whatever kind the record is: what the branch commits is code, tests, docs and ADRs, never the run's own events, records, outputs or state. Another stage's status stands across a commit. The engine reads the commit as each stage starts and as it ends, from the run's repository, else the checkout the run is in; with none known, a status stands.
5. A stage run again sees what it said before: its own records and every answer to them.

### §6 — Stating a status

A stage answers the kinds its stage file lists under `answers:`, and owes a status on each record of them: **holds** (it checked it and finds it right), or a **finding** about it. There are no verdicts. The kinds it lists under `sees:` it reads and owes nothing: a record of them never waits on it. A type its kind file lists under `no_status` (a plan's title) is shown in full and owed by no stage, and never waits on one. Intake's words check is told in its prompt, by id, each requirement that owes it a status, and is offered the stop word alone only when it owes none. A reply that leaves a status owed is asked again once, naming each. A record of the stage's own that names another record's id whole in a field (build's change naming its step, a finding's `about`) is also its status on it, and the engine does not wait on the stage for that record, while it stands: an open finding until it is closed, any other record while it is not gone and changed last after the record it names did, as a status counts only since a record's latest change; an id inside a sentence never counts. What a stage still owes is computed once, by the done rule: the records its prompt marks to answer are exactly those the engine waits on it for. An answer a reply owes on a record that is not a finding is given by holds, or by a new finding of the reply born open, of a type that is no question or note, whose `about` names it; it counts only if the stage still keeps that finding once its own rules have held the reply. No other field or record answers it. One owed on a finding needs an answer word (ADR-068 §4). A stage whose own code states its status on a kind (intake's holds on each issue text it took in) lists that kind under `states_itself:` too, and its calls are not asked for one. How a status is given is stated once, by the engine, to every call of a stage on the kinds it answers, and to its checks (composed with `--check`) also on the kinds it makes other than a finding (no other call states its own records' status): a record marked to answer that holds gets `<its id>: holds — <why it holds>`, and one that does not hold gets no line of its own, the finding about it being its answer. No stage states a holds line of its own.

### §7 — When a record is done

A record is done when every stage in the run that answers its kind has stated its status on it since its latest change, in this run or an earlier one, and no open finding is about it. A stage that has not run since the change leaves it not done. Silence is never approval. Anything not done is open. A delivery run judges records by the template of the run that built the change (`ZBUILD_RECORDS_TEMPLATE`); one it cannot find is an error.

### §8 — How the engine holds records to the rules

- One library writes records, `scripts/lib/record-file.sh`. Every write is checked against the kind file and the writing stage's stage file, and refused with nothing written if it breaks them. Every write is one jq and one move.
- A lint checks the kind files, and every stage file's `records:` against them: each kind a stage file creates, but `finding`, names its rules file, in the stage's own folder, named for the kind, and JSON; a stage file names rules only for a kind it creates, and no two name the same kind.
- A reply's field line for a field of the stage's own record that is already set changes nothing when it gives the value the field holds. A stage that does not edit its records is refused one that gives another, except on a record in a state its kind lists under `raiser_owes` (a requirement in rejudge: the issue's words for it changed, so the parts it came from may too), whose field its kind marks `anew` (a requirement's source, never its limit) takes the value given; a stage that edits them (build, design) changes the field.
- After every try the engine checks the stage's output file. One that fails is replaced by its saved copy and the try is `unusable`.
- A records file is never started again: one that cannot be used is put back from its saved copy, so no id is given twice.
- A stage's records file takes no lock: only its own stage writes it.
- The library's calls return 0 when done, 1 when the rules refuse the change, 2 when the file cannot be used (a folder, a link, unreadable, empty, not JSON) and 3 when the write itself is refused (the disk or the setup); callers read these codes.

### §9 — A quote belongs to the words it was given with

A record's quote is the evidence for its words, and goes with them. A quote travels on the note that gives a record its words: its making, a move with new words, a rewording or an answer; a record made with a quote keeps it on its making note, never in its fields, and a type that needs a quote is held to that note's. A record's quote is the quote of its latest words, read through one definition in the records library (`rec_quote`, with `rec_said` and `rec_fields`); every reader of a quote uses it. New words given with no quote leave the record with no quote; a quote given with no new words quotes the words it is under. No field change carries a quote: the library refuses one, and a reply's `quote:` line under a move or a rewording goes on that note. A records file saved before this rule keeps a quote in its field: that is the quote of the words it was saved with. No hold or check reads a record's words to decide whether its quote is needed or checked: a quote that is given is checked; one that is not given is not.

## Why

One shape for every statement lets the engine route, count and show work without knowing any stage, and lets a later run carry on exactly where an earlier one stopped.

## Enforced by

- §1 → `tests/unit/stage-output-file-test.sh`; `tests/unit/record-file-test.sh`; `tests/unit/record-history-test.sh`
- §2 → `tests/unit/record-rules-test.sh`; `tests/unit/record-kind-names-test.sh`; `tests/unit/kinds-by-stage-test.sh` KS1, KS2, KS3, KS5; `tests/unit/prompts-name-no-stage-test.sh` SN2; `tests/unit/manifest-records-test.sh` SN2
- §3 → `tests/unit/record-declared-types-test.sh` (D15: field!); `tests/unit/manifest-records-test.sh`; `plugins/agent/review-lens/tests/review-lens-records-test.sh` LR19
- §4 → `tests/unit/ids-one-rule-test.sh`; `tests/unit/finding-ids-writers-test.sh`; `tests/unit/stage-files-test.sh`; `tests/unit/design-records-test.sh` DR14
- §5 → `tests/unit/previous-work-by-kind-test.sh` PW7; `tests/unit/record-writer-checks-test.sh`; `tests/unit/stage-record-answers-test.sh`; `tests/unit/records-previous-work-test.sh`; `tests/unit/own-finding-close-test.sh` OF1, OF2, OF3, OF4, OF5, OF6, OF7; `tests/unit/record-history-test.sh` H6; `tests/unit/prompt-contract-every-stage-test.sh` E12; `plugins/agent/test-author/tests/test-author-reply-form-test.sh` TR18, TR19; `plugins/agent/intake/tests/intake-repo-check-answers-test.sh` RA1; `plugins/agent/build/tests/build-step-answers-test.sh` BS35; `tests/unit/design-unclear-review-test.sh` DR4; `tests/unit/intake-reply-form-test.sh` IR6; `tests/unit/raised-standard-test.sh` RS1, RS2, RS3, RS4; `tests/unit/status-judged-against-change-test.sh` JC1–JC4, JC7, JC8, JC9, JC10; `tests/integration/branch-commit-dispatch-test.sh` JC5, JC6; `tests/unit/loop-waits-test.sh` LW22; `plugins/tool/test/tests/records-fixed-again-test.sh` R18; `tests/unit/prompt-reader-forms-test.sh` PF1; `tests/unit/intake-told-rules-test.sh` TR2; `tests/unit/prompt-reader-forms-test.sh` PF6
- §6 → `plugins/tool/test/tests/records-about-test.sh` RA1, RA2, RA3, RA4; `tests/unit/owed-status-test.sh`; `tests/unit/records-seen-test.sh`; `tests/unit/record-reply-fix-named-test.sh` F3; `tests/unit/intake-records-test.sh` IR12; `tests/unit/prompt-contract-every-stage-test.sh` E14, E16, E17; `tests/unit/manifest-records-test.sh` M6; `tests/unit/intake-told-rules-test.sh` TR1; `tests/unit/stage-sees-test.sh` SE3; `plugins/agent/build/tests/build-step-stands-test.sh` SA1; `tests/unit/stage-router-test.sh` SR10; `tests/unit/stage-router-test.sh` SR11, SR12; `tests/unit/loop-waits-test.sh` LW16; `tests/unit/loop-waits-test.sh` LW17, LW18; `tests/unit/loop-waits-test.sh` LW20
- §7 → `tests/unit/run-open-items-test.sh`; `tests/unit/records-seen-test.sh` RS7; `tests/integration/loop-ends-by-records-test.sh`
- §8 → `tests/unit/kinds-by-stage-test.sh` KS4; `tests/unit/record-file-test.sh`; `tests/unit/records-saved-copy-test.sh`; `tests/integration/records-saved-copy-test.sh`; `tests/unit/restore-outdated-records-test.sh`; `tests/unit/record-reply-test.sh` P7, P11; `tests/unit/intake-texts-test.sh` IT8; `tests/unit/prompt-reader-forms-test.sh` PF5; `tests/unit/record-rules-test.sh` RL4
- §9 → `tests/unit/record-quote-words-test.sh` QW1, QW2, QW3, QW4, QW5; `plugins/agent/review-lens/tests/review-lens-records-test.sh` LR22; `plugins/agent/build/tests/build-reply-form-test.sh` BR3, BR12; `plugins/agent/build/tests/build-step-answers-test.sh` BS5; `tests/unit/design-unclear-review-test.sh` DR6; `tests/unit/intake-unclear-test.sh` IU9, IU13; `tests/unit/prompt-reader-forms-test.sh` PF5
