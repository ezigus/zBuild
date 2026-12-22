# ADR-069 — What each stage does

**Status:** Live
**Design:** Stages (one page per stage)

The job of each shipped stage: what it makes, what it checks, and what it may change. Every rule here sits on top of the rules every stage follows (ADR-054, ADR-077, ADR-068).

## Decision

### §1 — hydrate

First in every run, with no model call. It puts the issue's earlier outputs back from the issue's state branch (ADR-021 §7), then reads the issue's title and body and keeps each version as an issue-text record (types `body`, or `goal` for a `--goal` run), split into numbered parts; a changed part supersedes the old one. Its result says whether this run read the issue (`data.issue_read`); intake takes the issue only from a result that says so. Findings about its records stop the run.

### §2 — intake: one fixed list of requirements per issue

- A model call with no tools writes the list from the issue's text: requirements (each tied to the part of the issue it came from) and limits (what the change must not break). Every later stage works from this list, never the issue again. The issue's `## Terms` section is copied into intake's result word for word, by script, and every stage shown the requirements is shown it. While the issue's words, intake's instructions and the engine are unchanged (`input_fp`), intake keeps its last list with no model call and says so (`intake.requirements.kept`).
- A second call with no tools checks the list against the issue's words: `missing`, `misread`, `not-asked`. A third call reads the repository and checks each requirement against it: `already-true`, `contradicts-adr`, `gone`. It also checks each ADR, and each § of one, that the issue cites against that ADR as it stands: a citation that does not match is a `question` for the person reviewing, quoting the issue's words, with the reading it acts on; it never stops the run. The third call judges each requirement once a run, as well as when its words change, since an ADR may have changed; a question it no longer raises is closed. A part of the issue that reads two ways is a `question`, with the reading taken. The repository it judges is the commit the branch began from, and a quote is checked in that commit. A finding's quote is `<file> | <a line of at least three words>`, and a `contradicts-adr` quote is a line of `docs/adr/`; a question quotes the issue's words. A goal run's text is judged whole; an issue run whose requirements were not written is `broken`.
- A requirement stays `open` while its words stand, moves to `rejudge` when they change, and is `removed` when the issue no longer asks for it.
- Findings about intake's records stop the run: what is wrong with them is the issue's words, which only a person can change. The repository check's findings are answered as the words check's are: the writing call answers each by its id, and the repository check is shown each with its answer and judges its requirement again.
- Each rule the scripts hold an intake call's reply to is in that call's prompt, in the words its refusal uses.
- What a change may touch comes from the issue and intake's list alone. A run takes no list of paths on the command line: `pipeline start` has no `--scope`.

### §3 — design: the design as records

- One writing call a try makes the design as design-part records: `decision`, `spec` (a behaviour the change must show), `step` (one piece of work build does, naming the one file it changes and the SPECs it serves), `wiring` (where the new code joins the system, or none), `supersedes` (a check of an existing test the change makes wrong on purpose) and `title`.
- Each SPEC has a status, its `tag`: `code` (needs code; its test must fail on the code before the change and pass after), `no-code` (needs work that changes no behaviour), `doc` (a document change, with no test) or `done` (the code already does it, with `evidence` that exists in the code before the change). A `code` or `done` SPEC is written as Given/When/Then and describes behaviour, never file contents. No line number appears anywhere in the design. Every SPEC traces to a requirement.
- A section of the issue that records a decision (for example "Decision:") is binding; anything else it proposes is a starting point. A limit gets no SPEC: the trace check refuses one (`LIMIT_COVERED`). No design step's work is writing or changing a test. Every assumption the change makes about the world outside its code is named, and said how it is handled; design's check, build and the lenses are given the same rule.
- Design is shown, word for word, the rules its check judges a SPEC by. Among them, in one text that the writer and the check both read, is what each status carries: Given/When/Then for a `code` or `done` SPEC, none for a `doc` one; and that a SPEC that removes something says what happens when someone uses the removed thing.
- Its script checks (trace, shape, evidence) and a second call (the validator) judge the design against every requirement and every question; each problem is an `own-check` finding.

