# ADR-071 — Each output names its topic; each stage takes only the topics it needs

**Status:** Accepted (2026-10-27); amended 2026-12-16 (#2681, §1 §2 §3 §5: the findings topics go; a stage is shown its own outputs); amended 2026-12-10 (#2679 follow-up, §1: no stage has a hand-off output); amended 2026-12-09 (#2679, issue-acceptance's and the lenses' findings are records; the not-mine topic outputs go); amended 2026-11-20 (#2574, §2: a finding is shown by its id, not labelled by its output); amended 2026-11-20 (#2569, §1 §3: one set of topics, named by what must change — design-findings, test-findings, code-findings; a lens finding's fix: word is its topic); amended 2026-11-18 (#2565, §1: build answers every design step, and a step it did not do sends it round again); amended 2026-11-16 (#2556, §1 §2: one output, one kind of finding; finding_topics: and a finding's own topic are gone); amended 2026-11-14 (§1 §2: design's steps are the code work; which tests, in which files and how is test-author's, and it is shown the issue; retires #2458's step topics); amended 2026-11-11 (#2523, §1: an unasked part of the change in a test file is code-findings, which test-author takes); amended 2026-11-09 (#2508, §1: issue-acceptance's finding that no requirement asks for a part of the change is a change-findings; "the design's test files" are the test-folder files holding its tags; a work step on a file in the test folders is `tests`; build's "the test must change" answer goes to test-author); amended 2026-11-08 (#2503, §1 §3: one topic, one kind of item — change-findings and test-findings); amended 2026-11-08 (#2491, §1 §3: a lens finding goes by what fixes it, and reaches a stage once; test-author's check findings are requirement-findings); amended 2026-11-06 (#2480, §2: a map group's outputs are read member by member); amended 2026-10-28 (§3: test-author takes requirement-findings); amended 2026-10-30 (#2428, §1 §2: each stage states its contract; every finding a stage takes reaches it); amended 2026-10-31 (#2441, §1: build writes its answers that a test is wrong to its own code-findings output); amended 2026-11-02 (#2452, §1 §2: each finding can carry its own topic); amended 2026-11-02 (#2454, §1 §2: every stage result declares where its findings may go; the test stage labels by whose test it is); amended 2026-12-04 (#2677: the test stage's findings are its records, shown by the kinds a stage sees, not by topic); amended 2026-12-12 (audit C3, ADR-077: issue-check no longer stops the run `misconfigured`; it ends `fail` and the engine stops the run).
**Issue:** #1944 (run 40393999128)
**Amends:** ADR-067 §8 (Previous work), ADR-068 §6 and §8 (every stage's latest output goes to every later stage)
**Related:** ADR-055 (inter-stage data contract), ADR-060 (stages return structure), ADR-066 (every ADR statement has a test)

## Context

Every stage was handed the latest output of every stage that had run (ADR-068 §8), and told to answer every finding it received (ADR-068 §6). On #1944 run 40393999128, design's second round was handed the test stage's failing files, the path of every test log, and issue-acceptance's findings, most of them bugs in the code. Its prompt said to leave those alone. To decide which findings were its own, it investigated every one: it read `test-output.log`, ran `git diff` on `runner.sh` and grepped the tests, and both 20-minute calls ran out of time with the design unchanged. Its earlier design had already turned into a bug list with `file:line` fixes, because the same material had reached it the round before.

The prompt was not enough. A stage should not be handed what its job does not use.

## Decision

1. **Every output a later stage may need names its topic.** In the stage's manifest, the output has `topic:`, one of five (an output no stage takes — monitor's report, deploy's and the pull request's results, hydrate's and persist's — names none, and reaches no stage that declares `takes:`, §2):
   - `ask` — what is to be built: the issue, the requirements, the plan, the design;
   - `tests` — the tests written for the change, and what each covers;
   - `change` — the code the change made, and its summary;
   - `requirement-findings` — what checks found against the requirements and the design: issue-acceptance, design's own checks, the acceptance check on each requirement's test;
   - `code-findings` — what checks found in the code and the tests: the test suite, the test checker, the review lenses.
   *Amended 2026-11-08 (#2503):* and two that only findings carry, so that no topic holds two kinds of item:
   - `change-findings` — what only the code can fix: a lens's finding the code must fix, a failing file that is not one of the design's tests;
   - `test-findings` — what test-author's own check found wrong in a test against its requirement.
   *Superseded 2026-11-20 (#2569): the findings topics are `design-findings`, `test-findings` and `code-findings`, named by what must change; `requirement-findings` and `change-findings` are gone, and how the tests ran is `tests` (see the amendment below).*
   A finding takes the topic of the output it is in, and lives in one output: a stage does not copy one output's findings into another. ~~*Amended 2026-11-02 (#2452):* a finding may name its own topic, and then goes by it; one that names none goes by its output's.~~ *Superseded 2026-11-16 (#2556): a finding goes by its output's topic only; a stage with findings for several topics writes one output per topic.* The words are checked at load: a manifest naming any other topic is refused, naming the word.

   *Amended 2026-10-30 (#2428):* every output that names a topic also has a one-line `description:` saying what it holds, including the kinds of findings it can carry. The description sits on the output entry in the producing stage's manifest; two stages may produce the same type, and each describes its own output. A template author reads these, with each take's `for:` (§2), to see whether a finding reaches a stage that can act on it; the engine does not judge them. `validate_manifest` refuses an output with a topic and no description.
   *Amended 2026-10-30 (#2433):* a review lens declares one output per topic it writes findings to: `lens-<id>-code-result.json` (`code-findings`: what the code or a test must fix) and `lens-<id>-design-result.json` (`requirement-findings`: what the design must fix, or that the issue itself is wrong). A lens names what would fix a finding, never a stage; the topic carries it to the stages that take it.
2. **Every stage that calls a model names the topics it takes,** each with what it looks for there:
   ```yaml
   takes:
     - topic: ask
       for: the issue, its requirements and the plan, to design against
   ```
   The engine reads only `topic`; `for:` is the stage's contract for whoever writes the template. `validate_manifest` refuses a take with no `for:` and the old one-line form. Previous work holds only the outputs of those topics — their paths, summaries, findings and errors. *Amended 2026-10-30 (#2428):* the findings of **every** output of a taken topic are shown, not only the stage's primary output's. Findings in the primary output are labelled `<stage> finding <n>`; findings in another output by that output's file name without `-result.json` (the name `open_items_json` gives them), e.g. `acceptance-gate finding 1 (opened by test)`. In #1951's run the acceptance check's finding sat in test's `acceptance-gate-result.json` (`requirement-findings`) and was never read, because only test's primary output (`code-findings`) was; design never saw it. The line naming the files the work has changed is a `change`. A stage's own notes always come back to it. An output with no topic reaches no stage that declares `takes:`; a stage with no `takes:` is shown everything, as before.
3. **What each shipped stage takes:**

   | Stage | Takes |
   |---|---|
   | plan | ask |
   | design | ask, requirement-findings |
   | test-author | ask, tests, requirement-findings, code-findings — never `change`: it does not see the code it is testing |
   | build | ask, tests, change, requirement-findings, code-findings |
   | issue-acceptance | ask, change, code-findings |
   | review lenses, monitor | ask, change |

   *Superseded 2026-11-20 (#2569): design takes ask, design-findings; test-author ask, tests, test-findings; build ask, tests, change, code-findings; issue-acceptance ask, change, tests.*

   *Amended 2026-10-28:* test-author takes `requirement-findings`. Without it, a finding that a test misses a requirement (#1944: "R-4's test builds no `persist` stage") reached build, which may not edit the acceptance tests, and design, which does not run inside the build-and-test loop — so no stage in that loop could answer it, and every round repeated it.

4. **`takes:` is what a stage looks for, not what it needs.** A topic with nothing in it is left out of the prompt. A stage that cannot work without something checks for it itself and says so (test-author refuses to run without the design's requirements).
5. **A stage answers only the findings it is given** (amends ADR-068 §6). Since it is given only the topics it takes, the findings it answers are those.

## Consequences

- Design no longer sees the test suite's output or the code; it sees whether each requirement was met, and its own checks. A design problem that build hits but that never shows as an unmet requirement does not reach design; build goes round until its rounds run out, as before (ADR-068 §8).
- The engine still keeps nothing but stage outputs and judges nothing a stage wrote: it filters by a word the producing stage's manifest declares.
- A new stage declares its outputs' topics and what it takes; a new topic is a change to this ADR.

## Implementation Notes

- `core/plugin-registry/manifest-validation.sh`: `ZBUILD_STAGE_TOPICS`; `validate_manifest` refuses an unknown `topic:` or `takes:` word, a take with no `for:`, the one-line `takes:` form, and an output with a topic and no `description:`.
- `plugins/tool/test/lib/own-checks.sh`: the shape check's and the acceptance check's findings stay in their own results; test's result names a failed check in its reason.
- `scripts/lib/stage-previous-work.sh`: `_sp_manifest_roles_v` reads each output's topic; `_sp_takes_v` reads the stage's `takes:`; `_stage_block_previous_work` (given the stage's manifest by `stage_blocks_write_v`) shows only what the stage takes.

## Amendment 2026-10-31 (#2441) — §1: build's "test is wrong" answers are code-findings

Build's outputs were all `change`, which test-author does not take (it stays blind to the implementation,
#2022), so an answer from build about a test could not reach the stage that owns it. Build now declares
one more output, `build-tests-result.json` (`build_tests`, topic `code-findings`: what the code or a test
must fix), holding only build's answers that a test is wrong, each naming the test file and why, written
on every try. It follows the review lenses' `lens-<id>-code-result.json`. Test-author takes
`code-findings`, so it is shown them as `build-tests finding <n>`; build's diff and summary stay on `change`.

## Amendment 2026-11-02 (#2452) — §1 §2: each finding can carry its own topic

*Superseded 2026-11-16 by #2556 (below): a finding names no topic of its own.*

On #1805 run 41378014898, issue-acceptance found six unmet requirements, five of them code the change
had not done yet. All six sat in its one result, whose topic is `requirement-findings`, and the same
lines were in its summary, so design got all of them. Design spent its whole 20-minute call debugging
the code (155 turns, nothing saved), and the run ended. Only one finding was design's to fix.

- **§1: a finding may name its own topic,** one of the five words. A finding that names none, or names
  any other word, takes its output's topic, as before. Every stage can tag a finding (amended 2026-12-15, D-3: findings are records, ADR-077, and
  `stage_findings_json` and `stage_findings_lines` are retired with `data.findings`; what follows is history): the shared
  `stage_findings_json` reads a line `<topic><TAB><text>` as a finding with that topic, and
  `stage_findings_lines` reads a result's findings back the same way, so a stage that folds findings
  keeps their topics. This replaces "a finding takes the topic of the output it is in". The lenses' one
  output per topic (amendment 2026-10-30) still works.
- **§2: Previous work shows a finding to a stage that takes the finding's topic,** whichever output holds
  it, labelled as before. Paths, summaries and error logs still go by their output's topic. A finding
  with no topic in an output with no topic reaches no stage that declares `takes:`, as before (§2). A stage that
  sends its findings to more than one topic does not repeat them in its summary, because the summary goes
  to every stage that takes the summary's topic.
- **Who tags what.**
  - issue-acceptance's judge starts each `UNMET:` line with `[fix-code]` (the change does not do it yet:
    `code-findings`) or `[fix-design]` (the requirements miss it or get it wrong, or the issue is wrong:
    `requirement-findings`). Its summary counts the unmet requirements and does not list them.
  - The acceptance check tags as `code-findings` its findings about the code or a test: a test that does
    not pass on the new code, a changed file no test checks, a test that never reached its assertion, a
    test file that died on a signal, a test file too slow to check. Its findings about the requirements
    keep the result's topic.

## Amendment 2026-11-02 (#2454) — §1 §2: every stage result declares where its findings may go

*Superseded 2026-11-16 by #2556 (below): `finding_topics:` is refused; an output holds one kind of finding.*

#2452 let a finding name its own topic, but only issue-acceptance and the acceptance check used it, and nothing made a stage decide. On #1805 run 41452299475 the test stage sent all 12 failing test files and 9 shape-check findings to test-author, 7 of the files tests it did not write; it spent its call sorting 27 problems, 5 of them its own.

- **§1: every stage result declares `finding_topics:`.** An output that is a stage result (`primary: true`, or a path ending `-result.json`) names the topics its findings may name for themselves, or `none`. `validate_manifest` refuses a stage result without it, or with a word outside the five, so a new stage, or a new kind of finding, cannot slip through undecided. The shipped declarations: issue-acceptance `code-findings requirement-findings`; the acceptance check `code-findings`; test's result and the shape check `change`; every other stage result `none`.
- **§2: Previous work honours a finding's own topic only when its output lists it;** otherwise the finding goes by its output's topic.
- **The test stage labels by whose test it is.** A failing test file, or a file the shape check says this change must update, that is one of the design's test files keeps the output's topic (`code-findings`: test-author and build). Any other file is labelled `change`, which build takes and test-author and design do not.
- **Each test file is listed once.** `acceptance_list_testfiles` used to print a file once per requirement that named it, and every reader repeated it (test-author's "Already written" list named one file six times).

## Amendment 2026-11-02 (#2458) — §1 §2: design's work steps carry a topic (retired 2026-11-14: design writes no test step)

On #1805 run 41489923219 design's step "add `export _ZBUILD_RESUME_ACTIVE=true` to `resume-loop-state-test.sh`" — one of the design's own test files — was given to build, which may not edit those files, and never to test-author. Build found the code fix, saw it turn that test red, and spent five tries without an edit.

- **Each step in `design-steps.json` carries a topic, from its files.** A step whose files are the design's own test files (its TESTFILES) is `tests`: only the stage that writes the tests may change them. A step on code, or on a test file outside that list (a golden, an older test this change must update), is `change`. A step that touches both is split into one of each, with the same words. The same rule the test stage labels its findings by (#2454).
- **Each stage is shown its own steps.** Build's work plan holds only the `change` steps; test-author's prompt lists the `tests` steps as part of its job. A step written before steps carried a topic counts as `change` (`work_steps_of_topic`).

## Amendment 2026-11-06 (#2480) — §2: a map group's outputs are read member by member

On #1805 run 42229975998 the six review lenses failed in both rounds, and build's Previous work held none of their findings — only the security lens's summary. A map group writes each output once a member (`lens-<id>-code-result.json`), so the output reaches the input index as an array of files. Previous work listed the array's paths but read none of them for findings, and read the summary and result of the first member only; `_summaries_collect` kept the first summary path. Round 1's critical finding never reached build or test-author.

- **Every file of an output is read as a single file is** (`_stage_block_previous_work`, `_sp_output_paths_v`): each member's findings, by the topic its output names (§2, unchanged), labelled by its file — the name `open_items_json` gives it (`lens-correctness-code finding 1`); each member's summary; each member's result for its findings. Nothing is special to the lenses: any map group's outputs are read so.
- **A map group counts as having a summary when any member wrote one** (`_summaries_collect`), not only the first.

## Amendment 2026-11-07 — §5: a finding that does not block still reaches the stages that take its topic

A review lens sent on only the findings at its fail rule's severity. On #1805 run 42374066107 the performance
lens graded "an extra state write each round" low and passed, so no stage was given it; the next round graded the
same finding medium and failed.

- A stage sends on every finding the change introduced, whatever its grade, each with `blocking`: `true` when it is
  at the stage's fail rule, `false` when not. Only a blocking finding fails the stage, or the output it is in.
- Previous work shows one that does not block as `(opened by <stage>, does not block)`. A stage that takes its topic
  answers it like any other (ADR-068 §6).

## Amendment 2026-11-08 (#2491) — §1 §3: a finding reaches the stages that can fix it, once

On #1805 run 42439063480 every lens finding about code reached test-author, which can change no code: a lens put the findings the code must fix and those a test must fix into one output under `code-findings`, which test-author and build both take. Test-author answered the same 11 findings "not mine", then "wrong", then "done" across its three tries. Each also reached it a second time, inside the lens's summary, which lists every finding under the same topic. And test-author's own check found a test could not meet DSCMBR-1's Given, which only design can rewrite; but the check's findings were `code-findings`, and design takes `ask` and `requirement-findings`.

- *(Superseded by #2556: one output per topic, not `finding_topics:`.)* **A lens finding goes by what fixes it.** The lens's code output lists `change` in `finding_topics`; a finding the code must fix (`fix: code`) names `change`, which build takes and test-author never does. One a test must fix keeps the output's `code-findings`. The lens decides nothing new: it already says what fixes each finding.
- **A lens finding reaches a stage once.** The lens's verdict file, summary and replies name no topic, so they reach no stage that declares `takes:` (§2). Their findings already reach the stages, numbered, from the code and design outputs. The run-status comment reads the summaries by path, as before.
- **Test-author's result is `requirement-findings`** (§1's list: what checks found against the requirements and the design). Its check's findings say a test does not do what its SPEC says; design is shown them, so a Given no test can meet reaches the one stage that can rewrite it. Build still takes them.
- **§3's table is unchanged:** each stage takes what it took; what changes is the topic the findings carry.

## Amendment 2026-11-08 (#2503) — §1 §3: one topic, one kind of item

On #1805 run 42523805245 two topics each carried two kinds of item, so findings reached stages that could not fix them:
- **`change`** was both the diff and the findings the code must fix (#2491 tagged a lens's `fix: code` findings, and the test stage's failing files outside the design's tests, `change`). Issue-acceptance takes `change` for the diff. It was shown all 12 lens findings and told to answer each; in round 1 it answered 16 of them "done", quoting build's fixes, and in round 2 its reasoning spent its time checking them in the code ("to verify the correctness findings") until both calls ran out of time.
- **`requirement-findings`** was both what the code does not meet (issue-acceptance's `[fix-code]` lines, build's to fix) and what test-author's check found wrong in a test (#2491). Build takes `requirement-findings`, so it was shown "DSFRSH-2's test never asserts no stage.skip", a test only test-author may edit.

- **§1: two more topics, carried only by findings.** `change-findings`: what only the code can fix. `test-findings`: what test-author's own check found wrong in a test. `change` is the code the change made, and names no finding.
- *(Superseded by #2556: one output per topic, not `finding_topics:`.)* **The findings that named `change` name `change-findings`:** a lens's `fix: code` finding (its code output's `finding_topics: change-findings`), and the test stage's failing file that is not one of the design's tests (test's result and the shape check, `finding_topics: change-findings`).
- **Test-author's result is `test-findings`,** not `requirement-findings` (amends #2491's bullet).
- **§3, amended:**

  | Stage | Takes |
  |---|---|
  | design | ask, requirement-findings, test-findings |
  | test-author | ask, tests, requirement-findings, code-findings, test-findings |
  | build | ask, tests, change, requirement-findings, code-findings, change-findings |
  | issue-acceptance, review lenses, monitor | unchanged: none of them takes either new topic |

  *Superseded 2026-11-20 (#2569): see that amendment's table.*

## Amendment 2026-11-09 (#2508) — §1: issue-acceptance's unasked parts are change-findings

- *(Superseded by #2556: one output per topic, not `finding_topics:`.)* **issue-acceptance's result declares `finding_topics: code-findings requirement-findings change-findings`.** Its
  finding that no requirement asks for a part of the change (ADR-072 §3 amendment, #2508) names `change-findings`:
  only the code can fix it, and build takes it.
- **"The design's test files" are found by tag.** Design names none (ADR-069 §11). Where #2454 labels a failing test
  file by whose it is, a file is the change's acceptance test when it is in the test folders and holds one of the
  design's SPEC tags; it keeps the output's topic. Any other failing file is `change-findings`.
- **A work step on a file in the test folders is `tests`** (amends #2458). The test folders are test-author's (ADR-030
  §8): a step on a golden or an older test this change must update is test-author's too, not build's. A step that
  touches both is still split.
- **Build's "the test must change" is a test finding** (amends #2441). Build's answer `not mine — the test must change:
  <test file>: <why>`, for a test that pins what the change alters, is written to `build-tests-result.json` like its
  "the test is wrong" answer, so test-author is given it.

## Amendment 2026-11-11 (#2523) — §1: an unasked part in a test file is the tests' to fix

On #1805 run 43093018140 issue-acceptance found that five test files had been changed and that no requirement asked
for it. Each finding was `change-findings`, so only build was shown them, and build may not change a test (ADR-030
§8): it answered "not mine" to each. Test-author, which can undo them, saw only the summary's count.

- **An unasked part goes by the file its quote names** (amends #2508's first bullet). A file in the test folders
  (ADR-069 §10) is `code-findings`: what checks found in the tests, which test-author takes (build takes it too).
  Any other file is `change-findings`, as before. A lens's finding a test must fix already goes the same way.

## Amendment 2026-11-14 — §1 §2: design's steps are the code work; the tests are test-author's

On #1769 run 43517034037 design's steps named the folder the tests went in (`plugins/agent/build/tests/`),
test-author put them there, and the scope lens, seeing that design had chosen the place, sent "the tests
are in a file the issue did not name" to design. Design changed its step; test-author, shown its tests as
already written and given no finding of its own, answered "not mine". The tests never moved, and the run
ran out of rounds. Two design tries had also been spent rewording what its test steps said.

- **Design decides the change and what must be true; test-author decides the tests.** Design's steps are
  code work: a step names no file or folder in the test folders (ADR-069 §10). Design's check refuses one
  (`STEP_IS_TEST`, naming it), so the next try drops it. Its SPECs (ADR-069, ADR-073) still say what each
  test must prove. Which cases, in which files and how they are written is test-author's.
- **The steps carry no topic** (retires #2458's and #2508's step bullets). With no test step there is
  nothing to split: `design-steps.json` holds `{id, description, areas}`, build is shown every step, and
  test-author is shown none (`work_steps_of_topic` is gone).
- **Test-author is shown the issue.** Where the issue names the files a requirement's tests go in, the
  tests go there; otherwise beside the tests of the same code.
- **A lens says `test` for where a test lives,** never `design`: a test is added, changed or moved by the
  stage that writes the tests (the lens charter's FIX list).

## Amendment 2026-11-16 (#2556) — §1 §2: one output, one kind of finding

On #1764 run 43772987273 issue-acceptance wrote one result holding requirement-findings, code-findings and change-findings, the file itself tagged requirement-findings. Each finding was routed by its own topic (#2452), but a file's path and summary still went by the file's (#2452: "Paths, summaries and error logs still go by their output's topic"). Design takes requirement-findings, so it was shown the file, opened it, took a `[fix-code]` finding meant for build, and added a SPEC its check then refused — a round lost.

- **§1: every finding in an output carries that output's topic.** A finding names no topic of its own, and `finding_topics:` is gone: `validate_manifest` refuses it. This reverses the #2452 and #2454 amendments. "A finding takes the topic of the output it is in, and lives in one output" holds again, without exception.
- **§1: a stage with findings for several topics writes one output per topic** (`stage_findings_route`, `scripts/lib/stage-summary.sh`): `<name>-<word>-result.json`, `<word>` the topic without `-findings`, each finding numbered, with no verdict of its own; a topic with none has no file. Its own result keeps every finding for the reports and names no topic, so it reaches no stage — as the lens's result already did.
  - issue-acceptance: `issue-acceptance-requirement` (`[fix-design]`, an unmarked or unsure line), `-code` (`[fix-code]`, an unasked `[fix-test]` part), `-change` (any other unasked part).
  - test: `test-code` (a failing file that is one of the design's tests, an assertion file changed after its tests were written, a test file far slower than the rest) and `test-change` (any other failing file); the acceptance check: `acceptance-gate-requirement` and `acceptance-gate-code`.
  - a lens: `lens-<id>-code` (a test must fix it), `lens-<id>-change` (only the code can), `lens-<id>-design`.
  - *Superseded 2026-11-20 (#2569): the words are `design`, `test` and `code` — issue-acceptance `-design`, `-test`, `-code`; test `test-code`, `test-test`; the acceptance check `-design`, `-test`, `-code`; a lens `lens-<id>-<fix>`.*
- **§2: Previous work shows a finding when the stage takes its output's topic** — never by a topic the finding names. A judge reads answers to its findings under every one of its outputs' names (`judge_answers_to_v`).

## Amendment 2026-11-18 (#2565) — §1: a stage's handoff output

- **§1: an output marked `handoff: true` holds the findings a try that changed nothing handed on** (ADR-054 §6a, amended 2026-11-18), each with what the stage answered. It is an output of one topic like any other: its topic decides which stages are shown it, and it has no verdict of its own. test-author's is `test-author-requirement-result.json`, topic `requirement-findings`, which design takes. *Superseded 2026-11-20 (#2569): `test-author-design-result.json`, topic `design-findings`.*

## Amendment 2026-11-18 (#2565) — §1: build answers every design step

On #1764 runs 43959139598 and 44090911022 design's step 1 said "amend `plugins/claim-coordinator/github-labels/plugin.sh`: use `zbuild:claimed`". The code an earlier run left already passed every test, so build wrote "Status: COMPLETE — all tests pass" and never did the step. No SPEC covers a *how*, and issue-acceptance judges requirements only, so nothing noticed. The only line build had added to that file sourced `core/claim/claim.sh`, which the step said `plugin.sh` must not do.

- **Build answers each of design's steps, by its number, one line a step:** `step N: done — QUOTE: <file> | <a line this change added>` or `step N: not needed — <why>`. Its prompt asks for them only when design wrote steps.
- **A done is checked twice.** The shell checks that its quote is one whole line this branch added (against the merge base; its ends' spaces and the quote marks around it set aside), in a file in that step's areas — a piece of a line is not enough. A judging call then reads each done line beside its step and says whether the line does what the step says (ADR-072 §3).
- **A step with no answer, a not needed with no reason, or a done that fails either check is a finding naming that step.** Build's try is `unusable` with those findings (ADR-054 §6a), so build goes round again for those steps only; each other step's answer stands. A step answered not needed with its reason is passed on, in build's result (`data.steps`) and summary.

## Amendment 2026-11-20 (#2569) — §1 §3: one set of topics, named by what must change

On #1764 run 44530053809 the topic names mixed two ideas. `requirement-findings` named what a finding is about; `change-findings` was described as "findings only the code can fix"; `code-findings` held mostly what a test must fix, and was taken by test-author. The lenses had their own words (`fix: code / test / design / issue`, ADR-038), and the lens code translated them: `fix: code` went to `change-findings`, `fix: test` to `code-findings`. `test-findings` was test-author's private channel to design.

- **§1: the findings topics are named by what must change,** the same three words a lens's `fix:` already uses:
  - `design-findings` — the design must change: a requirement it misses or gets wrong, its acceptance contract, its WIRING, code no requirement covers;
  - `test-findings` — a test must change: an assertion that does not test what its requirement says, a requirement no assertion is tagged with, a test that passes on the old code or never reaches its assertion, a test file far slower than the rest, a test build says is wrong, a part of a test no requirement asks for;
  - `code-findings` — the code must change: a failing test, a requirement the change does not meet yet, a part of the change outside the tests no requirement asks for.

  `ask`, `tests` and `change` stay: they hold work, not findings. How the tests ran — the suite's output, errors and timings, the acceptance check's detail and errors — is `tests`: it is evidence, not a finding. The words are short and plain, and each says who can act: the design is design's, a test is test-author's, the code is build's. `requirement-findings` and `change-findings` are gone; a manifest naming one is refused at load, naming it.
- **§1: a routed output is named by its topic's word:** `<name>-<word>-result.json` for `<word>-findings` (`stage_findings_route`, unchanged): issue-acceptance `-design`, `-test`, `-code`; test `test-code`, `test-test`; the acceptance check `acceptance-gate-design`, `-test`, `-code`; test-author's handoff `test-author-design-result.json`.
- **§1: a lens finding's `fix:` word is its topic** (ADR-038, amended 2026-11-20): `fix: code` goes to `lens-<id>-code-result.json` (`code-findings`), `fix: test` to `lens-<id>-test-result.json` (`test-findings`), `fix: design` to `lens-<id>-design-result.json` (`design-findings`). The translation table is gone. `fix: issue` at a fail rule's severity still stops the run (`misconfigured`); it is written with the design's.
- **§1: a finding more than one stage can fix goes to each of them** — one output per topic, the same finding in each (`stage_findings_route_each`, in scripts/lib/stage-handoff.sh — both gone, the file with the hand-off on 2026-12-10); the stage's own result holds it once. A finding no stage can fix — a problem in the pipeline — goes to none: it is in the stage's own result, for the report.
- **§1: issue-acceptance's `[fix-<word>]` mark is its topic:** `[fix-code]` → code and test (the code or its tests must change), `[fix-design]` → design, an unasked part in a test file (`[fix-test]`) → test, any other unasked part → code. An UNSURE line may carry the same mark and goes by it. An unmet or unsure line with no mark says nothing of what must change, so it goes to design, test and code.
- **§1: the mechanical checks route by what must change, to every stage that can fix it:**

  | Finding | Topics |
  |---|---|
  | a [code] requirement's test passes on the code from before the change | design (the code may already do it: design marks it [done], with evidence), test |
  | a test does not pass on the new code | code, test |
  | code no requirement covers | design, code |
  | a requirement no assertion is tagged with; no test file carries its tag; a test never ran on the old code, or died on a signal | test |
  | a test never reached its assertion on the new code; a changed file no test checks | test, code |
  | a WIRING file the change does not run through, or does not touch; an acceptance block that cannot be read | design |
  | a test file past its time limit in the acceptance check; a test file far slower than the rest (the suite) | code, test |
  | an assertion file changed after its tests were written; a failing test file (the suite) | code |
  | the acceptance check failed with no findings (its reason only) | design, test, code |
  | the acceptance check could not do a run ("a problem in the pipeline, not in your change") | none — in its result for the report; alone it is advisory and the check passes (ADR-036) |
  | the acceptance check's own code did not load, or it checked nothing | none — the check is `broken` (a load failure `severity: terminal`), which stops the run |
- **§1: a failing test file is the code's to make pass,** whoever's test it is (retires #2454's split by owner): it goes to `test-code-result.json`. A test that is wrong reaches test-author as build's answer (`build-tests-result.json`, now `test-findings`, #2441). A test file far slower than the rest goes to `test-test-result.json`.
- **§1: test-author's check is `test-findings`,** a normal topic: any stage that takes it is shown it. What only design can fix reaches it in test-author's design-findings output (`test-author-design-result.json`): test-author writes it there itself whenever a SPEC no test can prove, or a [code] requirement the old code already meets, ends its round; and its handoff (#2565) adds to the same file, never in place of it, what a try that changed nothing answered wrong or not mine.
- **§3, amended — each stage takes the findings it can fix:**

  | Stage | Takes |
  |---|---|
  | design | ask, design-findings |
  | test-author | ask, tests, test-findings — never `change` |
  | build | ask, tests, change, code-findings |
  | issue-acceptance | ask, change, tests |
  | review lenses, monitor | ask, change (unchanged) |

- **An output under an old name is not read.** Hydrate restores an earlier run's artifacts; one written under a retired file name (`issue-acceptance-requirement-result.json`, `lens-<id>-change-result.json`, `test-change-result.json`, `test-author-requirement-result.json`, …) is declared by no manifest, so it is in no stage's inputs and reaches no stage, and the reports skip it as older than the run. No alias is kept: every producer writes its outputs again in its next try, so an alias would only carry an earlier engine's routing into this one. A restored `*-code-result.json` from before the change is read as `code-findings`, and goes to build, which took that file before too.

## Amendment 2026-11-20 (#2574) — §2: a finding is shown by its id

- **§2: a finding of any output a stage takes is shown by its id** (ADR-068 §5, amended 2026-11-20), the same in the stage's own list and in its topic's output: `TEFND-1 (opened by test)` in place of `acceptance-gate finding 1 (opened by test)`. The output-file labels of the 2026-10-30 amendment (#2428) remain only for a finding written before ids.

## Amendment 2026-11-23 (#2599) — §1: a test file's finding is the tests' to fix

A lens finding about a file in the test folders (`.zbuild/test-paths.txt`, else `config/test-paths.txt`) goes to test-author, even when the lens marked it fix: code or design (fix: issue is left alone). Only test-author may change those files. The globs become regexes in bash, with no process (`zb_test_path_regexes_json_v`), and the lens's routing jq reads them.

## Amendment 2026-12-01 (#2675) — topics and records

ADR-077's records carry a kind and a state, so what a stage is shown can be chosen by kind and state as each stage moves (#2677–#2680). Until then, topics and `takes:` decide as this ADR says. Nothing moves in #2675.

## Amendment 2026-12-04 (#2677) — test's and test-author's findings are records

The test stage's findings (each failing check, and its own checks') and what test-author raises are records in their own records files (ADR-077, amended 2026-12-04); `test_code` (code-findings) and `test_test` (test-findings) are gone. A record finding goes by the kinds and records it names, to the stages of the run that create them (ADR-077, amended 2026-12-06), not by a topic: `takes:` carries only the outputs of stages not yet on records (the lenses, issue-acceptance, issue-check), and #2681 removes it. Their handoff outputs (design-findings) and code outputs (code-findings) hold only what the engine's handoff writes and a "not mine" to a finding of a stage not yet moved to records.

## Amendment 2026-12-09 (#2679) — issue-acceptance's and the lenses' findings are records

Issue-acceptance's and each lens's findings are records naming the kinds that must change (ADR-077, amended 2026-12-09); their topic outputs (`issue_acceptance_code`, `_test`, `_design`; `review_lens_code`, `_test`, `_design`, `_replies`) are gone, and so are the outputs build, design and test-author handed a not mine on through (`build_test`, `build_design`, `design_test`, `design_code`, `test_author_code`) and the router that wrote them. A stage is shown such a finding by the kinds it creates, not by a topic it takes. Topics still carry what is not a record (the change, the tests and how they ran, a stage's result and summary).

## Amendment 2026-12-10 (#2679 follow-up) — §1: no stage has a hand-off output

The `handoff: true` output (2026-11-18) held what a try that changed nothing handed on. Nothing writes it since answers are records (ADR-077), so test-author's `test_author_handoff` and the engine's reading of the mark are removed (ADR-054 §6a); `routed-findings.json@1` leaves the legacy types.

## Amendment 2026-12-16 (#2681) — §1 §2 §3 §5: the topics are ask, tests and change

Findings are records (ADR-077): a finding names in its `fix` the kinds that must change, and reaches the stage that creates each, from the records. No output carries findings any more, so a findings topic routes nothing.

- **§1: three topics** — `ask`, `tests`, `change` (`ZBUILD_STAGE_TOPICS`). `design-findings`, `test-findings` and `code-findings` are gone; `validate_manifest` refuses a manifest that names one, as it refuses any word outside the three. Design's result and summary and test-author's result name no topic.
- **§2: a stage is shown its own outputs, whatever it takes.** The findings topics also carried design's and test-author's own last result back to them; with them gone, Previous work shows a stage every output of its own, as a stage with no `takes:` sees everything. Its own summary's body is the one thing left out: it only repeats the stage's own records and result, which it is shown in full.
- **§3: what each shipped stage takes:** design `ask`; test-author `ask, tests`; build `ask, tests, change`; issue-acceptance `ask, change, tests`; a lens `ask, change`.
- **§5: a stage answers the findings it is shown from the records** — those whose `fix` names a kind it creates, and those raised about its own records (ADR-077 §8), not those of a topic it takes.

## Enforced by

- §1 amendment 2026-12-10 (#2679 follow-up: no stage has a hand-off output) → `tests/unit/stage-takes-topics-test.sh` T7
- §1 amendment 2026-11-23 (#2599: a test file's finding is the tests' to fix) → `tests/unit/not-mine-handoff-test.sh` N1, N2, N13 (globs read as bash reads them), N14

- §2 amendment 2026-11-20 (#2574: a finding shown by its id) → `tests/integration/test-checks-own-run-test.sh` R6; `tests/unit/result-outcome-test.sh` O10 (finding-ids-test.sh I2, I3 gone: findings are records, audit D-2)

- §1 §3 amendment 2026-11-20 (#2569: one set of topics, named by what must change) → `tests/unit/topic-vocabulary-test.sh` V1 (the topics; three since #2681), V2 (every manifest uses them; no output is routed by a findings topic any more, 2026-12-10), V4 (each lens finding reaches only the stage that can fix it), V5 (issue-acceptance by what must change; an unmarked UNMET or UNSURE line to design, test and code; a marked UNSURE by its mark), V6 (the acceptance check to every stage that can fix each finding), V7 (an output under an old name reaches no stage), V8 (a pipeline problem and a load failure reach no stage; a load failure is broken, terminal); (was judge-reply-format-test.sh F6, an UNSURE line's mark read — gone with #2679: issue-acceptance's finding names its kinds, `tests/unit/issue-acceptance-records-test.sh` IAR4); `tests/integration/test-checks-own-run-test.sh` R7 (a check failed with no findings reaches design, test and code); `tests/unit/test-author-already-done-test.sh` D7 (a requirement the old code already meets reaches design's Previous work); `tests/unit/design-check-every-part-test.sh` (design's validator judges each part), `tests/unit/test-author-correspondence-test.sh` SPEC-3, `plugins/agent/test-author/tests/test-author-reply-form-test.sh` TR3, TR6 (test-author's check), `tests/unit/test-author-already-done-test.sh` U1 (an untestable SPEC ends the round) — #2678: in the record form; gwt-judges-test.sh retired; `tests/unit/stage-takes-topics-test.sh` T6 (an old word is refused), T7 (each stage's takes and outputs); `tests/unit/finding-owner-topics-test.sh` O5 (every failing file to test's code output); `tests/unit/test-slow-file-check-test.sh` T7 (a slow test file to test's test and code outputs, once in its result) (no-change-handoff H7, gone with the hand-off, 2026-12-10: test-author has no hand-off output)

- §1 amendment 2026-11-18 (#2565: a stage's handoff output) → (no-change-handoff-test.sh H2, H7, gone with the hand-off, 2026-12-10: no stage has a handoff output — `tests/unit/stage-takes-topics-test.sh` T7)
- §1 amendment 2026-11-18 (#2565: build answers every design step) → `plugins/agent/build/tests/build-step-answers-test.sh` BS1 (#1764's case: a done the judge does not accept is refused, naming the step and why), BS2 (a step with no answer), BS3 (a quote this branch did not add), BS4 (a quote outside the step's areas), BS5 (not needed with its reason passes; with none, refused), BS6 (every step accepted passes), BS9 (no steps: nothing asked), BS12 (a piece of an added line is refused; a whole line in backticks is taken), BS13 (`step 01:` answers step 1), BS14 (an area is never a glob)

- §1 §2 amendment 2026-11-16 (#2556: one output, one kind of finding) → `tests/unit/finding-topics-test.sh` F2–F4 (an output goes by its topic, F1 gone with audit D-2; an untagged output reaches no stage), F5 (`stage_findings_route`), F6 (issue-acceptance's three outputs), F7 (design is not shown build's finding), F8 (the acceptance check's two outputs), F9 (no `finding_topics:`; refused); `tests/unit/finding-owner-topics-test.sh` O5 (test's code and change outputs); `tests/unit/lens-check-test.sh` K17 (the lens's code and change outputs); `tests/unit/stage-takes-topics-test.sh` T7 (each manifest's topics)

- §1 §2 amendment 2026-11-14 (design's steps are code; the tests are test-author's; it is shown the issue) → `tests/unit/design-steps-code-only-test.sh` S1–S6, T5

- §1 amendment 2026-11-11 (#2523: an unasked part in a test file is code-findings) → `tests/unit/issue-acceptance-test.sh` UT1 (#2679: it names the test; was issue-acceptance-unasked U5); `tests/unit/finding-goes-to-fixer-test.sh` F7

- §1 amendment 2026-11-09 (#2508: issue-acceptance's unasked parts are change-findings) → `tests/unit/issue-acceptance-records-test.sh` IAR6 (#2679: an unasked finding naming the change; was issue-acceptance-unasked U2); (a step on a file in the test folders is `tests`; retired 2026-11-14, see that amendment); (build's "the test must change" reaches test-author) → `tests/integration/build-never-touches-tests-test.sh` B6

- §1 §3 amendment 2026-11-08 (#2503: change-findings and test-findings; one topic, one kind of item) → `tests/unit/finding-goes-to-fixer-test.sh` F5 (a finding the code must fix reaches build, not issue-acceptance), F6 (test-author's check finding reaches design and test-author, not build); `tests/unit/stage-takes-topics-test.sh` T7
- §1 §3 amendment 2026-11-08 (#2491: a lens finding by what fixes it, once; test-author's check findings reach design) → `tests/unit/finding-goes-to-fixer-test.sh` F1–F4; `tests/unit/map-findings-reach-stages-test.sh` M4; `tests/unit/stage-takes-topics-test.sh` T7

- §5 amendment 2026-11-07 (a finding that does not block still travels, marked) → `tests/unit/finding-answers-test.sh` C1 (C2 retired, #2679: no output is marked); `plugins/agent/review-lens/tests/review-lens-loop-test.sh` R3

- §2 amendment 2026-11-06 (#2480: a map group's outputs are read member by member) → `tests/unit/map-findings-reach-stages-test.sh` M1–M3, M5, M6 (M4 now says no lens summary is shown, #2491)

- §1 §2 amendment 2026-11-02 (#2458: design's work steps carry a topic; each stage is shown its own) → retired 2026-11-14: design writes no test step (`tests/unit/design-steps-code-only-test.sh` S1, S3–S5)

- §1 §2 amendment 2026-11-02 (#2454: every stage result declares where its findings may go) → retired by #2556 (`finding_topics:` refused); what stays — a failing file goes to whoever owns it — → `tests/unit/finding-owner-topics-test.sh` O1, O5; `tests/integration/test-checks-own-run-test.sh` R8
- §1 §2 amendment 2026-11-02 (#2452: each finding can carry its own topic) → retired by #2556: finding-topics F1 asserted a line names no topic (gone with audit D-2); F6 (issue-acceptance's marks; its summary does not list them) holds
- §1 amendment 2026-10-31 (#2441: build's "test is wrong" answers are code-findings) → `tests/unit/build-test-is-wrong-test.sh` W2–W3; `tests/unit/stage-takes-topics-test.sh` T7
- §1 → `plugins/agent/review-lens/tests/review-lens-loop-test.sh` R3 (a lens's findings in one output per topic, by what fixes them); `tests/unit/stage-takes-topics-test.sh` T6 (an unknown topic or take is refused, naming it), T7 (every output of the shipped stages names its topic); `tests/unit/stage-contract-card-test.sh` C2 (an output with a topic and no description is refused), C5 (every shipped output with a topic has a description); `tests/integration/test-checks-own-run-test.sh` R4 (the acceptance check's finding lives only in its own result), R7 (a check that failed with no findings gets its reason as one finding)
- §2 → `tests/unit/stage-takes-topics-test.sh` T1 (only the topics taken: paths, summaries, findings, errors), T2 (no topic → no stage with `takes:`), T3 (no `takes:` → everything), T4 (the changed-files line is a `change`), T5 (own notes), T8 (the dispatch passes the stage's own manifest); `tests/unit/stage-contract-card-test.sh` C1 (a take is `{ topic, for }`; no `for:`, an unknown topic and the one-line form are refused), C3 (Previous work reads the topics), C4 (every taken output's findings, labelled by their output; an untaken output's never), C5 (every shipped take has a `for:`); `tests/integration/test-checks-own-run-test.sh` R6 (design is shown the acceptance check's finding; build is shown it once)
- §3 → `tests/unit/stage-takes-topics-test.sh` T7 (each shipped stage's `takes:`; every stage that composes a model prompt declares one)
- §4 → `tests/unit/stage-takes-topics-test.sh` T1 (a stage that takes a topic with nothing in it is not shown the stage that wrote only other topics)
- §5 → `tests/unit/stage-takes-topics-test.sh` T1 (the findings of a topic not taken are not in the prompt)
- Amendment 2026-12-04 (#2677: test's findings are records, going to the creators of the kinds they name) → `tests/unit/stage-takes-topics-test.sh` T7 (test declares its records, no findings output by topic); `tests/unit/finding-topics-test.sh` F11 (test-author shown a failing file: it is about the test and the change), F12; `tests/unit/finding-goes-to-fixer-test.sh` F5; `tests/unit/records-previous-work-test.sh` W1; `plugins/tool/test/tests/records-unit-test.sh` R1, R3, R10 (the kinds each names); `tests/unit/topic-vocabulary-test.sh` V6, V8 (the acceptance check's split; a pipeline problem no record); `tests/integration/test-checks-own-run-test.sh` R4, R6, R7
- Amendment 2026-12-04 (#2677: test-author's findings are records) → `tests/unit/stage-takes-topics-test.sh` T7 (its records output and build's, no topic); `plugins/agent/build/tests/build-records-test.sh` BR2; `tests/unit/test-author-records-test.sh` TR1, TR4; `tests/unit/records-previous-work-test.sh` W7, W8; `tests/unit/design-check-every-part-test.sh` (design's validator judges each part), `tests/unit/test-author-correspondence-test.sh` SPEC-3, `plugins/agent/test-author/tests/test-author-reply-form-test.sh` TR3, TR6 (test-author's check), `tests/unit/test-author-already-done-test.sh` U1 (an untestable SPEC ends the round) — #2678: in the record form; gwt-judges-test.sh retired (#2678: test-author-records TR4 and build-records BR2 retired — answers go through each stage's take: test-author-reply-form-test.sh TR1, build-reply-form-test.sh)
- Amendment 2026-12-09 (#2679: their findings are records) → `tests/unit/stage-takes-topics-test.sh` T7 (each stage's outputs: no topic output for findings); `tests/unit/topic-vocabulary-test.sh` V2, V4; `tests/unit/finding-topics-test.sh` F7
- Amendment 2026-12-16 (#2681: the topics are ask, tests and change; a stage sees its own outputs) → `tests/unit/topic-vocabulary-test.sh` V1 (the three topics); `tests/unit/stage-takes-topics-test.sh` T6 (a findings topic or take is refused, naming it), T7 (each shipped stage's takes; design's and test-author's results name no topic); `tests/unit/retry-own-outcome-test.sh` H13 (a stage taking only `ask` is shown its own last outcome); `tests/unit/stage-summaries-test.sh` SPEC-15 (a stage is not shown its own summary; another stage's still is); `tests/unit/old-forms-gone-test.sh` OG5 (no findings topic in the list or in any stage file)
