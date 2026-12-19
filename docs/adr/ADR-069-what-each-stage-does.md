# ADR-069 — What each stage does

**Status:** Live
**Design:** Stages (one page per stage)

The job of each shipped stage: what it makes, what it checks, and what it may change. Every rule here sits on top of the rules every stage follows (ADR-054, ADR-077, ADR-068).

## Decision

### §1 — hydrate

First in every run, with no model call. It puts the issue's earlier outputs back from the issue's state branch (ADR-021 §7), then reads the issue's title and body and keeps each version as an issue-text record (types `body`, or `goal` for a `--goal` run), split into numbered parts; a changed part supersedes the old one. Findings about its records stop the run.

### §2 — intake: one fixed list of requirements per issue

- A model call with no tools writes the list from the issue's text: requirements (each tied to the part of the issue it came from) and limits (what the change must not break). Every later stage works from this list, never the issue again.
- A second call with no tools checks the list against the issue's words: `missing`, `misread`, `not-asked`. A third call reads the repository and checks each requirement against it: `already-true`, `contradicts-adr`, `gone`. It also checks each ADR, and each § of one, that the issue cites against that ADR as it stands: a citation that does not match is a `question` for the person reviewing, quoting the issue's words, with the reading it acts on; it never stops the run. The third call judges each requirement once a run, as well as when its words change, since an ADR may have changed; a question it no longer raises is closed. (Amended 2026-12-19, #2780.) A part of the issue that reads two ways is a `question`, with the reading taken.
- A requirement stays `open` while its words stand, moves to `rejudge` when they change, and is `removed` when the issue no longer asks for it.
- Findings about intake's records stop the run: what is wrong with them is the issue's words, which only a person can change.
- What a change may touch comes from the issue and intake's list alone. A run takes no list of paths on the command line: `pipeline start` has no `--scope`.

### §3 — design: the design as records

- One writing call a try makes the design as design-part records: `decision`, `spec` (a behaviour the change must show), `step` (one piece of work build does, naming the one file it changes and the SPECs it serves), `wiring` (where the new code joins the system, or none), `supersedes` (a check of an existing test the change makes wrong on purpose) and `title`.
- Each SPEC has a status, its `tag`: `code` (needs code; its test must fail on the code before the change and pass after), `no-code` (needs work that changes no behaviour), `doc` (a document change, with no test) or `done` (the code already does it, with `evidence` that exists in the code before the change). A `code` or `done` SPEC is written as Given/When/Then and describes behaviour, never file contents. No line number appears anywhere in the design. Every SPEC traces to a requirement.
- Its script checks (trace, shape, evidence) and a second call (the validator) judge the design against every requirement and every question; each problem is an `own-check` finding.

### §4 — test-author: the tests, before the code

- Writes the acceptance tests from the SPECs, in the target repository's own language, before build writes any code, and never sees the change. Each test file is a `test` record naming the requirements it proves and a digest of its content.
- It owns the repository's test folders (`config/test-paths.txt`, replaced by a repository's `.zbuild/test-paths.txt`). A SPEC's test is found by its tag, `[#<issue>/<id>]`; every test traces to a SPEC or a step's change.
- Its model runs only a failing test file of its own; its script runs the files the call wrote on the code before the change, and its check call judges each against its SPEC.

### §5 — build: the change, step by step

- Carries out each design step and answers each with a `change` record: `done` quoting the line the change added that does it, or saying why it is not needed; `wrong` when the step cannot be done as written; `not-mine` when it is not build's to do. What design must settle is a `handed` finding.
- It never touches the test folders: a test file it changes or creates is put back and reported. It changes only files a design step's areas hold, outside them nothing. A path on the repository's private list, inside `.git/` or outside the repository is put back and never committed.
- A try that changed no tracked file says so; its step check judges each step answer.

### §6 — test: the suite and the acceptance check

- Runs the target repository's test suite on a copy of the change with its own git, then its checks. Each failing test file is a `failing-check` finding; a test already failing before the change does not send the round back.
- The acceptance check: a `code` SPEC's test must fail on the code before the change and pass after; code the branch changes that no `code` SPEC claims fails the check; a `done` or `no-code` SPEC is not run on the old code. Each problem is an `acceptance` finding.
- A test file whose assertions changed after test-author wrote them, or one far slower than the rest, is an `own-check` finding.
- Within a loop, after a red round, it runs first the files that failed and the tests that name a changed file (or the file a changed file is part of, `# Part of: <path>`), with the repository's subset command (`ZBUILD_TEST_CMD_TARGETED`, holding `{files}`); when they pass it runs the full suite, whose result is the one it reports.
- It reads the suite's counts first from what the repository declares (`ZBUILD_TEST_RESULTS_JSON` or `ZBUILD_TEST_COUNT_CMD`), then from the output of common runners; counts it cannot read are an error, never a guess.

