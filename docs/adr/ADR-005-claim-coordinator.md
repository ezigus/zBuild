# ADR-005: Claim Coordinator Plugin

**Status:** Accepted
**Date:** 2026-05-24
**Amended:** 2026-11-29 (#2663: one claim for the whole CI run — a run that hands its PR off keeps it, the deliver job takes it as its own, post-run clears it; a local-file claim with no folder fails); 2026-11-29 (#2652: a CI delivery run claims locally, ADR-057 — replaced by #2663); 2026-11-28 (#2534: two claims at once — each writes a holder record, the first by GitHub's time wins, the loser says it did not start; its own window setting; release removes the record); 2026-11-26 (#2616: the coordinator owns a claim's age and its takeover; GitHub's clock; the old comment marked); 2026-11-21 (#1764: the engine claims and releases; one shared label; holder in the run-status comment)

## Context

The legacy code uses GitHub labels as the cross-machine claim mechanism: each daemon adds `claimed:<machine>` to an issue when picking it up. This is elegant (no SDK, no central coordinator, operators can pause/redirect from the web UI) but has a real TOCTOU window: between `gh issue edit --add-label` and the verification re-read (`legacy-DoNotUse/scripts/lib/daemon-state.sh:602-720`), two daemons can both add their labels and both end up "claiming" the same issue.

Backoff + re-verify mitigates but doesn't eliminate. The race gets worse as the fleet grows.

Three options for zBuild:
- **(A) Real TTL leases.** Lease file or KV with `holder`, `acquired_at`, `ttl_sec`, heartbeat thread. ~200–400 LoC. Production-grade.
- **(B) Dashboard as hard dependency.** Multi-machine mode requires the dashboard process (which already serializes). Cheap but constrains deployment.
- **(C) Document and accept.** Keep current scheme; advise single-machine for now.

The user's decision (KEEPERS §M) was a fourth option: **keep the current scheme as default, but architect it as a plugin so the better solution drops in later.**

## Decision

Cross-machine claim coordination is a `kind: claim-coordinator` plugin, so another tracker (JIRA, a lease
store) can replace GitHub by providing its own coordinator. The engine's side is `core/claim/claim.sh`; it
knows the hooks, never what a claim is made of.

### §1 — Engine claim lifecycle (amended 2026-11-21, #1764)

- A run with an issue calls the coordinator's `claim` hook **after** the one-machine admission lock
  (`core/state/issue-lock.sh`, ADR-059 §4) and **before** its tree, its branch and its first stage. The lock
  refuses first: a second run of an issue on the same machine never reaches the coordinator.
- A run with no issue (a goal run) makes no claim and calls no coordinator hook.
- **Refused** (another run holds the claim): the run exits non-zero, dispatches no stage, emits
  `pipeline.refused.claimed` with the holder, and prints the holder exactly as written (no escape in it is
  interpreted).
- **Released** through the coordinator's `release` hook on every way out of a run that holds the claim: a
  pass, a stage failure, a TERM or INT mid-run, a failure before the stages, and a TERM that lands while the
  claim itself is being taken. From the claim until the run's own EXIT trap is set, a small EXIT trap
  releases it; a signal in that span is held until the claim is recorded and then ends the run through
  that trap. A second TERM during teardown does not stop the release.
- The engine does not check, before each stage, that it still holds the claim.

### §2 — One shared label; the holder in the run-status comment

- The default coordinator's claim is one label, `zbuild:claimed`, the same for a laptop run and a CI run *(amended 2026-11-29, #2663, replacing #2652's local claim: a CI run is one claim across its jobs — the run that hands its PR off keeps it, and the deliver job takes it as its own — ADR-057)* —
  no machine name in it.
