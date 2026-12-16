# ADR-030 — Scope model (read/write split, security floor, governed expansion)

**Status:** Proposed (2026-06-13); amended 2026-12-14 by ADR-075 §2 (§8: build changes only files a design step's areas hold); amended 2026-11-09 (#2508, §8: build never touches the test folders and has no other file list — Layers 2 and 3, Amendments v1–v3 and the v2 discovery contract are superseded)
**Related:** ADR-002 (legacy freeze), ADR-004 (redaction chokepoint), ADR-021 (cycle semantics), ADR-026 (review-remediation cycle), ADR-027 (recursive-flow template)
**Issue:** #840

## Context

Dogfood `20260612173055-58001` (A2 compound-quality migration) ran **4h12m and failed**, having produced a *correct* implementation it was structurally forbidden to finish. `build` discovered the exact fix (test files pinning the old stage count `"8"` after the change made it `12`), diagnosed it **six times**, and was blocked every time because those files were outside `plan.files[]`. The scope guard reverted every out-of-scope edit; the `build_test_cycle` had no exit for "structurally blocked" and looped to `max_iterations` — twice — plus ~45 min of identical-prompt router timeouts.

The root flaw: **write-scope is a prediction** made by plan/impact/design *before the implementation exists*, then frozen as inviolable against `build` — the first actor in the pipeline with **ground truth** (it ran the tests, saw which files broke). Freezing a guess against the party holding measured reality guarantees this wall is hit at some nonzero frequency forever. CLAUDE.md already names the symptom: "a missed file causes build-loop failures that can't be fixed within the plan's scope enforcement."

A second, quieter flaw: the scope manifest conflates three distinct boundaries into one frozen list — what the LLM may **read** (a security/redaction concern), what the implementation may **write** (the thing that trapped the run), and how big the diff may get (review blast-radius).

## Decision

Separate read-scope from write-scope, and make write-scope **negotiable through a governed channel** with a guaranteed cycle exit. Three layers, each owning one concern; discipline is about which layer owns what.

### Layer 1 — Security floor (core, hardcoded, NOT template-expressible)

A write-scope deny-list enforced as a **single chokepoint** (`scripts/lib/scope-governance.sh:scope_floor_denied`) that EVERY write-scope grant — from plan, design, build-expansion, or a re-plan escalation — must pass through. ADR-004 "no exceptions" discipline extended from reads to writes.

Floor (always denied, regardless of any policy or class):
- `legacy-DoNotUse/*` — frozen upstream (ADR-002); only a keeper prune (`git rm`) writes here, never build.
- Secrets — `.env`, `*secret*`, `*credential*`, `*.pem`/`*.key`/`*.p12`/`*.pfx`.
- Out-of-repo — absolute paths, `../` escapes.

The floor is **not** in the template. A template cannot widen it; it can only ever be *more permissive within* it. This is the invariant that makes the rest safe to declare in data.

### Layer 2 — Policy (declarative, template, closed enum — NOT logic)

A `scope_policy` block on a cycle, mirroring how `exit_when` declares `{stage,field,op,value}` from a closed vocabulary:

```yaml
build_test_cycle:
  type: cycle
  scope_policy:
    expandable: true
    auto_grant: [collateral_tests, collateral_config, collateral_docs]
    escalate:   structural        # core/, scripts/lib/, plugin source → re-plan
    on_deny:    abandon           # → blocked_on_scope terminal
```

The template **names** behaviors from a closed class set `{collateral_tests, collateral_config, collateral_docs, structural}`; core **defines** what each name means. No predicate, regex, or condition is expressible in YAML — that would be an inner-platform DSL. **Omitted `scope_policy` ⇒ `expandable: false` ⇒ requests denied ⇒ clean abandon.** Opt-in; existing templates are unchanged except a structurally-blocked cycle now *exits cleanly* instead of looping.

`scope_policy` composes under ADR-027 recursive nesting exactly like `exit_when` — an inner and outer cycle each carry their own.

### Layer 3 — Mechanism (code — detectors + resolver + orchestrator)

- **Build always asks.** When a needed fix lies outside write-scope, build emits a structured `scope_expansion_request {files:[{path,category,evidence,reason}]}` alongside its in-scope diff, and does NOT touch the out-of-scope file that iteration (keeps the diff clean and reviewable). This replaces today's silent revert-to-empty-diff.
- **Evidence, not blind trust.** Each requested file carries `evidence` — a literal token (e.g. the old constant `"8 stages"`) that links it to the change. The resolver verifies the token actually appears in the file (`scope_evidence_present`). Build cannot expand scope to an arbitrary file by asserting relevance; it must point at real evidence.
- **Collateral class by path-shape** (`scope_collateral_class`): a pure mapping from path to one closed class. `tests/*`/`*.golden` → `collateral_tests`; `config/*`/`*.json` → `collateral_config`; `docs/*`/`*.md` → `collateral_docs`; everything else → `structural`.
- **Resolver** (`scope_resolve_request`, pure): per-file disposition aggregated conservatively → `{action: grant|escalate|deny, granted[], denied[], reason}`:
  - floor hit → deny (hard).
  - structural + `escalate: structural` → escalate; else deny.
  - collateral class enabled in `auto_grant` AND evidence present → grant; else deny.
  - any file denies → overall deny (build re-requests a cleaner set); else any escalate → escalate; else grant all.
- **Orchestrator resolves between iterations** and **guarantees an exit**:
  - **grant** → widen write-scope for the cycle (synthetic `prior_scope_grant` feedback so the next build iter sees it), continue.
  - **escalate** → bounded re-plan on the delta (v1: surface + abandon with reason; full re-plan mini-cycle is a follow-up).
  - **deny** (default / floor / class disabled) → terminate `terminated_reason=blocked_on_scope`, naming the files. **Never a loop.**

### Review assertion-integrity

Letting build expand into test files opens one hazard: a build could pass a red test by *weakening its assertions*. So `review` gains a charter — when the diff contains scope-expanded test edits, verify no assertion was weakened or deleted to go green. This is the lightweight precursor to the behavioral/TDD deliverable (ADR-031, #843), which makes test-first the contract.

## Consequences

- **The catastrophic loop is removed.** A structurally-blocked cycle exits in one iteration (`blocked_on_scope`) instead of grinding to `max_iterations`. This holds even with expansion disabled — the default is *cleaner failure*, not new permission.
- **Scope authority moves toward ground truth.** Plan/impact/design still produce a *proposed* write-scope (improved separately by #841/#842); build can correct it within governed bounds. Prevention (better upfront scope) and recovery (governed expansion) are complementary — neither alone suffices.
- **Security is strictly preserved.** Read-scope and the floor are unchanged in spirit and unweakened by the declarative layer; the floor is the one chokepoint every grant crosses.
- **Stage-agnostic.** The request/resolve mechanism is not build-specific — any agent-loop stage that mutates files under scope (future: cq-cycle, cq-backtrack) inherits it.

## Implementation Notes

Delivered in tested increments under #840:
- **R1 (this ADR + `scripts/lib/scope-governance.sh` + unit tests):** the pure floor/detector/resolver core. No runtime-behavior change — nothing consumes it yet, so existing pipelines are untouched.
- **R2:** template `scope_policy` parsing (`core/pipeline/template.sh`, both awk passes, `_TPL_CYCLE_SCOPE_*`), orchestrator resolver + `blocked_on_scope` terminal, build `scope_expansion_request` emission + grant merge, `standard.yaml` opt-in.
- **R3:** review assertion-integrity charter.

## Amendment v1 (2026-06-14, #870) — build-created collateral, terminal abandon, anchored classification

Dogfood `20260614104212-56566` (#862) looped on a *correct* change: the build legitimately created a new `tests/golden/*.golden`, but it never reached the (working) auto-grant machinery — the build only emitted a `scope_expansion_request` for files named in *test feedback* (an edited old-value file), never for a file it *created* this iteration. With no request, the resolver returned `none`, the cycle had no terminal signal, and it ground to `max_iterations`. Three corrections, all completing the existing #840 contract:

- **(a) Build-created collateral is auto-grantable (amends Layer 3).** The Layer-3 evidence rule (`scope_evidence_present`: a literal token already in the file) only fits a file the build is *editing*. A file the build *creates* (a regenerated golden, a new fixture/config the change produces) has no pre-existing token. Such a request carries `created: true`; the resolver grants it on **floor-pass + collateral class + class-enabled**, with the file's existence on disk as the basis (no token required). The floor and structural checks still run first, so `created` can never grant a floored or source-tree path. Build emits these via `_build_created_collateral_request` on the `scope_violation` verdict path (previously a silent fail-close).
- **(b) `blocked_on_scope` is terminal — visited exactly once.** When the resolver denies, the cycle abandons with `terminated_reason=blocked_on_scope` and is NOT re-entered by `max_iterations`; an enclosing cycle treats it as completed-abandoned, never as a re-iteration trigger. Looping on `blocked_on_scope` is a defect. (The R2 wiring already made rc=7 terminal; **(superseded 2026-10-08 by ADR-054 §4 / #1850 — now rc 1 + `_CYCLE_LAST_OUTCOME=interrupted`)**, reason `blocked_on_scope` the #862 loop came from *no request being emitted*, not from rc=7 mishandling — fixed by (a).)
- **(c) Collateral classification is directory-anchored (security).** `scope_collateral_class` previously matched `*.json`/`*.golden`/`*.md` *anywhere*, so `core/router/models.json` self-classified as `collateral_config` and was auto-grantable. Collateral now requires the matching directory prefix (`config/*`, `tests/*`, `docs/*`); `core/`, `scripts/`, `plugins/` are `structural` regardless of extension. The security floor is unchanged.

## Amendment v2 (2026-06-14, #842) — discovery contract: design owns scope, impact finds consequences

The scope-governance model requires an **upstream scope enumeration** that is exhaustive before `build` expands. With `plan_impact_cycle`, plan's `steps[].files[]` was the baseline — a strategic prediction made before the implementation exists. This Amendment formalises the two-layer discovery contract:

**Layer 0 — Exhaustive enumeration (design stage, ADR-841 mandate):** design actively searches the repo (Read/Grep/Glob) and produces a `\`\`\`scope` fenced block covering every file the change touches, invalidates, references, validates, documents, or assumes. The scope block is the authoritative write-scope baseline that `build` and the resolver operate against. plan.json's `steps[].files[]` is a seed hint; design's scope block supersedes it.

**Layer 0.5 — Post-design adversarial check (impact stage):** impact reads design.md's scope block and adversarially finds **post-design consequences** — files the change affects that design missed. Impact is NOT re-enumerating from plan.json; it is challenging design's already-comprehensive scope block. This is consequence-finding, not symbol-grep from a file list.

**Cycle topology change (`design_impact_cycle`):** `plan_impact_cycle` (plan→impact, 5 iter) is replaced by `plan` (leaf) + `design_impact_cycle` (design→impact, 3 iter). The cycle feedback edges mirror #773's lesson: impact gap-report → `design.prior_impact_feedback` (so design expands its scope block); design self-edge → `design.prior_design` (so design refines rather than re-creates). plan remains a leaf; it no longer receives cycle feedback, which simplifies its prompt and removes the re-plan regression risk (#773).

**Deterministic floor unchanged:** the `_impact_scope_prefilter` (shape-change-golden + shape-change-numeric CLAUDE.md mandates) continues to run in impact, using plan.json as secondary input. The floor is not weakened by the primary-source change.

## Amendment v3 (2026-06-14, #879 / REC-1) — build requests needed collateral on verdict=pass; honesty

The #842 dogfood exposed a recovery gap orthogonal to v1's *created*-collateral lane. Build emitted a `scope_expansion_request` only when it produced **no** in-scope diff (`empty_diff`, Path A) or **created** a file (Path B). When build did **valid in-scope work** (`verdict=pass`) but the full suite was still red because an *existing* out-of-scope file (e.g. a test pinning an old value) needed changing, there was **no channel** to request it: build converged a clean `pass` while the suite was red, and the cycle ground to `max_iterations`.

- **Build asks even on `verdict=pass` (extends Layer 3).** A new branch (`_build_pending_collateral_request`) fires when `verdict=pass` AND the prior-assessment feedback names out-of-scope files the change requires. It reuses the Layer-3 detector + evidence machinery (`_build_detect_out_of_scope_files` + `_build_scope_expansion_request`): collateral classes carry a verified evidence token and are auto-grantable; source files are classified `structural` and the resolver denies/escalates them (build only *constructs* requests — the floor is enforced by the resolver, unchanged). Mutually exclusive with Paths A/B.
- **Honesty signal.** When this branch fires, the build summary carries `reason=scope_request_pending` + `out_of_scope_files[]`. Build does not report a clean terminal "complete" while it has identified out-of-scope files it has not requested. The cycle stays non-converged (the #847 `test_assessment` guard already forbids `verdict=pass` while `test.failed>0`), so the request is resolved between iterations: grant → next iter fixes the file → converge; deny → `blocked_on_scope` clean abandon. Never a loop.
- **Stage-agnostic.** As in v1, the request/resolve mechanism is not build-specific; the `_build_pending_collateral_request` shape is the template for future file-mutating agent-loop stages (cq-cycle, cq-backtrack).

## Amendment v4 (2026-07-06, #1265) — census baselines against the intake untracked snapshot

The scope-census swept the *live* working tree (`git add -N .` → `git diff --name-status HEAD`), so a **pre-existing untracked stray** — a file left in the tree by a PRIOR run, present before this run's intake, never created or touched by *this* build — was intent-added, surfaced as a status-A path, classified out-of-scope collateral, and raised `build.scope.violation` (`created: true`). That single unrelated stray then zeroed the *entire* `diff.patch` and skipped the commit, discarding the legitimate in-scope work too (`#1214` dogfood, run `20260706155412-97543`; the same stray that derailed `#945`-run-1). The census must only judge **this run's delta**.

- **Intake snapshots the pre-existing untracked set (run-start ground truth).** `intake` writes `${state_dir}/intake-untracked-baseline.txt = git ls-files --others --exclude-standard -z` and emits `intake.untracked_baseline.captured count=N`. Captured **unconditionally** — even under `ZBUILD_INTAKE_ALLOW_DIRTY=1` (the dogfood path where strays enter), which is exactly when the snapshot is needed.
- **Build's census excludes pre-existing untracked paths.** Build loads the snapshot (`_build_load_preexisting_untracked`, materialized to a sorted temp for bash-3.2-safe `grep -Fxq`) and (a) does a **selective `git add -N`** that intent-adds only untracked paths *absent* from the snapshot — a stray never enters `diff.patch` or the census; (b) as defense-in-depth, the census loop `continue`s (no violation, no `scope_violations_created`) for a status-A path in the snapshot. Fallback: no baseline file (resumed / non-intake run) → legacy blanket `git add -N .`.
- **Pre-existing untracked ≠ build-created collateral.** A path in the intake snapshot is *out of judgment*, distinct from the v1 build-*created* (status-A, absent from the snapshot) collateral lane, which STILL raises `build.scope.violation` + `scope_violations_created` and flows through the governed grant/deny resolver unchanged. This is a path-set exclusion ("didn't create this run"), not a content-hash refinement (deferred — a stray the build *modifies* is a rare edge, out of scope for #1265).
- **Interactions preserved.** The `#827` path (revert only OOS, preserve in-scope diff — since #2185 on every scope violation, not only `router_rc >= 2`; see the #2185 amendment) is unaffected — the census skip only removes pre-existing strays from the OOS set. The `#870`/`#840` governed expansion is unchanged.

## Amendment v5 (2026-09-24, #2185) — a scope violation keeps the in-scope work, whatever stopped the router

Layer 3 already said build emits its request "alongside its in-scope diff". The code kept the in-scope diff only on the `#827` path, keyed on `router_rc >= 2`, and zeroed the diff and skipped the commit otherwise. Since #1208 the router returns **0** on a timeout and reports it through `_ROUTE_LOOP_TERMINATED_REASON=router_timeout`, so the `#827` branch could never fire: the #1849 run (Actions 35949629759) lost a 45-minute build attempt to one out-of-scope doc edit.

- **Every scope violation** reverts only the out-of-scope paths (restored from HEAD, or removed with their intent-to-add entry when build created them), keeps the in-scope diff, and **commits it** — `commit.sh` stages plan files only. Build no longer reads the router's rc for this.
- **The violation stays reported**: verdict `scope_violation`, `scope_violations[]`, and the `scope_expansion_request` the cycle resolves as before.
- Event `build.timeout.partial_work_preserved` is replaced by `build.scope.inscope_preserved`.

## Amendment v6 (2026-11-09, #2508) — §8: build never touches the test folders, and has no other file list

#1805 run 42556446368 ended on a scope violation build did not commit. Test-author's new test needed a template nobody listed; its commit took only design's listed test files, the template was left in the tree, and build's scope check counted it as build's (`build.scope.violation … status=A`, then `cycle.scope.denied`, `blocked_on_scope`) with three hours left. In the same run build removed a guard to answer a lens and rewrote `pipeline-resume-test.sh` to match, because its scope list allowed both. The list this ADR governs was the Context's "prediction made before the implementation exists" — it failed both ways at once.

**§8.** Who may change what is decided by one line, the repository's test folders (`scripts/lib/test-paths.sh`: the engine's `config/test-paths.txt`, replaced by a repository's `.zbuild/test-paths.txt`), never by a list a stage wrote:

- **Test-author owns the test folders.** It writes the tests, and any helper file they need (a fixture, a template, a test helper), wherever they belong in them. Its commit takes every file it changed inside the test folders — new, changed or deleted — and nothing outside them (ADR-069 §11).
- **Build may change any file outside the test folders, and none inside them.** It has no other file list: no design scope block, no `plan.files[]`, no grant. *(Amended by ADR-075 §2, 2026-11-26 and 2026-12-14: outside the test folders, a file build changes must be held by a design step's areas, or it is a finding and taken out — the design's steps are the list.)* A change build makes inside the test folders is put back after its call — a tracked file restored from HEAD, a file it created removed — and reported (`build.scope.violation`, `scope_violations[]`, a finding its next try is shown); everything else it changed is kept and committed (v5). A scratch file it created (`*.bak`, `*.orig`, …) is removed, as before (#1789).
- **A test that should change is a finding for test-author.** Build answers its finding `not mine — the test must change: <test file>: <why>`; like `wrong — the test is wrong: …` (#2441), that answer becomes a finding on `build-tests-result.json` for the stage that owns the tests.
- **What build changes is checked by issue-acceptance, not a list.** Issue-acceptance names each part of the change that no requirement asks for, as a finding for build (ADR-072 §3, amended by #2508).
- **Build asks for no more files.** There is nothing to widen: Layer 2 (`scope_policy` on a cycle), Layer 3 (`scope_expansion_request`, the collateral classes, the evidence check, the resolver, `blocked_on_scope`), Amendments v1–v3 (created, edited and pending collateral requests) and v2's discovery contract (design enumerates the write scope) are superseded. A template's cycle no longer reads `scope_policy`. The engine reports and exports no per-run file list (`scope_files`, `ZBUILD_SCOPE_ALLOWLIST`).
- **What the repository defines as off limits is put back too.** A file build changes or creates that is outside the repository, inside `.git/`, or on the repository's own list (`.zbuild/private-paths`), is put back exactly as a change inside the test folders is (a file moved into them is put back whole — the file it moved from is restored): restored or removed, reported in `scope_violations[]`, and shown to its next try as a finding. Nothing else is: not the engine's default private files (ADR-043's list decides what a stage is shown, not what build may change — a tracked `.npmrc` is build's to change; a gitignored file is never committed), and never a file for its name alone (ordinary code whose name holds "secret" or "credential"). A secret value in what build commits is caught by build's own scan. `legacy-DoNotUse/` needs no rule: a run's worktree leaves it out (ADR-059 §2).
- **Layer 1, the security floor (`scope_floor_denied`), stays for per-repo prompt overrides** (ADR-032). Build does not use it: its name rules would put ordinary code off limits. v4 (pre-existing untracked files are not build's) stays.

## Enforced by

- Layer 1 (the security floor) → `tests/unit/scope-governance-test.sh` (legacy, secrets and out-of-repo paths are on the floor; ordinary paths are not)
- v4 (#1265: a file untracked before the run is not build's) → `tests/integration/build-preexisting-untracked-not-violation-test.sh`
- v5 (#2185: the rest of build's change is kept and committed) and §8 (build never touches the test folders) → `tests/integration/build-never-touches-tests-test.sh` B1 (a changed test file is put back), B2 (a created one is removed), B3 (each is reported), B4 (build's changes outside the test folders are committed, with no file list), B5 (build's prompt has no scope list, and says it may change any file outside the test folders and none inside), B6 (a "not mine — the test must change" answer is a finding for the stage that owns the tests), B7 (no request for more files; its next try is told the change was put back), B8 (a path on the repository's own list, inside `.git/` or outside the repository is put back, reported, named in a finding and never committed; the engine's default private files and ordinary code whose name holds "secret" are kept and committed), B9 (a file moved into the test folders is put back whole: the moved copy goes and its source is restored, never committed as deleted)
- §8 (test-author owns the test folders) → `tests/unit/test-author-owns-test-folders-test.sh` O1–O4
- §8 (issue-acceptance checks what build changed) → `tests/unit/issue-acceptance-records-test.sh` IAR6 (was issue-acceptance-unasked-test.sh U1–U4 — #2679)
