# ADR-011 — Backends and platforms

**Status:** Live

## Decision

### §1 — Backends are plugins behind a contract

Memory, orchestration, cache and versioning each have a backend contract (fixed function names and shapes); a backend is a `kind: tool` plugin that implements it. The choice is `ZBUILD_<CAPABILITY>_BACKEND`, else `.zbuild/config.yaml` `backends:`, else the default (memory `sqlite`, orchestrator `bash-parallel`, cache `local`, versioning `initiative-count`). A backend is loaded when its contract file is sourced. A configured orchestrator that is missing fails the run as `misconfigured`. A missing cache backend falls back to `local`, and a missing memory backend to `sqlite` only when `ZBUILD_MEMORY_FALLBACK=true`; each says so on stderr. Model routing is not a backend (ADR-003).

### §2 — Orchestration and cache

A work unit runs as its own process group; one stopped at its limit is stopped whole, TERM then KILL. `orch_collect` returns 0 (all passed) or 1, naming a mix as `partial`. A cache push that does not finish never becomes an entry.

### §3 — Platforms

`ZBUILD_PLATFORM` is the target platform a work unit builds for (`ios`, `node`, `generic`), never the host OS. A strategy that runs a unit per platform sets it; every other unit gets `generic`; sourcing the shared libraries never changes it; nothing reads it to decide something about the host. Platforms are detected in `core/` from signals manifests declare, with the repository's `.zbuild/platforms.json` adding overrides, disabled folders and a fallback platform for when none is found; `ZBUILD_PLATFORM_OVERRIDE` sets it outright.

### §4 — Host differences are probed, not guessed

A tool whose form differs between GNU and BSD (`sed -i`, `stat`) is chosen by probing once, at load, for the form that answers; the GNU form is tried first. Every time limit on a command goes through one helper, which uses `timeout` or `gtimeout`, whichever the host has; a bare `timeout` call in code is a lint failure.

## Why

Swapping a store or a tracker should not mean changing the engine, and a value that means "what we build for" must never be read as "where we run".

## Enforced by

- §1 → `tests/unit/core-memory-contract-test.sh`; `tests/unit/core-orch-contract-test.sh`; `tests/unit/core-cache-contract-test.sh`; `tests/integration/orch-backend-misconfigured-test.sh` [#1801/SPEC-2]; `tests/unit/orch-sequential-absent-guard-test.sh` [#1801/SPEC-3]
- §2 → `tests/unit/orch-kill-uses-pg-kill-guard-test.sh` [#1801/SPEC-6]; `plugins/tool/cache-gh-actions/tests/cache-gh-actions-test.sh` [#2497]
- §3 → `tests/integration/strategy-platform-env-test.sh`; `tests/unit/map-strategy-test.sh` SPEC-5; `tests/unit/zbuild-platform-host-guard-test.sh`; `tests/unit/detect-platforms-signals-test.sh`; `tests/unit/core-detect-platforms-a-test.sh`; `tests/unit/core-detect-platforms-b-test.sh`
- §4 → `tests/unit/platform-probe-test.sh` DSPRB-1, DSPRB-3; `tests/unit/lint-bare-timeout-test.sh` L1; `tests/unit/timeout-cmd-test.sh`