- Who holds it is written in the holder's run-status comment (ADR-064): a run that has the claim emits
  `pipeline.claim.acquired holder=<holder>`, and the comment's header carries
  `<!-- zbuild-holder: <holder> -->` while the run is running *(or delivering, #2663: while its claim is held for the deliver job — ADR-064)*. A run that has no claim, or has finished,
  names no holder. The holder is the CI run's
  URL in CI, and `run_id=<id> machine=<host>` elsewhere.
- A refused run reads the holder from the newest run-status comment that names one, and only from comments
  the CI bot or a repository owner, member or collaborator posted: an outside commenter cannot name the
  holder. A finished run's comment names none, so the holder named is a run still going, or one that died
  without finishing (which left the label too). A newer comment naming none — a refused or skipped run's —
  does not hide it. When no comment names one (e.g. the holder posts none: `ZBUILD_STATUS_COMMENT=0`), the
  holder is unknown.
- The coordinator's hook events (`plugin.claim.*`, `plugin.release.*`) carry no stage.

### §3 — Graceful degradation

The claim is advisory across machines; this machine's admission lock still serialises runs here.

- No coordinator installed, a coordinator that fails, or one that makes no claim (`skipped`, e.g.
  `NO_GITHUB=true`): the run goes on unclaimed and emits `pipeline.claim.skipped` with the reason.
  The one exception (amended 2026-11-28, #2534): a coordinator that answers it cannot tell whether
  another run claimed first (`cannot_tell`, §5) refuses the run.
- An answer the engine cannot read is a refusal: a claim may be there.
- A release that fails emits `pipeline.claim.release_failed` and never changes the run's exit status; the
  coordinator says on stderr how to clear the claim by hand.

### §3 (amended 2026-11-24, #2533) — Heartbeat and cross-machine staleness

- **§3a Heartbeat interval.** While a run holds the claim, the run-status sidecar flushes a fresh body
  to GitHub every `ZBUILD_CLAIM_HEARTBEAT_S` seconds (default 600) even when no new stage events have
  arrived. The first visible line of a running body is `still running — <ISO8601> — now: <stage>` (or
  without the stage suffix when no stage is active), updated on every flush.
- **§3b Staleness threshold.** A cross-machine claim is stale when GitHub last saw it alive
  `ZBUILD_CLAIM_STALE_S` or more seconds ago (default 1800). Its time is GitHub's, never a machine's
  (`claim_age_v`, the coordinator's `lib/takeover.sh` since #2616): the later of the holder's run-status comment's last
  edit (`updated_at` — the heartbeat edits it; the comment is the trusted one whose holder line names
  the holder) and the `zbuild:claimed` label's last added time. `ZBUILD_CLAIM_STALE_S` and
  `ZBUILD_CLAIM_HEARTBEAT_S` are set with `:=` (assign-if-unset) in `core/claim/claim.sh`; a value that
  is not a number, or a heartbeat of 0, is its default, and a stale time under two heartbeats is raised
  to two heartbeats (a live run is never stale between two of them). The age compares GitHub's times
  only: now is the `Date` of GitHub's reply (amended 2026-11-26, #2616).
- **§3c Always claimed; a claim with no heartbeat.** A run that posts no run-status comment says its
  claim has no heartbeat (`zbuild_claim_heartbeat_say`), and is aged from its label's added time. A
  read of either time that fails, no repository to read from (`GITHUB_REPOSITORY`, else the run's own
  origin — the coordinator's), or neither time existing, refuses (fail closed): never the label's
  time alone because the comments could not be read.
- **§3d Stale takeover.** A stale claim: a note "took over a stale claim from `<holder>` — by
  `<this run>`" is posted; then the trusted takeover notes for that holder posted at or after the
  claim's time, and within the takeover's own window (four `ZBUILD_STATUS_COMMENT_GH_TIMEOUT`s), are read
  back (`claim_takeover_first_v`) — a note left by a run killed before it deleted it blocks a takeover
  for that window only. Only the run whose note is first (GitHub's
  `created_at`, then id) releases the claim and takes it — once per call chain
  (`_ZBUILD_CLAIM_RETRIED`) — saying so (`pipeline.claim.taken_over`, and a line). A run that does not
  go on deletes its note and refuses: another run's note came first (named), the notes could not be
  read back, or the release failed (`pipeline.claim.takeover_failed`, `reason=release_failed`). A note
  that cannot be posted, or one GitHub's reply gives no id for (it could not be deleted), refuses.
- **§3e Lazy load.** *(Amended 2026-11-26, #2616.)* The coordinator's takeover hook loads its `lib/takeover.sh` only for a
  cross-machine claim it was refused; a library that is absent or cannot be loaded refuses, saying so.

### §5 — Two claims at once: the first wins (amended 2026-11-28, #2534)

GitHub's label add does not check that the label is absent, so two runs that read the issue at the same
moment both add it. On the `gh` backend a claim therefore writes its own holder record after adding the
label, synchronously: a comment `concurrent claim by \`<holder>\`` (the holder as in §1). Reading the
holder records back is the claim's re-read; it does not read the issue's labels again.

- **First.** One read of the issue's comments (every page) finds both the winner and the run's own
  record. Only records by the CI bot or by a repository owner, member or collaborator count. "First" is
  GitHub's time for each record (`created_at`), then the lower id for records in the same second; a
  machine's clock is never used, nor the order GitHub lists the comments in. A run won when the first
  record is its own, by id (two runs may name the same holder).
- **The window.** Another run's record counts only when GitHub timed it no more than
  `ZBUILD_CLAIM_RACE_WINDOW_S` seconds before this run's (default 120; a value that is not a number of
  seconds is the default). It is its own setting, not worked out from another.
- **The winner** (`{"acquired": true}`) keeps its record while it runs; its release removes it with the
  label, so a claim made soon after never counts it. A record the release cannot remove is said on
  stderr; the release stands.
- **The loser** (`{"acquired": false, "holder": "<winner>", "race_lost": true}`) leaves the label, which
  the winner holds, and rewrites its record to `not started — concurrent claim: \`<winner>\` was first`.
  A record it cannot rewrite is removed instead; one it can neither rewrite nor remove is said on stderr.
  The engine (`zbuild_claim_acquire`) refuses the run at once, naming the winner, and never tries a stale
  takeover for it; the run is refused before it starts (`pipeline.refused.claimed`), so its end words are
  "did not start: another run is working on this issue" (`run_end_reason`, `run_end_words`).
- **No time: the run does not start.** If GitHub's reply to the post gives no time, which claim was first
  cannot be told. The claim is taken back (the record, found by the one read when the reply gave no id
  either, and the label are removed) and the coordinator answers `{"acquired": false, "cannot_tell":
  "<why>"}`. The engine refuses the run before its first stage (`pipeline.refused.claimed` with `why`);
  it does not go on unclaimed, and its end words are "did not start: it could not tell whether another
  run had claimed this issue first".
- **GitHub unreachable.** A record that cannot be posted, or records that cannot be read back, takes the
  claim back the same way, and the coordinator answers a backend error: the run goes on unclaimed, as for
  any coordinator failure (§1).
- **The local-fs store** checks and adds under one lock, so a race on it has one winner already.
- **Known limits (accepted).** If each run reads the records back before the other's is visible, both
  proceed. A run that dies without releasing leaves its record: a claim made within the window after it
  is refused, as if that run had claimed first. A claim taken back removes the shared label even when
  another run that claimed at the same moment holds it. A run whose account is not trusted (not the CI
  bot, an owner, member or collaborator) never sees its own record, so its claim always proceeds.

### §4 — Finding and calling the coordinator

- The coordinator is the claim-coordinator plugin found under the plugins root
  (`${ZBUILD_PLUGINS_ROOT:-<engine>/plugins}`), the one root every other plugin is found under. Choosing
  between several coordinators is not built; one is installed (`github-labels`).
- The engine calls it only through `plugin_hook_call`; nothing under `core/` calls `gh` for the claim.

### Contract

Every `claim-coordinator` plugin declares these hooks in its manifest (the default plugin's functions are
`claim_coordinator_<verb>`):

```bash
claim <issue_id>   → stdout JSON: {"acquired": true}
                                | {"acquired": false, "holder": "<who>"}
                                | {"acquired": false, "skipped": "<why no claim was attempted>"}
                     rc 0 answered, 1 backend error, 2 usage error
release <issue_id> → rc 0 released, non-zero failed
heartbeat <issue_id> → rc 0 (the default plugin's labels do not expire; staleness is #2533)
list_claims        → stdout JSON: [{"issue": N, "holder": "...", "acquired_at": ...}]
```

### Default plugin: `plugins/claim-coordinator/github-labels/`

- `claim`: read the issue's labels; `zbuild:claimed` there → refused, with the holder and, on stderr, how to
  clear a claim whose run is gone (remove the label). Otherwise add it. A repository that does not define
  the label gets it (`gh label create --force`) when the add fails with "not found", and the add is tried
  once more. An add that fails is checked by reading the labels once more: the issue was clear when read,
  so a label there now is this run's claim, and is released on exit.
- Every label call names the repository (`--repo`, the same slug the holder reader uses).
- `release`: remove the label; on failure, say on stderr to remove it by hand.
- Every `gh` call runs under the run-status comment's watchdog (`rsc_gh`,
  `ZBUILD_STATUS_COMMENT_GH_TIMEOUT`), so a hung `gh` cannot hold up a run's exit.
- **Two claims at once on GitHub** (§5): after adding the label, the run posts its holder record and reads
  every record back once; the first by GitHub's time wins. `release` removes the record with the label. The
  local-fs test store adds under `flock` and already has one winner; that says nothing about GitHub.

### Future plugin: `plugins/claim-coordinator/ttl-leases/`

Section L wishlist item. Behavior:
- Lease file at `~/.zbuild/leases/<issue>.json` (or shared KV in cluster deployments).
- `claim`: write-if-absent with `flock`; record `{holder, acquired_at, ttl_sec, generation}`.
- `heartbeat`: refresh `acquired_at` with `flock`; bump generation if needed.
- `release`: delete lease file.
- `list_claims`: read all `~/.zbuild/leases/*.json`.

No TOCTOU window — `flock` provides atomicity.

### Future plugin: `plugins/claim-coordinator/dashboard/`

Section L wishlist item. Routes all claim operations through an optional dashboard process that serializes them in-memory. Useful for teams already running the dashboard.

## Consequences

**Good:**
- One label any run on any machine can see; the run-status comment already on every issue names the holder.
- A coordinator for another tracker drops in without an engine change.
- A run is never blocked by GitHub being down: the claim degrades to "unclaimed", visibly.

**Bad:**
- Two runs claiming at the same moment on GitHub: one wins (§5), except when each reads the records back before the other's is visible.
- A run that dies without reaching an exit path leaves the label; until #2533 a person removes it.
- A cancelled GitHub Actions job leaves the label too: the runner sends INT, then TERM, then KILL a few
  seconds later, and the KILL can land while the always-run stages and persist are still running in the exit
  trap — before the release, which comes after them so that persist keeps the run's work. Clear it as after a
  crash: remove the `zbuild:claimed` label from the issue (until #2533).
- Plugin contract for `claim-coordinator` is wider than other kinds (4 hooks). Accepted.

## Implementation Notes (Phase 0.5 — issue #291)

| Item | Status | PR / Notes |
|------|--------|------------|
| `kind: claim-coordinator` plugin kind in registry | Implemented | #320 (feat #308, 2026-05-26) |
| `plugins/claim-coordinator/github-labels/` default coordinator | Implemented | #320; all 4 entry points (`claim`, `release`, `heartbeat`, `list_claims`) |
| `flock` timeout + exclusivity self-test in `init` | Implemented | PR #320 review commit (`862bfc0`) |
| `tests/e2e/claim-race-test.sh` race coverage | Implemented | #320; rewritten in #1764 for the shared label (the local-fs store only) |
| The engine claims before the first stage and releases on exit | Implemented | #1764 (`core/claim/claim.sh`, `core/pipeline/runner.sh`) |
| Heartbeat and stale takeover | Deferred | #2533 |
| Two runs claiming at the same moment | Implemented | #2534 (§5: a holder record each, the first by GitHub's time wins) |
| TOCTOU window documented in plugin README | Implemented | `plugins/claim-coordinator/github-labels/README.md` |
| `plugins/claim-coordinator/ttl-leases/` (no TOCTOU) | Deferred → Phase 1 | KEEPERS.md §L item 10 |
| `plugins/claim-coordinator/dashboard/` variant | Deferred → Phase 1 | KEEPERS.md §L item 11 |

## Amendment 2026-11-23 (#2586) — §3: a reply that says acquired is believed

A claim hook whose reply says `"acquired": true` holds the claim, whatever the hook's exit status. An interrupt can cut the engine's wait for the hook short after the label went on, so the status reads non-zero while the reply is right; before this, the run counted the claim as skipped and never released it (C7 in `tests/integration/claim-release-on-exit-test.sh`, failing in CI and in #2532 run 45017980554). A non-zero status with any other reply is still a skipped claim.

## Amendment 2026-11-23 (#2589) — §1 §3: the claim label is always cleared; a rejected login stops the run

- **The claim label is cleared in three layers.**
  1. **The run releases it on every way out,** as before.
  2. **CI's clean-up job removes it when the run did not.** It runs whatever the pipeline's result, with its own token, and removes `zbuild:claimed` when the run's events say it took the claim and never released it (`rsc_claim_left`: acquired, and no completed release hook), or when the issue's newest run-status comment still names this run as the holder (`rsc_claim_cleanup`). It runs before the comment is finalized, and it never touches another run's claim. #2532 run 45102665787 left the label because its own release failed after GitHub revoked its token.
  3. **The next run on the same machine clears that machine's own stale claim.** A local holder is `run_id=<id> machine=<machine> pid=<runner pid>`.
     - If the refusing holder is another run on this machine whose pid is gone (`kill -0`), the label is removed and the claim taken again, once, and it says so (`pipeline.claim.stale_cleared`).
     - If the holder is this very run (a resume after a crash keeps its run id), the claim is this run's again.
     - A claim held by another machine, by CI, by a live process, or written before holders carried a pid is never touched; that stays with #2533.
     - A refused run's message gives the command that clears a label by hand.
  - **When CI's clean-up uses which signal:** the run's own record (`claim_left`) decides. The holder in the status comment is used only when the run left no record *(or held the claim for delivery, #2663)*, so a run that reported its release is trusted.
- **A run whose GitHub login is rejected stops at once and says so.** Two GitHub calls in a row refused with "Bad credentials" or HTTP 401 leave a marker (`rsc_gh`). Two, so a single short-lived 401 does not end a long run, and a call that works in between starts the count again. The marker is cleared when a run starts, so a resume, its token since fixed, is not stopped by it. The status sidecar then stops the run once. The run ends with the word `github_login_rejected`, with the plain words "GitHub no longer accepts this run's login", releasing what it holds on its way out. Before, the run went on for two more rounds with its status comment frozen. This works where the status sidecar runs (the run-status comment is on). A run with it off is not stopped by the engine's other GitHub calls, and its clean-up still covers the label.

## Amendment 2026-11-26 (#2616) — §3: the coordinator owns the age and the takeover

- **§3f The coordinator owns it.** Whether a claim another machine holds is stale, and taking it over, is the claim coordinator's: its `takeover` hook (`claim_coordinator_takeover <issue> <holder> <by> <stale_s> <state_dir>`), answering `{"taken_over":true,"claimed":true,"age_s":N}` once it has released the stale claim and claimed it again for this run, or `{"taken_over":false[,"failed":"<why>"]}`. The github-labels coordinator holds its library, `plugins/claim-coordinator/github-labels/lib/takeover.sh` (moved from `scripts/lib/claim-takeover.sh`); another coordinator keeps its own beside its claim. The engine holds the stale threshold (§3b), emits `pipeline.claim.taken_over` / `pipeline.claim.takeover_failed` from the answer, and holds the claim; it holds no GitHub claim code. A coordinator with no takeover hook refuses a held claim, saying so.
- **§3b on GitHub's clock.** "Now" is the `Date` of GitHub's reply to a read of the repository (`claim_github_now_v`), so the age compares GitHub's times only; a time that cannot be read refuses. This supersedes §3b's "only this machine's now is compared with them".
- **§3d the old holder's comment is marked**, once the claim is this run's again (a run that claimed it in between keeps it, and nothing is marked or said taken over; claiming again failing on the coordinator's store is said as such, `failed: reclaim_failed`). The old holder's run-status comment has its `still running — …` line and its holder line replaced by `taken over — <when, UTC> — by <this run>` (`claim_takeover_mark_old`), so no refusal names the old run; one that cannot be marked is said, and the takeover stands. GitHub's `Date` is read in the C locale. The mark does not last if the old run wakes: its own status comment re-renders the body, and it is not told it lost the claim (#2533's, unchanged).

## Amendment 2026-11-29 (#2663) — §1 §2 §3: one claim for the whole CI run

- **§2: in CI the holder is the Actions run's URL, which every job of the run shares, and a re-run too.** Only the deliver job (`ZBUILD_PR_DELIVER`) takes a label held by its own run's URL as its own, as a resumed local run does with its own id (`_zbuild_claim_own_v`); any other job, a re-run of the pipeline job included, is judged as any run. Another run's URL is refused as before.
- **§1: a CI run whose pr stage handed delivery off keeps its claim when it ends, and so does the deliver job that took it as its own** (one it had to make fresh it releases). The engine skips the release and records `pipeline.claim.held_for_delivery`. `rsc_claim_left` reports the claim as `held`, and post-run alone releases it, through the coordinator's release (the label and the run's claim note, §5): only while the issue's newest run-status comment naming a holder names this run (`rsc_claim_cleanup`), saying so when it does not.
- **§3: the local-file claim (`local-fs`, for tests) with no `ZBUILD_CLAIM_STORE` set fails.** Its message names the setting, and it writes no file; before, it carried on with an empty path and wrote `.lock` where it ran.

## Enforced by

- §1 §2 §3 amendment 2026-11-29 (#2663: one claim for the whole CI run) → `tests/unit/claim-held-for-delivery-test.sh` HD1 (a CI holder that is this run's own URL, read through the real coordinator; another run refused), HD2 (held on a hand-off and in the deliver job), HD5 (the holder line kept while delivering), HD3 (released otherwise), HD4 (`held`), HD6 (a local-file claim with no folder fails and writes nothing), HD7 (post-run's own step: a held claim released through the coordinator only while the newest comment naming a holder names this run), HD9 (the deliver job has no local-file claim); `tests/unit/claim-cleanup-test.sh` CL6 (amended); `tests/integration/deliver-job-workflow-test.sh` DJ3 (amended: the deliver step has no local claim)

- §5 amendment 2026-11-28 (#2534: two claims at once):
  - §5 the first claim wins; the loser keeps the label, says it did not start and who was first; same second → the lower id → `plugins/claim-coordinator/github-labels/tests/claim-race-unit-test.sh` [#2534/SPEC-1], [#2534/SPEC-3]
  - §5 the release removes the record → `plugins/claim-coordinator/github-labels/tests/claim-race-unit-test.sh` [#2534/SPEC-2]
  - §5 a reply with no time takes the claim back and the run does not start (§1's exception) → `plugins/claim-coordinator/github-labels/tests/claim-race-unit-test.sh` [#2534/SPEC-4]; `tests/integration/claim-refusal-test.sh` [#2534/SPEC-4] (F3, through the runner: no stage, the refusal and the end words say why)
  - §5 the window, its setting and its default → `plugins/claim-coordinator/github-labels/tests/claim-race-unit-test.sh` [#2534/SPEC-5]
  - §5 no labels re-read; one read of the records, every page, finds the winner and the run's own; the engine refuses a lost race at once, with no takeover (the calls GitHub gets, in order) → `plugins/claim-coordinator/github-labels/tests/claim-race-unit-test.sh` [#2534/SPEC-6], [#2534/SPEC-7]
  - §5 GitHub's time before the id, whatever order the comments are listed in; exactly one of two runs that both read after both posted proceeds → `plugins/claim-coordinator/github-labels/tests/claim-race-unit-test.sh` [#2534/SPEC-1], [#2534/SPEC-3] ("both runs read after both posted", "the order GitHub lists the notes in does not decide")
  - §5 only trusted records count, an owner's as the CI bot's; a record that cannot be rewritten or removed → `plugins/claim-coordinator/github-labels/tests/claim-race-unit-test.sh` ("two local runs at once, posting as the repository's owner", "a note by someone else does not count", "a note that cannot be changed or removed")
  - §5 a refused run's end words say it did not start → `tests/integration/claim-refusal-test.sh` [#2534/SPEC-1]

- §3 amendment 2026-11-26 (#2616: the coordinator owns the takeover; GitHub's clock; the old comment marked) → `tests/unit/claim-takeover-real-test.sh` TR13 (GitHub's clock), TR14 (the old comment marked), TR15 (the hook and its library are the coordinator's), TR16 (any locale, the mark's time UTC), TR17 (claimed again before the mark), TR18 (no takeover hook: refused), TR19 (a mark that fails: the takeover stands), TR20 (claiming again failing is said as such), TR1–TR12 (through the real coordinator)

- §3 amendment 2026-11-24 (#2533: heartbeat interval, staleness threshold, stale takeover, label-added fallback):
  - §3a heartbeat interval default (600 s) → `tests/unit/claim-heartbeat-stale-test.sh` DSHBT-7
  - §3b staleness threshold default (1800 s) → `tests/unit/claim-heartbeat-stale-test.sh` DSHBT-8; a value that is not a number → `tests/unit/claim-takeover-real-test.sh` TR9, `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-18
  - §3b fresh claim refused, named, with its age → `tests/unit/claim-takeover-real-test.sh` TR1 (DSHBT-3)
  - §3b GitHub's time of the holder's comment, found by its holder line → `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-17
  - §3b the later of the comment and the label → `tests/unit/claim-takeover-real-test.sh` TR7 (DSHBT-5)
  - §3c no heartbeat said; a failed read, no repository refuse → `tests/unit/claim-takeover-real-test.sh` TR10, TR6, TR8
  - §3d stale takeover, the note, said → `tests/unit/claim-takeover-real-test.sh` TR2 (DSHBT-4)
  - §3d the first note since the claim's time and within the window wins; an older, untrusted or expired one does not; the loser deletes its note → `tests/unit/claim-takeover-real-test.sh` TR3
  - §3b a stale time under two heartbeats is raised; a heartbeat of 0 is the default → `tests/unit/claim-takeover-real-test.sh` TR9b, `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-18
  - §3d a release that fails after the note; a note that cannot be posted → `tests/unit/claim-takeover-real-test.sh` TR4, TR11 (DSHBT-15), TR12
  - §3e a library that cannot be loaded → `tests/unit/claim-takeover-real-test.sh` TR5 (DSHBT-16)
  - §3 same-machine dead-pid path and an unclaimed issue never reach the takeover → `tests/unit/claim-heartbeat-stale-test.sh` DSHBT-6, DSHBT-12

- §1 §3 amendment 2026-11-23 (#2589: the label always cleared; a rejected login stops the run) → `tests/unit/claim-cleanup-test.sh` CL1–CL8; `tests/unit/claim-acquire-release-test.sh` S1–S4; `tests/integration/claim-release-on-exit-test.sh` C8, C9; `tests/integration/claim-holder-status-comment-test.sh` H1 (the holder carries the pid); `plugins/claim-coordinator/github-labels/tests/claim-coordinator-unit-test.sh` (the refusal gives the command)

- §3 amendment 2026-11-23 (#2586: an acquired reply is believed) → `tests/unit/claim-acquire-release-test.sh` ("an acquired reply with a bad status → the claim is held … and released at the end")

- §1 claim after the admission lock, before the first stage →
  `tests/integration/claim-release-on-exit-test.sh` [C1] (the label is on the issue when the first stage
  runs), [C4] (the claim hook has run when the first stage starts);
  `tests/integration/claim-refusal-test.sh` [F2] (a second run on this machine is refused by the lock and
  never calls the coordinator)
- §1 no issue, no claim → `tests/integration/claim-release-on-exit-test.sh` [C5];
  `tests/unit/claim-acquire-release-test.sh` "a run with no issue makes no claim"
- §1 refused → `tests/integration/claim-refusal-test.sh` [F1] (non-zero, no stage, `pipeline.refused.claimed`
  with the holder, the holder printed as written)
- §1 released on every way out → `tests/integration/claim-release-on-exit-test.sh` [C1] pass, [C2] stage
  failure, [C3] TERM mid-stage, [C4] the release hook on exit, [C6] a failure before the stages, [C7] a TERM
  while the claim is taken; `tests/unit/plugin-hook-call-signal-rc-test.sh` (a signal held during the claim
  leaves the hook's own answer); `tests/integration/teardown-repeat-signal-test.sh` [T6] (a second TERM during
  teardown)
- §2 one shared label, no machine name → `plugins/claim-coordinator/github-labels/tests/claim-coordinator-unit-test.sh`
  (local-fs and gh: the issue carries exactly `zbuild:claimed`)
- §2 the holder written only by a run that has the claim →
  `plugins/claim-coordinator/github-labels/tests/claim-holder-reader-unit-test.sh` (the writer);
  `tests/integration/claim-holder-status-comment-test.sh` [H1] (the posted comment names it), [H2] (a run
  with no claim names none); `tests/unit/claim-acquire-release-test.sh` (`pipeline.claim.acquired` holder:
  run id and machine, or the CI run's URL)
- §2 the holder read from the newest trusted comment that names one →
  `plugins/claim-coordinator/github-labels/tests/claim-holder-reader-unit-test.sh` (the reader: paginated,
  the CI bot's comment, newer comments naming none do not hide the live holder, a finished run's comment →
  none, an outside commenter cannot name it; the writer: a finished run names none)
- §2 hook events carry no stage → `tests/unit/claim-acquire-release-test.sh` (plugin.claim.*, plugin.release.*)
- §3 graceful degradation → `tests/unit/claim-acquire-release-test.sh` (no coordinator, a failing or
  skipping coordinator → `pipeline.claim.skipped`; an unreadable answer is a refusal; a failed release →
  `pipeline.claim.release_failed`, the caller's status unchanged);
  `plugins/claim-coordinator/github-labels/tests/claim-coordinator-unit-test.sh` (`NO_GITHUB=true` → skipped,
  no gh call)
- §4 one plugins root, through the registry → `tests/unit/claim-acquire-release-test.sh` (a coordinator
  outside the root is not used); `tests/integration/claim-release-on-exit-test.sh` [C4]
- Default plugin → `plugins/claim-coordinator/github-labels/tests/claim-coordinator-unit-test.sh` (the label
  created once when missing; an add GitHub applied whose answer was lost is a claim; every gh call names the
  repository; the refusal and the failed release say how to clear the label; a hung gh is
  stopped by the watchdog); `tests/e2e/claim-race-test.sh` (the local-fs store has one winner)

## References

- [KEEPERS.md §M](../KEEPERS.md#section-m--multi-machine-claim-safety-decided-modular-swap-later) — full decision rationale.
- [KEEPERS.md §L item 10, 11](../KEEPERS.md#section-l--post-stabilization-wishlist) — wishlist for TTL-leases and dashboard variants.
- `legacy-DoNotUse/scripts/lib/daemon-state.sh:602-720` — the legacy label logic (`claimed:<machine>`, backoff, re-read) that the default plugin replaced.
- `legacy-DoNotUse/scripts/lib/fleet-failover.sh` — peer-release pattern, applies to all coordinator implementations.
- [ADR-041 — flock serialization chokepoint](ADR-041-flock-serialization-chokepoint.md) — generalizes this ADR's `flock`-for-atomicity use (and its required-tool justification) into the repo-wide serialization policy.
