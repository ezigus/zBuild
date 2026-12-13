# ADR-035 — Orchestrator Run-State Isolation (scratch & pool dirs)

**Status:** Accepted (2026-06-15); amended 2026-11-14 (#2541: a process that only reports records no event outside a run; stale per-process event folders are reclaimed)
**Amended:** 2026-08-23 (#141) — pool dirs live at `runs/<run_id>/pool/` under the issue's (or goal's) area, per [ADR-059](ADR-059-issue-vs-run-keying.md) §1. Superseded paths have been removed from this document rather than annotated, so nothing here can be implemented by mistake; this ADR's shared-dir hazard is answered by the issue retention clock
**Amended:** 2026-08-22 — the "pool dirs are intentionally not in the cleanup scanner" decision below is reversed; they now have a reclaimer
**Related:** ADR-024 (subprocess environment isolation), ADR-023 (install isolation), ADR-011 (pluggable orchestrator backends)
**Issue:** #898; the orchestrator analog of #887/#889 (per-run state isolation)

## Context

PR #889 (closes #887) isolated `~/.zbuild/state` to `runs/<run_id>/` so concurrent
`pipeline start` runs — across repos and issues — never share `pipeline-state.json`,
`artifacts/`, or `events.jsonl`. But the **orchestrator's own** working directories
were left shared, run-global:

- **Scratch** — `ZBUILD_ORCH_SCRATCH`, defaulted to a flat `~/.zbuild/state/orch`
  at *source* time in `core/orch/contract.sh` (before `run_id` exists). Work-unit
  temp files (`wu-XXXXXX`) from every run accumulate there.
- **Pool dirs** — created by `plugins/tool/orch-bash-parallel/plugin.sh`, in a
  single flat namespace shared by every run.

Both use unique names (mktemp / `pid`+nanosecond `pool_id`), so there is **no active
filename collision** between concurrent runs — the corruption class #887 fixed does
not recur here. The remaining hazards are (1) shared dirs that cannot be torn down
with a single run, accumulating cruft, and (2) unscoped cleanup/globbing over a
shared namespace — the same shape that made `core-pipeline-strategy-test.sh` flaky
under parallel dogfooding (#897). Surfaced by dogfood `run_id 20260615100734-32729`.

## Decision

Namespace the orchestrator scratch and pool dirs **per run_id**, mirroring #889's
default-only re-root (an explicit override always wins):

1. **Scratch** → `~/.zbuild/state/runs/<run_id>/orch`. The default is computed at
   **use-time** in `_strategy_orch_scratch_dir` (`core/pipeline/strategies/common.sh`),
   not at `contract.sh` source-time, because `ZBUILD_RUN_ID` is only known after the
   runner generates it (exported before any stage dispatch). `contract.sh` no longer
   bakes the flat default. Explicit `ZBUILD_ORCH_SCRATCH` overrides. Because the
   scratch now lives under `runs/<run_id>/`, #889's per-run state teardown reaps it.

2. **Pool dirs** → `runs/<run_id>/pool/zbuild-pool-<pool_id>` under the issue's
   (or goal's) area — see [ADR-059](ADR-059-issue-vs-run-keying.md) §1 for the
   full layout. A pool dir holds live coordination state for a dispatch, so it
   must sit on durable storage inside something a reclaimer can name. In
   `_orch_par_pool_dir` (bash-parallel backend) and `_orch_seq_pool_dir`
   (sequential backend) — both backends are covered. Explicit `ZBUILD_POOL_ROOT`
   overrides. Pool dirs are reaped by `orch_shutdown` (and grouped under
   `zbuild-runs/<run_id>/` so a crashed run's pools are trivially identifiable);
   they are intentionally NOT added to `cleanup.sh`'s single-level
   `ZBUILD_TMPDIR_PATTERNS` scanner — same as the pre-#898 flat `zbuild-pool-*`
   dirs, which were never in it either (no leak regression).

   > **Amended 2026-08-22 — reversed.** The reasoning above holds for a run that
   > exits normally and fails for every run that does not. `orch_shutdown` reaps
   > the pool on the success path; a run that is killed, times out, or dies on a
   > signal never reaches it, and nothing has ever collected what it left. "No
   > leak regression" was measured against a baseline that also leaked.
   >
   > Pool dirs now have a dedicated reclaimer, `_cleanup_scan_orch_pools`,
   > surfaced as `zbuild cleanup --orch-pools` and in the default set. It is a
   > separate scanner rather than a `ZBUILD_TMPDIR_PATTERNS` entry because the
   > original objection was structurally correct: these live one level deeper
   > than the flat patterns, so the single-level glob could never have reached
   > them even if they were listed. The scanner skips a pool whose run is still
   > active, and reports every skip with the guard that fired.

`run_id` falls back to `default` only if somehow unset, preserving behavior outside
a runner-managed pipeline.

## Consequences

- Concurrent runs get fully isolated orch working dirs; per-run teardown is clean.
- The scratch default moves from source-time (`contract.sh`) to use-time
  (`common.sh`) — the only reader. No other consumer depends on `contract.sh`
  setting `ZBUILD_ORCH_SCRATCH`.
- Tests must derive the pool path from `_orch_par_pool_dir` rather than hardcoding
  it (`core-orch-parallel-test.sh` updated).
- Explicit `ZBUILD_ORCH_SCRATCH` / `ZBUILD_POOL_ROOT` overrides are unaffected (every
  test that sets them keeps working).

## Verification

- `tests/unit/core-orch-run-id-isolation-test.sh` — distinct run_ids yield distinct
  scratch + pool dirs; explicit overrides win.
- `tests/unit/core-orch-parallel-test.sh` — pool layout asserted at the per-run path.
- `core-orch-contract-test`, `core-pipeline-strategy-test`, `strategy-platform-env-test`
  — unregressed.

## Implementation Notes (#898)

- `core/orch/contract.sh` — removed the source-time flat default of
  `ZBUILD_ORCH_SCRATCH`; the default is now computed at use-time (run_id is not
  known at source time).
- `core/pipeline/strategies/common.sh` — new `_strategy_orch_scratch_dir` resolves
  the scratch dir (explicit `ZBUILD_ORCH_SCRATCH`, else
  `~/.zbuild/state/runs/<run_id>/orch`); `_strategy_make_work_unit` consumes it.
- `plugins/tool/orch-bash-parallel/plugin.sh` (`_orch_par_pool_dir`) and
  `plugins/tool/orch-sequential/plugin.sh` (`_orch_seq_pool_dir`) — both root pool
  dirs at `${ZBUILD_POOL_ROOT:-<issue-or-goal-area>/runs/<run_id>/pool}/zbuild-pool-<id>`
  (ADR-059 §1).
- Tests — `tests/unit/core-orch-run-id-isolation-test.sh` (new); the unit and
  integration `core-orch-parallel-test.sh` derive the pool path via
  `_orch_par_pool_dir` rather than hardcoding a pool path.

## Amendment — run-artifact hygiene for the event log (#run-hygiene)

**Status:** Accepted (2026-07-01) · Extends #887/#889 (the runner-side isolation
this ADR is the orchestrator analog of) and ADR-041 (flock chokepoint).

#887/#889 isolated a *runner-managed* run's state under `runs/<run_id>/`, and the
runner exports `ZBUILD_EVENTS_*` to follow that dir. Two gaps remained:

1. **Ad-hoc/unpinned emitters still defaulted to the shared global default.**
   `core/event-bus/event-bus.sh` defaulted `ZBUILD_EVENTS_DIR` to
   `${HOME}/.zbuild/state` at source time, so any invocation that sourced the
   event-bus *without* going through the runner (ad-hoc scripts, direct plugin
   tests) appended to the durable shared `events.jsonl`/`events.db`, which grows
   unbounded, and its `.lock` siblings were never reaped.
2. **A killed run left a stale `events.jsonl.lock`.** `flock` releases on fd
   close at process death, but the on-disk lock *file* lingers, and bash defers
   a `TERM` trap behind a foreground `wait`, so an exit-time cleanup is not a
   guarantee. A stale lock could make a later run's `flock -w` wait out its
   bounded window.

**Decision (additive, default-only — an explicit pin always wins):**

- **Unpinned event location → process-scoped, not global.** When *no*
  `ZBUILD_EVENTS_*` is pinned, the event-bus defaults to a process-scoped
  directory rather than the shared durable one. **That directory must sit under
  the data root**, so it is reclaimable by path per
  [ADR-059](ADR-059-issue-vs-run-keying.md) §1 — a reclaimer deletes a
  `runs/<id>/` or an `issues/<N>/` and the scope follows from where it sits.
  A `${TMPDIR}`-rooted default is outside every reclaimable path by construction
  and is not permitted; ADR-023 and ADR-059 §1 reject `${TMPDIR}` for durable
  state on measured evidence (its entries can vanish mid-run on macOS).
  *The implementation has not yet followed this — see #2004.*
  When only `ZBUILD_EVENTS_JSONL` is pinned, the dir
  (hence the lock) is *derived* from it, so a pinned jsonl never leaks a lock
  back to the global default (amended 2026-10-24, [ADR-065](ADR-065-process-budget.md) §5: the SQLite event mirror had no reader and was removed; `events.jsonl` is the only event record). Engine runs are unaffected
  (the runner still pins `ZBUILD_EVENTS_*` to `runs/<run_id>/`).
- **`--no-resume` clears stale artifacts at startup.** The runner rotates the
  run's own event log + locks and clears the shared global-default
  `events.{jsonl,db}` + `.lock` files at startup. Startup-time clearing — not an
  exit-time trap — is the guarantee against a stale lock hanging a later run.
- **Best-effort trap teardown** removes the run's own `.lock` siblings on exit
  (belt-and-suspenders to the authoritative `--no-resume` clear).
- The ephemeral dir joins `cleanup.sh`'s `ZBUILD_TMPDIR_PATTERNS`
  (`zbuild-ephemeral-events.*`) so `zbuild cleanup` reaps it.

**Implementation:** `core/event-bus/event-bus.sh` (default resolution),
`core/pipeline/runner-worktree.sh` (`_runner_reset_event_artifacts`,
`_runner_clear_stale_global_event_artifacts`), `core/pipeline/runner.sh`
(`--no-resume` startup clear, `_runner_abort_trap` lock teardown), `scripts/lib/cleanup.sh` (pattern).
Verified by `tests/integration/per-run-state-isolation-test.sh` T7–T9.

## Amendment (#141) — per-run pool dirs stand; the shared-dir hazard is answered by retention

**Status:** Accepted (2026-08-23). See [ADR-059](ADR-059-issue-vs-run-keying.md).

This ADR keys the orchestrator's scratch and pool dirs per run, *"the orchestrator analog of
#887/#889"*. ADR-059 re-keys the worktree and prior-work artifacts to the **issue**. The two do not
conflict, and this amendment records why rather than changing anything:

**Pool dirs stay per-run.** They hold live coordination state for one dispatch — nothing reads a
finished run's pool to start the next one, which is the only property that would argue for an issue
key. ADR-059 §1 places them at `repos/<repo>/issues/<N>/runs/<run_id>/pool/`: **the keying is
unchanged, but the storage class is not.** Leaving `${TMPDIR}` is the substantive half, and ADR-059
§1 carries the reasoning — ADR-023 rejected `${TMPDIR}` for the worktree on measured evidence
(macOS `/var/folders/...` entries vanishing mid-run, #1571, #1609/#1611), and a pool dir holding
live dispatch state has the same exposure. Do not read this as a mechanical relocation.

**This ADR's own hazard is the live objection to ADR-059, and is answered rather than refuted.** §
Consequences warns against *"shared dirs that cannot be torn down with a single run, accumulating
cruft"*. A per-issue worktree is exactly such a dir. The answer is that ADR-059 gives it the issue
retention clock (#1927: live work while the issue is open, reclaimed after), not that the hazard is
imaginary — #749 reached 1,261 directories and ~13GB before anyone noticed the equivalent. The
2026-08-22 amendment above already conceded this direction once, reversing *"pool dirs are
intentionally not in the cleanup scanner"* for the same reason: a dir with no reclaimer accumulates.

## Amendment 2026-11-14 (#2541) — an unpinned event folder is not left behind

The process-scoped default above made one folder per process, `<data root>/ephemeral-events/<pid>`, and nothing removed it. The repository's Claude Code hooks (`.claude/helpers/hook-handler.cjs`) emit an event on every tool call from a process that lives milliseconds: one machine held 56,505 such folders (1.7 GB), none ever read.

- **A process that only reports records nothing when no run keeps events.** The hooks emit only when an events path (`ZBUILD_EVENTS_DIR`, `ZBUILD_EVENTS_JSONL` or `ZBUILD_EVENTS_DB`) is in their environment, as it is inside a zbuild run; outside one there is no log to record into, so they make no folder and start no `bash`. Enforced by `tests/unit/hooks-no-event-leak-test.sh` H1–H3.
- **`zbuild cleanup --tmpdirs` reclaims a stale per-process folder** — one named by a process id, directly under `<data root>/ephemeral-events`, older than the age limit; a newer one may still be written. Enforced by `tests/integration/cleanup-ephemeral-events-test.sh` E1–E4.
