# ADR-023 — Install, and running the same engine in CI

**Status:** Live

## Decision

### §1 — One install path

`install.sh` copies `scripts/`, `core/`, `plugins/` and `config/` into `$ZBUILD_HOME` (default `~/.local/share/zbuild`; tests, docs, the legacy tree and `.git` are left out; a re-install deletes what is gone) and writes a small shim, never a symlink, at `~/.local/bin/zbuild`. A version file records the commit, branch and time it was installed from; `zbuild version` prints it. `zbuild upgrade --from <clone>` pulls the clone and re-installs. Run state lives under `~/.zbuild`, never under `$ZBUILD_HOME`.

### §2 — CI runs the installed engine

The pipeline workflow installs the engine from `main`, cloned outside the workspace, and runs the installed engine against the repository, exactly as a laptop does; it never runs the checkout under change. The same workflow serves any target platform.

## Why

An engine that runs from the tree it is changing grades its own work.

## Enforced by

- §1 → `tests/integration/install-copy-flow-test.sh`; `tests/unit/installer-test.sh`; `tests/integration/zbuild-version-subcommand-test.sh`; `tests/integration/zbuild-upgrade-subcommand-test.sh`
- §2 → `tests/integration/deliver-job-workflow-test.sh`