### §4 — test-author: the tests, before the code

- Writes the acceptance tests from the SPECs, in the target repository's own language, before build writes any code, and never sees the change. Each test file is a `test` record naming the requirements it proves and a digest of its content.
- It owns the repository's test folders (`config/test-paths.txt`, replaced by a repository's `.zbuild/test-paths.txt`). A SPEC's test is found by its tag, `[#<issue>/<id>]`, or the other marker ADR-078 §5 allows; every test traces to a SPEC or a step's change.
- Its list of what to test ends `Not written yet: <ids>`. A `code` SPEC the code before the change already meets is reported, quoting that code, and the round ends with a finding for design.
- Each test is laid out in Given/When/Then sections marked by comments; its check is shown those headings and no other comment, and raises `sections` when they are missing.
- A stale tag is removed only on a line this branch added; a tag the branch's diff takes out of a file, on a line it moved within that file, is the default branch's and is kept.
- A `done` SPEC's test must pass on the code before the change, and its writer is told so: the before-run check refuses one that fails there.
- A `doc` SPEC has no test. Its check is shown it and told so: no finding asks for its test or calls it untestable. The check judges whether it is a doc; one that asks for behaviour a test can check is a `not-doc` finding for design, and the round ends.
- Its model runs only a failing test file of its own; its script runs the files the call wrote on the code before the change, reading each SPEC's result from the repository's result lines (ADR-078 §5), and its check call judges each against its SPEC.

### §5 — build: the change, step by step

