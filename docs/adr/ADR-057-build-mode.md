# ADR-057 — Build mode, and how zBuild delivers its own changes

**Status:** Live

## Decision

### §1 — A run does not execute the code it changes

The pipeline runs the engine installed from `main` (ADR-023 §2). So whether a run can test its own change is never the question; CI does that. The engine reports a run that grades itself (one whose change touches the code that reads stage outputs), and it reads those readers from a snapshot that tracks the tree as build changes it.

### §2 — The Build Mode field

Each issue's Build Mode is decided by the first gate that matches, and every value but `Dogfood` names its gate in one line of the issue body:

1. **Design Decision needed** — the work needs a decision no run can make: a conflict between ADRs, a vocabulary, a contract's shape.
2. **By-hand** — the diff touches `.github/workflows/`, which the run's token cannot push.
3. **Dogfood** — everything else, the default.

A blank field means not yet triaged.

### §3 — zBuild's own PR is delivered by a job of its own

In CI the building run records what it would do (merge or open) and keeps its claim; a deliver job, with a token minted for it, carries it out with the deliver template (ADR-069 §9), and refuses when the branch on origin is ahead of the commit the run tested.

## Why

A decision a run would have to invent should be made by a person first; a token that cannot push a file should not be asked to.

## Amendment 2026-11-29 — origin's tip is the branch's own ref

Origin's tip is the branch's own ref (`refs/heads/<branch>`) only, never another ref whose name ends the same (`git ls-remote` matches by the end of a name). `zbuild_push_reconcile` is bound by this: it reads the tip from the line whose ref is exactly `refs/heads/<branch>`, and no such line means the branch is absent.

## Enforced by

- §1 → `tests/unit/runner-contract-lib-seam-test.sh` SPEC-1, SPEC-3; `tests/integration/self-host-snapshot-tracks-tree-test.sh`
- §2 → applied in triage; no code reads the field. `tests/unit/runner-contract-lib-seam-test.sh` SPEC-6
- §3 → `tests/unit/claim-held-for-delivery-test.sh` HD1, HD2; `tests/unit/deliver-template-test.sh` DT1; `tests/integration/deliver-job-workflow-test.sh`; `tests/unit/pr-handoff-test.sh`
- Amendment 2026-11-29 → `tests/unit/git-remote-push-reconcile-test.sh`
