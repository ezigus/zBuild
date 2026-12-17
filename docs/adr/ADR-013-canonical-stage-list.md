# ADR-013: Canonical Stage List

**Status:** Accepted; amended 2026-12-14 (ADR-068 §1: a round starts at the top, each member weighed); amended 2026-12-13 (ADR-078: templates name stages; roles gone); amended 2026-12-13 (#2737, ADR-078 §6: `type: parallel` is gone; what this ADR says of a parallel group is history, and a map runs stages at once); amended 2026-12-12 (audit C1, ADR-077: loops and the run end by the records; exit_when, until and abort_when are refused).
**Date:** 2026-05-27
**Amended:** 2026-07-03 (#1218, ADR-046) — `design-gate` added to the canonical stage list
between `design` and `impact` (a T0 `kind: tool`, `convergence: gate` PRE-build structural
verifier; see ADR-046).
**Amended:** 2026-07-08 (#1277, ADR-047) — the canonical list is **demoted** from an
engine-owned closed enumeration to a manifest-derived registry/lint artifact. Its membership
and order enforcement roles are re-expressed as fail-closed, manifest-derived load-time
preflights (resolvability + upstream-input satisfaction). The mechanics no longer enumerate a
closed stage vocabulary; see ADR-047.

## Context

The pipeline stage sequence `intake → plan → design → build → test → test_assessment → review →
compound_quality → pr → deploy → validate → monitor` is referenced throughout
the codebase and in ARCHITECTURE.md §3, but no ADR has formally defined it.
The informal list has two problems:

1. Plugin developers have no authoritative source for stage ids, kinds, tiers,
   required hooks, or expected artifacts — they reverse-engineer them from
   `legacy-DoNotUse/scripts/lib/pipeline-stages-*.sh`.
2. The template runner has no canonical vocabulary to validate stage ids against
   at template-load time, so a typo in a template silently produces a no-op
   instead of an error.

This ADR closes both gaps.  It is intentionally scoped to Phase 0.5: it defines
the taxonomy so the Wave B plugins (plan, build, test, review, pr) can write
conformant manifests before implementation begins.  Unimplemented stages are
skipped by omission from the active template; their presence in this ADR does
not require them to be implemented.
**Amended:** 2026-07-09 (#757) — `deploy` and `validate` are implemented as
`kind: agent` stage plugins, deviating from the `kind: tool` taxonomy entry.
See the amendment at the end of this document.

## Decision

### Stage sequence

The canonical pipeline sequence is **exactly 15 stages in this order**:

```
intake → plan → design → build → test → test_assessment →
cq-preflight → cq-audit-plan → cq-cycle → cq-backtrack →
review → pr → deploy → validate → monitor
```

The runner validates every stage id in a template against this list at
template-load time.  Unknown ids are rejected with a structured error.
Templates may omit stages (subtractive composition); they may **not** add
stages not in this list without a new ADR-013 revision.

The sequence is strictly sequential by default.  Intra-stage parallelism
(multiple plugins serving one stage via fanout strategy per ADR-009) is
governed by the template, not by this ADR.

### Stage taxonomy

Each stage is defined by:

| Field | Meaning |
|---|---|
| `id` | Stable snake_case identifier.  Referenced in templates and manifests. |
| `kind` | Plugin kind required for this stage (`agent`, `tool`, `orchestrator`, `daemon`). |
| `tier` | Default model-routing tier (ADR-003).  T0 = no LLM; T1–T4 = ascending capability/cost. |
| `lifecycle_hooks` | Hooks the engine invokes on the stage's plugin.  Per ADR-001, the only kind-required entry point is `run` (agent/tool/orchestrator) or `tick` (daemon); `init`, `finalize`, and `cleanup` are optional but listed here when the stage's plugin is expected to implement them. |
| `expected_artifact` | Filename the stage MUST produce under `ZBUILD_ARTIFACT_DIR` (`state/artifacts/`).  `intake` is the single exception: it writes `state/scope-manifest.md` directly (outside `artifacts/`) because every downstream redaction call reads it from that stable path. |
| `blocking` | Whether stage failure halts the pipeline (`true`) or degrades gracefully (`false`). |

### Canonical stage definitions

| id | kind | tier | lifecycle_hooks | expected_artifact | blocking |
|---|---|---|---|---|---|
| intake | agent | T1 | init, run, finalize | scope-manifest.md† | true |
| plan | agent | T2 | init, run, finalize | plan.json | true |
| design | agent | T3 | init, run, finalize | design.md | true |
| build | agent | T2 | init, run, finalize | build-summary.json | true |
| test | tool | T0 | init, run, finalize | test-results.json | true |
| test_assessment | agent | T2 | init, run, finalize, cleanup | test-assessment.json | true†† |
| acceptance-gate | agent | T1 | init, run, finalize | acceptance-gate-result.json | true |
| cq-preflight | agent | T1 | init, run, finalize | cq-preflight-result.json | true |
| cq-audit-plan | agent | T2 | init, run, finalize | audit-plan.json | true |
| cq-cycle | agent | T3 | init, run, finalize, cleanup | quality-feedback.md | true |
| cq-backtrack | agent | T1 | init, run, finalize | recovery-suggestion.json | false |
| review | agent | T2 | init, run, finalize | review.json | true |
| pr | tool | T0 | init, run, finalize | pr-url.txt | true |
| deploy | tool | T0 | init, run, finalize | deploy.log | true |
| validate | tool | T0 | init, run, finalize | validate-result.json | true |
| monitor | agent | T1 | init, run, finalize, cleanup | monitor-report.json | false |

† `intake`'s `scope-manifest.md` is written to `state/scope-manifest.md` directly, not under `state/artifacts/`, because every downstream redaction call must find it at this stable path.

†† `test_assessment` canonical membership and `blocking: true` are unchanged. Its pass-invariant coercion (the "standard.yaml convergence class") is suppressed when `ZBUILD_TEST_ASSESSMENT_ADVISORY=1` is set in the stage environment; canonical stage id, tier, artifact contract, and lifecycle hooks are unaffected. See ADR-022 Amendment v6 (I10-C).

### Kind assignment rationale

- `test`, `pr`, `deploy`, and `validate` are `tool`: they invoke existing
  processes with no LLM reasoning, so they never declare
  `requires.core: [redaction]`.  This keeps the redaction chokepoint (ADR-004)
  honest.
- `monitor` is `agent`: it makes a one-shot LLM health assessment (ADR-018
  Pattern 1, `route_to_model`, T1) over deploy artifacts already present in
  `state/artifacts/` and writes `monitor-report.json`.  Side-effecting probes
  (live HTTP polling, log tailing) are deferred to a future `kind: tool` plugin.
  Re-classified from `daemon` in issue #758 (ADR-047 compliance).
- `cq-preflight`, `cq-audit-plan`, `cq-cycle`, and `cq-backtrack` replace the
  former `compound_quality` orchestrator.  Each is an independent `agent` leaf
  stage with its own manifest, plugin, and artifact contract.  The four stages
  execute sequentially; `cq-preflight` failure is fail-fast (skips the
  remaining three).  `cq-cycle` is T3 because it drives multi-lens audit
  reasoning; the others are T1/T2.

### Tier assignment rationale

- T0 (`test`, `pr`, `deploy`, `validate`): no model call, ever.  Using T0 here
  documents an architectural invariant; any attempt to inject model calls into
  these stages is a bug.
- T1 (`intake`, `monitor`): light summarization; micro-LLM is sufficient.
  `intake` declares T1 as forward-compatibility for a planned planning prompt;
  the Phase 0.5 stub makes no LLM call yet, but the manifest already declares
  `requires.core: [redaction]` to enforce the chokepoint contract.
- T2 (`plan`, `build`, `review`, `cq-audit-plan`): standard reasoning; balanced cost/quality.
- T3 (`design`, `cq-cycle`): architecture-level decisions and multi-lens audit
  require the highest available reasoning tier.

### CQ stage responsibilities

The former `compound_quality` orchestrator is replaced by four independent leaf
stages executed in sequence within the `build_review_cycle` flow:

| Stage | Purpose |
|---|---|
| `cq-preflight` | Non-cyclic fast-fail checks (bash-compat, coverage floor, untested functions). Failure aborts immediately; the remaining three CQ stages are skipped. |
| `cq-audit-plan` | Selects which audit lenses run and at what intensity, based on quality-score history from learning memory (ADR-011). Emits `audit-plan.json` consumed by `cq-cycle`. |
| `cq-cycle` | Iterative audit loop. Dispatches selected lens plugins (security, logic, performance, architecture, correctness, edge-case, pessimist). Detects plateau and divergence. Emits `quality-feedback.md` and `review.findings.json`. |
| `cq-backtrack` | If unresolved architecture-class findings remain after the cycle cap, routes back to the design stage. Non-blocking: backtrack exhaustion degrades to "continue with warning" rather than halting. (As written this said it emits `recovery.suggestion`; that event and `kind: recovery` were retired by #1900 — the backward edge is `route_back`, ADR-045.) |

### Artifact paths and the fail-closed rule

All `expected_artifact` values in the table are filenames under `ZBUILD_ARTIFACT_DIR`
(`state/artifacts/`).  `intake` is the single exception: it writes
`state/scope-manifest.md` directly (the `†` in the table) because every
downstream redaction call reads it from that stable path outside `artifacts/`.

The fail-closed scanner rule (ARCHITECTURE.md §2, Keepers §C.4) applies to
every `expected_artifact` in the table above:

> If a stage plugin exits 0 but its declared output path does not exist or is
> empty, the engine emits a synthetic `stage.fail` with
> `reason: "missing_artifact"`. (As written this added "and routes to `kind: recovery`
> plugins"; that routing was deleted by ADR-054 §10 and the kind retired by #1900.)

### Stage skip conditions

A stage may be skipped when:

1. `stage_status == "complete"` and `resume_mode == true` — already completed
   on a previous attempt of this run (ADR-006 resume contract).
2. The template lists the stage in `disabled_stages`.
3. A stage-specific guard fires (e.g. `validate` is skipped when `deploy` was
   skipped; `monitor` is skipped when `ZBUILD_MONITOR_ENABLED` is unset).

Skipped stages emit `stage.skip` on the event bus with a `reason` field.

> **Cycle interaction (ADR-021):** `--from-stage <s>` is refused if
> `<s>` is inside or after a `cycles[].stages[]` entry. Resume into a
> mid-cycle iteration uses the cycle orchestrator's own iter-N+1
> dispatch (ADR-021 §Resume contract), not `--from-stage`.

### Template integration

Templates define a subset of stages via their `stages:` array.  The runner
enforces two rules at template-load time:

1. Every stage id in the template must appear in the canonical sequence above.
   Unknown ids → structured error (not a warning).
2. If stages are listed in the template, they must appear in the same relative
   order as the canonical sequence.  Reordering is not permitted without a
   new ADR-013 revision.

Minimal template example (security audit):

```yaml
id: security-audit
disabled_stages: [deploy, validate, monitor]
stages:
  - id: intake
    roles: [intake]
  - id: review
    roles: [security-auditor]
  - id: pr
    roles: [output]
```

### Phase gating

Stages are grouped into delivery phases.  A stage is skipped by omission from
the active template until its implementation phase ships:

| Stage | Required from phase | Status |
|---|---|---|
| intake | Phase 0.5 | Shipped — plugin + tests + parity coverage |
| cq-preflight, cq-audit-plan, cq-cycle, cq-backtrack | Phase 1 | Shipped — 4 leaf stages replacing compound_quality (issue #755) |
| plan, design, build, test, review | Phase 1 | Planned — not yet shipped |
| pr | Phase 1 (optional) | Planned — not yet shipped |
| deploy, validate, monitor | Phase 3 | Planned — not yet shipped |

## Consequences

**Good:**

- Plugin authors have a single authoritative source for stage vocabulary.
- The runner can validate template stage ids at load time and fail loudly on
  typos.
- Tier assignments document architectural invariants (T0 = never LLM) that
  previously lived only in convention.
- The CQ stage vocabulary (cq-preflight, cq-audit-plan, cq-cycle, cq-backtrack)
  is stable; event payloads and plugin manifests can reference it without ambiguity.

**Bad:**

- Adding a new stage or changing a tier assignment requires an ADR-013
  revision.  The friction is intentional; it keeps the canonical list stable.
- Existing templates and plugin manifests that use ad-hoc stage references
  must be updated to use the ids in this table.

**Open questions deferred to Phase 1:**

- Whether stages beyond `intake` may run with intra-stage parallelism by
  default (currently per-template opt-in via ADR-009 strategy).
- The exact convergence criteria for the cq-cycle plateau detection
  (plateau N, divergence threshold).  Tracked in #12 and #13–#16.
- UCB1 bandit selection within cq-cycle lens scheduling (ADR-003 §UCB1
  deferred to #29).

## Implementation Notes (Phase 0.5 — issue #292)

| Item | Status | Notes |
|---|---|---|
| Canonical stage list defined | Implemented | This ADR |
| ARCHITECTURE.md §3 cross-link | Implemented | See §3 data-flow diagram |
| Template runner stage-id validation | Deferred | Phase 1 — tracked in #12 |
| plan/design/build/test/pr plugins | Deferred | Phase 1 wave B |
| deploy/validate/monitor plugins | Deferred | Phase 3 |
| `config/artifact-schema.json` | Deferred | Phase 1 — schemas for structured artifacts |

### Canonical vs. secondary artifacts (issue #361)

A stage plugin MAY write additional artifacts beyond the single
`expected_artifact` named in the canonical table above.  When it does, the
following rules apply:

1. The filename in the `expected_artifact` column is the **canonical artifact**.
   It is the value that MUST appear in the plugin manifest's
   `provides.artifact_type` field, and it is the artifact the fail-closed
   contract checker (ARCHITECTURE.md §2, ADR-001 §"Fail-closed scanner
   contract", `core/pipeline/contracts.sh::_check_artifact_contract`)
   verifies is **present and non-empty** on stage exit.  Downstream stages
   reference this filename when wiring inputs.
2. Any other files the plugin writes are **secondary artifacts**.  They MAY
   be listed in the manifest's `outputs[]` array alongside the canonical
   artifact, but they MUST NOT appear in `provides.artifact_type`, and no
   downstream stage wiring is allowed to depend on them — they remain
   observability/debugging aids from the pipeline-contract perspective.
   Note: any path listed in `outputs[]` is still enforced for **existence**
   on a successful run by `scan_plugin_outputs`
   (`core/plugin-registry/registry.sh`, issue #288), so a plugin that
   declares a secondary output must actually produce it on the success path.
   Plugins that genuinely cannot guarantee a secondary file on every success
   should leave it out of `outputs[]`.
3. The canonical artifact MUST be the first entry in `outputs[]` because
   the two artifact layers split responsibilities:
   - `_check_artifact_contract` (contracts.sh) reads only the **first**
     `outputs[].path` and uses it as the non-empty / `provides.artifact_type`
     verification target.  Putting the canonical entry first is what makes
     that check land on the right file.
   - `scan_plugin_outputs` (registry.sh) iterates **every** `outputs[].path`
     and emits `plugin.artifact.missing` for any that don't exist after a
     0-exit run.  Ordering doesn't matter for this scan, but it does matter
     for the first-entry contract check above.

**Worked example — `pr` stage:**

- Canonical: `pr-url.txt` (one line, the PR URL — what downstream cares about).
- Secondary: `pr-result.json` (richer status payload: `status`, `branch`,
  `draft`, `pr_number`, error detail when blocked).
- Both files are written on a successful PR open; `pr-result.json` is also
  written on the `verdict=block` and `main-branch-guard` refusal paths so
  operators have a structured failure record.  The first-entry contract
  check (`_check_artifact_contract`) verifies `pr-url.txt` is present and
  non-empty as the canonical `provides.artifact_type` target; the secondary
  `pr-result.json` is enforced for existence by `scan_plugin_outputs` on
  the success path because it is declared in `outputs[]`, but downstream
  stages MUST NOT wire inputs from it.
- Push mechanics (Issue PR): the `pr`/merge stages reconcile `origin/<branch>`
  with local HEAD via `scripts/lib/git-remote.sh` (`zbuild_push_reconcile`) —
  push / fast-forward / safe `--force-with-lease`, never the default branch —
  and surface git's real stderr into `pr-result.json`/`merge-result.json`
  `.reason`. This is plumbing only: no model call (T0 preserved), no new events,
  and the `pr-url.txt`-first atomic artifact contract is unchanged.

This convention generalizes: any future stage that benefits from a structured
side-channel (e.g., `test` writing both a human summary and JUnit XML) follows
the same canonical-plus-secondary pattern, with `provides.artifact_type` always
pointing at the canonical entry from the table above.

## Amendment — Cycle composition (issue #512, ADR-021)

ADR-021 introduces an overlay `cycles:` block. Cycle membership is purely
an annotation on stages already listed in canonical `stages:`. Invariants
preserved by the parser+validator:

1. Every stage id referenced by `cycles:` MUST already appear in `stages:`.
2. A cycle's `stages: [...]` MUST be a **contiguous subsequence** of the
   canonical `stages:` order — no skipping, no reordering.
3. Cycles MUST NOT overlap (each stage belongs to at most one cycle).
4. `until.stage` MUST be in `cycle.stages[]`.

The runner walks `_TPL_STAGES[]` in canonical order as before. When a
stage is the FIRST stage of a declared cycle, the runner emits a
`cycle:<id>` dispatch unit covering the whole cycle; the remaining cycle
stages are absorbed under that unit. All other stages become `stage:<id>`
dispatch units. With no `cycles:` block, every unit is `stage:<id>` and
linear dispatch is byte-identical to today (regression-locked in
`tests/unit/core-pipeline-template-cycles-test.sh`).

## References

- [ARCHITECTURE.md §3](../ARCHITECTURE.md#3-data-flow-a-zbuild-pipeline-start-traversal) — data flow traversal
- [KEEPERS.md §A](../KEEPERS.md#section-a--pipeline--stage-composition-verified) — stage dispatch and CQ 4-plugin migration
- [ARCHITECTURE.md §2](../ARCHITECTURE.md#2-plugin-contract) — plugin contract, fail-closed scanner ("absent evidence IS blocking evidence")
- [ADR-001 §Fail-closed scanner contract](ADR-001-plugin-contract.md#fail-closed-scanner-contract) — a declared artifact missing after exit 0 breaks the try (the synthetic findings file is gone, audit F26 2026-12-15)
- [ADR-003](ADR-003-models-as-data.md) — tier ordinals T0–T4
- [ADR-004](ADR-004-redaction-chokepoint.md) — redaction chokepoint, scope-manifest.md
- [ADR-006](ADR-006-resume-contract.md) — resume semantics, stage status persistence
- [ADR-009](ADR-009-platform-aware-modularity.md) — fanout/composite/sequential strategies
- [ADR-011](ADR-011-pluggable-backends.md) — learning memory backend for quality scores
- [ADR-012](ADR-012-test-tiering-and-ci-gating.md) — test tier definitions (unit/integration/e2e)
- `legacy-DoNotUse/scripts/sw-pipeline-resume-test.sh` — canonical stage list in legacy (12 stages including `merge`; `merge` is implicit in the `pr` stage in this ADR)
- `legacy-DoNotUse/scripts/lib/pipeline-stages-*.sh` — stage implementations (reference only)

## Amendment 2026-05-31 (#572) — `test_assessment` inserted between `test` and `review`

Per ADR-022, the canonical stage sequence is extended from 11 to 12 stages by inserting `test_assessment` (Pattern 1 agent stage, tier T2) between `test` and `review`. The new stage is `blocking: true`. Templates that don't need LLM-interpreted test verdicts may continue to omit it (subtractive composition rule unchanged). Existing templates that omit `test_assessment` keep ADR-019's fallback semantics where review reads `test.verdict` directly.

References: ADR-018 (Pattern 1), ADR-019 §7 (verdict precedence), ADR-020 §LLM-interpreted verdict stages, ADR-021 §test_assessment until: source, ADR-022 (full record), #567 (impl), #572 (this amendment).

## Amendment 2026-06-02 (#447 / ADR-016 prerequisite) — Taxonomy-only scope clarification

This ADR is the **taxonomy** for canonical stage IDs and their per-stage attributes (kind, tier, lifecycle hooks, expected artifact, blocking). It defines *what a stage ID means*. It does **not** define *what should be present in any particular pipeline*.

The "should" question is governed elsewhere:

- **Structural realization** (cycle entries, `stage_definitions:` hoisting, execution-order tokens that aren't canonical stage IDs themselves) is owned by ADR-021 v2. Templates declare order via `stages: [...]` which may contain composite cycle entries; each cycle entry expands to canonical IDs via its own `stages:` member list (defined in the cycle entry under `stage_definitions:`), and `stage_definitions:` carries the per-stage attributes for those member stages. A template's *flattened, resolved* stage set — not its raw `stages:` list — is what gets compared to this ADR's taxonomy.

- **Per-repository template resolution and base-template diff** are owned by ADR-016 (filed as a follow-up). When a per-repo `.zbuild/templates/<id>.yaml` resolves via `extends:`, the engine computes a diff between the resolved override and its declared base template, NOT against the full list in this ADR. The diff fires `pipeline.template.diff_from_base` for operator visibility but never blocks execution.

Consequently, the "subtractive composition" rule in §"Stage sequence" remains true (templates may omit stages and the runner validates only that present IDs are members of the taxonomy), but the rule about *which* omissions matter to a particular pipeline is template-family-specific, not engine-hardcoded. Future shipped templates (e.g., a hypothetical `issue-creation` family) define their own expected stage set by being what they are; the engine knows nothing about that beyond ID validity.

References: ADR-016 (per-repository template resolution), ADR-021 v2 (cycle/composite structural mechanism), #447 (implementation umbrella), #652/#653/#654/#655/#656 (sub-issues for ADR-016 + impl).

## Amendment 2026-06-05 (#705 / ADR-027) — Cycles are stages-with-flows

ADR-027 (Wave 17-A) codifies the recursive flow template format: a cycle is a stage that happens to contain its own mini-flow, declared by `type: cycle` on a top-level stage section with its own `flow:` member list. The runner walks any `flow:` the same way at any depth. This amendment clarifies how this ADR's taxonomy composes with that recursive shape; it does NOT change the taxonomy itself.

**Taxonomy scope unchanged.** The canonical stage list in §"Stage sequence" and the per-stage attribute table in §"Canonical stage definitions" remain the authoritative source for **leaf** stage IDs (`intake`, `plan`, `design`, `build`, `test`, `test_assessment`, `acceptance-gate`, `cq-preflight`, `cq-audit-plan`, `cq-cycle`, `cq-backtrack`, `review`, `pr`, `deploy`, `validate`, `monitor`) and their `kind`, `tier`, `lifecycle_hooks`, `expected_artifact`, and `blocking` attrs. Adding a new leaf stage ID or changing a leaf's attrs still requires an ADR-013 revision.

**Cycle stage IDs are template-defined.** Cycle stages (e.g., `build_test_cycle`, `build_review_cycle`) are NOT members of the canonical leaf set. Each template defines its own cycle stage IDs as sibling top-level sections, named to describe what the cycle does. Cycle stage IDs are scoped to the template that declares them; two templates may use different cycle IDs without conflict, and a cycle ID in one template MUST NOT collide with any canonical leaf ID from this ADR.

**ID validation applies to every `flow:` member at every depth.** The runner walks the resolved flow recursively (post-`extends`-merge per ADR-027 §"Loader contract"). Every member of any `flow:` — whether that `flow:` is the top-level one or nested inside a cycle stage's section, at any depth — must resolve at template-load time to exactly one of:

1. A **canonical leaf stage ID** from this ADR's §"Canonical stage definitions" table (these are governed by this ADR — kind/tier/lifecycle_hooks/expected_artifact/blocking), OR
2. A **sibling cycle stage ID** defined in the same template (a top-level section with `type: cycle`; governed by ADR-027 and ADR-021 v2, not this ADR).

An ID that resolves to neither is rejected at template-load time with a structured error, parity with the existing canonical-ID validation. After classification, the runner recurses into any cycle-classified member's own `flow:`, applying the same rule. The taxonomy-driven leaf attrs in §"Canonical stage definitions" are enforced only at the **leaf** classification — cycle stages have their own attr contract per ADR-027 §"Decision" (see the "Cycle stage attrs are not taxonomy-governed" paragraph below).

The "subtractive composition" rule (templates MAY omit leaf stages) and the "canonical order" rule (when leaf stages appear, they must appear in canonical relative order) both still hold at every depth: the leaf members of any one `flow:` — top-level OR inside a cycle — are a contiguous subsequence of the canonical order, just as the top-level `stages:` list was under the pre-ADR-027 shape. Sibling cycle stage IDs interleaved into a `flow:` do not participate in the leaf canonical-order check.

**Per-stage attrs follow the section, not the position.** Under ADR-027 every stage's attrs (gate, roles, io, router, etc.) live in its top-level section keyed by stage ID. A leaf referenced from inside a cycle's `flow:` has the same section as a leaf referenced from the top-level `flow:` — there is no inline-vs-hoisted split. This kills the prior friction where cycle members needed a parallel `stage_definitions:` map; the taxonomy attrs from this ADR apply to a leaf stage's section once, regardless of where the ID is referenced.

**Cycle stage attrs are not taxonomy-governed.** Cycle stages carry `type: cycle`, their own `flow:`, `exit_when:`, optional `abort_when:`, `max_iterations:`, `on_max:`, and `feedback:`. These attrs are governed by ADR-027 §"Decision" and ADR-021 v2's cycle execution model — NOT by this ADR's per-stage attribute table. The taxonomy in §"Canonical stage definitions" is intentionally silent on cycle stages because their identity is template-defined and their per-stage shape comes from the cycle contract, not the leaf contract.

References: ADR-027 §"Decision" and §"Loader contract" (Wave 17-A), Wave 17-B (#703, template loader + validator + back-compat shim), Wave 17-C (#704, `config/templates/standard.yaml` migration), ADR-021 v2 (cycle execution model), the 2026-06-02 amendment above (taxonomy-only scope clarification — extended here from "flattened, resolved stage set" to "flat resolved flow at every depth").

## Amendment 2026-06-13 (#755) — compound_quality replaced by 4 CQ leaf stages

`compound_quality` (orchestrator, T3) is removed from the canonical taxonomy.
It is replaced by four independent `agent` leaf stages inserted between
`test_assessment` and `review`:

| id | kind | tier | expected_artifact | blocking |
|---|---|---|---|---|
| cq-preflight | agent | T1 | cq-preflight-result.json | true |
| cq-audit-plan | agent | T2 | audit-plan.json | true |
| cq-cycle | agent | T3 | quality-feedback.md | true |
| cq-backtrack | agent | T1 | cq-backtrack-result.json | false |

The canonical stage count grows from 12 to 15. The stage sequence is now:
`intake → plan → design → build → test → test_assessment → cq-preflight →
cq-audit-plan → cq-cycle → cq-backtrack → review → pr → deploy → validate → monitor`

Implementation: issue #755.

## Amendment 2026-06-17 (#922 / ADR-036) — acceptance-gate leaf stage

ADR-036 adds a mechanical (non-LLM) **`acceptance-gate`** leaf stage that
enforces the behavioral acceptance contract has teeth: every `SPEC-n` in the
design `acceptance` block must have a `[SPEC-n]`-tagged assertion that fails at
the merge-base baseline and passes at HEAD (negative control). It is inserted
after `test_assessment`, and in the standard template runs inside `build_review_cycle`
immediately after `build_test_cycle` (fail-fast, before the CQ stages). When the
design acceptance block is absent it is a no-op pass, so it composes into any
template.

The canonical stage count grows from 16 to 17. The leaf stage sequence is now:
`intake → plan → design → impact → build → test → test_assessment →
acceptance-gate → cq-preflight → cq-audit-plan → cq-cycle → cq-backtrack →
review → pr → deploy → validate → monitor`

Implementation: issue #922. See ADR-036 for the gate's contract and the
SPEC-id / `[SPEC-n]` tagging convention.

## Amendment 2026-06-20 (#969 / ADR-037 §1) — objective-gate leaf stage

ADR-037 §1 introduces a deterministic, LLM-free objective gate layer. The first
stage in this layer is **`objective-gate`** (kind: tool, tier T0), which runs the
project test suite and lint/shellcheck, hard-blocking the pipeline (returns 1) on
any non-zero exit. It is inserted after `plan` and before `design`, so no LLM
stage executes on a red suite.

The Decision table grows from 16 to 17 entries. The `_ZBUILD_CANONICAL_STAGES`
runtime array grows from 17 to 18 (adding `objective-gate` after `plan`). The
leaf stage sequence is now:
`intake → plan → objective-gate → design → impact → build → test →
test_assessment → acceptance-gate → cq-preflight → cq-audit-plan → cq-cycle →
cq-backtrack → review → pr → deploy → validate → monitor`

Implementation: issue #969 (EPIC #966 I3). See ADR-037 §1 for the objective gate
contract and §3 for the no-LLM invariant.

## Amendment 2026-06-20 (#970 / ADR-037 §1 I4) — objective-gate repositioned

Issue #970 (EPIC #966 I4) extends objective-gate with a coverage-floor hard gate
and a scope-adherence hard gate, both of which require post-build artifacts (the
coverage report and the `git diff`). This makes the prior position (after `plan`,
before `design`) unsuitable — those artifacts are not yet available at that point.

**objective-gate moves from position 2 (after `plan`) to position 7
(after `test_assessment`, before `acceptance-gate`).**

The canonical array `_ZBUILD_CANONICAL_STAGES` in `core/pipeline/template.sh`
is updated accordingly. The `simple.yaml` flat flow is updated to place
`objective-gate` after `test` (index 5). `standard.yaml` does not include
`objective-gate` in this issue — it lives in `simple.yaml` only.

The `_ZBUILD_CANONICAL_STAGES` sequence is now (18 entries):
`intake → plan → design → impact → build → test → test_assessment →
objective-gate → acceptance-gate → cq-preflight → cq-audit-plan → cq-cycle →
cq-backtrack → review → pr → deploy → validate → monitor`

Implementation: issue #970 (EPIC #966 I4).

## Amendment 2026-06-28 (#1139 / ADR-037 §6 — EXECUTED, EPIC #1129 B7) — objective-gate removed

EPIC #1129 (ADR-040) decomposes the monolithic objective gate into composable
mechanical gate stages (`shape-floor`, `lint`, `coverage`, `mutation`,
`secret-scan`) collapsed by a single `gate-aggregator` convergence verdict
(ADR-040 §5). With `simple.yaml` cut over (B6 #1138), the `objective-gate` stage
is now unreferenced and its plugin is deleted (B7 #1139). This **executes** the
ADR-037 §6 supersede/amend map entry for ADR-013.

**The `objective-gate` row is struck from the Decision table** (back to 16 leaf
entries) and removed from the `_ZBUILD_CANONICAL_STAGES` runtime array in
`core/pipeline/template.sh`. The merge-blocking convergence construct is now the
`gate-aggregator` verdict (`gate-aggregator-result.json`), which the
`merge`/`pr-delivery` auto-merge predicate reads in its place.

**Cycle / map member-id canonical exemption (clarification).** The
decomposed gate stages (`shape-floor`, `lint`, `coverage`, `mutation`,
`secret-scan`, `gate-aggregator`) live as canonical leaf ids in the runtime
array but are exercised only as members of a cycle (`build_test_cycle`) or a
map (ADR-078 §6). Per the 2026-06-05 (#705 / ADR-027) amendment,
canonical leaf membership and contiguous-subsequence order are enforced on every
`flow:` member at every depth; cycle and map **container** ids remain
template-defined and are not members of the canonical leaf set.

Implementation: issue #1139 (EPIC #1129 B7). See ADR-037 §6 and ADR-040.

## NOTE 2026-06-29 (#1129 Change C / ADR-012) — simple.yaml drops lint/coverage/mutation cycle members

`simple.yaml` removes `lint`, `coverage`, and `mutation` from `build_test_cycle`
(9 cycle members → 6: `build`, `test`, `shape-floor`, `acceptance-gate`,
`secret-scan`, `gate-aggregator`). The three read-out gates were redundant:
`mutation` already runs in the test suite, and `lint`+`coverage` enforcement is
folded into the suite — `lint` becomes a `--tier all` / `npm test` suite tier
(ADR-012 amendment), and `coverage` stays enforced by its dedicated CI job (see
the ADR-012 "Coverage gating" note for why coverage was not folded into the
suite). The `test` cycle member, which runs the suite, therefore now also
enforces lint, so dropping the dedicated gates loses no enforcement.

**Taxonomy unchanged.** `lint`, `coverage`, and `mutation` remain canonical leaf
ids in the §"Canonical stage definitions" lineage and in the
`_ZBUILD_CANONICAL_STAGES` runtime array (`core/pipeline/template.sh`); the
`plugins/tool/{lint-gate,coverage-gate,mutation-gate}` plugins (incl. their
`convergence: gate` markers) are KEPT dormant for future reuse. This is a
template composition change (subtractive composition, §"Stage sequence"), not a
taxonomy revision. The `gate-aggregator` is roster-driven over the `convergence:
gate` members PRESENT in the cycle (EPIC #1129 Change B), so with these three
dropped it aggregates exactly the 4 present must-pass gates (`test`,
`shape-floor`, `acceptance-gate`, `secret-scan`); convergence is unaffected.

Implementation: EPIC #1129 Change C. See ADR-012 (lint as a suite tier) and ADR-040.

## Amendment (2026-07-03, issue #1208) — router-loop timeout is non-fatal

The multi-turn router loop (`core/router/route.sh::route_to_model_loop`, used by the
`build` and `design` agent stages) previously treated **3 consecutive per-turn timeouts**
(rc=124) as fatal — it logged an `error` and returned rc=2, which the build stage swallowed
as `verdict=pass`, letting a timed-out build converge on iteration 1 (the #944
false-`complete`). #1208 makes this **non-fatal**: on repeated timeout the loop downgrades
the log to `warn`, sets `_ROUTE_LOOP_TERMINATED_REASON=router_timeout`, emits
`loop.timeout_yield`, and **returns 0 to yield control back to the cycle** — no path in the
router loop kills the pipeline. The build stage maps `router_timeout` (and dispatch `error`)
to a new `verdict=did_not_finish` while still `return 0` (preserving committed partial work,
#602). The cycle's convergence/by-severity logic (ADR-021 Amendment #1208) then decides the
outcome; only exhausting `max_iterations` without a clean, passing convergence is fatal.
This is orthogonal to the `blocking:true` rc-only halt above (a timeout is never a blocking
member failure).

## Amendment (2026-07-09, issue #757) — deploy and validate implemented as kind:agent

The canonical taxonomy table lists `deploy` and `validate` as `kind: tool`. The concrete
implementation (issue #757) deviates from that assignment: both stage plugins are implemented
as `kind: agent`, following the `pr-delivery` (kind:agent) → `pr-open` (kind:tool) delegation
pattern rather than the direct `kind: tool` shape.

**Rationale.** The agent layer owns guard and orchestration logic (input validation,
ZBUILD_DRY_RUN short-circuit, gate-verdict inspection) and delegates the concrete T0
side-effect to a companion `kind: tool` sub-plugin:

- `plugins/agent/deploy/plugin.sh` (deploy_agent) — guard + orchestrate; delegates to
  `plugins/tool/deploy-release/plugin.sh` (deploy_release_run) for git-tag + gh release.
- `plugins/agent/validate/plugin.sh` (validate_agent) — guard + orchestrate; delegates to
  `plugins/tool/health-check/plugin.sh` (health_check_run) for the HTTP/smoke probe.

**No-LLM invariant preserved.** Neither agent plugin calls `route_to_model`. The T0
no-LLM invariant (ADR-004 §C6) is enforced by construction — `kind: agent` here means
"delegation coordinator", not "LLM-calling stage". ADR-018 Pattern 1 (one-shot) applies
to both: deploy is a deterministic side-effect (no iteration needed) and validate is a
single read query (health probe, no iteration needed).

**Taxonomy table unchanged.** The `kind: tool` entries in the Decision table above
remain as the formal taxonomy record. This amendment documents the implementation
deviation and its rationale. A future ADR-013 revision may update the table to reflect
`kind: agent` for these two stages.

Implementation: issue #757. New event types registered in `config/event-schema.json`:
`deploy.input.missing`, `deploy.skipped`, `deploy.gate.missing`, `deploy.tool.failed`,
`deploy.release.dry_run`, `deploy.release.complete`, `validate.input.missing`,
`validate.probe.failed`, `validate.health_check.dry_run`, `validate.health_check.pass`,
`validate.health_check.fail`, `validate.health_check.rejected`.

Review-hardening (issue #757 finish): `validate` now propagates the probe rc (a failed
probe returns non-zero, not 0); `deploy` fail-closes when the gate-aggregator result is
absent (non-dry-run); `health-check` enforces an http(s) scheme allowlist (SSRF guard);
`deploy-release` sanitizes the run id into the git tag, rolls back the local tag on push
failure, and builds all result JSON via `jq -n` (injection-safe). The unused `router`
`requires.core` entry was dropped from both agent manifests (no `route_to_model` call).

**Amendment (2026-09-25, #2188) — `test-author` is blocking.** `test-author` (#2022, not a canonical stage id) is blocking since #2188: when it authors no assertions (after its `retry:` budget), the cycle stops before `build`, which would otherwise write its own acceptance tests — the correlated-error defect #2022 exists to remove. Blocking is not convergence: it is not an `exit_when` gate, so ADR-040 §5 is unaffected. Its testfiles are committed after every attempt, partial ones included, so a retry continues from them.

**Amendment (2026-11-08, #2491) — `test-author` is no longer blocking.** On #1805 run 42439063480 test-author ran out of tries on a SPEC whose Given no test could meet, and being blocking it ended the run in round 1, before design — the only stage that can rewrite a Given — had another round. Out of tries, the round now goes on with the tests as they are, and the loop's next round starts from design, which is shown what test-author's check found (ADR-068 §3, ADR-071 §1, amended; since 2026-12-14, audit D, design runs then when that finding names its part, `fix: design-part` — ADR-068 §1). Build still may not edit the acceptance tests, and the acceptance check still names a requirement with no tagged assertion, so a test-author that wrote nothing does not let build write its own. `tests/integration/test-author-out-of-tries-goes-on-test.sh` T1–T3 and `tests/unit/test-author-test.sh` SPEC-7 enforce it.

**Amendment (2026-11-27, #2640) — a round in which test-author did not pass ends before build.** `simple.yaml` gives build `requires: [test-author]` (ADR-068 §3, amended): test-author still does not end the run, but a round in which it did not pass ends there — build and the rest do not run — and the next round starts from design *(amended 2026-12-14, ADR-068 §1: the next round starts at the top, each member weighed in order; design runs when something waits on it)*. On #2534 run 45997137687 test-author wrote nothing in two rounds and build ran anyway, on no new tests. `tests/integration/test-author-out-of-tries-goes-on-test.sh` T1 (that round ends before build and test; the run goes on) and `tests/integration/cycle-member-requires-test.sh` [#2640/SPEC-1] enforce it. *(Amended 2026-12-12, audit C2: "did not pass" is now "failed" by ADR-077's one rule — test-author broke, or something open still waits on it, as the tests it did not write do; a test-author that judged its work fail (exiting 0) and left nothing open lets build run; one that exits 1 broke (ADR-054 §4); audit C3: its judgements for design (already met, untestable) exit 0. `tests/integration/cycle-member-requires-template-test.sh` [C2].)*

## Amendment (2026-10-31, issue #2439) — a timeout ends the try

The #1208 amendment's "repeated timeout" yield is now a single timeout: build and test-author make one model
call per try, and a call that times out ends the try non-fatally as `timed_out` (`loop.timeout_yield`). The
engine runs the stage again when the template's `retry:` allows (ADR-054 §6a, amended 2026-10-31).

## Amendment (2026-11-01, issue #2445) — the plan stage is removed; design writes the work steps

Plan and design both listed the files to change, and design's scope was the one enforced; what plan added
was an ordered list of work items. The plan stage and its plugin are removed from every template. Design
writes the ordered work items in a ```steps block of design.md (`- <what to do> | areas: <files>`), and
design turns it into `design-steps.json` (`{title, steps:[{id, description, areas}]}`), which every reader
already finds as the work plan by what it contains (`earlier_work_plan`, a `steps` list) — build and pr-open
read it unchanged. Build no longer refuses to run without a work plan: its scope is the design's.
Enforced by `tests/unit/design-writes-steps-test.sh` S1–S5.

## Amendment 2026-12-12 (audit C1, ADR-077) — cycle attributes

Superseded: a cycle's `until.stage` rule (4.) and the `exit_when:` / `abort_when:` cycle attributes. A loop ends when nothing open waits on a stage in it, read from the records. See ADR-077, amendment 2026-12-12 (PR C1).

## Amendment 2026-12-13 (ADR-078: stage files)

Templates name stages: a stage's code is found through its stage file's `runs:` (`config/stages/<stage>.yaml`), and a plugin a stage runs gives no `provides.role` (ADR-078 §2, §3). The `roles:` lists and the `provides.role` bindings shown above are history; a template that gives `roles:` is refused.

## Amendment 2026-12-16 (#2680) — deploy, validate and monitor are removed

The `deployed` template, the only one that ran `deploy`, `validate` and `monitor`, is removed with those three stages and the two tools they called (`deploy-release`, `health-check`). No run used the template unless a person picked it: deploy only pushed a `zbuild-run-<run id>` tag, validate made one health request, and monitor asked a model to judge the tag push, an answer nothing read. Monitor was also the last stage that asked its model for a JSON reply (ADR-028). The table above, and other ADRs that name these stages, describe them as they were. Enforced by `tests/unit/docs-adr-013-test.sh` TC-11 (no template, stage file or plugin is left for them).
