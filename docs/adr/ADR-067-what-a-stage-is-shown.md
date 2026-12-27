# ADR-067 — What a stage is shown, and how its reply is read

**Status:** Live
**Design:** Engine → What a stage is shown

What goes into a stage's prompt, how much of it, and how a model's reply is read back into records.

## Decision

### §1 — Inputs

Every stage is handed every earlier stage's latest output, its own included, from any earlier try or run, through the input index (`ZBUILD_STAGE_INPUTS`), nearest stage first. A stage finds what it needs by what an output contains, never by a stage's or a file's name. An earlier output that is damaged is left out of the index's inputs and announced (`stage.input.degraded`); an empty one is left out silently. A records file is listed whatever its state. After a failed try, Records still shows the stage's last good output: its summary, or with none its result's words.

An output may name what it is about, its topic: `ask`, `tests` or `change`, with a `description:`; one with no topic reaches no stage that declares `takes:`. A stage's `takes:` names the topics its Records shows, each with a `for:` saying what it is for; a stage with no `takes:` is shown every output, and a stage always sees its own. A manifest naming another topic, a take with no `for:`, or an output with a topic and no `description:` is refused at load.

A stage run again after a try that was unusable is shown why that try could not be used.

A stage's guidance is read only from a regular file under the repository's own `.zbuild/prompts/`, named `<stage>-overrides.md` for a stage name with no path in it; a path that leaves the repository (absolute, `../`, a link or hard link out, a linked folder) or lands on the security floor (`legacy-DoNotUse/`, secrets) is refused, and guidance over the size cap is cut with a mark saying so.

### §2 — Six sections, in one order

| Section | Written by | Holds |
| --- | --- | --- |
| From the repo | engine | The target repository's intent (`.zbuild/vision.md`) and rules (`.zbuild/rules.md`, else zBuild's defaults), and its guidance for this stage when present (`.zbuild/prompts/<stage>-overrides.md`). |
| What you own | stage | Its job, first. |
| What you judge against | stage | Its standard. |
| Records | engine | What has been done before, one section a kind: the records of that kind, whichever stage made them, and what earlier outputs of that kind say (their verdict, summary and errors), an output of no kind under other work and the stage's own last output in a section of its own; the records of the kinds the stage sees, each with every answer to it; the findings meant for it; the kinds that are the stage's own (those it creates, sees, or is shown a group of), each with what it is, its words, and its types with when a finding is raised about one; and the stage's own types of the finding, with when it raises one. |
| What you must not do | stage | Its limits. |
| Rules for this stage | engine | What is true for every stage: the read-only rule for a stage that may not change the repository, its notes file, its time and turn budget per call, the reply form, and the status it owes on what it sees. |

A repository file's headings are pushed two levels down, so none reads as one of these sections, and a note in `<!-- … -->` in a rules file is not sent. A repository with no rules in `.zbuild/rules.md` is shown zBuild's default rules, and the run's status comment says so. The rules for every stage include: never name a line number, name the file and the function or quote the text; and, for a call that builds, if what it is asked to produce is already there and right, confirm it and finish without redoing it.

The engine alone puts records into a prompt, and only in Records: every record of the kinds the stage lists in its manifest, those it answers (`answers:`) and those it only reads (`sees:`), and the stage's own, each once, built from the stages' outputs in the records' one format, with every answer any output holds to it. One engine helper makes every model call's prompt, a check's too: Records is written again from the outputs as they stand then, so a later call in one dispatch sees what an earlier call wrote. What a call answers is the stage's own choice, a check's too, given in the call's message; a stage's main call answers the records of the kinds it answers that it has not answered since their latest change. A group of a kind the stage only reads says it gives them no answer. Records marks each record the call's message says it answers (answer this), and each record the stage answered before and that has changed since (changed since you answered it), with its words when the stage answered it; a commit alone changes no record. A record's list fields are numbered, so a part can be cited. A stage's own sections hold only its instructions and the facts its job needs that are not records: the copy of the code from before the change, the whole line an answer quoted, the test lines with no tag, the commit the change started from and the test verdict; they never name or copy a record. A record is known by its id, never by its words. No record says who made it and no answer who gave it, the stage's own included; no earlier output is shown by where it is. A stage with nothing before it is told so, naming no stage. A prompt is never put in a program's environment: a prompt of any size reaches the model and its reply is taken.

