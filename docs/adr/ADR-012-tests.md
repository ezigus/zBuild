# ADR-012 — Tests: tiers, determinism and flakes

**Status:** Live

How zBuild's own tests are laid out, run and kept trustworthy.

## Decision

### §1 — Tiers and the runner

- Tiers: `tests/unit/` (one module, under a second a test), `tests/integration/` (several modules, outside services replaced), `tests/e2e/` (the whole CLI, in a sandbox, no network), `tests/golden/` (snapshot diffs; `UPDATE_GOLDEN=1` regenerates) and `tests/mutation/`. A plugin keeps its own tests in `plugins/<kind>/<plugin>/tests/`. A test file is named `<area>-test.sh`; only those are run.
- `scripts/run-tests.sh --tier <tier>` runs a tier and prints `<tier>: N/M passed`; `--tier all` (`npm test`) runs every tier and lint, and ends with a `total:` line. Sent TERM, it stops its tiers and ends at once: `total: ABORTED — interrupted`, exit 143; the tiers are sent their stop before anything is printed, so a closed error output cannot leave them running.
- A tier runs every one of its files and counts each, even when a signal the runner traps cuts short its wait for one.
- Each test file runs with stdin from `/dev/null` under a time limit (`ZBUILD_TEST_FILE_TIMEOUT`, then killed after a grace, `ZBUILD_TEST_KILL_GRACE`), and one stopped so is reported `TIMEOUT`.
- In mutation testing, a mutant that could not be set up (`infra`) is not a failure and is left out of the score; one whose patch no longer applies anywhere (`stale`) is a failure. A tier with no tests passes, `0/0`.
- `npm test` ends by removing the test temp folders older than an hour.

### §2 — Coverage

CI enforces a statement coverage floor on `core/` and `scripts/lib/` (`scripts/check-coverage.sh`), raised as test depth grows. The denominator counts every in-scope file on disk, so a new untested file lowers the number.

### §3 — Tests are deterministic

