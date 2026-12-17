# ADR-047 — Stage-agnostic pipeline mechanics (the mechanics name no stage)

**Status:** Accepted (2026-07-08); amended 2026-12-17 (#2754: a stage is a plugin that says provides.output); amended 2026-12-13 (ADR-078: stage files; roles gone; a map lists stages).; amended 2026-12-13 (#2737, ADR-078 §6: `type: parallel` is gone; stages that run at once are a map); amended 2026-12-12 (audit C1, ADR-077: loops end by the records).
**Amends:**
- ADR-013 (canonical-stage list — demoted from an engine-owned closed enumeration to a manifest-derived registry/lint artifact; membership + order are re-expressed as fail-closed, manifest-derived load-time preflights)
- ADR-019 (fail-closed — re-expressed generically: an unresolved leaf or an unsatisfied upstream-input **errors at load**, for any repo's stages)
- ADR-040 (§7 marker-discovery — extended from must-pass-set discovery to verdict-channel + capability metadata; the same "discovered, not hardcoded" principle)
- ADR-042 (stage portability — completes the thesis: resolution is already role-then-id/stage-agnostic; the remaining mechanics — verdict-read, cycle capability decisions, membership/order validation, post-stage hooks — become stage-agnostic too)
**Amended:** 2026-08-12 (#1768, ADR-055 §1) — §5's upstream-input satisfaction preflight changes basis. It was expressed over `inputs[].source: stage:X`, requiring `X` to appear earlier in the resolved flow. Consumers no longer name a producer, so the check becomes **name resolution**: every declared input name must resolve to exactly one producer in the flow (ADR-055 §5), which must be ordered earlier **or** reachable by a declared `route_back` edge (ADR-055 §1.3). It stays fail-closed and gets strictly stronger — the old form ran only for `required: true` inputs, leaving 33 of 50 unchecked. This also **extends this ADR's thesis one layer out**: the mechanics already named no stage; now plugins name no stage either.
**Related:** ADR-032 (per-repo prompt overrides — mechanism preserved), ADR-020 (inter-stage data contract), ADR-039 (parallel groups; superseded by ADR-078 §6), ADR-055 §1 (extends this thesis to plugin manifests), EPIC #966, EPIC #1277.

## Context

Marker-driven discovery (ADR-040 §7) and uniform role-then-id resolution (ADR-042)
established that the pipeline **mechanics** — the generic engine that runs
leaf/sequence/cycle, dispatches stages, and converges — can be **stage-agnostic**:
they read *declared data*, not stage *names*. But the principle was applied only to
the gate-aggregator's must-pass set and to plugin resolution. The rest of the
mechanics still embedded specific stage identities:

- **A closed stage vocabulary** — `_ZBUILD_CANONICAL_STAGES` (`core/pipeline/template.sh`)
  is an engine-owned list used to (a) reject any unknown stage id and (b) enforce a
  canonical stage *order*. `_LC_STAGE_IDS_TO_CHECK` (`scripts/lib/lint-contract.sh`)
  is a hand-curated subset.
- **Per-name verdict special-cases** — `verdict.sh` reaches into each stage's artifact
  and infers its verdict, branching on the names `design`, `build`, `security-lens`.
- **Per-name cycle capability decisions** — `cycle-orchestrator.sh` branches on `test`,
  `build`, `test_assessment` to pick a failure-count source / empty-diff policy /
  feedback-digest format.
- **Per-name runner behavior** — `runner.sh` splices a scope override only for `intake`,
  and carries a hardcoded fallback stage list.
- **Prompt-side leak** — a stage's shipped base prompt named the repo (`"...for zBuild"`),
  and a per-repo overlay enumerated zBuild's closed stage set.

The consequence: adding or retiring a stage required *engine* edits and per-stage ADR
amendments. That is a symptom, not a necessity.

## Decision

The mechanics own a small **closed set of composition operators** and know **nothing**
about any stage. Stages are pure **data + plugins**. Everything a mechanic needs to make
a flow decision is **declared** in a manifest (or the template) and **discovered** at
runtime — never hardcoded as a stage name in `core/pipeline/`.

### 1. The closed operator set (the only thing the mechanics enumerate)

The mechanics enumerate exactly three composition operators, and nothing else:

- **`leaf`** — a single dispatched stage.
- **`sequence`** — implicit `flow:` order.
- **`cycle`** — a `type: cycle` group with convergence (ADR-021/045).

Flow *decisions* these operators make — `exit_when` convergence and `route_back` —
read **declared data only**. No operator, and no decision it makes,
references a stage id.

### 2. The 3-bucket boundary

Every unit of the pipeline is exactly one of:

- **Core mechanics** — the operator set + the flow decisions above. Zero stage names.
- **Utilities** — shared services stages depend on (redaction, state I/O, event bus,
  verdict normalization, router, scope). No ordering role.
- **Stages** — work units (data + plugin) that emit verdicts/artifacts. A stage's verdict
  *consumed by* a mechanic (e.g. a cycle's `exit_when` reading a stage's verdict) is the
  **correct seam**, not a violation. `design-gate`, `gate-aggregator`, `shape-floor`,
  `secret-scan`, `acceptance-gate`, `review-aggregator`, and the lenses are all **stages**.

"Drives order" is **not** a bucket: a stage does work and emits a verdict; a *mechanic*
reads that verdict to drive flow. The two are distinct roles at a clean seam.

### 3. Verdict is a canonical PUSH channel (not per-name PULL)

A stage **reports** its normalized verdict to one **canonical verdict channel** on exit.
The verdict utility (`verdict.sh`) is a generic normalizer: it reads the channel and
overlays only the rules a stage cannot self-report — **rc≠0 → fail (always wins)** and
**channel missing/malformed → warn**. No per-name branches; no "where to read this
stage's verdict" metadata, because the channel is always the same place.

A stage's **work-product artifact ≠ its verdict-channel**. A stage whose primary output
is non-JSON (e.g. `design.md`) writes a small separate verdict JSON — this is the
**normal** contract, not a special-case sidecar.

> **Amended 2026-10-03 (#1844; ADR-054 §5 wins).** For a **result-contract v2** stage the
> verdict channel IS its primary output: the v2 result JSON (`result_contract`, `verdict`,
> `disposition`, `reason`) is declared `primary: true`, and the work product (`design.md`,
> `pr-url.txt`) is an ordinary output. The non-JSON-primary + `<stage>-verdict.json` sidecar
> above is the channel for **v1 stages only**: the engine reads a non-JSON primary as v1 and
> takes only `.verdict` from the sidecar, so a v2 stage reporting that way had its
> `disposition` and `reason` silently ignored (design, pr-open and pr-delivery did, until
> #1844). `validate_manifest` refuses a v2 manifest whose primary is not JSON
> (`tests/unit/v2-primary-is-result-test.sh`).

### 4. Capability flags (declared, not name-inferred)

Where a mechanic needs a stage-specific capability, the stage **declares** it and the
mechanic reads the flag:

- `provides_detailed_failure_count` — the cycle prefers a structured failure count over a
  generic fail.
- `produces_commits` + `empty_diff_legitimate` — the cycle's no-committed-changes policy.
  *Amendment (#1803):* `empty_diff_legitimate` also exempts the stage's **non-primary**
  outputs from the artifact scanner's non-empty check (build's zero-byte `diff.patch`).
  It never exempts a `primary: true` output, so a stage cannot use the flag to pass an
  empty verdict artifact.
- `feedback_fields` — how a stage's feedback is formatted into the cycle digest.

### 5. Membership + order are fail-closed, manifest-derived preflights

The engine-owned `_ZBUILD_CANONICAL_STAGES` is **demoted** to a manifest-derived
registry/lint artifact. Its two enforcement roles are re-expressed as **fail-closed**
load-time preflights, derived from installed manifests:

- **Resolvability** — every leaf in a template `flow:` must resolve to a plugin
  (`resolve_stage_plugin`, role-then-id, ADR-042). An unresolved leaf **errors at load**
  (non-zero rc, actionable message naming the id). Replaces "reject unknown id".
- **Upstream-input satisfaction** — ~~for every manifest declaring `inputs[].source: stage:X`,
  `X` must appear **earlier in the resolved flow order** (ADR-020 data-dependency DAG).~~
  **Amended 2026-08-12 (#1768):** for every declared input, its **name** must resolve to exactly
  one producer in the resolved flow (ADR-055 §5), and that producer must be ordered earlier **or**
  reachable by a declared `route_back` edge (ADR-055 §1.3). An unresolvable, ambiguous or late
  dependency **errors at load**. Replaces canonical-order. Strictly stronger than the struck-out
  form, which ran only for `required: true` inputs and so left 33 of 50 unchecked.

These **error**, not warn: the checks they replace are hard load gates, so the
replacements must be at least as strict, or the change that removes the fence silently
downgrades a load-time guarantee to a runtime surprise. The only silent case is a stage
that declares **no** inputs (nothing to check).

**Residual (accepted).** The old order-check flagged *two independent stages swapped*; the
data-dependency check does not (no declared dependency = no constraint). This is never a
correctness failure — a swap that violates no declared data dependency is, by definition,
order-independent.

### 6. Prompts are target-agnostic; the generic principle stays

A stage's always-present base prompt is stage-specific and ships in its plugin, and it
must be **target-agnostic** — it names no repo. The generic enumerated-set /
absence-by-omission scope-discovery wisdom is valuable and stays (it names no stage). The
per-repo prompt-override **mechanism** (ADR-032/033) is preserved — it is how any target
repo declares genuine domain-specific enumerations (ADR-032); a repo whose stage set is
open simply carries no roster enumeration in its overlay.

## Consequences

- Adding or retiring a stage is a **template + plugin change with zero edits under
  `core/pipeline/`**. #979 (retire the old lattice) collapses from per-stage engine
  surgery to **data deletion**.
- A **fictitious-stage harness** — add a plugin with a fictitious id + a fixture template,
  assert the mechanic dispatches/validates/converges/reads-its-verdict with
  `git diff --exit-code` over the mechanic file showing **zero changes** — is a permanent,
  un-gameable CI guard that no stage name re-enters the mechanics.
- The engine is **repo-agnostic by construction**, not by convention: nothing under
  `core/pipeline/` names a zBuild stage, and no shipped prompt names zBuild.
- This **completes** ADR-039/040/042 rather than reversing them; the only genuine reversal
  is ADR-013's "closed, engine-owned enumeration", superseded here by the manifest-derived
  registry + fail-closed preflights.

## Implementation Notes (EPIC #1277)

Landed across child issues, each proving the invariant with the fictitious-stage harness +
golden-parity + characterization gates (a "remove/rename a stage" change cannot be
dogfooded through the pipeline itself — the running pipeline is the artifact being
modified — so confidence is substituted by these deterministic gates):

> **Generalised 2026-08-12 (ADR-057 §2, gate 2).** The parenthetical above is one of three
> criteria that had grown up in separate documents — here, in ADR-036's self-hosting note, and
> in #1819's sequencing section — with no single place stating when work is dogfooded, hand-built,
> or blocked on a decision. ADR-057 consolidates them and adds a fourth (blast radius on merge)
> that none of the three named. The rule stated here is unchanged; it is now gate 2's third clause.
>
> **Retired 2026-10-09 (#2351, ADR-057 §2).** Gate 2 is retired, and with it this rule: a change that
> removes or renames a stage is `Dogfood`. The run still executes the installed engine from
> `main` (ADR-057 §1); CI and the human merge gate judge the change. *(Amended 2026-11-29, #2652: zBuild's own PRs are merged by GitHub once the required checks pass, auto-merge asked for by the delivery job — ADR-057.)*

- **A** (#1278) — this ADR + amendments + agnostic base-prompt scrub.
- **E** (#1279) — lint-contract scope derived from manifest contract-participation (§5 rule).
- **B** (#1280) — verdict push channel (§3).
- **C** (#1281) — cycle capability flags (§4).
- **D** (#1282) — retire `_ZBUILD_CANONICAL_STAGES`; fail-closed preflights (§5); strips the
  per-repo overlay's roster enumeration as the prompt-side tombstone of the retired set.
- **F** (#1283) — generic post-stage hook + derived fallback.
- **G** (#1284, optional) — multi-condition `exit_when`.
- **H** (#1285, optional) — generalize `fanout` → data-driven `map`.

## References

- [ADR-013](ADR-013-canonical-stage-list.md) — canonical-stage list. **Amended (demoted).**
- [ADR-019](ADR-019-review-fail-closed-on-test-failure.md) — fail-closed. **Amended (generalized).**
- [ADR-020](ADR-020-inter-stage-data-contract.md) — inter-stage data contract (the real
  invariant canonical-order proxied).
- [ADR-032](ADR-032-per-repo-prompt-overrides.md) — per-repo prompt-override mechanism.
  **Preserved.**
- [ADR-040](ADR-040-composable-gate-lens-taxonomy.md) — marker-driven discovery.
  **Amended (extended).**
- [ADR-042](ADR-042-stage-portability.md) — role-then-id resolution. **Completed.**

### Amendment (2026-10-04, #2271)

The preflight no longer considers stages "reachable by `route_back`". The engine keeps nothing but stage outputs and names no stage (ADR-068 §8, amended 2026-10-11). Test: `tests/unit/engine-keeps-only-stage-outputs-test.sh`.

### Amendment (2026-10-12) — the contract lint's scope is every stage

§5's manifest-derived scope for `scripts/lib/lint-contract.sh` was read from the declared-input graph
(a manifest that declared an input, or whose output some input named). Declared inputs are retired
(ADR-055, amended 2026-10-12), so the scope is now every stage: a manifest that writes a stage result
(`provides.result_contract`). Backend services — orchestrators, caches, memory, personas, output
destinations — write none and stay out, still with no stage named.

Enforced by: `tests/unit/lint-contract-scope-derivation-test.sh`; `tests/unit/lint-contract-test.sh`
TC-5 (a manifest with no `result_contract` is not linted).

## Amendment (2026-10-29): a map group says whether every member finished

A map group occupies one cardinal in the run, and each member runs as `<cardinal>.<n>`, so its
own events name its own place (ADR-064 §4). The group's summary starts with whether every member
finished — a pass or a fail is a finish; a member that timed out, broke or left no result did
not: `all N <dimension> finished`, or `K of N <dimension> did not finish: <element> (<outcome>), …`.
The runner logs that line and the group's row says `incomplete`. On #1801 and #1944 five of six
lenses did not finish and nothing said so. Enforced by
`tests/integration/map-members-reported-test.sh`.

## Amendment 2026-12-12 (audit C1, ADR-077) — a loop ends by its records

Superseded: `exit_when` convergence as a flow decision (§1) and as a mechanic consuming a stage's verdict (§2), and the multi-condition `exit_when` of the implementation notes (G, #1284). A loop ends when nothing open waits on a stage in it, read from the records. See ADR-077, amendment 2026-12-12 (PR C1).

## Amendment 2026-12-13 (ADR-078: stage files)

A map lists stage names (`elements: [lens-security, …]`) and runs each as itself; it maps no value (`over:`, `as:` refused) and an element carries no settings of its own (`persona:` refused). What the template sets on a map (`fail_on`, `router`, `io`, `timeout_s`) is set on each stage it lists. A member's row on the status comment names its stage. Enforced by `tests/unit/stage-files-test.sh` SF9, SF10; `tests/integration/map-members-reported-test.sh` MR1; `tests/integration/call-limits-agree-test.sh` CL4.

## Amendment 2026-12-17 (#2754) — a stage is a plugin that says provides.output

§5's lint scope is derived from `provides.output` (ADR-054 §5, amended 2026-12-17), which replaces `provides.result_contract`: a manifest that writes a stage's one output file says `output: 1`. The scope is otherwise as §5 says.

Enforced by: `tests/unit/lint-contract-test.sh` TC-5 (a plugin that writes no stage output is not linted); `tests/unit/lint-contract-scope-derivation-test.sh`