A stage writes only its three sections; the library puts every prompt in this order. Before each call the router checks the order and refuses a prompt that breaks it. The engine never edits a stage's text, and its blocks hold only what is true for every stage.

### §3 — Plain words

Model-facing text names no internal check, label, code, ADR or issue number, and no stage: it names the kind of record or output it means. The text the engine gives every stage (the kinds and their types, the answer form, feedback on a reply, the rules for what is unclear and for outside assumptions) describes a record, or what the stage it is shown to may do ("you"), and never another stage: not by its name, not by a stand-in ("another stage", "its raiser", "the stage that makes it"), not by what it does or when it runs. A check is named by what it checks. A stage's name is never used as an ordinary word ("a design part", not "the design"); a kind's name is a record's name, and stays. A stage knows its own rules and what stage it is; it never knows another. Every stage's own text (its prompts, its checks' prompts, the messages its checks send back) names no other stage, by name, stand-in or as a word. A stage refers to itself as "this stage", "this lens" or "you", never by name. What other stages read of it (its results' reasons, its summaries, its commit messages) names no stage, not even its own; who wrote a commit is in its `Zbuild-Stage:` trailer. The text the engine gives every prompt names no stage but the one it is shown to, which it knows from the template and the manifests (ADR-054). A stage's name used as a verb ("must not build", "a later change builds") is an action, not a stage. Logs and events may name the stage; a missing job file or config key a reason leaves out is named in the log. None of this text makes a claim about when other work happens. The run's kinds are listed once each, by what each is; a stage is shown its own types of the finding, and how to answer another's finding only when it makes one of the run's kinds. Feedback says what was tried, what happened and what to change, in words the reader was given. Examples obey the rule they show. A prompt never tells a stage to skip part of its own job or to do what it may not do. The files whose text reaches a model are one list, `tests/model-facing-sources.txt`, kept with zBuild's tests: the plain-words lint and the no-stage test both read it, and every agent stage's file is on it. A file name, a path or an event name is a name, not a stage, and so is a line marked `# not-model-facing`.

### §4 — How much is shown

- **In full**: the stage's own open records with every answer (never capped); the findings meant for it; the records it sees and has not stated its status on since their latest change — every one, those it has not answered first: nothing a stage answers or reads is held back. A record in full carries its words and every field its kind declares but a log's path (no output is shown by where it is, §1). A record the call answers is drawn in full, whatever its status, and is in the call's message. A record in full no longer in its kind's first state says which, and why when the move gave a reason besides its words. A record's words over 1000 characters are cut at 1000, and the cut says so.
- **As a one-line index** (id, kind, type, short text): every other record it sees.
- **Its own closed records, as three lists** (40 each): removed, never bring back, each with its words and why; done, leave as is; judged wrong — raise again only with new evidence, each with its check's reason.
- **Once**: a record whose quote is its text shows those words once.
- **Grouped** by kind alone, whichever stage made them, each group headed by the kind's one description and, when it holds another's records, its answer words, open items first.

### §5 — The reply form

A model never writes JSON. It replies in plain lines, in one form for every stage, read by one parser into changes to the stage's own records:

- `<CODE>: <state> — <text>` makes a record; the file gives its number.
- `<ID>: <state> — <text>` moves or rewords one of the stage's own records; on another stage's record it is an answer.
- `<field>: <value>` sets a field of the item above; `| <text>` carries on its text.

