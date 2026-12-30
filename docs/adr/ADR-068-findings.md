# ADR-068 — Findings: the one way a stage says something is wrong

**Status:** Live
**Design:** Engine → Findings

A finding is a record of a problem. The engine defines the finding kind (`config/records/finding.json`): its states, moves, answer words and the fields any finding may carry. Each stage that raises findings declares its own types in its stage file. A type is a variety of the finding kind, never a kind of its own. The engine never decides who owns a finding by judging it; one router decides by the kinds the finding names.

## Decision

### §1 — Types

- The kind file marks two type names as **reported** (`reported: [question, note]`). Whichever stage declares them, a finding of either type waits on no one, keeps no loop going and fails no run; it is reported to a person.
  - **question** — the issue's words can be read two ways; it carries the reading the stage assumed.
  - **note** — a problem not held against this change; its `reason` says why (`already there before this change`, `below the bar`, `no bar set`).
- Every other type is a stage's own, declared with its fields. A lens's **suspicion** is a problem not yet proven (`proven` false, `confirm_by` saying how to settle it), routed like any finding.
- Why something is wrong is never a type: it is the finding's `check`.

### §2 — Fields

`about` (the one record the problem is in, never empty), `fix` (the kind that must change; several as words when no one can tell which), `check`, `accepted_if` (what would be accepted), `quote` (where the evidence is, by a labelled place: ADR-077 §9), `files`, `log`, `failure`, `trigger`, `severity`, `introduced`, `category`, `confirm_by`, `proven`, `reason`, `issue`, `outcome` (what the problem threatens, stated so that every case of it is covered), `same_as` (an earlier finding of the raiser's of the same kind, whose fix covered its case, not the outcome), and three the engine sets, never a model: `unchecked`, `judged`, `answered`. Which a type carries, and which it requires, is in the raising stage's declaration. A lens's finding, suspicion and note each name their `outcome`: its reader refuses a new one with none, in the words its prompt shows, and a `same_as` that names no finding of its own. The stage a finding waits on is shown its outcome; one with `same_as` is shown the earlier finding too, in full, told that fix covered the case, not the outcome.

### §3 — States

**open** (raised, not settled), **confirmed** (its raiser's check judged it and it stands), **overturned** (its raiser's check judged it wrong), **closed** (its raiser found it gone). A closed or overturned finding never comes back: a problem that comes back is a new finding with a new id. A question is judged by its raiser's check on every run: confirmed while the issue still leaves it open, closed when the issue's words now answer it (the check quotes them) or it is no longer needed.

### §4 — Answers

A stage a finding waits on answers it in its own file, saying why: **fixed** (it made the change), **wrong** (the finding is mistaken, quoting its evidence) or **not-mine** (naming under `fix` the kind that must change instead; this re-points the finding). A not-mine may name several kinds, as words. A stage that cannot tell which kind must change, raising a finding or answering one, names each it could be, as a list (spaces, commas, "or" or "and" between), and says so in its words. A not-mine that names no other kind is no answer. A finding belongs to the stage that makes the kind it names: whether a change is needed is that kind's own standard, never written into another stage's rule, and a test that asks for more than it was given is a change to the test. Another stage's "fixed" is only a claim: the raiser's check decides. A finding raised by one of the stage's own checks is answered by its id, **fixed** or **wrong** (a question: confirmed or closed, §3), with no `fix`: the answer goes to that check, which is shown it and decides. The stage may also close it once it no longer finds it; a check that still finds the problem raises it anew. Every check's findings act alike; every stage's answer form says so, and shows not-mine and its `fix` only for another stage's finding. The kinds `fix` may name are the run's: each kind a stage of the run creates, but `finding`; when its stages create no kind but `finding`, every kind that has rules. Every prompt that offers `fix` shows them in one line, and the reader refuses any other word. The description of each kind on that list says what its records hold, and names no stage.

### §5 — Where a finding goes

One router decides who is shown a finding, who may answer it and who owes an answer:

1. For each kind in `fix`: the creator of the record it is about, when that record is of the kind; else every stage that creates the kind.
2. With no stage in the run creating any of those kinds: the creator of the record it is about.
3. With none: a person, named on the status comment. Never dropped. A finding that every stage it reaches turns away, each re-pointing it to a kind another stage makes, waits on no stage: it is a person's.

A finding waits on the stages it is meant for until one answers it since its raiser last moved it; it then waits on its raiser. A stage is never shown a finding about a kind it does not make, unless it raised it.

### §6 — Rules

1. Any stage may raise a finding about any record it sees. Its reader judges a new finding by what it says, never by assuming the one type it expects, and a refusal names the real problem.
2. Only its raiser confirms, overturns or closes it, by a check, after seeing every answer. Never a maker, never another stage. A finding about a record that was removed is judged the same way: its raiser's check is shown that record, marked removed, with the finding and every answer, and closes the finding or raises it again when removing the record left the problem in place. The record may be another stage's: a step or SPEC design removed. A reply that says nothing of a record its check is asked to judge closes no finding about it. Intake's repository check and issue-acceptance close their findings about a requirement intake no longer lists in their own step after each take: the requirement is not shown, and the finding does not come back.
3. One claim, one finding: two findings of one stage are the same when they have the same type (a note counts as the finding it was), the same `check`, the same `about`, the same kinds in `fix` and the same quote (that of its latest words, ADR-077 §9), spaces aside. The library keeps the open one instead of adding a second.
4. Evidence is required. An unchecked finding (its quote was not found, or its reply was doubtful) goes to no other stage until its raiser's check judges it, by the rules every check holds: confirmed only with a quote that is found, else it is overturned; overturned or closed only with one. Every stage that raises findings has that check: a lens's, and the check calls of design, intake, build, test-author and issue-acceptance; a check call that has no test or step to judge still runs for an unchecked finding, and runs for nothing else when there is none. Until it is judged, the finding keeps its raiser from passing. A lens's check judges its questions kept unchecked as it judges its findings. A check call whose take does not land ends its stage by one mapping, the same in every stage that has one (a lens, design, intake, build, test-author, issue-acceptance): a failed model call is the router's disposition (a signal: interrupted), a reply that cannot be used, even asked again, is unusable, a records write that failed is broken, and a `stage.call_failed` event says so.
5. A finding holds back only the record it is about.
6. A finding only a person can fix stops the run. A stage file that says `stops_run: true` (hydrate's, intake's) is shown a finding about its records first; still open after its turn, the engine ends the run `person_needed:<stage>`. A person answers by editing the issue. Only the engine stops a run. An open finding only the issue's author can settle, a question or any other finding whose `fix` names a kind such a stage makes, from any stage, is flagged on the run's status comment "needs you: edit the issue" (a question by its fix or by the issue's own record it is about; any other finding by its fix alone), and the run carries on with the reading it took, unless it stops the run as above.
7. A stage's next try is shown its open findings and every answer to them.

## Why

Every problem in one shape, routed by the kind that must change, lets any stage raise one and the right stage fix it, without the engine judging who is to blame.

## Enforced by

- §1 → `tests/unit/unclear-questions-shown-test.sh`; `tests/unit/lens-fail-rule-test.sh`; `plugins/agent/review-lens/tests/review-lens-records-test.sh`
- §2 → `tests/unit/record-declared-types-test.sh`; `tests/unit/record-entries-test.sh`; `plugins/agent/review-lens/tests/review-lens-records-test.sh` LR19, LR20, LR21; `tests/unit/record-rules-test.sh` RL1
- §3 → `tests/unit/record-file-test.sh` F4; `tests/unit/design-unclear-judged-test.sh`
- §4 → `tests/unit/finding-answers-test.sh`; `tests/unit/not-mine-handoff-test.sh`; `tests/unit/check-answer-words-test.sh`; `tests/unit/intake-told-rules-test.sh` TR4; `tests/unit/own-finding-close-test.sh` OF3; `tests/unit/previous-work-by-kind-test.sh` PW7; `plugins/agent/intake/tests/intake-repo-check-answers-test.sh` RA1, RA2, RA3, RA5; `tests/unit/run-kinds-on-fix-test.sh` RK1, RK2, RK3, NK1, NK2, NK3; `tests/unit/own-by-kind-test.sh` OK1; `tests/unit/design-judged-rules-test.sh` OK2; `tests/unit/trace-rule-test.sh` OK3; `tests/unit/lint-record-readers-test.sh` NK4; `plugins/agent/review-lens/tests/review-lens-records-test.sh` NK5; `tests/unit/prompt-reader-forms-test.sh` PF6; `tests/unit/intake-records-test.sh` IR12
- §5 → `tests/unit/finding-routing-test.sh`; `tests/unit/finding-goes-to-fixer-test.sh`; `tests/unit/stage-router-test.sh`
- §6 → `tests/unit/check-sees-removed-test.sh`; `plugins/agent/build/tests/build-step-removed-test.sh`; `plugins/agent/test-author/tests/test-author-check-removed-test.sh`; `plugins/agent/intake/tests/intake-repo-check-test.sh` IC19; `tests/unit/issue-acceptance-records-test.sh` IAR20; `tests/unit/record-same-claim-test.sh`; `tests/unit/test-author-told-rules-test.sh` AR2 (two checks, two claims); `tests/unit/quote-left-out-test.sh`; `tests/unit/judge-quotes-test.sh`; `tests/integration/intake-stops-run-test.sh`; `tests/unit/record-quote-words-test.sh` QW1; `tests/unit/lens-unclear-test.sh` LU10; `tests/unit/issue-acceptance-records-test.sh` IAR25; `tests/unit/design-records-test.sh` DR5; `plugins/agent/intake/tests/intake-repo-check-test.sh` IC29; `tests/unit/intake-records-test.sh` IR13; `plugins/agent/review-lens/tests/review-lens-unchecked-test.sh` U11; `plugins/agent/test-author/tests/test-author-reply-form-test.sh` TR5, TR20; `plugins/agent/build/tests/build-step-stands-test.sh` SU1; `tests/unit/issue-acceptance-records-test.sh` IAR21, IAR22, IAR23, IAR24; `plugins/agent/intake/tests/intake-repo-check-test.sh` IC13; `tests/unit/test-author-already-done-test.sh` D6; `plugins/agent/build/tests/build-step-answers-test.sh` BS11; `tests/unit/design-coverage-test.sh` DC1; `tests/unit/test-author-correspondence-test.sh` SPEC-8; `tests/unit/intake-records-test.sh` IR14; `tests/unit/status-row-findings-test.sh` W26, W27; `tests/unit/intake-reply-form-test.sh` IR17; `plugins/agent/test-author/tests/test-author-reply-form-test.sh` TR21
