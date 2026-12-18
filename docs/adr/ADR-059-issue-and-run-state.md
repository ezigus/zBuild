# ADR-059 — Issue and run state: where a run's work lives

**Status:** Live

## Decision

### §1 — Three lifetimes, and the path states which

| Belongs to | Holds | Lives |
| --- | --- | --- |
| the repository | everything below | as long as the repository is worked on |
| the issue (or goal) | the worktree, earlier work | across runs, until reclaimed |
| the run | scratch, runtime bookkeeping, events, `pipeline-state.json`, orchestrator pools | the run, then kept as evidence for seven days |

Under `$ZBUILD_DATA_ROOT` (default `~/.zbuild`): `repos/<owner>/<repo>/issues/<N>/` (or `goals/<goal_hash>/`) holds `worktree/`, `artifacts/` and `runs/<run_id>/`. `<owner>/<repo>` comes from the origin remote, never the local folder's name (a clone with none is `local/<dirname>`). The path is the keying: a reclaimer deletes a folder and the scope follows from where it sits. Identity (repository, issue or goal, goal hash) is worked out once, in one module that does nothing else.

### §2 — One worktree per issue, owned by the engine

The engine acquires the issue's worktree; no stage decides which tree it works in. The tree leaves `legacy-DoNotUse/` out (sparse checkout in the worktree's own git config; the main checkout is never made sparse); a failure to do so warns and goes on. The engine sets the run's branch and starting commit when the run starts, before any stage runs, and hands them to every stage as `ZBUILD_RUN_BRANCH`, `ZBUILD_RUN_START_COMMIT` and `ZBUILD_RUN_UNTRACKED_AT_START`. The branch is `ZBUILD_WORKSPACE_BRANCH`, else the repository's `.zbuild/branch`, else the template's `branch:`, else `zbuild/{key}`. It refuses a missing git, a repository mid-rebase, merge or bisect, or an operator checkout with uncommitted changes (`ZBUILD_ALLOW_DIRTY=1` overrides).

### §3 — Earlier work is kept in git

Git is the store, and every run pushes to it, local and CI alike; the folder is the working copy (ADR-021 §7).

### §4 — One issue, one run at a time

A run takes an exclusive lock on its issue before entering the worktree, and refuses if another run on this machine holds it; across machines the claim decides (ADR-005). A run without an issue is keyed by its goal.

### §5 — A host-wide run cap, off unless set

`ZBUILD_MAX_CONCURRENT_RUNS=N` caps the live runs on the host; a run past it is refused, naming the runs it waits on, and runs no stage. A slot whose process is gone is reaped first. Unset, the cap does nothing.

### §6 — Locks

A critical section or a concurrent write to a shared resource is serialised with `flock`, never with timing. Independent resources use separate lock files.

### §7 — Reclaiming

`zbuild cleanup` reclaims worktrees, job folders and temp folders. It never touches a run in progress, the current run, a resumable interrupted run, a run inside its seven-day window, or a tree whose issue lock is held. It examines every issue and goal tree folder, whether git still lists it or not.

## Why

Keying a tree by run while its branch is keyed by issue makes two runs fight over one branch; a path that says its lifetime needs no registry to clean up.

## Enforced by

- §1 → `tests/unit/identity-lib-test.sh`; `tests/unit/goal-identity-test.sh`; `tests/unit/worktree-location-test.sh`
- §2 → `tests/unit/worktree-sparse-legacy-test.sh`; `tests/unit/worktree-sparse-hardening-test.sh`; `tests/integration/worktree-ownership-test.sh`
- §3 → `tests/unit/prior-work-reuse-contract-test.sh`
- §4 → `tests/unit/issue-lock-test.sh`; `tests/integration/claim-refusal-test.sh` [F2]
- §5 → `tests/unit/run-cap-test.sh` [#1932/SPEC-1], [#1932/SPEC-2], [#1932/SPEC-3], [#1932/SPEC-4], [#1932/SPEC-5], [#1932/SPEC-6]; `tests/integration/run-cap-runner-test.sh`
- §6 → `tests/integration/state-collision-guard-test.sh`
- §7 → `tests/unit/cleanup-state-dirs-reclaim-test.sh`; `tests/unit/cleanup-worktrees-test.sh`; `tests/unit/cleanup-forgotten-trees-test.sh`
