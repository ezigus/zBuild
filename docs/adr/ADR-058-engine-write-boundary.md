# ADR-058: The engine defines where a stage may write

**Status:** Accepted (2026-08-22); amended 2026-12-13 (ADR-078: scratch keyed on the stage); amended 2026-12-13 (#2737, ADR-078 §6: `type: parallel` is gone; what this ADR says of a parallel group is history, and a map runs stages at once).
**Date:** 2026-08-22
**Issue:** #1918
**Amended:** 2026-08-23 (#1809) — a fifth area, `runtime/`, for live run bookkeeping
**Amended:** 2026-08-23 (#1920) — the job folder is reclaimable; §1's "kept as evidence" gains a retention clock
**Amended:** 2026-08-23 (#141) — a sixth lifetime, the **issue**; §6's clock premise is falsified (ADR-059)
**Amended:** 2026-09-27 (C12) — the boundary attributes by ownership, never by time: shared places are recorded, the run's own worktree is judged
**Amended:** 2026-09-27 (C12, second amendment) — the first offence is undone and retried; a second by the same stage halts
**Related:** ADR-052 (engine-owned run worktree), ADR-011 (pluggable backends — the cache and memory stores), ADR-024 (subprocess env isolation), ADR-004 (redaction chokepoint), ADR-054 §3 (the dispatch identity seam this reuses), ADR-054 §7 (release/purge — why nothing here deletes), ADR-056 (cleanup-only lifecycle)

## Context

#1809 makes a stage's declared outputs a **write boundary**: writing outside them is a violation. That boundary cannot be enforced until the engine first says which areas a stage is *allowed* to write into — and one of them did not exist.

A stage needing a throwaway working file took one from the system temp directory, because nobody had given it anywhere better. Roughly twenty sites did this, including the largest single writer in the pipeline — `plugins/tool/test/plugin.sh`, whose rsync'd staging tree is a full copy of the repository under test. None of it was inside anything the engine owned, so:

- **Nothing could be enforced.** "Did this stage write outside its declared outputs?" has no answer when a legitimate scratch write can land anywhere on the filesystem.
- **Nothing could be reclaimed.** An operator cleaning up after a failed run had no directory to name.
- **The model wrote wherever it liked.** `scripts/lib/env-scrub.sh` wildcard-unsets every `ZBUILD_*` before each model spawn — with an unset-until-gone loop added by #1873 *specifically* to defeat `local -x` layering at the dispatch seam. `TMPDIR` is explicitly preserved. So no `ZBUILD_*` variable can tell a spawned model anything, and `TMPDIR` is the only channel that reaches it at all.

A fourth thing was true and made the fix look impossible: `scripts/lib/worktree.sh` carried a note claiming CI pins `ZBUILD_STATE_DIR` to `${{ github.workspace }}/state`, i.e. inside the repository under change. #1638 moved it to `$RUNNER_TEMP/zbuild-state` and the note was never updated. A scratch dir inside the job folder reads as "scratch inside the repo you are editing" only while that note is believed.

## Decision

### 1. Five areas, and only five

A stage may write into:

| Area | Env var | Purpose | Lifetime |
|---|---|---|---|
| the job's state dir | `ZBUILD_STATE_DIR` | state, artifacts, events, stage I/O | the run, then kept as evidence for a retention window (§6) |
| the run's worktree | `ZBUILD_REPO_ROOT` (ADR-052) | the code under change | the run |
| **a per-stage scratch dir** | `ZBUILD_STAGE_SCRATCH` | throwaway working files | the run; reused across cycle iterations |
| **live run bookkeeping** | `<state_dir>/runtime/` | PIDs, process groups, staging paths, engine markers | the run |
| the cache and memory stores | ADR-011 | the two stores that outlive a run | across runs |

Three already existed. The per-stage scratch dir is what this ADR added; the
`runtime/` area was named by the 2026-08-23 amendment (§2b).

### 2b. `runtime/` — live run bookkeeping (amended 2026-08-23, #1809)

**As accepted, this ADR listed four areas and `runtime/` was not among them.**
It existed, but only as one plugin's private directory: `plugins/tool/test`
invented it in #1829 to hold `test-stage.pgid`, `test-stage.pid` and
`test-staging-path`, derived its location by hand, and no ADR named it. #1809
then needed the same kind of storage for engine-owned files — a write-boundary
marker and two violation flags — and had nothing to point at but that plugin's
convention. Naming the area is what stops the second user copying the first
user's private arrangement.

```
<state_dir>/runtime/
```

**Why not `scratch/`**, which this ADR already defines and which is superficially
the same idea (not an output, machine-specific, excluded from the CI upload and
the parity walk):

- **Run-scoped and element-agnostic.** Scratch keys on
  `<stage>`; each stage a map lists is a stage of its own (ADR-078). A `map:` stage has concurrent members and
  `core/pipeline/verdict.sh` reads a violation flag cross-process *without*
  knowing the element, so a scratch-keyed flag is unfindable for every member of
  a mapped stage. `runtime/` has one location per run and needs no key.
- **Not throwaway.** §2 defines scratch as throwaway working files reused across
  cycle iterations. A flag that resolves `disposition: broken` is not throwaway,
  and a `.pgid` that outlives its own iteration is a hazard rather than a
  convenience.

**Properties a writer may rely on.** `runtime/` is engine-owned; run-scoped;
**not on the write-boundary watch list**, so a marker written there cannot
trigger a violation by finding itself; excluded from the CI artifact upload and
from the local-vs-CI parity walk, for the same volume and machine-specificity
reasons as scratch; and reclaimed with the job folder rather than on its own
schedule.

**Consequence, deliberately accepted.** Nothing clears a `runtime/` file
mid-run. A `.pgid` written in cycle iteration 1 is still present at iteration 5
and at exit, and nothing removes it (the loop's per-iteration deletion of
primary outputs was itself removed by ADR-068 §8). A reader must
therefore verify liveness before acting on a recorded PID or process group —
PID reuse is real and this ADR does not prevent it.

### 2. The per-stage scratch dir

```
ZBUILD_STAGE_SCRATCH = ${ZBUILD_SCRATCH_ROOT:-$ZBUILD_STATE_DIR}/scratch/<stage>
```

Resolved by `core/pipeline/stage-scratch.sh`; `mkdir -p` + `chmod 700`, copied from the per-run orch scratch precedent in `core/pipeline/strategies/common.sh`. 0700 because scratch holds raw prompts and raw model output on a shared CI runner.

**One dir per stage, reused across cycle iterations.** Build re-runs up to eight times; the key carries no iteration counter, so iteration 8 finds iteration 7's working files where it left them. That is the property that rules out `$TMPDIR` as a base — see §4.

**Keyed on the stage.** A map lists stages, each dispatched as itself (ADR-078 §5; amended 2026-12-13, it once keyed `<stage>[-<map_element>]` when map members shared one stage name), so no two concurrent members share a key.

**The key is sanitised to a single path component.** Everything outside `[A-Za-z0-9_-]` collapses to `_` — `.` included, so `..` cannot survive and no key can climb out of the job folder.

**Fail-open.** An unnameable stage or an uncreatable directory leaves the variables unset and every consumer on the `${TMPDIR:-/tmp}` fallback it has today. A stage is never refused dispatch because scratch was unavailable; that would turn a diagnostic convenience into a new way for a run to die.

**Amended 2026-08-31 — the cost of that fallback, which this ADR did not state.** [ADR-059](ADR-059-issue-vs-run-keying.md) §1 makes the path the keying: a reclaimer deletes a `runs/<id>/` or an `issues/<N>/` and the scope follows from where it sits. A write that lands in `${TMPDIR}` therefore sits outside every reclaimable path **by construction** — no reclaimer can name it — which is why `cleanup.sh` needs a separate `ZBUILD_TMPDIR_PATTERNS` scanner at all. That scanner is a workaround for this fallback, not a feature. Fail-open remains correct: a run must not die because scratch was unavailable. But the fallback is a **leak**, not a neutral default, and every `${TMPDIR:-/tmp}` site is a place reclamation cannot reach.

### 3. Exported at the dispatch chokepoint, with `TMPDIR`

`plugin_hook_call` (`core/plugin-registry/lifecycle.sh`; the exports are in `core/plugin-registry/hook-call-once.sh`, split from it under ADR-076) exports three variables for exactly the span of one dispatch, all guarded on the state_file argument being an **absolute** path:

- `ZBUILD_STAGE_SCRATCH` — the new area.
- `TMPDIR` — pointed at the same directory.
- `ZBUILD_ARTIFACT_DIR` — `<state_dir>/artifacts`.

**The guard is "absolute", not "non-empty", and the difference is load-bearing.** `dirname` of a bare relative name is `.`, and by the time a stage dispatches, the runner has `cd`'d into the run's worktree (ADR-052) — so a relative state_file would put `scratch/` and `artifacts/` *inside the repository under change*. That is the exact leak this ADR exists to close, reintroduced by this ADR's own block. It cannot arise from the engine: `runner.sh` absolutizes `state_dir` "BEFORE anything derives a path from state_dir" precisely so no caller has to think about it (ADR-052, #1640). A relative or empty argument therefore means an ad-hoc caller, which is handled the same way as any other unnameable dispatch — fail-open, no exports.

**Same site and same `local -x` as the ADR-054 §3 identity block**, for the same reasons: it is the only site reaching all four dispatch arms (the `map:` arm runs a generated standalone script the runner cannot export into, and this call is that script's last line), and `local -x` restores the prior value *and* the prior export attribute on return — so stage N's scratch cannot bleed into stage N+1, and a test harness's sandboxed `ZBUILD_ARTIFACT_DIR` comes back intact.

**Setting `TMPDIR` is the load-bearing part.** It is the only channel that reaches the model (§Context). Redirecting it puts the model's own temp writes in bounds *and* relocates every `${TMPDIR:-/tmp}` consumer in the engine and the plugins — roughly twenty sites, including the test stage's staging tree — **with zero plugin edits**.

**`ZBUILD_ARTIFACT_DIR` is a definition, not a leak fix.** The seven gate plugins test for a live state file first and only fall back to temp when invoked ad-hoc, so their outputs land correctly today. Nothing in `core/` or `scripts/lib/` ever set the variable, while eleven plugins read it. What changes is that the plugin's own fallback and `scan_plugin_outputs`' `${artifact_dir}` substitution become the same directory **by construction**, instead of two independent derivations a caller can silently split.

### 4. Scratch is not under `$TMPDIR`, and the resolver may not read it

`scripts/lib/worktree.sh` already gives the reason for the worktree: on macOS `$TMPDIR` resolves into `/var/folders/...`, where entries can vanish mid-run (#1571, and the empty-state aborts #1609/#1611 chased). Scratch holds live work *across* iterations, so the same reaper hazard applies.

There is a second, sharper reason the resolver itself must never read `$TMPDIR`: the dispatch seam sets `TMPDIR` **to** the scratch dir. A resolver that read it back would nest scratch inside scratch on every re-resolution. `tests/unit/stage-scratch-test.sh` pins this statically as well as behaviourally.

### 5. CI does not upload scratch

`.github/workflows/zbuild-pipeline.yml` uploads `$ZBUILD_STATE_DIR` wholesale on `if: always()`, and scratch is now inside it. The upload excludes `scratch/**` and `**/scratch/**` for two reasons:

- **Volume** — gigabytes per run, for files nothing diagnoses from.
- **Disclosure** — scratch holds **raw, unredacted** prompts and model output. Uploading it would carry them off the machine, routing around the redaction chokepoint (ADR-004) that exists to prevent exactly that.

`artifacts/` and `stage-io/` are untouched, so CI-5's diagnostic purpose survives intact.

### 6. Evidence has a retention window (added 2026-08-23, #1920)

§1 says the state dir is "kept as evidence". As accepted that meant *kept forever*, because no command could remove one — and the areas this ADR added are the largest thing in it. `zbuild cleanup --state-dirs` now reclaims the whole job folder, so the promise needs a number.

**Seven days, from last touch, and no second number.** #1927 established one retention across every category and two clocks to apply it on: targets keyed to an ISSUE age from that issue's close, because they are live work while it is open; everything else ages from its own last touch. A job folder takes the last-touch clock, deliberately:

- The issue clock exists for what the **next run reads back** — a work branch's unmerged code, ADR-050's state branch, the plan-context cache. Nothing reads a terminal run's job folder to start the next run of that issue.
- A job folder is read by a **human diagnosing one failure**, days at most after it happens, and by `zbuild resume` for a run that stopped mid-flight. Retention serves the first; the scanner's `interrupted` guard serves the second by refusing a resumable run outright unless `--force` is passed (ADR-018).
- Keying it to the issue would cost one `gh` call per run dir — ~190 on the machine where this was measured — and buy no safety the two guards above do not already give.

**What the reclaimer will not touch**, decided in the scanner rather than in a caller: a run whose status is `in_progress` (never, not even under `--force`); the run named by `$ZBUILD_RUN_ID`; a run inside the retention window; a resumable `interrupted` run; a run whose status is present but unrecognised; and a run whose mtime cannot be read, which fails **closed** here rather than defaulting to the epoch the way the #1927 scanners do — an epoch fallback reads as "infinitely old" and would turn a degraded filesystem into an unconditional `rm -rf`. The last four release under `--force`; the first two never do.

**The clock is the run's event log, not the folder's mtime.** A directory's mtime records the last entry added or removed from it, which is not the same thing as the run's age — and removing `pipeline-state.json` is exactly what produced the folders described below. Measured against the real store, a dir-mtime clock reported 92 job folders whose contents are six weeks old as newer than the retention window. `events.jsonl` is written while the run is alive and never touched afterwards, so it dates the run. The chain is: the state file, then `events.jsonl`, then the directory. Both the prune line and the age skip name which one decided.

**A MISSING state file is not an unknown state, and is reclaimed by default.** It is the signature of the bug this fixes: the old `--state-dirs` deleted `pipeline-state.json{,.bak,.lock}` out of a job folder it had already judged prunable and left the folder standing. 112 of the 189 folders measured for #1920 look exactly like that — `artifacts/`, `events.db`, `intake.md`, no state file above them — so putting them behind `--force` would have shipped a reclaimer that reclaimed nothing on the machine the issue was filed about. A run that died before writing its first state file lands in the same shape and is equally finished. The live case this leaves — a run still starting up — is held by the retention window, not by a status: its directory mtime is seconds old.

`runtime/` (§2b) and `scratch/` (§2) are reclaimed *with* the folder and need no schedule of their own.

### 7. A sixth lifetime — the issue (amended 2026-08-23, #141)

§1's Lifetime column has three values: *the run*, *across runs*, and *the run, then evidence*. It has
no value for **belongs to this issue, across its runs** — because at the time it was written, nothing
did.

[ADR-059](ADR-059-issue-vs-run-keying.md) adds that lifetime and moves two things into it: the
worktree (ADR-052's key changes from `run_id` to the issue) and prior-work artifacts. §1's areas are
otherwise unchanged — this amends the **Lifetime** column, not the count. A stage still writes into
the same five places, and the boundary sweep (§C9) still watches the same roots. What changes is how
long two of them live and what path they sit under.

**§6's central premise is falsified, and the conclusion still holds.** §6 gives a job folder the
last-touch clock rather than the issue clock, on the ground that *"nothing reads a terminal run's job
folder to start the next run of that issue."* Under ADR-059 something does: the next run of an issue
reads that issue's artifacts. But it reads them from the **issue** directory, not from a terminal
run's job folder — ADR-059 §1 puts `runs/<run_id>/` strictly below `issues/<N>/`, and only the
per-run half stays inside the job folder. So the sentence stops being true of the *store* while
remaining true of the *folder the clock is applied to*, and §6's rule is correct for the reason it
gives.

The issue directory above it takes the **issue clock** — the one #1927 defined for exactly this
shape, *"live work while the issue is open."* A job folder can therefore be reclaimed while the
issue directory containing it survives, which is the point: seven days of diagnostic evidence, and
prior work that lasts as long as the issue does.

**One thing this makes worse, and it is load-bearing.** §6's reclaimer is guarded by
`_cleanup_is_active_run`, which globs the run root. ADR-059 §5 moves that root. A glob that matches
nothing reports *no run is live* and un-gates three destructive scanners against running jobs — a
silent failure, and the reason ADR-059 requires the six silent call sites be verified by
**observation against a live run**, not by assertion.

## Consequences

**Positive**
- #1809 can now state a write boundary that has something to be a boundary *of*.
- The model's temp writes are inside the job folder, reachable by one variable the scrub cannot remove.
- ~20 `${TMPDIR:-/tmp}` sites relocate with no plugin edits, so no plugin can drift back.
- A failed run's scratch is evidence in a known place, next to the state that explains it.

**Negative / costs**
- **The job folder grows.** Scratch made an existing leak materially worse — the test stage alone stages a full repo copy per stage — and when this ADR was accepted nothing reclaimed a job folder at all. Reclamation was **deliberately out of scope here** and was delivered separately: #1927 for the scratch inside a folder, #1920 for the folder itself. See §6 for the retention that resulted. Nothing in the run's own lifecycle deletes: ADR-054 §7's `cleanup(release)` frees live resources and deletes nothing, so a failed run still ends owning its complete evidence. (This bullet previously cited ADR-056 for that rule; it lives in ADR-054 §7. ADR-056 deletes `init`/`finalize` and defines how an absent hook is recorded.)
- The state dir must live on a filesystem with room for a full working set, not just for JSON. On CI that is `$RUNNER_TEMP`, which has it.
- A plugin that hardcodes `/tmp` rather than `${TMPDIR:-/tmp}` is unaffected and stays out of bounds. Nothing here detects that; #1809's boundary check is what will.

## Implementation Notes (#1918, Phase 0 C8)

`core/pipeline/stage-scratch.sh` is a sourced library — `stage_scratch_dir` resolves, `stage_scratch_ensure` resolves and creates. Both take `[<state_dir>] [<stage>]` and fall back to the ambient dispatch identity, so a caller already inside `plugin_hook_call` can call them with no arguments.

The exports deliberately live in `core/plugin-registry/` (`hook-call-once.sh`, split from `lifecycle.sh` under ADR-076) and **not** in `core/pipeline/runner.sh`. Moving them makes the change gate-3 `By-hand` under ADR-057 *and* trips the shape floor: `config/shape-change-paths.txt` demands that any diff touching `runner.sh` also carry every `event-sequence.golden` and every `_TPL_STAGES[N]` order test.

Verification:

```bash
bash tests/unit/stage-scratch-test.sh
bash tests/integration/stage-scratch-dispatch-test.sh
bash tests/unit/ci-state-isolation-test.sh
bash tests/unit/plugin-lifecycle-event-balance-test.sh   # the ad-hoc `… ""` caller must still reach the plugin
```

This issue is itself gate 3b's worked example under ADR-057 as amended: it edits `.github/workflows/**`, which the App token cannot push (#1780), so it was built by hand.


## C9: Post-dispatch write-boundary enforcement (#1809)

### The sweep

After each successful `run` dispatch, `write_boundary_check` (`core/pipeline/write-boundary.sh`) runs a depth-bounded sweep of the filesystem for files written during that dispatch:

1. Before sourcing `plugin.sh`, `write_boundary_mark` touches `${state_dir}/runtime/write-boundary.marker`.
2. After the dispatch returns rc=0, `write_boundary_check` runs `find -newer marker` across the six watch locations (configured in `config/write-boundary-watch.txt`; operator-overridable via `ZBUILD_WRITE_BOUNDARY_WATCH` env or `~/.zbuild/write-boundary-watch.txt`).
3. Each candidate file is passed to `write_boundary_classify`, which returns `declared` (matches a manifest output), `allowed` (under an engine-owned root or the additive allow list), or `violation`.
4. On the first `violation`, `write_boundary_violation_recorded` touches `${state_dir}/runtime/write-boundary-violated` and emits `stage.write_boundary.violated`. `write_boundary_check` returns 1 and `plugin_hook_call` returns 1 to the dispatch boundary.

Both `write_boundary_mark` and `write_boundary_check` are guarded `[[ -z "$state_file" ]] && return 0` (and absolute-path-guarded), so ad-hoc callers with no job folder are unaffected.

### Verdict precedence

`runner_read_stage_disposition` (`core/pipeline/verdict.sh`) gains a precedence branch between the existing `_d_viol` block and the `_d_disp` block: if either `${state_dir}/runtime/write-boundary-violated` **or** `${state_dir}/runtime/artifact-contract-violated` exists, the function returns `broken` immediately, overriding any declared `disposition` (including `complete`).

**Why file-backed markers, not shell globals.** The `map:` arm runs a generated standalone script in a separate process (`core/pipeline/strategies/common.sh`). A global assigned inside that process never reaches `runner_read_stage_disposition`, which runs in the runner's own process after all map members finish. File markers are the only channel between the two processes.

**SPEC-3 fix.** `scan_plugin_outputs` already touched `${state_dir}/artifacts/` for findings and emitted `plugin.contract.violated`. The change adds a `touch ${state_dir}/runtime/artifact-contract-violated` in the same violation block. The new verdict precedence branch then catches this marker — making a missing declared output resolve to `broken` even when the stage wrote a v2 result declaring `disposition: complete`.

### The asymmetric watch/allow contract

**Watch list** uses three-tier override (env > `~/.zbuild/` > shipped default): a single override replaces the list. This lets an operator narrow the sweep in a constrained environment without fighting the engine.

**Allow list** is additive: the engine hardcodes the four owned roots in code and loads every config tier additively. No override file can remove `ZBUILD_STATE_DIR`, `ZBUILD_REPO_ROOT`, or the scratch base.

### Two golden-safety rules

1. `stage.write_boundary.violated` is **never emitted on a clean dispatch** — the only emission site is `write_boundary_violation_recorded`, which is only called when `write_boundary_classify` returns `violation`.
2. `config/event-schema.json` is the **sole shape-change-path file** in this diff. `shape-floor.sh` yields `SHAPE_FLOOR SKIP schema_append_only` because the entry is append-only.

## Implementation Notes (#1809, Phase 0 C9)

`core/pipeline/write-boundary.sh` owns the six functions (since #2684's split for the 500-line cap, ADR-076: the watch list, allow list, sweep and classifier live in its companion `core/pipeline/write-boundary-sweep.sh`). `config/write-boundary-watch.txt` and `config/write-boundary-allow.txt` ship the operator-facing defaults. `config/mechanics.yaml`'s `write-boundary.defined_in` is repointed from `core/pipeline/stage-scratch.sh` to `core/pipeline/write-boundary.sh` — the resolver now lives in the new file.

**One resolver, two consumers.** `core/plugin-registry/output-paths.sh` is extracted from `scan_plugin_outputs` and carries both halves of "where does this declared output live?" — `_registry_output_path_rows` (the manifest parser, including the `required: false` omission from #511 F2) and `_registry_resolve_output_path` (the `${state_dir}` / `${artifact_dir}` substitutions plus the bounded indirect `${VAR}` expansion). `scan_plugin_outputs` and `write_boundary_classify` both source it. The two copies were byte-equivalent when first written, so this fixes no live defect; it removes the drift hazard. A boundary whose two halves disagree about where a declared output lives is not a boundary.

### What the sweep does not cover: the system temp

> **SUPERSEDED 2026-09-07 — C10 shipped and the roots are back.** This section
> described a standing gap and warned against "fixing" it by adding the roots
> back. Both preconditions it named are now met, so `config/write-boundary-watch.txt`
> carries `${TMPDIR:-/tmp}` and `/tmp` again. See **C10** below for what changed
> and what it costs. The reasoning below is kept because it states the two
> conditions any future revert must re-check — it is the argument, not a
> description of current behaviour.

**The shipped watch list deliberately omits `/tmp` and `${TMPDIR:-/tmp}`, and that is a real reduction in coverage — the originally measured defect was a stage writing to `/tmp`.** Recording why, so it is not "fixed" by adding the roots back.

`scripts/lib/env-scrub.sh` wildcard-unsets every `ZBUILD_*` before a model spawn (§Context, and #1873's unset-until-gone loop). Engine code running in a spawned child therefore cannot see `ZBUILD_STAGE_SCRATCH` or `ZBUILD_STATE_DIR`, and its temp files land in the system temp. Those are the **engine's** writes, not the swept stage's, and §3's `TMPDIR` redirect is per-dispatch — it does not reach a child the runner spawns outside `plugin_hook_call`, nor a nested run using the *installed* engine. Ubuntu CI showed exactly that: `stage=intake path=/tmp/zb-route-redact-out.*`, `stage=build path=/tmp/zbuild-tpl.*`, and `stage=test path=/tmp/zb-numstat.*` — the last from a binary this branch does not even contain.

Halting on those means the boundary kills runs on the engine doing its job, which is worse than not watching the root at all. Two alternatives were rejected:

- **Allowlist the engine's temp filenames** (`zb-*`, `zbuild-*`, `zbio-*`). The list would have to grow forever, and a stage could evade the boundary by choosing its name.
- **Make the violation advisory there.** Decision 1 of #1809 is explicit that an out-of-bounds write halts the run; a check that sometimes halts and sometimes does not is harder to reason about than one with a stated edge.

The coverage returns when `TMPDIR` is **run**-scoped rather than dispatch-scoped, so that it survives the scrub for every engine process in the run. That is C10 (#1919, prevention rather than detection) and cannot be done here — it would touch `runner.sh`, a shape-change path. Until then an operator who wants the roots can restore them through the override file, which replaces the list; the shipped file carries them commented with that note. `write-boundary-sweep-test.sh` SPEC-4g pins the omission and pins that `$HOME` and `$PWD` are still swept.

**`zbuild_engine_tmpdir` — one answer to "where may the engine put a working file?"** (`scripts/lib/helpers.sh`). §1 binds the engine as well as the stages, so an engine temp outside the five areas is the same defect the boundary exists to catch, and allowlisting `/tmp` to accommodate it would have voided the check. `${TMPDIR:-/tmp}` is safe only while §3's per-dispatch redirect is in scope; where it is not — and `TMPDIR` is unset, as on every Linux CI runner — it resolves to `/tmp`, a watched root, and the engine's own scratch surfaces as a stage violation. The helper prefers `ZBUILD_STAGE_SCRATCH`, then the job's `runtime/` area (§2b — excluded from the CI upload and the parity walk, so a stray temp cannot drift a golden), then the system temp for ad-hoc invocations that have neither. Fifteen `mktemp` sites across `core/router`, `core/output`, `core/pipeline` and `core/state` now go through it; `core/` no longer has a single `mktemp` that defaults to `/tmp`.

**Two engine sites wrote outside every area, and were relocated rather than allowlisted.** §1 binds the engine as well as the stages, so an engine temp file in `/tmp` is the same defect the boundary exists to catch — allowlisting `/tmp` to accommodate it would have voided the check.

- `core/state/atomic.sh` — `locked_state_update` created its two working files with a bare `mktemp`, which lands in `/tmp` whenever `TMPDIR` is unset (every Linux CI runner). They now sit next to the state file, the convention `atomic_write` already uses. That also restores atomicity: the temp must share a filesystem with the target or the final rename degrades to a cross-device copy.
- `core/router/route.sh` — the loop's stderr/JSON captures used `${TMPDIR:-/tmp}`, correct *while* §3's per-dispatch redirect is in scope and `/tmp` when it is not. They now name `ZBUILD_STAGE_SCRATCH` directly rather than depending on inheritance.

Both surfaced as another concurrently-running run's violations (`/tmp/tmp.VsonRkV9dY`, `/tmp/zb-loop-json.Z26n0t`). The remaining `${TMPDIR:-/tmp}` sites in `core/` run inside a dispatch, where §3 already relocates them — which is why only these two leaked. Closing the general case means a **run-scoped** `TMPDIR`, not a per-dispatch one; that is C10 (#1919, prevention rather than detection), and it cannot be done here because it would touch `runner.sh`, which is a shape-change path.

**The allow list is resolved once per dispatch.** `write_boundary_allow_list` shells out to `git rev-parse --show-toplevel` whenever `ZBUILD_REPO_ROOT` is unset, and the sweep can hand the classifier many candidates — recomputing per candidate meant one git subprocess each. `write_boundary_check` resolves it once and passes it down; `write_boundary_classify` still computes its own when a direct caller passes none.

**The sweep reports regular files only.** `find` was reporting directories too, and a directory's mtime changes whenever *any* process creates a child inside it. mtime carries no authorship, so a directory hit is unattributable by construction — CI flagged two concurrently-running integration tests' `mktemp -d` directories and a child process's event dir, none of them written by the stage under check. (The integration tier is parallel by default, #984.) `-type f` keeps the measured defect — a stage dropped a file where nothing should be, which is §1's own honesty argument for `-maxdepth 1` — and drops the class that cannot be attributed to a stage at all. Without it, Decision 1's halt fires on unrelated activity and any concurrent process can kill a run.

**The engine's own event log is an engine-owned root.** With no events path pinned, `core/event-bus/event-bus.sh` falls back to an ephemeral per-process directory under `$TMPDIR` — which resolves to `/tmp` on Linux, where `TMPDIR` is unset, i.e. *inside* a watched root. Every `emit_event` on the dispatch path therefore looked like the stage writing out of bounds. `ZBUILD_EVENTS_DIR` and the parents of `ZBUILD_EVENTS_JSONL` / `ZBUILD_EVENTS_DB` join the hardcoded allowed roots (`/dev/null` is the "JSONL only, no mirror" sentinel and is skipped). `write-boundary-sweep-test.sh` SPEC-4d pins both the dir-set and the JSONL-only shapes — the latter is what the test harness uses.

**A directory containing an allowed root is not a violation.** The sweep uses `find`, which reports directories, and a directory's mtime changes when a child is created inside it. So the state dir's own parent surfaces in the sweep whenever the state dir lives under a watched root — the normal shape on Linux, where `TMPDIR` is unset and everything lands under `/tmp`. Classifying that parent as a violation halts the run on a write that landed *inside* an allowed area. The classifier therefore matches a candidate that is a strict **ancestor** of an allowed root as well as one under it. This is not a blanket pass: a file can never be an ancestor, and a stray directory holding no allowed root still classifies as a violation (`write-boundary-sweep-test.sh` SPEC-4c pins both arms). macOS hid this — its test temp sits under `$TMPDIR`, which §3 redirects to scratch mid-dispatch, so the enclosing directory is never swept. All three ubuntu CI jobs were red while every macOS job was green.

**The engine root was in the built-in fallback list but not the shipped config**, so the shipped default swept *less* than the no-config default. `config/write-boundary-watch.txt` now carries `${_ZBUILD_WB_ROOT} maxdepth:2`, matching the sweep spec.

**Canonicalise with `pwd -P`, never bare `pwd`.** The classifier compares a sweep candidate against the allow roots by prefix. The roots arrive already canonicalised — the `ZBUILD_REPO_ROOT` fallback is `git rev-parse --show-toplevel`, which returns `/private/var/...` on macOS — while `find` hands back candidates on the logical `/var/...` path. Bare `pwd` preserves the logical path, so the two never match and **every in-place dispatch (`ZBUILD_NO_WORKTREE=1`) reports a false violation on the repository it is supposed to be working in**. The first stage to touch `.git` fails, and the run halts before `build`. Caught by `tests/integration/worktree-run-isolation-test.sh` SPEC-6; pinned directly by `write-boundary-sweep-test.sh` SPEC-4b. `scripts/lib/cleanup.sh:534-537` paid for the same `/private` asymmetry once already.

### Two harness defects fixed here, because C9 cannot be verified past them

Both were found by the #1809 dogfood (run `20260822155737-9554`), which spent 3h44m failing on them without ever reaching a real finding. Neither is write-boundary logic; both block any run that would exercise it.

**`_sf_is_schema_append_only` could never fire for a real append** (`scripts/lib/shape-floor.sh`). The predicate rejected on *any* removed content line. Appending an element to the END of a JSON array forces a separator comma onto the previous last element, which git reports as a removed line — so the exemption was reachable only for a mid-array insert. `tests/unit/shape-floor-test.sh` SPEC-5 used exactly that shape and passed, hiding it. C9 must append `stage.write_boundary.violated` to `config/event-schema.json` and depends on the resulting `SHAPE_FLOOR SKIP schema_append_only` (golden-safety rule 2), so the bug is on C9's critical path. The fix tolerates a removed line only when the identical text plus a trailing comma is among the added lines — the sole edit was the separator. SPEC-5b pins the end-of-array shape; SPEC-6b guards that an outright deletion is still gated.

**`tests/unit/test-stage-banner-golden-test.sh` regressed on #1918.** Its sanitizer normalised `/var/folders/…` and `/tmp/…` to `<TMP>`. §3 of this ADR points `TMPDIR` at `${state_dir}/scratch/<stage>/` for the span of a dispatch, which matches neither shape, so the mock script's absolute path leaked into the golden comparison. It passes standalone and fails inside any run — i.e. it reds the test stage of every dogfood, on every issue. The sanitizer now normalises `TEST_TEMP_DIR` itself, which is location-independent; the two path-shape rules remain as a fallback.

Verification:

```bash
bash tests/unit/write-boundary-sweep-test.sh
bash tests/integration/write-boundary-dispatch-test.sh
bash tests/unit/dispatch-rc-guard-test.sh        # SPEC-7: lifecycle.sh rc count unchanged
bash tests/unit/plugin-lifecycle-event-balance-test.sh   # ad-hoc caller guard
bash tests/unit/stage-scratch-test.sh            # SPEC-3 guard: no TMPDIR read
bash tests/integration/stage-scratch-dispatch-test.sh
bash tests/integration/artifact-contract-test.sh
bash tests/unit/shape-floor-test.sh              # SPEC-5b end-of-array append, SPEC-6b deletion still gated
bash tests/unit/test-stage-banner-golden-test.sh # passes with TMPDIR inside and outside a run
```

## C10: A run-scoped `TMPDIR`, and attribution (2026-09-07)

C9 named a run-scoped `TMPDIR` as the cure for its own coverage gap and cited
**#1919**. That issue shipped *"restrict the model's write permissions"*
(an ADR-018 amendment) and closed, so this work had no tracking issue and was
never built. Recording it here rather than re-pointing at a closed issue.

### 1. The floor: one temp root per run

`zbuild_run_tmpdir` (`scripts/lib/helpers.sh`) resolves
`<state_dir>/scratch/run-tmp`, 0700, once per run. `core/pipeline/runner.sh`
exports it as `TMPDIR` immediately after it absolutizes and exports
`ZBUILD_STATE_DIR` — the first point the job folder is known, and the same
"expose to every stage, one place" seam as the exports beside it.

Under `scratch/` and **not** `runtime/`: §2b defines `runtime/` as live
bookkeeping that is deliberately not throwaway, while §2 defines scratch as
exactly this. `scratch/` is also already excluded from the CI upload (§5) and
from the parity walk, so a stray temp can neither leave the machine nor drift a
golden.

§3's per-dispatch `local -x TMPDIR` is finer-grained and still wins inside a
dispatch. What C10 changes is the **fallback**: every path where that guard does
not fire — a relative or empty `state_file`, an unsourceable `stage-scratch.sh`,
or engine code running between dispatches entirely — now lands inside the job
folder instead of `/tmp`.

`run-tmp` is refused as a stage scratch key, so a stage cannot mint the run's
ambient temp root and have its files reclaimed by another owner.

### 2. The scrub pins `TMPDIR` before it wipes

`scripts/lib/env-scrub.sh` wildcard-unsets every `ZBUILD_*` before a model spawn
while explicitly preserving `TMPDIR`. That makes `TMPDIR` the only channel by
which an in-bounds temp can reach a spawned child — after the wipe the child
cannot derive `ZBUILD_STAGE_SCRATCH` for itself. It is now pinned from the
still-visible values *before* the unset loop; after the loop there is nothing
left to read. This is the half that closes C9's measured evidence
(`stage=intake path=/tmp/zb-route-redact-out.*`).

Resolved inline rather than by sourcing `helpers.sh`: `env-scrub.sh` is inside
the transitive closure of `_RUNNER_CONTRACT_LIB_ENTRYPOINTS`, and a new `source`
there grows the snapshot set `runner-contract-lib-seam-test.sh` pins.

### 3. `find` records when, never who

C9 conceded this for **directories** — "mtime carries no authorship, so a
directory hit is unattributable by construction ... any concurrent process can
kill a run" — and fixed that half with `-type f`. The file half was the same
argument and stayed open. It is what killed **#1839**: the run halted on
`stage.write_boundary.violated` naming a file the blamed stage had not written.

Reproduced against the parity fixture: a bare `touch` loop in an unrelated
process got `hydrate`, `release` and `persist` each reported, and the run ended
`status=interrupted`.

By the time `write_boundary_check` runs, the dispatch subshell has returned —
the stage's own writer is gone. A file newer than a marker taken *then* cannot
be the swept stage's, so continued activity is positive evidence of a different
process. Such a candidate classifies **`unattributable`**: recorded on all three
channels (stderr, `ZBUILD_WRITE_BOUNDARY_LOG`, `stage.write_boundary.unattributable`),
but it does not write `runtime/write-boundary-violated` and does not resolve the
stage to `broken`.

Settle window: `ZBUILD_WRITE_BOUNDARY_SETTLE_MS` (default 250; `0` disables the
probe and restores the unconditional halt). Paid only on the failure path, once
per dispatch.

**Two accepted limitations**, both consequences of the same fact — `find -newer`
knows when, never who — and both recorded so a later reader does not mistake
them for oversights:

- A stage that leaves a background writer running past its own dispatch can mask
  its own genuine violation. Nothing is silently lost (the path is still on all
  three channels), and a stage leaving live writers is itself an ADR-054 §7
  cleanup defect.
- **The witness is not per-root.** It proves some process was writing to some
  watched root during the window, not that it wrote the specific candidate. A
  genuine violation in `/tmp` concurrent with unrelated activity under
  `~/.zbuild` classifies as unattributable. Narrowing the witness to the
  candidate's own root was considered and rejected: it buys precision only when
  the two writers happen to choose different roots, while costing a second
  sweep per candidate on the failure path. SPEC-4i guards the case that matters
  — a violation with no concurrent writer at all still halts.

A third case is out of the engine's reach entirely: a writer that finishes
BEFORE the dispatch returns leaves no live activity to witness. That is why
tests must not write to hardcoded system-temp paths (SPEC-4l) — the suite runs
tiers concurrently, and such a write lands in a watched root while another
test's stage is mid-dispatch. Restoring the temp roots surfaced exactly that:
`stage=build path=/tmp/intake-branch-test-out.<pid>`, from a test the build
stage had never touched.

### 4. A dispatch that starts must also end

`plugin_hook_call`'s rc=0 arm had two early returns — the `scan_plugin_outputs`
failure and the `write_boundary_check` failure. Both `return 1` before the
`complete` emit and neither took the `else` arm's `error` emit, so a dispatch
tripping either check emitted `start` and nothing else. Run 33899683569: 54
`plugin.run.start` against 48 `complete` + 5 `error`. Both arms now emit
`plugin.run.error` with a `reason=` data field — an already-declared event name,
so the sequence goldens are untouched.

### 5. The allow list derives `~/.zbuild` the way the writer does

`write_boundary_allow_list` named a hardcoded `$HOME/.zbuild` while the event
bus follows `${ZBUILD_DATA_ROOT:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild}}`. Those
agree until something redirects the root — and `plugins/tool/test` redirects it
on purpose to fence a nested run. The list now emits all three, additively.

### 6. The roots stay out — measured, not assumed

C10 §1–§3 close the half C9 named: engine code in a scrubbed child no longer
writes to the system temp. Restoring `/tmp` and `${TMPDIR:-/tmp}` to
`config/write-boundary-watch.txt` on that basis was **tried and reverted**, and
the evidence belongs here so it is not tried a third time.

Two ubuntu integration runs halted on:

```
stage=intake path=/tmp/tmp.XXXXXXXXXX
```

That is the default **bare-`mktemp`** name, and `plugins/agent/intake` contains
no `mktemp` at all. The files belonged to another process on the runner — `git`,
`gh`, `node`, `npm`, the Actions agent — all of which share `/tmp` whenever
`TMPDIR` is unset, which is every ubuntu runner. `intake` was simply what
happened to be dispatching.

The settle probe (§3) caught one of the two and logged it `unattributable` with
a witness; it missed the twin, because a writer that finishes **before** the
dispatch returns leaves nothing live to witness. That is not a defect in the
probe. mtime records *when*, never *who*, and no attribution logic recovers
authorship that was never recorded.

So C9's conclusion stands, for a sharper reason than C9 gave: the problem is not
only that the engine wrote there, but that `/tmp` belongs to the whole machine.
Watching it hands any passing process the ability to halt a run. **Closing this
gap needs authorship, not a longer watch list** — and until something supplies
it, a stage that hardcodes `/tmp` remains undetected. The roots ship commented,
for an operator on a dedicated machine.

What this did deliver is the diagnostic. `ZBUILD_WRITE_BOUNDARY_LOG` was set in
exactly one CI job; it is now set in every `test.yml` job that runs a tier and in
the dogfood pipeline workflow. #1839 halted on a boundary violation and could
record *that* it happened but not *which file* — and the disposition is `broken`,
terminal, so there is no second chance to observe it. Both halted runs above
named their file immediately. That is what made this conclusion measurable at
all, rather than a third round of speculation.

Tests must also not write to hardcoded system-temp paths
(`write-boundary-sweep-test.sh` SPEC-4l): the suite runs tiers concurrently, so
such a write lands in a watched root while another test's stage is dispatching.
Restoring the roots surfaced 18 such sites — `stage=build
path=/tmp/intake-branch-test-out.<pid>`, from a test the build stage had never
touched — and they are fixed regardless of the roots being back out.

### Verification

```bash
bash tests/unit/write-boundary-sweep-test.sh          # SPEC-4g/4h/4i/4j/4k
bash tests/unit/run-tmpdir-test.sh
bash tests/unit/env-scrub-test.sh                     # SPEC-C10 + fail-open guard
bash tests/unit/write-boundary-diagnostic-wired-test.sh
bash tests/integration/runner-exports-state-dir-test.sh
```

## C12: Attribute by ownership, never by time (2026-09-27)

### What kept happening

C10 §6 ended: *"Closing this gap needs authorship, not a longer watch list."* The
same defect then recurred wherever the sweep still halted. Every location it can
report as a violation — `$HOME`, `~/.zbuild`, the engine's own tree, and any
root an operator adds — is **shared** with other processes, and `find -newer`
knows when a file was written, never who wrote it. Each recurrence was patched
one file type at a time: the Claude CLI's state file (#1952), another process's
`.git/index.lock` (#2201), bare-`mktemp` files in `/tmp` (C10 §6), and #1839.

**#1845 run 36274909946** lost four build/test iterations to the next one.
`per-run-state-isolation-test.sh` starts a small nested pipeline; the test stage
puts one shared bookkeeping folder (`.zbuild-nested-state`, holding the cost
ledger) inside the copied tree the nested engine runs from, and the nested
engine sweeps its own tree at depth 2. Another test's fake model call appended
to the ledger while the nested `build` stage was dispatching, and the nested
run halted: `stage=build wrote outside every allowed area:
…/.zbuild-nested-state/cost-ledger.jsonl.lock`. Measured on the diagnostic
branch (run 36322270557): 2 of 5 nested suites failed, 0 of 5 plain ones. It
only happens inside zBuild's own test stage, because only there is the shared
folder inside a tree a nested engine watches — which is exactly why it read as
"flaky" for five days.

The C10 settle-window witness tried to recover authorship from timing. It
cannot: a writer that finishes before the dispatch returns leaves nothing to
witness, and a witness proves only that *someone* was writing *somewhere*.

### Decision

**A stage fails the boundary only for a write that can be attributed to it,
and attribution comes from ownership, never from timing.**

1. **Shared places are observed, never judged.** A sweep hit outside the
   allowed areas is recorded on all three channels — stderr,
   `ZBUILD_WRITE_BOUNDARY_LOG`, and `stage.write_boundary.unattributable` with
   `reason=shared_location` — and `write_boundary_check` returns 0. The watch
   list still decides what is observed; adding a root widens observation, never
   what halts. No new event name: `unattributable` already meant "recorded, not
   a violation".
2. **The run's own worktree is judged, by git.** ADR-059's issue lock makes the
   worktree exclusive to one run, and git records exactly what changed.
   `write_boundary_mark` snapshots every path that differs from HEAD
   (tracked or untracked, ignored excluded) with its content hash;
   `write_boundary_check` compares. A stage whose manifest does **not** declare
   `capabilities.writes_repository: true` (#2174's own fact about the stage)
   and changed that content during its dispatch is a violation — the existing
   `runtime/write-boundary-violated` marker, `stage.write_boundary.violated`,
   `broken`. Its artifacts live in the job folder and never count.
3. **Content, not status.** A path already dirty before the dispatch and left
   alone is not blamed on it (an earlier writer's uncommitted work). A HEAD move
   on a clean tree — intake checking out the work branch — changes no line of
   the snapshot and is not a stray write.
4. **In-place mode is exempt.** With `ZBUILD_NO_WORKTREE=1` the checkout is the
   user's, shared with the user, so it is not the run's to judge.
5. **The settle-window witness is removed**, with `ZBUILD_WRITE_BOUNDARY_SETTLE_MS`.
   Nothing in the boundary reads a clock to decide authorship.
6. **Any change counts, and every change is named.** A non-writer that
   *reverts* an earlier stage's uncommitted work has touched the worktree too.
   The violation names every changed path (capped at 20), because `broken` is
   terminal and one path per retry costs a run per file. The git half lives in
   `core/pipeline/write-boundary-repo.sh`.

### Consequences

**Positive.** No process outside a run can fail it through the boundary — the
whole class above, not the next instance of it. The check that remains is exact
and deterministic, and it holds for any repository zBuild runs against, not
only this one. It also covers engine and plugin code, not just the model: #2174
fences the model's tools, this checks what actually landed.

**Negative — stated, not hidden.**
- **A stage that writes into a shared place (a hardcoded `/tmp`, `$HOME`) is
  no longer halted.** It is recorded. That coverage was never real — the same
  hit was just as often someone else's — and prevention lives elsewhere: the
  model's writes are fenced by permissions (#1919, #2174), engine and plugin
  temps are rooted in the job folder (C10, `zbuild_engine_tmpdir`), and tests
  may not write to fixed system-temp paths (SPEC-4l).
- **A non-writer that commits its change evades the content check** (the
  snapshot is relative to HEAD). The commit is in the branch history, where a
  reviewer sees it; judging HEAD moves would blame intake for doing its job.
- **Concurrent members of one stage share one worktree.** Under `map:` or a
  parallel group, a write by one member is attributed to each member whose
  window it fell in. That stays inside the run and inside the stage, which is
  where the disposition lands anyway.
- **Ignored files are not seen** (`git status` excludes them). A build output
  under `.gitignore` is not a change to the code under review.

### Verification

```bash
bash tests/integration/write-boundary-ownership-test.sh   # O1–O11
bash tests/unit/write-boundary-allow-and-guards-test.sh   # split from the sweep test
bash tests/unit/write-boundary-sweep-test.sh              # SPEC-1/1b/4h/4i restated
bash tests/integration/write-boundary-dispatch-test.sh    # SPEC-2/4/6 restated
bash tests/unit/write-boundary-window-test.sh             # SPEC-8 restated
bash tests/integration/per-run-state-isolation-test.sh    # prints a failed nested runner's output
```

### C12 amendment: undo and retry (2026-09-27)

C12 made the first worktree change by a non-writer `broken`, and `broken`
halts the run. #1845 run 36332698182 paid for that immediately: a judge
(spec-correspondence) edited one failing test once, and a run with 4½ hours of
budget left stopped. The judge had been told to "RESOLVE" three findings it had
no business fixing — that cause is removed separately (ADR-055 amendment below),
but a stage that misbehaves once should cost a retry, not the run.

- **Always undo.** `write_boundary_mark` now stores the content of every path
  already differing from HEAD (`git hash-object -w`), so the undo brings back an
  earlier stage's uncommitted work exactly — not HEAD's version of it. A clean
  path goes back to HEAD, a new file is removed, a deleted file returns. The undo
  is verified: the worktree must match the pre-dispatch snapshot again.
- **First offence → `unusable`.** A per-stage marker
  (`runtime/write-boundary-reverted.<stage>`, naming the paths) makes the verdict
  reader resolve the stage to `unusable`, which the engine's response table
  retries. A new dispatch of the stage clears it.
- **Second offence by the same stage in the same run → `broken`.** The count is
  per stage (`runtime/write-boundary.<stage>.offences`); another stage gets its
  own first chance. An undo that could not complete also halts.
- The recorded event is the same `stage.write_boundary.violated`, with
  `action=reverted` on the first offence.
- **The halt says why** (amended 2026-10-26). The reason the run stops with is
  "<stage> changed files in the repository that it may not change: <paths>",
  not the stage's own result. #1801 run 40390919951 halted saying "21 of 818
  tests failed", and then naming the next stage.

Verification: `tests/integration/write-boundary-revert-test.sh` (D1–D6).

## Amendment — in the artifacts folder a stage writes only its own (2026-10-14, #2379)

#2174 made every other plugin's declared outputs read-only to a stage. Every
other file already in the shared artifacts folder stayed writable: another
stage's notes, its attempts, the run's stage reports. Now each model call is
denied editing every file already in the artifacts folder except the stage's
own declared outputs and its own notes file
(`_lc_artifacts_left_deny`, `core/plugin-registry/write-ownership.sh`). A folder
holding nothing of the stage's is denied as `<dir>/**`, which also covers files
written into it later. Private paths are denied to every stage (ADR-004,
amendment of 2026-10-14). Enforced by `tests/integration/artifacts-write-ownership-test.sh`.

## References

- `core/pipeline/stage-scratch.sh` — the resolver (§2)
- `core/pipeline/write-boundary.sh` — mark and check, the enforcement entry points (C9)
- `core/pipeline/write-boundary-sweep.sh` — its watch list, allow list, sweep and classifier (C9)
- `core/plugin-registry/lifecycle.sh` and `hook-call-once.sh` — `plugin_hook_call`, the dispatch chokepoint (§3, C9)
- `core/plugin-registry/output-paths.sh` — the shared declared-output resolver (C9)
- `scripts/lib/shape-floor.sh` — `_sf_is_schema_append_only`, the exemption C9's schema append depends on
- `core/pipeline/verdict.sh` — `runner_read_stage_disposition`, the verdict precedence branch (C9)
- `config/write-boundary-watch.txt` — watch locations (C9)
- `config/write-boundary-allow.txt` — allowed roots (C9)
- `core/pipeline/strategies/common.sh` — `_strategy_orch_scratch_dir`, the per-run precedent §2 copies
- `scripts/lib/env-scrub.sh` — the `ZBUILD_*` scrub that makes `TMPDIR` the only channel to the model (§3)
- `scripts/lib/worktree.sh` — the `/var/folders` hazard (§4) and the stale CI note #1918 corrected
- `.github/workflows/zbuild-pipeline.yml` — the artifact upload (§5)
- #1809 (declared outputs as a write boundary), #1920 (C11, operator-invoked reclamation), #1780 (the unpushable workflow diff), #1638 (state moved outside the workspace), #1873 (the unset-until-gone scrub loop)
