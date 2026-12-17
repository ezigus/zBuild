# ADR-055: Inter-Stage Data Contract v2

**Status:** Accepted (2026-08-09); amended 2026-12-17 (#2754: the lint scope is provides.output); amended 2026-12-15 (audit E, F28: a prompt names no stage); amended 2026-12-14 (audit D2/D3: hydrate reads the issue; intake finds it in hydrate's result; a stage's inputs handed on as a list); amended 2026-12-13 (audit C4: the cycle banner counts the run's records); amended 2026-12-07 (#2678: the PR body reads design's records); amended 2026-12-06 (#2678: no stage reads the issue's comments)
**Date:** 2026-08-09
**Issue:** #1820
**Supersedes:** ADR-020 (inter-stage data contract) — presented as a clean v2 at the current stable state; ADR-020 is retired in-place for audit history.
**Amended:** 2026-10-12 (declared inputs retired) — no stage declares `inputs:`; a manifest that does is refused (`INPUTS_RETIRED`); the §3 external allowlist and §4's cycle `feedback:` edges go with them. See the last amendment.
**Amended:** 2026-10-12 (ADR-067 §8 prompt contract) — every stage receives the latest output of every stage that has run, its own included; declared `inputs:` no longer limit what a stage receives or block its launch, and the STAGE INPUTS and STAGE SUMMARIES prompt blocks are replaced by the engine's Previous work block. See the amendment at the end.
**Amended:** 2026-11-04 (#2470) — §9: a summary does not copy the stage's findings, which are in its result (amendment at the end). Previously amended 2026-08-31 (#1986) — §9's `MAY` becomes `MUST`: every stage-bound plugin declares exactly one summary output, enforced at pre-flight rather than by tree lint, because a stage may be authored outside this repository. Previously amended 2026-08-30 (#1976) — §9 added: a stage may mark ONE output `summary: true`, which the engine collects and injects as ambient prompt context. This is deliberately NOT an input: a consumer declares nothing. Previously amended 2026-08-19 (#1825) — §1's "no case needs an explicit binding" verified and made true by cleanup; §1.5 refined so the zero-producer refusal applies to required inputs only; §4's four codes retired in code; §5's output-id count corrected 29 → 27. Previously amended 2026-08-12 (#1768) — §1 replaced. A consumer no longer names its producer; it declares the artifact **names** it needs and the engine resolves each to the single stage in the flow that produces it. `source: artifacts` and `source: cycle_feedback` are retired into the one stage-output kind (§4), leaving two kinds total. Amended rather than superseded: this ADR is three days old and unimplemented, so a v3 would create archaeology for a document nothing was built against.
**Related:** ADR-001 (plugin contract), ADR-006 (resume contract), ADR-013 (canonical stages), ADR-015 §v4 (stage I/O capture), ADR-019 (review fail-closed), ADR-042 (stage portability — completed by §1), ADR-045 (bounded typed backward route — legalises a backwards data edge, §1.3), ADR-046 (design-verify shift-left — the cross-cycle feedback edge this ADR previously failed to account for), ADR-047 (stage-agnostic mechanics)

## Context

ADR-020 codified the inter-stage data contract starting from status Proposed (2026-05-30) and grew through eight amendments covering: verdict convention (#507), cycled stages (#512), optional inputs in cycle context (#511), LLM-interpreted verdict stages (#572), diff.patch semantics post-#608 (#660), schema validator diagnostic contract (#661), review merge-base diff (#896), build design.md decision prose (#916).

Two facts about ADR-020's lifetime are worth naming explicitly:

**1. The mismatch check shipped as a stub.** The pre-flight validator at `core/pipeline/contract-validator.sh:302` contains a comment `# in_type captured for future schema-aware checks`. The validator's type-mismatch enforcement was never implemented; the `in_type` variable was captured but never compared to the producer's declared type. Throughout ADR-020's Proposed lifetime, the validator's default was `warn` (not `enforce`), so violations printed and emitted events but did not halt the pipeline.

**2. valid_verdicts was declared and never read.** ADR-020 §"Verdict convention (#507 amendment)" introduced the `primary: true` manifest field, and the upstream schema had carried `valid_verdicts` as a declared field. The engine never read `valid_verdicts`; the verdict vocabulary is governed by the v2 result file contract and the disposition set in ADR-054 §6.

**3. Duplicate ADR-020 number.** `docs/adr/ADR-020-deferred-tracker.md` also exists, created to track deferred content from the same issue wave. The two files share a number. Superseding via ADR-055 (rather than amending ADR-020 further) is cleaner: it produces one authoritative reference at a stable number, retains ADR-020 for audit history, and removes the ambiguity for readers reconciling the deferred-tracker with the contract document.

ADR-055 presents the same contract as a clean v2 at its current stable state. ADR-020 is retired in-place.

## Decision

### 1. Producer–consumer declaration model

**A stage declares the artifact names it needs and the artifacts it produces. It names no other stage.**

A producer declares each output **once**:

```yaml
outputs:
  - id: <output-id>           # the artifact's name, unique across the flow (§5)
    type: <type>
    required: true | false
    primary: true | false     # exactly one output per manifest declares primary: true
    path: ${artifact_dir}/<filename>
```

A consumer declares **only the name and whether it needs it**:

```yaml
inputs:
  - id: <output-id>           # the same artifact name. No stage, no path, no type.
    required: true | false
```

The engine resolves each input name to the single stage in the flow that produces it, verifies presence **before** dispatch, and hands the resolved paths to `run` (#1826). The template declares the flow; **wiring is derived, not written.** A template may bind an input explicitly to disambiguate, but no case in the tree needs it.

> **Verified 2026-08-19 (#1825).** This claim was *false when written*: nine declared
> inputs resolved to zero producers, because feedback copied backwards was renamed on
> the way (`build` asked for `prior_test_assessment` while the producer declared
> `test_failures_summary`), and `prior_gate_feedback` named two different files across
> `build` and `design`. #1865 deleted three as superseded and #1825 renamed the rest to
> match their producers, so the claim is now true **by cleanup rather than by luck** —
> no explicit binding exists, and none is needed. One case was not a rename but a
> **merge**: `design` declared `prior_impact_feedback` and `design_gate_feedback` for
> the *same* producer output, so its prompt received the same content twice at
> iteration ≥2.

#### 1.1 Why the consumer does not name its producer

Two independent reasons.

**It is redundant.** §5 already requires each output `id` to be claimed by exactly one stage across a resolved flow, enforced with violation code `OUTPUT_DUP`. Measured against `simple.yaml`'s resolved flow: 29 output ids, zero duplicates. An input naming `scope_manifest` therefore identifies its producer already. The pre-flight validator confirms the name was always doing the work — it used the producer name only for self-reference, in-template and ordering checks, while the actual match was *does that stage declare an output whose id equals this input's id*.

**It couples a plugin to a flow position.** ADR-042 established that a stage's flow-name need not equal its plugin `id`, so a plugin is portable across templates. A consumer that hardcodes `intake` re-couples it from the other side: the plugin then only works in a template that happens to name a stage `intake`. Naming the artifact instead completes ADR-042 rather than undoing it, and extends ADR-047's thesis — the mechanics already name no stage; now neither do plugins.

**A consumer never restates `path` or `type`.** Restating them is what let `scope-manifest.md` be declared in `intake/manifest.yaml`, redeclared in `build/manifest.yaml` *with a different type*, and hardcoded a third time in `build/plugin.sh` — where only the third was load-bearing. A declaration that can disagree with the thing it declares is not a contract. Under this model there is no second declaration to disagree, which is why #1827's cross-check largely dissolves rather than being implemented.

#### 1.2 Two input kinds

| Kind | Declared as | Meaning |
|---|---|---|
| stage output | `id: <name>` (default) | an artifact some stage in the flow produces |
| external | `id: <name>` + `source: external` | something from outside the pipeline (§3) |

This replaces four kinds plus a large body of undeclared environment reads. `source: artifacts` (9 uses) and `source: cycle_feedback` (6 uses) both become ordinary stage outputs — the only thing that made them distinct was the assumption that data flows forward, which §1.3 removes. The `stage:` prefix on the remaining 33 is dropped.

**Stages stop reading the environment for data.** One stage declares an external input today while ten plugins read `ZBUILD_ISSUE` directly. Data a stage consumes is declared and resolved; **engine context is not data** and stays ambient — run id, current stage, the plugin identity of ADR-054 §3.1, cycle iteration, map element, target platform. The test is whether the value describes *the work* (declare it) or *the invocation* (ambient).

**Prior-run reuse is deliberately not a third kind.** ADR-050 §1 defines it as self-detection: *"A stage knows only ITS OWN artifact. It asks 'is my prior output present in my working area?'"* There is no producer to resolve and no wire to declare, because the producer is the consuming stage itself in an earlier run — the engine restores the artifact area generically and never learns what any artifact means. Modelling it as an input would require the engine to know that `build`'s prior `build_summary` belongs to `build`, which is exactly what ADR-050 §1 forbids. It stays outside the input model.

#### 1.3 Ordering, and the backwards edge

A producer must appear earlier in the resolved flow, **or the template must declare a re-entry that reaches the consumer again after the producer has run.**

The rule is stated over *re-entry*, not over any one construct, because the constructs change. Two satisfy it today:

- **a `route_back` edge** (ADR-045) — `route_back.to` and `route_back.when.stage` already name both ends
- **shared cycle membership** — a cycle re-runs its own members, so any member may consume any other member's output

Either is a declaration the template already carries, so the ordering check reads data that exists rather than needing new vocabulary. **Nothing in this contract depends on `route_back` specifically**: if #1339 retires the primitive once nested cycles replace the jump, the `design_feedback` edge becomes intra-cycle and satisfies the rule through the second clause instead. That is a deliberate choice — an earlier draft of this section named `route_back` alone and would have made this ADR a new blocker on #1339.

The case that motivated it: `design` (flow position 3) consumes a file written by `gate-aggregator` (position 5), which works because a `route_design` verdict rewinds to `design_verify_cycle` and the file is present on the second pass. Forward-ordering alone rejects that as misordered, and the workaround was an untyped `source: artifacts` read — no producer, no ordering, no validation (#1768). ADR-046, which prescribed the workaround, is amended accordingly.

#### 1.4 Map producers

When the producing stage is a `map` group, the consumer receives the set of its members' outputs. This retires the `lens-*.json` wildcard in `review-aggregator` and the corresponding exemption both checkers carry for it.

#### 1.5 Load-time refusal

Every declared input name must resolve to **exactly one** producer in the flow. Zero producers or two is a refused template, not a runtime surprise — **for a
`required: true` input**. An optional one naming nothing is legal: `gate-aggregator`
declares `lint_result`/`coverage_result`/`mutation_result` so it adapts to whichever
gates a template includes, and `simple.yaml` includes none of the three. Refusing that
would forbid a plugin from working across templates, which is the portability ADR-042
protects. (Refined 2026-08-19 by #1825, which hit exactly that case.) Consistent with ADR-047 §5's fail-closed preflights.

Delivered by #1825 (name-matched inputs, landed 2026-08-19), #1826 (engine resolves and
hands inputs to `run`, landed 2026-08-19) and #1827 (types declared once by the
producer, versioned — still open). A consumer now declares only `id` and `required:`;
the `source: stage:<producer-id>` form with a restated `path` and `type` is gone, and
the engine resolves by name rather than validating order. The 17 F-wave migrations (#1833–#1849) move the plugins one per PR.

### 2. Closed templating-var set

Path templates may reference ONLY:

- `${state_dir}` — `$ZBUILD_STATE_DIR`
- `${artifact_dir}` — `$state_dir/artifacts/`
- `${stage_io_dir}` — `$state_dir/artifacts/stage-io/` (ADR-015 v1)
- `${run_id}` — sanitized `$ZBUILD_RUN_ID`
- ~~`${cycle_feedback_dir}`~~ — retired 2026-10-11 (ADR-068 §8; see §4)

Any other `${var}` reference is a load-time error.

### 3. External sources allowlist

*Retired 2026-10-12 with declared inputs (see the last amendment).*

Inputs declared `source: external` MUST use an id from this hardcoded set:

```
gh_issue_body  gh_issue_view  gh_comments  goal_string  scope_paths  working_tree  git_branch
```

CI lint (`scripts/lib/lint-contract.sh`) rejects `source: external` for ids outside this allowlist.

`gh_comments` added 2026-08-12 (#1768). §1.2 makes `external` the declared route for everything a stage takes from outside the pipeline, replacing direct environment reads. #1729 — *intake reads only the issue title and body, so every correction made in comments is invisible to the pipeline* — is the first consumer: the correction channel becomes a declared input rather than a missing environment variable. **Amended 2026-12-06 (#2678, decided with the user):** no stage reads the issue's comments; intake fetches the title and body only (hydrate does, since audit D2/D3 — amendment 2026-12-14 below), and its goal text carries no comments, so `gh_comments` has no consumer. Enforced by `plugins/agent/intake/tests/intake-test.sh` [#1729] (no comment reaches the goal) and `tests/unit/intake-kept-list-test.sh` K6 (a new comment makes no call).

### 4. Cycle feedback — retired into the stage-output kind

*Retired 2026-10-12: a template's cycle `feedback:` edge is refused at load (see the last amendment).*

**Amended 2026-08-12 (#1768).** `source: cycle_feedback` is retired. Inter-iteration feedback is an ordinary stage output whose wire runs backwards, made legal by §1.3 rather than by a separate kind:

```yaml
inputs:
  - id: prior_test_failures
    required: false
```

The consumer names the artifact; the engine resolves it to the producing stage; the backwards direction is legal because the cycle declares the edge. Requiredness stays the consumer's property, and feedback is `required: false` because it is absent on the first iteration — a property of the data, not of a special kind.

**Why it was separate, and why that reason is gone.** The discriminator existed because a cycle's feedback arrives from a stage that has not run yet in forward order, which the ordering check rejected. §1.3 makes that legal for every backwards edge, so the kind carried no information the wire did not already have.

**What this fixes as a side effect.** Two of the four violation codes below could never fire. `CYCLE_FB_DIR` and `CYCLE_FB_UNWIRED` sit inside the runtime validator's source switch after its `required: true` early-`continue`, and `contract-validator.sh:317` reached that switch only for `required: true` inputs — so they were reachable for neither requiredness. `CYCLE_FB_UNWIRED` was the worse of the two: `scripts/lib/lint-contract.sh:236-239` explicitly delegates it to the runtime validator (*"runtime validator owns that"*), which could never reach it, so it was enforced by neither.

`CYCLE_FB_REQUIRED` and `CYCLE_FB_UNDECLARED` were live. The validator carried a comment claiming the former was *"an unreachable branch"*; that was wrong — a `required: true` `cycle_feedback` input passed the old gate and fired it, verified against `origin/main` on a fixture (#1768).

**Superseded codes:** `CYCLE_FB_REQUIRED`, `CYCLE_FB_DIR`, `CYCLE_FB_UNWIRED`, `CYCLE_FB_UNDECLARED`.

> **Retired in code 2026-08-19 (#1825).** All four are gone from both checkers, along
> with the `source:` field they keyed on. `CYCLE_FB_UNDECLARED`'s name survives on one
> check only — that a template's `feedback.to.input` names an input the target stage
> actually declares — rebased on **existence** rather than on the source kind, which is
> the wiring integrity the source check always stood in for. Their replacement is §1.5,
> enforced as `INPUT_UNRESOLVED` / `INPUT_AMBIGUOUS`. The wiring integrity they were meant to protect is now §1.5's single rule: every declared input name resolves to exactly one producer, checked for every input regardless of requiredness.

The `${cycle_feedback_dir}` templating var (§2) is retired (amended 2026-10-11, ADR-068 §8): the orchestrator no longer writes a feedback copy, so there is nothing for it to name. A backward edge reads the producer's own output, where §1.3 already said it lives.

### 5. Output-uniqueness rule

Each output `id` value MUST be claimed by exactly one stage manifest across the template's resolved stage set. Duplicate output declarations across two stages are refused at pre-flight. Violation code: `OUTPUT_DUP`.

**Amended 2026-08-12 (#1768): this rule is now load-bearing.** It was a de-duplication guard; §1 makes it the mechanism by which an input name identifies its producer. Two consequences follow.

First, `OUTPUT_DUP` can no longer be relaxed without replacing the resolution model — it is the reason a consumer need not name a stage.

Second, uniqueness is scoped to a **resolved flow**, not to the plugin tree. `pr_url` is declared by `merge`, `pr` and `pr-delivery`; `review_report` by both `review-aggregator` and `review-report`. These are alternative implementations selected per template, so each resolved flow still claims every id exactly once — verified: `simple.yaml`'s flow has 27 output ids and no duplicates (this read 29 until #1825 recounted it). A template that admits two producers of one name is refused, which is the correct outcome: the name would be ambiguous.

### 6. Resume-mode artifact-existence check

When the runner resumes a pipeline, the pre-flight validator runs the same contract check, plus: for every input whose producer is marked `stage_statuses[producer] == "complete"`, the artifact file at the declared `path:` MUST also exist on disk. Stale-artifact silent-pass (state thinks a stage produced its output but the artifact was deleted between runs) is caught here. ADR-006 §"preflight_failed status" covers the pipeline status written on enforcement failure.

### 7. Pre-flight validator

`_contract_validate_pipeline` in `core/pipeline/contract-validator.sh` runs in `core/pipeline/runner.sh:main()` immediately after `load_template` succeeds and before the `--dry-run` short-circuit. *(Amended 2026-12-15, audit F25: always on — a violation writes `status: preflight_failed` and halts the run before any stage; the `ZBUILD_CONTRACT_VALIDATOR` switch below is gone.)* Was controlled by `ZBUILD_CONTRACT_VALIDATOR` env var:

- `warn` — violations print and emit events; pipeline continues.
- `enforce` — violations write `status: preflight_failed` (ADR-006) and return rc=2. **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1; `status: preflight_failed` and the `pipeline.preflight.*` events say why)** The runner halts BEFORE intake fires.
- `off` — validator skipped.

The keystone integration test that verifies enforce-mode behavior is `tests/integration/pipeline-preflight-missing-stage-test.sh`.

### 8. ADR-020 stubs not carried forward

The following ADR-020 content is **not** carried forward into the v2 contract and is noted here for clarity:

- **Type-mismatch check stub** (`contract-validator.sh:302`, `# in_type captured for future schema-aware checks`) — the validator captured the input type but never compared it against the producer's declared type. ~~This remains unimplemented; a follow-up issue will either implement it or remove the stub.~~ **Amended 2026-08-12 (#1768): the stub is to be removed, not implemented.** §1 removes the consumer-declared type, so there is no second declaration to compare against and the mismatch it guarded cannot occur. #1827 shrinks accordingly — from building a cross-check to versioning the producer's single declaration.
- **`valid_verdicts` field** — declared in the manifest schema under `outputs:`; never read by the runner or the pre-flight validator. The verdict vocabulary is governed by the v2 result file contract and ADR-054 §6.
- **`warn` default note** — ADR-020 originally shipped with `warn` as the first-release default and a note to flip to `enforce`. The flip landed in Wave 12-E (#664). The v2 contract treats `enforce` as the operative default.

### 9. Stage summaries — ambient context, not an input (added 2026-08-30, #1976; obligation added 2026-08-31, #1986)

Every stage-bound plugin **MUST** carry the `summary` marker on **exactly one**
output — not zero, not two:

```yaml
outputs:
  - id: acceptance_detail
    path: ${artifact_dir}/acceptance-summary.txt
    type: text
    required: true
    summary: true
```

**The marker's placement is the declaration; its value carries nothing.** There
is no opting out, so `summary: false` states nothing that absence does not
already state, and a second `summary` is refused. `true` is written for YAML's
sake, not the contract's — a reader should take the *key* as the signal.

The engine collects the summaries of every **completed** stage and injects them
into each agent prompt as a `## STAGE SUMMARIES (engine-collected)` block, at the
same point as §1's resolved-input block and for the same reason: before
`apply_scope_redaction`, so it rides the ADR-004 chokepoint by construction.

**A summary states what the stage DID, not what went wrong.** That is the
purpose, and it decides the content: a later stage needs to know what has
already been checked, attempted or ruled out — not merely what failed. A gate
that passed still did work; a downstream reader who cannot see its conclusion
must either assume the work never happened or redo it.

**So it is written on every terminal verdict — pass, fail and skip.** "This gate
ran and found nothing" and "this gate published nothing" are different facts,
and if absence is a legitimate state the pipeline cannot tell them apart.
Writing unconditionally collapses that ambiguity: a missing summary then means
something went wrong, full stop.

Two consequences, both simplifications:

- **`required: true`.** Absence is never legitimate, so the artifact contract
  says so and the existing missing-output machinery enforces it — no new code.
- **The stale-file hazard disappears.** A summary left from a previous iteration
  renders as a *current* finding, silently. When every run rewrites the file,
  the clear-on-non-fail step that guarded against that stops needing to exist.

**Why mandatory rather than permitted.** A stage that publishes nothing is
indistinguishable from a stage that had nothing to say. The two are different
facts and the pipeline cannot tell them apart, so the second silently absorbs
the first. That is not hypothetical: `acceptance-summary.txt` — the design↔
assertion pairing that explains every acceptance failure — was written by
`spec-acceptance` and declared by nobody for months, so no prompt ever carried
it and no reader knew it existed. `MAY` is what allowed that.

**Visible and bounded (amended 2026-09-16, #2124).** The router emits
`prompt.summaries.injected stage= stages= resolve= bytes=` once per injection,
counted from the rendered block so it states what the stage was told; the
cycle INPUT banner prints the same stage count (`summaries(N stage summaries, R
RESOLVE)`; *amended 2026-12-13, audit C4: `summaries(N stage summaries, <open> of
<all> records open)` — the run's records, never failing stages; ADR-064 §4; enforced by `tests/unit/status-row-records-words-test.sh` RW10*) on
every iteration after the first — a cycle with no feedback edges
used to read "(no feedback — first iteration)" forever. The per-summary cap is
8192B, the size of the largest producer, and every body passes through the
LLM-output sanitizer at the renderer — the one chokepoint every producer
crosses — rather than in per-consumer readers, which are retired.

**Scope.** Stage-bound plugins only. Backend services — cache, memory,
orchestrator, claim-coordinator — are exempt for the same reason they are exempt
from the rest of this contract: they are not nodes in the stage graph
(ADR-047 §5).

**Enforcement is at RUNTIME, not in the tree lint.** The authority is the
pre-flight validator (`_contract_validate_pipeline`, called from the runner
before dispatch), because it walks the **resolved** stage list against the
configured `plugins_root`. A stage may be authored outside this repository —
that is the whole point of the plugin contract — and a lint over `plugins/`
cannot see it. The tree-wide lint remains as the fast local signal for plugins
that DO live here, and `preflight-lint-parity-test.sh` keeps the two views from
drifting, exactly as it does for the rest of §4's codes.

A missing summary is a refused template, not a warning. The failure mode it
prevents is silence, and a warning about silence is itself easy to not hear.

**A consumer declares nothing.** This is the deliberate asymmetry with §1, and
the distinction is load-bearing:

| | `inputs:` (§1) | summaries (§9) |
|---|---|---|
| declared by consumer | yes | no |
| resolved to a path | yes | no — rendered as text |
| read programmatically | yes | no — context only |
| missing when required | refuses dispatch | renders nothing |

§1's model is right for data a stage *operates on*: naming it proves the stage
knows what it needs, and the engine can refuse before dispatch. It is the wrong
model for context that is merely *useful*, because every new consumer costs a
declaration and a bespoke reader — which is how `acceptance-summary.txt` came to
be written by `spec-acceptance` and read by nobody. It was the only undeclared
output in the tree.

**Bounds (ADR-029).** Per-iteration prompt growth previously caused three
consecutive 900s `max_turns` timeouts. The block is therefore **latest-wins per
stage** — flat in the number of stages, never in the number of iterations — and
capped per summary and in total, truncating with an explicit marker so a reader
can distinguish truncation from absence.

**Roster (ADR-040 §4, #1898).** Only stages declaring `convergence: gate`
contribute. Whether an *advisory* stage's output may reach the build loop is an
open decision in #1898 requiring an ADR-040 §4 amendment; collecting every
summary indiscriminately would answer it by accident. ADR-040 §5's
machine-enforced invariant is not weakened: it governs whether a stage may
**block**, and injecting text into a prompt does not place a stage on a
convergence path.

**OUTPUT_UNCONSUMED (retired 2026-08-30, #1980).** §4's bidirectional check
rejected an output no `inputs:` named. A summary needed a third exemption
because neither existing escape fitted — it is not a terminus, and `advisory`
asserts "not consumed by stages", which is false when the engine consumes it.
That exemption is gone with the check: the annotation lived in the PRODUCER's
manifest while the fact it asserted is a property of the TEMPLATE, so a producer
was asked to declare something it cannot know. The mirror direction — a required
input naming no producer — remains enforced; that one breaks a run.

**Ordering** follows completion, read from `.stage_statuses` key order in
`pipeline-state.json` (jq preserves insertion order), so no new bookkeeping
exists to drift.

## Alternatives considered for §1 (added 2026-08-12, #1768)

Recorded because the reasoning is not recoverable from the decision alone, and a durability check found it living only in a local, gitignored store.

**A — keep `from: <producer-stage>.<output_id>`** (this ADR as originally written). Rejected on two counts. It couples a plugin to a flow name, undoing on the data side what ADR-042 bought on the dispatch side — a plugin declaring `from: intake.scope_manifest` only works in a template that happens to name a stage `intake`. And it cannot express a producer that runs later, so it still requires the untyped `source: artifacts` escape hatch for the rewind case, which is the defect #1768 opened with.

**B — the consumer names the producing stage but not the output** (`from: intake`, receiving whatever `intake` declares). Better than A: no restated path or type, and a consumer takes what it needs by output id. Still rejected — it keeps the flow-name coupling, and a backwards edge is still refused, so the escape hatch survives.

**C — the template writes every wire explicitly**, with manifests declaring named slots. Fully decoupled and it handles backwards edges natively, being what `cycles[].feedback` already does. Rejected as redundant rather than wrong: with output ids unique per flow (§5), the wire the template would state is exactly the one the engine can derive, so writing it creates a second source of truth that can drift from the first. Retained as the **explicit override** in §1 for a case where derivation is genuinely ambiguous; no case in the tree is.

**D — no input declaration at all**, the template being the only source. Rejected because nothing would then declare what a stage *needs*, so a forgotten wire could not be caught at load — only when the stage runs and fails, which for an LLM stage is a wasted model call. Phase 0 exists to move failures earlier, not later.

**What was chosen** keeps C's decoupling and D's minimal manifest while preserving load-time enforcement: the stage declares names (so the engine knows what to check), and nothing declares wires (so nothing can drift).

## Consequences

**Positive:**
- A single authoritative reference at a stable ADR number, without the accumulated amendment noise of ADR-020.
- The stub content (type-mismatch check, `valid_verdicts`) is explicitly named and deferred rather than silently inherited.
- The duplicate-number ambiguity (ADR-020-deferred-tracker.md vs ADR-020-inter-stage-data-contract.md) is resolved by retiring ADR-020 under the new superseded status.

**Negative / costs:**
- Existing cross-references to ADR-020 remain valid (the file is kept for history); new references should cite ADR-055.
- The type-mismatch check stub is still open; this ADR records the gap but does not close it.

## Implementation Notes (issue #1820)

No code changes are introduced in this issue. ADR-055 documents the contract at its current stable state as of 2026-08-09.

Relevant code sites:
- `core/pipeline/contract-validator.sh` — pre-flight validator; type-mismatch stub at line 289.
- `scripts/lib/manifest-graph.sh` — shared YAML manifest parser used by both the runtime validator and the CI lint.
- `scripts/lib/lint-contract.sh` — CI lint; wired into `npm run lint`.
- `core/pipeline/runner.sh` — validator integration point after `load_template`.
- `tests/integration/pipeline-preflight-missing-stage-test.sh` — keystone integration test for enforce-mode behavior.
- `tests/unit/core-pipeline-contract-validator-test.sh` — unit coverage of the validator.
- `tests/unit/preflight-lint-parity-test.sh` — **this claim was wrong and is corrected 2026-08-12 (#1768).** The test does *not* compare the two implementations' results. It asserts that both files contain the string `manifest-graph.sh` and that the shared parser returns non-empty output for one fixture. It is a parser-wiring check, not a parity check — which is why the two implementations were free to diverge on the source vocabulary and on which inputs they validate at all, undetected. #1768 makes it compare verdicts.

## Amendment (2026-09-27): a reader that may not change the repository reads and reports

Two #1845 runs showed what the summary framing did to stages that only judge:

- **Run 36274909946** — issue-acceptance's own claim came back into its next
  prompt under "RESOLVE these findings before completing", and it repeated the
  claim every iteration, even with the suite 741/741 green.
- **Run 36332698182** — spec-correspondence, a judge, was handed three findings
  stamped RESOLVE, spent 19 minutes editing a failing test instead of judging
  (9 SPECs unjudged), and the write boundary halted the run.

Three rules, all keyed on one manifest fact — `capabilities.writes_repository`
(#2174) — and none on a stage name:

1. **A stage never sees its own earlier verdict.** `stage_summaries_prompt_block`
   and `stage_summaries_count` skip the reader's own stage, including anything
   hydrate restored from a prior run. Every judgment starts fresh.
2. **Only a stage that can fix is told to fix.** An unowned failure is framed
   RESOLVE only for a reader that declares `writes_repository`; any other reader
   gets it as "context only: your job is to read and report, not to fix this",
   and the block's opening line says the same. A reader with no manifest (the
   cycle banner, ad-hoc callers) keeps the previous framing.
3. **A non-writer is told its scope first.** The router opens its prompt with
   `## YOUR SCOPE (engine-provided)`: read and report; do not create, modify or
   delete any file in the repository. Generated from the manifest, so it covers
   every such stage — gates, judges and lenses alike — and cannot drift.

An instruction lowers the odds; it guarantees nothing. The guarantee is the
write boundary's undo-and-retry (ADR-058 C12 amendment).

Verification: `tests/unit/judge-framing-test.sh` (J1–J7) — retired 2026-10-12 with the block it tested; the read-only rule is now the engine's (`tests/unit/stage-prompt-contract-test.sh` R2).

## Amendment (2026-09-28): a finding belongs to the author of what was judged

Rule 2 above was wrong for one kind of stage. **#1847 run
20260928070345-90197**: spec-coverage said three times that the design kept
hardcoded artifact paths the issue says to delete. design writes `design.md`,
not the repository, so rule 2 showed it every finding as "context only: your
job is to read and report, not to fix this" (`resolve=0` on every call). It
argued with the finding instead of acting on it, and the flawed design went on
to build. "May change the repository" was standing in for the real question:
**did this reader author what the finding is about?**

1. **A judge declares what it judges.** An input marked `under_review: true`
   is the artifact under review; its other inputs are what it judges *against*.
   When the judge's result names no `about` (#2180, which still wins), the
   engine resolves that input's producer as the finding's owner — within the
   flow from the producer index (§5), or, with no flow, only when exactly one
   plugin in the tree declares the output. Several judged inputs share one
   owner or make none. Nothing is guessed; no stage is named.
2. **The owner is told to fix it, writer or not**, and the block's opening
   line no longer tells a reader holding its own finding to "fix nothing".
   Everyone else sees it as context naming the owner.
3. **The scope line states only what is true for every non-writer**: it may not
   change the repository and writes only its named outputs. "Your job is to
   read and report" moved out of it — it was false for an author like design —
   and lives in the summaries header, which knows whether the reader owns a
   finding.

4. **A routed fault belongs to whoever the rewind re-runs.** #1846 run
   20260928110313-2244: acceptance-gate declared a `specification` fault, the
   template's `route_back` rewound to `design_verify_cycle`, and design re-ran
   being told the fault was "the engine's to route, not yours to fix". When a
   failing stage's `fault` matches a `route_back` edge (`field: fault`), the
   owner is the author inside the edge's target unit — the member that unit's
   judges mark `under_review`. Derived from the template and the manifests
   only; edges or authors that disagree make no owner, and with no template
   loaded the fault keeps its context framing.

**Where to mark it.** An input whose producer is the one stage able to act on
the finding: spec-coverage and design-gate (`design`), validate
(`deploy_result`). **Not** an input with several authors or none that can act:
the diff and the test results (issue-acceptance, spec-acceptance, the tool
gates, review lenses) are the work of build *and* test-author, and those
readers already get RESOLVE as repository writers; an aggregator's inputs are
other judges' verdicts, which no judge fixes.

Verification: `tests/unit/finding-owner-under-review-test.sh` *(removed with what it tested)* (U1–U15; U9 fails
on any `under_review` naming an output no plugin produces), and J5/J6 above for
the scope line.

## References

- [ADR-001](ADR-001-plugin-contract.md) — plugin contract; this ADR extends the manifest schema.
- [ADR-006](ADR-006-resume-contract.md) — resume contract; `preflight_failed` pipeline status; resume-mode artifact-existence check (§6).
- [ADR-013](ADR-013-canonical-stage-list.md) — canonical stage list.
- [ADR-015](ADR-015-stage-io-capture.md) §v4 — stage I/O ordering; same chokepoint pattern.
- [ADR-019](ADR-019-review-fail-closed-on-test-failure.md) — fail-closed precedent.
- [ADR-020](ADR-020-inter-stage-data-contract.md) — superseded; kept for audit history.
- [ADR-047](ADR-047-stage-agnostic-mechanics.md) — stage-agnostic mechanics; the parent principle (mechanics read declared data, not stage names).
- [ADR-054](ADR-054-stage-contract.md) — stage contract; disposition vocabulary and v2 result file channel.
- `core/pipeline/contract-validator.sh` — runtime entry point.
- `scripts/lib/manifest-graph.sh` — shared parser.
- `scripts/lib/lint-contract.sh` — CI lint.
- `tests/integration/pipeline-preflight-missing-stage-test.sh` — keystone test.

### Amendment (2026-10-04, #2271) — the finding-owner rules are withdrawn

The engine no longer resolves who owns a finding: `about`, `under_review` and the routed-fault owner are gone with `core/pipeline/finding-owner.sh`. Every reader gets the same framing for a failing stage, its numbered findings, and answers each one itself (ADR-068 §5–§7). Tests: `tests/unit/stage-boundaries-test.sh` SPEC-1, `tests/unit/no-fault-routing-test.sh` R3.

### Amendment (2026-10-05, #2303) — issue-acceptance judges the whole issue

issue-acceptance judges every requirement the issue states, including what its tests must catch (for example "putting the old code back turns the test red"). For each one it asks: if the change were broken, would its tests catch it? If they would not, the requirement is unmet. Its prompt used to say a requirement about how the change is verified "is proven by the pipeline itself; never judge it here". The pipeline does not prove those. On #2035 the stage passed PR #2298 although the guard loop the issue asked for was not expanded and a bare parser call left every test green. A SPEC that narrowed a requirement still does not make the narrowed version enough. spec-coverage keeps its exemption: it maps requirements before any code exists.

What issue-acceptance reads for each requirement, and what it does when it is not sure, is ADR-069 §7 (#2304): it gets every requirement's status in plain words, a done one's evidence, and may answer that it is not sure, which is reported as an open item with what would settle it (#2330).

Enforced by: `tests/unit/issue-acceptance-test.sh` SPEC-9, which builds the prompt with the plugin's own composer.

### Amendment (2026-10-06, #2326) — the index says which inputs are an earlier run's

§1.2 keeps prior-run reuse outside the input model, but since #2095 a declared input with no copy from this run falls back to the copy an earlier run saved. The index now says so: every such path is also listed under `earlier_run`, and the prompt's input block labels it as from an earlier run, for reference only. A stage that judges results (`convergence: gate`, or `aggregates:`) is never handed one. The rule is ADR-050 §8.

Withdrawn 2026-10-12 with ADR-050 §8 (see ADR-050 §9 and the amendment below): there is no earlier-run copy and no label.

### Amendment (2026-10-12) — every stage's latest output goes to every later stage

There is no "what a stage depends on". The engine hands every stage the latest output of every stage that
has run — its own included, whichever try or run wrote it (ADR-068 §8, ADR-050 §9):

- **The index lists every output.** `stage-inputs/<stage>.json` (`schema_version: 2`) has an entry for every
  output id in the flow whose file is there, keyed by the producer's output id as before, so a stage reads
  the ones it needs by name. A map producer's id lists the members that are there. A file that is there but
  unusable (#1894) is left out and announced (`stage.input.degraded`).
  > **Amended 2026-10-25 (ADR-065 §5, round 7).** The check is made once per change of a file, not
  > before every stage: a check that passes leaves a mark made before it read the file, and while
  > that mark is strictly newer than the file nothing has written it since, so it is not parsed
  > again. Any write after the mark — in place, by a move, or emptying it — is checked again. A
  > file put in place with an older timestamp (a move of an older file, `cp -p`, `touch -t`) is
  > the one change this cannot see.
  > **Amended 2026-11-11 (#2519).** An empty file is empty, not unusable: it is left out of the
  > index and nothing is announced. The engine empties a stage's errors log at each dispatch and
  > writes to it only on a failure, so an empty `test-errors.log` means nothing failed; on #1805
  > run 42943504314 it was announced damaged 14 times. An output a stage must write is refused empty
  > when the stage ends (#1803). Unusable stays what it is for JSON: a file `jq` cannot read.
  > Enforced by `tests/unit/output-check-memo-test.sh` M6, M8.
- **Nothing is refused over a missing output.** The pre-dispatch `INPUT_MISSING` / `INPUT_DAMAGED` /
  `EXTERNAL_UNSUPPLIED` refusal is removed: a stage that finds something it needs missing says so in its
  own result (e.g. review-aggregator's "no review happened").
- **Declared `inputs:` stay, for the template checks only** *(superseded the same day by the amendment below — declared inputs are retired)*. They no longer limit what a stage receives.
  Two load-time checks still read them — ADR-040 §5 (a model-judged gate must judge against something
  authored outside its own loop) and the cycle `feedback:` target — and the pre-flight validator's §1.5
  refusal of a required name no stage produces. Retiring the declarations needs those checks redesigned.
- **One prompt block replaces two.** The router's `## STAGE INPUTS` (declared paths) and `## STAGE
  SUMMARIES` (summaries, the stage's own skipped, older stages dropped to fit a total, members of an
  aggregate suppressed) are replaced by the engine's **Previous work** block (ADR-067 §8): every stage's
  output paths, summary, findings, error output, notes file and what moved since it last ran. §9's
  obligation stands: every stage-bound plugin declares exactly one summary output.

Enforced by: `tests/unit/stage-prompt-contract-test.sh` P1–P8 (the block), `tests/unit/stage-input-resolve-test.sh` SPEC-1, SPEC-2, SPEC-9, SPEC-10, SPEC-12 (the index), `tests/unit/stage-blocks-dispatch-test.sh` D3 (no refusal), `tests/unit/review-aggregator-closeout-test.sh` *(removed with what it tested)* K11 (a stage's own check).

### Amendment (2026-10-12) — declared inputs are retired

Every stage gets every stage's latest output (above, ADR-068 §8), so a declaration of what a stage
needs promises something nothing reads. They are retired, with everything that only checked them:

- **No stage declares `inputs:`.** A manifest that still does is refused at pre-flight
  (`INPUTS_RETIRED`) and by the tree lint, so a stage written for the old contract is told, not
  misled. A stage reads what it needs from the index by output id and says in its own result when
  something it needs is missing.
- **Gone with them:** §1.5's name resolution (`INPUT_UNRESOLVED`, `INPUT_AMBIGUOUS`), `SELF_REF`,
  the input `required:`/`source:`/path-variable checks, §3's external allowlist, and the tree lint's
  input graph. The lint's scope is now every stage — a manifest that writes a stage result
  (`provides.result_contract`).
- **A cycle's `feedback:` edge is refused at load (§4).** It only declared that an output flows back;
  the orchestrator delivered nothing through it. The parser, `CYCLE_FB_UNDECLARED`, and the
  `cycle.feedback.missing` / `cycle.feedback.absent` events are removed.
- **What still holds:** output ids are unique (§5), each output has a versioned type and a known
  format, every stage declares exactly one summary (§9), and the aggregator wiring (ADR-040 §7).

Enforced by: `tests/unit/retired-impact-review-report-inputs-test.sh` RT4 (no manifest declares
inputs, no template wires feedback, no check reads inputs, a manifest declaring inputs is refused);
`tests/unit/preflight-lint-parity-test.sh` (the lint and the validator refuse it alike);
`tests/unit/lint-contract-scope-derivation-test.sh` (lint scope is every stage);
`tests/unit/summary-retire-wiring-test.sh` SPEC-5 (no template wires `feedback:`).

### Amendment (2026-10-15, #2364) — no stage's code names another stage or its output

Every later stage is handed every earlier stage's latest output (§1, amended 2026-10-12). A stage finds
what it needs among them **by what it contains**, never by which stage made it: no lookup by another
stage's output name (`.inputs.design`), no path to another stage's file (`$artifacts_dir/plan.json`), and
no refusal because a named output is missing. `scripts/lib/earlier-output.sh` does the finding —
`earlier_output_with_text <ERE>` and `earlier_output_with_json <jq-test>`, and finders named for the kind
of content (the acceptance contract, the work plan, the requirements, the issue text, a test run, the
change as a patch, a deploy result, a PR address). With no index (a stage run by hand) it searches the
run's artifacts and state directories. intake's result now carries the issue text (`data.issue_text`), so
it can be found by content *(amended 2026-12-16, #2680, ADR-077: no stage keeps a copy; the issue
text is hydrate's `issue-text` records, read with hydrate's reader, `earlier_issue_text`)*. A stage that calls another stage's code within its own dispatch (pr-delivery →
merge → pr-open) is handed that stage's result path in a variable (`MERGE_RESULT_FILE`,
`PR_OPEN_RESULT_FILE`), never by its file name. pr-open and merge no longer read the retired review
stage's file; "a review ran" is the engine's word (`ZBUILD_RUN_FLAGGED`, yes|no). Every deploy result
says whether anything was deployed (`data.deployed`, false unless a release was cut) — that is how a
later stage knows it for a deploy result *(#2680: the deploy stages and their result type are removed)*. test needs nothing from the stage that made the change: it
runs the suite with no patch (its old guard on `diff.patch` is gone).

Enforced by: `tests/unit/earlier-output-by-content-test.sh` C1–C6, C8 (C6 runs
`scripts/lib/lint-stage-output-names.sh`, which is in `npm run lint`; C7 and the deploy stage's own
test, which held a deploy result to `deployed`, went with the deploy stage, #2680); `plugins/tool/test/tests/test-test.sh` test 2 (no patch,
the suite runs); `tests/unit/merge-v2-result-test.sh` [#2364] (merge names its result; no review word, no
auto-merge); `tests/unit/pr-open-v2-result-test.sh` SPEC-11 (no review word, no PR, whatever is on disk).

### Amendment (2026-11-04, #2470) — §9: a summary does not copy the stage's findings

On #1805 run 41845438073 every design finding was shown twice to the next try: once from design's result, once from its summary, which listed them again. A summary says what the stage did and where its output is. When a stage's result carries findings, its summary does not repeat them: Previous work shows them once, numbered, from the result (ADR-067 §8). design's summary for a design that fails its checks says how many checks it fails and that the findings are in its result.

Enforced by: `tests/unit/judge-feedback-test.sh` F3 (the finding is in design's result, and not in its summary).

## Amendment 2026-12-01 (#2675) — §1: records, not result files

ADR-077's shared record will hold what a stage now finds in earlier stages' outputs (§1): its requirements, design parts, tests, changes and findings, each with its state. A stage still names no other stage; it reads records by kind and state, and the engine, not the stage, decides where a message of records goes (ADR-077 §6). Nothing moves in #2675: each stage moves in #2677–#2680, which amend this section then.

## Amendment 2026-12-07 (#2678) — pr-open reads design's records

pr-open finds design's records among the earlier outputs, by what they hold, and its body's goal is design's title record and its work items design's steps, read by the one design reader. A JSON plan's `.goal` and `.steps` are no longer read: design's records hold neither.

Enforced by: `tests/unit/pr-open-v2-inputs-test.sh` [SPEC-31]; `tests/unit/earlier-output-by-content-test.sh` C12 (design's records found by one grep).

## Amendment 2026-12-07 (#2678) — results found by their stage's reader

`scripts/lib/earlier-output.sh` no longer finds every kind of content itself: a result one stage writes (a test run, the change as a patch, the review findings, the scope manifest, the issue text) is found by that stage's reader, declared in its manifest and handed on by the engine by name (ADR-077 amendment 2026-12-07, results). The finders keep their names, so a stage still asks for content by what it is and names no other stage; a shape several stages write is still found here.

Enforced by: `tests/unit/results-readers-test.sh` RS5.

## Amendment 2026-12-14 (audit D2/D3) — hydrate reads the issue; the inputs as a list

Decided with the user 2026-12-14 (ADR-077, the audit D2/D3 amendment). Hydrate reads the issue's title and body and keeps them as its `issue-text` records; its result carries the issue as read (`data.issue`) *(amended 2026-12-16, #2680, ADR-077: no copy; it names only a stand-in it made for an offline smoke run, `data.placeholder`)*. Intake finds both by what they hold, through hydrate's reader (`earlier_issue_read_v`, `earlier_issue_texts_file`, `plugins/tool/hydrate/lib/reader.sh`; only hydrate's own reader names hydrate's file), and design finds the texts the same way. With the input index the dispatch hands a stage its inputs' paths, a line each (`ZBUILD_STAGE_INPUT_PATHS`, ADR-065), which every search of earlier outputs lists first.

Enforced by: `tests/unit/intake-reads-hydrate-texts-test.sh` I1, I4; `tests/unit/earlier-output-by-content-test.sh` C5; `tests/unit/stage-records-index-test.sh` RI7.

## Amendment 2026-12-15 (audit D-3) — the index by the flow, nearest stage first

Decided with the user 2026-12-15. The input index lists the outputs by the flow, nearest stage first: the latest stage's, then the one before it, a stage's own in its stage file's order (`_IR_ORDER`, `core/pipeline/input-resolve.sh`). The paths handed on with it (`ZBUILD_STAGE_INPUT_PATHS`) keep that order. A search of earlier outputs takes the first match, so when two outputs match it is the nearest stage's: the latest word. Before this the index came in the order a hash gave, which no one chose. Earliest first was measured and cost one more exec (ADR-065), since a stage most often asks for what the stage just before it wrote.

Enforced by: `tests/unit/stage-records-index-test.sh` RI8; `tests/unit/earlier-output-by-content-test.sh` C9, C10 (the first match in the index, set by the flow).

## Amendment 2026-12-15 (audit E, F28) — §1: a prompt names no stage

- **§1:** a stage's prompt names no other stage either: it says what kind of record or output it means (a design part, a test, the issue's requirements), never which stage makes it.

Enforced by: `tests/unit/prompts-name-no-stage-test.sh` PN1 (build's, design's, the repository check's prompts and the unclear rule), PN2 (the record-form instructions, design's check's prompt and messages, a lens's prompt); `tests/unit/prompt-contract-every-stage-test.sh` PN3 (every stage's prompt as composed, data set aside).

## Amendment 2026-12-15 (audit F25, #2745) — §7: the pre-flight validator has no switch

The pre-flight validator is always on (decided with the user 2026-12-15): a violation writes `status: preflight_failed` (ADR-006) and the run halts before any stage runs. `ZBUILD_CONTRACT_VALIDATOR` and its `warn` / `off` modes are gone, with the `pipeline.preflight.config_invalid` event that named an unknown mode. Enforced by `tests/integration/contract-checks-always-on-test.sh` [F25].

## Amendment 2026-12-16 (#2748) — §7: a refusal is recorded once, a resume is checked

A pre-flight refusal is recorded by `zb_preflight_record`, the one place every start-up refusal is written (ADR-006 amendment 2026-12-16): `pipeline.preflight.fail` with its reason (`contract_violation` here; the event no longer carries a count) and the `preflight_failed` stub, which never overwrites a state file that holds a run. The validator and every other start-up check run on a resumed run too. Enforced by `tests/integration/startup-refusals-test.sh` [G4] (contract_violation, fresh and resumed) [G2].

## Amendment 2026-12-17 (#2754) — the lint scope is provides.output

Where this ADR says the lint's scope is a manifest that writes a stage result (`provides.result_contract`), read `provides.output` (ADR-054 §5, amended 2026-12-17): the stage's one output file, its verdict then its records.

Enforced by: `tests/unit/lint-contract-scope-derivation-test.sh`