1. A remote service (`gh`, a model, `curl`, the network) is replaced at the project's innermost wrapper around it, listed in `config/test-fake-wrappers.txt`, by a *mock*, which answers with replies written by hand, or a *fake*, a working stand-in that keeps what is written to it. Data our own code writes to an outside service is written, in a test, by that code, into a fake.
2. Our own code is never replaced: neither a test nor a helper it sources defines a function that our code it loads defines — a file it sources, or one sourced from there; a file our code picks only when it runs (a stage's own) is not one. A program it only runs loads nothing into it. Signals sent to the engine stay real.
3. Fast, local, deterministic tools (git in a temp repository, jq, the filesystem) run for real.
4. A test never waits on a clock: no sleep before a check or a signal, and no reading of a clock to see how long something took. It waits for a marker the process writes, with a timeout; a process it did not start and expects to end is waited for until it is gone, with a limit (`wait_for_gone`), never checked the instant after; a run it signalled is waited for with a limit (`wait_for_exit`), the whole run: the process and every process in its process group, which a run started under `set -m` has of its own.
5. A test signals only the processes it started.
6. No test sees a real credential: the harness clears them.
7. A test never reads the real checkout or runs a lint over the real tree.
8. A reader samples a file's size once; a test's own writes are whole (temp file, then rename).
9. Every time limit in the engine waits on its one timer (`scripts/lib/timeout-cmd.sh`), and each limit has a name. A test that needs a limit reached sets one no run reaches and fires it by name (`zb_test_run_firing`), then waits for what the limit does, with a timeout. The test runner runs each file clock-free, in a timer folder of its own: a limit there ends only when the test fires it, never by the clock, so a limit left to run out ends the file at its own limit, reported a timeout; a wait the file leaves ends when its folder goes, as the file ends. A test that leaves that mode (a test of the timer's own clock, say) says why on the line. The limit marks itself armed whole (written aside, then moved into place), so a test that sees the mark reads what it holds; a limit started beside a command is marked before the start returns, so the mark never waits on a process the host has not run yet.

Test helpers live in the test folders (`config/test-helper-place-waiting.txt` lists the exceptions). The runner fails a test file that changes the checkout's HEAD, its branch or its tracked files, and points pushes to the real origin at a dead path. `scripts/lib/lint-grep-c.sh` refuses `$(grep -c … || echo …)`; the SIGPIPE guard scans every `.sh` under `scripts/`, `core/`, `plugins/` and `tests/`.

`scripts/lib/lint-test-determinism.sh` enforces the remote calls, the clock, our own code, a test that leaves the runner's clock-free mode with no reason on the line, and that a test which signals a process waits for it with `wait_for_exit`; findings from before the rule sit in a baseline that only shrinks.

### §4 — Flakes

A flake is a test that fails at least 1 of 10 full runs on an unloaded host. The fix, in order: make it hermetic; assert on events, not time; skip when a capability is missing; pin it serial as a stopgap, with an open issue named beside the pin. A failing test is never retried automatically. The serial pin list holds at most 7 entries. The unit and integration CI jobs record each file's time (`ZBUILD_TEST_TIMING_FILE`). So a flake that hangs says what held it: the test runner says it was interrupted as soon as it is told to stop, before it waits for its parts, and a test's bounded wait for a process it stopped writes out, at its limit, every process still running under it.

## Why

A test that passes or fails with the machine's load, or that tests a stand-in for our own code, proves nothing.

## Enforced by

- §1 → `tests/unit/run-tests-parallel-test.sh` SPEC-19, SPEC-20, SPEC-21; `tests/unit/run-tests-files-guard-test.sh`; `tests/unit/run-tests-timeout-report-test.sh`; `tests/unit/run-tests-total-note-test.sh`; `tests/unit/run-tests-killed-tier-test.sh` [SPEC-3], [SPEC-4], SPEC-K2; `tests/unit/run-all-sweep-test.sh`; `tests/integration/mutation-infra-nonfatal-test.sh`; `tests/unit/run-mutation-stale-anchor-test.sh`; `tests/unit/run-mutation-empty-dir-clean-gate-test.sh` SPEC-1
- §2 → `tests/unit/coverage-untraced-file-test.sh`
- §3 → `tests/unit/lint-test-determinism-test.sh` T16, T17; `tests/unit/timer-test.sh` TM1, TM2, TM3, TM4, TM5, TM6, TM7, TM8, TM9, TM11, TM12, TM13, TM14; `tests/unit/run-tests-timeout-report-test.sh` SPEC-7; `tests/unit/timeout-group-run-test.sh` G9, G10, G11, G12, G13; `tests/integration/stage-time-limit-test.sh` S1; `tests/integration/release-sh-ship-test.sh` SPEC-15, SPEC-16; `tests/unit/gh-get-wrapper-test.sh` GW7; `tests/unit/run-status-comment-gh-test.sh` SPEC-6; `tests/integration/run-timed-out-test.sh`; `tests/integration/always-run-exit-paths-test.sh`; `tests/integration/orch-timeout-applies-test.sh`; `tests/integration/router-loop-stream-capture-test.sh`; `tests/unit/test-folders-test.sh` F1, F8; `tests/unit/fixture-cd-escape-guard-test.sh` SPEC-5, SPEC-6; `tests/unit/lint-grep-c-test.sh`; `tests/unit/sigpipe-antipattern-guard-test.sh`; `tests/unit/test-wait-for-exit-test.sh` SPEC-1, SPEC-2, SPEC-3, SPEC-4; `tests/unit/tests-lens-and-rules-test.sh` R3; `tests/unit/tests-signal-only-their-own-test.sh`; `tests/unit/test-env-no-credentials-test.sh`; `tests/unit/lint-test-real-tree-test.sh`; `tests/unit/scripts-lib-atomic-replace-test.sh` SPEC-3; `tests/unit/test-wait-for-exit-test.sh` SPEC-G1
- §4 → `tests/unit/run-tests-parallel-test.sh` SPEC-17, SPEC-17c; `tests/unit/run-tests-killed-tier-test.sh` SPEC-K1; `tests/unit/test-wait-for-exit-test.sh` SPEC-W1
