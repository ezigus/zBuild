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
- **results** takes no argument and reads what the last `run` or `run_some` left.

Commands run in the repository's worktree. A repository whose config does not declare all four keys has no usable test commands; the problem names the config file and every key not declared.

### §2 — The result: one line per test

`results` prints one line per test that the last run knew of:

```
<status> TAB <test file> TAB <test id> [TAB <message>]
```

`status` is one of `passed`, `failed`, `skipped`, or `not-built` (its code did not build or load, so it never ran). The test file is the file that holds the test, as a path from the repository root; the repository's results command finds it, so every stage can re-run a test, or point at it, by its file. The test id is the runner's name for the test. A line in any other form makes the result unusable, and the problem quotes the line; so does a `results` command that exits non-zero, and the problem says how it exited. Empty lines are ignored.

### §3 — zBuild is one repository among others

zBuild's own `.zbuild/config.yaml` declares `build` empty, `run` and `run_some` through its test runner, and `scripts/test-results.sh` for `results`. Its runner leaves, for each test file it ran, the file's exit code and one line per assertion; `scripts/test-results.sh` prints them in §2's form:

- each test file is a test whose id is its path: `passed` when it exited 0, else `failed` with `exited <code>`;
- each assertion is a test of its file whose id is its label, `passed` or `failed` with its message; a label repeated in a file is numbered `(2)`, `(3)`;
- a file that exited non-zero: each `[#<issue>/<id>]` tag it holds that no assertion reached is `not-built`.

A run started inside a test file in the same repository keeps no results, so it never overwrites the run it is part of.

## Why

zBuild was built and tested only on itself, so the engine read zBuild's own ✓/✗ lines and ran each test file as `bash <file>`. Reading other runners from exit codes and raw output failed one runner habit at a time (echoed command lines, skipped tests, "no test selected" exit codes). One small result form, written by the repository that knows its runner, ends the guessing and keeps the engine free of any runner.

## Enforced by

- §1 — `tests/unit/repo-tests-config-test.sh` RT1 (the four keys, `build` empty), RT2 (a missing or commented-out key is named, with the file), RT3 (`{files}` as words, never shell text; commands run in the repository; no `{files}` runs as written).
- §2 — `tests/unit/repo-tests-config-test.sh` RT4 (the four statuses, each with its file, with and without a message), RT5 (a line in another form — no file, no id — or a non-zero exit, is unusable and quoted).
- §3 — `tests/unit/repo-tests-config-test.sh` RT6 (zBuild's config declares the four keys), RT7 (zBuild's runner and results command: file lines, assertion lines with messages, a stopped file's unreached tags).
