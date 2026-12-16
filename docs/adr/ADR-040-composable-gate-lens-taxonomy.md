# ADR-040 — Composable gate / lens taxonomy (the convergence-path invariant)

**Status:** Accepted (2026-06-27); amended 2026-12-14 (audit D: a low finding fails the lens; a note is its status); amended 2026-12-09 (#2679, §3: a lens finding names the kinds that must change); amended 2026-12-04 (#2694, §3: the correctness lens reports a fix that leaves the outcome open; the scope lens does not report one that closes it); amended 2026-11-27 (#2639, §3: the tests lens reports a mock reply holding what our own code writes); amended 2026-11-26 (#2630, §3: a tests lens; the correctness lens keeps logic; a suspicion sends the change round once); amended 2026-11-26 (#1722, #2372 amendment: the acceptance check's closing event carries the result's outcome and reason); amended 2026-11-26 (#2615, §3: behaviour the issue asks for that no requirement covers is fix: design); amended 2026-11-22 (#2584, §3: the lens job texts ask about partial reads, data trusted without knowing its writer, calls with no timeout, what an interrupt leaves behind, tests that reach real services and Enforced-by entries; "fails loudly" means an event or a status line); amended 2026-11-16 (#2556: the shape floor is gone; a run-shaping change always runs the shape tests); amended 2026-11-15 (#2548, §3: each lens's job is its own text, ADR-038); amended 2026-12-13 (ADR-078: stage files; roles gone; a map lists stages); amended 2026-12-13 (#2737, ADR-078 §6: `type: parallel` is gone; what this ADR says of a parallel group is history, and a map runs stages at once); amended 2026-12-12 (audit C1, ADR-077: loops end by the records).
**Related** — dispositions below are **PLANNED** (declared here, executed in later issues of EPIC #1129 alongside the code that lands the decomposition); **this PR edits no existing ADR**:
- evolve-planned: ADR-037 (the objective-gate *monolith* decomposes into many first-class `kind: tool` gate stages + a gate-aggregator; ADR-037's two-layer invariant is preserved and made machine-enforced)
- supersede-planned: ADR-038 (its single-stage packaging of the lens fan-out is replaced by composable `kind: agent` lens stages + a review-aggregator; the lens *content* and evidence-fed contract are kept)
- amend-planned: ADR-013 (canonical-stage list — gate/lens stages are addressed by stage id; the gate-aggregator + review-aggregator are the canonical convergence-bearing rows)
- amend-planned: ADR-019 (fail-closed re-expressed as "a failing mechanical gate fails the gate-aggregator")
- depends: ADR-039 (parallel stage groups) — gates and lenses are packaged as `type: parallel` groups
- peer: ADR-039; EPIC #1129
- applied-by: ADR-046 (#1218) — `design-gate` is a new `convergence: gate` T0 member of
  `simple.yaml`'s `design_verify_cycle`; its sibling `impact` is advisory BY PLACEMENT
  (a lone top-level stage, no marker, off the convergence path). The typed-aggregator
  preflight rule (A) is satisfied by binding `exit_when` directly to the single gate member.
- extended-by: ADR-047 (#1277) — §7's "discovered, not hardcoded" marker principle is
  extended from must-pass-set discovery to the verdict-channel (§3) and capability-flag (§4)
  metadata, and to fail-closed membership/order preflights (§5), so no mechanic names a stage.
**Issue:** #1143 (EPIC #1129, D1)

## Context

ADR-037 drew the load-bearing line: **mechanical, deterministic, no-LLM checks may hard-block merge;
semantic, LLM judgment is advisory and never blocks.** Its §3 stated the invariant as prose — "No
objective gate is an LLM; no semantic lens hard-blocks merge" — and ADR-038 packaged *all* the semantic
judgment into one `review` stage.

ADR-037 left the objective layer as a conceptual *set* of gates but did not give each gate a first-class
identity, and ADR-038 bundled the lenses inside a single stage's hand-rolled fan-out. Two gaps follow:

- **The invariant is asserted by hand, per stage, not enforced by construction.** Today a test reads one
  stage's body and checks "does this objective-gate stage call the router?" (ADR-037 §3). That is a
  spot-check, not a structural guarantee. As the gate set grows and lenses multiply, nothing *mechanical*
  stops a future author from wiring an LLM stage into the must-pass set or into an `exit_when`, quietly
  re-merging the two layers ADR-037 split — the exact BLUR ADR-037 exists to prevent. MEMORY's recurring
  lesson is that "LLM review verdict advisory, mechanical acceptance-gate authoritative" only holds if it
  is enforced, not documented.

- **The two layers are not yet *composable* in the template.** ADR-037's gates and ADR-038's lenses want
  to be many small stages that run concurrently and aggregate (ADR-039), but their identities, their
  `kind`, and the rule binding `kind` to "may-block vs advisory" are not codified. Without that taxonomy,
  the decomposition has no schema and the invariant has no field to check.

ADR-039 supplies the missing dispatch + aggregation machinery (`type: parallel` groups,
`aggregate: all_pass` / `advisory`, the group-verdict). ADR-040 supplies the **taxonomy** that classifies
stages into the two kinds and the **machine-enforced invariant** that keeps them from re-merging.

## Decision

Define a two-class stage taxonomy and a machine-checked invariant that binds class → blocking authority.

### 1. Gate stages — `kind: tool`, T0, no-LLM, may block

A **gate** is a mechanical check stage with `kind: tool` (ADR-001 plugin kinds), tier **T0**, and **no
router/LLM call** (ADR-037 §3). The gate set is ADR-037's objective layer, now each a first-class stage:
`gate_suite` (full suite green), `gate_lint`, `gate_negctl` (baseline-fail), `gate_reachability`
(ablation), `gate_shape_floor` (golden/stage-shape), `gate_coverage` (statement floor),
`gate_scope` (scope-adherence), and `gate_typecheck` (ADR-033 promoted). Each is deterministic,
auditable, and gameable only by actually satisfying it.

### 2. Gate-aggregator → `exit_when` (the only thing that can block)

The gate stages are packaged as an ADR-039 `type: parallel` group with `aggregate: all_pass`. The
**gate-aggregator** collapses the member verdicts to one group verdict (`pass` iff every gate passed),
and the surrounding `flow:`'s `exit_when` / `blocking` evaluates against *that* group verdict. The
gate-aggregator group is the **only** convergence-bearing, merge-blocking construct in the pipeline. This
is where ADR-019's fail-closed lives now: a non-green suite (or any failing mechanical gate) fails the
gate-aggregator, halting before the semantic layer runs.

### 3. Lens stages — `kind: agent`, LLM, advisory only

A **lens** is a semantic judgment stage with `kind: agent` (LLM-backed), fed **distinct mechanical
evidence** per ADR-038 §2 (a lens reads a *different artifact*, not a different prompt over the same
diff). The lens set is ADR-038's rehomed cq + persona content (security / logic / integration /
completeness / error-handling / performance / edge-case, the persona plugins, design-decision-honoring,
assertion-integrity). Each lens is now a first-class stage, not a sub-routine of one review stage.
Each lens's job is its own text, kept by the review-lens stage; the persona it runs as is who does it
(ADR-038, amended 2026-11-15, #2548).

### 4. Review-aggregator → advisory report (never blocks)

The lens stages are packaged as an ADR-039 `type: parallel` group with `aggregate: advisory`. The
**review-aggregator** merges + de-dups (file + category + proximity) the member findings into the
ADR-038 merge-readiness report. The group verdict is **always** advisory — it never aggregates to a
blocking `fail`, never appears in any `exit_when`, never coerces an `approve`/`request_changes`/`block`
mutation. Escalation to a human PR is decided by ADR-037's `merge_policy` reading the report's
top-severity findings — the report is the *input* to that policy, not a gate.

**Amendment (2026-08-31, #1986 — closes #1898): advisory output DOES reach
downstream prompts.**

#1898 asked whether an advisory stage's findings should feed the build loop, and
required a recorded decision rather than an inherited default. The decision:
**every stage publishes a summary and every following stage ingests them,
advisory included.**

This does not weaken §5. That invariant governs whether a stage may **block** —
whether it can appear in a must-pass set or an `exit_when` predicate — and is
checked against template *structure*. Injecting a stage's text into a prompt
places it on no convergence path. The B5 no-LLM-on-the-convergence-path
invariant is untouched: advisory stages still never gate, never aggregate to a
blocking verdict, and never appear in a predicate.

What changes is the *reading* side, which §4 governs. The argument that settled
it: review finds real defects (#1707 measured 17 lens findings, 1 high, on one
run), and a build re-running without ever seeing them lets the same defect class
survive several iterations, with a human only learning at PR time. The
counter-argument — that feeding advisory findings into build lets a non-blocking
signal shape the code — is answered by the separation this ADR already draws:
shaping the code is what build does with *all* its context, and nothing here
lets an advisory stage decide whether the work converges.

**Duplication is prevented by construction.** An aggregator declares the roster
it covers (`aggregates: <convergence-marker>`); the engine ships only the
aggregate and suppresses those members' own summaries. An aggregator that
suppresses a roster must itself publish a summary — deleting a roster's findings
and contributing nothing in their place is a silent loss, and is guarded by a
tree-wide test rather than left to review.

**Amendment (2026-08-31, #1988): the aggregator stops rendering; each gate
publishes its own detail.**

The gate-aggregator did three jobs. Two are irreplaceable: it produces the ONE
convergence verdict §5 requires a cycle to bind to, and it rolls up the declared
fault class (ADR-061). The third — rendering `gate-feedback.md` and
`design-feedback.md` — existed only because it was the sole path for gate detail
to reach a prompt: five gates declared nothing but a result JSON.

ADR-055 §9 made another path, so each gate now publishes its own detail as a
`summary: true` output and speaks for itself. Authoring prose *about design* was
never this stage's business — it relays a fault class each gate declares; it
does not decide what design ought to read.

Two consequences, both structural rather than stylistic:

- The aggregator also stops declaring `aggregates: gate`. It publishes no text,
  so covering the roster would suppress the members and ship an aggregate
  containing nothing.
- The routed/residual **partition disappears as a concept**. It existed because
  build read a *partial* payload and had to be told the remainder was "handled
  elsewhere". With every failing gate publishing its own finding there is no
  partial view to caveat. The property #1757 established — that a routed gate
  never takes build-fixable findings with it — survives as: every failing gate
  is named in the aggregate and publishes its own detail.

### 5. The convergence-path invariant (machine-enforced)

> **No `advisory` stage may appear in the must-pass set or in any `exit_when` predicate.**
> Equivalently: every stage on a merge-blocking convergence path is declared `convergence: gate`
> (mechanical, no model.route); every `convergence: advisory` stage aggregates `advisory` and is
> reachable only from a non-blocking group.

This is ADR-037 §3's prose invariant promoted to a **structural, checkable** property of the resolved
template. **The discriminator is the `convergence:` marker (see §7), not `kind:`** — the original
`kind:`-based phrasing mis-classified `acceptance-gate`, which is `kind: agent` (it is dispatched like an
agent stage) yet wholly mechanical (it shells negctl + reachability, no model.route call) and is a
legitimate must-pass gate. A validator walks the resolved flow and fails the template if:

- any `exit_when` / `abort_when` predicate references a stage (or a parallel group) that transitively
  contains a member that is **not** `convergence: gate` (i.e. `convergence: advisory`, or an
  undeclared-marker stage that is `kind: agent` — fail-closed: an undeclared LLM stage may not gate); or
- any `aggregate: all_pass` (potentially-blocking) parallel group contains such a member; or
- any stage with a router/LLM call (that is not a declared `convergence: gate`) is reachable on a path
  that can block merge.

Because the invariant is checked against template *structure* (marker + aggregate-policy + predicate
targets), it is un-gameable by prompt wording — it does not read what a stage *does*, it reads where a
stage *sits* in the convergence graph. This closes the "future author quietly re-merges the layers" gap
that the per-stage spot-check (ADR-037 §3) could not.

**Note (Phase 2, 2026-07-01) — per-member `disposition` refines gate blocking.** A `convergence: gate`
member's `verdict: fail` no longer unconditionally blocks convergence: the gate-aggregator reads the
generic `disposition` field (ADR-021 member-disposition contract) the member wrote alongside its verdict.
`disposition: advisory` (e.g. an infra flake such as a negctl/reachability timeout) is EXCLUDED from the
aggregator's fail set — it is a non-blocking failure, so a flaky sandbox never blocks merge. `recoverable`
and `terminal` (and an ABSENT disposition — fail-closed) stay blocking; `recoverable` additionally drives
another build iteration via the gate→build feedback edge. This does NOT weaken §5: `disposition` demotes a
gate's *failure* to non-blocking on a per-run basis; it never places an `advisory`-marked STAGE on a
convergence path. The structural invariant (marker + predicate targets) is unchanged.

### 6. Composability (boundary)

- Gates and lenses are ordinary ADR-039 parallel-group members and ordinary ADR-001 plugins; adding a
  gate means writing a `kind: tool` T0 stage and listing its id in the gate group's `flow:`; adding a
  lens means writing a `kind: agent` stage (declaring its evidence input per ADR-038 §2) and listing it
  in the lens group's `flow:`. No orchestration code changes per gate/lens.
- The `merge_policy` knob (ADR-037 §4) is unchanged: it reads the review-aggregator's report and the
  gate-aggregator's green to decide auto-merge / escalate / manual.
- ADR-020 inter-stage data contract is unchanged: gates and lenses declare their evidence inputs via
  manifests; lenses do not feed each other (they parallelize per ADR-039 §5).

### 7. The `convergence:` marker, roster-driven aggregation, and consolidated feedback (B1/B2, #1129)

**Canonical marker.** Every gate/lens manifest declares a top-level `convergence:` field (ADR-001):

- `convergence: gate` — mechanical, **blocks** convergence (in the must-pass set). May be `kind: tool`
  OR `kind: agent` (e.g. `acceptance-gate`): the marker, not `kind:`, is the authoritative
  mechanical-vs-advisory discriminator (it supersedes the §5 `kind:`-inference).
- `convergence: advisory` — **never** blocks; must not sit on a must-pass / `exit_when` path (lenses,
  review-aggregator).
- *absent* — not a convergence gate; excluded from the must-pass set (work stages, e.g. `build`).

The gate-aggregator itself omits the marker (it is the collector, not a member of its own set).

**Roster-driven aggregation.** The gate-aggregator's must-pass set is **discovered at runtime** from the
cycle members whose manifest declares `convergence: gate` (excluding itself and any advisory/absent
member) — there is **no hardcoded gate list**. It learns the cycle from `ZBUILD_CYCLE_ID` +
`_TPL_CYCLE_STAGES_<id>`, resolves each member's manifest (by id, else by role binding), and reads its
`convergence:` marker + result-artifact filename (`provides.artifact_type`). Adding/removing a gate from
a cycle's `flow:` changes the must-pass set with **no edit to the aggregator**. When no cycle is in scope
(e.g. the aggregator invoked standalone with result files but no cycle env), it falls back to a fixed
legacy set — regression safety, fail-closed (a roster that resolves to zero gates also falls back rather
than vacuously passing).

**Consolidated gate→build feedback.** The aggregator is the **single collector** of failure detail: on
`verdict=fail` it merges every failing gate's actionable detail (failing tests, acceptance-coverage gaps,
secret-scan hits, …) into one `gate-feedback.md` (a `required: false` manifest output). A cycle wires ONE
`gate-aggregator → build` feedback edge (build input `prior_gate_feedback`, `source: cycle_feedback`),
replacing the prior per-gate `test → build` / `acceptance-gate → build` edges, so the next build
iteration sees the full failure set in one place and the `build_test_cycle` self-heals.

## Consequences

- ADR-037's invariant stops being an honor-system spot-check and becomes a structural property the
  template validator enforces — the two layers cannot silently re-merge.
- The objective-gate monolith and the single review stage both dissolve into composable, individually
  testable stages; a gate or lens is added/removed by editing a parallel group's `flow:`, not by
  surgery on a 900-line shared plugin (the ADR-038 packaging this supersedes).
- Exactly one construct can block merge (the `all_pass` gate-aggregator); exactly one construct produces
  advisory judgment (the `advisory` review-aggregator). The blocking authority is concentrated, auditable,
  and LLM-free by validated construction.
- ADR-019 fail-closed survives, re-expressed as "a failing mechanical gate fails the gate-aggregator,"
  with no verdict coercion anywhere.
- New cost surface: each lens is now its own stage/dispatch. ADR-039's bounded FIFO pool caps the
  concurrency; per-lens model/tier and cost bounds are router config (ADR-017), out of scope here.

## Implementation Notes (EPIC #1129, planned)

### Phase 1 — typed, preflight-enforced aggregators (issue #1177)

The `convergence:` manifest marker is canonical and IS the aggregator/gate TYPE: `gate` = blocking
convergence (drives a cycle's `exit_when`), `advisory` = non-blocking review. Aggregators stay
EXPLICITLY named in the template — nothing is auto-injected; the preflight only asserts the named
wiring is present and type-correct.

- `gate-aggregator` now declares `convergence: gate` (symmetric with `review-aggregator`'s
  `convergence: advisory`), making it the named gate-typed convergence aggregator. It is still excluded
  from its own roster by id (`_ga_build_roster` never aggregates self), so the marker changes nothing
  about must-pass discovery.
- The `aggregate:` group declaration is wired through the runtime parser (see ADR-039 §Phase 1):
  `core/pipeline/template.sh` exports `_TPL_PARALLEL_AGGREGATE_<id>`.
- `core/pipeline/contract-validator.sh` (`_contract_validate_pipeline`), MIRRORED in
  `scripts/lib/lint-contract.sh` for CI parity, FAILS LOUD when: **(A)** a cycle's `exit_when.stage`
  resolves to a convergence-marked stage that is `advisory` or not a cycle member (untyped targets are
  legacy and NOT retro-checked); **(B)** a parallel group declaring `aggregate: advisory` has no
  explicit, non-member `convergence: advisory` aggregator stage. Blocking parallel groups converge via
  their own `exit_when` predicate (the §5 path guard / check (A)) and need no separate aggregator stage.
  Marker resolution is id-first then by `provides.role` — the same resolution the roster-driven
  gate-aggregator uses. Tests: `tests/integration/preflight-contract-templates-test.sh` (the convergence lint itself was retired by #2368;
  the parallel-group test went with `type: parallel`, #2737).

The original ADR PR (issue #1143, D1) authored the ADR text only — no code/template/test changes beyond
the two new ADR files. The taxonomy + invariant landed in later EPIC #1129 issues (the Phase 1 section
above, issue #1177, is the typed-aggregator preflight), in this order:

- **Gate decomposition** — split ADR-037's objective-gate layer into first-class `kind: tool` T0 gate
  stages and package them as an ADR-039 `aggregate: all_pass` parallel group with the gate-aggregator
  emitting the only merge-blocking group verdict. This **evolves ADR-037** (monolith → decomposed gates)
  and re-expresses **ADR-019** fail-closed.
- **Lens decomposition** — split ADR-038's single review stage into first-class `kind: agent` lens
  stages (each declaring its evidence input per ADR-038 §2) packaged as an ADR-039 `aggregate: advisory`
  parallel group with the review-aggregator emitting the merge-readiness report. This **supersedes
  ADR-038's single-stage packaging** while keeping its lens content + evidence-fed contract.
- **Invariant enforcement** — the template validator implements §5: walk the resolved flow, fail any
  template where a `kind: agent` stage is reachable on a merge-blocking path (in an `all_pass` group, or
  referenced by an `exit_when`/`abort_when`). This promotes **ADR-037 §3** from a per-stage spot-check to
  a structural check and is the load-bearing new test.
- **Canonical taxonomy** — **amend ADR-013** so gate/lens stages are addressed by stage id and the
  gate-aggregator + review-aggregator are the canonical convergence-bearing rows.

Ordering guard: ADR-039's `type: parallel` construct + the §5 invariant validator MUST be live before any
template adopts the decomposed gate/lens groups, or a decomposed flow could wire an LLM lens onto a
blocking path with nothing to catch it — re-opening the ADR-037 BLUR this ADR exists to prevent
structurally.

## References

- [ADR-037](ADR-037-objective-gates-vs-semantic-judgment.md) — objective gates vs. semantic judgment;
  its two-layer split + §3 invariant. **Evolve-planned** (monolith → decomposed gates; §3 invariant made
  machine-enforced).
- [ADR-038](ADR-038-adversarial-multilens-review-report.md) — adversarial multi-lens review report; its
  lens content + evidence-fed contract are kept, its single-stage packaging **superseded-planned**.
- [ADR-039](ADR-039-parallel-stage-groups.md) — parallel stage groups; gates and lenses are packaged as
  `type: parallel` groups (`all_pass` for gates, `advisory` for lenses). Dependency; peer in EPIC #1129.
- [ADR-013](ADR-013-canonical-stage-list.md) — canonical stage list; gate/lens stages by id, aggregators
  are the convergence-bearing rows. **Amend-planned**.
- [ADR-019](ADR-019-review-fail-closed-on-test-failure.md) — fail-closed; re-expressed as a failing
  mechanical gate failing the gate-aggregator. **Amend-planned**.
- [ADR-001](ADR-001-plugin-contract.md) — plugin contract; `kind: tool` vs `kind: agent` is the
  taxonomy's discriminator.
- [ADR-033](ADR-033-compile-typecheck-gate.md) — typecheck gate, promoted into the gate set as
  `gate_typecheck` (per ADR-037 §6).
- [ADR-017](ADR-017-per-stage-router-config.md) — per-stage router config; per-lens model/tier + cost
  bounds live here, out of scope for the taxonomy.
- Issue #1143 (EPIC #1129, D1) — this ADR text.

## Amendment (#1219, 2026-07-04) — the gate-aggregator gains a ROUTE verdict

The gate-aggregator remains the **single convergence authority** (§5) — it still collapses the
must-pass roster into ONE verdict and is the only merge-blocking construct. #1219 adds a third
verdict class alongside `pass` / `fail`: **`route_<target>`** (concretely `route_design`).

Roster-driven, no plugin vocabulary: after computing the failed gates, the aggregator reads each
**failed** gate's generic `route_target` scalar (first non-empty wins) and, when present, emits
`verdict = route_<target>` and mirrors `route_target` into `gate-aggregator-result.json`. Because
`route_<target> != pass`, the cycle `exit_when` never falsely converges and `merge` (verdict != pass
→ PR path) never auto-merges — the bounded rewind is owned by the runner (ADR-045), not by merge.
On a route verdict the aggregator also writes a FOCUSED `design-feedback.md` (the design-rooted
gates' detail) instead of the build-facing `gate-feedback.md`, keeping it the single consolidator of
failure detail (§2). The B5 no-LLM-on-convergence-path invariant is untouched (the aggregator is T0).

This is additive: a roster with no `route_target` on any failed gate behaves exactly as before
(`pass`/`fail`), so `standard.yaml` and every existing gate-aggregator test are unchanged. See
ADR-045 (the route_back edge that consumes `route_design`) and ADR-036 (the acceptance-gate that
produces `route_target: design` on a tautology).

## Amendment (#2040, 2026-09-02) — what makes a stage admissible on a convergence path

**Problem.** §5 above states the invariant as *mechanical vs. model*: every
merge-blocking stage is `convergence: gate` — "mechanical, no model.route". But
§5's own justification names a different property:

> it does not read what a stage *does*, it reads where a stage *sits* in the
> convergence graph … un-gameable by prompt wording

**Un-gameability is the property. Mechanical-ness was a proxy for it** — a good
one, and the only one available when §5 was written, because every model-judged
stage then in existence read the artifact it was grading *and judged its
quality*, against no fixed reference at all. A review lens asks "is this good
code?"; the thing graded is authored by the thing being judged, and there is
nothing external to hold it to. That is what §5 closed, and it stays closed.

**The property is not "the gate cannot see what it grades."** A comparison
requires reading both sides: `spec-correspondence` (#2034) must read the
assertion it judges. What makes that comparison un-gameable is that its
**standard** — the SPEC sentence — is authored upstream and cannot be edited by
the stage being judged. The only way to earn a pass is to actually satisfy it,
which is compliance rather than gaming.

**Decision.** A stage may sit on a merge-blocking convergence path when it is
either:

- **(a) mechanical** — no `model.route` call, as before; or
- **(b) model-judged against a standard the judged party cannot re-author** — at
  least one declared **reference input produced outside its own cycle**.

Both forms are admissible. §5's property survives intact under (b): the validator
still reads where a stage sits and what it declares, never what it does, and a
stage cannot talk its way into having different inputs.

**What (b) requires, structurally:**

- The stage declares `inputs:`, and at least one is produced **outside the
  cycle** it belongs to. Inputs produced by same-cycle members are re-authored by
  the loop and cannot serve as a fixed standard.
- Checked at load, in the same walk that enforces §5 today. `GATE_REFERENCE_MUTABLE`
  names a gate whose every declared input is same-cycle;
  `GATE_REFERENCE_UNPROVEN` names one declaring no inputs — absence of a
  declaration is not proof of anything, so it fails closed (ADR-054 §10: *"an
  unenforced declaration is how the contract became fiction"*).
- "Model-judged" is itself a **declared** property: the manifest says it requires
  the router. It is not inferred from `kind:` — `spec-acceptance` is `kind: agent`
  and wholly mechanical, which is why §5 keys on the convergence marker rather
  than the kind in the first place.

**Explicitly rejected: a blanket "LLM stages may gate."** It would reopen exactly
what §5 closed, and the next author who wants a review lens to block would cite
it. The clause is narrow by construction: the immutable standard is the whole of
it, and a review lens has no standard to be immutable.

**On promotion.** Whether a particular (b)-form stage *should* gate is an
operational decision about that stage, made in its own issue. The recommended
safeguard is the second-measurement pattern ADR-036 already uses for
`inert_wiring` (#1711): advisory on iteration 1, authoritative on iteration 2+,
bounding a wrong verdict to one wasted iteration. The architecture decides what is
*admissible*; a stage's own evidence decides whether it is *ready*.

## Amendment (#1874, 2026-10-02) — the shape floor is computed into scope, and a still-correct floor needs no edit

The shape floor (the event goldens and `_TPL_STAGES[N]` tests a pipeline-shape change owes) was computed only when it was judged, so build could be refused the very files the gate then demanded.

- **Into scope.** The engine's one scope list (`ZBUILD_SCOPE_ALLOWLIST`, `_runner_export_scope_allowlist`) is the union of the scope files plan **and design** report, plus the floor whenever a reported file matches `config/shape-change-paths.txt` (`sf_scope_floor_files`).
- **One list everywhere.** Build works to that list, and redaction and shape-floor read the same one.
- **Satisfiable when content-stable.** shape-floor reads the test stage's result by name (`test_results`). An unedited floor file is accepted when a full pass on this exact tree (`tree_sha`) shows it still correct:
  - a test file that is not among the failures;
  - a golden only when nothing failed.

  A targeted run, a different tree or no result is no evidence, and the file must still be edited.

### Amendment (2026-10-04, #2271)

The gate aggregator no longer rolls up a fault class (ADR-068 §9); it emits the one convergence verdict. (Retired by #2368 below.)

### Amendment (2026-10-05, #2301) — every lens finding reaches the PR body

§4's report splits lens findings in two: `findings` (introduced by this change, and the only ones that count toward merge readiness) and `pre_existing` (the code had the problem before this change). The split decides what is *counted*, never what is *shown*. Every lens finding, including every pre-existing one, reaches the PR body.

- pr-open prints the pre-existing findings in their own section, "Already in the code before this change (not introduced here)", after the advisory section. When there are none, the section is left out.
- The section is bounded like the advisory list: five bullets inline, the rest in a `<details>` block, each message cut at 300 characters and escaped the same way.

Why: on #2035 the correctness lens found that the change left a header comment stale that the issue had asked to update. The lens marked it pre-existing, pr-open printed only `findings`, and no reader ever saw it.

Test: `tests/unit/pr-open-advisory-review-test.sh` *(removed with what it tested)* SPEC-24.

### Amendment (2026-10-12) — the reference-input check and review-report are retired

- **The #2040 reference-input check is retired.** It proved a model-judged `convergence: gate` stage
  judged against something authored outside its own loop by reading the stage's declared `inputs:`
  (`GATE_REFERENCE_UNPROVEN` / `GATE_REFERENCE_MUTABLE`). Declared inputs are retired (ADR-055, amended
  2026-10-12): every stage gets every stage's latest output, so a stage's standard is declared nowhere a
  check could read. Which stages may gate is the template's choice — the `convergence:` marker of each
  member and the cycle's `exit_when` — and §5's structural rules on those still hold (an advisory stage
  never gates; `CYCLE_AGG_NOT_MEMBER`, `CYCLE_AGG_TYPE`, `PARALLEL_NO_AGG`). spec-coverage and
  issue-acceptance keep their standard, the issue, because intake writes it before the loop and no stage
  in the loop rewrites it; that is now the template author's responsibility, not a check's.
- **review-report is retired.** `review_lenses` (one `review-lens` work unit per element) plus
  `review-aggregator` replaced it (§3, §4); no template used it.

Enforced by: `tests/integration/adr040-isolated-gate-test.sh` SPEC-1 (a model-judged gate member is
admitted; no `GATE_REFERENCE` violation);
`tests/unit/retired-impact-review-report-inputs-test.sh` RT2 (review-report is gone), RT4 (no check reads
declared inputs).

### Amendment (2026-10-15, #2368 part 1) — the engine combines a loop; gate-aggregator is retired

Supersedes §2, §5's preflight rules, §7 and the #1219 amendment.

- **The engine combines a loop's members by the template's rule.** A loop's `exit_when` names every
  member that must pass (`all:`); the engine evaluates it each round. A member with no outcome this round
  counts as failed — gate-aggregator's fail-closed rule, now the engine's. `gate-aggregator` is retired;
  simple.yaml's and deployed.yaml's `build_test_cycle` list their gates instead.
- **Each loop writes what happened** to `artifacts/<loop>-summary.md` after every round: every member, its
  outcome and its one-line reason.
- **`convergence:` leaves the manifests.** What blocks is the template's: a loop's `exit_when`, and a
  stage's `blocking:`. The typed-aggregator preflight (`CYCLE_AGG_NOT_MEMBER`, `CYCLE_AGG_TYPE`,
  `PARALLEL_NO_AGG`) and the §5 convergence-path lint went with the marker.
- **A check the gate could only not measure does not block.** gate-aggregator excused an
  `advisory`-severity fail; acceptance-gate now reports such a result as pass itself, still listing the
  failures.
- **Stages after the loops get the engine's word:** `ZBUILD_RUN_LOOPS_PASSED` is `yes` only when every
  loop that ran passed. merge and pr-delivery merge only on `yes`; deploy deploys only on `yes` and
  refuses when the word is absent. pr-open makes the PR a draft from the loops' own records.
- **The `approve` rescue is retired** (#2366 left no stage able to write `approve`): a loop that runs out
  of rounds is a run that did not pass.

Enforced by: `tests/unit/engine-combines-loop-test.sh` L1–L4 (the loop's summary; a member with no
outcome holds the loop; the templates name their must-pass gates; no `convergence:`, no gate-aggregator);
`tests/integration/simple-yaml-build-test-convergence-test.sh` SPEC-1, SPEC-3;
`tests/integration/acceptance-gate-test.sh` S6c; `tests/unit/merge-v2-result-test.sh` SPEC-7;
`plugins/agent/deploy/tests/deploy-test.sh` SPEC-8.

### Amendment (2026-10-15, #2368 part 2) — the engine sums up the lenses; review-aggregator is retired; the PR body says what the PR is for

Supersedes §4 and the #2301 amendment.

- **The engine sums up a map group.** After the group runs it writes `artifacts/<group>-summary.md`
  (every element, its outcome and its one-line reason, read from each element's own result) and tells
  later stages whether any element failed or did not finish: `ZBUILD_RUN_FLAGGED` is `yes` when any
  element's outcome is not `pass` — whether a conclusive `fail` or any unfinished outcome (`timed_out`,
  `out_of_turns`, `interrupted`, `broken`, `missing`, `misconfigured`, `unavailable`, etc.) — `no`
  when every element passed, unset when no review group ran. An element with no current result also
  counts as not finished and sets `ZBUILD_RUN_FLAGGED=yes`.
  `review-aggregator` and its merged report (`review-report.json`) are retired: every later stage
  already sees each lens's own output.
- **What uses the word:** pr-delivery merges under `auto_unless_flagged` only on
  `ZBUILD_RUN_LOOPS_PASSED=yes` and `ZBUILD_RUN_FLAGGED=no`; pr-open still refuses to open a PR when no
  review ran at all (fail-closed, ADR-001), now judged by the word being unset.
- **When `ZBUILD_RUN_FLAGGED=yes`, runner.sh stops the run** at the map dispatch arm before dispatching
  further stages (#1753): no PR is opened and nothing merges unless every element finished and passed.
  The group is recorded failed, its stop message names every element that did not pass and its
  outcome, and its `map.group.complete` event reads `incomplete` when an element did not finish,
  `fail` when one failed, `pass` otherwise.
- **The PR body says what the PR is for:** the issue, the goal and the work items from the plan, the
  files changed since the default branch, and the test result. Review findings stay out of it.

Enforced by: `tests/unit/engine-combines-map-test.sh` M1, M2, SPEC-1 (#1753 — any non-pass outcome sets
`ZBUILD_RUN_FLAGGED=yes`), M3 (the elements that did not pass are named), M4 (the group's verdict);
`tests/unit/runner-map-parallel-stage-envelope-test.sh` SPEC-4 (#1753 — runner.sh stops the run when
`ZBUILD_RUN_FLAGGED=yes`), R3 (the group is recorded failed; the stop message names the elements; the
complete event's verdict), R4 (every element passed → the group completes); `plugins/tool/pr-open/tests/pr-open-body-test.sh`
B1–B3; `tests/unit/pr-delivery-v2-result-test.sh` SPEC-3; `tests/integration/merge-policy-auto-unless-flagged-test.sh`
SPEC-1–SPEC-6; `tests/unit/retired-impact-review-report-inputs-test.sh` RT2.

### Amendment (2026-11-09, #2508) — the PR body shows the questions design could not settle

The PR body (#2368 part 2) also shows each question design wrote and could not settle, with the assumption it went on with (`UNCLEAR:` lines, ADR-069, amended 2026-11-09), under "Questions design could not settle". The reviewer decides whether the assumption was right before the change merges. pr-open finds the design among the earlier outputs by what it contains (#2364) and reads it with the reader the run-status comment uses (ADR-064, amended 2026-11-09). With none, there is no such section.

Enforced by: `tests/unit/unclear-questions-shown-test.sh` Q4 (the PR body shows each question; pr-open finds the design), Q5 (with none, no section).

### Amendment (2026-10-15, #2368 part 3) — the template defines a lens's fail rule

When a lens fails was written into review-lens's code ("a high or critical problem the change
introduced"). A stage's group in the template now says it: `fail_on:` lists the severities of a problem
the change introduced that make the stage fail (`review_lenses: fail_on: [high, critical]` in simple.yaml
and deployed.yaml; *now `[low, medium, high, critical]`, amendment 2026-12-14*). The engine passes it to the stage as `_TPL_STAGE_FAIL_ON_<stage>`; a lens with no
list never fails. Whether a failing lens blocks anything stays the template's too (§4, #2368 part 1).

Enforced by: `tests/unit/lens-fail-rule-test.sh` F1–F3.

### Amendment (2026-10-15, #2369) — design checks its own output

A check that reads one stage's output belongs to that stage. design-gate (the scripted checks of
design.md) and spec-coverage (the model-judged check that the SPECs cover the issue) are retired as
stages, and design does both itself: after its model writes design.md it runs the scripted checks, then,
when the issue has numbered requirements, a second model call asks whether the SPECs cover them. A
design that fails is `unusable` and its result lists the findings; the engine runs design again, handed
them (amended 2026-10-18, ADR-068 §10: it went back to design's model inside the stage, for
`config.check_rounds: 2` rounds, each starting from the same prompt). A failed coverage call is design's outcome (`rate_limited`, `unavailable`,
`timed_out`, `unusable`). §5 still holds for the coverage call: its standard is the issue, which design
cannot re-author. The issue reaches the call under Previous work, like every stage's input; design reads
no other stage's output by name. `design_verify_cycle` is retired; `delivery_loop` holds design and the
build loop and names design in `stop_run_on_fail:` (ADR-068 §3).

Enforced by: `tests/unit/design-checks-own-output-test.sh` C1–C5; `tests/unit/design-checks-test.sh`;
`tests/unit/design-checks-plain-test.sh` D1–D3; `tests/unit/design-coverage-test.sh`.

### Amendment (2026-10-15, #2370) — test-author checks its own assertions

spec-correspondence (the model-judged check that each assertion tests what its SPEC says) is retired as
a stage, and test-author does it itself: after its model writes the assertions, a second model call
judges each (requirement, assertion) pair — one batch call, then one call per pair the batch left
unjudged. A pair that is `partial`, `mismatch` or `uncheckable`, or a SPEC with no tagged assertion, goes
back to test-author's model with the finding, until every assertion corresponds or test-author's rounds
(`config.check_rounds: 2` in its manifest) run out; then its one outcome is `fail` and its result lists
the findings. A failed check call is test-author's outcome; a judge with no verdict is `unusable`.
The check was advisory; it now gates: build_test_cycle's `exit_when` requires test-author to pass.
§5 allows it — the standard is the SPEC, which is design's and test-author cannot re-author. The
assertion fingerprints test-author records are unchanged; whether build changed the assertions is
checked by test (#2372).

Enforced by: `tests/unit/test-author-checks-own-output-test.sh` A1–A5;
`tests/unit/test-author-correspondence-test.sh`.

### Amendment (2026-10-26) — one claim per SPEC, one call budget, the whole test judged

#1801 and #1944 (runs 40329281392, 40329284881, 40390919951, 40393999128) failed test-author on every
run. Three causes, each fixed here:

1. **One claim per SPEC; several SPECs may cover one requirement.** Design's coverage call rejected a
   SPEC that demanded less than its requirement, so design joined several claims into one SPEC — and
   test-author's check, which judges each SPEC against one assertion, called that assertion `partial`.
   Design is now told: a requirement that asks for several things gets one SPEC per thing, each naming
   the same R-n in `covers:`, never one SPEC joining them with "and" or ";". The coverage call judges
   every SPEC that names a requirement together; together they must demand all of it.
2. **The check sees the test, not only the assertion's stanza.** The judge is shown each tagged
   assertion with its setup — every line above its stanza back to the previous assertion's stanza,
   blank lines or not — and the tagged lines marked `>> `. Comments are still stripped.
3. **The rounds share one budget of model calls.** Each round used to start the author's call loop
   with the full `router.max_iterations`, so two rounds could make twice the calls the stage's time
   limit is sized for, and round 2 was killed by it. Round 2 gets only the calls round 1 left; with
   none left there is no round 2, and the outcome is `fail` with the check's findings.

4. **test-author says which tests it wrote; build starts from them** (2026-10-26, later the same day).
   test-author's summary — what later stages read under Previous work — lists each test file with
   the requirements it covers, and says each [code] requirement's test fails on the code as it is
   now. Build's prompt says to start from those files, not to run them to find that out, and to run
   a test only after changing the code it checks. #1801 run 40390919951's builder ran 4–13 test
   files per call and made no edit in three 15-minute calls.

Enforced by: `tests/unit/design-acceptance-block-test.sh` J1; `tests/unit/design-coverage-test.sh` J1;
`tests/unit/assertion-sources-test.sh` SPEC-6; `tests/unit/test-author-correspondence-test.sh` W1;
`tests/unit/test-author-checks-own-output-test.sh` A6, A7, A9;
`tests/unit/build-prompt-loop-complete-rule-test.sh` T1.

### Amendment (2026-10-15, #2371) — build checks its own change for secrets

secret-scan is retired as a stage, and build does the scan itself (`plugins/agent/build/lib/secrets.sh`,
unchanged rules): after a pass that finished, build scans the merge-base..HEAD change for hardcoded
secrets and `.env` files. A secret goes back to build's model — where it is (file, line, rule), never the
value — for another pass, until the change is clean or build's rounds (`config.check_rounds: 3` in its
manifest) run out; then build's one outcome is `fail` and its result lists the findings. A scan that
cannot run (merge-base.sh did not load) is `broken`, never clean. build_test_cycle's `exit_when` now
requires build to pass (in place of secret-scan): a build that left a secret, broke scope, or did not finish
never converges, even when the tests pass.

Enforced by: `tests/unit/build-checks-own-output-test.sh` K1–K5; `tests/unit/build-secret-scan-test.sh`;
`tests/integration/acceptance-gate-fails-closed-test.sh` F6.

### Amendment (2026-10-15, #2372) — test checks its own run

shape-floor, acceptance-gate (plugin spec-acceptance) and assertion-integrity are retired as stages, and
test runs their checks over its own run, after the suite (*the shape floor went with #2556, below*): the shape floor
(`plugins/tool/test/lib/shape-floor-check.sh`) and the acceptance contract — negative control,
reachability, untagged and unclaimed code (`plugins/tool/test/lib/acceptance-check.sh`), unchanged — and
whether the assertion files are the ones their author wrote. test has no model to go back to: its one
outcome is `fail` when the suite or any check fails, with every failure as a numbered finding in its
result, and the build loop goes round. A check that could not run is never a pass: its own word becomes
test's outcome.

- **The assertion fingerprints are found by content, never by naming a stage.** Any earlier output whose
  result carries `data.testfiles` (path → content hash, which test-author writes) is a fingerprint. A file
  whose content no longer matches is a finding. When no earlier output carries fingerprints (test-author
  did not run, or wrote none), test warns — `test.assertions.unchecked`, and a note in its summary — and
  never fails for it. test-author keeps recording the authored bytes (`plugins/agent/test-author/lib/record.sh`)
  so a changed file can be restored before the next build.
- build_test_cycle's `exit_when` requires test-author, build, test and issue-acceptance.
- **(2026-11-26, #1722) The acceptance check's closing event (`acceptance.gate.complete`) carries `outcome=` and `reason=`
  matching the result it wrote on every exit path** (pass, fail, broken, precondition unmet, malformed
  block, load failure, nothing checked). `outcome=` is the result's outcome field; `reason=` is the
  reason string written to the result. The old `verdict=` field is replaced by `outcome=`.

Enforced by: `tests/integration/test-checks-own-run-test.sh` R1–R5;
`tests/integration/acceptance-gate-events-test.sh` DSEVNT-1–DSEVNT-6 (no `shape_floor.*` event is declared: `tests/unit/shape-tests-list-test.sh` ST4; none is emitted: `tests/unit/event-schema-emitted-coverage-test.sh`).

### Amendment (2026-10-30, #2433) — the lenses run inside the loop and send the change back

The lens group ran after `delivery_loop`, so no stage that could fix a finding ran after it, and only a
`high` or `critical` finding failed a lens. Now:

- **The lens group is a member of `delivery_loop`,** after `build_test_cycle`, in simple.yaml and
  deployed.yaml. The loop exits only when design, `build_test_cycle` and `review_lenses` all pass.
  A map group may be a loop member: the loader registers it before the loop (as a parallel group is),
  and the loop runs it with `map_group_run` (`core/pipeline/strategies/map.sh`), the same function the
  runner uses for a group in the top-level flow.
- **What sends the run back:** a finding at `medium` or above that the change introduced
  (`fail_on: [medium, high, critical]`; *superseded 2026-12-14: low included, amendment below*). The lens writes such findings to one output per topic
  (ADR-071 §1): `code` and `test` findings to `lens-<id>-code-result.json` (`code-findings`, read by
  test-author and build), `design` findings to `lens-<id>-design-result.json` (`requirement-findings`,
  read by design). Each is numbered and fails when it holds a finding, so the run's open items list them.
  *Superseded 2026-11-20 (#2569, ADR-071 and ADR-038 amendments): one output per `fix:` word —
  `lens-<id>-code-result.json` (`code-findings`, build), `lens-<id>-test-result.json` (`test-findings`,
  test-author), `lens-<id>-design-result.json` (`design-findings`, design).*
- **A set number of tries** (amended 2026-11-29). `delivery_loop` runs as many rounds as its template's
  `max_iterations` allows (1 to 10: the engine refuses a template that sets a loop above 10), with `on_max: halt`: if the lenses still fail in
  the last round, the run stops with their findings as its open items, and no PR is opened. The shipped
  templates (`simple.yaml`, `deployed.yaml`) set the default; a repository's own template may set its own.
  The default was raised on 2026-11-29: a run whose lenses first ran in its last round had no round left to
  answer them (#1608's run of 2026-11-29).
- **A lens that does not finish stops the run at once** (as #1753 made it at top level): the loop records
  the group failed and does not go round. So does a finding that **the issue itself is wrong** at a
  `fail_on` severity: the lens's outcome is `misconfigured` (the operator's to fix — no stage can fix an
  issue's text), and its reason names the problem. *(Audit C3, 2026-12-12 — ADR-077: the lens ends `fail`
  and its reason names the problem; the finding waits on intake, and the engine stops the run.)*
- **What does not send the run back:** `low` findings and findings already there before the change. The
  PR body lists them, each with its lens ("Other review findings"), replacing "review findings stay out"
  above.

Enforced by: `tests/integration/cycle-map-member-test.sh` M0 (a map group in a loop loads and folds under
the loop), M1 (R5: fail then pass converges in round 2), M2 (R6: fail twice stops after round 2, not
converged), M3 (R7, R8: a lens that did not finish stops at once), M4 (the group's verdict is recorded);
`tests/unit/template-simple-yaml-test.sh` SPEC-11, SPEC-18 and the deployed.yaml block (the shipped templates' default number of rounds); `tests/unit/core-pipeline-template-cycles-test.sh` T4 (a loop set above 10 is refused); #2433/R4, #2433/R2;
`plugins/agent/review-lens/tests/review-lens-loop-test.sh` R2, R3 (findings routed by what fixes them),
R7 (the issue being wrong → `fail`, saying so — audit C3; was `misconfigured`); `plugins/tool/pr-open/tests/pr-open-body-test.sh` B4 (R9).

### Amendment (2026-10-31) — a test file far slower than the rest fails test; a timeout of the change's own test file is the change's

On #1754's run (41138244027) a new test file took 210 s against 72 s for the slowest file the change did
not touch — the lint it ran forked two greps per line of the codebase. Nothing failed for it, and every
re-run of it by the acceptance check went past its limit and was reported as "a problem in the pipeline,
not in your change", so no stage took it as its own.

- **test fails a test file the change made far slower.** Among test's own checks: a test file this change
  added or changed (against the merge-base, uncommitted files included) that takes more than twice the
  slowest test file the change did not touch, and over a minute, is a numbered finding naming both files
  and both times (`_test_slow_files`, `plugins/tool/test/lib/own-checks.sh`). Both are measured in the
  same run, so a slow runner slows both. With no untouched file measured (a targeted re-run) there is
  nothing to compare.
- **A timed-out run of the change's own test file is the change's.** The acceptance check's finding for
  a run that went past its limit names the test file, the time the test run measured for it and the
  limit, and says to make it, or the code it runs, faster. Other errors in its runs (a worktree that
  could not be made) are still the pipeline's.
- **The loops (ADR-068, amended 2026-10-31):** `build_test_cycle` runs design first; `delivery_loop` holds
  it and then the lenses, which send the change round again, up to the loop's set number of rounds (amended 2026-11-29).

Enforced by: `tests/unit/test-slow-file-check-test.sh` T1–T6; `tests/unit/acceptance-feedback-plain-test.sh`
F5–F7.

### Amendment (2026-11-01, #2450) — the check sees each test file whole; a fix-up is one call per file

On #1805 (run 41365460329), test-author's check called most tests `partial`, and both fix-up calls ran out of their 15 minutes. Two things are fixed here:

1. **The check sees each test file whole.** It still gets each tagged assertion with its own setup. It is now also shown each test file whole, comments stripped, with the lines tagged for each SPEC marked, under THE TEST FILES (`acceptance_testfile_source`). Setup that lives elsewhere in the file reaches it, such as a helper function or a block shared by several cases. Before, several findings were about code it was never shown ("no runner invocation is visible … unless the runner was called somewhere not shown").
2. **A fix-up is one call per test file.** A round after the first makes one author call for each test file that has findings, given only that file's findings and told to fix only that file (`_ta_fixup_calls_v`). A finding that names no SPEC of the contract goes to every call. One call holding every finding for all four files re-read everything, planned every fix, and was cut off before it had edited much.

The rounds (`config.check_rounds`) are unchanged. A call that does not finish still ends the try with its reason, and what was written is committed for the next try (ADR-054 §6a).

Enforced by: `tests/unit/test-author-correspondence-test.sh` F1. (The per-file fix-up calls, and their test `test-author-fixup-per-file-test.sh`, went with the rounds in #2460, below.)

### Amendment (2026-11-02, #2460) — the engine owns every retry; a check reads whole multi-line checks

On #1805 (run 41546214211) test-author re-asked its own model inside one try for two rounds, then reported
`fail` with findings still open; the engine never reruns `fail`, so build ran on tests the stage already
knew were wrong. Three of those four findings were false: the check counted an assertion as tagged only when
`assert…` and its tag shared a line, and test-author writes `assert_contains \` with the label on the next line.

- **No stage re-asks its own model.** test-author makes one authoring call per try; when its own check (does
  each assertion test its SPEC; does each [code] test fail on the code from before the change) leaves
  findings, it ends `unusable`, the findings in its result, and the engine runs it again (its template's
  `retry: 2`), the next try shown them under Previous work — as design is (ADR-068 §10). build's secret
  scan does the same. `config.check_rounds` is gone from both manifests, and with it the per-file fix-up
  calls (#2450 §2).
- **build that says done and did nothing is run again.** A build that said done, changed no file, and left an
  acceptance test red ends `unusable` with that as its finding (was `fail`).
- **A check is the whole command.** The checker's stanza view, the whole-file view and the label readout
  (`scripts/lib/acceptance-coverage.sh`) read a check that carries on with `\` as one, tagged when its label
  is on any of its lines, every line of it marked `>>`.

Enforced by: `tests/unit/test-author-checks-own-output-test.sh` A1, A2, A4, A6; `tests/unit/build-checks-own-output-test.sh`
K1, K2, K4; `tests/unit/build-false-completion-guard-test.sh` SPEC-7; `tests/unit/own-check-retry-test.sh` R1–R3;
`tests/unit/multiline-assertion-tag-test.sh` M1–M4.

## Amendment 2026-11-16 (#2556) — the shape floor is gone; a run-shaping change always runs the shape tests

On #1764 run 43772987273 the shape floor listed 7 files as needing an edit that needed none. It looked for the run's test results in the test stage's input list, written before the suite ran, so on test's first run it had no evidence (the #1874 path) and listed every unedited floor file; two of the seven matched only because the check's own test data looks like an order assertion (`_TPL_STAGES[N]`). The suite already says whether a shape test still holds: it fails when the change broke it. The one thing the suite cannot do alone is run the shape tests when a rerun picks only some files.

- **The shape floor's demand to edit a file is removed**, with its check (`plugins/tool/test/lib/shape-floor-check.sh`), its library (`scripts/lib/shape-floor.sh`), its outputs and its `shape_floor.*` events. This supersedes the #1874 amendment and every statement in this or another ADR that a shape change owes edited floor files (ADR-001, ADR-013, ADR-036, ADR-037, ADR-058 mention it as it was).
- **Two lists, explicit:** `config/shape-change-paths.txt` names the run-shaping files; `config/shape-tests.txt` names the shape tests — the tests that pin the run's stage order and event sequence. When a change touches a file on the first, the test stage always runs every test on the second, a targeted rerun included (`_test_compute_target_files`). Their result is the answer, reported like any test. A part of a run-shaping file (one marked `# Part of: <file>`) is run-shaping too, and is on the first list (#2743).
- **A golden no test read is gone:** `tests/golden/full-pipeline/event-sequence.golden`.

Enforced by: - Amendment 2026-11-16 (#2556: the shape floor is gone; the shape tests always run) → `tests/unit/shape-tests-list-test.sh` ST1 (a run-shaping change puts every shape test in the targeted set), ST2 (another change adds none), ST3 (every listed file exists), ST4 (the shape floor's check, library, outputs and events are gone), ST5 (the golden no test read is gone), ST6 (every part of a run-shaping file is on the list; #2743)

## Amendment 2026-11-22 (#2584) — §3: what the lens job texts ask

On #1764 run 44910536811 sre's job text excused "a step that already fails loudly, with a message saying why", and so a skip that said why only on stderr went unreported. No job asked about paginated reads, calls with no timeout, who writes outside data, tests that reach real services, or whether an Enforced-by entry names the right test.

- **red-team** (`plugins/agent/review-lens/lenses/red-team.md`) looks for a read that gets only part of the data — one page of a paginated list, a size limit, a stream cut short — and acts as if it had it all, and for data trusted without checking who wrote it.
- **sre** (`lenses/sre.md`) looks for a call to something outside the program with no timeout, and for anything taken — a claim, a lock, a label, a file — that a crash or an interrupt leaves behind.
- **correctness** (`lenses/correctness.md`) looks for a test that reaches a real service instead of a stand-in, and an Enforced by entry that names a test which does not check what it says. *(Amended 2026-11-26, #2630: these are the tests lens's now, `lenses/tests.md`; correctness judges logic only.)*
- **"Fails loudly" means an event or a status line**, not only a message on stderr. A deliberate fail-open must be visible the same way. A step that fails loudly in that sense is not a finding; one that only prints a message is.
- Every lens's prompt also carries the one rule on outside assumptions (ADR-038, amended 2026-11-22).

Enforced by: `plugins/agent/review-lens/tests/review-lens-asks-test.sh` S6 (each job text asks what it must; sre no longer excuses a message alone).

## Amendment 2026-11-25 (#2611) — a lens group follows the template; ZBUILD_RUN_FLAGGED is retired

On #2533 run 45644128060 one lens of six did not finish and the run ended in round 1 of 2: the three lenses that had found problems never sent them back. Supersedes the #2433 bullet "A lens that does not finish stops the run at once" and the #2368 part-2 bullets on `ZBUILD_RUN_FLAGGED`.

- **A lens that does not finish only does not pass.** *(Audit C2, 2026-12-12: it broke, so the group is recorded `error`/`failed` and the round is not done — ADR-077.)* The loop goes round, and every finding from the lenses that did finish reaches the next round. A lens whose result halts the run (`rate_limited`, `unavailable`, `misconfigured` — the issue itself wrong — or `broken`) still stops it at once, in its own words (ADR-054 §6). Out of rounds, the loop's `on_max` decides. This is ADR-068 §3: a member the template does not name in `stop_run_on_fail:` never ends the run.
- **The engine names each element that did not pass** (`_ZB_MAP_NOT_PASSED`), and each whose result halts the run (`_ZB_MAP_HALTED`), for the stop line and the group's verdict. *(Amended 2026-12-12, audit C2: `_ZB_MAP_NOT_PASSED` is retired — an element's own pass or fail is not read. The stop line and the group's failure name the elements that did not finish, `_ZB_MAP_UNFINISHED`; the group's word is `incomplete` or `pass`. `tests/unit/engine-combines-map-test.sh` [#1753/M3], [#1753/M4].)* `ZBUILD_RUN_FLAGGED` is retired: nothing sets or reads it.
- **A top-level map group that does not pass ends the run as a failed leaf does** (ADR-054 §4); `blocking: false` opts it out (ADR-013). *(Amended 2026-12-12, audit C2: a map group failed when one of its elements broke — did not finish; its elements' pass or fail is not read. What they found is records: inside a loop they keep it going, and they hold `requires: all` and the run's end. A group whose elements all finished is complete. `tests/unit/runner-map-parallel-stage-envelope-test.sh` [#1753/SPEC-4], [#1753/R3], [C2]; `tests/integration/cycle-map-member-test.sh` [C2] M2, M3.)*
- **What a PR waits for is the template's:** `pr` requires every stage and loop before it (`requires: all`, ADR-068 §3, amended 2026-11-25) — the lenses among them, as any other. pr-open opens a PR, and merge merges, only when the engine says no stage `pr` requires failed (`ZBUILD_STAGE_REQUIRES_MET=yes`; audit C2: it broke, or something open waits on it — and for `all`, nothing open in the run): fail-closed as before (ADR-001), with no lens-only word.

Enforced by: `tests/integration/cycle-map-member-test.sh` M3 (an unfinished lens goes round), M5 (a halting lens stops it, in its words), M6 (on_max decides); `tests/unit/engine-combines-map-test.sh` M2 (the flag is never set), M5 (the halting elements), SPEC-1 (every non-pass outcome is named); `tests/unit/runner-map-parallel-stage-envelope-test.sh` #1753/SPEC-4, #2611/R5 (a top-level group that broke ends the run — audit C2: one whose elements did not finish; `blocking: false`); `plugins/tool/pr-open/tests/pr-open-test.sh` 2c; `tests/integration/merge-policy-auto-unless-flagged-test.sh` SPEC-4; `tests/integration/merge-policy-auto-test.sh` SPEC-5.

## Amendment 2026-11-26 (#2615) — §3: behaviour no requirement covers is design's

On #1722 run 45739271221 three lenses found an arm the issue requires that the change missed, and marked it `fix: code`. Build added the code; no requirement and no test covered it, so the next round's lenses found it untested, and the run ran out of rounds.

- **The FIX words, said plainly in every lens's prompt:** behaviour the issue asks for that the change does not do, and that no requirement covers, is `design` — a requirement, and then its test, come before the code (ADR-068: design → test-author → build in the same round). `code` is for code that is wrong where a requirement and its test already cover the behaviour, or for how the code is written.

Enforced by: `plugins/agent/review-lens/tests/review-lens-asks-test.sh` S10 (the prompt says both).

## Amendment 2026-11-26 (#2630) — §3: a tests lens; the correctness lens keeps logic; a suspicion goes round once

On #1722 run 45872552515 the correctness lens judged logic and tests at once and did not see a test that faked the project's own code; its one suspicion, which a five-second test run would have settled, went to a person.

- **The correctness lens judges logic only** (`plugins/agent/review-lens/lenses/correctness.md`). **A tests lens judges the change's tests** (`lenses/tests.md`): a test that fakes the project's own code rather than an outside service at the project's own wrapper around it; one that reaches a real service instead of a stand-in; one that waits on a clock; one that does not prove the path it claims; one that would not fail on the code from before the change, or would fail there for another reason; an example input no caller passes; an Enforced by entry naming a test that does not check what it says. Both shipped templates run it in their lens group, as the test strategist; correctness runs as the developer; every lens runs at once (`max_parallel` is the number of lenses: seven here, eight with the rules lens, ADR-038 amended 2026-11-29).
- **A suspicion sends the change round once a run.** The first time a lens raises a suspicion, it is a blocking finding for the stage its `fix:` names (each of build, test-author and design can run commands): run what would confirm it, and answer done (it holds, and is fixed) or wrong (with what was run and what it showed). The lens does not pass. A suspicion is the line it is about — its file and quote, not its words: two different suspicions about one line are one, sent once. The lens keeps which it sent in its own result (`sent_suspicions`) — every result it writes, a round that ends early included — each run of it adding to the last; one written before the run started (`ZBUILD_RUN_START_MARKER`) does not count. Sent already in the run — a round with none between included, or reworded — it blocks nothing, and a person sees it in the reports (`plugins/agent/review-lens/lib/suspicions.sh`). With no run-start marker every round counts it new: the loop's rounds bound it.

Enforced by: `tests/unit/tests-lens-and-rules-test.sh` L1–L3; `plugins/agent/review-lens/tests/review-lens-asks-test.sh` S4 (the first time: the lens fails, the stage is asked to run it), S11 (sent once: a round with none, then the same — it blocks nothing), S12 (a new one blocks), S13 (reworded, same line: sent), (S14, S15 retired by #2679: no run-start marker; a suspicion's record says when it was raised), S16 (a round that ends early keeps the list), S17 (another suspicion about the same line: sent), S6

## Amendment 2026-11-27 (#2639) — §3: the tests lens reports a mock reply that holds what our own code writes

The tests lens (`lenses/tests.md`) also looks for **a mock of an outside service (the network, GitHub, a model, any external program) whose reply, written by hand, holds something the project's own code writes there**: the test should let that code write it, into a fake that keeps what was written (ADR-012, amended 2026-11-27). It is medium, like a test that replaces the project's own code. A mock or a fake of the project's own wrapper around an outside service stays no finding otherwise. The charter defines both words: a *mock* answers with replies written by hand; a *fake* is a working stand-in that keeps what is written to it. On #2534 every race test mocked GitHub's reply with the other run's claim note, and no lens said so: the charter's "not a finding" line for a stand-in of our own wrapper covered it.

Enforced by: `tests/unit/tests-lens-and-rules-test.sh` [#2639/SPEC-4] (the charter looks for the mock, defines both words, and keeps our own wrapper's stand-in no finding except that mock); `plugins/agent/review-lens/tests/review-lens-asks-test.sh` S6.

## Amendment 2026-12-04 (#2694) — §3: a fix judged by the outcome it guards

The repository's rules say to fix for the outcome, not the instance (ADR-067 §8, amended 2026-12-04). The rules lens judges it as it judges every rule; two lenses judge it besides:

- **The correctness lens** (`lenses/correctness.md`) reports a fix that closes the case it was made for but leaves the outcome open, naming an input of the same kind, within the issue's scope, it still gets wrong.
- **The scope lens** (`lenses/scope.md`) does not report a fix for its breadth alone: a fix that covers every case of a finding or bug, rather than one, is judged by the issue's scope as any other edit is, so its job (an edit beyond what was asked, a behaviour the issue did not ask to change) stays whole.

Enforced by: `tests/unit/tests-lens-and-rules-test.sh` O2 (the correctness charter names the finding and the input), O3 (the scope charter's no-finding line).

## Amendment 2026-12-09 (#2679) — §3: a lens finding names the kinds that must change

A lens's finding or suspicion is a record whose `fix:` names the one kind that must change (ADR-038, amended 2026-12-09; `fix:` in place of `kinds:`, ADR-077 audit A2, 2026-12-11): `change` for the code (build), `test` for its tests (test-author), `design-part` for the design, `issue-text` for the issue itself. It reaches only the stages that create those kinds. A finding about a test file names the test whatever it said (#2599).

How a suspicion is sent once a run changes with it: the lens no longer keeps `sent_suspicions` in its result, reads no run-start marker, and has no `suspicions.sh`. A suspicion is a record; it fails the lens only in the round its record was raised (its first history entry's run and try), and raised again it is the same record (one claim, one record), unless it was overturned: then it is a new one (ADR-077, audit A2).

Enforced by: `tests/unit/topic-vocabulary-test.sh` V4 (each reaches only the stage that fixes it); `plugins/agent/review-lens/tests/review-lens-records-test.sh` LR10 (overturned, raised again: a new record, shown to the check again); `tests/unit/lens-check-test.sh` K17 (change to build, test to test-author); `plugins/agent/review-lens/tests/review-lens-records-test.sh` LR3 (the kinds kept on the record), LR4 (a suspicion fails the round it is raised, not after); `tests/unit/map-findings-reach-stages-test.sh` M1, M3, M5; `plugins/agent/review-lens/tests/review-lens-asks-test.sh` S4.

## Amendment 2026-12-12 (audit C1, ADR-077) — no exit_when

Superseded: every statement that a loop's `exit_when` names its must-pass members or that a stage may or may not appear in one (§2, §5, and the amendments that list build_test_cycle's `exit_when`). A loop ends when nothing open waits on a stage in it, read from the records: a gate or a lens that finds something wrong raises a finding, routed to the stage that can fix it. See ADR-077, amendment 2026-12-12 (PR C1).

## Amendment 2026-12-13 (ADR-078: stage files)

Marker and member resolution is by the stage's own file (`runs:`), never by `provides.role`; the lenses are eight stages, `lens-<lens>`, each running review-lens. Enforced by `tests/unit/stage-files-test.sh` SF2, SF3; `tests/integration/map-review-lenses-dispatch-test.sh` SPEC-3.

## Amendment 2026-12-14 (audit D, ADR-077) — a low finding fails the lens; a note is its status

What sends the run back is now any finding the change introduced, low included: the shipped templates set `fail_on: [low, medium, high, critical]` (decided with the user 2026-12-14). A finding the change did not introduce is still a note, and the note is the lens's status `holds` on the record it is about, in its words (ADR-077, amendment 2026-12-14). Enforced by `tests/unit/lens-fail-rule-test.sh` F1, F3 and `plugins/agent/review-lens/tests/review-lens-loop-test.sh` R2.
