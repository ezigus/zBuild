# ADR-005 — Claims: one run of an issue at a time, across machines

**Status:** Live

A claim says, across machines, that a run is working on an issue. Claiming is a `kind: claim-coordinator` plugin, so another tracker can replace GitHub; the engine's side, `core/claim/claim.sh`, knows the hooks, never what a claim is made of. The default coordinator is `plugins/claim-coordinator/github-labels/`.

## Decision

### §1 — When a run claims, and when it releases

- A run with an issue claims after this machine's admission lock and before its tree, its branch and its first stage. A run with no issue makes no claim.
- **Refused:** the run exits non-zero, runs no stage, emits `pipeline.refused.claimed` with the holder, and its end words say it did not start.
- **Released** through the coordinator on every way out of a run that holds the claim, a signal during the claim or a second TERM during teardown included. A release that fails emits `pipeline.claim.release_failed` and never changes the run's exit status.
- A CI run whose pr stage handed delivery off keeps its claim, and the deliver job takes it as its own; post-run releases it then.

### §2 — The label and the holder

- The claim is one label, `zbuild:claimed`, the same for every machine.
- The holder is written in the holder's run-status comment (ADR-064) while it runs: the CI run's URL in CI, else `run_id=<id> machine=<host> pid=<pid>`. A refused run reads it from the newest trusted comment (the CI bot's, an owner's, a member's or a collaborator's) that names one.
- A reply that says `"acquired": true` holds the claim, whatever the hook's exit status.
- A local holder that is this very run, on this machine (a resume after a crash keeps its run id), is this run's own claim, not a refusal; in CI only the deliver job takes its run's claim as its own (§1).

### §3 — Degrading, staleness and takeover

- No coordinator, one that fails, or one that makes no claim (`NO_GITHUB=true`): the run goes on unclaimed (`pipeline.claim.skipped`). An answer the engine cannot read is a refusal.
- While a run holds the claim its status comment is edited every `ZBUILD_CLAIM_HEARTBEAT_S` seconds (default 600). A claim is stale when GitHub last saw it alive `ZBUILD_CLAIM_STALE_S` or more seconds ago (default 1800, at least two heartbeats), on GitHub's clock only: the later of the holder comment's last edit and the label's last added time. A time that cannot be read refuses.
- The coordinator's `takeover` hook takes over a stale claim: it posts a note, and only the run whose note GitHub timed first takes it, then marks the old holder's comment taken over. A run that does not go on deletes its note and refuses.
- The label is cleared in three layers: the run releases it; CI's clean-up job removes it when the run did not; the next run on the same machine clears that machine's claim whose pid is gone.
- Two GitHub calls in a row refused for a bad login stop the run with `github_login_rejected`.

### §4 — Two claims at once: the first wins

On GitHub a claim writes a holder record (a comment) after adding the label. One read of every trusted record finds the first by GitHub's time, then the lower id, within `ZBUILD_CLAIM_RACE_WINDOW_S` (default 120). The winner keeps its record until it releases; the loser rewrites its record to say it did not start, and is refused at once. A post GitHub gives no time for cannot tell who was first: the claim is taken back and the run does not start.

### §5 — The contract

The coordinator is found under the one plugins root and called only through `plugin_hook_call`; nothing under `core/` calls `gh` for a claim. Its hooks: `claim` (answers acquired, a holder, skipped, or cannot tell), `release`, `heartbeat`, `takeover`, `list_claims`.

## Why

Two runs on one issue waste work and fight over its branch; a claim that never clears blocks the issue for good.

## Enforced by

- §1 → `tests/integration/claim-release-on-exit-test.sh` [C1], [C4], [C5]; `tests/integration/claim-refusal-test.sh` [F1], [F2]; `tests/unit/claim-held-for-delivery-test.sh` HD1, HD2
- §2 → `plugins/claim-coordinator/github-labels/tests/claim-holder-reader-unit-test.sh`; `tests/integration/claim-holder-status-comment-test.sh` [H1]; `tests/unit/claim-acquire-release-test.sh`
- §3 → `tests/unit/claim-heartbeat-stale-test.sh`; `tests/unit/claim-takeover-real-test.sh` TR1, TR2, TR3, TR13; `tests/unit/claim-cleanup-test.sh`
- §4 → `plugins/claim-coordinator/github-labels/tests/claim-race-unit-test.sh` [#2534/SPEC-1], [#2534/SPEC-4]; `tests/e2e/claim-race-test.sh`
- §5 → `plugins/claim-coordinator/github-labels/tests/claim-coordinator-unit-test.sh`