Any other line is a problem, named with what to do. A problem on a line, the reader's or a change the records file refuses, costs only the record it is on: that record, every line the reader reads as part of it (a sentence of one's own is no part of one, and is left out alone), is left out with a note, and the rest of the reply is read again, so what it owes is judged on what is kept; a reply none of whose lines can be used is unusable. A status owed and not given is **hard**: still not given after the one re-ask, the reply is unusable, and what read, held to the stage's own rules, is written first, so the stage's next try starts from it; any other hard problem the stage's own rules raise writes nothing. A **soft** problem makes one item doubtful. Each is asked again once, saying what was wrong and showing the reply. What was wrong is named, not only the line: the re-ask quotes, after each problem on a line, what that line says (cut short, control characters left out), while the problem itself, which also reaches the logs, never echoes the reply's words; a code that is no code says what a code is, and the lines under it are not refused one by one; a `| ` line under a one-word field (`type:`, `kind:`) or under nothing says where a record's words go. The form a stage is shown says it too: a `| ` line carries on the line just above it. Every prompt that asks for a code states the reader's rule. A reply holds only records: the form says to write no sentence of one's own, not even to say nothing was found (with nothing to raise or answer, `LOOP_COMPLETE` alone), and a line not in the form is told so with the form and that a sentence of one's own is left out. A finding raised by design's, test-author's or build's check, or by a lens, says what would be accepted (ACCEPTED IF); one without it is a soft problem, asked again. If the first reply had only soft problems and the second is unusable, the first is kept and its doubtful records are marked `unchecked` for the stage's check to judge. Still wrong, the try is `unusable`.

### §6 — Quotes