- Carries out each design step and answers each with a `change` record: `done` quoting the line the change added that does it, or saying why it is not needed; `not-mine` when the step is wrong, cannot be done as written, or is not build's to do, with a `handed` finding (fix: `design-part`) saying what design must settle. Not needed means only that the code already does what the step says: the step judge holds no other reason, a step being wrong among them.
- It never touches the test folders: a test file it changes or creates is put back and reported. It changes only files a design step's areas hold, outside them nothing. A path on the repository's private list, inside `.git/` or outside the repository is put back and never committed.
- A try that changed no tracked file says so; its step check judges each step answer. One that changed nothing while an acceptance test is still red is `unusable`, unless build answered that test's finding `not-mine`, fix: `test`, naming the test file: the test is then its writer's to fix.
- Build is told every rule its checks refuse it by, from the lists the checks read, whatever the repository's rules file says, in words the redaction keeps (ADR-004 hides a private path's name): one file rule (only files a design step's areas hold, none in the test folders), the env file names, a secret in a file's content, the git folder, outside the repository, and the repository's private list, its paths shown as `<private>`. Each step in its prompt lists the SPECs it serves, a `done` one marked.
- A file untracked before the run is not build's.
- Build scans its change for secrets and `.env` files, from the merge-base with the trunk, else from the commit the run started at. It reads the diff as plain text whatever the repository or the host's git configuration asks (no colour, no external or converted diff, binary files as text). A change it could not scan — its code did not load, no base commit, or git could not produce the diff — makes the try `broken`, saying which; an empty diff is nothing to scan.
- Build's and test-author's commits are made by their scripts, never by the model, as `zbuild-pipeline <pipeline@local>`, with `--no-verify`; build's carry the trailer `Zbuild-Stage: build`.

### §6 — test: the suite and the acceptance check

- Runs the target repository's test suite on a copy of the change with its own git, then its checks. Each failing test file is a `failing-check` finding; a test already failing before the change does not send the round back.
- The acceptance check: a `code` SPEC's test must fail on the code before the change and pass after, its result read from the repository's result lines (ADR-078 §5); code the branch changes that no `code` SPEC claims fails the check; a `done` or `no-code` SPEC is not run on the old code. Each problem is an `acceptance` finding. Every SPEC but a `doc` one has at least one tagged test (`untagged_spec`); when the change touches only test paths, the run on the code before and after is skipped (`no_prod_delta`); with nothing checked it is `broken`; code it cannot load is `broken`; every other changed file is put back one at a time (`untested_change`, `unasked_change`).
- The suite runs through the repository's own test commands, and its result is the repository's result lines (ADR-078). Other test output is read by one reader, `scripts/lib/test-output-read.sh`.
- A test file whose assertions changed after test-author wrote them, or one far slower than the rest, is an `own-check` finding.
- Within a loop, after a red round, it runs first the files that failed and the tests that name a changed file (or the file a changed file is part of, `# Part of: <path>`), with the repository's `run_some` command (ADR-078 §1). The tests that name a file are found by its path, by its bare file name only when that name is unique, and for a file in a plugin, by that plugin's own `tests/`. A change to a file listed in `config/shape-change-paths.txt` also runs every test in `config/shape-tests.txt`. When they pass it runs the full suite, whose result is the one it reports.
- Its counts are the result lines' (ADR-078 §4); a result it cannot use is an error, never a guess.

### §7 — issue-acceptance: the change against the issue itself

Judges the finished change against every requirement and limit in the issue's own words, not the SPECs: `unmet`, `broken-limit`, `unasked` (a part of the change no requirement asks for), and `question`. A question never stands in for a verdict on a requirement.

### §8 — the review lenses

- Eight lens stages run the review-lens plugin, on one severity scale (critical, high, medium, low), each with its job in `lenses/<lens>.md`; no lens is special-cased in code. Adding a lens is a text and a stage file. A lens with no job text, or a lens stage whose stage file names no lens (`config.lens`), reviews nothing: it ends `misconfigured`, and no model is asked. Each finding says what would be accepted (`accepted_if`); one without it is asked again. A section of what the change was for over 24,000 characters is written whole to a file of its own for the lens to read; none is cut.
- The lens call raises `finding`s, `suspicion`s and `question`s about the change, each with a severity, whether the change introduced it, the kind that must change and a quote. A finding is held against the change only when its severity is in the template's `fail_on` and the change introduced it or it says the issue is wrong; otherwise it is a `note` with its reason.
- The check call is shown only the findings, never the lens's reasoning, and confirms, overturns or closes each.

### §9 — pr: delivering the change

No model call. It merges the change when every loop of the run passed and the template's `merge_policy` allows it — `auto` always, `auto_unless_flagged` only when the stages pr requires did not fail, `manual` never — and otherwise opens the pull request. A building run in CI records what it would do, and the deliver template's job carries it out, refusing when the branch on origin is ahead of the commit the run tested. A pull request the stage refused to open is never a pass: the stage fails, and says it did not deliver. Its output says how it delivered (`data.mode`: `merge`; `pr` when it opened a pull request; `pr_fallback` when it opened one instead of merging) and never calls a fallback merged. A run whose loops did not settle opens its pull request as a draft, saying why; a later settled run makes it ready only if zBuild made it a draft. In the delivery job, a merge is pinned to the tested commit (`--match-head-commit`), and a pull request opened on another head than the tested commit is a failed delivery. It writes only the outputs its stage file declares; the merge code's own result is a working file in its scratch.

## Why

Each stage's job written once, on top of the shared rules, so a change to one job is a change to one section.

## Enforced by

- §1 → `tests/unit/hydrate-issue-texts-test.sh`; `plugins/tool/hydrate/tests/hydrate-closed-issue-test.sh`; `tests/unit/hydrate-stage-test.sh`
- §2 → `tests/unit/intake-records-test.sh`; `tests/unit/intake-kept-list-test.sh` K1–K4; `tests/unit/issue-terms-test.sh` TM1; `plugins/agent/intake/tests/intake-repo-check-test.sh` IC11, IC13, IC16; `tests/unit/intake-no-tools-test.sh`; `plugins/agent/intake/tests/intake-repo-check-cites-test.sh`; `tests/unit/intake-told-rules-test.sh` TR1, TR2, TR3; `plugins/agent/intake/tests/intake-repo-check-answers-test.sh` RA1, RA2, RA3, RA4, RA5; `tests/unit/intake-unclear-test.sh`; `tests/integration/intake-stops-run-test.sh`; `tests/integration/cli-platform-scope-flags-test.sh` [S1]
- §3 → `tests/unit/design-records-test.sh`; `tests/unit/resume-default-test.sh` DB1; `tests/unit/limits-test.sh` LM5; `tests/unit/trace-rule-test.sh` T4; `tests/unit/outside-assumptions-test.sh` OA1–OA6; `tests/unit/design-behaviour-not-tests-test.sh` BT1, BT3; `tests/unit/design-judged-rules-test.sh` JR1, JR2, JR11; `tests/unit/design-checks-test.sh` G7; `tests/unit/requirement-status-test.sh`; `tests/unit/gwt-format-test.sh`; `tests/unit/no-line-numbers-test.sh`; `tests/unit/design-check-every-part-test.sh`
- §4 → `tests/unit/test-author-told-rules-test.sh` AR1, AR2, AR3; `tests/unit/spec-result-test.sh` SR1 (both markers), SR4 (its run on the code before the change); `tests/unit/test-author-records-test.sh`; `tests/unit/test-author-before-run-test.sh` B10, B11; `tests/unit/test-author-already-done-test.sh` D1–D5; `tests/unit/acceptance-testfile-sections-test.sh` S1, S2; `plugins/agent/test-author/tests/test-author-reply-form-test.sh` TR6; `tests/unit/issue-scoped-spec-tags-test.sh` T4; `tests/unit/test-author-owns-test-folders-test.sh`; `tests/unit/test-author-correspondence-test.sh`
- §5 → `plugins/agent/build/tests/build-step-answers-test.sh`; `plugins/agent/build/tests/build-told-rules-test.sh` TB1, TB2, TB3, TB4, TB5; `tests/unit/build-secret-scan-test.sh` C1, C18–C24; `tests/integration/build-preexisting-untracked-not-violation-test.sh`; `tests/integration/cycle-commits-per-iter-test.sh`; `tests/integration/build-never-touches-tests-test.sh`; `tests/unit/change-traces-to-ask-test.sh`
- §6 → `tests/unit/spec-result-test.sh` SR2 (the result read from the result lines); `tests/unit/acceptance-negctl-test.sh`; `tests/unit/shape-tests-list-test.sh` ST1, ST2; `tests/integration/acceptance-gate-fails-closed-test.sh`; `tests/unit/acceptance-coverage-test.sh`; `tests/unit/acceptance-negctl-plugin-tests-test.sh`; `tests/integration/acceptance-every-change-tested-test.sh`; `tests/unit/test-output-reader-test.sh`; `tests/unit/acceptance-unclaimed-code-test.sh`; `tests/unit/test-already-failing-test.sh`; `plugins/tool/test/tests/findings-unit-test.sh`; `plugins/tool/test/tests/test-targeted-test.sh`; `plugins/tool/test/tests/test-targets-loader-test.sh`
- §7 → `tests/unit/issue-acceptance-records-test.sh`; `tests/unit/issue-acceptance-test.sh`
- §8 → `plugins/agent/review-lens/tests/review-lens-records-test.sh`; `plugins/agent/review-lens/tests/review-lens-loop-test.sh` R1; `tests/unit/lens-task-test.sh` L3; `tests/unit/stage-files-test.sh` SF8; `tests/unit/checks-accepted-if-test.sh` A8; `plugins/agent/review-lens/tests/review-lens-whole-inputs-test.sh`; `tests/unit/lens-fail-rule-test.sh`; `tests/unit/lens-check-test.sh`
- §9 → `tests/integration/merge-policy-auto-test.sh` R4, SPEC-1, SPEC-19, SPEC-4; `tests/integration/merge-policy-auto-unless-flagged-test.sh`; `tests/unit/pr-handoff-test.sh` HO3, HO4; `plugins/tool/pr-delivery/tests/pr-open-unsettled-test.sh` U1, U5, U6; `tests/integration/pr-pipeline-test.sh`; `tests/unit/merge-v2-result-test.sh` MR1
