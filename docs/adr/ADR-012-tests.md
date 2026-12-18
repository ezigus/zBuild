# ADR-012 — Tests: tiers, determinism and flakes

**Status:** Live

How zBuild's own tests are laid out, run and kept trustworthy.

## Decision

### §1 — Tiers and the runner

- Tiers: `tests/unit/` (one module, under a second a test), `tests/integration/` (several modules, outside services replaced), `tests/e2e/` (the whole CLI, in a sandbox, no network), `tests/golden/` (snapshot diffs; `UPDATE_GOLDEN=1` regenerates) and `tests/mutation/`. A plugin keeps its own tests in `plugins/<kind>/<plugin>/tests/`. A test file is named `<area>-test.sh`; only those are run.
- `scripts/run-tests.sh --tier <tier>` runs a tier and prints `<tier>: N/M passed`; `--tier all` (`npm test`) runs every tier and lint, and ends with a `total:` line. Sent TERM, it ends at once: `total: ABORTED — interrupted`, exit 143.
- `npm test` ends by removing the test temp folders older than an hour.

### §2 — Coverage

CI enforces a statement coverage floor on `core/` and `scripts/lib/` (`scripts/check-coverage.sh`), raised as test depth grows. The denominator counts every in-scope file on disk, so a new untested file lowers the number.

### §3 — Tests are deterministic

1. A remote service (`gh`, a model, `curl`, the network) is replaced at the project's innermost wrapper around it, listed in `config/test-fake-wrappers.txt`, by a *mock*, which answers with replies written by hand, or a *fake*, a working stand-in that keeps what is written to it. Data our own code writes to an outside service is written, in a test, by that code, into a fake.
2. Our own code is never replaced. Signals sent to the engine stay real.
3. Fast, local, deterministic tools (git in a temp repository, jq, the filesystem) run for real.
4. A test never waits on a clock: no sleep before a check or a signal, and no reading of a clock to see how long something took. It waits for a marker the process writes, with a timeout; a process it signalled is waited for with a limit (`wait_for_exit`).
5. A test signals only the processes it started.
6. No test sees a real credential: the harness clears them.
7. A test never reads the real checkout or runs a lint over the real tree.
8. A reader samples a file's size once; a test's own writes are whole (temp file, then rename).

`scripts/lib/lint-test-determinism.sh` enforces the remote calls, the clock and our own code; findings from before the rule sit in a baseline that only shrinks.

### §4 — Flakes

A flake is a test that fails at least 1 of 10 full runs on an unloaded host. The fix, in order: make it hermetic; assert on events, not time; skip when a capability is missing; pin it serial as a stopgap, with an open issue named beside the pin. A failing test is never retried automatically. The serial pin list holds at most 7 entries.

## Why

A test that passes or fails with the machine's load, or that tests a stand-in for our own code, proves nothing.

## Enforced by

- §1 → `tests/unit/run-tests-files-guard-test.sh`; `tests/unit/run-tests-total-note-test.sh`; `tests/unit/run-tests-killed-tier-test.sh` [SPEC-3], [SPEC-4]; `tests/unit/run-all-sweep-test.sh`
- §2 → `tests/unit/coverage-untraced-file-test.sh`
- §3 → `tests/unit/lint-test-determinism-test.sh`; `tests/unit/test-wait-for-exit-test.sh` [#2639/SPEC-3]; `tests/unit/tests-signal-only-their-own-test.sh`; `tests/unit/test-env-no-credentials-test.sh`; `tests/unit/lint-test-real-tree-test.sh`; `tests/unit/scripts-lib-atomic-replace-test.sh` SPEC-3
- §4 → `tests/unit/run-tests-parallel-test.sh` SPEC-17
