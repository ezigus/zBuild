# ADR-058 — Where a stage may write, and what it inherits

**Status:** Live

## Decision

### §1 — Five areas

A stage may write into: the job's state folder (`ZBUILD_STATE_DIR`); the issue's worktree (`ZBUILD_REPO_ROOT`), only when its plugin declares `capabilities.writes_repository: true`; its own scratch folder; the run's `runtime/` folder (live bookkeeping: pids, process groups, engine markers); and the cache and memory stores.

### §2 — Scratch and `TMPDIR`

Each stage has a scratch folder, `<state dir>/scratch/<stage>` (mode 700, reused across rounds, its name reduced to one safe path component). At dispatch the engine exports `ZBUILD_STAGE_SCRATCH`, points `TMPDIR` at the same folder, and exports `ZBUILD_ARTIFACT_DIR`. Scratch is never under the system temp, and CI never uploads it: it holds raw, unredacted prompts and output. Each run also has one temp root of its own.

### §3 — The engine checks after every dispatch

- The worktree is judged by git: a stage that does not declare `writes_repository` and changed any content in it during its dispatch has every change put back and every changed path named; the try is `unusable` and runs again, and a second time in the run, or a change that could not be put back, is `broken`. A path already changed before the dispatch and left alone is not blamed on it.
- A model call may write only to the repository, its scratch folder and the artifacts folder (`--add-dir`); the run's state folder is not given to it.
- Places outside the five areas are observed, never judged: a write found there is recorded, and attributed by ownership, never by time.
- In the artifacts folder a stage writes only its own declared outputs and its own notes; every model call is denied editing any other file there.

### §4 — What a stage's process inherits

A stage's plugin runs in a fresh shell with a scrubbed environment: no `_TPL_*` and no engine-private `_ZB_*` variables, no inherited stdin or extra descriptors. The model's CLI is started in a fresh shell too, with every `ZBUILD_*`, `_TPL_*` and `_ZB_*` variable removed, fd 3 closed and shell options reset. The `ZBUILD_*` variables the engine sets at dispatch are its trusted inputs.

The test stage's runner strips every `ZBUILD_*` variable from the suite it runs and re-exports only a fixed few (the state root, cost ledger, cache dir, timing file, results file). `ZBUILD_PLUGINS_ROOT` is never among them: a test's fixture plugins tree must not leak into a runner it starts; a test that needs one sets it in its own subshell.

## Why

A stage that writes where nothing expects it leaves work no one can attribute, clean up or trust.

## Enforced by

- §1 → `tests/integration/write-boundary-dispatch-test.sh`
- §2 → `tests/unit/stage-scratch-test.sh`; `tests/integration/stage-scratch-dispatch-test.sh`
- §3 → `tests/unit/router-permissions-test.sh`; `tests/integration/write-boundary-ownership-test.sh`; `tests/integration/write-boundary-revert-test.sh` (D8: a failed dispatch is checked too); `tests/unit/write-boundary-sweep-test.sh`; `tests/integration/artifacts-write-ownership-test.sh`
- §4 → `tests/unit/env-scrub-test.sh`; `tests/integration/retry-mark-boundary-test.sh` B1; `tests/unit/plugins-root-hermeticity-test.sh` SPEC-2, SPEC-3
