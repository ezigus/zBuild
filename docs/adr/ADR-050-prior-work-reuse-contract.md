# ADR-050 — Prior-Work Reuse Contract (durable artifact store + per-stage self-seeding)

**Status:** Accepted (2026-07-23)
**Amended:** 2026-11-29 (#2652) — §7: a run that names its work branch (`ZBUILD_WORKSPACE_BRANCH`, as CI sets it) pushes the state after each stage, not only at the end (#2187), the deliver run included
**Amended:** 2026-10-13 (#2363) — §11: an attempt that ends in error leaves the stage's last good output in view; §9: what the issue's work has changed is said once, at the top of Previous work, against the commit the work started from — the per-stage "what moved since it last ran" line and its record are gone.
**Amended:** 2026-10-12 (ADR-067 §8 prompt contract) — §9: a rerun of an issue continues it. Hydrate puts an earlier run's outputs back in their live places; there is no separate restored area, no "earlier run" label, and a stage judges or refines the latest output whichever run wrote it. §5's restored tier and §8 are withdrawn.
**Amended:** 2026-10-06 (#2326) — §8: anything a stage reads from an earlier run's saved work is labelled as that run's, for reference only, wherever it shows (input index, prompts, input events), and a stage that judges results never counts it as this run's result.
**Amended:** 2026-10-06 (#2324) — design-gate no longer writes `data.design_sha`; its only reader was the reuse rule #2299 withdrew. Every statement below now names its test.
**Amended:** 2026-10-05 (#2299) — design always runs. The #2225 rule that kept a prior run's design without a model call is withdrawn; a restored design reaches the prompt as a reference to check (§6: never skip the stage on the basis of prior output).
**Amended:** 2026-09-16 (#2111) — a run that ends `aborted` with `reason=llm_rate_limited` (ADR-054 §6) persists like any other outcome; re-adding the trigger label after the reset resumes from the state branch. The daemon's completion comment names the reset text so the operator knows when.
**Amended:** 2026-08-23 (#141) — §7: git is the store, the folder is the working copy, and the push moves from CI into an always-run `persist` stage (ADR-059)

**Confirmed unchanged:** 2026-08-12 (#1768, ADR-055 §1.2) — ADR-055's data contract was reviewed against this one and prior-work reuse is deliberately **outside the input model**. It is not a declared input, not a third source kind, and not `external`. §1 below is the reason: a stage detects *its own* prior artifact in its own working area, so there is no producer to resolve and no wire to declare. Modelling it as an input would require the engine to know that `build`'s prior `build_summary` belongs to `build` — exactly what §1 forbids. No change to this ADR.

> **Memory type.** This ADR governs **prior-work memory** — the durable output of a
> prior run of the _same issue_ (a design.md, a work branch, an open PR) that a
> later run reuses as advisory seed. It is distinct from the **pipeline-resume
> memory** of [ADR-006](ADR-006-resume-contract.md): resume _skips_ completed
> stages to continue an interrupted run; this contract makes every stage _re-run_,
> seeded from prior work. The two are orthogonal and may coexist.

## Context

Re-triggering a dogfood for an issue that already had a run threw the prior work
away or aborted: CI `state/` is ephemeral (gitignored), so plan/design/impact/etc.
were regenerated from scratch; intake refused an existing remote branch; and the
PR stage aborted when a PR already existed. The observed cost was real — a correct
~2-hour run (issue #1569) was discarded and re-done, then aborted on a stale PR.

We want the opposite: **every stage runs, and each stage picks up its own prior
work as advisory input** ("reference it, don't blindly trust it, improve from
there"), identically locally and in GitHub CI, and for BOTH intra-cycle iterations
and cross-run restarts — through one mechanism, not two code paths.

This must hold without violating the plugin contract ([ADR-001](ADR-001-plugin-contract.md))
or the stage-agnostic mechanics rule ([ADR-047](ADR-047-stage-agnostic-mechanics.md)):
the engine must not learn stage names or artifact meanings.

## Decision

### 1. Two layers, strict separation

- **Engine / orchestrator = generic, stage-agnostic persistence.** It never knows
  which stages exist or what any artifact means. Its sole job: whatever a stage
  saved to the run's artifact area is preserved and restored into a consistent
  location so it is available to a later run. It snapshots a _directory_; it never
  branches on stage identity.
- **Stage plugin = self-detection + consumption.** A stage knows only ITS OWN
  artifact. It asks "is my prior output present in my working area?" and, if coded
  to, reuses it as advisory seed. A stage NEVER reaches into pipeline state, run
  history, or resume logic — detection is just "does my file exist here?", which
  the engine's generic restore guarantees.

### 2. Durable store = a separate state branch (never merged to main)

The engine persists the artifact area to a sibling branch **`zbuild/state/issue-<N>`**,
distinct from the work branch `zbuild/issue-<N>-ci`.

- It is **never part of the work branch's history**, so it cannot merge to main and
  never pollutes the PR diff. (Legacy shipwright committed state into the _work_
  branch with no strip-before-merge, so its snapshots would reach main; the separate
  branch fixes that while keeping the "durable on a branch, restored by fetch" shape.)
- It is a real branch (not a hidden `refs/…` ref) so a stored document has a
  browsable GitHub blob URL — e.g. design.md is linkable.
- Snapshots use git plumbing (`hash-object` → `commit-tree` → `update-ref`) so they
  **never touch the working tree or the real index**. Restore uses `git archive`.

### 3. What is stored, and what is NOT

- **Stored (durable):** the work branch (code commits), the GitHub PR, and the
  snapshotted artifact area (each stage's primary artifact — plan.json, design.md,
  impact.json, build-summary.json, lens-*.json, scope-manifest.md, …).
- **Not reused (always re-evaluated fresh):** the verdicts of **deterministic
  gates** — test, shape-floor, acceptance-gate, secret-scan, gate-aggregator,
  design-gate, review-aggregator. They are cheap and deterministic, and reusing a
  stale "pass" against changed code is a correctness hazard (it produced observed
  false-greens). Gates re-run against current git state every time.

### 4. Persist timing

Commit a snapshot at **each stage boundary** (so a mid-run crash/rate-limit still
leaves every completed stage recoverable); **push the state branch once at the end**,
pass or fail (reusing the existing `if: always()` push step). Identical snapshots
are no-ops (no empty commits).

**Amendment (#1878) — the snapshot was never invoked at all.** As shipped in #1581
its only call site sat inside the runner's **legacy linear stage loop**
(`runner.sh`, the `for stage in "${active_stages[@]}"` loop). That loop is
unreachable for every shipped template: a template containing a `cycle:`, `map:` or
`parallel:` unit sets `_run_dispatch_units=1`, and every terminal branch of the
dispatch-unit block above it returns. Both `simple.yaml` and `deployed.yaml` yield
cycle units, so the linear loop never executes — and the store was therefore always
empty, which is why the restore on the live path always found nothing. This is item
1 of #1807.

The snapshot is now one helper (`_runner_snapshot_artifacts`) invoked from the
**live** dispatch-unit completion sites — the `stage:` arm (leaf stages: intake,
plan, impact, pr), the parallel-group arm, the map-group arm — and from the cycle
orchestrator's single member-completion funnel
(`_cycle_emit_member_dispatch_complete`, rc=0 only, matching the leaf contract) so
that `design`, `design-gate` and the whole of `build_test_cycle` are covered.

The call in the legacy loop is left in place and now routes through the same helper:
it is unreachable today, but leaving a *divergent* copy behind is how this class of
defect is manufactured. #1807 owns removing the loop; until then the two paths agree.

**Amendment (#1878) — persistence is advisory but never silent.** A snapshot
reports one of `saved | empty | unchanged | failed` on
`_ARTIFACT_PERSIST_LAST_STATUS`, and a failure carries the failing git operation
and its stderr on `_ARTIFACT_PERSIST_LAST_REASON`. The engine emits
`artifact.snapshot.failed` / `artifact.restore.failed` accordingly. Previously the
call site swallowed stderr and the library returned `0` for genuine no-ops, so the
engine reported `artifact.snapshot.saved` for a snapshot that had saved nothing —
and a real failure produced no signal anywhere. A single unstageable file now
skips-and-counts rather than discarding the whole snapshot.

**Amendment (#1921) — persist's own result joins the store, and what `pushed: null` means.**
Every stage's result file reaches the state branch except the one whose job is
durability. `persist_run` wrote `persist-result.json` *after* its only snapshot, so
the snapshot could never contain it, and the work branch carries code only —
measured on `zbuild/state/issue-1836`: 90 commits, eight `*-result.json` files, no
`persist-result.json` in any of them. The stage with no durable record of itself is
the one an operator most needs a record of, because its failure mode is silence.

The order is now: snapshot → **write the result** → snapshot again → secret gate →
push **once** (§4 unchanged) → rewrite the local copy with the push outcome. The
second snapshot exists because the first cannot contain the file that describes it.
The gate moved *after* the write so it scans `persist-result.json` too — nothing
reaches origin unscanned.

**The second snapshot AMENDS the first rather than stacking on it**, so the branch
gains exactly **one** commit per persist run. A second commit whose only delta is a
status file is precisely the empty-commit spam this section already rules out.
Amend is opt-in per call and used *only* when the caller created the current tip in
that same invocation: when persist's own snapshot reports `unchanged` or `empty` it
created nothing, the tip belongs to an earlier stage boundary, and amending there
would silently delete a legitimate commit. In that case the second snapshot extends
normally — still one commit.

**The branch copy carries `data.pushed: null`, and that does not mean the push
failed.** A push cannot record its own outcome; recording `false` would be a lie
whenever the push then succeeded, which is the common case. The authoritative value
is in the **local** `persist-result.json` and in the CI job log. `null` reads as
"not attempted at the time this was written". Anything reading the branch copy and
treating `null` as failure is reading it wrong — this paragraph exists because that
misreading is the same class of defect #1921 was filed to eliminate.

Note this is *stored, not reused* — the same category §3 already puts deterministic
gate verdicts in. Nothing seeds from it; it is a record.

**Amendment (#1878) — push order.** The state-branch push runs **before** the
work-branch push in `zbuild-pipeline.yml`. Both live in one `run:` block and the
work push legitimately `exit 1`s on failure, which previously skipped the state
push entirely — the durable store was sacrificed to a work-branch failure, which is
precisely the case it exists to survive (observed on run 31798796692, where the work
push was rejected under #1780).

### 5. The unified prior-output seam (one path for cycle AND restart)

Consuming stages read prior work through a single helper
`scripts/lib/prior-output-reader.sh` → `_read_prior_output <artifact>`, with one
resolution order (first hit wins):

1. **This run's latest output** (`${ZBUILD_STATE_DIR}/artifacts/<artifact>`) — the
   file the stage wrote, on any try of any loop. (Amended 2026-10-11, ADR-068 §8:
   the intra-cycle copy `ZBUILD_CYCLE_FEEDBACK_DIR/prior_<field>.txt` and the
   attempt-record fallback are removed; the engine keeps no copy of a stage's
   output. #2252 had already put this run's own output before the restored one.)
2. ~~**Cross-run restored** (`ZBUILD_RESTORED_ARTIFACTS_DIR/<artifact>`)~~ — withdrawn
   by §9 (2026-10-12): hydrate puts an earlier run's outputs in their live
   places, so tier 1 is the only one.
3. Not found → empty, `return 0` (silent-fail).

A stage does not choose _which_ source supplied the content; it injects the
result into its prompt as an advisory `## PRIOR <X>` section. Amended by §8
(#2326): when the source is the earlier run's copy, the section says so —
`_prior_output_path` returns the path, and `prior_output_is_earlier_run` tells
the stage which kind it got.

### 6. Stage-authoring contract (what a new stage MUST do)

A plugin author, when creating or changing a stage, MUST observe:

- **Declare a primary artifact** (manifest `outputs:` with `primary: true`). That
  file — and only what the stage writes to the artifact area — is what gets
  snapshotted. The engine needs no per-stage code.
- **To reuse prior work**, read via `_read_prior_output` and treat the result as
  **advisory** ("reference, don't fully trust; verify against current inputs").
  Never skip the stage on the basis of prior output; never read pipeline/run state.
- **If the stage is a deterministic gate**, it MUST re-evaluate current state and
  MUST NOT reuse a prior verdict.
- **Never write anything that must not reach main into the work branch** — durable
  cross-run state belongs on the state branch (engine-managed), not in the code diff.

> **Resume boundary (issue #1805, ADR-006 §3.6).** The invariant above — "never
> skip the stage on the basis of prior output" — applies to **new runs**. A
> **resume** continues the same run rather than starting a new one: it restores
> completed-stage artifacts from the git state branch and skips stages already
> marked `complete` in the persisted state. Resume semantics are governed by
> [ADR-006](ADR-006-resume-contract.md); this ADR's reuse rules do not apply
> to a resume because a resume continues the same run, not a new run.

Enforced by: `tests/integration/resume-fresh-run-test.sh` DSFRSH-2 (new-run side); `tests/integration/resume-entry-points-test.sh` DSENTR-1 (resume side).

### 7. Amendment (#141) — git is the store, the folder is the working copy, and every run pushes

**Status:** Accepted (2026-08-23). See [ADR-059](ADR-059-issue-vs-run-keying.md) §3.

This ADR is already keyed by the issue, so ADR-059's layout does not compete with it. What ADR-059
settles is **which of the two is authoritative**, because there are now two places an issue's prior
work can live: the state branch above, and the on-disk `issues/<N>/artifacts/` directory.

**Git is the store. The folder is the working copy. On a disagreement, git wins.**

The disk is not a second store and does not gain independent authority by being closer to hand. It
is what a run reads and writes during its life; §2's branch is what survives it.

**The push moves out of CI and into the pipeline.** §4 says *"push the state branch once at the end,
pass or fail"*, and the #1878 amendments below add ordering and advisory-failure rules on top of it —
all of which read as engine behaviour. They are not. `core/state/artifact-persist.sh` has **no `git
push`**; it writes a local ref. The only state-branch push in the repository is a shell block in
`.github/workflows/zbuild-pipeline.yml`. A local run therefore snapshots to a branch nobody ever
sends anywhere, which is why #1921 measured hundreds of local commits and zero on origin.

ADR-059 §3 fixes this by making persistence a **stage** rather than engine code:

- **hydrate**, before intake — pulls the state branch into the folder. Git wins; it overwrites.
- **release**, at the end, **always-run**, short timeout — frees live resources, deletes nothing.
- **persist**, at the end after release, **always-run**, longer timeout — snapshots **and pushes**.

`_artifact_persist_restore` (`core/pipeline/runner.sh:1813`) becomes hydrate; the RUN-END snapshot
and the push become persist. This file stays as the shared library both stages source.

**Corrected 2026-08-23 (#1071).** An earlier draft said `_runner_snapshot_artifacts` "becomes
persist", which reads as moving it wholesale. §4's per-stage-boundary snapshots — six call sites —
are that section's own design and **stay engine-side**. The persist stage owns what never existed:
a final snapshot at run end, and the push. `_artifact_persist_push` is new in this file; nothing
in it has ever pushed before. The #1878 amendments survive intact and finally have somewhere to be enforced: the
push-order rule becomes stage order in the template, and the "advisory but never silent" rule
becomes the persist stage's own disposition.

**§3's exclusion is unchanged and gets no relaxation here.** Deterministic gate verdicts are still
*"always re-evaluated fresh"*. That rule exists because reuse produced **observed** false greens, and
a durable, pushed, cross-machine store makes stale-verdict leakage easier rather than harder.
Widening what may be reused is a separate decision from moving where work lives, and must not ride
along with it.

**A hazard was flagged here and is now DISPROVEN — recorded rather than deleted, because the
reasoning is what stops it being re-invented.** The claim was: *git wins* plus *persist failed*
loses unpushed work, because a re-run would overwrite newer local artifacts with an older git copy.
Building #1074 showed the sequence cannot happen:

- **Restore never writes over live artifacts.** It extracts into a separate `restored-artifacts/`
  area, and `input-resolve.sh` reads the live path first — a stage's own output is never replaced
  by an older copy of itself.
- **Fetch cannot move a local snapshot.** `git fetch` updates only the remote-tracking ref;
  `refs/heads/<branch>` is untouched, so unpushed work survives.
- **The local ref wins on read, deliberately.** `_artifact_persist_restore` prefers
  `refs/heads/<branch>` over `refs/remotes/origin/<branch>` precisely because the local one may hold
  more. "Git wins" is about **durability** — where work survives a dead laptop — not about read
  precedence.

So hydrate needs no "local is newer" detector and persist needs no failure marker. What hydrate
does need, and what was actually missing, is the **fetch**: on a fresh clone neither ref exists, so
restore reported "first run" for an issue with plenty of prior work.

### 8. Amendment (#2326) — an earlier run's work is labelled, and never counted as this run's result

**Status:** Withdrawn 2026-10-12 by §9. Accepted (2026-10-06). The same rule ADR-063 §5 (#2325) applies across the rounds of one run,
applied across runs.

A stage may read what an earlier run saved (restored into `$ZBUILD_RESTORED_ARTIFACTS_DIR`). That work
was not produced by this run, and the earlier run's result may not have been accepted. Until #2326
nothing said so: a declared input with no copy from this run fell back to the earlier run's copy
silently (#2095 keeps that fallback), the index and the prompt listed it like any other input, and
review-aggregator would have counted a lens's verdict from last run for a lens that wrote nothing this
run.

- **Labelled everywhere it shows.** One wording, defined once (`ZB_EARLIER_RUN_LABEL` in
  `scripts/lib/prior-output-reader.sh`): *"from an earlier run — reference only, not this run's
  result"*.
  - The input index (`stage-inputs/<stage>.json`) lists every path served from an earlier run's copy
    under `earlier_run`. A path from this run is not listed; with none, the key is absent.
  - The prompt's input block puts the label next to each such path and says what it means.
  - The engine records each one as a `stage.input.earlier_run` event (`stage`, `input`, `path`).
  - A stage that seeds itself from its own earlier work — design, plan, impact, build's prior summary —
    labels it when it came from an earlier run, and only then.
  - Notes an earlier run saved as it went (the checkpoint, ADR-063 §5) appear under
    `### NOTES FROM AN EARLIER RUN (reference only)`, not as this stage's own exploration to build on.
- **Never counted as this run's result.** A stage that judges results — a gate (`convergence: gate`) or
  a stage that aggregates others' results (`aggregates:`, e.g. review-aggregator) — is never handed an
  earlier run's copy. For it, a result this run did not produce is missing: an optional input is
  handed over as this run's (absent) path, and a required one refuses the dispatch (`INPUT_MISSING`).
  This extends §3 from the gate's own verdict to every result a gate reads.
- **Hand-overs keep working.** A stage that does not judge still reads the earlier copy when this run
  has none (#2095); it is labelled, not withheld.

### 9. Amendment (2026-10-12) — a rerun of an issue continues it

**Status:** Accepted (2026-10-12). Supersedes §5's restored tier and §8.

An earlier run's outputs are earlier versions of each stage's output, exactly as an earlier try in the
same run is. One rule covers both: **a stage's latest output is the live file, whichever try or run wrote
it** (ADR-068 §8).

- **Hydrate puts them in the live places.** The hydrate stage extracts the state branch to a staging
  folder and copies every file into the run's `artifacts/`, skipping any the run already has (a live
  file is this run's own, and newer). `stage-io/` is left out: it records one run's model calls and is
  no stage's output (amended 2026-10-14, after #1801's rerun shipped a two-day-old one). There is no `restored-artifacts/` area and no
  `ZBUILD_RESTORED_ARTIFACTS_DIR`; the reader (§5), the input index and design read one place.
- **No label.** Nothing says "from an earlier run". Previous work opens with one line naming the files
  this issue's work has changed so far, against where its branch left the default branch, so a rerun
  still lists what earlier runs committed (amended 2026-10-14; it compared against the commit intake
  recorded, and #1801's rerun said "none") — the same for every stage, so said once (ADR-067 §8, amended 2026-10-13 by #2363; until then
  each stage carried its own "since it last ran" line and a per-stage record of it). The issue text is
  read once per run, so no line says whether it changed.
- **A result still counts only if its stage's latest run wrote it.** A stage that runs again and writes
  no result has none (`stage_result_is_current`, ADR-068 §8) — that safeguard is per dispatch and
  unchanged.
- **Intake always reads the live issue** (it already did, failing closed on an unreadable one, #1804).

### 10. Amendment (2026-10-12) — no changes, no save

**Status:** Accepted (2026-10-12).

Nothing is saved unless the run has changed it. A snapshot whose content matches the state branch's tip
makes no commit (§4, already so). The run's code reaches its work branch only when HEAD carries commits
past the commit the run started from, which the engine sets before any stage (`ZBUILD_RUN_START_COMMIT`,
ADR-052 amendment #2367; intake recorded it until then); with no starting commit set, a stage end pushes
nothing. #1801 run 38290215955 broke
this: the end of hydrate, which runs before intake, found no baseline, skipped the check, and
force-pushed main over the branch's six earlier commits, so plan was handed an earlier run's findings
about code that was no longer there.

### 11. Amendment (2026-10-13, #2363) — a failed attempt leaves the last good output in view

**Status:** Accepted (2026-10-13).

An attempt that ends in error produced no output, so it must not hide the output the stage last did
produce. The live result file still says the attempt failed — the engine reads its verdict as it does
every result — and Previous work, under that stage, also lists **its last good output, from an earlier
attempt**: the files of the newest archived attempt (`artifacts/attempts/<stage>/…`, every dispatch's
own copy, #2183) whose primary result is not an error and that holds every output the stage marks
`required: true`, not empty, and that output's summary (amended 2026-10-14: #1801's rerun named attempts
that had written no design.md). #1801's plan timed
out four times; each attempt's error record replaced the one plan it had written, so the next attempt
had no plan to keep.

A stage that writes its output as it works keeps what it wrote: a valid output on disk that the attempt
wrote counts, even when the attempt's model call was cut off (plan, #2363; design, whose prompt since
#2376 tells it to write design.md early and update it as it goes).

## Consequences

- Re-triggering an issue continues the prior attempt instead of restarting it:
  intake adopts the existing branch, stages seed from prior artifacts, the PR is
  updated rather than duplicated.
- The engine stays stage-agnostic (upholds ADR-047); the plugin contract (ADR-001)
  gains an artifact/reuse obligation but no new engine coupling.
- The state branch accrues history per issue; it is disposable and never merged.
- Deterministic-gate freshness is guaranteed, avoiding stale-pass false-greens.
- A new operational branch namespace (`zbuild/state/*`) must be excluded from any
  label/PR automation and from branch-cleanup that assumes work branches.

## Implementation Notes (#1581 / PR #1582)

Foundation landed in PR #1582:

- `scripts/lib/prior-output-reader.sh` — `_read_prior_output` (the unified seam, §5).
- `core/state/artifact-persist.sh` — `_artifact_persist_snapshot` / `_artifact_persist_restore`
  (git-plumbing snapshot to `zbuild/state/issue-<N>`, working-tree-safe; §2, §4).
- `plugins/agent/intake/plugin.sh` — adopts an existing remote work branch
  (`intake.branch.adopted`) instead of refusing.
- `plugins/tool/pr-open/plugin.sh` — reuses an existing open PR (`status=updated`)
  instead of aborting.

Follow-up — LANDED (makes the foundation live):

- Runner integration (`core/pipeline/runner.sh`): restore prior artifacts once at
  startup, exporting `ZBUILD_RESTORED_ARTIFACTS_DIR` at the restored `artifacts/`
  subdir; snapshot the artifact area to the state branch at each completed stage
  boundary. Both best-effort and stage-agnostic (the engine names no stage).
- Consumer wiring: design & build route their existing prior-work readers through
  `_read_prior_output` (design also emits a state-branch blob link); plan, impact,
  and review-lens read their own prior artifact and inject a `## PRIOR X` section —
  gated on `ZBUILD_RESTORED_ARTIFACTS_DIR` (cross-run restore only) so a leaf stage
  never picks up stale cycle env or its own same-run output.
- CI workflow (`.github/workflows/zbuild-pipeline.yml`): fetch the work + state
  branches into remote-tracking refs before the run (so intake can ADOPT the work
  branch and the runner can RESTORE the state branch); push the state branch pass
  OR fail.
- pr-open: the 0-commit preflight is remote-aware — if `origin/<work-branch>` has
  commits it proceeds to reuse/open the PR instead of aborting (fixes the #1570
  cold-start "nothing to ship").

Deterministic gates are intentionally left to re-evaluate fresh (§3).

## Amendment (2026-09-29, #2225): the run's resume intent reaches every stage

Prior-work reuse had no switch a stage could see. After a usage-limit abort,
re-adding `zbuild-run` starts a new run that `hydrate` seeds with the old
artifacts — but nothing told a stage it was a resume, so design ran again every
time (~20 min on #1835 and #1837) and the loop's rounds reset.

- **One variable, `ZBUILD_RESUME`**, exported by the runner before any stage
  runs: `1` by default (reuse prior work), `0` with `--no-resume` — and
  `ZBUILD_RESUME=0` in the environment is the same as the flag, as
  `ZBUILD_SELF_HOST=1` is for `--self-host`. The pipeline workflow has a
  `no_resume` input (like `dry_run`); the daemon leaves the default.
- **`0` recreates.** `hydrate` restores nothing. It still fetches and adopts the
  saved-work history, so the next snapshot extends it instead of force-pushing a
  new one over it (review #2229).
- **Each stage decides what `1` means for it.** Plan continues from its
  checkpoint; test-author and build from their committed files. design
  always runs (amended by #2299, below): the restored design is in its prompt
  as a reference, never kept as this run's design.

Verification: `tests/unit/resume-default-test.sh` (R1–R4).

## Amendment (2026-10-05, #2299): design always runs

The #2225 bullet above first let design keep the prior run's design without a
model call when design-gate had passed that exact `design.md`, spec-coverage had
found it covered, this run had no design yet, and `intake.md` was unchanged.
That rule never asked whether the run that wrote the design succeeded, or
whether the design was ever built and tested. #2035 run 37289704344 kept run
37262225813's design in 1 second; that design had been rewritten in the failed
run's last round (SPEC-2/3 relabelled `[guard]`), never tested, and the relabel
went straight into PR #2298. The prompt already tells the model to treat a
prior design as a reference to verify against the current inputs; a skip means
no model ever reads that line.

- **design makes its model call on every run**, resumed or not. It emits no
  `design.reused` (the event is gone).
- **A restored prior design is a reference.** It reaches the prompt under
  `## PRIOR DESIGN (a previous attempt on this issue — a hypothesis, not a
  fact)`, with what has moved since, as §6 and #2172 require.
- design-gate no longer records the hash of the `design.md` it judged
  (`data.design_sha`, removed by #2324): nothing read it once the reuse rule
  was gone.

## Amendment 2026-11-23 (#2588) — the engine's own tokens never leave in a saved file, and a refused push says why

- **The engine's own secrets never leave the machine in a saved file.** These are the job's GitHub tokens (`GH_TOKEN`, `GITHUB_TOKEN` and the enterprise forms), `CLAUDE_CODE_OAUTH_TOKEN` and `ANTHROPIC_API_KEY`. Their values are replaced by `<secret>` in every file before a file is staged into a state-branch snapshot, and before the workflow uploads the state dir (`_artifact_persist_mask_secrets`, `core/state/artifact-persist-mask.sh`). The commit that is pushed therefore never holds one, and a file is rewritten whole, never half-written. The run's state is then saved instead of the push being refused, or the token being revoked by GitHub's push protection as in #2532 run 45102665787.
- **Any other credential is still refused, as before.** It is not masked: hiding a foreign credential would hide a real leak. Text the engine posts (status and completion comments, PR bodies) is built from these masked artifacts and from events; it is not scanned separately here. The shared scan also knows GitHub's tokens now (`ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_`).
- **A refused push's reason keeps GitHub's words.** Banner rules and `remote:` prefixes are set aside, the job's token is masked, and the reason is capped at 1500 characters. Before, a 300-character cut kept only the banner.

## Amendment 2026-11-25 (#2611) — §3: a file named after one item is in a folder for its type, and is cleared as that type

Every file in `artifacts/` is saved and put back, so a file named after one item — a SPEC, a changed file, a requirement — outlived the item: on #2533 run 45644128060 a negative-control log for a SPEC design had since merged away came back in every run, and on run 45537497322 items an earlier run had handed to build kept their old verdicts for a round.

- `artifacts/negctl/` holds `negctl-<spec>.log` (`scripts/lib/acceptance-negctl.sh`) and `artifacts/reachability/` holds `reachability-<file>.log` (`scripts/lib/acceptance-reachability.sh`). The gate empties both when it starts (`plugins/tool/test/lib/acceptance-check.sh`).
- `artifacts/handoffs/` holds the judge hand-offs (`<kept>-handed-<item>`, `<kept>-handoffs-<item>`, `scripts/lib/judge-handoff.sh`). A hand-off lives from one stage to the next within a run: hydrate drops an earlier run's before it puts that run's work back (`_artifact_persist_drop_run_only`), with the hand-off files and the negctl and reachability logs saved before their folders; a resumed run's own are put back, so a part still waiting keeps waiting.
- Nothing outside these folders is cleared: not the finding ledgers, not each stage's latest output, not `attempts/`. (`authored-testfiles/` was already emptied by test-author before each write.)

## Amendment 2026-11-29 (#2652) — §7: a run with a named work branch pushes its state after each stage

§7 says the persist stage owns the final snapshot and the push. Since #2187 a run that names its work branch (`ZBUILD_WORKSPACE_BRANCH`, as CI sets it) also snapshots and pushes the state branch, and its commits, when each stage ends (`_runner_snapshot_artifacts`, `core/pipeline/runner-halts.sh`), so a run killed mid-way leaves its work on origin. This was not written here; it is now. It holds for the CI deliver run (ADR-057, 2026-11-29), which has no persist stage: its state is pushed after `hydrate` and after `pr`, recording pr's result. The engine's own tokens are masked in each push, as in persist's (#2588), so the App token the deliver run holds as `GH_TOKEN`/`GITHUB_TOKEN` never leaves in a saved file.

## Enforced by

- §3 amendment 2026-11-25 (#2611: a folder per type, cleared by type) → `tests/integration/acceptance-gate-test.sh` S8 (#2611: an old log is gone; nothing else is cleared); `tests/unit/hydrate-stage-test.sh` SPEC-1 (#2611: an earlier run's hand-offs and old logs are not put back), #2611 review (a resume keeps its own); (was checks-handoff-test.sh TH2, the hand-off in its folder — gone with #2679: a hand-off is an answer on the record)

- §7 amendment 2026-11-29 (#2652: a named work branch pushes after each stage) → `tests/unit/stage-work-saved-test.sh` SPEC-2, SPEC-3 (#2187); the tokens masked → `tests/unit/persist-secret-mask-test.sh` M2

- 2026-11-23 amendment (#2588: own tokens masked before a push or upload; GitHub tokens scanned; a refused push says why) → `tests/unit/persist-secret-mask-test.sh` M1–M7 (M7: the snapshot commit holds `<secret>`)

- §1 (the engine snapshots a directory, never a stage: files with names no stage has round-trip; the persistence code names no plugin) → `tests/unit/prior-work-reuse-contract-test.sh` C1
- §2 (state branch, never in work-branch history; snapshots never touch the working tree) → `tests/unit/artifact-persist-test.sh`
- §3 (a deterministic gate never reuses a prior verdict: no gate plugin reads prior work; design-gate and gate-aggregator judge the current state despite a restored pass) → `tests/unit/prior-work-reuse-contract-test.sh` C3
- §4 (a snapshot at each stage boundary; a failed snapshot never aborts the run) → `tests/integration/artifact-snapshot-runner-test.sh`
- §4 (#1921: persist's own result joins the store; the secret gate runs before the push) → `tests/unit/persist-stage-test.sh`
- §5 (`_read_prior_output` order; no restored tier, §9) → `tests/unit/prior-output-reader-test.sh` T2; `tests/unit/own-run-artifacts-first-test.sh` O5–O8
- §6 (never skip a stage on the basis of prior output — design always runs, the prior design is a reference in its prompt; new-run invariant governs new runs; resume governed by ADR-006) → `tests/unit/resume-default-test.sh` R5–R11 (#2299); `tests/integration/resume-fresh-run-test.sh` DSFRSH-2 (new-run side); `tests/integration/resume-entry-points-test.sh` DSENTR-1 (resume side)
- §7 (persist is an always-run stage) → `tests/unit/template-always-run-test.sh`
- §10 (no changes, no save: with no starting commit set a stage end pushes nothing and the work branch on origin is untouched; with no commits past it, nothing is pushed) → `tests/unit/stage-work-saved-test.sh` SPEC-8, SPEC-9
- §10 (the starting commit is set by the engine before any stage, hydrate included) → `tests/integration/engine-run-branch-test.sh` E1
- §7 (the local ref wins on read: unpushed local work is what restore returns) → `tests/unit/hydrate-stage-test.sh` SPEC-2
- Implementation notes (the run adopts an existing remote work branch; the engine since #2367) → `tests/integration/run-branch-ahead-count-test.sh`
- Implementation notes (pr-open edits the existing open PR, never opens a second, and reports `status=updated`) → `tests/unit/prior-work-reuse-contract-test.sh` C5
- #2225 (`ZBUILD_RESUME` defaults to 1; `--no-resume` restores nothing yet still fetches and adopts) → `tests/unit/resume-default-test.sh` R1–R4
- #2324 (design-gate's result has no `design_sha`) → `tests/unit/resume-default-test.sh` R12
- §9 (hydrate puts an earlier run's outputs in the live places, keeping any the run already has; no restored area; stage-io/ is not put back) → `tests/unit/hydrate-stage-test.sh` SPEC-1, SPEC-6, SPEC-7; `tests/integration/prior-work-reuse-integration-test.sh` T4, T5
- §9 (no restored area is read: the index and the reader see only the live file) → `tests/unit/stage-input-resolve-precedence-test.sh` SPEC-3; `tests/unit/own-run-artifacts-first-test.sh` O1, O7
- §9 (no earlier-run label; one wording for design's latest design whichever run wrote it) → `tests/unit/stage-prompt-contract-test.sh` P2; `tests/unit/design-prior-hypothesis-test.sh` SPEC-5
- §9 (what the issue's work has changed, said once at the top against the default branch; no per-stage line or record) → `tests/unit/engine-blocks-shared-only-test.sh` B2, B2b; `tests/unit/stage-blocks-dispatch-test.sh` D2
- §11 (an attempt that ended in error shows the stage's last good output and its summary; the failure is still shown; an attempt missing a required output is not good) → `tests/unit/engine-blocks-shared-only-test.sh` B3, B3b
- §11 (a valid output the attempt wrote counts even when its call was cut off; one it did not write does not) → design: `tests/unit/design-writes-as-it-goes-test.sh` D4 (plan's W3–W5, I2, I3 went with the plan stage, #2445)
- #2111 (a run aborted with `llm_rate_limited` persists — persist pushes the state branch; the daemon's completion comment names the reset time and says to re-add the label) → `tests/unit/prior-work-reuse-contract-test.sh` C6

## References

- [ADR-001](ADR-001-plugin-contract.md) — plugin contract (this adds the reuse obligation).
- [ADR-006](ADR-006-resume-contract.md) — resume contract (skip-completed); distinct from this.
- [ADR-013](ADR-013-canonical-stage-list.md) — stage list / primary outputs.
- [ADR-015](ADR-015-stage-io-capture.md) — stage-io; the `## PRIOR X` sections ride the input banner flow.
- [ADR-047](ADR-047-stage-agnostic-mechanics.md) — stage-agnostic mechanics (engine names no stage).
- Issue #1581; PR #1582 (foundation: seam, `core/state/artifact-persist.sh`, intake adoption, PR reuse).
