# ADR-019: Review Fail-Closed on Unknown or Failed Tests

**Status:** Accepted; amended 2026-12-13 (ADR-078: templates name stages; roles gone).
**Date:** 2026-05-30
**Issue:** #485
**Related:** ADR-013 (canonical stage list), ADR-018 (stage invocation modes),
keeper #17 (gate semantics)
**Amended:** 2026-10-14 (#2366, ADR-054 §6) — the verdict table below is history: every stage now writes one outcome (`pass`, `fail`, or how it failed to finish) from the engine's closed list, `verdict_classify` knows only pass, fail and error, and `valid_verdicts`, `lint-verdict-classify` and `lint-verdict-words` are gone. Previously amended 2026-07-08 (#1277, ADR-047) — fail-closed is re-expressed generically at the
mechanics layer: an unresolved leaf or an unsatisfied `inputs[].source: stage:X` **errors at
load** for any repo's stages, independent of any stage name. See ADR-047 §5.

## Context

Two issues surfaced together during the Wave B → Wave C transition:

1. **Standard template lacked the `test` stage.** `config/templates/standard.yaml`
   declared four stages — intake, plan, build, review — even though
   `plugins/tool/test/` had been shipping a real test-runner plugin since #342.
   Every default pipeline run reached the review stage with no test signal at
   all; the review LLM was told to verify "tests pass" with no evidence either
   way. Reviewers approved diffs that had never been tested.

2. **The review prompt asked the LLM to police itself.** ADR-018 (#469) lifted
   the "no tool-use" prohibition so review could Read files inside scope.
   Nothing on the plugin side post-validated the verdict against the test
   artifact — an approve verdict from the LLM was written through verbatim,
   even when `test-results.json` was missing or recorded a failed run. This is
   the same class of trust-the-LLM bug ADR-004 (redaction chokepoint)
   addresses: safety primitives belong in code, not in prompts.

A third issue compounded the first two:

3. **Test plugin silently approved no-op runs.** `plugins/tool/test/plugin.sh`
   parsed `"X passed"` / `"X failed"` lines from test output but defaulted to
   `verdict=pass` whenever `test_cmd` exited 0 — including `true`, `:`, and
   empty scripts. A misconfigured test stage looked identical to a passing
   test suite at the artifact layer.

Keeper #17 (gate semantics) is the long-term home for fail-closed counts at
the pipeline-engine layer. This ADR records the plugin-layer post-validation
contract for one specific dimension: the test-status signal feeding the
review verdict. ADR-018 covers the envelope/prompt layer (Pattern 1);
this is the orthogonal layer below it.

## Decision

### 1. The `test` stage is part of `standard.yaml`

`config/templates/standard.yaml` declares the stage between `build` and
`review`, with `roles: [tester]`. The `tester` role is registered via
`provides.role: tester` on `plugins/tool/test/manifest.yaml`. The canonical
stage sequence in ADR-013 already anticipated this slot (intake → plan →
design → **build → test → review** → …).

### 2. Schema-mismatch resolution (Option A)

The test plugin writes `.verdict` (`pass | fail | error`); the review plugin
consumes that field directly via the new `_review_derive_test_status` helper.
No producer change to the test-results.json schema; review derives its
internal `test_status` (`passed | failed | unknown`) from the producer field:

| `.verdict`           | `test_status` |
| -------------------- | ------------- |
| `pass`               | `passed`      |
| `fail`               | `failed`      |
| `error`              | `failed`      |
| missing / other      | `unknown`     |
| file does not exist  | `unknown`     |

`error` maps to `failed` (not `unknown`) so that a producer-reported error
is treated as fail-closed evidence, not absence of evidence.

### 3. Verdict coercion rules

After the existing invalid-verdict fallback and before review.json is
written, the review plugin applies:

- `verdict == approve` AND `test_status ∈ {unknown, failed}`
  → coerce to `request_changes`
- `verdict == block` → stays `block` (block is the floor; we never demote)
- `verdict == request_changes` → stays (no change)

Coercion is one-way (approve → request_changes only). LLM confidence is
preserved verbatim — it is an advisory signal, not a safety lever. The
coercion appends a synthetic issue:

> "tests did not pass (test_status=$X); approve coerced to request_changes"

and prepends a marker to the summary so the LLM's reasoning stays visible:

> "[coerced: tests $test_status] $original_summary"

Operators see a stderr banner:

> "review_run: verdict coerced from approve to request_changes (test_status=$X)"

so they do not need to grep `events.jsonl`.

### 4. Coercion event

A single event documents every coercion, mirroring `review.scope.violation`
style with flat key=value payload:

```
review.test_status.coerced
  plugin=review
  stage=review
  original_verdict=approve
  coerced_verdict=request_changes
  test_status=unknown|failed
  test_exit_code=<int|empty>
```

Added to `config/event-schema.json::known_types`.

### 5. Prompt-layer reinforcement

The review prompt's Rules section gains a single line:

> "An approve verdict requires that test results show tests passed; if test
> results are missing, unknown, or failed, return request_changes (not approve)."

This is a hint, not a defence — the plugin-layer coercion above is the
authoritative gate. The prompt rule keeps the LLM's behaviour aligned with
the gate so coercion fires rarely in practice.

### 6. Test plugin silent-failure guard

`plugins/tool/test/plugin.sh` adds a `total > 0` guard: if `passed == 0`
AND `failed == 0` AND `exit_code == 0`, emit `verdict=error` (not `pass`).
A passing test suite that parses zero passes is indistinguishable from a
no-op `test_cmd`; we fail closed on both.

### 7. Verdict-source precedence with test_assessment (#572, ADR-022)

When the `test_assessment` stage (ADR-022) is present in the template, the
review plugin's `_review_derive_test_status` helper MUST prefer
`test_assessment.verdict` over `test.verdict` as the coercion source. The
mapping table is unchanged:

| Source verdict (test_assessment OR test) | `test_status` |
| ----------------------------------------- | ------------- |
| `pass`                                    | `passed`      |
| `fail`                                    | `failed`      |
| `error`                                   | `failed`      |
| `inconclusive` (test_assessment only)     | `unknown`     |
| missing / other                           | `unknown`     |

Resolution order: `test_assessment.json.verdict` > `test-results.json.verdict`
> `unknown`. Falls back to `test.verdict` for legacy templates without the
assessment stage so the ADR-019 contract remains backward compatible. The
coercion banner gains a `source=test_assessment|test` field for triage. A
new event `review.test_assessment.consumed source=test_assessment` is
emitted when assessment is the chosen source. Fail-closed behavior is
unchanged: `unknown` and `failed` both coerce `approve → request_changes`.

`inconclusive` (the LLM signalled it could not judge) is the ONLY non-blocking
non-pass value emitted by `test_assessment`; review treats it as `unknown`
(fail-closed) and the build/test cycle treats it as `fail` (keep iterating)
per ADR-021's #572 amendment.

The per-stage verdict source table (#507 amendment, below) gains a row:

| test_assessment | test-assessment.json | `.verdict` (assessed by LLM; pass\|fail\|error\|inconclusive) |

## Consequences

### Positive

- A default `shipwright pipeline start` against an issue with broken tests
  can no longer produce a green review. The plugin layer enforces the
  invariant; the LLM is a hint.
- Schema-mismatch (review reading `.status` that producers never wrote)
  is permanently resolved at the consumer side without breaking the test
  plugin's artifact contract.
- The `tester` role makes test-plugin selection explicit in `standard.yaml`
  rather than relying on the stage-id fallback.

### Negative

- Existing review tests that fed canned approve responses without installing
  a `test-results.json` fixture now exercise the coercion path. Those tests
  were updated to call a shared `_install_passing_test_results` helper.
- The full-pipeline e2e test's `ZBUILD_TEST_CMD="true"` now produces
  `verdict=error` (no-op guard) which in turn coerces the review verdict.
  Goldens for the full-pipeline and parity event sequences include the new
  `review.test_status.coerced` line.

### Out of scope

- Other fail-closed dimensions (scope-violation counts, file-count
  thresholds, redaction-failure counts) — keeper #17 will track each as
  a separate plugin-layer post-validation.
- Test plugin output-format harmonization beyond the `total > 0` guard
  (e.g. structured pytest / jest result ingestion).
- Block-verdict treatment under test failure: block is already the floor,
  and demoting it would be the wrong direction. Promoting from
  `request_changes` to `block` on test failure is a separate policy
  question not addressed here.

## Implementation Notes (Phase 1, issue #485)

Files touched in #485:

- `config/templates/standard.yaml` — inserted `test` stage between build
  and review.
- `plugins/tool/test/manifest.yaml` — added `provides.role: tester`.
- `plugins/tool/test/plugin.sh` — added the `total > 0` silent-failure
  guard inside `_test_run_inner`.
- `plugins/agent/review/plugin.sh` — added `_review_derive_test_status`
  helper, coercion block (after invalid-verdict fallback, before review.json
  write), and the prompt rule.
- `config/event-schema.json` — registered `review.test_status.coerced`.
- `plugins/agent/review/tests/review-test.sh` — `_install_passing_test_results`
  helper + new tests 13–17 covering the coercion contract.
- `plugins/tool/test/tests/test-test.sh` — new test 4b for the no-op guard.
- `tests/unit/core-pipeline-template-test.sh` — updated for 5-stage
  standard.yaml; new assertion for `tester` role.
- `tests/e2e/full-pipeline-test.sh` — added build < test < review ordering
  assertion.
- `tests/golden/full-pipeline/event-sequence.golden`,
  `tests/golden/parity/event-sequence.golden` — added the new coerce event
  emitted under the all-`true` test fixture.
- `docs/adr/ADR-019-review-fail-closed-on-test-failure.md` — this file.

## Implementation Notes (Phase 1, issue #507) — verdict-driven indicators

#485 wired the review stage to consume the test plugin's `.verdict` field;
the runner itself still painted every rc=0 stage with a green `✓`. Issue
#507 generalises ADR-019's verdict-awareness across **every** stage's
operator-facing indicator.

The runner now sources `core/pipeline/verdict.sh`, which reads the plugin's
manifest-declared *primary* output (a new `outputs[].primary: true` flag —
exactly one per stage-bound manifest, enforced by `scripts/lib/lint-contract.sh`)
and maps the verdict to one of `pass | warn | fail | unknown`:

| Verdict (raw)                                | Class | Glyph | Color  |
| -------------------------------------------- | ----- | ----- | ------ |
| `pass`, `approve`, `complete`, `skip`        | pass  | `✓`   | GREEN  |
| `corresponds` (#2034)                        | pass  | `✓`   | GREEN  |
| `covered` (#1683)                            | pass  | `✓`   | GREEN  |
| `skipped`, `healthy`, `deployed`             | pass  | `✓`   | GREEN  |
| `request_changes`, `incomplete`, `degraded`  | warn  | `⚠`   | YELLOW |
| `blocked` (#1849)                            | warn  | `⚠`   | YELLOW |
| `partial`, `uncheckable` (#2034)             | warn  | `⚠`   | YELLOW |
| `unjudged` (#2062)                           | warn  | `⚠`   | YELLOW |
| `unreadable` (#1683)                         | warn  | `⚠`   | YELLOW |
| `fail`, `error`, `block`, `scope_violation`, `corrupt_diff` | fail | `✗` | RED |
| `mismatch` (#2034)                           | fail  | `✗`   | RED    |
| `uncovered` (#1683)                          | fail  | `✗`   | RED    |
| missing/malformed primary artifact           | warn  | `⚠`   | YELLOW |
| `rc != 0` (any cause)                        | fail  | `✗`   | RED — rc always wins |

**Removed from the table (#2076): `did_not_finish`, `empty_diff`,
`scope_too_large`, `inert_build`.** These four are no longer verdicts at all.
ADR-054 §6 separates the two axes a single string used to carry, and #1832
migrated exactly this set out of `verdict` and into `disposition` — recoverability
is a declared field, not something re-derived from a verdict word. `verdict_classify`
has had no arm for any of them since; they were listed here only because the table
was not updated with the migration. Adding arms would resurrect the retired
vocabulary and contradict `tests/unit/core-pipeline-verdict-test.sh` SPEC-4, which
pins `verdict_classify(did_not_finish) → unknown`.

The classification was **wrong, not accidentally right**. `verdict_classify`
returns `unknown` for all four — the `*)` backstop, since none of them has an arm.
`runner_read_stage_verdict` then emits `pipeline.indicator.unknown_verdict` and
converts that `unknown` to `warn` for the indicator (`core/pipeline/verdict.sh`,
the `cls == unknown` branch). So the rendered glyph did match the warn row this
table used to promise — but only by travelling the undeclared-verdict path, which
is precisely what produced the spurious event: noise in the one signal #1708 built
to find drift.

That nothing broke is owed to the halt path, not to the classification.
`design_timeout_exhausted` (the amendment below) keys on
`.disposition == "interrupted"` and never calls `verdict_classify` at all.

The drift direction itself is now checked. SPEC-10 of
`tests/unit/lint-verdict-classify-test.sh` *(removed with what it tested)* walks manifests→this table; SPEC-13
(#2076) walks this table→`verdict_classify`, so a word cannot sit in a row here
with no arm behind it.

**On the #2034 row split.** `spec-correspondence` judges whether an assertion
tests what its SPEC says. `partial` and `uncheckable` are findings rather than
failures — `partial` names a coverage gap (the assertion tests the right
property, narrower than the sentence promises) and `uncheckable` is a finding
against the REQUIREMENT, not the assertion. Only `mismatch` is a genuine
disagreement, and only it classifies `fail`.

**On the #2062 row.** `unjudged` is a fifth word on the STAGE's channel; the
judge is still offered exactly four. It names the outcome the judge did not
produce — a reply with no parseable verdict, or no reply at all — and it exists
because that arm used to increment no counter: `worst` began at `corresponds`
and only a non-zero counter could escalate it, so eight junk replies wrote a
complete pass (run 33944161764). It is deliberately not folded into
`uncheckable`, which is a finding about the REQUIREMENT; this is a fact about
the judge, and an operator must be able to tell a vague sentence from a router
that never answered. `warn` rather than `fail` follows the `degraded` precedent
(#1702): an unparseable model response must not be indistinguishable from a
genuine finding. What #2062 requires is only that it is not `pass`.

That split is measured, not chosen. With a three-word vocabulary the judge had
nowhere to put narrow-but-correct coverage and called it `mismatch`, putting
false mismatches at 6/15 on merged pairs; with `partial` split out it is 0/15,
with no true positive lost. The stage is `convergence: advisory` (ADR-040 §5) so
none of these gate today — the classification is what a promotion would bind to.

**This table is no longer hand-maintained (#1708).** It drifted five times
(#775, #1208, #1219, #1532, #1687), and every drift was discovered the same way:
a spurious `pipeline.indicator.unknown_verdict` in a dogfood run, then a one-line
patch after the fact. Every plugin manifest with a `primary: true` output now
declares `config.valid_verdicts`, and `scripts/lib/lint-verdict-classify.sh` *(removed with what it tested)*
fails the build — in CI's Lint job and in `npm run lint` — when a declared
verdict is not classified by `verdict_classify`. A plugin that writes no verdict
declares an explicit `valid_verdicts: []`; an *absent* key is itself a failure,
because optionality is why adoption sat at 1-of-25.

The `*)` → `unknown` arm remains as the **runtime** backstop for undeclared or
malformed values (a corrupt artifact, a target-repo-supplied string). The lint
only guarantees that a *shipped plugin* can no longer be the cause.

`skipped` (deploy declining to act because the gate was not `pass`) is a
deliberately distinct string from the gates' `skip`; both classify `pass`.
`degraded` is classified **warn, not fail**: `monitor` normalises any non-`pass`
model response to `degraded`, so classifying it `fail` would make an unparseable
response indistinguishable from a genuine outage (the #1702 failure mode). The
stage still returns rc=1, and rc always wins, so a real halt is unaffected — the
classification governs the indicator only.

`security-lens` keeps its **informational** role: an emitted
`security-findings.json` is always treated as `pass`, never as a stop.
Gate semantics (which verdicts halt the pipeline) are *unchanged* in #507;
this is an indicator-only change.

Note: `corrupt_diff` (added in #509) is the third terminal verdict value
for build alongside `pass` and `scope_violation`. The build plugin sets it
when `git apply --check -R` rejects the post-loop `diff.patch`; the plugin
also returns rc=1 in that case so the runner's rc-wins halt path
(`core/pipeline/runner.sh:672-686`) prevents the downstream test stage
from ever running on a syntactically corrupt patch.

Test stage `verdict=fail` no longer appears as `✓` — the regression that
motivated #507.

### Note (#527): cycle-unconverged signal propagation

When the outer build/test cycle (ADR-021) terminates non-converged (rc∈{1,2,3}: **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=unconverged`)**
max_iterations, plateau, divergence), the runner now sets
`stage_statuses[<until-stage>]=failed` (typically `test`) BEFORE dispatching
review. This ensures `_review_derive_test_status` has an unambiguous failure
signal even if test-results.json is stale or missing, so the coercion
`approve → request_changes` fires deterministically. Without this
propagation (pre-#527), the cycle's non-convergence could be silently masked:
review would approve, runner would write `pipeline_status=complete`, and the
ADR-019 contract was violated. The propagated `stage_statuses[test]=failed`
combined with `_RUNNER_CYCLE_UNCONVERGED=1` (which controls the final
`pipeline_status=failed` write) closes that hole.

### Amendment (#1261): on_max=continue fall-through — timeout-exhaustion exception

`on_max: continue` (this ADR's fall-through) is a deliberate CONTENT policy: an
imperfect-but-usable artifact from an unconverged cycle should flow to the
operator/downstream, not hard-fail. It was NOT meant to cover an INFRA failure.

`design_verify_cycle` is `max_iterations: 3, on_max: continue`. A SINGLE design
router-timeout is recoverable (#945: design writes a gate-FAILING marker so the
cycle re-iterates). But when EVERY iteration times out (a persistent infra
problem), the cycle exhausts and — under `on_max: continue` — would fall through
carrying the empty `# Design incomplete — router timeout` marker to build, which
then implements from nothing.

**Exception:** when the TERMINATING iteration was interrupted by a router
timeout — a member surfaced the repo-neutral `did_not_finish` verdict (build's
#1208 verdict; design's #1261 verdict, carried on a `design-verdict.json`
sidecar) — AND the cycle has NO authoritative verifier signal (no `test` member
verdict and no `test-results.json`), the cycle HALTS with terminal reason
`design_timeout_exhausted` (rc=8 → pipeline `status=failed`) **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=failed`)** even though
`on_max: continue`. This is NOT `on_max: halt` (too blunt — it would also
hard-fail a genuine CONTENT non-convergence): a content non-convergence has no
`did_not_finish` tail and keeps the fall-through above.

**Repo-neutral.** The exception keys ONLY on the `did_not_finish` tail plus the
absence of a test signal — never on a stage id. `build_test_cycle` ALWAYS runs
`test` (so it has a signal) and is therefore unaffected (scope: design-only for
now); a future verifier-less cycle inherits the same fail-fast. See ADR-021
Amendment (#1261) for the terminal-reason registration.

### Amendment (#2176, 2026-09-21): design_verify_cycle no longer falls through

`design_verify_cycle` is `max_iterations: 3, on_max: halt`. The fall-through above
stays for `build_test_cycle` (an imperfect implementation flows to review, which can
judge it). A design is different: it is the contract the build cycle implements
against, and the build cycle cannot change it. On #1841 the gate rejected the design
on its last pass, the run proceeded, and every later iteration inherited findings
the builder was not allowed to act on. A design its own gate rejects three times
ends the run as `failed` (reason `design_not_converged`) for a person to look at.

### Amendment (2026-09-30, #2241) — `on_max: halt` stops the run

#2176 made design_verify_cycle `on_max: halt`, but the runner never honoured it. Every unconverged cycle fell through to the next unit, and `halt` changed only the final status label. #1842's design never converged, and the run still built the change, passed the gates and opened a PR.

- The runner now **stops** when a `halt` cycle runs out of rounds. The status is `failed` and `pipeline.end` names the cycle and the reason. No later unit runs, so no PR opens.
- `continue` is unchanged: it falls through to the next unit.
- The words: the template says `halt`, and `abort` (the word runner-final-status used) means the same.

Verification: `tests/integration/runner-cycle-on-max-halt-test.sh`.

### Amendment (2026-10-07, #1799) — a fall-through PR is a draft that says why

The `on_max: continue` fall-through hands an attempt that did not settle to
whoever reviews it. It still opens a PR — that is the point — but the PR must not
look finished:

- When any loop's last recorded status (`cycle_iterations.<loop id>.status`, as
  the engine writes it, for whichever loops the template declares) is not
  `complete`, or the final gate roll-up (`gate_aggregator_result`) did not
  pass, `pr-open` opens the PR as a draft.
- Its description starts with the reason: each such loop by id, with the round
  it stopped at and its limit (`current_iter` of `max_iterations`) and why, then
  the failing gates. Every value is escaped.
- A re-run onto an existing PR applies the same rule to it: it is turned into a
  draft, and turned back to ready only if zBuild made it a draft (a hidden
  marker in the description) — never a draft a person made.
- The result (`data.draft_reason`), the `plugin.result` event and the stage
  summary record it.

Verification: `plugins/tool/pr-open/tests/pr-open-unsettled-test.sh` (U1–U7),
whose state is written by the engine's own loop writers through
`zb_engine_loop_state`; `scripts/lib/lint-test-engine-state.sh` (tested by
`tests/unit/lint-test-engine-state-test.sh`) refuses a test that writes
`cycle_iterations` by hand.

## Amendment 2026-12-13 (ADR-078: stage files)

Templates name stages: a stage's code is found through its stage file's `runs:` (`config/stages/<stage>.yaml`), and a plugin a stage runs gives no `provides.role` (ADR-078 §2, §3). The `roles:` lists and the `provides.role` bindings shown above are history; a template that gives `roles:` is refused.
