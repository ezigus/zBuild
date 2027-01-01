# ADR-078 — Repository tests: how zBuild builds, runs and reads a repository's tests

**Status:** Live
**Design:** Engine → Repository tests

zBuild works on any repository. The repository says how it is built and tested, and how its results are read; zBuild reads one result form and knows no test runner, its own included.

## Decision

### §1 — The repository declares its commands

`.zbuild/config.yaml` holds a `test:` block with four keys, each declared:

```yaml
test:
  build: <command, or "">       # compiles the code; "" when there is nothing to build
  run: <command>                # runs every test
  run_some: <command> {files}   # runs the tests in the given test files
  results: <command>            # prints the last run's results in the form of §2
```

- **build** may be declared empty; the other three may not.
- **run_some** takes one placeholder, `{files}`: the test files to run, as paths from the repository root, each passed as its own word, never as shell text, in the order given. The command runs every test in those files; it may run more (the files' package, target or suite) and maps the files to whatever its runner takes. A `run_some` without `{files}` runs as written.
- **results** takes no argument and reads what the last `run` or `run_some` left, and only that: a run that ran no test leaves no result line, never an older run's.

Commands run in the repository's worktree. A repository whose config does not declare all four keys has no usable test commands; the problem names the config file and every key not declared.

### §2 — The result: one line per test

`results` prints one line per test that the last run knew of:

```
<status> TAB <test file> TAB <test id> [TAB <message>]
```

`status` is one of `passed`, `failed`, `skipped`, or `not-built` (its code did not build or load, so it never ran). The test file is the file that holds the test, as a path from the repository root; the repository's results command finds it, so every stage can re-run a test, or point at it, by its file. The test id is the runner's name for the test. A line in any other form makes the result unusable, and the problem quotes the line; so does a `results` command that exits non-zero, and the problem says how it exited. Empty lines are ignored.

### §3 — zBuild is one repository among others

zBuild's own `.zbuild/config.yaml` declares `build` empty, `run` and `run_some` through its test runner, and `scripts/test-results.sh` for `results`. Its runner leaves, for each test file it ran, the file's exit code and one line per assertion; `scripts/test-results.sh` prints them in §2's form:

- each test file is a test whose id is its path: `passed` when it exited 0 (`skipped` when all it did was skip), else `failed` with `exited <code>` — `(timed out)` after it when the runner stopped it — and the last lines it printed, so the line says why it stopped;
- each assertion the file's own shell counts is a test of its file whose id is its label, `passed`, `failed` with its message, or `skipped`; a label repeated in a file is numbered `(2)`, `(3)`; an assertion in a subshell or a child process counts nowhere and is no line;
- a file that exited non-zero: each `[#<issue>/<id>]` tag it holds that no assertion reached is `not-built`;
- a check of the suite that is no test file is a test named by the file that declares it: the lint tier (`npm run lint`) is `package.json`, id `lint`, its message what the linter said when it failed; the mutation run is `scripts/run-mutation.sh`, id `mutation`. `run_some` given that file runs the check. `run_some` runs a test file as `run` does, with the environment a tier gives it (the runner's nested-run guard armed, a `TMPDIR` of the run's own), so a file run alone passes or fails as it does in the whole suite. A tier of the suite that gave no result is a failed test of `scripts/run-tests.sh`, id `tier <name>`. What starts is recorded failed and passes only when it finishes: the run itself, a test of `scripts/run-tests.sh` with id `run`, until it reaches its end; each test file until its exit code is written. A run or file killed, stopped or ended early never reads as a pass. The store is one folder per tree under the temp folder, swept with the other temp folders.

A run started inside a run, in the same working folder, keeps no results, whatever its temp folder, so it never overwrites or clears the results of the run it is part of, or of another run inside it. A run in another folder keeps its results in a folder of its own.

### §4 — The test stage

The test stage runs the suite through the repository's commands, read from the committed tree it tests:

- Commands that are not usable (§1) end the stage `broken`, its reason `test_commands_unusable` naming the problem; no command runs.
- A try on a commit whose suite already passed, its command exiting 0, reads that suite's saved result lines and runs no command; a problem the acceptance check sees with no test run ends the try before `build` (ADR-069 §6).
- Otherwise it runs `build` first. A build that fails fails the stage with one finding, about `.zbuild/config.yaml`, quoting the end of the build's output; no test runs.
- Then `run`, or `run_some` with the files to re-run, then `results`.
- The verdict is the result lines' alone: any `failed` or `not-built` line fails the stage; no line, or a result that is unusable (§2), is `broken`, its reason `results_unusable` naming why — or `interrupted` when the run itself was stopped (it exited 124, 130, 137 or 143), the one thing the run's exit code decides. The run's output is kept for the log and never read.
- Its counts are the lines': `passed` lines passed; `failed` and `not-built` lines failed.
- Each file with a failing line is one failure: each failing test a check with its message, the files its messages name (`path:line`, a file of the tree that is not the failing file itself) what it points at, and it finished when none of its tests is `not-built`.
- The files to re-run next are the failing lines' files. A narrowed run that passes, or whose every failure already fails on the starting code, is confirmed by `run`, whose result is the verdict.
- A failing file the branch did not change — named as git names it, from the repository root — is already failing when `run_some` runs it on the starting code and each test failing in it fails there the same way: a named test by its id and status (its message can name a path that differs each run); the file's own line, beside a failed named test that explains it, by its exit code, and otherwise (a not-built test says only that the file stopped) by its whole message with each path under the temp folder taken out, and every test of it that ran there ran with the change too. What the run on the starting code found never replaces what the change's run found.

### §5 — A SPEC's result

The checks that judge a SPEC — test-author's run of its tests on the code before the change, the acceptance check's run on the code before and after it, and the put-back check — run the SPECs' test files once on each side with `run_some`, then `results`, and read each SPEC's result from the result lines alone. None runs a test file itself, and none reads a test's own output or exit code.

- A SPEC's tests are the lines whose test id holds its marker: `[#<issue>/<id>]`, or `I<issue>_<id>_` with each `-` of the id written `_` (for a runner whose test names take no brackets); with no issue, `[<id>]`. The same marker finds a SPEC's test files.
- **failed**: any of its tests failed or is `not-built`. **passed**: it has tests, and all passed. Otherwise it has **no result**: no line holds its marker (`untested`), or its tests were skipped (`skipped`). No result is never a pass; each check makes it a finding saying which.
- A run stopped before its end (it exited 124, 130, 137 or 143) is read by the lines its `results` still gives, and only a failed test is final there: a SPEC with one failed. Any other SPEC is `interrupted`, never passed, since the stop may have cut its remaining tests. A result one side decides (a pass on the old code, a failure on the new) stands though the other side was stopped. Commands that are not usable (§1), or a result that is not (§2, or no line at all), checked nothing: the acceptance check is `broken`, saying why; test-author says it of each file.
- The code before the change is laid out by one shared step for all three: the merge-base, with every file the branch added or changed in the test folders on top, helpers included, so a test always has what it sources. Test-author takes them from the working copy, since it checks before it commits. The put-back check also puts every other changed file back, and leaves the one it is judging as it was.
- The put-back check judges a file only by SPECs that passed on the new code: when none did, putting the file back could not be checked, and it says so.
- The run gets the environment the test stage gives it, with every `ZBUILD_*` variable taken out, and one time limit: the sum of its files' limits. A run that is stopped leaves nothing it started running, even what its runner started in process groups of their own, and it stops when the signal comes, before or while it waits on the run.

## Why

zBuild was built and tested only on itself, so the engine read zBuild's own ✓/✗ lines and ran each test file as `bash <file>`. Reading other runners from exit codes and raw output failed one runner habit at a time (echoed command lines, skipped tests, "no test selected" exit codes). One small result form, written by the repository that knows its runner, ends the guessing and keeps the engine free of any runner.

## Enforced by

- §1 — `tests/unit/repo-tests-config-test.sh` RT1 (the four keys, `build` empty), RT2 (a missing or commented-out key is named, with the file), RT3 (`{files}` as words, never shell text; commands run in the repository; no `{files}` runs as written), RT7 (zBuild's `results` holds the last run only).
- §2 — `tests/unit/repo-tests-config-test.sh` RT4 (the four statuses, each with its file, with and without a message), RT5 (a line in another form — no file, no id — or a non-zero exit, is unusable and quoted).
- §3 — `tests/unit/repo-tests-config-test.sh` RT6 (zBuild's config declares the four keys), RT7 (zBuild's runner and results command: file lines, assertion lines with messages, a stopped or timed-out file's reason and unreached tags, skipped files, numbered labels, nested runs, a nested run with a temp folder of its own, a nested run in another folder), RT8 (the lint tier and the mutation run are lines of their own; `run_some` given `package.json` runs lint), RT9 (a file's lines are its own shell's), RT10 (a tier that gave no result; a tier run alone that ends, though a file failed), RT11 (a run or file killed, stopped or ended before its end), RT12 (`run_some` gives a file the environment `run` does), `tests/unit/cleanup-tmpdir-patterns-test.sh` T8 (the store is swept).
- §4 — `tests/integration/test-checks-own-run-test.sh` R10 (no command before the quick check), R12 (a passed suite reused with no command); `plugins/tool/test/tests/test-repo-commands-test.sh` TS1 (unusable commands: broken, nothing runs), TS2 (a failed build: one finding quoting it, no test runs), TS3 (verdict, counts and findings from the lines; no line is broken), TS4 (a bad line is broken, quoted), TS5 (the run's exit code and output are never read), TS6 (the re-run is `run_some` with the failing files), TS7 (the commands are the committed tree's), TS8 (a signalled run with no result is interrupted); `plugins/tool/test/tests/findings-unit-test.sh` F1 (points at), F13 (finished); `tests/unit/test-already-failing-test.sh` AF1, AF5, AF6, AF12–AF22 (already failing by id and status; the file's own line by its exit code beside a failed named test, otherwise by its message without temp paths; every base test still run; a path as git names it; the change's failure kept; a narrowed run confirmed); `plugins/tool/test/tests/test-targeted-test.sh` T16 (a narrowed pass confirmed by `run`).
- §5 — `tests/unit/spec-result-test.sh` SR1 (failed, passed, skipped, untested, from the lines; both markers; one file's lines), SR2 (the acceptance check on the old and new code, its output never read), SR3 (the put-back check; with no test passing on the new code it could not be checked), SR4 (test-author's run on the old code), SR5 (in a stopped run only a failed test is final; what one side decides stands), SR6 (a result or commands it cannot use are said, by test-author of each file too), SR7 (the acceptance check is broken on them; no result is a finding saying which), SR8 (one time limit: the files' limits added up); `tests/unit/old-code-tree-test.sh` OT1 (the shared step, from the working copy or the last commit, one file left as it was), OT2 (the acceptance check's test has the branch's helper on the old code), OT3 (no check lays out its own), OT4 (the put-back check's test has the branch's helper); `tests/unit/negctl-env-isolation-test.sh` SPEC-1, SPEC-2 (no `ZBUILD_*` variable reaches the run), SPEC-3 (PATH does); `tests/unit/timeout-group-run-test.sh` G4, G5, G6 (a stopped run leaves nothing running; a stopped subshell ends on the signal), G8 (a signal before the wait stops the command at once).
