# ADR-002 — The frozen legacy tree

**Status:** Live

zBuild began as a plain copy (no git history) of an upstream project that is being retired. That copy is kept frozen, only so KEEPERS citations resolve, and shrinks to nothing as its keepers are replaced.

## Decision

### §1 — Where it lives, and that it cannot run

The tree lives at `legacy-DoNotUse/`; nothing at the repository root is named `legacy`. It holds `FROZEN.md` and a sentinel, `legacy-DoNotUse/.shipwright-disabled`, and one line of `legacy-DoNotUse/scripts/sw` checks the sentinel and refuses to run while it exists. That line is the only edit ever made to a file in the tree.

### §2 — Pruning is `git rm` only

When a keeper's replacement lands, its legacy source is `git rm`'d in the same PR. Nothing else is written: no tombstone, no `migrated/` directory. What a maintainer needs to know about the replacement is written where it belongs (the plugin's README, an ADR, `docs/ARCHITECTURE.md`) as a plain statement about our code.

### §3 — The tree is not zBuild code

No test reads it, issue worktrees leave all of it out, build may never write it, and no live file outside the tree, `docs/audits/` and `CHANGELOG.md` names the old path. `CHANGELOG.md` quotes issue and PR titles as they were written.

## Why

A frozen copy that looks alive gets read and run as if it were ours.

## Enforced by

- §1 → `.github/workflows/test.yml` (the Smoke job's "Legacy sentinel" step); `tests/unit/legacy-donotuse-guard-test.sh` [ADR-002/PATH]
- §2 → `tests/unit/legacy-donotuse-guard-test.sh` [ADR-002/NO-TOMB]
- §3 → `tests/unit/legacy-donotuse-guard-test.sh` [ADR-002/NO-REFS] [ADR-002/CHANGELOG]; `tests/unit/no-test-reads-legacy-test.sh`; `tests/unit/worktree-sparse-legacy-test.sh`; `tests/unit/scope-governance-test.sh`
