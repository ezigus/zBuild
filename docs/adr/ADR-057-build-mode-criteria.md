# ADR-057: Build Mode — when work is dogfooded, built by hand, or needs a decision first

**Status:** Accepted (2026-08-12)
**Date:** 2026-08-12
**Issue:** #1768
**Amended:** 2026-11-29 (#2663) — one claim and one status comment for the whole run: the pipeline job keeps the claim when it hands its PR off, the deliver job runs under it, post-run finishes both; the known limit is gone; 2026-11-29 (#2652) — the merge gate is the required checks, run on a PR the zbuild-bot App opens from a delivery job of its own, with auto-merge on; gate 3b stays; 2026-08-22 (#1918) — §2 gate 3 narrowed to account for the human merge gate, and gate 3b added for a diff that cannot be pushed at all; 2026-10-09 (#1752) — §5 the self-grading snapshot copies every top-level `scripts/lib/*.sh`, and the closure only decides whether a run self-grades; 2026-10-09 (#2351, Dogfood by default) — §2 gates 2 and 3 are retired: a self-grading change and a change with a large blast radius are `Dogfood`, with no warning line; only gate 1 and gate 3b take work off the dogfood path
**Amends:** ADR-036 (§"Self-hosting note" — its rule that grammar-extending changes must be hand-landed was superseded by #1783 and never updated; see §5)
**Related:** ADR-023 (install isolation), ADR-047 (stage-agnostic mechanics — its own dogfood carve-out, §5), ADR-050 (prior-work reuse), ADR-055 (inter-stage data contract v2)

## Context

The zBuild Roadmap project carries a `Build Mode` field with three values: `Dogfood`, `By-hand`, `Design Decision needed`. Current distribution: **243 Dogfood, 37 By-hand, 16 Design Decision needed, 204 blank.**

**Nothing in the repository reads this field.** It is advisory — a signal to whoever picks the work up.

No document says when each value applies. Three criteria exist, scattered across two ADRs and an issue, none generalised:

- **ADR-036, "Self-hosting note"** — *"a dogfood that uses the new grammar cannot be validated by the installed (pre-`WIRING`) engine in the same run … Such grammar-extending changes are hand-landed, then installed."*
- **ADR-047, Implementation Notes** — *"a 'remove/rename a stage' change cannot be dogfooded through the pipeline itself — the running pipeline is the artifact being modified."*
- **#1819 (Phase 0 epic)** — *"it modifies the code that decides whether a run succeeded, so a run making the change reports success regardless."*

The consequence is that a marking cannot be checked. #1768 was marked `By-hand`; the marking was correct under §2 gate 1 and gate 3 below, and nothing recorded that, so it read as arbitrary and was queried. A field that carries a verdict without its reason is indistinguishable from a guess.

## Decision

### 1. First, the fact everything else follows from

**A dogfood run does not execute the code being changed.**

`.github/workflows/zbuild-pipeline.yml` clones `main` into `$RUNNER_TEMP`, *outside the workspace* — its own comment says *"so the pipeline cannot edit it"* — installs from there, invokes the shim, and **fails rather than falling back to the checkout copy**. Plugins resolve from the installed tree too. This was deliberate: an earlier version installed from the checkout, so a build stage editing `core/` changed the machinery evaluating its own next stage (#1305 never converged — the same accessors moved four times in five iterations).

So the question is **not** "can the run test this change?" — it almost never can; **CI does that**. The two questions that matter are whether the run's own verdicts can be trusted, and what a bad merge costs.

### 2. The gates, in order — first match wins

> **Amended 2026-10-09 (#2351) — Dogfood by default; gates 2 and 3 are retired.**
>
> The live gates are **gate 1** (`Design Decision needed`), **gate 3b** (`By-hand`), and **gate 4** (`Dogfood`, the default). Gates 2 and 3 below no longer apply; their text is kept as history. Work they used to match is `Dogfood`, and its issue carries no Build Mode line and no warning about self-grading or blast radius.
>
> Why: both gates sent work to the slow path to guard against a defect that CI and the human merge gate already stand in front of (`allow_auto_merge=false`; every PR is merged by a person — *amended 2026-11-29, #2652: zBuild's own PRs now merge themselves once the required checks pass, which the branch cannot rewrite (no `workflows` permission); the checks stand in front of the defect* after CI is green). Taking that work off the dogfood path also hid engine defects that only a run finds. The #1752 run was a self-grading change under gate 2 and was dogfooded anyway; it exposed two engine defects — the self-grading snapshot missed a sibling lib, and the acceptance gate passed having checked nothing — which were fixed in #2349. A By-hand build would have shown neither.
>
> The engine still detects and reports a self-grading run (§5); that is information for the operator, not a Build Mode rule.

Gates 1, 2, 3, 3b, then 4 as the default. Gate 3b was added by the #1918 amendment below and is numbered `3b` rather than `5` deliberately: gate 4 is the fallthrough and issues already cite it by number, so nothing may be inserted after it.

**Gate 1 — Is the decision already made? → `Design Decision needed`**

The work requires resolving a conflict between accepted documents, choosing a vocabulary, or settling a contract shape. A pipeline run cannot decide such a thing; it will pick one option and present it as settled.

*Worked example:* #1768 turned out to rest on ADR-046 and ADR-055 disagreeing about whether `source: artifacts` existed, with neither marked superseded and ADR-055 not referencing ADR-046 at all. No run could have resolved that.

**Gate 2 — Does the run grade itself with the code being changed? → `By-hand`** *(retired 2026-10-09 — see the amendment above; such work is `Dogfood`)*

Mechanically decidable, not a judgement call. Any of:

- the change touches a file in the hot-reloaded contract-reader set. **Compute it, do not copy it:** `_runner_contract_lib_closure` in `core/pipeline/runner.sh` derives the transitive closure from `_RUNNER_CONTRACT_LIB_ENTRYPOINTS`. At time of writing that resolves to eight files under `scripts/lib`, but the list is derived and will change.
- the change alters how verdicts or dispositions are read.
- the change alters the template or the stage roster — the running pipeline is the artifact being modified (ADR-047).

**Gate 3 — Would a defect a *reviewer would not catch* stop the next run from starting? → `By-hand`** *(retired 2026-10-09 — see the amendment above; such work is `Dogfood`)*

The blast-radius gate, and the one no prior document names. `_contract_validate_pipeline` runs in `runner.sh:main()` after `load_template` and **before the first stage dispatches**; in `enforce` mode it writes `status: preflight_failed` and returns rc=2. **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1; the status says why)** A wrong change there halts every subsequent run before intake — including the runs you would use to fix it. Same class: `install.sh`, the template loader, `runner.sh:main()`, the event bus.

*Worked example:* #1768 opens source validation from 17 of 50 inputs to all 50. Ten inputs fail under the wider check before the accompanying fixes. A mistake there is not one bad PR; it is a pipeline that will not start.

> **Amended 2026-08-22 (#1918) — the gate must count what stands in front of a merge.**
>
> As first written, gate 3 asked *"would a defective merge stop the next run from starting?"* and named no gate in front of one. A defect does not reach `main` unopposed: `allow_auto_merge=false` on this repository, and every PR of the #1912–#1917 wave was merged by a human after CI went green. A defect must clear **both** to land.
>
> That does not retire the gate; it narrows it. Gate 3's named examples are defects **subtle enough to survive review** and *then* brick every subsequent run — a validator that is one predicate too strict, a loader that mis-parses a shape nothing in CI exercises. A change to the same files that a reviewer would plainly catch is not that, and gate 3 as originally worded did not distinguish them, so it **over-fired**: it cost #1919 an incorrect `By-hand` before the marking was re-derived.
>
> Read gate 3 as: *would a defect that CI is green on and a reviewer would sign off halt the next run before intake?* If a competent reviewer would catch it, the answer is no, and the work falls through to gate 4.

**Gate 3b — Can the diff be pushed at all? → `By-hand`**

*Added 2026-08-22 (#1918).* A mechanical bar, not a judgement — and in practice the cheapest of the five to check, since it is one glob against the diff.

The App token the dogfood pushes with **lacks the `workflows` permission** (#1780, open). Any diff touching `.github/workflows/**` is rejected at the **final** push, after the full wall-clock and token spend — #1761 lost 2h50m to exactly this. That is a hard mechanical bar to dogfooding, and it matched **none** of gates 1–4: the run grades itself fine, a defective merge is harmless, no decision is pending. The work simply cannot land by that route.

*Worked examples:* #1918 (this amendment's own issue) touches `.github/workflows/zbuild-pipeline.yml` to exclude scratch from the artifact upload; #1632 touches the workflows for its own reasons. Neither could name a gate under §3 before this one existed.

When #1780 closes, gate 3b closes with it. Until then, §3's requirement that every non-`Dogfood` marking name its gate is unsatisfiable without it.

**Gate 4 — Otherwise → `Dogfood`.**

This is the default and should remain the common case.

### 3. Record the reason, not only the value

A Build Mode value carries a verdict with no argument. Every non-`Dogfood` marking states, in one line in the issue body, which gate it matched and why:

> **Build Mode: By-hand** — gate 3b: edits `.github/workflows/zbuild-pipeline.yml`, which the run's App token cannot push (#1780).

`Dogfood` needs no line, being the default.

### 4. Blank is not a value

204 items are blank. Blank means **not yet triaged**, not "dogfood". An issue reaching `Up Next` has Build Mode set.

### 5. ADR-036's self-hosting note is superseded

ADR-036 states that grammar-extending changes must be hand-landed because the contract reader is pinned to the install. **#1783 removed that constraint and the note was never updated.** `_runner_refresh_contract_snapshot` deliberately carries no once-guard, and `core/pipeline/runner.sh:996-999` says why:

> the whole point is that the snapshot tracks the tree as build changes it. #963's guard implemented the opposite property — "a mid-run edit cannot mutate what the readers parse" — which is exactly what makes a dogfood of a grammar change unlandable.

So a contract-grammar change **is** dogfoodable. It is also **self-grading** — the run's gates read the code build just wrote — which is why it landed under gate 2 as `By-hand` by default rather than being forbidden. **(Amended 2026-10-09: gate 2 is retired; a self-grading change is `Dogfood`, §2.)** The engine surfaces the condition: `_RUNNER_SELF_GRADE_REASON` is emitted once per run so the operator can see it happened.

> **Amended 2026-10-09 (#1752): the snapshot copies all of `scripts/lib`.**
>
> The snapshot used to copy only `_runner_contract_lib_closure`. That closure follows lines of the form `source "$VAR/<file>.sh"` and no other form. In run 37920468204 for #1752, build moved a helper into a new sibling and loaded it with `source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/timeout-cmd.sh"`. The sibling was not copied, the gates failed to load, and the acceptance check passed having checked nothing (ADR-036, amendment of the same date). `helpers.sh` is loaded the same way and had never been in the snapshot either; it worked only because the callers had usually loaded it already.
>
> - `_runner_snapshot_contract_libs` copies every top-level `scripts/lib/*.sh`, so the snapshot is a self-contained root whatever form a `source` line takes. It does not copy the subdirectories `signing/` and `versioning/`: only `release-tarball.sh` and `version.sh` load them, and no contract reader loads those two.
> - `_runner_contract_lib_closure` still decides **whether** a run self-grades (`_runner_design_targets_contract_lib`), and so still defines the self-grading set below. It no longer decides **what** is copied.

## Consequences

**Positive**
- A marking can be checked against a rule instead of taken on trust.
- Gate 2 is computable rather than argued. *(Gates 2 and 3 retired 2026-10-09, §2.)*
- Gate 3 names a real hazard that three prior documents missed — and, as amended, no longer fires for defects the human merge gate would catch.
- *(2026-10-09)* With gates 2 and 3 retired, almost all work is dogfooded, so engine defects surface in runs instead of hiding behind hand builds.
- Gate 3b gives §3 a gate to name for the one class of work that provably cannot be dogfooded.
- ADR-036's stale advice stops sending work to the slow path unnecessarily.

**Negative / costs**
- Gate 3b is a workaround with an expiry: it encodes a token-permission defect (#1780) as a Build Mode rule. It must be removed when #1780 closes, and nothing enforces that it will be.
- The field still has no automated consumer; nothing enforces these gates. That is deliberate — inventing a consumer for an advisory field would be scope no one asked for — but it means the gates rely on being read.
- *(2026-10-09)* A self-grading or high-blast-radius change now runs through the pipeline; a defect in it is caught by CI and the human merge gate, not by keeping it off the dogfood path *(amended 2026-11-29, #2652: for zBuild's own PRs the merge gate is now the required checks, which merge them when they pass)*.
- 204 blank items are not triaged by this ADR. It defines the target state; the backfill is separate work.

## Implementation Notes

No code. Verification is `npm run lint` (which runs the docs checks) plus re-deriving the self-grading set with `_runner_contract_lib_closure` rather than trusting the count quoted in §2.

**Re-derive the self-grading set; never copy it — and derive the closure, not the array.** (Gate 2 is retired, 2026-10-09; the closure still decides whether a run self-grades, which the engine reports. Since the same date the closure is that set only; the snapshot copies every top-level lib, §5.) The two are different numbers and reading the wrong one is the easy mistake: `_RUNNER_CONTRACT_LIB_ENTRYPOINTS` (`core/pipeline/runner.sh`) lists **six** basenames, but the gate is about `_runner_contract_lib_closure`, which follows same-directory `source` lines from each and resolved to **eight** at #1918 (2026-08-22):

```
acceptance-block.sh  acceptance-coverage.sh  acceptance-negctl.sh
acceptance-reachability.sh  env-scrub.sh  impact-prefilter.sh
merge-base.sh  shape-floor.sh
```

*(2026-11-16, #2556: `shape-floor.sh` is gone with the shape floor — ADR-040.)*

All eight are under `scripts/lib`. Nothing in `core/` is in the set, so `core/pipeline/verdict.sh`, `core/plugin-registry/lifecycle.sh` and `core/router/route.sh` are **not** self-graded and gate 2 fires for none of them — which is what let #1918 change the dispatch seam without tripping it. Run it:

```bash
bash -c 'source core/pipeline/runner.sh 2>/dev/null; _runner_contract_lib_closure "$PWD/scripts/lib"'
```

**Checking gate 3b:** `git diff --name-only <merge-base>.. -- '.github/workflows/**'` — any output means `By-hand` until #1780 closes.

**Checking gate 3's merge-gate premise** *(gate 3 retired 2026-10-09)*: `gh api repos/:owner/:repo --jq .allow_auto_merge` — `false` means a human stands in front of every merge, which is what narrows the gate.

## Amendment 2026-11-18 (#2565) — §5: the stage-reports record keeps every report

The reports the self-grading set reads are merged into one record under a lock. The lock is `flock`, which the kernel frees when its holder dies, so it is never broken by hand. Where `flock` is missing, a `mkdir` lock records its holder's pid and is broken only when that holder is gone or the lock is older than any merge takes (2 minutes, for a reused pid), moved aside first so two waiters cannot both break it. Before, a lock held 10 seconds was taken for a dead holder's: with twelve parallel members on a busy runner, a live holder lost its lock and a report was dropped.

## Amendment 2026-12-11 (audit A2) — §5: the snapshot carries the kinds' definitions

The record libraries read the kinds' definitions (`config/records/*.json`, ADR-077) to know which kind is a finding and its states. The snapshot is a whole root, so it carries them: they are copied into `records/` beside the libraries, from the same tree, each time the libraries are. A library with no `config/records` two folders up reads the `records/` beside it.

## Amendment 2026-11-29 (#2652) — zBuild's PR is delivered by a job of its own

- **The merge gate is the required checks.** A PR opened with the pipeline job's own token starts none of the 9 checks `main` requires, so it could only be merged by a person. zBuild's PR is now opened by the `zbuild-bot-ezigus` App, so the checks run, and auto-merge is asked for, so GitHub merges it when they pass.
- **The PR is delivered by a job of its own.** An App token lasts one hour, and the run that builds a change lasts up to 345 minutes and opens its PR at the end, so a token minted before the run has expired by then. The App key also never sits on a machine where a model stage can run commands.
  - **In the pipeline job** the run's `pr` stage hands delivery off (`ZBUILD_PR_HANDOFF=1`): fail-closed as `pr-open` is, it records what it would do — merge only what the merge code would merge here (every loop passed, and under `auto_unless_flagged` the stages `pr` requires too), else open (ADR-037 §4, ADR-068 §3) — writes its declared `pr-url.txt`, and pushes nothing. The job's hand-off step (`scripts/lib/ci-handoff.sh`) says `handed` when this run's `pr` completed and handed off, naming the state branch with persist's own `_artifact_persist_branch_v`, (its own `pipeline-state.json`, which hydrate never puts back), and `ready` when, besides, the run's state is on origin (origin's state tip is this run's local one) and the work since `main` is bundled; it uploads the bundle even after a failed step, and publishes the route.
  - **The daemon's `deliver` job** runs only when the pipeline is ready and the workflow was not cancelled, on a fresh machine with no model call. It has a time limit of its own (15 minutes, against a few minutes' work), since post-run waits on it: a hung push must not hold the status comment and the label for GitHub's 6 hours; GitHub reports a job past its limit as cancelled. Its own token reads only. It mints the App token (Contents and Pull requests only), checks out `main` with it, fetches the bundled branch into a ref without checking it out — the run reads its template from that checkout, so no template the branch holds is read — and runs zbuild's `deliver` template, `hydrate` then `pr`, with the run's route as `ZBUILD_PR_DELIVER`. That `pr` stage carries it out: the same code that opens the PR locally pushes, opens it, and for `merge` asks for auto-merge (a delivery run has no loops; the run decided). It refuses any other value, and refuses when origin's work branch is ahead of the commit the run tested — or when it cannot tell, after fetching a tip it has not seen (those newer commits were never tested). It refuses too when it cannot read origin (it cannot tell), or the branch it delivers is not there to name a tested commit. Origin's tip is the branch's own ref only, never another whose name ends the same (`ls-remote` matches by the end of a name); the hand-off step reads origin's state tip the same way. A merge it asks for names the tested commit (`gh pr merge --match-head-commit`), which GitHub checks when it turns auto-merge on; and a PR it opens must have the tested commit as its head, or the delivery is reported a failure (origin moved during delivery, or the head could not be read), and the comment says to check the PR's head before merging. It uploads nothing.
  - **post-run** folds the deliver job's result in (`zb_ci_fold`): a hand-off the deliver job did not finish — failed, cancelled, or never started because the run was not ready — is reported as a failure, and the completion comment says whether the PR was opened, or, when the deliver job failed or was cancelled, to check the head of any PR it opened before merging.
  - **Locally nothing changes:** with neither flag set, `pr` delivers at the end of the run as before.
  - The deliver run posts no status comment (the run's is finished by post-run). *(Amended 2026-11-29, #2663: it no longer claims locally; it runs under the run's own claim — see the amendment below.)* Like every run that names its work branch (ADR-050 §7, amended), it pushes the state branch after each stage; there that push uses the App token, masked in what is saved because it is passed as `GH_TOKEN`/`GITHUB_TOKEN` (#2588).
- **Gate 3b stays.** The App token has no `workflows` permission: a branch that could push `.github/workflows/` could rewrite the checks auto-merge waits on, and its push would start its own workflows with the repository's secrets. A `.github/workflows/` change is still `By-hand`, and #1780 stays open.


## Amendment 2026-11-29 (#2663) — one claim and one status comment for the whole run

The pipeline, deliver and post-run jobs are one GitHub Actions run, with one run URL, and that URL is the claim's holder in CI (ADR-005). On #1608 run 46318159393 they acted as two runs: the pipeline job released the claim when it ended, and the deliver job claimed in a local file with no folder set, wrote `.lock` into the checkout and was refused for the dirty checkout, so no PR was opened.

- **When the pr stage hands delivery off, the pipeline job keeps the claim.** It records `pipeline.claim.held_for_delivery`. From the run's end on, the run-status comment shows the run as **delivering**, still naming the holder, and is not finished.
- **The deliver job runs under that claim.** It uses the GitHub label (no local-file claim), finds the label held by its own run's URL, and takes the claim as its own; no other job does (a re-run of the pipeline job shares the URL, and is judged as any run). It keeps that claim: post-run alone releases it, so no other run can claim between the jobs. A claim it had to make fresh (a re-run after post-run) it releases. It writes no comment of its own, so the run's comment keeps the whole run.
- **post-run finishes the run's comment with the delivery result, and releases the claim.** It releases through the claim coordinator (the label and this run's claim note), only while the issue's newest comment naming a holder names this run, and says so when it does not. It finishes this run's comment, never another run's (ADR-064).
- **A local run is unchanged.** It hands nothing off: its pr stage delivers before release.
- **The known limit above is gone:** while delivery runs, a second run of the issue finds it claimed and does not start. What remains: a claim's age runs from its run's last comment update, and the deliver job writes none, so a claim not released within `ZBUILD_CLAIM_STALE_S` (30 minutes) of the pipeline job's end can be taken over as stale; the deliver job's time limit is 15 minutes.

## Enforced by

- 2026-11-29 amendment (#2663: one claim and one comment for the whole run) → `tests/unit/claim-held-for-delivery-test.sh` HD1 (only the deliver job takes its own run's claim, read from the comment the run's renderer wrote), HD2 (a hand-off keeps the claim — the known limit gone; the deliver job keeps its run's claim and releases a fresh one), HD1 (another run, while the claim is held, is refused), HD3 (no hand-off, or outside CI: released), HD5 (delivering from the run's end, then the result), HD7 (post-run's own step: released through the coordinator, label and note, only while the newest comment naming a holder names this run; says why when not), HD8 (post-run finishes only this run's comment), HD9 (the workflow: no local claim; the finish is given this run's URL); `tests/unit/claim-cleanup-test.sh` CL6 (amended); `tests/integration/deliver-job-workflow-test.sh` DJ3 (amended)
- 2026-11-29 amendment (#2652: zBuild's PR is delivered by a job of its own):
  - the hand-off by the same rules, fail-closed, with its declared output; each route delivered with real git and no loop run; an unknown value, origin ahead (seen or not, or behind a decoy ref named like the branch), origin unreadable, no branch to deliver, and a PR head other than the tested commit refused; the merge named to the tested commit → `tests/unit/pr-handoff-test.sh` HO1–HO5
  - the deliver template → `tests/unit/deliver-template-test.sh` DT1–DT3
  - the hand-off step (`zb_ci_handoff`, against state its writers write, a decoy ref named like the state branch, and the step's own script), the deliver job (time limit, condition, artifact, branch, token permissions, `main` checked out and the branch never, the route, no upload, the App key only in the action that mints it) and post-run (`zb_ci_fold` and the delivery line, from a checkout of `scripts/lib` alone) → `tests/integration/deliver-job-workflow-test.sh` DP1–DP2, DJ1–DJ5
  - the per-stage state push and its masked tokens → ADR-050 §7 (amended 2026-11-29)


- §1, §3, §4, gates 1 and 3b, and the 2026-10-09 retirement of gates 2 and 3 are triage rules for the Build Mode field. No code reads the field (see Consequences), so there is nothing for a test to run. Each marking records its gate in the issue body, and a reader checks it there.
- The self-grading set (formerly gate 2; the engine still reports it, §5), computed from `_runner_contract_lib_closure`: `tests/unit/runner-contract-lib-seam-test.sh` SPEC-1 checks that the closure includes the transitive dependencies, and SPEC-4/SPEC-5 check that a WIRING target inside the set is detected and one outside it is not. `tests/unit/engine-stage-reports-test.sh` SPEC-4 checks that detection reads the reported wiring. SPEC-9 checks that a live holder's lock on the record is never broken and a dead holder's is (#2565).
- §5, the snapshot that tracks the tree: `tests/unit/runner-contract-lib-seam-test.sh` SPEC-3 checks there is no once-guard, and `tests/integration/self-host-snapshot-tracks-tree-test.sh` checks that a refresh picks up an edit and that the source tree is never written. `tests/integration/self-host-contract-lib-redirect-test.sh` checks that the gate reads the run's own grammar.
- §5 amendment (2026-12-11, audit A2): `tests/unit/runner-contract-lib-seam-test.sh` CS8 checks that a reader loaded from the snapshot, with no other tree beside it, finds the kinds' definitions in it.
- §5 amendment (2026-10-09): `tests/unit/runner-contract-lib-seam-test.sh` SPEC-6 checks that a sibling loaded with the `$(cd …)` form, and `helpers.sh`, are in the snapshot and load from it. SPEC-7 checks that every top-level lib of the real tree is in the snapshot. SPEC-2 checks that every same-directory dependency resolves inside it.

## References

- `.github/workflows/zbuild-pipeline.yml` — the engine-from-`main` install (§1)
- `core/pipeline/runner.sh` — `_runner_contract_lib_closure`, `_runner_refresh_contract_snapshot`, `_runner_design_targets_contract_lib` (§2, §5)
- ADR-036 §"Self-hosting note" (superseded, §5), ADR-047 Implementation Notes, #1819 Sequencing
- #1783 (self-host snapshot refreshed per member), #1305 (the non-convergence that motivated engine-from-`main`), #963 (the guard #1783 inverted)
- #1780 (App token lacks `workflows` permission — the defect gate 3b encodes), #1761 (2h50m lost to it), #1918 (the amendment), ADR-058 (the engine write boundary, whose own workflow edit is gate 3b's worked example)
