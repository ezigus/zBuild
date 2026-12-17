# ADR-036 — Acceptance-contract teeth (mechanical SPEC↔assertion gate)

**Status:** Accepted (2026-06-17); amended 2026-12-16 (#2681: a finding is routed by its fix, not a topic); amended 2026-11-16 (#2554: a tag names one SPEC, one a line; test-author refuses tag-shaped text for two); amended 2026-07-01 (role/strategy split + preconditions);; amended 2026-11-04 (#2467: build and a test that leaves something behind); amended 2026-11-09 (#2508: every level reads a requirement's tests from its tag in the test folders, never from a list design wrote); amended 2026-12-13 (ADR-078: templates name stages; roles gone); amended 2026-12-12 (audit C1, ADR-077: loops end by the records).
amended 2026-07-03 (#1218, ADR-046 — Level-1 SPEC-tag-presence shifts LEFT to a PRE-build
`design-gate`; this post-build acceptance-gate retains Level-2 negative-control/tautology +
Level-3 reachability, which cannot shift left — they need a built assertion + baseline-vs-HEAD);
amended 2026-10-11 (Level 3 puts back every changed code file, not only the named WIRING file);
amended 2026-10-30 (#2429: a TESTFILE is never a WIRING file; the put-back target stays put back)
**Related:** ADR-031 (behavioral acceptance contract), ADR-013 (canonical stage list),
ADR-020 (inter-stage data contract / optional inputs), ADR-022 (test-assessment),
ADR-030 (scope governance), ADR-042 (plug-and-play stage resolution),
ADR-046 (design-verify shift-left)
**Issue:** #922 (843-F). Surfaced by the dogfood of #844.

## Amendment (2026-07-01) — generic role, method-named plugin, declarative preconditions

The gate is split into a **generic slot** and a **named strategy**:

- **Role `acceptance_gate`** — the generic slot: "verify a design's acceptance
  contract." Template stage id stays `acceptance-gate` (an ADR-013 canonical
  leaf, unchanged); it binds `roles: [acceptance_gate]`.
- **Plugin `spec-acceptance`** — the method: the SPEC-block negative-control +
  wiring-reachability strategy described below. The plugin dir/manifest id was
  renamed `acceptance-gate → spec-acceptance` (method-named). Role-then-id
  resolution (ADR-042) dispatches the stage to it, so a different repo may bind
  a *different* plugin to `acceptance_gate` without adopting SPEC. The result
  artifact keeps its slot-scoped name `acceptance-gate-result.json` (readers
  resolve it via `provides.artifact_type`, not a literal).
- **Declarative `preconditions`** (manifest, machine-readable) generalize the
  old "no-op when the acceptance block is absent" (§4). When any precondition is
  unmet the gate no-ops (`verdict=pass`, `reason=precondition_unmet`,
  `precondition=<id>`): (1) `design_acceptance_block` present, (2)
  `merge_base_resolvable`, (3) `tagged_testfiles` — the block declares a
  contract to check. These gate **applicability**, not correctness: a
  declared-but-missing TESTFILE or a malformed block is still a genuine
  violation (teeth preserved), not a no-op.

## Context

ADR-031 introduced the behavioral acceptance contract: `design` emits an
```` ```acceptance ```` block of `SPEC:` lines + `TESTFILES:`, writes failing
stubs, `build` makes them pass, and `test_assessment` judges whether each SPEC
holds. But ADR-031 explicitly left the teeth as **convention, not tooling**
("*Design writes failing tests … enforced by convention, not by tooling*";
"*Don't-weaken charter … enforced by process, not automation*").

The hole: nothing links an individual SPEC to an assertion that would **fail
without the implementation**. A SPEC passes if its TESTFILES are merely green
and the (LLM) `test_assessment` believes the prose — it "passes on LLM grounding
alone."

**Live proof — #844.** The regression test
`tests/unit/cycle-g2-cross-iter-timeout-test.sh` went green **even with the
implementation's seeding loop deleted** (its abandon assertions used
`MOCK_PLAN="build:timeout"`, hitting the within-run threshold regardless of the
feature). `test_assessment` returned `pass`; the headline behavior was never
actually exercised. A tautological test the contract could not detect.

## Decision

Add a mechanical, **non-LLM** `acceptance-gate` stage (a canonical leaf stage,
ADR-013 amendment) that gives the contract teeth in two levels.

### 1. Stable SPEC ids + assertion tagging

`SPEC:` lines gain stable ids: `SPEC-1:`, `SPEC-2:`, … (permanent across
iterations). Each backing assertion must carry its id in the assert **label**,
e.g. `assert_eq "[SPEC-2] carry-over count" exp act`. (`acceptance-block.sh`
keeps parsing legacy bare `SPEC:` lines for back-compat; only `SPEC-n:` lines
carry an id the gate enforces.)

### 2. Level 1 — tag-presence (cheap, fail-fast)

`acceptance-coverage.sh`: every `SPEC-n` must have ≥1 `[SPEC-n]`-tagged
assertion across the declared TESTFILES. A SPEC with none fails the gate
(`acceptance.gate.untagged_spec`).

### 3. Level 2 — baseline negative control (the real teeth)

`acceptance-negctl.sh`: each `SPEC-n`'s tagged TESTFILE must **fail at the
merge-base baseline and pass at HEAD**. Mechanism: a detached `git worktree` at
the merge-base with the default branch (resolved by the shared
`scripts/lib/merge-base.sh`, the same basis review uses, #896), with the TESTFILE
overlaid from HEAD (implementation reverted, test current). A valid control ⇔
`rc_baseline != 0 AND rc_head == 0`. A SPEC whose tagged test passes at baseline
is **tautological** and is rejected (`acceptance.gate.tautology`); a stub that
never passes is rejected (`not_passing_at_head`). Granularity is per-TESTFILE;
author one SPEC per assertion for precise attribution.

When the merge-base equals HEAD (no implementation delta) the control is
skipped, not failed (`NEGCTL SKIP <spec_id> no_impl_delta`, one line per declared
SPEC — see the #1715 amendment).

### 4. Composability — declarative preconditions, no-op when unmet

The gate declares the design/acceptance artifact as an **optional input**
(`required: false`, ADR-020 convention) and a machine-readable `preconditions`
block (see the 2026-07-01 amendment). When any precondition is unmet — no
acceptance block, unresolvable merge-base, or a placeholder block with nothing
to check — it is a **no-op pass** (`acceptance.gate.skipped`,
`reason=precondition_unmet`), so it drops cleanly into any template (including
repos that do not use SPEC) and is omittable from any other — honoring stage
independence.

### 5. Placement

In the standard template the gate runs inside `build_review_cycle` immediately after
`build_test_cycle`, before the CQ stages — a broken acceptance contract fails
fast. Because it is its own stage it does **not** depend on `test_assessment`
changes (#867).

## Consequences

- The #844 defect class (green-but-inert tautological tests) is now caught
  mechanically, not left to LLM judgment.
- `design`/`build` prompts are updated to emit `SPEC-n:` ids and `[SPEC-n]`
  tags. Anti-patterns (tautological tag, logic-in-helper, multi-SPEC-per-label,
  unconditional mocks) are stated in the prompts.
- ADR-031's "convention / process" clauses for test-first enforcement and the
  don't-weaken charter are **superseded** by this mechanical gate.
- New events registered in `config/event-schema.json`:
  `acceptance.gate.{start,complete,skipped,untagged_spec,tautology,baseline_resolve_failed,worktree_failed}`.
- ADR-013 grows by one canonical leaf stage (`acceptance-gate`), 16 → 17.

## Implementation Notes

- **Libraries** (`scripts/lib/`): `acceptance-coverage.sh` (Level 1 tag-presence),
  `acceptance-negctl.sh` (Level 2 negative control), and `merge-base.sh`
  (`zbuild_resolve_merge_base`, extracted from review's private resolver so the
  gate does not source the review plugin). SPEC-id parsing + `acceptance_list_spec_ids`
  / `acceptance_list_testfiles` live in the existing `acceptance-block.sh`.
- **Negative-control mechanism**: a detached `git worktree add --detach <merge-base>`
  with each declared TESTFILE overlaid via `git show HEAD:<path>`; the test runs
  with `ZBUILD_TEST_QUIET` unset and a hard timeout (`ZBUILD_NEGCTL_TIMEOUT`,
  default 60s). The validity test is rc-based at the file level: `rc_baseline != 0
  && rc_head == 0`. The worktree is removed via a `RETURN` trap.
- **Plugin** (`plugins/agent/spec-acceptance/`, role `acceptance_gate`; renamed
  from `acceptance-gate` per the 2026-07-01 amendment): `kind: agent`, modeled on
  `cq-preflight`; writes `acceptance-gate-result.json` (`{"verdict","failures"}`),
  returns rc=1 on fail (picked up mechanically by `runner_read_stage_verdict`'s
  `*` branch — no `verdict.sh` change). `design` is declared `required: false`.
- **Wiring**: `build_review_cycle.flow` (after `build_test_cycle`), `_ZBUILD_CANONICAL_STAGES`
  (template.sh, 16→17), `_LC_STAGE_IDS_TO_CHECK` (lint-contract.sh), the test roster
  (`_ZBUILD_STANDARD_ROSTER` + `register_standard_pipeline_stubs`, #921), ADR-013,
  and the event schema.
- **Adding a stage cost (ABS-1)**: this change touched ~14 roster/position/count
  test sites despite #921's single-source helper, because the remaining sites are
  intentional tripwires and custom-body tests. Future stage additions should reuse
  `register_standard_pipeline_stubs` wherever a test only needs a pass-through roster.

## Limitations / future work

- Per-TESTFILE granularity: a file mixing a load-bearing and a tautological SPEC
  is judged load-bearing. The prompt mandates one SPEC per assertion to mitigate.
- The review-side coverage complement (downgrade `approve` when a SPEC's test is
  untouched in the diff) is tracked separately (843-H / #923).

## Amendment (#951, 2026-06-18) — closing the coverage-gap loop to build

The gate runs as a `build_review_cycle` member after `build_test_cycle` and before
`review`, writing `acceptance-gate-result.json` (`failures[]`) and coercing review's
verdict on a coverage gap. But that finding reached build only one outer iteration
late, as prose in `review_md` — so a correct, review-approved build could exhaust
the cycle budget on a missing `[SPEC-n]` tag (#863 dogfood run 20260618181546-49266).
#951 closes the loop:

- The gate's `failures[]` — the `untagged_spec:<id>` entries ONLY — is fed back to
  build as a structured `prior_acceptance_feedback` input via a SECOND
  `build_review_cycle` feedback edge (`acceptance-gate.gate_result →
  build.prior_acceptance_feedback`). Build injects an `## ACCEPTANCE COVERAGE GAPS`
  block enumerating the exact untagged ids, authoritative over review prose; adding a
  missing `[SPEC-n]` label is explicitly permitted (NOT "weakening").
- Build's prompt ALSO proactively enumerates every design SPEC id
  (`acceptance_list_spec_ids`) with a tag-all/self-verify mandate (only CHANGE SPECs
  must fail at baseline; GUARD SPECs are tagged but not contorted), so the gate is a
  backstop, not the first signal.
- Only `untagged_spec` failures are surfaced to build. A `tautology:<id>` failure (a
  no-change GUARD SPEC the negative control rejects) is NOT actionable by build — the
  change-vs-guard classification that exempts guards from the negative control is
  design-side (folded into #913). *(Since ADR-069 the classification is a requirement
  status — `[code]`, `[no-code]`, `[done]` — and design-gate C3 checks it.)* `negctl_error`/`worktree_failed` (infra) are never
  surfaced as build-actionable.

## Amendment (#956, 2026-06-19) — Level 3: reachability (the wiring negative control)

Level 2 reverts the *implementation* and requires a SPEC test to fail — proving the
code does real work. It cannot prove the code is *reached by the production path*: a
new library implemented but never wired into the live dispatch still passes, because
the SPEC test exercises it directly. This is the "green but inert" class (#845 plateau
detector never wired into `standard.yaml`; #913 live-flow post-condition gated on a
token authors never emitted).

Level 3 is the **dual of the Level-2 negative control** — an integration-level ablation
that reverts the *wiring* instead of the implementation:

- **`WIRING:` declaration** in the ```acceptance block names the separable file(s) that
  activate the behavior in the live path (a `config/templates/*.yaml` flow entry, a
  dispatch/registration file), one repo-relative path per line. `WIRING: none` is an
  explicit pure-utility exemption (recorded via `acceptance.gate.wiring_exempt`, never a
  silent skip). Parsed by `acceptance_list_wiring` (`plugins/agent/design/lib/reader-contract.sh`), which reads the list as any `KEY:` list (`WIRING: <path>`, or `WIRING:` with `- <path>` items or bare path lines; #2647, ADR-069 §1);
  absolute / `..` paths are rejected by the path-traversal guard.
- **`acceptance-reachability.sh`** creates a detached worktree at the merge-base, overlays
  every changed file from HEAD EXCEPT the WIRING target (leaving the wiring at baseline),
  re-runs the declared TESTFILES, and requires ≥1 to flip pass→fail. No flip →
  `REACHABILITY FAIL inert_wiring <target>`.
  **Amended 2026-09-16 (#2109):** the flip is judged per `[SPEC-n]` line (the #1969 rule
  negctl applies), file rc only where the captures carry no verdict — and "no flip" is
  no longer one word. A TESTFILE red at HEAD is
  `REACHABILITY FAIL not_passing_at_head <target> <tf>` (build's defect, the same class
  negctl reports per SPEC; recoverable, escalates on iter≥2 per #2097); a run the harness
  could not execute (rc 126/127) is `REACHABILITY ERROR harness:<target> <tf>` (advisory,
  never a flip or a violation); a roster with no declared TESTFILE on disk is
  `REACHABILITY FAIL no_testfiles <target>` (recoverable). `inert_wiring` is reserved for
  the case it names: every TESTFILE green at HEAD and none flips. On #1841 the old label
  sent a plain build defect (an unimplemented SPEC) to design as `fault: specification`.
- **Amended 2026-09-16 (#2110):** each TESTFILE is executed at most **once per side per
  gate pass** — once at the merge-base and once at HEAD (and once per reverted WIRING target)
  — and every SPEC bound to it is judged from those captures; the per-SPEC
  `negctl-<spec>.log` sections are replayed from the memo. It used to run the whole file
  twice PER SPEC: 18 SPECs on one 129s file = 38 executions, 68 minutes per pass (#1840).
  The per-run bound is `max(negctl_timeout_s, 3× the file's time as MEASURED by the test
  stage)` clamped to the test stage's own per-file ceiling (`ZBUILD_TEST_FILE_TIMEOUT`, 480s);
  the measurement reaches the gate as the declared optional input `test_timing`
  (`test-timing.log`), never a rebuilt path. `acceptance.gate.file_timeout` records the
  bound and its source per TESTFILE.
- The gate runs Level 3 only after Levels 1+2 pass (composability); a `WIRING`-less block
  is a no-op. An `inert_wiring:<target>` failure is a **hard** gate failure (verdict=fail,
  `acceptance.gate.inert_wiring` emitted), coercing review like every other gate failure.
  Granularity is per-file; an in-file default must be extracted to a separable WIRING
  target (region-level `path:anchor` revert is deferred).

> **Superseded 2026-08-12 (#1768, ADR-057 §5).** The self-hosting note below is **no longer
> true** and is retained for history. It says a grammar-extending change must be hand-landed
> because the contract reader is pinned to the install. **#1783 removed that constraint** —
> `_runner_refresh_contract_snapshot` carries no once-guard precisely so the snapshot tracks
> the tree as build changes it (`core/pipeline/runner.sh:996-999`: *"#963's guard implemented
> the opposite property … which is exactly what makes a dogfood of a grammar change
> unlandable"*). Such a change **is** dogfoodable; it is also **self-grading**, which ADR-057
> gate 2 treats as `By-hand` by default rather than as forbidden, with the engine emitting
> `_RUNNER_SELF_GRADE_REASON` once per run so the condition is visible.
>
> **Amended 2026-10-09 (#2351, ADR-057 §2):** gate 2 is retired. A self-grading change is `Dogfood`;
> the engine still reports that the run graded itself.

**Self-hosting note:** because Level 3 (and the `WIRING:` grammar) extends what the gate
reads from `design.md`, a dogfood that *uses* the new grammar cannot be validated by the
*installed* (pre-`WIRING`) engine in the same run — the contract reader is pinned to the
install (ADR-023) while the test runner uses the working tree. Such grammar-extending
changes are hand-landed, then installed; thereafter grammar-dependent features dogfood
normally. Build-side consumption of `inert_wiring` (so build self-corrects) is #957.

## Amendment (#1188, 2026-07-01) — timeout classification + infra failures are non-terminal

The gate is mechanical, so a false hard-fail halts the whole pipeline (rc=8) **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=failed`)** with no
recovery. Two robustness gaps caused exactly that:

1. **Timeout misclassification.** Each SPEC test runs under `timeout ${ZBUILD_NEGCTL_TIMEOUT}`
   (rc 124, or 143 when the child dies from the SIGTERM). A timeout leaves the test's true
   pass/fail *unknown*, yet the old rc-based logic folded a HEAD-run timeout into the genuine
   `not_passing_at_head` class, and a BASELINE-run timeout spuriously satisfied the valid
   control (`rc_base != 0 && rc_head == 0`) → a **false PASS**. Fix: `_negctl_run` /
   `_reachability_run` detect rc 124/143; a timeout on EITHER run is an INFRA signal that is
   never a control, a violation, or a wiring flip. It emits a distinct class
   `negctl_error:timeout:<sid>` (reachability: `reachability_error:timeout:<target>`) with a
   dedicated `acceptance.gate.negctl_timeout` / `acceptance.gate.reachability_timeout` event.

2. **Infra failures were terminal.** `_cycle_acceptance_terminal_failure` (cycle-orchestrator)
   treated every failure class except `untagged_spec:` as terminal. Now the INFRA classes
   `negctl_error:*` and `reachability_error:*` (resolve/worktree failures AND the new timeout
   class) are ALSO non-terminal — a flaky/slow sandbox must not hard-fail the pipeline as if
   the contract were violated. GENUINE violations stay terminal: `tautology`,
   `not_passing_at_head`, `inert_wiring`, `no_testfile`, `malformed_acceptance_block`.

**Configurable timeout + captured output.** `ZBUILD_NEGCTL_TIMEOUT` is an overridable per-stage
knob: templates declare `negctl_timeout_s:` on the `acceptance-gate` stage (read lazily via
`template_stage_negctl_timeout` from the loaded template source — no row-shape change); the
plugin resolves precedence **env `ZBUILD_NEGCTL_TIMEOUT` > per-stage template > 60s default**
(env wins so CI/operators can force a value) and exports it plus `ZBUILD_NEGCTL_ARTIFACT_DIR`
to the libs. Each SPEC / WIRING run now appends its combined output to a size-bounded
(`64 KiB`) `artifacts/negctl-<sid>.log` / `artifacts/reachability-<target>.log` so a failed
control is diagnosable instead of silently `>/dev/null`.

## Amendment (Phase 2, 2026-07-01) — class→disposition mapping (the engine is now generic)

The #1188 amendment above still described the **engine** classifying the gate's failure
vocabulary (`_cycle_acceptance_terminal_failure` knew the literal class strings). That coupling
is now removed: the plugin OWNS the class→disposition mapping and writes a generic
`disposition` field into `acceptance-gate-result.json`; the cycle engine reads only that field
(see ADR-021, generic member-disposition contract). Mapping (`_ag_classify_disposition`,
precedence highest-first):

| disposition   | failure classes                                                            | engine effect                                             |
| ------------- | -------------------------------------------------------------------------- | --------------------------------------------------------- |
| `terminal`    | no_testfile, malformed_acceptance_block                                    | HALT — cycle does not converge (rc=8) **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=failed`)**, pipeline.end=failed |
| `recoverable` | untagged_spec:*, tautology:*, inert_wiring:*, not_passing_at_head:*, wiring_not_on_path:*, unclaimed_code:* (`guard_regressed:*` and the other guard classes were removed by ADR-069) | NON-terminal; build feedback loop (cycle re-iterates); wiring_not_on_path always sets route_target=design; inert_wiring and not_passing_at_head also set fault=specification on ZBUILD_CYCLE_ITER≥2 (Amendments #1711, #2097) |
| `advisory`    | negctl_error:* / reachability_error:* (only — resolve/worktree/timeout)    | NON-terminal AND non-blocking for convergence (infra flake)|
| `none`        | (verdict=pass)                                                             | n/a                                                        |

`terminal` outranks any lower class, so a genuine violation alongside an infra failure is still
terminal. The gate-aggregator (ADR-040 §2) reads the SAME field: `advisory` is excluded from
its fail set (non-blocking), while `recoverable`/`terminal`/absent stay blocking (fail-closed).

## Amendment (#1211, 2026-07-03) — nested-test stage-io isolated + concise operator summary

The Level-2 negctl and Level-3 reachability checks shell out `bash <TESTFILE>` (`_negctl_run`,
`_reachability_run`). The runner dups fd 3 to the operator terminal and exports
`ZBUILD_STAGE_IO_FD=3` so stage-io banners survive `2>/dev/null` (`core/pipeline/runner.sh`, the
fd-3 contract). Those two sandbox runners redirected only fd 1+2 into the diagnostic logfile,
leaving **fd 3 and `ZBUILD_STAGE_IO_FD=3` inherited untouched** — so a nested TESTFILE that drives
real plugins (review / security-lens / test_assessment mocks) had their stage-io banners escape
straight to the operator terminal, bypassing the sandbox capture and repeating once per
baseline/HEAD run × SPEC/WIRING target. Observed in the #944 dogfood (run 20260703154556): dozens
of raw `# Review … Verdict:` fixtures, full security-lens prompts, and `_empty lens result_` lines
flooding the terminal.

Fix (two parts, both repo-agnostic — fd handling + verdict strings carry no plugin/language/path
assumptions):

1. **Close the fd-3 escape.** Both sandbox runners now `unset ZBUILD_STAGE_IO_FD` (nested banners
   fall back to fd 2, already captured by `2>&1`) and redirect/close fd 3 (`3>>"$logfile"` when a
   diagnostic log is configured, else `3>&-`). Nested output is captured into the diagnostic log,
   never the terminal.
2. **Concise operator summary.** The plugin surfaces the already-computed structured verdict lines
   (`NEGCTL PASS/FAIL <spec>`, `REACHABILITY PASS/FAIL <target>`) as ONE line per SPEC and per
   WIRING target via the acceptance-gate stage's own `[file,stdout]` stage-io (`_ag_emit_operator_summary`,
   io-gated on the stage's destinations, routed to `ZBUILD_STAGE_IO_FD`). Reuses the ADR-039
   file-only-child + prose-summary pattern (the review lenses do the same).

This is the stage-io instance of the general nested-isolation gap tracked in **#1127** (ANY nested
pipeline/test execution isolating its stage-io fd from the parent). The durable, engine-wide fix is
deferred there; #1211 closes only the two acceptance-gate sandbox runners.

## Amendment (#1219, 2026-07-04) — tautology is DESIGN-ROOTED → routes back to design

> **Superseded by Amendment #1583 (below).** #1219 routed a tautology back to design on the
> premise that design authors the assertion. #1477 (commit 8f89dd1) removed design's stub-writer,
> making **build** the author of all assertion bodies — so routing tautology to design became a
> dead end (design can only edit `design.md` declarations, which are already correct). #1583 makes
> tautology **build-fixable** instead. The text below is retained for history.

The Level-2 negative control classifies a `[change]` SPEC whose tagged assertion PASSES at the
merge-base baseline as **tautological** (`tautology:<spec>`): the test asserts nothing, the classic
"green but inert" defect. The build stage is **forbidden** to fix this — ADR-036's whole point is
that build must not touch acceptance assertions (else it games the gate). The only correct fix is to
**re-author the SPEC**, which is the province of the stage that authored it: **design**.

Therefore, on a tautology failure, the acceptance-gate adds a generic scalar `route_target: "design"`
to `acceptance-gate-result.json` (verdict / disposition / rc UNCHANGED — still `fail` / `terminal` /
rc=1, which yields the `member_terminal_failure` rc=8 **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=failed`)** the route_back guard needs). The
gate-aggregator rolls a failed gate's `route_target` up into `verdict == route_design`, and
`simple.yaml`'s `build_test_cycle` route_back (ADR-045) rewinds to `design_verify_cycle` (ADR-046)
so design re-authors the assertion, reading the focused `design-feedback.md` the aggregator wrote.

**Design-rooted vs build-fixable.** ONLY `tautology` is design-rooted. The other classes set NO
`route_target` on the first attempt: `not_passing_at_head` (fix the impl or the assertion —
recoverable since Amendment #2097), `no_testfile` / `untagged_spec` (add the tagged assertion —
recoverable, fed to build via the #951 edge), `inert_wiring` (make the WIRING load-bearing),
`malformed_acceptance_block` (terminal). The plugin-vocabulary → generic-field (`route_target`)
mapping lives ENTIRELY in the acceptance-gate plugin (ADR-021: the engine and the aggregator know
no acceptance-gate failure vocabulary).

## Amendment (#1265, 2026-07-06) — `no_impl_delta` SKIP is legit ONLY as a clean `empty_diff` resting point

The acceptance-gate negative-control + reachability checks `SKIP` with `no_impl_delta` when there is no committed diff to judge (`base_sha == head_sha`, 0 commits ahead). That SKIP is correct for a genuine **nothing-to-do** convergence — a build that reached `LOOP_COMPLETE` with an empty diff and green gates (`verdict=empty_diff`, `#1208`/`#895`). It is a **false pass** when the branch is empty for the WRONG reason: a `scope_violation` discarded the whole diff (`#1214` dogfood), so `npm test` passed on the *uncommitted* tree, the gate SKIPped, the gate-aggregator passed, and the cycle **converged on nothing** — sailing to a confusing `pr`-stage abort (`No commits between main and branch`) ~38 min later.

- **0-commit + build verdict ≠ `empty_diff` is NOT a resting point.** The cycle orchestrator adds a `no_committed_changes` guard (see ADR-021 amendment): a convergence that would fire with 0 commits ahead of the intake baseline AND `build.verdict != empty_diff` is suppressed and terminated (`no_committed_changes`, rc=5, blocked-class → halts before review/`pr`), unless a governed scope grant is pending (`#870`/`#840` — the next iter commits).
- **The `empty_diff` resting point is EXEMPT.** A true clean `empty_diff` converge with 0 real commits genuinely has nothing to ship; the `no_impl_delta` SKIP and convergence both remain correct. No `#1208`/`#895` regression.
- **`pr`-stage backstop.** `pr-open` resolves the merge-base and refuses (`plugin.run.error reason=no_committed_changes`, rc=2) BEFORE push + `gh pr create` when 0 commits ahead — belt-and-suspenders for non-cycle paths and the confusing `gh` error.


## Amendment (#1583, 2026-07-23) — tautology is BUILD-FIXABLE → routes to build with enriched diagnosis

**Supersedes the routing decision of Amendment #1219.** #1219 routed a `tautology` failure back to
**design** on the premise that design authored the assertion and build was forbidden to touch it.
That premise no longer holds: **#1477 (commit 8f89dd1) removed design's stub-writer**, so the
**build** stage now authors every test assertion body, and `design.md` carries only the acceptance
*declarations* (SPEC ids + TESTFILES bindings). Routing a tautology to design became a **deadlock** —
design can only re-emit its (already-correct) declarations, build is forbidden to touch the
assertion, so neither stage can fix it and the `build_test_cycle` route-back budget exhausts to
`rc=8`. Live evidence: issue #1576 failed this way three times (~8h) with a byte-identical
re-authored acceptance block each pass.

Decision: **a tautology is build-fixable.** Re-authoring a *false* assertion into a genuine one is
orthogonal to the don't-weaken charter (which forbids relaxing a *real* requirement). Concretely:

- The acceptance-gate **no longer sets `route_target: "design"`** for a tautology
  (`plugins/agent/spec-acceptance/plugin.sh`). Tautology stays a terminal failure but flows through
  the existing `gate_feedback -> build` edge and re-iterates inside `build_test_cycle`.
- **Build is told, precisely, what to fix.** Build reads the flagged `tautology:<id>` ids
  (`_build_read_tautology_ids`) and its prompt gains a `## TAUTOLOGICAL ASSERTIONS` section
  instructing it to re-author each so the tagged assertion FAILS at the merge-base baseline
  (reverting the change's WIRING file must break it), with the per-SPEC negctl diagnosis.
- **Build's charter is relaxed for flagged tautologies only.** A gate-flagged tautological SPEC is
  explicitly re-authorable; every other acceptance assertion remains protected by the don't-weaken rule.
- **No gaming, by construction.** The mechanical negative-control (Level 2 above) re-runs on the next
  iteration and rejects a still-tautological result; the cycle budget applies (`max_iterations` -> `rc=8`) **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=failed`)**.

The generic `route_target` carrier + the `build_test_cycle` `route_back` edge are **retained but
dormant** (no failure class currently sets `route_target`), ready for any genuinely design-rooted
class a future ADR might introduce.


## Amendment (#1585, 2026-07-24) — tautology (and inert_wiring) disposition is RECOVERABLE, not terminal

**Completes #1583.** #1583 stopped routing a tautology to design (removed `route_target: "design"`),
but left its **disposition** as `terminal` — and a `terminal` disposition HALTS the `build_test_cycle`
(`member_terminal_failure`, `rc=8`) **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=failed`)** at iteration 1, so build never re-iterates. Net effect of #1583
alone: the failure mode changed from "deadlock via design" to "immediate terminal halt" — build still
could not fix it. Live evidence: #1576 re-run (30088647752) — `acceptance-gate-result.json` had
`route_target: null` (the #1583 fix working) but `disposition: terminal`, ending the cycle at iter 1/5.

Fix: `_ag_classify_disposition` classifies `tautology:*` **and** `inert_wiring:*` as **`recoverable`**
(joining `untagged_spec:*`). Both are the same "weak test" symptom — a `[change]` assertion that passes
at the merge-base baseline / a WIRING file whose revert breaks no test — that BUILD fixes by
re-authoring the assertion so it exercises the change (which resolves both at once). A `recoverable`
disposition makes the `build_test_cycle` re-iterate, feeding build the flagged ids (#1583). The
mechanical negative-control re-verifies each iteration and `max_iterations` bounds it, so an un-fixable
case exhausts the budget and terminates cleanly. A genuinely terminal class (e.g.
`malformed_acceptance_block` — design-authored, build cannot fix) still OUTRANKS recoverable and halts.

## Amendment (#1660, 2026-08-01) — the bound only binds if it escalates to KILL

The #1188 amendment above says each SPEC test runs "under `timeout ${ZBUILD_NEGCTL_TIMEOUT}`" and
enumerates rc 124/143. That description was accurate and the mechanism was still unsound: plain
`timeout` sends **TERM only**, so a child that traps or ignores TERM outruns its bound entirely.

This is not hypothetical for *this* gate specifically. The negative control runs the declared TESTFILE
at the **merge-base**, where the defect under test is present by construction — so any issue whose
subject is signal handling has a baseline that can defeat the gate's own TERM. #1611 was exactly that
(a test harness whose TERM trap cleaned up and fell through), and it hung run `20260731204401-66454`
for 9h22m.

`_negctl_run` / `_reachability_run` / `run-tests.sh` now bound each run with `-k <grace>`
(`ZBUILD_NEGCTL_KILL_GRACE` / `ZBUILD_TEST_KILL_GRACE`, default 10s), escalating to SIGKILL after the
grace. Worst-case per-run wall clock becomes `timeout + grace`.

Two things make that safe, and both are load-bearing:

- **rc 137 joins 124/143 as an infrastructure timeout.** Adding `-k` *without* this would be worse
  than the hang it replaces: the escalated exit would fall through to the ordinary control comparison
  and be reported as `tautology` / `not_passing_at_head` — a silently wrong verdict condemning a
  correct change. A hang at least announces itself. (rc 137 is also an external OOM kill; both mean
  the run's true pass/fail is unknown, which is the same INFRA disposition either way.)
- **`-k` support is probed, not assumed.** A `timeout` lacking the flag exits 125 on it, which is
  likewise not a timeout rc — every bounded run would be condemned rather than run. Support is
  verified once per process; a binary without it degrades to the old TERM-only bound.

Both gates build the bound through one helper, `_acceptance_timeout_prefix` (`acceptance-block.sh`; since #1752 `scripts/lib/timeout-cmd.sh`, see below),
which also resolves `gtimeout` — previously only `run-tests.sh` did, leaving the acceptance gates
effectively unbounded on a macOS host with GNU coreutils but no POSIX `timeout`.

## Amendment (#1686, 2026-08-03) — wiring_not_on_path: distinct class + first live route_target activation

**Problem.** When a declared WIRING target was absent from `git diff --name-only` (the file exists but
was not touched by this commit), `acceptance_reachability_check` still ran the full worktree flip-
detection. Since the target was never changed, baseline == HEAD for it, so no testfile could flip and
the result was `REACHABILITY FAIL inert_wiring`. That is the wrong class: `inert_wiring` means the
target IS in the diff but the suite fails to exercise it (a build-fixable test gap); here the author
named a file unrelated to this commit, which only design can correct.

**Fix.**

1. **`scripts/lib/acceptance-reachability.sh`** — before creating each target's worktree, check
   whether the target appears in `changed_files` (leading `./` normalised on both sides). If absent,
   emit `REACHABILITY FAIL wiring_not_on_path <target>`, set `rc=1`, and `continue`, skipping the
   expensive revert run. An empty `changed_files` with `head != base` means the `git diff` call
   failed (shallow clone, unresolvable base) and fails closed as `REACHABILITY ERROR diff_failed` —
   without that guard every target would read as off-diff and rewind every run to design.

2. **`plugins/agent/spec-acceptance/plugin.sh`** — parse the new line in the Level-3 loop;
   accumulate `wiring_not_on_path:<target>` in `failures[]`; emit
   `acceptance.gate.wiring_not_on_path`. Classify `wiring_not_on_path:*` as **`recoverable`**
   (same row as `inert_wiring:*` and `tautology:*`). After classifying, scan `failures[]` for
   `wiring_not_on_path:*` and set `route_target="design"` — the **first live activation** of the
   dormant carrier that #1583 retained. The gate-aggregator rolls this up to `verdict=route_design`,
   and `simple.yaml`'s `route_back` clause rewinds to `design_verify_cycle`.

3. **`config/event-schema.json`** — registers `acceptance.gate.wiring_not_on_path`.

**Why recoverable, not terminal?** `wiring_not_on_path` is design-rooted (only the design stage can
correct the WIRING declaration), but it must be `recoverable` for the route_back to fire: a `terminal`
disposition halts the `build_test_cycle` with `member_terminal_failure` (rc=8) **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=failed`)** BEFORE the
gate-aggregator can read `route_target` and emit `route_design`. `recoverable` lets the aggregator
run, read `route_target=design`, and produce `verdict=route_design` — which the cycle runner's
`route_back` guard matches, rewinding to `design_verify_cycle`. The cycle budget (`max_iterations`)
bounds the rewind depth.

The #1664 shape (a WIRING target that is in the diff but structurally untestable by any shell
testfile) is closed by Amendment #1711 below.

## Amendment (#1684, 2026-08-04) — the summary states what each SPEC claims and what was asserted, and it persists

The concise operator summary above (#1211) reports a verdict per SPEC id and nothing about *what was
tested*. `NEGCTL PASS SPEC-2` asserts that some tagged assertion failed at the baseline and passes at
HEAD — not that the assertion has anything to do with what SPEC-2 claims. On run
`20260801225757-5482` it did not: design's `SPEC-2[change]` described a SIGTERM trap path, build
tagged an unrelated "killed tier prints ABORTED" assertion with the same id, and every mechanical
check was satisfied while the riskiest code in the change shipped with zero coverage.

That gap is not mechanically decidable in general (see #1670, #1675, #1691 for the cases where it
partly is). This amendment makes it **visible** instead, and costs one rendering change plus one
artifact write.

**1. Each per-SPEC line carries the design's claim and the asserted label, on their own lines.**

```
NEGCTL PASS SPEC-2
      design : SIGTERM to the --tier all orchestrator … exits non-zero (INT/TERM trap path)
      asserts: assert_eq "[SPEC-2] killed mutation tier → 'mutation: ABORTED' on stderr" …
```

The verdict token remains the leading content of its own line, so existing parsers and the
one-line-per-SPEC count are unaffected. Both strings are truncated at 100 chars with `…` — the
earlier 60 cut away the clause that distinguishes one SPEC from another, which is the only reason to
print it. Absent values render as `<no description>` / `<none found>`, never as a blank gap.

**2. The label is the first line that INVOKES an assertion helper, not the first textual match.**
These testfiles routinely carry `[SPEC-n]` as fixture text — tests-of-the-gate write sandbox repos
whose bodies contain tags. Taking the first match reported a label that was never asserted, which is
worse than reporting nothing because it reads as confirmation. Two passes: assertion-shaped lines
across all declared testfiles first, any tagged line only as fallback.

*Residual:* SPEC ids are file-global, so a testfile carrying the same id for a **different** design's
SPEC can still win pass 1. Not solvable without per-design id namespacing — tracked in #1691.

**3. The summary is written to `artifacts/acceptance-summary.txt`.** `_ag_emit_operator_summary`
writes to a terminal fd and is io-gated on the stage having a `stdout` destination: on a file-only
install it produces nothing, and when it does fire it survives only as long as the scrollback. The
review lenses and any post-hoc audit of a finished run read artifacts. Without the file the
design-vs-assertion pairing is visible to nobody once the run ends — which is precisely when someone
goes looking for why a green run shipped an untested requirement.

## Amendment (#1670, 2026-08-04) — guard SPECs: inverted baseline check replaces SKIP

> **Superseded by ADR-069 (#2304 part B, 2026-10-05).** `[guard]` and every guard path are gone: a done requirement (`[done]`, which the old `[guard]` reads as) and a no-code one are not run against the old code at all (`NEGCTL SKIP <id> already_done | no_code`). The text below is kept as history.

**Problem.** `[guard]` SPECs were verified by one thing only: an assertion carrying the label exists.
The negative control was skipped outright (`NEGCTL SKIP guard_spec`), so nothing connected the SPEC's
English text to what its assertion actually asserted. Run `20260801085257-41853` shipped the exact
inversion this permits: design wrote *"`cleanup` without `--worktrees` does **not** reclaim
worktrees"*, build implemented the opposite and tagged an assertion agreeing with its own
implementation. All eight gate checks passed, 552 tests were green, six review lenses missed it.

**Decision.** An invariant holds at the merge-base *by definition*. So run the same baseline harness
`[change]` SPECs already use and flip the expectation, rather than skipping:

| SPEC class | expectation at the merge-base |
|---|---|
| `[change]` | the tagged assertion must **FAIL** there |
| `[guard]`  | the tagged assertion must **PASS** there |

A guard assertion that fails at baseline is not a guard — it is a mislabelled `[change]`, or an
assertion inverted relative to its own SPEC text. Both are what the gate exists to catch.

**Emission** (SPEC id leads every token, as on the `[change]` lines, so the #1684 summary enrichment
and the plugin's generic `NEGCTL FAIL <spec_id> <reason>` parser need no special-casing):

- `NEGCTL PASS <spec_id> guard_spec` — invariant holds at baseline → gate OK
- `NEGCTL FAIL <spec_id> guard_regressed` — fails at baseline → gate fails
- `NEGCTL ERROR timeout:<spec_id>` / `harness:<spec_id>` — advisory, non-blocking
- `NEGCTL SKIP <spec_id> guard_untested` — no tagged assertion → nothing to measure

**Two failure modes are NOT violations, and conflating them would make guards unlandable.**

*The baseline run never reached an assertion.* A guard whose test depends on something the change
introduces cannot execute at the merge-base, and its rc is then evidence of nothing. Two
repo-agnostic signals separate this from a real assertion failure: a `bash -n` preflight on the
baseline copy (unparseable there), and the POSIX "could not execute" rc classes 126/127. Both yield
`NEGCTL ERROR harness:<spec_id>` → advisory. The check is skipped when a custom
`ZBUILD_ACCEPTANCE_RUN_CMD` is configured (#1478), so non-bash runners behave as before.

*The guard carries no tagged assertion.* #1255 exempts `[guard]` SPECs from the design-gate's
tag-coverage rule, so an untagged guard is **legal input here**. Failing it would deadlock the
pipeline outright: the design-gate admits the design, this gate halts the cycle, and no rewind edge
exists for the class. It skips, exactly as before this amendment. The residual — a guard nobody wrote
an assertion for is unverified — is the tradeoff #1255 already accepted, tracked in #1683.

**Disposition is `recoverable`, not terminal.** A guard assertion that contradicts its SPEC is the
same "weak test" symptom as tautology, and #1583 settled that class: route it to build with the
negctl diagnosis and let build re-author the assertion (build has owned assertion bodies since
#1477). Terminal would strand it — there is no `route_target` for this class, so the run could only
die at `max_iterations`.

**Backward compatibility.** The `NEGCTL SKIP` reason tokens `no_impl_delta` and `no_prod_delta` are
unchanged (their *line shape* changed in the #1715 amendment below, which landed after this one).
`NEGCTL SKIP guard_spec` is no longer emitted; its enrichment arm in the plugin is removed
with it (noted on #1715, which documents that surface).

## Amendment (#1715, 2026-08-05) — whole-run skips name their SPECs; timeout lines are enriched

**Problem.** #1684 gave every `NEGCTL PASS|FAIL|SKIP <spec_id>` line the design's SPEC text and the
label of the assertion that ran. Two emission paths carried a SPEC id, or should have, and still
rendered bare:

1. `NEGCTL ERROR timeout:<spec_id>` names its SPEC inside the detail token, after a colon rather than
   as a standalone word, so the enrichment regex never captured it. A SPEC whose negative control
   *timed out* is the one case where the gate could form no opinion at all — and it was the one case
   that printed nothing but an id.
2. `NEGCTL SKIP no_impl_delta` / `no_prod_delta` were emitted once for the whole run, before the
   per-SPEC loop, naming no SPEC. On any test-only diff the entire contract summary was one line, and
   the roster of SPECs that went unverified was invisible.

The skip reasons are legitimate; the point is not to fail them. *"We verified nothing"* and *"we
verified nothing, and here is the list of what we did not verify"* are different operator messages,
and only the second is actionable.

**Decision.**

- Whole-run skips emit one `NEGCTL SKIP <spec_id> <reason>` per declared SPEC. The reason is
  run-wide; the roster is not. SPEC-id-first matches the convention the #1670 amendment above already
  adopted for `guard_untested` / `guard_regressed`, so the #1684 enrichment regex matches with no new
  branch and the classifier's existing `NEGCTL SKIP *` no-op arm is unchanged.
- **The bare `NEGCTL SKIP <reason>` line is retained as a fallback** when the SPEC roster cannot be
  read. Emitting nothing would turn the skip into silence, which reads identically to the check never
  having run — a strictly worse signal than the bare line this amendment replaces.
- Enrichment gains one arm for `^NEGCTL ERROR timeout:(SPEC-[0-9]+)`, extracting the id from the
  detail token.

Both are rendering changes: the gate `verdict` and `failures[]` are unaffected in all three cases.

**Not covered.** `REACHABILITY SKIP no_impl_delta` (Level 3) still emits one bare line naming no
WIRING target — the same defect at the other level. Tracked separately.
## Amendment (#1711, 2026-08-05) — inert_wiring iter≥2 escalation: second-measurement closes the #1664 shape

**Problem.** Amendment #1686 separates *"WIRING target not in this change's diff"*
(`wiring_not_on_path` → routes immediately to design) from *"WIRING target in diff but no test
flips"* (`inert_wiring` → recoverable, build-fixable). It does **not** separate
*"untested but testable"* from *"untestable"*. #1664 (run `20260801225808-15285`) is the latter: a
CI-config change declared `WIRING: .github/workflows/test.yml`, which **was** in PR #1680's diff
(`+9/-2`), so it lands on `inert_wiring` — build-fixable — even though no shell testfile can load
workflow YAML. Build exhausted `max_iterations` writing static greps that the issue had explicitly
forbidden.

**Two static predicates were considered and rejected.**

1. *File-extension heuristic* — reject YAML/JSON paths as non-sourceable. Encodes target-language
   knowledge ADR-049 forbids; a `.yaml` test harness is a legal TESTFILE.
2. *Load-attempt probe* — `source` or `bash -n` each WIRING target before the revert loop. A shell
   that cannot parse the target would report an error; the gate would classify it differently.
   Rejected: this is still target-knowledge (assumes bash is the only runner) and breaks the
   `ZBUILD_ACCEPTANCE_RUN_CMD` seam.
3. *Target not in this change's diff* — treat a WIRING target absent from the diff as unfixable by
   build. Rejected because it does not fire on the motivating case at all: PR #1680 changed
   `.github/workflows/test.yml` (`+9/-2`), so the #1664 target **is** in the diff and still lands on
   `inert_wiring`. This predicate is already implemented, correctly, as the separate
   `wiring_not_on_path` class (Amendment #1686) — a narrower design error, not this one.
4. *No declared TESTFILE references the target* — the prescription in #1686's original body, built as
   PR #1697. Rejected by execution: it breaks R2 in
   `tests/integration/acceptance-gate-reachability-test.sh`, the #956 guard, where `inert-wiring.sh`
   is a bash stub no test references. A testfile *could* source it, so `inert_wiring` (build-fixable)
   is the correct verdict there. R2 and the #1664 shape are statically identical — "a file in the
   repo that no test mentions" — so any predicate that routes one routes both.

Predicates 3 and 4 are recorded here because each was attempted and shipped as a non-fix; they should
not be re-attempted. They fail in opposite directions on the two cases, which is the tell that the
distinction is not statically recoverable at all.

No static predicate at design time separates *"untested because build hasn't written the assertion
yet"* from *"untested because the target is structurally unloadable"*; they are byte-identical to any
inspection of the repository.

**Decision — second measurement rather than a better guess.** Separate the cases by observation, not
prediction: let `inert_wiring` stand on the first iteration so build gets a genuine attempt. If the
same target is still inert on a second (or later) iteration, build has already had its chance; design
must correct the WIRING declaration (`WIRING: none`, or a different load-bearing file).

**Mechanism.** In `plugins/agent/spec-acceptance/plugin.sh`, after the `wiring_not_on_path` scan,
add an iteration guard: when `route_target` is not already set AND `${ZBUILD_CYCLE_ITER:-1} ≥ 2`
AND any failure is `inert_wiring:*`, set `route_target="design"` and emit
`acceptance.gate.inert_wiring_escalated`. `ZBUILD_CYCLE_ITER` is exported by the cycle orchestrator
(`core/pipeline/cycle-orchestrator.sh`) — no engine or template plumbing is required.

**Disposition stays `recoverable`.** A `terminal` disposition halts `build_test_cycle` before the
gate-aggregator can read `route_target` and emit `route_design`. The same rationale governs
`wiring_not_on_path` (Amendment #1686): `recoverable` lets the aggregator run, read
`route_target=design`, and produce `verdict=route_design` — which the cycle runner's `route_back`
guard matches, rewinding to `design_verify_cycle`. The global route_back budget bounds ping-pong.

**First attempt is preserved.** iter=1 (ZBUILD_CYCLE_ITER unset or 1): `inert_wiring` is emitted
with no `route_target` — the failure is recoverable and build re-iterates normally. iter≥2: the same
still-inert target is now routed to design. This asymmetry is intentional: a build-fixable gap that
build genuinely closes in one iteration never reaches the escalation guard.

**Scope.** The escalation is implemented only for `inert_wiring:*`. The same guard pattern applies to
`tautology:*` and `untagged_spec:*` in principle, but the acceptance criteria only test
`inert_wiring`; generalisation is a follow-up if the pipeline owner wants it.

## Amendment (#1777, 2026-08-24) — the guard check runs at the design-gate too, and `guard_regressed` routes to design

> **Superseded by ADR-069 (#2304 part B, 2026-10-05).** `[guard]` and every guard path are gone: a done requirement (`[done]`, which the old `[guard]` reads as) and a no-code one are not run against the old code at all (`NEGCTL SKIP <id> already_done | no_code`). The text below is kept as history.

**Problem.** ADR-036 §"Amendment (#1670)" made a `[guard]` SPEC's assertion answerable at the
merge-base, and the gate has been catching mislabels correctly ever since. It catches them in the
wrong *place*. The check lives at the post-build acceptance gate, so a two-word error — `[guard]`
where the author meant `[change]` — is not visible until build has spent its entire iteration
budget on the design. #1789 lost 5 iterations and 2h06m; #1809 lost 2 more (~1h39m and ~1h05m) and
was aborted at iteration 3 of 5. Both wanted the same two-word fix.

Worse, the rewind that exists for exactly this could not deliver it. `simple.yaml` declares
`route_back: {to: design_verify_cycle, when: gate-aggregator.verdict == route_design}`, but
`guard_regressed` set **no** `route_target`, so the gate-aggregator's #1757 partition put it in
`residual[]` and wrote it to the BUILD-facing `gate-feedback.md`. On #1809 the winning
`route_target` came from shape-floor, so `design-feedback.md` — the payload the rewind carries —
named only shape-floor. Design re-authored nothing, build re-ran, the same guard failed again.

**Decision.**

1. **`guard_regressed` is design-rooted.** `spec-acceptance` sets `route_target=design` for it,
   alongside `wiring_not_on_path` (#1583) and escalated `inert_wiring` (#1711). Build cannot fix a
   mislabelled tag; the correction is the tag or the assertion, and both live in the design.
   Disposition stays `recoverable` — `terminal` would halt the cycle before the aggregator reads
   `route_target`, the same rationale as #1686/#1711.

2. **The design-gate gains C6**, applying the §"Amendment (#1670)" rule one stage earlier via
   `acceptance_negctl_guard_precheck`. The per-SPEC resolution and the ✓/✗ discrimination (#1737)
   are *extracted*, not reimplemented — `_negctl_guard_resolve_tfs` and `_negctl_guard_verdict` are
   shared by both callers, so the two gates cannot come to disagree about the same design.

**What C6 does NOT do, stated plainly.** It cannot save the *first* build cycle. At the first
design pass the branch has no commits, so the merge-base IS HEAD and there is nothing to revert to;
more fundamentally the assertion does not exist yet, because since #1477 BUILD authors every
assertion body. C6 earns its keep on the **rewind** — after `route_design` sends the run back, it
rejects the design in one design turn instead of a second full build cycle. It converts an
unbounded spiral into one wasted cycle. Decision (1) is what makes that rewind actionable at all.

**Fail-open, and loud about it.** C6 emits `GUARD SKIP` — never `GUARD FAIL` — for a missing
baseline, an unresolvable worktree, a timeout, an unparseable baseline copy, or an untagged guard
(#1255). A structural gate must not become a new way for a correct design to be rejected; the
acceptance gate remains the authority.

But a gate that skips *silently* is indistinguishable from one that works, which is the
green-but-inert shape this repo keeps paying for (#845, #1044, and the vacuous
`asserts: <none found>` in #1777's own second occurrence). So `design-gate-result.json` records a
`guard_precheck` block — `declared`, `verified`, `failed`, and a reason per unverified SPEC — and
the feedback file states it in prose. "verified 0 of 3, testfiles absent" is a fact an operator can
read; "verified 0 of 3, worktree_failed" is visibly a bug and not a pass. The key is absent
entirely when a design declares no `[guard]` SPEC, so a guard-less design's artifact shape is
unchanged.

**Unchanged.** Level-2 at the acceptance gate is untouched — C6 is an earlier net, not a
replacement. `tautology` still carries no `route_target` and still reaches build (#1583).

## Amendment (#2022, 2026-09-01) — assertion authorship leaves build

**Problem.** This ADR's own premise (:318, :347) is that build must not touch
acceptance assertions, *"else it games the gate"*, because design authored them.
That premise stopped holding at **#1477** — and not by decision. #1477 removed a
design-stage **bash stub-writer** as a target-agnosticism leak (a bash stub is
nonsense in a pytest or Rust repo); build inherited assertion ownership as a side
effect, and later amendments built on it (#1583 routes tautologies to build to
re-author; #1670 does the same for guard inversions).

The consequence is **correlated authorship**: build writes the code and the
assertion from one reading of the SPEC, so the two agree by construction and no
check comparing them can catch a misreading. Two runs shipped exactly that —
run `20260801085257-41853` (recorded in the #1670 amendment above) and #1836's
SPEC-7, where the assertion checked the literal opposite of its SPEC and passed
all three levels honestly.

Build's prompt was **followed** in both cases: it said *"correct the assertion so
that it does"* test its SPEC. Build was the one judging whether it did.

**Decision.** Assertion authorship moves to a `test_author` role, upstream of
build:

| Link | Owner | How |
|---|---|---|
| spec → assertion | `test-author` (authors), QA (judges — future) | — |
| assertion → implementation | `test` stage | execution |
| assertion is not tautological | Level 2 | experiment |
| wiring is load-bearing | Level 3 | experiment |
| assertions unmodified by build | `assertion-integrity` | digest comparison |

`test-author` leads `build_test_cycle` and sees the SPEC text and the target
testfile paths — never the diff. It is an **agent authoring in the target's own
language**, never a mechanical stub-writer: #1477's constraint is respected, and
that is why authorship returns to a model stage rather than to design.

**The boundary is enforced, not requested.** #1919 P5 measured that
`permissions.deny` is honoured in `Edit(...)` form; the spawn now denies build
Edit on the declared TESTFILES, derived by ROLE rather than by stage id. P5 also
measured that a `Write(...)` rule matches nothing, so prevention is incomplete by
construction — `assertion-integrity` compares the files against the digests the
author recorded and fails the cycle on a difference. It reads what changed on
disk, never what a prompt asked for.

**What this retires.** #1583's tautology feed to build and its re-author mandate
(`build/lib/prompt.sh:191`, `_build_read_tautology_ids`). The same
`prior_acceptance_feedback.txt` path now carries the finding to `test-author`.
Levels 1–3 are unchanged: they are experiments, and no reading replaces them.

## Amendment (#2097, 2026-09-14) — `not_passing_at_head` is recoverable; iter≥2 escalates to design

**Problem.** Run 34869844093 (#1848) halted at build_test_cycle iter 1/5, rc=8, on
`NEGCTL FAIL SPEC-14 not_passing_at_head`. The assertion was a comment-blind awk that
one more authoring pass fixes. The gate's `terminal` label cancelled that pass.

**Why the label was wrong.** `not_passing_at_head` means "the TESTFILE fails at HEAD". The
test stage runs the same file at the same HEAD one member earlier, so whenever the gate reports
this class the cycle is *already* going to re-iterate — the terminal verdict adds no diagnosis;
its only effect is to cancel the retry. The label dates from this ADR's first text (*"a **stub**
that never passes is rejected"*), when design wrote red-first stubs and a stub build could not
turn green meant the design had asked the impossible. #1477 removed those stubs; the assertion
has had a model author since (test-author, Amendment #2022). The three sibling classes with the
same "weak assertion" symptom were each moved to recoverable as they bit a dogfood — `tautology`
(#1583), `inert_wiring` (#1585), `guard_regressed` (#1670) — and this one was carried forward
unexamined: the §Disposition table said terminal while the prose two paragraphs later said
"build-fixable". Per-TESTFILE granularity (§3) made it disproportionate besides: one wrong
`assert_eq` in a shared test file ended the run with zero retries.

**Decision.**

1. `not_passing_at_head:*` → `recoverable`. The cycle re-iterates; the assertion's author sees
   the gate's finding (SPEC id, the `design:`/`asserts:` pairing from Amendment #1684) in the
   engine-injected STAGE SUMMARIES (since 2026-10-12, the engine's Previous work block, ADR-067 §8). Bounded by `max_iterations`.
2. Iter ≥ 2 still not passing → `fault=specification` + `acceptance.gate.not_passing_at_head_escalated`,
   the Amendment #1711 shape: after one honest authoring pass, impl and assertion still cannot be
   made to agree with the SPEC, so the premise is what is suspect and design is the stage that
   can fix a premise. Disposition stays `recoverable` so the aggregator reads the fault and
   routes (the #1686 rationale).

**Still terminal:** `no_testfile`, `malformed_acceptance_block` — design-authored structure no
downstream author can repair.

**Verification.** `acceptance-disposition-classify-test.sh` (classify → recoverable; terminal
still outranks), `acceptance-gate-test.sh` S14 (iter 1: no fault, recoverable),
`acceptance-gate-npah-escalation-test.sh` (iter 2: fault=specification, event, recoverable).
Reverting `plugin.sh` alone turns all five new assertions red.


## Amendment (#2157, 2026-09-19) — a tautology that survives to iteration 2 is design's

#1583 made a tautology test-author's finding: the assertion body is test-author's, so a
`tautology:<id>` declares no fault and the cycle stays in `build_test_cycle` for one more
try. That holds for iteration 1. It cannot hold for iteration 2: #1840 run 5 tagged two
behaviours `[change]` that had been on `main` since #2000, the gate named them every
iteration, and no assertion for behaviour that exists at the baseline can be made to fail
at the baseline — test-author was asked for the impossible, twice, at ~2h10m a lap, while
`route_back` (fault ∈ {specification, scope}) never fired because nothing declared a fault.

The gate now does for `tautology:*` what #2097 did for `not_passing_at_head`: on
`ZBUILD_CYCLE_ITER ≥ 2` it sets `fault=specification` and emits
`acceptance.gate.tautology_escalated spec=<id> iter=<n>`; the disposition stays
`recoverable`. The design prompt's classification rule now says to check the tree before
tagging `[change]` — behaviour that already exists at the merge-base is a `[guard]` — and
the route-back replay offers re-tagging as the honest resolution, not only re-authoring.
*(Superseded by ADR-069: there is no relabel offer. A requirement the code already meets
is `[done]` with evidence the design-gate checks; otherwise design rewrites it so its test
fails on the old code.)*
This is the sentence above ("the change-vs-guard classification … is design-side") made
operational. Verification: `acceptance-gate-tautology-escalation-test.sh` (iter 1 no fault;
iter 2 fault + event), `design-prior-gate-feedback-test.sh` T1 (#2157 assertions).

## Amendment (#2161, 2026-09-20) — `severity` carries the cycle-policy word; `disposition` is ADR-054's

The gate wrote `result_contract: 2` while filling `disposition` with ADR-021's member
vocabulary — `none` on a pass, `recoverable`/`advisory`/`terminal` on a failure — and the
no-failures branch wrote no `reason`. ADR-054's reader requires `verdict`/`disposition`/`reason`
and a `disposition` from its closed set; on a pass (rc 0) it refused the result, and #1840 run 6
ended `failed/blocked` fifteen seconds after the gate had verified all 19 SPECs. The failure
paths carried the same wrong words and were only ever tolerated because rc≠0 skips the reader.

Now: `disposition` is `complete` on every path where the gate reached a conclusion (the
verdict says what it concluded); `reason` is always written (a pass says "all N SPEC(s)
verified"); and the cycle-policy word from `_ag_classify_disposition` is `severity`
(`none|recoverable|advisory|terminal`, the #1959/#2129 vocabulary and its lint unchanged).
`_cycle_member_terminal_failure` halts on `severity == terminal` and the gate-aggregator
demotes `severity == advisory`, both reading `disposition` as the fallback for v1-shaped
results. Verification: `tests/integration/acceptance-gate-v2-reader-test.sh` (the real gate's
pass, fail, precondition-unmet and malformed results through `runner_read_stage_verdict` with
rc 0 — red before: `missing_field:reason`, `unknown_disposition:recoverable`), and
`gate-v2-contract-test.sh` SPEC-15 (every mechanical gate's pass result through the reader).

## Amendment (2026-09-28): a tag carries its issue — `[#<issue>/SPEC-n]`

SPEC numbers restart with every design, so a bare `[SPEC-3]` never said WHICH
issue's SPEC-3 it was. That stayed harmless while each issue's assertions lived
in its own files; it broke when a design listed a SHARED test. #1845's design
named `tests/integration/deployed-template-e2e-test.sh`, and test-author's
stale-tag step (#2174) read every tag whose number was not in #1845's contract
as stale — stripping #1328's `[SPEC-1..10]` from 26 assertions.

**Decision — add, never overlap.**
- Under an issue, the tag is `[#<issue>/SPEC-n]` (e.g. `[#1845/SPEC-3]`).
  `acceptance_spec_tag` (`plugins/agent/design/lib/reader-contract.sh`) is the one place that
  builds it; every reader — coverage, the negative control, reachability, label
  lookup — matches that exact string. `ZBUILD_ISSUE` (exported by the runner)
  supplies the number; with no issue (a `--goal` run) the tag is the bare legacy
  `[SPEC-n]`.
- An existing `[SPEC-n]` keeps its meaning and is never rewritten. The two forms
  cannot match each other: `\[SPEC-[0-9]+\]` does not match a new tag, and no
  reader looks for a bare tag under an issue.
- test-author's stale-tag step considers only THIS issue's tags. A bare tag or
  another issue's tag belongs to other work and is never touched. The prompts
  (test-author, build, design) show the literal tag to write.

**Cost, stated.** An issue that already has an in-flight work branch written
under bare tags gets new issue tags on its next run; its old bare tags stay (they
are no longer this run's to remove) and count for nothing.

Verification: `tests/unit/issue-scoped-spec-tags-test.sh` (T1–T6).

## Amendment (2026-09-28): a signal is not a timeout

The negative control classed exit codes 124, 137 and 143 as "timed out" —
infrastructure, advisory, owned by nobody. Those codes are OS conventions, not
zBuild's: GNU `timeout` exits **124** when its own timer fires (137 if its `-k`
kill-after lands), while **143** is 128+15 — "a SIGTERM killed it", sent by
anyone. **#1847 run 20260928144733-57620**: a TESTFILE stubbed the model call as
`kill -TERM "$$"`, died at the merge-base after ~1s, and every SPEC after that
point read `negctl_error:timeout` under a 60s timer that never fired.

- **Timeout** is now only the timer's own codes: 124, and 137 when the kill-after
  is in use.
- **`killed_by_signal`** (new, recoverable): the run ended on a signal (128+N)
  the timer did not send, and printed no ✓/✗ for this SPEC. On both the
  `[change]` and `[guard]` paths. Its reason names the usual cause — a test that
  signals its own process where no handler exists — and the fix: signal a child.
- A verdict the file printed **before** dying is still evidence and is used as
  it stands.
- A **SIGKILL** (137) the timer did not send is `NEGCTL ERROR sigkill:` —
  infrastructure. Nothing in a test normally sends SIGKILL; the usual sender is
  the OOM killer, and "signal a child" would be the wrong advice (review #2220).

Verification: `tests/unit/acceptance-negctl-signal-test.sh` (S1–S6).

### Amendment (2026-09-29, #2234) — not measured is never "failed"

> **Superseded by ADR-069 (#2304 part B, 2026-10-05).** `[guard]` and every guard path are gone: a done requirement (`[done]`, which the old `[guard]` reads as) and a no-code one are not run against the old code at all (`NEGCTL SKIP <id> already_done | no_code`). The text below is kept as history.

The negative control runs HEAD's TESTFILE against the merge-base code (and again at HEAD). On #1835 an earlier `[change]` step in that file called a function that returns non-zero before the change, bare under `set -e`, so the file exited there. Every assertion after that point never ran. The gate read "no verdict for SPEC-18" as "SPEC-18 fails at the merge-base". It reported `guard_regressed`, declared a specification fault, and rewound design three times to relabel a guard that held. Verified: at the merge-base the template still wins, as SPEC-18 says.

**The rule.** Only an assertion's **own** printed verdict is evidence about it. When there is none, the file's output says which of two cases it is.

- **Unreached.** The file printed ✓/✗ verdicts for **other** SPECs of this contract and none for this one, so it stopped before this assertion ran. The line names the last SPEC that printed (`after=SPEC-n`). This holds in any language, because it reads the contract's own tag shape. Unreached is the file's or the code's to fix, **never design's**:
  - `guard_unreached`: a `[guard]` at the merge-base;
  - `unreached_at_base`: a `[change]` at the merge-base. Its negative control is unproven; before this it was accepted as valid;
  - `unreached_at_head`: a `[change]` on the new code. It is not escalated to design, unlike `not_passing_at_head`.
- **A 126/127 exit inside a file that printed other verdicts** is a command the change introduces, missing at the merge-base: the file executed and stopped there. It is unreached, not `harness`.
- **Unverified (`guard_unverified`).** The file printed no verdicts at all: a bare check (#1658), or a framework that does not print the contract's ✓/✗ lines. Its rc cannot tell "checked and failed" from "died first".
  - It still **fails** the gate. #2129's reason for not skipping it stands; NC-F7 must not go inert.
  - It is not called a regression. On the first round the finding goes to the testfile's owner. It escalates to a specification fault only if it is still unverified on round 2 (`acceptance.gate.guard_unverified_escalated`).
- **Unchanged:** a guard that prints its **own** ✗ at the merge-base is still `guard_regressed`, a specification fault on round 1.
- **`about`:** when every finding is about a testfile that did not measure its SPEC (`guard_unreached`, `unreached_at_base`, `guard_unverified`), the result's `about` names the testfile(s), so the engine frames the finding for the stage that wrote them (#2180).
- **The design-gate precheck fails open on both:** `GUARD SKIP <spec> guard_unreached|guard_unverified`.

Why design is the last resort: rewinding design on a guess re-authors a correct design, and the same failure returns every round (#1835: three rounds, 6h). Sending a real design fault to build or test-author first costs one round, and the round-2 escalation still reaches design.

Verification: `tests/unit/acceptance-negctl-unreached-test.sh` (U1–U10).

### Amendment (2026-09-30, #2244, #2243) — a broken guard test, and existing checks the change makes wrong

> **Partly superseded by ADR-069 (#2304 part B, 2026-10-05).** The `guard_test_broken` half (#2244) went with `[guard]`; the `supersedes` half (#2243) stands.

- **`guard_test_broken` (#2244).** A `[guard]`'s own check prints ✗ at the merge-base. The gate now also runs it at HEAD, and if it prints ✗ there too, the check itself is broken: it fails whatever the code does.
  - It is recoverable, not a specification fault.
  - The finding is `about` the testfile.
  - The design-gate precheck fails open on it.
  - #1838: `grep -qF "- x"` (read as an option) failed on both sides and was blamed on design as a mislabel.
- **`supersedes` (#2243).** Design may list existing checks the change makes wrong, in a separate fenced block: `path [TAG]: why`.
  - Updating them to the new behaviour is test-author's job, and those files join its context paths. Only listed tags become editable.
  - Build stays read-only on testfiles.
  - #1842: no stage could make the edit, so build evaded an old grep.

Verification: `tests/unit/test-author-supersedes-test.sh` (`tests/unit/acceptance-negctl-guard-broken-test.sh` was deleted with `[guard]`, #2304).

### Amendment (2026-10-05, #2300) — plugin tests are tests for the test-only skip

The negative control skips with `no_prod_delta` when every changed path is a test, because there is no old code to run the tests against. It counted a path as a test only when it started with `tests/`. Plugin tests live under `plugins/<kind>/<id>/tests/`, so #2035 (plugin tests, `tests/unit/` and an ADR) was judged as a code change, and each test file "passed on the old code".

- **The rule.** A path counts as a test path when it starts with `tests/` **or** matches `plugins/<kind>/<id>/tests/`. A change made only of such paths skips with `no_prod_delta`.
- **Guard.** Any other path in the change, such as `plugins/<kind>/<id>/plugin.sh`, is production code, and the full control runs.
- Documentation paths are not test paths; this amendment does not change that.

Verification: `tests/unit/acceptance-negctl-plugin-tests-test.sh` (P1 skip, P2 guard).

### Amendment (2026-10-05, #2304) — code nobody claims fails the check (ADR-069)

Requirements now carry a status (ADR-069 §1): `[code]`, `[no-code]` or `[done]`; the old `[change]` is read as code and `[guard]` as done. A new first check (ADR-069 §5) fails the acceptance check when the branch changes production code (anything except `tests/`, `plugins/<kind>/<id>/tests/`, `docs/` and `*.md`) and no requirement is code. The failure class is `unclaimed_code` (recoverable). The rest of this ADR's guard rules are replaced by ADR-069 in PR B of #2304.

Verification: `tests/unit/acceptance-unclaimed-code-test.sh` (U1–U4).

### Amendment (2026-10-05, #2304 part B) — the guard paths are removed (ADR-069 §3, §4)

The negative control reads each requirement's status. A code requirement (`[code]`, the old `[change]`, or no tag) keeps the rule above: its test must fail on the old code and pass on the new. A done requirement (`[done]`, or an old `[guard]`) and a no-code one are not run: `NEGCTL SKIP <id> already_done` and `NEGCTL SKIP <id> no_code`. With no code requirement at all, no worktree is made. Tag coverage (Level 1) exempts the same two. Removed: the guard half of `acceptance-negctl.sh` (the baseline-only run, `guard_spec`, `guard_regressed`, `guard_unreached`, `guard_unverified`, `guard_test_broken`, `guard_untested`), the design-gate pre-check (#1777), the `acceptance.gate.guard_regressed` event and the guard failure classes. The per-SPEC log scan the guard arm shared with the code arm and reachability is now `_negctl_spec_log_check`. The pass reason counts the requirements checked on the old and new code, already done, and needing no code.

Verification: `tests/unit/acceptance-negctl-status-test.sh` (N1–N5), `tests/unit/acceptance-coverage-test.sh` (C7, C9).

### Amendment (2026-10-09, #1752 run 37920468204) — the gate fails when it checked nothing or could not load its code

In run 37920468204 for #1752, the self-grading snapshot left out a lib the gate's libraries load (ADR-057 §5, amended the same day). The negative control died on `_ACCEPTANCE_TOUT: unbound variable` before it printed a line. The gate then wrote `verdict: pass` with the reason "0 checked on the old and new code, 0 already done, 0 no code", although the design's acceptance block listed SPEC lines. It did this in both iterations. A gate that checked nothing reported that it had passed.

- **The gate's code must load, or the gate fails.** Every `source` of a contract lib records a failed load in `_ZBUILD_CONTRACT_LOAD_ERRORS` and does not swallow it. This covers the plugin's own `source` lines and every lib's `source` of its dependencies, `helpers.sh` included, which used to be `2>/dev/null || true`. The plugin also requires the lib functions it calls to be defined after loading. If either check finds a problem, the gate writes `verdict: fail`, `disposition: broken` and `severity: terminal`, with one `gate_load_failed:<file or function()>` failure for each problem and a reason that names them. It does this before the preconditions, because a gate missing code cannot read them either. It emits `acceptance.gate.load_failed`.
- **SPEC lines with nothing checked is a failure.** Sometimes the block lists one or more SPEC ids and the negative control gives none of them a status: no `PASS`, `FAIL` or `SKIP <id>` line, and no error naming one. If negctl also reported no run-wide error, the gate adds `nothing_checked:<n>` and fails with `disposition: broken` and `severity: terminal`. The reason says "none of them was checked … this is not a pass". It emits `acceptance.gate.nothing_checked`. A whole-run skip (`no_impl_delta`, `no_prod_delta`) names each SPEC (#1715), so a test-only change still passes.
- **Why `broken`, not `recoverable`.** In both cases the gate did not do its work, so there is no verdict to iterate on. Re-dispatching build cannot change what a gate that never ran would say. The run halts with a reason an operator can act on. Both classes are in `scripts/lib/acceptance-disposition.sh` and in the manifest's `valid_failure_classes`.
- **The other gates that read these libs.** shape-floor already failed with `library_load_failure` when `_sf_shape_floor` was undefined (#1758). It now also fails when the load list is non-empty, for example when `impact-prefilter.sh` did not load. secret-scan used to skip as `no_baseline` when `merge-base.sh` did not load, which passed a diff nobody scanned. It now fails with `library_load_failure` and `disposition: broken`. design-gate already failed closed: a missing `extract_acceptance_block` reads as `ACCEPTANCE_MISSING`.

Verification: `tests/integration/acceptance-gate-fails-closed-test.sh` F1–F7; the control case there is the same fixture passing with every lib present.

### Amendment (2026-10-09, #1752) — every timeout bound goes through one helper

The #1660 amendment above put both acceptance gates' bound in one helper, `_acceptance_timeout_prefix`. The rest of the engine still resolved its own: six sites each hand-copied the "`gtimeout`, else `timeout`" probe (macOS has no `timeout`; Homebrew's coreutils installs it as `gtimeout` only), and a seventh, build's false-completion guard, called `timeout` bare — on a macOS host it never ran its testfile, and every `empty_diff` build with an acceptance block was falsely `inert_build` (#2113).

- **The rule.** Every timeout bound in `core/`, `scripts/` and `plugins/` is resolved through the shared helper `_acceptance_timeout_prefix` in `scripts/lib/timeout-cmd.sh`. A bare `timeout` (or `gtimeout`) call is a lint failure, and so is a hand-written probe for either binary outside that file. A line may opt out with `# lint-bare-timeout:allow: <reason>`; the reason is required. `scripts/release.sh`'s `pr checks` call is opted out (release tooling; changing its behaviour is its own issue). `tests/lib/test-helpers.sh` is not scanned: its `timeout` is a test-only mock.
- **The helper.** `_acceptance_timeout_prefix <timeout_s> [kill_grace|none]` fills `_ACCEPTANCE_TOUT` with `<bin> [-k <grace>] <timeout_s>`, `gtimeout` first. The grace defaults to `ZBUILD_NEGCTL_KILL_GRACE` (10s), so the acceptance gates' contract is unchanged; `run-tests.sh` and `run-mutation.sh` pass their own (`ZBUILD_TEST_KILL_GRACE`, `ZBUILD_MUTATION_KILL_GRACE`); the router passes `none` and keeps the TERM-only bound it always had (a GitHub-automation library did too, until it was removed on 2026-11-29). `-k` is still probed once per process. With neither binary the bound is empty and the caller runs its command unbounded — never skips it. Exit codes are untouched: 124 is a timeout and 137 a kill, as before.
- **The gates load it like every contract lib.** `acceptance-block.sh` loads the helper with a same-directory `source "$DIR/timeout-cmd.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" timeout-cmd.sh"` line: `_runner_contract_lib_closure` lists it, the self-grading snapshot carries it, and a failed load fails the gate (the amendment above). The first #1752 run loaded it another way, the snapshot of that day left it out, and the gate passed having checked nothing.

## Amendment (2026-10-11) — every changed code file is put back on its own

Level 3 put back only the file the design named under `WIRING:`, and `WIRING: none` switched it off. In #1932's run the change touched `core/state/run-cap.sh` and `runner.sh`; the tests called `run-cap.sh` directly, so putting back the whole change (Level 2) failed them, and nothing tested the `runner.sh` change. The design then wrote `WIRING: none` and the check stopped looking. A check must pass on something it measured, never on something a stage wrote.

- **The list comes from git.** After the named `WIRING:` targets, Level 3 puts back every other file `git diff --no-renames <merge-base> HEAD` lists, one at a time, with the rest of the change in place, and runs the TESTFILES. Some test must fail; if none does: `REACHABILITY FAIL untested_change <file>`, class `untested_change` (recoverable — a test is added for it), event `acceptance.gate.untested_change`. The finding says the file was put back on its own and every test still passed, and that a test that fails without the change to it is what settles it.
- **Skipped by rule, never by declaration:** test paths, `docs/` and Markdown (ADR-069 §5's production-path rule), files deleted by the change, and a file whose only changes are whole-line comments (`#`, `//`, `/*`) or blank lines (`REACHABILITY SKIP no_code <file>`). A `#!` line picks the interpreter, so it counts as code.
- **`WIRING:` keeps its first job:** it names a file the change must reach the program through (the #845 case, a hook nobody wrote, is not in the diff and only a named file catches it). `WIRING: none` now only says no file is named; it exempts nothing. A block with no `WIRING:` section is checked the same way.
- **One evidence rule.** A test file judged per `[SPEC-n]` line falls back to the file's exit code on a side that printed no line for that SPEC — negctl's rule (#1969) — so a file that dies before printing, because the file it needs was put back, counts as failed.

## Amendment (2026-10-30, #2429) — a test file is never a WIRING file

In #1951's run the design named its own test file under `WIRING:`. Level 3 put that file back to the merge-base, then copied every TESTFILE from HEAD into the same worktree — the file it had just put back among them — so the tests always ran the new version, never failed, and every round reported `inert_wiring` whatever the stages did.

- **A file listed under `TESTFILES:` is never a WIRING file.** A test checks the change; it is not what runs it. Design's checks refuse it (`WIRING_IS_TEST <file>`, C5), and the words say to name the file whose code calls the new code, or to write `WIRING: none` when only the test harness runs it.
- **The put-back target stays put back.** Level 3 copies the TESTFILES from HEAD except its target, so the run sees the target's merge-base content.

## Amendment (2026-11-03, #2462) — a SPEC id describes its item

A SPEC's id is no longer `SPEC-<n>` alone: it is a code describing the SPEC, a dash and a number (`FSTG-1`),
and never moves (ADR-069 §1, amended 2026-11-03). The tag is built the same way, `[#<issue>/<id>]`. Every
reader of an id — the acceptance block, the negative control's last-verdict lookup, the acceptance check's
NEGCTL lines, test-author's stale-tag step, build, the status comment — matches the one pattern
`_ACCEPTANCE_ID_ERE`, which the old `SPEC-<n>` also fits, so every existing tag reads as before. With no issue
(a `--goal` run) test-author still strips only bare old-form `[SPEC-n]` tags: a bare `[ABC-1]` may be any
bracketed word.

## Amendment 2026-11-04 (#2467) — build and a test that leaves something behind

build still never edits an acceptance test. When a test leaves something behind that breaks the tests after it, build's prompt names three cases: its code leaks, and it changes the code to write where it is told; the code is meant to leave it, and it answers `the test is wrong: <test file>: needs cleanup of <what>`, which reaches test-author (#2441); or every test needs the same guard, and it changes the shared test helpers (ADR-073 §7).

## Amendment 2026-11-09 (#2508) — the tests are found by their tags

Design names no files (ADR-069 §11), so no level reads "the declared TESTFILES". Level 1 asks whether a file in the repository's test folders holds the SPEC's tag; Level 2 runs, for each code SPEC, the test-folder files that hold its tag (at HEAD, and overlaid on the merge-base worktree); Level 3 runs every file that holds any of the design's tags. The tags are found once per check (`acceptance_spec_files_v`). A WIRING file is never a test: one in a test folder is refused at design's checks (`WIRING_IS_TEST`, now by the test folders rather than a list). Build stays read-only on every file in the test folders (ADR-030 §8).

## Amendment 2026-11-16 (#2554) — a tag names one SPEC, one a line

On #1764 run 43772987273 test-author tagged one assertion `[DSCLA-1/5]`, because it proved two SPECs. No reader finds `[DSCLA-1]` in it, so the assertion counted for neither, and the message test-author got back guessed at a crash that never happened (ADR-069, amendment 2026-11-16).

- **A tag names one SPEC:** `[<id>]`, or this issue's old `[#<issue>/<id>]`. A line holds one tag. An assertion that proves two SPECs is written twice, one line per SPEC, each with its own tag. test-author's prompt says so.
- **test-author's own check refuses the rest** (`_ta_tag_shape`, `plugins/agent/test-author/lib/before-run.sh`): on the lines its branch added to its test files (ADR-069 §11 — the lines the stale-tag step reads; a new file is all added), text shaped like a tag for more than one SPEC — a bracket that starts with one of the contract's ids and goes on with `/`, `,` or a space (`[DSCLA-1/5]`, `[DSCLA-1, DSCLA-5]`) — and two tags side by side in one label (`[DSCLA-1] [DSCLA-5]`) are each a finding naming the file, the line and the rule. Text that only mentions an id is left alone: `[[ $id == DSCLA-1 ]]`, a grep for `'\[DSCLA-1\]'`, JSON, the expected text of an assertion, another issue's `[#<n>/<id>]`. At most 10 such findings, then a count of the rest.
- **The branch's lines are read the same on every machine:** the diff that finds them sets its own prefixes and path quoting, so a user's `diff.mnemonicPrefix`, `diff.noprefix` or external diff cannot hide a file (`zb_test_folder_branch_lines_v`, `scripts/lib/test-paths.sh`).

## Amendment 2026-11-20 (#2575) — a changed file the design names nowhere is taken out, not tested

On #1764 run 44782866204 a design step that changed `config/shape-change-paths.txt` had been removed, and nothing undid its line. The check said "no test checks what this change does to it — add a test", so test-author added a test that pins a change nothing asks for.

- **Named, generously.** A changed file is named when the design names it anywhere: in design.md — a step's description or areas, a SPEC (whatever its status), WIRING, a markdown link's target, its prose — or in the design-steps.json beside it (`zb_design_names_v`, `plugins/agent/design/lib/reader-steps.sh`). A path names a file when it is the file's path or a suffix of it on `/` boundaries (`build/lib/prompt.sh`; a bare file name names every changed file of that name), a folder holding it, or a pattern matching it whose part before the first wildcard holds a name (`*`, `**` and `*.sh` name nothing). Quotes, backticks, brackets, `:func`, `#func`, `(...)`, `'s` and trailing punctuation are taken off a word first. A function name alone names no file. It is generous on purpose: what is named nowhere is taken out, so a miss would delete real work. The steps are read through design's own step parser (`zb_design_step_lines_v`, which design's writer of design-steps.json also uses).
- **A design with no steps block** keeps the rule before this amendment: every untested file is `untested_change`.
- **Named:** `REACHABILITY FAIL untested_change <file>`, as before — to the code and the tests ("add a test that fails without the change to it"). When a step names the file the detail is `<file>@step-<n>` and the finding says "(step <n>)".
- **Named nowhere:** `REACHABILITY FAIL unasked_change <file>`, class `unasked_change` (recoverable), event `acceptance.gate.unasked_change`. The finding says the file was put back with every test still passing, that the design names it nowhere, and "nothing asks for this change — take it out, or name what asks for it". It goes to the code only (`code-findings`): build takes the change out, or answers `not mine` and the finding reaches design through the answer handoff (ADR-068 §6). One stage is told, so no two stages get opposite instructions in one round.


## Amendment 2026-12-12 (audit C1, ADR-077) — no stop on a terminal disposition

Superseded: a loop member's `terminal` disposition no longer stops its loop, and the no-committed-changes guard (#1265) is gone from the loop. A loop ends by its records (ADR-077, amendment C1): what the acceptance gate finds wrong is a finding, and the run fails while it is open. pr-open still refuses a branch with no commits (#1265, SPEC-21).

## Amendment 2026-12-16 (#2681) — routing by its fix, not a topic

`unasked_change` no longer goes "to the code only (`code-findings`)": the findings topics are gone (ADR-071, amended 2026-12-16). Its finding is a record whose `fix` names the `change` kind, so it reaches the stage that keeps that kind (build), which takes the change out or answers `not-mine` with the kind that must change on its `fix:` line (ADR-068 §6, ADR-077).

## Enforced by

- Amendment 2026-12-13 (ADR-078) → `tests/unit/stage-files-test.sh` SF6 (a template giving `roles:` is refused), SF7 (a manifest a stage runs giving a role is named)
- Amendment 2026-12-12 (audit C1: no stop on a terminal disposition) → `tests/integration/loop-ends-by-records-test.sh` LR4 (no verdict or disposition ends a loop), LR3 (the run fails while a finding is open); `tests/unit/pr-open-zero-commits-halts-test.sh` SPEC-21 (pr-open still refuses a branch with no commits)
- Amendment 2026-11-20 (#2575: a changed file the design names nowhere) → `tests/integration/acceptance-every-change-tested-test.sh` E1–E5 (no steps block: the old rule), E6 (#1764's leftover line is `unasked_change`), E7 (a file a step's folder or a SPEC's words name is `untested_change`, with the step's number), E8 (the finding's words; to the code only; the event), E9 (a SPEC on a.sh, a step on b.sh: b.sh is `untested_change (step 2)` to the code and the tests); `tests/unit/design-asks-for-test.sh` D1, D2, D3, D4, D5, D6, D7, D8 (was D9, D10 — #2678: a step's areas are a field of its record — `tests/unit/design-steps-one-file-test.sh` OF1, OF2) (full path, path suffix, backticks, `file:func`, link target, a step's description, shared basenames, [no-code] SPEC, WIRING, prose, design-steps.json, a function name alone, patterns, no steps, the set's type, one parser, an unmarked step line); `tests/unit/design-steps-code-only-test.sh` (was S7 — #2678: a step is a record — `tests/unit/record-reply-test.sh` P4) (design's check refuses a step line with no list marker); `scripts/lib/lint-disposition-classify.sh` (`unasked_change` is mapped)

- Amendment 2026-11-16 (#2554: a tag names one SPEC, one a line) → `tests/unit/test-author-before-run-test.sh` B13 (a tag-shaped text naming two SPECs is a finding: file, line, rule), B14 (two tags side by side; one tag a label is no finding), B15 (the prompt), B16 (a new file is checked whole), B17 (only the branch's added lines, at their own numbers), B18 (text that only mentions an id is no finding), B19 (a committed branch line is read whatever the diff settings), B20 (at most 10 findings, then a count)

- Amendment 2026-11-09 (#2508: tests found by their tags) → `tests/unit/design-names-no-files-test.sh` N2–N6; `tests/unit/acceptance-negctl-test.sh` (the negative control runs the files holding a SPEC's tag)
- Amendment 2026-11-04 (#2467: a test that leaves something behind) → `tests/unit/gwt-format-test.sh` B1
- Amendment (2026-11-03, #2462) → `tests/unit/descriptive-id-readers-test.sh` R1–R11
- §1 → `tests/unit/acceptance-block-test.sh` TC-7 (`acceptance_list_spec_ids` returns the ids); `tests/unit/acceptance-coverage-test.sh` (was C6 — #2678: a record always has its id) (bare legacy `SPEC:` lines carry no id and are not checked)
- §2 → `tests/unit/acceptance-coverage-test.sh` C1–C5 (an untagged SPEC is named; no test file holding its tag, or one only outside the test folders, counts as untagged — #2508); `tests/integration/acceptance-gate-test.sh` S3 (`acceptance.gate.untagged_spec`)
- §3 → `tests/unit/acceptance-negctl-test.sh` NC-A (load-bearing passes), NC-B and NC-D (tautology, the #844 shape), NC-C (`not_passing_at_head`), NC-E (merge-base equals HEAD gives a per-SPEC `no_impl_delta` skip); `tests/integration/acceptance-gate-test.sh` S1, S2, S7; `tests/unit/merge-base-default-branch-test.sh` MB-1–MB-5
- §4 → `tests/integration/acceptance-gate-test.sh` S4 (no block gives `precondition_unmet`), S9 (placeholder block), S5 (malformed block fails closed); `tests/integration/acceptance-gate-v2-reader-test.sh` SPEC-3
- §5 → `tests/unit/template-simple-yaml-test.sh` SPEC-2 (the acceptance check's place; the shape floor is gone since ADR-040's #2556 amendment), SPEC-14 (member of `build_test_cycle`)
- Amendment (2026-07-01) → `tests/unit/template-simple-yaml-test.sh` SPEC-3 (`acceptance-gate` binds role `acceptance_gate`); `tests/integration/acceptance-gate-test.sh` S4, (was S9 — #2678: records with no SPEC fail closed — `tests/integration/acceptance-gate-test.sh` S5, the NEGCTL summary in `tests/integration/acceptance-gate-summary-test.sh` S16b, S17)
- Amendment (#951) → `tests/unit/build-acceptance-spec-feedback-test.sh` L1a–L1c (build's prompt lists every SPEC id)
- Amendment (#956) → `tests/integration/acceptance-gate-reachability-test.sh` R1–R5; `tests/unit/acceptance-block-test.sh` TC-8–TC-13 (`acceptance_list_wiring`, path-traversal guard); `tests/unit/acceptance-gate-reachability-test.sh` #2109-B1, B2, B4, B5; `tests/unit/acceptance-gate-runs-per-file-test.sh` #2110-1 to #2110-4
- Amendment (#1188) → `tests/unit/acceptance-negctl-test.sh` NC-G, NC-H; `tests/integration/acceptance-gate-test.sh` S8; `tests/unit/acceptance-gate-reachability-test.sh` REACH-GUARD
- Amendment (Phase 2) → `tests/unit/acceptance-disposition-classify-test.sh`; `tests/integration/acceptance-gate-test.sh` S6c, S8 (#2368: an advisory-only result is a pass)
- Amendment (#1211) → `tests/integration/acceptance-gate-quiet-test.sh` SPEC-1–SPEC-4
- Amendment (#1219) → superseded (#1583, then ADR-068/#2271); `tests/integration/acceptance-gate-test.sh` S13, S14 check that no fault is set
- Amendment (#1265) → `tests/unit/pr-open-zero-commits-halts-test.sh` SPEC-21
- Amendment (#1583) → `tests/integration/acceptance-gate-test.sh` S12; `tests/unit/build-acceptance-spec-feedback-test.sh` L2c, L2d (retired by #2022)
- Amendment (#1585) → `tests/unit/acceptance-disposition-classify-test.sh` (`tautology`, `inert_wiring` recoverable); `tests/integration/acceptance-gate-test.sh` S10, S12
- Amendment (#1660) → `tests/unit/acceptance-negctl-test.sh` NC-O, NC-P, NC-P2, NC-P3, NC-Q, NC-R; `tests/unit/acceptance-gate-reachability-test.sh` REACH-KILL-1, REACH-KILL-2; the `gtimeout` resolution: `tests/unit/timeout-cmd-test.sh` H1, `tests/unit/timeout-cmd-sites-test.sh` S6
- Amendment (#1686) → `tests/unit/acceptance-gate-reachability-test.sh` REACH-NOPATH-1/4/5; `tests/integration/acceptance-gate-test.sh` S15; `tests/unit/acceptance-disposition-classify-test.sh` (`wiring_not_on_path` recoverable). Its route-to-design step is superseded by ADR-068 (#2271): `tests/unit/no-fault-routing-test.sh` R2
- Amendment (#1684) → `tests/integration/acceptance-gate-test.sh` (was S16 — #2678: records with no SPEC fail closed — `tests/integration/acceptance-gate-test.sh` S5, the NEGCTL summary in `tests/integration/acceptance-gate-summary-test.sh` S16b, S17), (was S16b — moved: `tests/integration/acceptance-gate-summary-test.sh` S16b), (was S16c — moved: `tests/integration/acceptance-gate-summary-test.sh` (was S16c — #2678: design's take refuses a record with no words — `tests/unit/design-records-test.sh` DR3)), (was S16d — moved: `tests/integration/acceptance-gate-summary-test.sh` S16d); `tests/unit/acceptance-coverage-test.sh` C10–C16; `tests/unit/acceptance-block-test.sh` TC-19–TC-23
- Amendment (#1670), Amendment (#1777) → superseded by ADR-069 (the `[guard]` paths are gone): `tests/unit/no-guard-paths-test.sh` N1, N2
- Amendment (#1715) → `tests/integration/acceptance-gate-test.sh` (was S17 — moved: `tests/integration/acceptance-gate-summary-test.sh` S17), (was S18 — moved: `tests/integration/acceptance-gate-summary-test.sh` S18), S19; `tests/unit/acceptance-negctl-test.sh` NC-K, NC-K2, NC-K3
- Amendment (#1711), Amendment (#2157), and the iteration-2 escalation in Amendment (#2097) → superseded by ADR-068 (#2271), which removed escalation and fault routing: `tests/unit/no-fault-routing-test.sh` R2; `tests/integration/acceptance-gate-reachability-test.sh` R6a, R6b
- Amendment (#2022) → `tests/unit/template-simple-yaml-test.sh` SPEC-14; `tests/unit/test-author-test.sh` SPEC-1–SPEC-3; `tests/unit/lifecycle-testfile-deny-role-test.sh` SPEC-1–SPEC-3; `tests/integration/test-checks-own-run-test.sh` R1–R3 (was assertion-integrity-test.sh; #2372) SPEC-1, SPEC-2
- Amendment (#2097) → `tests/unit/acceptance-disposition-classify-test.sh` (`not_passing_at_head` recoverable); `tests/integration/acceptance-gate-test.sh` S14
- Amendment (#2161) → `tests/integration/acceptance-gate-v2-reader-test.sh` SPEC-1–SPEC-3; `tests/unit/gate-v2-contract-test.sh` SPEC-15
- Amendment (2026-09-28, a tag carries its issue) → `tests/unit/issue-scoped-spec-tags-test.sh` T1–T5
- Amendment (2026-09-28, a signal is not a timeout) → `tests/unit/acceptance-negctl-signal-test.sh` S1–S6, S8
- Amendment (#2234) → `tests/unit/acceptance-negctl-unreached-test.sh` U2, U8–U12
- Amendment (#2244, #2243) → `tests/unit/test-author-supersedes-test.sh` S1–S6 (`guard_test_broken` went with `[guard]`, #2304)
- Amendment (2026-10-11, every changed code file) → `tests/integration/acceptance-every-change-tested-test.sh` E1–E5; `tests/integration/acceptance-gate-v2-reader-test.sh` SPEC-1 (a file that dies before printing counts as failed); `scripts/lib/lint-disposition-classify.sh` (`untested_change` is mapped)
- Amendment (#2300) → `tests/unit/acceptance-negctl-plugin-tests-test.sh` P1, P2
- Amendment (#2304) → `tests/unit/acceptance-unclaimed-code-test.sh` U1–U4; `tests/integration/acceptance-gate-test.sh` S6b
- Amendment (#2304 part B) → `tests/unit/acceptance-negctl-status-test.sh` N1–N5; `tests/unit/acceptance-coverage-test.sh` C7, C9; `tests/integration/acceptance-gate-test.sh` S6
- Amendment (#1752 run 37920468204, the gate fails closed) → `tests/integration/acceptance-gate-fails-closed-test.sh` F1, F2, F3, F4, F6, F7 (was F5 — went with the shape floor, #2556); `tests/unit/runner-contract-lib-seam-test.sh` SPEC-6, SPEC-7
- Amendment (#1752) → `scripts/lib/lint-bare-timeout.sh` (in `npm run lint`), proven by `tests/unit/lint-bare-timeout-test.sh` L1 (a planted bare call fails, in every command position), L2 (a hand-written probe outside the helper fails), L3–L5 (mentions, opt-outs with a reason, the test-helpers mock), L6 (the real tree passes; `npm run lint` runs it), L7 (`release.sh` is opted out with a reason); `tests/unit/timeout-cmd-test.sh` H1–H6 (the helper on a `gtimeout`-only host; `none`; the `-k` probe once per process; no binary → empty bound, rc 0), C1–C3 (the contract-lib closure and snapshot carry the helper; build's guard still loads `acceptance-block.sh`); `tests/unit/timeout-cmd-sites-test.sh` S1–S7 (each converted site bounds its command on a `gtimeout`-only host; a red acceptance testfile still yields `inert_build`)
- Amendment (#2429) → `tests/unit/design-checks-plain-test.sh` #2429-R1 (a TESTFILE named as WIRING is refused, in plain words), #2429-R2 (a non-test WIRING file and `WIRING: none` pass); `tests/unit/acceptance-gate-reachability-test.sh` #2429-R3 (the target stays at the merge-base when it is also a TESTFILE)

## Amendment 2026-12-13 (ADR-078: stage files)

Templates name stages: a stage's code is found through its stage file's `runs:` (`config/stages/<stage>.yaml`), and a plugin a stage runs gives no `provides.role` (ADR-078 §2, §3). The `roles:` lists and the `provides.role` bindings shown above are history; a template that gives `roles:` is refused.
- Amendment 2026-12-16 (#2681: routed by its fix) → `tests/unit/old-forms-gone-test.sh` OG5 (no findings topic); `tests/unit/finding-answers-test.sh` H8 (not-mine names the kind on fix:)
