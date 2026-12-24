# ADR-023 — Install, and running the same engine in CI

**Status:** Live

## Decision

### §1 — One install path

`install.sh` copies `scripts/`, `core/`, `plugins/` and `config/` into `$ZBUILD_HOME` (default `~/.local/share/zbuild`; tests, docs, the legacy tree and `.git` are left out; a re-install deletes what is gone) and writes a small shim, never a symlink, at `~/.local/bin/zbuild`. A version file in that root records the commit, branch and time it was installed from; `zbuild version` prints the one in the root of the engine that runs, whatever `ZBUILD_HOME` holds, and for an engine `install.sh` did not install, its checkout's commit. `zbuild upgrade --from <clone>` pulls the clone and re-installs. Run state lives under `~/.zbuild`, never under `$ZBUILD_HOME`.

A pipeline runs only from an engine `install.sh` installed, whose root holds that version file, and never from one inside the repository it works on: `zbuild pipeline start` and `zbuild pipeline resume` refuse any other engine before any work and say how to install. `--dev-engine`, or `ZBUILD_DEV_ENGINE=1`, runs a checkout on purpose, for local debugging, with a warning of what that risks; the test suite runs its checkout that way.

### §2 — CI runs the installed engine

The pipeline workflow installs the engine from `main`, cloned outside the workspace, and runs the installed engine against the repository, exactly as a laptop does; it never runs the checkout under change. The same workflow serves any target platform.

### §3 — Required software, from one list

What zbuild needs installed is one list, `config/required-software.txt`: each line a program (or alternatives, any one of which will do), why zbuild needs it, and how to install it on macOS and on Linux. Changing what zbuild requires means editing that list and nothing else. zbuild checks the list once, at start, before any work, and a missing program stops it, naming every missing one, why it is needed and how to install it on this system; zbuild's check starts no process. `install.sh` checks the same list before anything else (on a clean Mac it runs under Bash 3.2) and, on macOS with Homebrew, installs what is missing; elsewhere it prints each missing program's install command and stops, the test runner checks it before any test, and CI's macOS setup installs from it. Past that check, no code asks whether a listed program is installed: not to carry on without it, and not to refuse. Bash's floor, 5.3 or later, is a version, which the list's columns do not hold: one check holds it (`scripts/lib/required-software.sh`), which the list's check asks, so an older Bash on PATH counts as missing, and zbuild refuses to start under one. The model command-line tool (`claude`) is not on the list, because the test suite and CI run without it; `zbuild doctor` reports it, and a model call without it fails as `claude_binary_missing`.

## Why

An engine that runs from the tree it is changing grades its own work. A lock that is skipped when `flock` is missing, or a time limit dropped when `timeout` is, is a race or a hang that reads as a working run.

## Enforced by

- §1 → `tests/integration/install-copy-flow-test.sh`; `tests/integration/engine-isolation-test.sh` SPEC-5, SPEC-10–SPEC-13; `tests/integration/zbuild-version-subcommand-test.sh` VR1, VR2; `tests/integration/zbuild-upgrade-subcommand-test.sh`
- §2 → `tests/integration/deliver-job-workflow-test.sh`
- §3 → `tests/unit/required-software-test.sh` R1–R6; `tests/unit/run-tests-bash-floor-test.sh` SPEC-3 (the Bash 5.3 floor); `scripts/lib/lint-required-software.sh`; `tests/integration/core-router-route-test.sh` (claude_binary_missing)