### §7 — issue-acceptance: the change against the issue itself

Judges the finished change against every requirement and limit in the issue's own words, not the SPECs: `unmet`, `broken-limit`, `unasked` (a part of the change no requirement asks for), and `question`. A question never stands in for a verdict on a requirement.

### §8 — the review lenses

- Eight lens stages run the review-lens plugin, each with its job in `lenses/<lens>.md`; no lens is special-cased in code. Adding a lens is a text and a stage file.
- The lens call raises `finding`s, `suspicion`s and `question`s about the change, each with a severity, whether the change introduced it, the kind that must change and a quote. A finding is held against the change only when its severity is in the template's `fail_on` and the change introduced it or it says the issue is wrong; otherwise it is a `note` with its reason.
- The check call is shown only the findings, never the lens's reasoning, and confirms, overturns or closes each.

### §9 — pr: delivering the change

No model call. It merges the change when every loop of the run passed and the template's `merge_policy` allows it — `auto` always, `auto_unless_flagged` only when the stages pr requires did not fail, `manual` never — and otherwise opens the pull request. A building run in CI records what it would do, and the deliver template's job carries it out, refusing when the branch on origin is ahead of the commit the run tested. A pull request the stage refused to open is never a pass: the stage fails, and says it did not deliver. Its output says how it delivered (`data.mode`: `merge`; `pr` when it opened a pull request; `pr_fallback` when it opened one instead of merging) and never calls a fallback merged. It writes only the outputs its stage file declares; the merge code's own result is a working file in its scratch.

## Why

Each stage's job written once, on top of the shared rules, so a change to one job is a change to one section.

## Enforced by

- §1 → `tests/unit/hydrate-issue-texts-test.sh`; `tests/unit/hydrate-stage-test.sh`
- §2 → `tests/unit/intake-records-test.sh`; `tests/unit/intake-no-tools-test.sh`; `plugins/agent/intake/tests/intake-repo-check-test.sh`; `plugins/agent/intake/tests/intake-repo-check-cites-test.sh`; `tests/unit/intake-unclear-test.sh`; `tests/integration/intake-stops-run-test.sh`; `tests/integration/cli-platform-scope-flags-test.sh` [S1]
- §3 → `tests/unit/design-records-test.sh`; `tests/unit/requirement-status-test.sh`; `tests/unit/gwt-format-test.sh`; `tests/unit/no-line-numbers-test.sh`; `tests/unit/design-check-every-part-test.sh`; `tests/unit/trace-rule-test.sh`
- §4 → `tests/unit/test-author-records-test.sh`; `tests/unit/test-author-owns-test-folders-test.sh`; `tests/unit/test-author-before-run-test.sh`; `tests/unit/test-author-correspondence-test.sh`
- §5 → `plugins/agent/build/tests/build-step-answers-test.sh`; `tests/integration/build-never-touches-tests-test.sh`; `tests/unit/change-traces-to-ask-test.sh`
- §6 → `tests/unit/acceptance-negctl-test.sh`; `tests/unit/acceptance-unclaimed-code-test.sh`; `tests/unit/test-already-failing-test.sh`; `plugins/tool/test/tests/findings-unit-test.sh`; `plugins/tool/test/tests/test-targeted-test.sh`; `plugins/tool/test/tests/test-targets-loader-test.sh`; `plugins/tool/test/tests/parse-unit-test.sh`
- §7 → `tests/unit/issue-acceptance-records-test.sh`; `tests/unit/issue-acceptance-test.sh`
- §8 → `plugins/agent/review-lens/tests/review-lens-records-test.sh`; `tests/unit/lens-fail-rule-test.sh`; `tests/unit/lens-check-test.sh`
- §9 → `tests/integration/merge-policy-auto-test.sh` R4, SPEC-1, SPEC-19, SPEC-4; `tests/integration/merge-policy-auto-unless-flagged-test.sh`; `tests/unit/pr-handoff-test.sh`; `tests/integration/pr-pipeline-test.sh`; `tests/unit/merge-v2-result-test.sh` #2364