Every quote (`<file> | <line>`, or the issue's words) is checked by script the moment it is written, under one rule: a bad quote is asked about again once, naming it; still bad, that one item is left out, a note says why, and the rest is kept. A left-out item never passes: what it was about stays owed.

### §7 — A judge reads the code itself

A check call reads the code and git for itself, is pointed at the change, and is never shown its own stage's reasoning or earlier verdict. It quotes what it complains about. Design's check, test-author's check and intake's repository check read the code from before the change in a read-only copy of the base commit, `<run state>/base-code`, outside the repository and made once per base commit; teardown removes it.

### §8 — Notes

Every stage has a notes file, written as it works and handed back to it under Records. Notes hold only what is true now; notes written for an earlier version of what the stage made are marked so. When a model call is cut off at its limit, the engine lists the steps it recorded in `artifacts/notes/<stage>.cut-off.md`, and the stage's next try is shown them; no other stage is.

## Why

One prompt shape and one reply form let every stage be held to the same rules, and keep the engine's words and the stage's words from ever being mixed.

## Enforced by

- §1 → `tests/unit/earlier-output-by-content-test.sh`; `tests/unit/output-check-memo-test.sh` M6, M8; `tests/unit/result-outcome-test.sh` O9; `tests/unit/stage-takes-topics-test.sh` T1–T8; `tests/unit/topic-vocabulary-test.sh` V1; `tests/unit/stage-contract-card-test.sh` C1, C2; `tests/unit/retry-own-outcome-test.sh` H14; `tests/unit/stage-readers-test.sh`; `tests/unit/prompt-overrides-load-test.sh` L4, L5, L6, L8, L11, L12, L13, L14; `tests/unit/scope-governance-test.sh`
- §2 → `tests/unit/previous-work-by-kind-test.sh` PW1, PW2, PW4, PW5, PW6; `tests/unit/result-outcome-test.sh` O9; `tests/unit/stage-blocks-dispatch-test.sh` D1; `tests/unit/stage-prompt-contract-test.sh`; `tests/unit/records-previous-work-test.sh` W9, W16; `tests/unit/prompts-name-no-stage-test.sh` SN3; `plugins/agent/build/tests/build-reply-form-test.sh` BR11; `tests/unit/reply-shared-forms-test.sh` DP1; `tests/unit/build-prompt-spec-text-test.sh` B3; `plugins/agent/build/tests/build-told-rules-test.sh` TB3; `plugins/agent/build/tests/build-reply-form-test.sh` BR1; `tests/unit/tests-lens-and-rules-test.sh` R2, R5, R6, R7; `tests/unit/already-done-test.sh` A1; `tests/unit/no-line-numbers-test.sh`; `tests/unit/prompt-contract-every-stage-test.sh`; `tests/unit/engine-blocks-shared-only-test.sh`; `tests/unit/prompt-overrides-load-test.sh`; `tests/unit/records-drawn-once-test.sh` DO1–DO3, DO7, DO9, DO10, DO11, DO12, DO13, DO14; `tests/unit/checks-see-source-test.sh` CS9, CS10; `tests/unit/records-marks-test.sh` RM1–RM7; `tests/unit/stage-sees-test.sh` SE1, SE2, SE4
- §3 → `tests/unit/prompt-contract-every-stage-test.sh` DN1; `tests/unit/prompts-name-no-stage-test.sh` DN1, DN3, TB2, TB3, TB4, NS2, NS3, NS4, NS5, ML1; `tests/unit/stage-files-test.sh` SF8, `tests/unit/pr-handoff-test.sh` RQ1, `plugins/tool/pr-delivery/tests/pr-open-test.sh` RQ1; `tests/unit/prompt-contract-every-stage-test.sh` TB1, NS1; `tests/unit/test-author-test.sh` SPEC-10; `tests/unit/design-call-timeout-test.sh` DN2; `tests/unit/design-one-call-test.sh` DN2; `tests/unit/previous-work-by-kind-test.sh` PW9, PW10; `tests/unit/lint-plain-prompts-test.sh`; `tests/unit/prompts-name-no-stage-test.sh` (SN1–SN6: the shared text); `tests/unit/record-reply-test.sh` P4
- §4 → `tests/unit/previous-work-by-kind-test.sh` PW2, PW3, PW8; `tests/unit/record-view-test.sh`; `tests/unit/own-record-lists-test.sh`; `tests/unit/records-previous-work-test.sh` (W17 the cut), W18; `tests/unit/records-drawn-once-test.sh` DO3, DO4, DO6, DO8; `tests/unit/previous-work-by-kind-test.sh` PW4; `tests/unit/check-sees-removed-test.sh` G1; `tests/unit/intake-reads-hydrate-texts-test.sh` I3; `tests/unit/intake-process-notes-test.sh` P5; `tests/unit/stage-sees-test.sh` SE5; `tests/unit/stage-router-test.sh` SR4, SR6, SR9; `tests/unit/records-previous-work-test.sh` W10
- §5 → `tests/unit/record-reply-test.sh`; `tests/unit/checks-accepted-if-test.sh` A1; `tests/unit/design-check-instead-test.sh` I3; `plugins/agent/build/tests/build-reply-form-test.sh` BR8; `tests/unit/checks-accepted-if-test.sh` A8; `tests/unit/record-forms-test.sh` RF6, RF7, RF8; `tests/unit/record-reply-take-test.sh` P9, P16, P17; `tests/unit/owed-status-test.sh` OS6, OS14, OS15; `tests/unit/stage-prompt-reask-test.sh`; `tests/unit/record-reply-fix-named-test.sh` F2
- §6 → `tests/unit/quote-left-out-test.sh`; `tests/unit/judge-quotes-test.sh`; `tests/unit/quote-closest-line-test.sh`
- §7 → `tests/unit/judge-tools-test.sh`; `tests/unit/judge-base-code-test.sh` B1–B6; `tests/unit/judge-events-test.sh`; `tests/unit/fresh-judge-prompt-test.sh`
- §8 → `tests/unit/notes-earlier-version-test.sh`; `tests/unit/cut-off-hand-off-test.sh` H2, H3; `tests/integration/cut-off-steps-test.sh`
