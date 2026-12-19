zbuild_push_reconcile reads origin's tip from the exact ref only (ls-remote matches by name suffix)

Implements ADR-057, amendment 2026-11-29 (#2652). That amendment says: "Origin's tip is the branch's own ref only, never another whose name ends the same (`ls-remote` matches by the end of a name)."

## Problem

`zbuild_push_reconcile` in `scripts/lib/git-remote.sh` reads origin's tip from the first line `git ls-remote origin <branch>` prints. `ls-remote` matches a pattern against the end of each ref name, so a ref such as `refs/heads/a/refs/heads/<branch>` also matches. Because it sorts first, it is read as origin's tip.

Found in the #2652 review (PR #2661, round 10). There, the delivery check (`plugins/agent/pr-delivery`, `_pr_stage_run_inner`) and the hand-off step (`scripts/lib/ci-handoff.sh`, `zb_ci_handoff`) were fixed to read the exact ref. `zbuild_push_reconcile` was left alone, because #2652 keeps local runs unchanged.

## Effect

If a decoy ref sits at the local tip, reconcile reports "up to date" and skips a push it needed. In a delivery run, the checks that run first read the exact ref, and both a merge (`--match-head-commit`) and a PR whose head is not the tested commit are refused. So the worst case there is a failed delivery, not a wrong merge. Local runs have no such checks in front of reconcile.

## Required

- R1: `zbuild_push_reconcile` reads origin's tip only from the line whose ref is exactly `refs/heads/<branch>`, with no decoy before or after it.

- R2: the test (`tests/unit/git-remote-push-reconcile-test.sh`) uses real git with a bare origin holding two decoy refs, one sorting before the branch's ref and one after. It fails on the current first-line read and on a last-line read.

- R3: ADR-057's amendment names this reader too, and its Enforced by section names the test.

## Scope

`scripts/lib/git-remote.sh` (`zbuild_push_reconcile`), `tests/unit/git-remote-push-reconcile-test.sh`, `docs/adr/ADR-057-build-mode-criteria.md`.
