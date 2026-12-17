# ADR-054: Stage Contract

**Status:** Accepted (2026-08-09); amended 2026-12-17 (#2754, §5: the primary output is the stage's one output file, its verdict first, then its records); amended 2026-12-12 (audit C2, §4: a stage outside any loop ends the run when it failed by the records; §6a: progress is records, answers or files, and a finished try with a finding waiting on it is run again — ADR-077); amended 2026-12-10 (#2679 follow-up, §6a: a try that changed nothing hands nothing on); amended 2026-11-26 (#2627, §6a: a done after an earlier try's change stands); amended 2026-11-26 (#2616, §6: a flow with no loop names a stage's stop as a loop does); amended 2026-11-24 (#2607: §6 a loop member's stop is named and cleaned); amended 2026-11-24 (#2605: §6a the test stage's copies have their own git); amended 2026-11-22 (#2586: §6a progress is a change to the repository's tracked files); amended 2026-11-20 (#2573: one shared, forgiving reader of test output); amended 2026-11-18 (#2563: the run watchdog signals only the runner's own tree); amended 2026-12-13 (#2737, ADR-078 §6: `type: parallel` is gone; what this ADR says of a parallel group is history, and a map runs stages at once); amended 2026-12-12 (audit C1, ADR-077: the #2607 "or whose result is terminal", the field-name collision paragraph and §4a rows 5, 6 and 8 no longer hold; a stage failed is the one failed rule).
**Date:** 2026-08-09
**Issue:** #1820
**Amended:** 2026-12-16 (#2743) — §4: the guard holds every file a guarded engine file loads from its own folder; the YAML reader's missing file is rc 1; one file reads a child's raw status (Amendment at the end).
**Amended:** 2026-11-08 (#2493) — §7: a signal that arrives while a signal handler runs is ignored, never handled inside it (Amendment at the end).
**Amended:** 2026-11-07 (#2487) — §6a: a first try that ends `unusable` is run again, even when it changed nothing.
**Amended:** 2026-11-08 (#2489) — §7: a stop watches a child it has stopped until it is gone, never `wait`s on it (Amendment at the end). Previously amended 2026-10-31 (#2439) — §6a: the engine runs ANY stage again, from plugin_hook_call; the default `retry:` is 1; a stage never repeats a model call itself (Amendment at the end). Previously amended 2026-10-24 — §7: a signal stops the running stage instead of waiting for it to end. Previously amended 2026-10-13 (#2366) — §6: result contract 3 carries ONE word, `outcome`, from one closed list the engine owns (Amendment at the end). Previously amended 2026-10-07 (#1798) — §4: a leaf stage whose verdict is fail-class ends the run unless its template marks it `blocking: false` (Amendment at the end).
**Amended:** 2026-09-16 (#2111) — §6: a rate limit observed by the router resolves to `unavailable`, not `throttled`. The engine now enforces `halt_unavailable` on the cycle dispatch path (it was announced only): the run ends `aborted` with `reason=llm_rate_limited` and the reset text under `.rate_limit.message`, state persisted for ADR-050 resume. `throttled` stays in the closed set with no rate-limit emitter. Waiting and retrying re-entered the same limit for five iterations on #1840/#1841, re-verifying an unchanged tree each time.
**Amended:** 2026-08-23 (#141) — §7: the three-actor table is run-keyed in every row; the **issue** is a second scope, and `release` gains the `always-run` attribute plus a `persist` sibling (ADR-059).
**Amended:** 2026-08-23 (#1920) — §7: the `release` "deletes nothing" promise scoped to the run's own lifecycle; operator-invoked reclamation (`zbuild cleanup --state-dirs`) named as a third actor with its own clock and guards.
**Amended:** 2026-08-12 (#1862) — §3.1 added: the engine exports dispatch identity (`ZBUILD_CURRENT_STAGE`, `ZBUILD_PLUGIN`, `ZBUILD_PLUGIN_KIND`, `ZBUILD_PLUGIN_DIR`) at `plugin_hook_call`, scoped to one dispatch. A plugin is self-defining about what it is and can never be self-defining about which stage it serves. `ZBUILD_PLUGINS_ROOT` is explicitly excluded; identity is scrubbed by `env-scrub` per ADR-024, not exempted from it.
**Amends:**
- ADR-001 — the stage contract is two hooks (§1), rc ∈ {0,1} (§4), and one result file (§5). The rc=1→`kind: recovery` routing is deleted; it was never implemented and no recovery plugin was ever registered.
- ADR-021 — verdict and disposition are separated (§6); the informally-inherited `pass|warn|fail|unknown|error|corrupt_diff|block` set, which carried both axes in one string, is replaced.
- ADR-025 — the runner still owns the trap, but `cleanup` is no longer an abort-only notification: it is dispatched by a `teardown` stage with a `scope` (§7).
- ADR-045 — superseded by the same verdict/disposition split (§6).
**Related:** ADR-001 (plugin contract), ADR-013 (canonical stage list), ADR-017 (per-stage router config), ADR-047 (stage-agnostic mechanics — the parent principle this extends), ADR-055 (inter-stage data contract v2), ADR-056 (run+cleanup-only lifecycle)

## Context

**This ADR is a specification, not a description.** It states the contract Phase 0 (#1819) implements; each section names the issue that delivers it. Where the engine does not yet behave this way, that is recorded as the gap it is — the whole reason for writing it down.

ADR-001 defined the general plugin contract for all plugin kinds. The stage-bound subset was never extracted, and the parts of ADR-001 that touched it were aspirational in a way nothing ever reconciled:

| ADR-001 said | The engine did |
|---|---|
| Four hooks: `init`, `run`, `finalize`, `cleanup` | Five `plugin_hook_call` sites, **all `run`**. Three of the four were never called — including `cleanup`, which 20+ plugins nevertheless implement. |
| `rc=1` routes to `kind: recovery` plugins; `rc=2` is fatal | **No recovery plugin has ever been registered.** Stages return 5, 8, 9, 10, 11, 143. |
| `valid_verdicts` declares a plugin's vocabulary | ~~**No engine code reads it.** Adoption: 1 of 25.~~ **Closed by #1708**: adoption is 25 of 25, and `scripts/lib/lint-verdict-classify.sh` *(removed with what it tested)* fails the build when a declared verdict is not classified. |

The pattern is one defect, not three: **a declaration nothing enforces.** An unknown verdict draws a yellow glyph; an undeclared hook returns `0` silently; a zero-byte artifact passes the fail-closed scanner. Unrecognized is never a failure, so the document and the engine were free to drift apart for the life of the project.

ADR-054 fixes the call and response surfaces — hooks, arguments, exit codes, the result file, and the verdict/disposition split. ADR-055 fixes the data and declaration surfaces. Together they are the interface Phase 0 enforces.

### Why this precedes the rest of Initiative 1.3

Initiative 1.3 (#1818) is one defect wearing different clothes across seven phases: the engine and its stages have no enforced interface. Phase 1 (#1794) makes a failing leaf stage stop the run — the single most valuable change in the milestone, and **unshippable without this contract**.

Today a router timeout surfaces as `verdict=error`. Make a failing verdict terminal without first separating *what happened* from *what to do about it*, and a network hiccup on `intake` or `impact` becomes a dead run. `interrupted` and `throttled` exist so that the same event can stop a run that is genuinely broken and retry one that merely stalled. That is the whole reason the disposition vocabulary (§6) is a declared field rather than a string the engine re-interprets.

The same dependency runs through the rest: Phase 3 cannot enforce declarations that were never load-bearing (ADR-055), Phase 4 cannot safely delete code whose reachability nothing can prove, and Phase 5's acceptance work measures assertions against a result file whose shape this ADR fixes. **Every phase either depends on this contract or is a consequence of not having had one.**

## Decision

### 1. The call surface: two hooks

The contract has exactly **two** hooks:

| Hook | Required | Invoked by |
|------|----------|------------|
| `run` | Yes | Every stage dispatch |
| `cleanup` | No | A `teardown` stage, with a `scope` (§7) |

`init` and `finalize` are deleted from the contract. ADR-056 (#1828) carries out that deletion and owns the resulting lifecycle — including registration-time enforcement of `run` and the `rc=3` sentinel that distinguishes an absent optional hook from one that ran. This ADR does not restate those rules; it specifies the two surviving hooks' arguments (§2) and `cleanup`'s trigger and scope (§7).

**What was true before this contract.** Three of the four hooks ADR-001 documented were never called: there are five `plugin_hook_call` sites in the engine and every one passes `run`. `init` and `finalize` were dead. `cleanup` was also dead — never dispatched by anything — yet **20+ plugins ship one**, written to a documented interface and drifting untested for the life of the project. That is the failure mode this ADR exists to end: a document describing a lifecycle the engine implemented one fifth of, with nothing reconciling the two.

### 2. Hook signatures

```
run(stage_id, state_file, resolved_inputs)
cleanup(stage_id, state_file, scope)
```

- `stage_id` — the dispatching stage's id.
- `state_file` — absolute path to `pipeline-state.json`. Plugins derive `state_dir = dirname($2)` and `artifacts_dir = $state_dir/artifacts`.
- `resolved_inputs` — the engine resolves every input the manifest declares and hands them over. **A plugin never rebuilds a path.** Delivered by #1826; until then a plugin reads its declared inputs itself.
- `scope` — `release` or `purge` (§7).

### 3. Runtime environment

Run-time context is passed via env vars exported by the runner — never via positional args. The current set for stage-bound hooks:

| Env var | Set by | Available to |
|---------|--------|--------------|
| `ZBUILD_GOAL` | runner | all hooks |
| `ZBUILD_ISSUE` | runner | all hooks (empty string when absent) |
| `ZBUILD_RUN_ID` | runner | all hooks |
| `ZBUILD_TARGET_PLATFORM` | runner (fanout strategy) | role-resolved hooks only |
| `ZBUILD_CURRENT_STAGE` | `plugin_hook_call` (§3.1) | all stage-bound hooks |
| `ZBUILD_PLUGIN` | `plugin_hook_call` (§3.1) | all stage-bound hooks |
| `ZBUILD_PLUGIN_KIND` | `plugin_hook_call` (§3.1) | all stage-bound hooks |
| `ZBUILD_PLUGIN_DIR` | `plugin_hook_call` (§3.1) | all stage-bound hooks |

`ZBUILD_CURRENT_STAGE` (PR #438) is the key the per-stage router knob resolver uses to look up `router.timeout_s`, `router.max_turns`, `router.max_iterations`, `router.retries`, and `router.tier` (ADR-017).

#### 3.1 Dispatch identity — amended 2026-08-12 (#1862)

**The engine states, for exactly the span of one dispatch, which stage this is and which plugin serves it.** The single export point is `plugin_hook_call` (`core/plugin-registry/lifecycle.sh`; the exports are in `_plugin_hook_call_once`, `core/plugin-registry/hook-call-once.sh`, split from it under ADR-076).

| Variable | Value | Source |
|---|---|---|
| `ZBUILD_CURRENT_STAGE` | the dispatching stage's name | `stage_id` — `$1` of the hook signature (§2) |
| `ZBUILD_PLUGIN` | the serving plugin's `id` | `$plugin_dir/manifest.yaml` |
| `ZBUILD_PLUGIN_KIND` | the serving plugin's `kind` | `$plugin_dir/manifest.yaml` |
| `ZBUILD_PLUGIN_DIR` | the serving plugin's directory | `$1` of `plugin_hook_call` |
| `ZBUILD_UNIT` | this unit's own name: the stage, or `<stage>.<element>` for a map member — `<stage>.<role>.<element>` when the map runs more than one role (amended 2026-10-03, #1706) | `stage_id` plus the element the map generator bakes into the work unit |

**Why the engine and not the plugin.** A plugin is self-defining about *what it is* — `scripts/lib/plugin-bootstrap.sh` resolves `_ZBUILD_PLUGIN_DIR` from the plugin's own `BASH_SOURCE`, needing no engine. It can never be self-defining about *which stage it is currently serving*. Stage name, role and plugin id are three distinct namespaces and only the template holds the mapping: `review_lenses` (stage) is served by `review-lens` (plugin id) via role `review_lens`, and under `map:` all six lens members receive that one stage name. Everything keyed to the flow — the run timeline, `stage_statuses`, the per-stage router knobs — needs the stage name; introspection yields only the plugin id.

The engine's answer cannot differ from the plugin's own: `plugin_hook_call` sources `plugin.sh` from the same directory it stamps, and reads `id`/`kind` from the same manifest the plugin would. It is the plugin's answer plus the axis the plugin cannot reach.

**Why `plugin_hook_call`.** It is the only site reaching all four dispatch arms. The `map:` arm executes a generated standalone script (`core/pipeline/strategies/common.sh`) that the runner cannot export into — but `plugin_hook_call` is that script's last line.

**Lifetime is one dispatch.** Declared `local -x`, not `export`. This reaches the lifecycle's own `plugin.*` emits (which fire outside the plugin subshell), reaches the subshell and anything it spawns, and unsets on return. Identity from stage *N* must not be visible during stage *N+1*; a plain `export` would trade a blank field for a stale one.

**Each unit has its own name — amended 2026-10-03 (#1706).** Under `map:` every member receives the group's stage name, and that stays: the group is what template settings (router budgets, retries) are looked up by. But the members run at the same time, so anything a member writes or emits under the stage name alone collides. #2032 run 37066151065 lost red-team's diagnosis this way: the router named its error record `review_lenses-sync-error`, and the correctness lens's record overwrote it. So:

- `ZBUILD_UNIT` is `<stage>.<element>` for a map member (the declared element, or the platform for a map over platforms) and the stage name otherwise. It lives for one dispatch, like the rest of this table. A stage dispatched from inside a member is named by its own stage. Enforced by `tests/unit/unit-name-test.sh` U1–U3.
- An engine event emitted inside a member carries `unit` in its envelope; an event outside a map carries no `unit` key, so every other envelope is unchanged. Enforced by U4.
- Per-member records are named by the unit; the router's error record is the first (`<unit>-sync-error`). Enforced by U5. The router's throttle and turn-budget markers stay keyed by stage, because the runner reads them at the group level, outside the members.
- A map that runs more than one role runs every role on every element, so the role is part of the name: `<stage>.<role>.<element>`. Enforced by U7.
- **Two units with one name never start together.** A map whose members would share a name is refused before any member starts (rc 1 — failed, per §4; the `strategy.unit_name_conflict` event names the duplicate). Enforced by U6.

**Two owners, two questions, deliberately not merged.** `_ZBUILD_PLUGIN_DIR` (plugin-owned, set at source time) answers *where are my files on disk* and must keep working when a plugin is sourced with no engine present. `ZBUILD_PLUGIN_DIR` (engine-owned, set at dispatch) answers *who is this dispatch for*. In production they are always equal. Plugin code uses the former to locate its own assets; shared engine libraries use the latter to know whom they serve.

**`ZBUILD_PLUGINS_ROOT` is not identity and is not set here.** Every reader spells it `${ZBUILD_PLUGINS_ROOT:-<repo default>}` — it is an operator override, and ADR-024 / `scripts/lib/persona-resolve.sh` forbid relying on it as a root. Engine-setting it would convert an override into a permanent pin. Derive from `ZBUILD_PLUGIN_DIR`.

**Identity does not survive `env-scrub`.** Per ADR-024 the claude spawn is a fresh-user-shell subprocess that must not see `ZBUILD_*` pipeline state, and identity is pipeline state. Every consumer — the router's knob resolver, `stage_io_begin`, envelope stamping — runs in the parent scope before the spawn. `_zbuild_make_fresh_shell` scrubs identity along with everything else, and a regression guard asserts it.

#### 3.2 Context is not data — added 2026-08-12 (#1768)

The variables in §3 and §3.1 are **engine context**: they describe *the invocation*, not *the work*. Everything a stage consumes that describes the work is a **declared input**, resolved by the engine and handed to `run` (ADR-055 §1).

| | Examples | How a stage gets it |
|---|---|---|
| **Context** — describes the invocation | run id, issue number, current stage, plugin identity (§3.1), cycle iteration, map element, target platform, state dir | ambient environment |
| **Data** — describes the work | a scope manifest, a plan, a diff, gate results, the issue body, the goal, the working tree | a declared input |

The discriminator: **would a different template give this a different value for the same work?** Yes → context. No → data.

This line matters because it was not drawn. Exactly one stage declares an external input today while ten plugins read `ZBUILD_ISSUE` straight from the environment — the issue body and the goal are *data*, arriving through the context channel, declared nowhere and checkable by nothing. ADR-055 §1.2 moves them; the variables above stay where they are.

### 4. Exit codes (rc)

Exit codes are **binary — everywhere, not only at the plugin boundary**:

| rc | Meaning |
|----|---------|
| `0` | Success |
| `1` | Error |

ADR-001 §"Error semantics" declared `rc=1` routes to `kind: recovery` plugins and `rc=2` is fatal. This routing was **never implemented** at the stage-dispatch layer. No recovery plugin has ever been registered. `rc=1` at the stage-dispatch layer has always been a terminal error. The rc table in ADR-001 is superseded.

`rc=0` means "my result file is on disk, read it." `rc=1` means "I failed — read my result if present; if it is absent I died, and I am `broken`." **`rc=0` with a missing or unparseable result is a structural failure, not a warning.**

Everything anything needs to say beyond those two facts belongs in the result file (§5), not in an exit code.

**This binds engine-internal paths too.** The engine currently signals through a private rc vocabulary — `5` blocked, `6` cycle_abort, `8` blocking_member_failure, `9` llm_unavailable, `10` scope_too_large, `11` route_back, `130`/`143` signal. It is a vocabulary that grew one caller at a time, each reader mapping it differently, and it fails the same way the plugin-side table did: `cycle_orchestrator_run` special-cases only `8`, `11` and `130` and collapses every other abort rc to `4` (`config_invalid`), so a `cycle_abort` and a SIGTERM both surface as a configuration error. #1225 fixed that collapse for `11` alone.

An integer channel with no declared vocabulary cannot be enforced, which is the defect this whole ADR exists to remove — exempting the engine from its own contract would reproduce it one layer down.

So the control flow those codes carry moves onto declared channels: `disposition` (§6) for recoverability, and explicit routing state for the bounded backward edge (ADR-045) and blocking-member halt (ADR-013). Those mechanisms keep working; what changes is that a reader consults a declared field instead of re-interpreting a number. **#1823 owns the narrowing and the designs that re-home each signal**, and its acceptance is the enforcing check: no engine path returns or interprets an rc outside {0,1}, with a guard test enumerating the call sites.

#### 4a. Where each signal goes (delivered by #1823)

The destination is never new. Every one of these already had a declared channel the engine was setting alongside the number; the re-homing is to *read the word instead of the integer*, which is why `dispatch_rc_legacy_reason` names the vocabulary rather than inventing one.

| rc | Re-homes onto | Owner |
|----|---------------|-------|
| `130`/`143` signal | `interrupted` (§6) — and the ADR-025 `.abort.signal` sentinel, which already carries abort across subshells | #1823 |
| `124` timeout | `interrupted` (§6). Never reaches the runner today: the router absorbs it and publishes `_ROUTE_LOOP_TERMINATED_REASON=router_timeout` | #1823 |
| rate limit | `unavailable` (§6) since #2111 (was `throttled`, #1823): the run ends, resumable when the limit resets | #1823 / #2111 |
| `9` llm_unavailable | `unavailable` (§6) — "halt; operator action required" is what rc=9 already meant | #1823 |
| `10` scope_too_large | `exhausted` (§6) — "more budget, or the work must shrink". The matching *verdict* string migrates in #1832. **(superseded 2026-09-25 by §6a / #2187 — now `out_of_turns`)** | #1823 / #1832 |
| `11` route_back | ADR-045 routing state (`_CYCLE_ROUTE_BACK_*`, `cycle.route_back`). The `route_target` vocabulary is #1767 | ADR-045 / #1767 |
| `8` blocking_member_failure | ADR-013's `blocking:true` halt and ADR-021's `disposition: terminal` member contract | ADR-013 / ADR-021 |
| `5` blocked | `_CYCLE_LAST_TERMINATED_REASON ∈ {blocked, no_committed_changes}` + `cycle.blocked` (ADR-021 #528/#1265) | ADR-021 |
| `6` cycle_abort | `_CYCLE_LAST_TERMINATED_REASON=cycle_abort` + `cycle.complete reason=` | ADR-021 |
| `4` config_invalid | `cycle.config.invalid` at load; the runtime collapse-to-4 catch-all has no channel and is a known gap | ADR-021 |

**`5`, `6`, `8`, `11` and `4` deliberately map to NO disposition.** They are control-flow decisions the cycle made, not statements about whether a stage got far enough to produce a verdict worth reading. Forcing them into §6's set would be exactly the invented default this ADR forbids.

**Two recorded discrepancies, both resolved by #1860 (2026-08-20).** ADR-026 said `cycle_abort` is rc=5 in four places, while ADR-045, this ADR and the code all say 6 — #1860 annotated the four stale sites as historical. And `_cycle_handle_terminal_rc` had a `130)` arm but no `143)` arm; #1860 merged them into `130|143) reason="aborted"` so SIGTERM and SIGINT agree at the orchestrator fan-in as well as at the dispatch boundary.

#### 4b. Coexistence: v1 keeps its rc, v2 is narrowed

**(superseded 2026-10-08 by the #1850 amendment below — v1 is refused at load; every stage is narrowed; the inventory is zero)**

**The narrowing is gated on `result_contract`, not applied to every plugin at once.**

A v1 plugin's exit code is still its *only* channel. `plan` reports `scope_too_large` as rc=10 and has no result field in which to say it; `design`, `validate` and `monitor` all `return 2` for a missing `state_file` per ADR-001 §Runtime. Narrowing every plugin today would delete the meaning of all 25 in a single step, and the engine would keep running past conditions that currently stop it — an oversized scope would no longer abort.

So:

| Stage speaks | rc | Held to the `disposition` dictionary? |
|---|---|---|
| `result_contract: 1` (today's 25 plugins) | passes through **unchanged** | No — it declares no disposition, and absence is not an off-set word |
| `result_contract: 2` | narrowed to **{0,1}** | Yes — an off-set word is a structural failure carrying `contract_violation:unknown_disposition:<word>` |

A v2 stage has somewhere else to say everything its rc was carrying, which is precisely what makes narrowing safe for it and unsafe for the others. This is the same versioned coexistence §6 already uses for the vocabulary — consulted at `result_contract >= 2` and nowhere else — and the same one §5 uses for strictness.

The classification of an `rc=1` that left no result (§4a) is **additive and applies to both versions**: an unmigrated stage gets an honest `interrupted`/`throttled`/`broken` on the disposition channel today, with no change to the rc it reports.

**End state.** #1850 drops the v1 reader, the version gate and the legacy mapping together. At that point narrowing is unconditional, every stage is held to the dictionary, and the guard's enumerated inventory goes to zero — becoming the plain rule stated in §4. Until then `tests/unit/dispatch-rc-guard-test.sh` ratchets it: a count may fall, never rise, so the vocabulary cannot grow while it is being retired.

### 5. The result file

One file. The primary artifact declared in the stage's manifest (`outputs[primary: true]`), read after `run` returns. Mandatory keys:

| Key | Meaning |
|-----|---------|
| `result_contract` | Version of **this contract** the file speaks |
| `verdict` | The stage's own word for what happened (§6) |
| `disposition` | What the engine should do about it (§6) |
| `reason` | Mandatory free text — rendered to logs and terminal, **never branched on** |

Plus `data: {}` — open, namespaced, and never interpreted by the engine.

`result_contract` is **not** `schema_version`. `schema_version` is the artifact's own schema version and is independent: `build-summary.json` has been at `4` since #602. Conflating the two silently reinterprets every existing artifact.

Delivered by #1821 (landed); version negotiation by #1824.

### 6. Verdict and disposition are different axes

Conflating these is the defect this section exists to prevent — `pass|warn|fail|error` is the **verdict class**, and naming it "disposition" is what left the engine re-deriving recoverability from a word that never encoded it.

**`verdict`** is the stage's own vocabulary — `approve`, `request_changes`, `incomplete`, `empty_diff`, whatever that stage means. It is **declared per-plugin** in the manifest's `valid_verdicts`, and a verdict outside a plugin's declared set is a structural failure (#1708). The engine does not hold a global verdict list.

**`disposition`** is a closed set, owned by the engine. Each word exists only because the engine acts differently on it:

| Disposition | Engine response |
|-------------|-----------------|
| `complete` | Nothing went wrong |
| `interrupted` | Retry as-is |
| `throttled` | Wait, then retry (retained; no rate-limit emitter since #2111) |
| `exhausted` | More budget, or the work must shrink. **(retired 2026-09-25 by §6a / #2187 — now `out_of_turns` or `timed_out`, response: retry)** |
| `unavailable` | Halt; operator action required — a rate limit lands here (#2111): the run ends `aborted/llm_rate_limited`, resumable |
| `broken` | Halt; it is a defect |

Recoverability is therefore a **declared field**, not a guess re-derived from a verdict string. `did_not_finish`, `empty_diff`, `scope_too_large` and `inert_build` migrate out of `verdict` into `disposition` (#1832).

The engine owns the response table and every predicate derived from it (`core/pipeline/disposition.sh`, #1822). **Retry is a property of the disposition, not of the stage** — no plugin declares its own retry policy. An off-set word is a structural failure carrying `contract_violation:unknown_disposition:<word>`; the reader returns the declared word unchanged rather than substituting a valid member, because a substituted default is the same unenforced-declaration failure one layer down. A dispatch that returned non-zero and left no readable result resolves to `broken` — the engine's own conclusion, held on the reader's return and the dispatch event. **The engine never writes a disposition into a stage's artifact.**

*(Superseded, audit C1: a stage failed is the one failed rule.)* **Field-name collision (recorded, not yet resolved).** ADR-021's member-disposition contract already writes `.disposition` on plugin primaries with an unrelated closed set — `terminal|recoverable|advisory|none` — read by `_cycle_member_terminal_failure` and produced by `spec-acceptance` and `gate-aggregator`. The two axes genuinely differ: ADR-021 asks *"this member's verdict was `fail` — does that stop the cycle?"*, §6 asks *"did the stage get far enough to produce a verdict worth reading?"*. They chain; neither maps onto the other (`terminal` would have to become `complete`, since the stage itself ran fine). The collision is **inert today** because §6's vocabulary is only consulted at `result_contract >= 2` and every ADR-021 producer is v1. Freeing the field name belongs with the plugin migration (#1832), which is where the two would otherwise meet head-on.

This is the section Phase 1 (#1794) waits on. A stage that timed out and a stage that is broken both surface as `verdict=error` today; make that terminal without this split and a transient failure on `intake` kills the run. `interrupted`/`throttled` are what let the engine retry the first and halt the second — and #1823 gates on it for exactly that reason.

This supersedes the informally-inherited `pass|warn|fail|unknown|error|corrupt_diff|block` vocabulary that accumulated across ADR-013, ADR-021 and ADR-045, in which one string had to carry both axes at once. Delivered by #1822.

#### 6a. Amendment (2026-09-25, #2187) — one word per cause; the template owns the retry budget

The rule above — "each word exists only because the engine acts differently on it" — is replaced: **a word exists when a reader needs to tell the cause apart**, and many words may share one action. On #1849 (run 35949629759) every timeout was reported `interrupted`, `broken` covered both zBuild defects and a model's unusable output, and `exhausted` mapped to `escalate`, which nothing implemented — so it silently proceeded.

| Word | Cause | Action |
|---|---|---|
| `complete` | the stage ran; its verdict says how it went | proceed |
| `unusable` | it ran, but its output cannot be used | retry |
| `timed_out` | it ran out of time | retry |
| `out_of_turns` | it ran out of turn budget | retry |
| `interrupted` | an outside signal stopped it | retry |
| `throttled` | a short rate limit, recovering | wait, then retry |
| `rate_limited` | the account's usage limit | end the run, resumable |
| `unavailable` | an external service zBuild depends on is not responding (the model provider, GitHub, the git remote) | end the run, resumable |
| `misconfigured` | the setup is wrong — the operator fixes it | halt |
| `broken` | a defect in zBuild — file a bug | halt |

- **The word never carries a retry count.** The template's per-stage `retry:` sets it (then `ZBUILD_DISPOSITION_REDISPATCH`, then the engine default 3; capped at 5). **(2026-10-31, #2439: the template's `retry:`, else 1; the environment override is gone; see the amendment below.)**
- **A retry continues from the saved work** (each attempt's outputs are archived, #2183) and is taken only while the last attempt changed one of its declared outputs (#2186's per-attempt record). `interrupted` and `throttled` are exempt: an outside signal or a short rate limit says nothing about the work. When the budget is spent the stage is a failed member and the cycle handles it as before.
- **A halting word stops the cycle through the existing member-terminal path**, naming the word and the stage's reason. No new exit code: rc stays ∈ {0,1} (§4).
- A retryable word observed alongside a rate limit on the wire reads as `rate_limited` (#2111).
- **Migrated (#2187 PR 2):** every v2 stage now sends the cause word — a model's unusable output → `unusable`; a scope violation or a false completion → `complete` with that verdict; a setup failure (no model tier, the router's own rc=2 checks) → `misconfigured`; a missing engine-promised input → `broken`. Model-call failures are named in ONE place, `router_reason_disposition` (`scripts/lib/router-rc-classify.sh`), which the router feeds a turn-budget hit as `router_out_of_turns`. `exhausted` is retired and `broken` halts. "Did not finish" is the predicate `disposition_unfinished` (timed_out, out_of_turns, interrupted), not one word. `scripts/lib/lint-disposition-words.sh` (npm run lint + CI Lint) rejects a literal off-set word.

- **Chosen once, not per plugin (2026-09-29, #2225).** A stage records being stopped by a signal through `scripts/lib/stage-signal.sh` (`stage_signal_begin <callback>` / `stage_signal_end`): the callback receives the one word for it, `interrupted` (reason `signal_interrupt`), and the caller's own TERM/INT handlers are put back afterwards. `scripts/lib/lint-stage-signals.sh` refuses a raw TERM/INT trap in `plugins/` (a deliberate one carries `# signal-ok: <why>`). A literal `unavailable` names the external service that is not responding in a `# disposition-ok:` note (`scripts/lib/lint-disposition-words.sh`) — #1837's intake wrote `broken` on SIGTERM and `unavailable` for a closed issue, neither of which an outage or a retry explains.
- **`unavailable` is any external service, not only the model (2026-09-29, #1837).** The word was scoped to the model provider, but the action — end the run, resume when the service is back — is the same whichever outside service is down. GitHub (`gh issue view`, `gh pr create`) and the git remote (`git push`, `git fetch`) land here too. Anything the operator chose or set up — a closed issue, an invalid branch name, a dirty tree, a missing goal — is `misconfigured`: nothing was down.

### 7. Teardown and clean: one code path, two triggers

`cleanup` is **not** an abnormal-exit notification. Scoping it to aborts is precisely what forces every plugin to invent a second teardown path — one for the normal end of work, one for the trap — and the two then drift.

```
plugin.cleanup(scope)      ← only the stage knows what it spawned
      ↑ invoked by
  teardown stage           ← an ordinary plugin, dispatched like any other
      ↑ composed by
  clean.yaml               ← a template
```

Two scopes, one discriminator — **can this be done tomorrow?**

| Scope | Trigger | Does | Never does |
|-------|---------|------|------------|
| `release` | Automatic, at end of work | Frees live resources: kills spawned process groups, closes handles, releases locks | **Deletes nothing** |
| `purge` | Operator-invoked only | Deletes artifacts and staging trees | — |

No → `release`. Yes → `purge`. The rule exists because the inverse destroys evidence: `plugins/tool/test/plugin.sh` `rm -rf`s its staging dir on return and kills nothing, which is exactly backwards — orphaned suites keep running against a deleted tree (#1748).

The runner still owns the process trap (ADR-025); a trap firing does not turn into a `cleanup` dispatch by itself. Delivered by #1829, which depends on #1759 giving the signal traps a single owner.

**Amended 2026-08-23 (#1920) — the "deletes nothing" promise is about the RUN, not about the disk forever.**

`release` deletes nothing, so a run that fails still owns its complete evidence at the moment it ends, and neither a normal exit nor a trap can take that away. That is the promise, and it is unchanged.

It was read more broadly than it says. `purge` was the only named deleter of a run's persisted state, and `purge` is reachable only through `zbuild clean --purge`, so a job folder was in practice permanent — including for the ~190 runs that had already accumulated when #1920 measured it. ADR-058 recorded that as an accepted cost, and named #1920 as the issue that would fix it.

The reclaimer is `zbuild cleanup --state-dirs`. It is a **third** actor and neither trigger in the table above: not the run's own lifecycle, not a scoped teardown dispatch of one run, but an operator sweeping a store on a retention clock. The distinction that matters:

| | `release` | `purge` | `zbuild cleanup --state-dirs` |
|---|---|---|---|
| Acts on | the run that is ending | one named run | every run in the store |
| Clock | none — immediate | none — on request | retention (`--age-days`, default 7) |
| Live run | is the caller | refused while `in_progress` | refused while `in_progress`, and refused for `$ZBUILD_RUN_ID` |
| Resumable run | untouched | untouched | refused unless `--force` (ADR-018) |

No stage and no hook may call it. Building a deletion path into the lifecycle is the thing this section exists to prevent, and reclamation being a separate operator command is what keeps that true.

**Amended 2026-08-23 (#141) — the table is run-keyed in every row; the issue is a second scope.**
See [ADR-059](ADR-059-issue-vs-run-keying.md).

Every actor above is scoped to a **run**: `release` frees the run's live resources, `purge` deletes
the run's persisted state, and `zbuild cleanup --state-dirs` reclaims a run's job folder. That was
complete while a run was the only thing anything was keyed to. ADR-059 keys the worktree and prior
work to the **issue**, so there is now a scope above the run that nothing here names.

Three consequences:

- **`release` gains an always-run declaration and a sibling.** §7's release becomes a template stage
  carrying the `always-run` attribute, and ADR-059 §3 adds `persist` beside it — always-run, later,
  with a longer timeout, because it does network I/O and release must stay fast enough that Ctrl-C
  never hangs. The "deletes nothing" promise is unchanged and now covers both.
- **The issue scope needs the same "refused while `in_progress`" guard the run scope has.** An issue
  directory is reclaimable only when no run of that issue is live — which is the same predicate
  ADR-059 §4's admission lock already computes, and it should be read from there rather than
  re-derived.
- **`purge` follows the same pattern.** It is a deleter like the `clean_*` stages, and there is no
  reason for it to be engine code while its siblings are template-composed.

**An always-run stage's time bound stops the stage, not just the wait — amended 2026-10-04 (#2287).**
Each always-run stage runs under a bound: its own `router.timeout_s` from the template, or
`ZBUILD_RELEASE_TIMEOUT` (default 30 s) when the template sets none. When the bound fires, the
stage and **everything it started** are stopped: the stage is spawned as its own process group, and
the bound sends TERM to the group, then KILL after a short grace. Signalling only the stage's own
PID left the subshell running the hooks alive; a blocked hook outlived the run and wrote into its
state minutes later. The group is KILLed once its leader has exited, so a member that ignores
TERM is not spared when the bound's watchdog is cancelled (#2333). No process from an always-run
stage outlives the run. Enforced by `tests/integration/runner-release-exit-paths-test.sh` SPEC-6
("the blocked hook does not outlive the run") and SPEC-6b ("a hook child that ignores TERM does
not outlive the run").

**A second signal does not cut teardown short — amended 2026-10-29.** Once the first INT or TERM
has started the run's teardown, every later one is ignored until the always-run stages are done:
`timeout` sends its TERM to the run and then to its group, and Ctrl-C is pressed twice. Each
always-run stage is bounded by its own limit, so teardown cannot hang. Enforced by
`tests/integration/teardown-repeat-signal-test.sh`.

**A signal stops the running stage; the engine does not wait it out — amended 2026-10-24.**
Bash runs a trap only once the foreground command returns. The stage used to run in the
foreground, so a SIGTERM sent to the runner alone (not its whole process group) waited until the
stage chose to end — up to its time limit, 15 minutes by default — before any exit path ran. The
engine now runs each stage in the background and waits on it, so the trap runs at once. The trap
that owns the signal stops the running stage and everything it started (`plugin_stop_running`:
TERM, then KILL after 2 s): the runner's, before its exit path, and the cycle's, for the member
running now. A signal that a shell only catches — `timeout` sends its TERM to the run's group a
second time, which reaches the teardown already under way — stops nothing: the stage is waited on
until it ends, and its rc stands. Stopping the stage stops its time-limit watchdog too (amended
2026-10-25): a trap that exits afterwards never returns to the code that stopped it, and it slept
out the limit, then signalled a pid that may belong to another process by then. Enforced by `tests/integration/runner-release-exit-paths-test.sh`
SPEC-4 ("the runner stops without waiting for the stage", "the stage does not outlive the run") and
SPEC-5, and `tests/unit/stage-stop-on-signal-test.sh` S1 (the cycle's trap), S2 (a caught
signal stops nothing) and S4 (no watchdog outlives a stage stopped by a trap that exits).

A stop that lands between forking the stage and recording its pid is not lost (amended
2026-10-25): once the stage is forked, the stop takes it from `$!`; before the fork, it is kept
and acted on when the pid is recorded. And the abort banner reaches the runner's own stderr,
saved at startup, even when the signal lands inside a call made with `2>/dev/null`, whose
redirect a trap would otherwise run under. Enforced by `tests/unit/stage-stop-on-signal-test.sh`
S8–S10 and `tests/unit/runner-abort-banner-stderr-test.sh` B1–B4.

KILL cannot be caught, so a runner killed by it stops nothing: its forked stage and the stage's
time-limit watchdog run on, the watchdog for up to the stage's limit (amended 2026-10-25). A test
that has to KILL a runner therefore kills the runner and every process under it
(`zb_test_kill_tree`). Enforced by `tests/unit/test-kill-tree-test.sh` K1–K3.

### 8. Fail-closed artifact scanner contract

Per ADR-001 §"Fail-closed scanner contract": if a plugin declares `provides.artifact_type` but no artifact exists at `outputs[].path` after `run` completes with `rc=0`, the engine emits a synthetic blocking finding. Absent evidence IS blocking evidence.

### 9. Per-stage router configuration surface

The following router knobs are available per-stage (resolved via ADR-017):

| Knob | Template field | Env var | Default |
|------|---------------|---------|---------|
| `timeout_s` | `router.timeout_s` | `ZBUILD_ROUTER_TIMEOUT` | 300 |
| `max_turns` | `router.max_turns` | `ZBUILD_ROUTER_MAX_TURNS` | 25 |
| `max_iterations` | `router.max_iterations` | `ZBUILD_ROUTER_MAX_ITERATIONS` | 10 |
| `retries` | `router.retries` | `ZBUILD_ROUTER_RETRIES` | 0 |
| `tier` | `router.tier` | `ZBUILD_<ID>_TIER` | manifest `config.tier_default` |

`router.tier` is resolved through the manifest layer (#1252, ADR-017 §8). The others are resolved via `_route_resolve_knob` in `core/router/route.sh`. As of #1816, per-stage router config is resolved through the manifest-declared data path before falling through to the template/global config tiers (back-pointer added to ADR-017).

### 10. Phantom declarations (for the record)

Declared somewhere and read by nothing. Recording them is the point of this ADR: an unenforced declaration is how the contract became fiction.

| Declaration | Status |
|-------------|--------|
| `valid_verdicts` | Was: adoption 1 of 25, **no engine code reads it**. This contract makes it load-bearing (§6). **#1708 closed it**: every manifest with a `primary: true` output declares the key (an explicit `[]` when the plugin writes no verdict), and `scripts/lib/lint-verdict-classify.sh` *(removed with what it tested)* — wired into CI's Lint job and `npm run lint` — fails the build on a declared verdict `verdict_classify` does not classify. It was a gap to close, **not** a field to delete. |
| `rc=1 → recovery routing` | ADR-001 §"Error semantics". No `kind: recovery` plugin has ever been registered; the path was never implemented. Deleted by §4. |
| `init`, `finalize` | ADR-001 §"Lifecycle ordering". Never called. Deleted by ADR-056 (#1828). |
| `cleanup` | Documented since ADR-001 and implemented by 20+ plugins; **never dispatched**. Given a caller by #1829 (§7). |
| `in_type` mismatch check | `contract-validator.sh:289` — parsed, assigned, deliberately unused. Activated by #1827 (ADR-055). |

The distinction that matters: `rc=1` routing and `init`/`finalize` are deleted because nothing needs them. `valid_verdicts`, `cleanup` and the `in_type` check are **kept and wired up**, because the contract depends on each. Deleting an unenforced declaration and enforcing it are both honest; leaving it declared and unread is not.

## Consequences

**Positive:**
- One document specifies the stage call and response surface; every Phase 0 issue cites it instead of re-deriving it.
- Recoverability becomes a declared field (`disposition`) rather than a guess re-derived from a verdict string.
- `verdict` becomes per-plugin data (`valid_verdicts`) instead of a global list the engine has to keep guessing at.
- Unrecognized stops being free: an undeclared verdict, an absent required hook, and an `rc=0` with no result are all structural failures.

**Negative / costs:**
- Every plugin manifest and most `plugin.sh` files change. The F-wave migrations (#1833–#1849) carry that, one plugin per PR.
- The engine must read v1 and v2 results concurrently until the last plugin migrates; #1850 removes the v1 path and the no-result fallbacks together.
- Stricter contracts surface latent breakage: runs that previously continued on an unparseable result now fail. That is the intent, and it is why #1821–#1823 gate #1798.

## Implementation Notes (issue #1820)

**No code changes in this issue.** This ADR is the specification; the table below is the delivery map. A section describing behaviour the engine does not yet have is a specification, not a claim about today.

| § | Contract | Delivered by |
|---|----------|--------------|
| 1 | Two hooks; `init`/`finalize` deleted | ADR-056 / #1828 — landed |
| 2 | `run(stage_id, state_file, resolved_inputs)` | #1826 |
| 4 | rc ∈ {0,1}; classify an `rc=1` that left no result | #1823 — landed; legacy mapping removed and the engine's own paths narrowed by #1850 — landed |
| 5 | One result file, `result_contract` version key | #1821 — landed; negotiation #1824 |
| 6 | Disposition vocabulary + engine response table | #1822; verdict migration #1832; `valid_verdicts` enforcement #1708 |
| 7 | `cleanup(scope)`; teardown stage; `clean.yaml` | #1829, after single-owner traps #1759 |

Relevant code sites as of writing:
- `core/plugin-registry/lifecycle.sh` — `plugin_hook_call`; the only hook dispatcher (one dispatch in `core/plugin-registry/hook-call-once.sh`, stopping a stage in `core/plugin-registry/stage-stop.sh`).
- `core/pipeline/verdict.sh` — result reading and verdict classification.
- `core/pipeline/runner.sh` — owns the signal traps; synthesizes the runner-internal rcs listed in §4.
- `core/router/route.sh` — `_route_resolve_knob` and the per-knob resolvers (§9).
- `core/pipeline/template.sh` — `template_stage_router_*` accessors.

## References

- [ADR-001](ADR-001-plugin-contract.md) — general plugin contract; amended by this ADR (hook lifecycle, rc table).
- [ADR-017](ADR-017-per-stage-router-config.md) — per-stage router knobs; amended by this ADR (noting #1816 manifest layer insertion).
- [ADR-021](ADR-021-pipeline-cycle-semantics.md) — cycle semantics; disposition vocabulary cross-reference.
- [ADR-025](ADR-025-abort-propagation.md) — abort/trap lifecycle; amended by this ADR (cleanup hook ownership clarification).
- [ADR-045](ADR-045-bounded-typed-backward-route.md) — bounded route; disposition vocabulary cross-reference.
- [ADR-047](ADR-047-stage-agnostic-mechanics.md) — stage-agnostic mechanics; the parent principle. Its thesis — the mechanics read declared data, never stage names — is this contract one level up.
- [ADR-055](ADR-055-inter-stage-data-contract-v2.md) — the data and declaration surfaces; written with this ADR.
- [ADR-056](ADR-056-run-cleanup-only-lifecycle.md) — carries out the `init`/`finalize` deletion and owns the resulting hook lifecycle (§1).

### Amendment (2026-09-30, #2242) — the verdict is closed to the manifest's words

Under `result_contract: 2`, a verdict outside the manifest's `config.valid_verdicts` is a structural failure, `contract_violation:unknown_verdict:<word>`. That is the rule #1708 stated and the reader already applied to dispositions. Until now the reader returned `warn`, even for `verdict: banana`, so #1838's `broken` (a disposition word used as a verdict) passed every gate.

- A manifest that declares no list is left to `lint-verdict-classify`.
- `scripts/lib/lint-verdict-words.sh` refuses an undeclared literal in CI.
- The list is read by one parser, `scripts/lib/manifest-valid-verdicts.sh`, shared by the reader and both lints.

Verification (until #2366 retired it): `tests/unit/verdict-undeclared-word-test.sh`, `tests/unit/lint-verdict-words-test.sh`.

### Amendment (2026-10-04, #2271)

§4: rc 11 (`route_back`) is retired from the engine's vocabulary with the backward route itself (ADR-068). Test: `tests/unit/dispatch-rc-test.sh` SPEC-5.

### Amendment (2026-10-06, #2323) — §5: a stage's result reports the whole round

A retry (§6a) dispatches the stage again, and each dispatch writes its result to the same path. The result must still describe **everything the stage did in that cycle round**, not only its last pass. On #2032 run 37289606005, round 2's build committed one file on its first pass, ended on three router timeouts (`timed_out`), was re-dispatched, and changed nothing on the second pass; the result then read "changed 0 file(s) over 1 iteration(s)".

- Build counts files changed from the HEAD the round's first pass started on, and the passes it ran: "changed N file(s) over P pass(es), I iteration(s)"; `files_changed`, `passes` and the `plugin.result` event agree. The round is carried in build's own result (`.round`, keyed by run, cycle and iteration — `plugins/agent/build/lib/round.sh`); a new round starts its own count.
- A round that changed a file is not an empty-diff resting point, even when its last pass changed nothing.

Verification: `tests/unit/build-round-summary-test.sh` (R1: first pass commits one file, second changes nothing → 1 file over 2 passes; R2: the next round starts at 0 over 1).

### Amendment (2026-10-07, #1798) — §4: a leaf stage that reports a failure ends the run

rc says whether a stage *ran*; the verdict says how it *went*. A cycle already acts on its members' verdicts. A leaf stage — one outside any cycle or map: `hydrate`, `intake`, `plan`, `review-aggregator`, `pr`, and `deployed.yaml`'s `deploy`, `validate`, `monitor` — did not: the runner read its verdict, recorded it, picked a glyph from it, and marked the stage `complete`, so a run whose intake, plan or pr reported `fail` with rc 0 ended `success` and opened a pull request. #2231 closed the rejected-result case (a contract violation); this closes the well-formed result that says it failed.

- A leaf whose verdict is fail-class (`fail`, `error`, `block`, `scope_violation`, `corrupt_diff`) ends the run on both paths a leaf finishes on (the dispatch-unit loop and the linear loop): the stage is `failed`, the run ends `failed` with `reason=stage_failed:<the stage's word>`, and no later stage runs.
- A template marks a leaf advisory with `blocking: false` (ADR-013's attribute, now recorded when false as well as true); its failing verdict is recorded and the run goes on. `deployed.yaml` marked `monitor` so, as ADR-013's table listed it, until both were removed (#2680).
- pass- and warn-class verdicts (`pass`, `complete`, `degraded`, …) complete as before.

Verification: `tests/integration/leaf-verdict-halts-test.sh` (SPEC-1–4, both loops), `tests/unit/template-blocking-reset-test.sh` SPEC-5 (SPEC-6, monitor advisory, went with monitor, #2680), `tests/unit/run-open-items-test.sh` O3 (the end in words).

### Amendment (2026-10-08, #1850) — §4/§5: one contract, and rc is binary everywhere

§4b's end state, delivered. Versioned coexistence is over, and the engine's own paths hold the rule §4 states for stages.

**The result contract (§4b, §5).**
- `result_contract: 2` is the only version the engine accepts (`_ZBUILD_CONTRACT_MIN=2`, the single declaration in `core/contract/version.sh`). A stage plugin that declares 1, or none, is refused at load with a message naming the plugin and the accepted range. A plugin with no primary output (a persona, a backend) is not a stage and is not asked.
- The v1 reader, the `<stage>-verdict.json` sidecar as a verdict source, and the legacy rc mapping (`dispatch_rc_legacy_reason`) are deleted, not bypassed.
- Every lenient no-result default is a structural failure: no manifest, no primary declared, a non-JSON primary, a JSON primary with no `.verdict`, and an absent result (`contract_violation:*`). A leaf that exits 0 having written nothing ends the run.

**rc is binary on the engine's own paths (§4, §4a).** Every signal §4a lists now travels on its declared channel and nothing returns or reads the number:
- A loop (`cycle_orchestrator_run`) returns 0 when it converged, else 1, and says how it ended in words — `_CYCLE_LAST_OUTCOME` (`converged`, `unconverged`, `interrupted`, `failed`, `aborted`) and `_CYCLE_LAST_TERMINATED_REASON`. The runner acts on the outcome. A nested `cycle_abort` reaches the operator as `cycle_abort`, never as `config_invalid` (#1860).
- An abort — Ctrl-C, a kill, an unavailable or rate-limited model, an oversized scope — is a word recorded once on ADR-025's channel. The run ends on that word: `interrupted` or `aborted`, with `pipeline.aborted reason=<word>`. The runner process exits 1.
- A dispatch strategy returns 0/1 and names why on `_ZB_STRATEGY_OUTCOME`. An orchestration backend's `orch_collect` returns 0/1 and names mixed results `partial` on `_ORCH_COLLECT_OUTCOME` (it was rc 2).
- Usage errors and the startup preflight refusal return 1 (they were 2), and so do the helpers under them: the contract validator (`status: preflight_failed` says why; always on since audit F25, 2026-12-15, ADR-001), the strategies' work-unit validation, and stage scratch for an unnameable stage. `disposition_halts` answers an off-list word with *halts* (it fails closed; it was a third rc, 2) and `disposition_retryable` with *not retryable*.

Verification: `tests/unit/v1-retired-test.sh` R1–R7 and `tests/unit/dispatched-stage-plugins-v2-test.sh` G1/G2 (the contract); `tests/integration/leaf-verdict-halts-test.sh` SPEC-5 (a leaf that writes nothing ends the run); `tests/unit/dispatch-rc-guard-test.sh` SPEC-1/SPEC-16 (every guarded engine file at zero — returns and reads); `tests/unit/core-pipeline-cycle-orchestrator-run-test.sh` and `tests/unit/runner-cycle-rc-action-mapping-test.sh` (outcome words and what the runner does with each, `cycle_abort` distinct from `config_invalid`); `tests/unit/abort-propagation-test.sh` (the abort word); `tests/unit/map-strategy-test.sh` (strategy outcomes); `tests/integration/core-orch-contract-test.sh`, `plugins/tool/orch-sequential/tests/orch-sequential-test.sh` *(removed with what it tested)*, `plugins/tool/orch-mock/tests/orch-mock-test.sh` (`partial`); `tests/unit/contract-validator-enforce-mode-test.sh`, `tests/integration/preflight-contract-templates-test.sh`, `tests/unit/stage-scratch-test.sh` SPEC-1, `tests/unit/core-pipeline-disposition-test.sh` (the helpers).

### Amendment (2026-10-31, #2439) — §6a: the engine owns every retry, for every stage

On #1754 (run 41208786459) build ran 4 times in a row for about 3 hours. Two retries were stacked: inside one build run, the model loop called the model up to 10 times and gave up only after 3 timeouts in a row; then the engine ran the whole stage again, 3 more times. Retries also lived in three places (code defaults, the template, plan's manifest), and only the stages inside a loop were run again at all — `retry:` on plan, intake, pr, the review lenses, release or persist did nothing.

- **One retry, in the engine, for every stage.** Every stage is run through `plugin_hook_call` — in a loop, on its own, side by side, or from the map arm's generated work unit — and that is where the engine runs it again (`stage_retry_next`, `scripts/lib/stage-retry.sh`). A stage dispatched from inside a stage runs once; the outer stage's retry covers it. Each retry is announced as `stage.retry` (the outcome, which try comes next, of how many).
- **The count is the template's per-stage `retry:`, else 1** (was 3), capped at 5. A number other than 1 is written in the template (simple.yaml: design `retry: 2`, build `retry: 2`). `ZBUILD_DISPOSITION_REDISPATCH` is gone.
- **A stage never repeats a model call itself.** A try is one model call: build and test-author lose their loop of calls (up to 10 and 4), and with it the "3 timeouts in a row" and "2 calls that change nothing" rules. A call that times out ends the try `timed_out`; one that ends without saying it is done ends it `unusable` (reason `no_done_sentinel`). `router.retries`, `router.retry_on_exhaustion` and `router.max_iterations` are refused (template) or unknown (manifest), and their environment overrides are gone.
- **Progress is one rule for every stage:** a try made progress when the code changed or any declared output other than its narrative summary changed. The engine reads it from the try just made (`_ATTEMPT_LAST_PROGRESS`, `attempt_archive_outputs`), so two members running side by side never read each other's record. A try that changed nothing is not run again, except after `interrupted` or `throttled`.

**Enforced by** `tests/unit/stage-retry-test.sh` R1–R10; `tests/unit/route-one-call-per-try-test.sh` O1–O6; `tests/unit/retired-retry-settings-test.sh` T1–T6; `tests/unit/attempt-progress-test.sh` P1–P5.

**Amended 2026-11-01 (#2443): the result file is not progress; the notes are.** On #1754 (run 41249802310)
build ran 3 tries that each changed nothing, and the test stage was retried after a 45-minute try that
changed nothing: every stage rewrites its result file (`primary: true` — `build-summary.json`,
`test-results.json`, …) on every try, because it says what that try did, so every try counted as progress.
Progress is now: the code changed, the stage's notes changed (`artifacts/notes/<stage>.md`, which its next
try reads), or a declared output other than its summary and its result file changed. A retry exists to
continue from what the last try left; a result file is not something to continue from. Each try is told
its number (`ZBUILD_STAGE_TRY`), so its records are its own. A try whose repository writes the write
boundary put back (ADR-058 C12) changed what was put back, and is still run again once. **Enforced by**
`tests/unit/attempt-progress-test.sh` P1, P5–P7; `tests/unit/stage-retry-test.sh` R10, R11;
`tests/integration/write-boundary-revert-test.sh` D7.

### Amendment (2026-10-13, #2366) — one outcome from one closed list

Every stage gives the engine the same interface. Splitting *what happened* from *what to do about it* was right; letting each stage invent its own verdict words was not. By 2026-10 the manifests declared about 30 verdict words, translated by `verdict_classify` into pass/warn/fail and read raw in several places, and most of them only repeated the disposition (`degraded`, `error`, `unjudged`, design's `incomplete` were always written next to `out_of_turns`, `unusable` or `timed_out`).

**Result contract 3** carries one field, `outcome`, from one closed list the engine owns (`outcome_vocabulary`, `core/pipeline/disposition.sh`):

- `pass` — the stage finished, and its work meets its bar;
- `fail` — the stage finished, and its work does not;
- any other disposition word (`unusable`, `timed_out`, `out_of_turns`, `interrupted`, `throttled`, `rate_limited`, `unavailable`, `misconfigured`, `broken`) — how the stage failed to finish; the engine's response table applies unchanged.

A word off the list, a missing `outcome` or a missing `reason` is a broken result. Anything stage-specific goes in `reason` and `data`. A stage writes its result with the one writer, `stage_result_write` (or `stage_result_add` for an output that is itself the result), in `scripts/lib/stage-result.sh`, and a contract-3 result needs no `valid_verdicts`.

**Migration — done (2026-10-14).** The engine read contracts 2 and 3 while the stages moved (#2373, #2374); contract 2 is now refused (`_ZBUILD_CONTRACT_MIN=3`), `valid_verdicts` is gone from every manifest, `verdict_classify` knows only `pass`, `fail` and `error` (a stage that did not finish), and `lint-verdict-classify`, `lint-verdict-words` and `manifest-valid-verdicts.sh` are deleted. `lint-disposition-words` checks the outcome passed to the writer. The #2242 amendment below (a verdict closed to the manifest's words) is superseded by this one. Which outcomes block — today `convergence:` in each manifest — and the lens fail rule move to the template with #2368, where the engine combines a group's outcomes.

**Enforced by** `tests/unit/result-outcome-test.sh` O1–O9 (O2b: `stage_result_add`); `tests/unit/result-outcome-readers-test.sh` R1–R5 (readers; the template tests only pass/fail); `tests/unit/contract2-retired-test.sh` V1–V5 (contract 2, the verdict words and their tooling are gone).

### Amendment (2026-10-12, #1944) — §11: per-run wall-clock limit

A run has no upper bound on its lifetime without this section. A long-running stage or a
deadlock between dispatches can run indefinitely. CI job limits are platform-specific; the
engine must enforce its own ceiling.

**§11 — run-level wall-clock limit.**

- The engine resolves a single per-run limit (`_runner_resolve_run_limit_s` in
  `scripts/lib/stage-limits.sh`) using this precedence order:
  1. Template `max_run_s:` key (top-level YAML) — read by `template_max_run_s()` in
     `core/pipeline/template-accessors.sh`.
  2. `ZBUILD_MAX_RUN_S` environment variable.
  3. Engine default: **20700 seconds** (≈ 5 h 45 m).
  A non-integer or non-positive value in either source (1) or (2) is a misconfigured
  disposition: the runner exits 1 before any stage runs.
- The limit source is never platform-specific. No reference to `GITHUB_ACTIONS`, `CI`,
  `TRAVIS`, `CIRCLECI`, `RUNNER_OS`, or similar variables appears in the limit-resolution
  code.
- A background watchdog subshell is armed in `main()` after the traps are installed. It
  sleeps for the resolved limit, writes `timed_out` to the abort sentinel
  (`_zbuild_arm_abort_sentinel timed_out`), then sends SIGTERM to the runner's process
  group. After a 10-second grace, it sends SIGKILL to the runner's child processes (not
  the runner itself), allowing the runner's deferred SIGTERM trap to fire and exit with
  rc=1. The EXIT trap kills the watchdog on clean exit.
- A timed-out run ends with pipeline status `timed_out` (ADR-006), a `pipeline.end`
  event carrying `status=timed_out`, the in-flight stage name, and `limit_s`. The
  `always_run` stages (release, persist) still execute via the EXIT trap's
  `_runner_dispatch_always_run` call.
- A resumed run receives a fresh watchdog armed from its own wall-clock start — the
  original run's elapsed time is not carried forward. `get_resume_recommendation`
  returns `manual_resume_only` for `timed_out` state.

### Amendment (2026-11-01, #1754) — §5: a failed result write leaves no result

A result write that fails never leaves an earlier round's file reading as this round's (ADR-068 §8: a stale result counts as absent).

- The test stage reads its write's own exit, not its producer's. When the write, or `stage_result_add`, fails, it removes the file at the path and writes a `broken` result (`result_write_failed`) through `atomic_write`; if that also fails, no result is left.
- Intake ends non-zero, with a `broken` result whose reason names the file, when `scope-manifest.md` or `intake.md` cannot be written.
- Every `| atomic_write` in `core/`, `plugins/` and `scripts/` checks its write: `&&` or `||` after it, an `if !` test, or a `PIPESTATUS` read at the write's index (never index 0, the producer). `scripts/lib/lint-atomic-write-unchecked.sh` in `npm run lint` fails one that does not.

### Amendment (2026-11-02, #2454) — §6a: a cut-off call's saved steps are progress

The steps of a call cut off at its time limit are saved beside the stage's notes for its next try (#2443). They are now something the try left, like the notes: a try whose saved steps are new or changed made progress and gets its retry. The same steps again, or none (the call finished and the list was removed), are not progress. A try that finished and changed nothing still gets no retry. Why: on #1805 run 41452299475 test-author's call was cut off, its steps were saved for the next try, and the progress rule then refused that try, so the steps were never used and the run ended.

### Amendment (2026-11-02, #2460) — §6a: new findings about a stage's own work are progress; a stage's own check is a retry

- **A stage whose own check fails ends `unusable`** with the findings, never `fail`, and the engine runs it
  again — test-author's assertion check, build's secret scan, and build saying done with nothing changed and
  its test still red (ADR-040, amended the same day). `fail` is for a stage judging someone else's work.
- **Progress counts new findings about the stage's own work.** A try that changed no file but whose result
  names problems with its work that its last try did not — its findings differ — left its next try something
  to act on, and is run again. The same findings again, or none, is no progress, and the retries stop.

### Amendment (2026-11-07, #2487) — §6a: a try whose output could not be used is run again once

On #1805 run 42397891946 issue-acceptance's reply could not be used (`unusable`, whose response is retry), and it was never run again: a judging stage writes only its result and its summary, so its try "changed nothing". The run ended on that one reply.

- **A first try that ends `unusable` is run again, even when it changed nothing.** A second such try is not: the progress rule applies from then on.

### Amendment (2026-11-08, #2489) — §7: a stop does not `wait` on a child it has just stopped

On Ubuntu's bash (5.2.21), a `wait <pid>` inside a trap that cut another `wait` short can block on a child that
has already ended, until some other child changes state. The run's exit path stalled for about 10 s, until the
run watchdog's KILL (`runner-release-exit-paths-test.sh` P2 failed in 8 of 125 Ubuntu attempts). macOS's bash
does not do this.

- **Every pid the signal path stops and then waits for is watched until it is gone** (`zb_wait_gone`: `kill -0`
  every 10 ms), never `wait`ed on: the stage, its time-limit watchdog and its 2 s killer in `plugin_stop_running`,
  and the run watchdog in `_runner_abort_trap`. Bash reaps the child itself; the stage's rc is then read from it.

### Amendment (2026-11-08, #2493) — §7: a signal that arrives while a handler runs is ignored, not handled inside it

"Every later one is ignored" was carried out with a `:` trap, which still runs a handler. A second TERM inside a
TERM handler is normal: `timeout` sends two, and the run's and a stage's watchdogs TERM the whole group.

- **On Ubuntu's bash (5.2.21), a handler run inside another broke the outer one off** when the outer was in a command
  substitution (`unexpected EOF while looking for matching ')'`). The run's TERM handler never reached its `exit 1`:
  the run went on, ran its stage again, and was killed with nothing released (`runner-release-exit-paths-test.sh`
  SPEC-5, 7 of 125 Ubuntu attempts).
- **On every bash, the `:` trap left the EXIT trap's own subshells and command substitutions on the default TERM,**
  so a TERM to the group ended them part-way, and an always-run stage could die before its subshell set its trap.
- **Every INT/TERM handler ignores INT and TERM as its first step:** the run's handler, its EXIT trap, the cycle's,
  the model loop's and a stage's signal guard (the parallel group's went with it, ADR-078 §6).
- **An always-run stage takes the default TERM back only once it leads its own group,** so its limit can stop it,
  and a TERM to the run's group in between cannot end it (with TERM trapped in its subshell, the stage's job took the
  default at its fork, before it had its own group: release was lost in 86 of 1,930 storm runs on Ubuntu). That
  subshell's watchdog and `plugin_stop_running`'s killer are stopped with KILL, since both now ignore TERM.

### Amendment (2026-11-14, #1769) — §6a: build says when its call changed nothing, however the call ended

#2439 made a try one call, and a call that ends without saying it is done ends `no_done_sentinel`; one out of
turns, `router_out_of_turns`. Build said "0 files changed" only when the call ended `done_sentinel`: a call that
ended any other way and changed nothing left no trace in the events or the log.

- **A build call that changed no file is said, whatever ended it:** `build.discrepancy.detected` with the end reason
  in `terminated_reason`, and a warning in the log naming it, so a run whose event bus cannot take the event still
  says so. `done_sentinel` keeps its own event and warning, as before. A scope violation, whose numstat is set aside,
  says nothing, on every end reason.
- **The comment above `route_to_model_loop` lists every value its end reason can hold:** the literals the loop and
  its signal handler assign, and every reason `_router_rc_classify` returns, and nothing else.

### Amendment (2026-11-14, #2543) — §6: a call told its time is up ends `router_timeout`

`router_timeout` also covers a call that ended after its hook told it its time was up (ADR-063, amended 2026-11-14): its done word answers that it was told to stop, not that the work is done. It is `timed_out`, and the engine runs the stage's next try.

## Amendment 2026-11-18 (#2563) — §11: the watchdog signals only the runner's own tree

GitHub's `ubuntu-latest` moved to Ubuntu 26.04, whose Rust coreutils `timeout` dies on a TERM sent to it. The watchdog sent its TERM to the runner's whole process group, and when the runner is not a group leader that group holds whatever started it. Under `timeout 25 bash runner.sh` the caller saw 143, not the runner's 1; under a plain test shell, the TERM ended the test itself.

- **§11: when the per-run wall-clock limit (max_run_s) is reached, the watchdog signals the runner and the processes the runner started** — found by parent, the watchdog left out — never the runner's process group. It lists that whole tree before any signal (`_lc_tree`, as `plugin_stop_running` reads it — a stage shell that dies on TERM would otherwise orphan its children before they were found), then TERMs the runner and the tree in one call; the runner's trap writes `timed_out`, dispatches the always-run stages and exits 1; after the grace it KILLs what the runner started, not the runner. A parent that shares the runner's group gets no signal.

## Amendment 2026-11-18 (#2565) — §6a: a try that changed nothing hands its findings on

On #1764 run 44090911022 test-author's tries 2 and 3 changed no file (`stage.outputs.unchanged __repository__`) and answered "wrong" to the same finding of its own check, in both rounds. The finding was design's (DSCLA-10's Given), and nothing told design.

- **A last try that changed nothing, its findings the same, is not run again** (as before: `_ATTEMPT_LAST_PROGRESS` is false), **and its findings go by its answers** (ADR-068 §6), whether the retry stopped for no change or for its budget. `plugin_hook_call` asks `stage_handoff_unchanged` (`scripts/lib/stage-handoff.sh`) once its tries are over; only a result that failed and may be tried again (`fail`, `unusable`) is read — a halting outcome halts as before — and one that holds no answers costs no program. A try whose repository writes the engine put back did change something, and a try that ended before its outputs were archived leaves no record that stands for it.
  - **wrong / not mine, to a finding of the stage's own check:** the finding, with what it was answered and the finding's own text, goes to the stage's output marked `handoff: true`, and the result ends the loop's round (`ends_round`, §3 of ADR-068), as an untestable SPEC already does. The output's topic decides who reads it (ADR-071 §1). A wrong or not mine to another stage's finding is not handed on: it already goes back to that finding's judge (ADR-068 §6).
  - **done with nothing changed:** a finding back to the stage, numbered after its own, in its own result: it said done for a change it did not make. The round does not end for it. *(Amended 2026-11-26, #2627: not when an earlier try of the stage's run changed its work — see that amendment.)*
  - **A stage with no handoff output hands nothing on.** test-author declares one, `test-author-requirement-result.json`, topic `requirement-findings`: a test that cannot meet its SPEC is the requirement's to change, so design is shown it. *Superseded 2026-11-20 (#2569, ADR-071 amendment): `test-author-design-result.json`, topic `design-findings`.*
- **The handed-on output is that run's:** the engine removes it when the stage runs again (`stage_handoff_clear`).
- **`stage.findings.handed_on`** names the stage, how many findings were handed on and how many sent back.

## Amendment 2026-11-20 (#2573) — one shared, forgiving reader of test output

On #1764 run 44782866204, `tests/e2e/claim-race-test.sh` and the parity golden failed in both rounds and reached no stage. The test stage's failing-file reader (`_test_failure_findings`) matched `^[a-z]+: (FAIL|TIMEOUT)`, which drops `e2e: FAIL …` (a digit in the name), and kept only paths under the staging folder, which drops the targeted rerun's `unit: FAIL tests/e2e/…`. Its red set, its summary and its failing blocks each read the same lines with patterns of their own, each a little different.

- **Every failing file in a suite's output becomes a finding.** A file a `<suite>: FAIL <path>` or `<suite>: TIMEOUT <path>` line names is in the test stage's findings (`data.failures`), its red set (`test-red-set.json`), its runner summary's count and its error-channel blocks.
- **One reader of test output** (`scripts/lib/test-output-read.sh`): `zb_test_output_normalize` writes each marker line in one form — `<suite>: <VERB> <file>`, then a tab and the rest of the line — and the readers match that form with its `ZB_TEST_MARKER_ERE`, `ZB_TEST_MARKER_FILE_ERE` and `ZB_TEST_TALLY_ERE`, and take the file out with `ZB_TEST_MARKER_FILE_AWK`; `zb_test_output_failing_files` lists the files; `zb_test_output_tally` reads one suite's `N/M`.
- **Loose only where the output really varies:** any suite name of letters, digits, `-` and `_`; colour codes and carriage returns set aside; the whole path, spaces and all (#2210), absolute under a spelling of the staging folder (as given, `pwd -L`, `pwd -P`, a doubled slash) or relative to the repository. With the staging folder given, a path names a file only when it is a file there (`test -f`); a marker that names none (`lint: FAIL (npm run lint)`) names no file. A path under another alias of the staging folder is not recognised (a known gap).
- **A marker or a tally is what `scripts/run-tests.sh` writes:** at column 0, with the uppercase `FAIL` or `TIMEOUT`. An indented `unit: FAIL …` or `unit: 1/2 passed` is a nested run's output, part of the file that printed it, and a check named `✗ NC-G: timeout …` is a check, the file's reason.
- **In the failures summary, any column-0 `<name>: ` line ends a check's message** (`ZB_TEST_NAMED_LINE_ERE`): a tool's `jq: error …` is not glued onto the check before it.
- **No stage reads test output with a pattern of its own.** The test stage's findings, red set, runner summary, failing blocks and failures summary, and the mutation read-out (`framework_parse_mutation`), read through it. Build runs no suite of its own, and test-author's before-run and the acceptance check read a test's tagged lines (ADR-069), not marker lines; a reader of marker lines added anywhere uses this one. `scripts/run-tests.sh` writes the lines and is not a reader.

## Amendment 2026-11-21 (#2582) — §6: a stage that stops the run says why, and the engine shows it; a stage that delegates reports what the delegate did

On #1764 run 44910536811 the merge code, run inside the `pr` stage, ran `gh pr merge --auto`, which the repository refuses (auto-merge is off). It threw gh's error away and ended `unavailable`, and the engine read every `unavailable` as "the model could not be reached", although no model was called. `pr` then wrote "No PR was delivered" with an empty link: PR #2581 had been opened.

- **§6: a refusal by the setup is `misconfigured`, with the tool's own error as the reason.** When GitHub answers `gh pr merge` with a refusal (auto-merge off, a branch rule, no permission), the merge code ends `misconfigured` (halt) and its reason is `gh pr merge: <gh's error>`, on one line, capped at 300 characters; the PR's link stays in its result (`data.pr_url`). Only an answer that does not last leaves the merge unknown, and stays `unavailable` (resumable): gh could not reach GitHub (it cannot connect, times out, GitHub answers 5xx), GitHub asked to try again later (a rate limit, secondary included; "try again"; "something went wrong"), or gh said nothing (`_merge_gh_unreached`, `plugins/tool/merge/plugin.sh`).
- **§6: the engine's stop line names the stage and its reason.** A stop is `stage_stopped:<stage>:<the stage's reason>` (one line, capped at 300 characters, `_runner_stage_stop_word_v`), in words "stopped: <stage> stopped the run — <reason>" (`run_end_words`). The reason leaves the machine, so it is cleaned first: credentials masked by the secret patterns (`zbuild_mask_secrets_v`, `scripts/lib/secret-patterns.sh`), private paths taken out by the scope redactor (`apply_scope_redaction`); a reason that cannot be cleaned is not shown. A stage that ends `unavailable` with no model call ends the run aborted (resumable) on that word; a top-level stage that ends `misconfigured` or `broken` in its own words ends it with that word as `pipeline.end`'s reason and the state's `reason` — one whose reason is an engine code (`router_…`), or that ended any other way (`interrupted`), keeps the words it had (ADR-068 §8). The end-of-run words, the error line, the status comment and the completion comment all read it.
- **§6: "the model could not be reached" (`llm_unavailable`, or `llm_rate_limited`) only when a model call failed:** the router marked the stage's last model call as failed (`_router_arm_call_failed_marker`, `scripts/lib/router-rc-classify.sh`: armed in one place on each call path — when `route_to_model`'s call returns non-zero, and when `route_to_model_loop` returns non-zero after it decided to call the model — so no binary, a failed run, an empty or unreadable reply all count; cleared when a call starts and before every dispatch), it saw a rate limit (the throttle marker), or the stage's reason is a router reason (`router_…`).
- **§6: a stage that delegates reports what the delegate did.** When the merge code returns non-zero, `pr` reads the merge code's result: when it holds a PR link, `pr` keeps the link (`data.pr_url`, `pr-url.txt`) and says "PR opened <url>; merge refused: <reason>" (or "merge did not finish" for an outcome other than `misconfigured`), with the merge code's outcome; only with no link does it say no PR was delivered (`_pr_delivery_merge_failed`, `plugins/agent/pr-delivery/plugin.sh`). Merging with auto-merge off is not in scope: the repository's human merge gate stays. *(Amended 2026-11-29, #2652: zBuild's own PRs are merged by GitHub once the required checks pass, auto-merge asked for by the delivery job — ADR-057.)*

## Amendment 2026-11-22 (#2586) — §6a: progress is a change to the repository's tracked files

On #2532 run 45017980554 build made nine tries. Six changed no code (`"__repository__":"unchanged"`), yet each counted as progress (`"progress":true`), because build rewrote its notes. The hand-on of a stuck stage's findings (#2565) never fired.

- **A stage that writes the repository made progress only when its tracked files changed** — code, tests, docs and config (`__repository__`). Its notes, a cut-off call's saved steps, its result, its summary, its other declared outputs (diff.patch is a report of the change) and new findings in its result are not progress. A notes-only try is not run again, and `stage_handoff_unchanged` hands its findings on.
- **Any other stage:** a change to a declared output other than its summary and its result, or new findings about its own work (#2460), as before. A cut-off call's saved steps still count, so it resumes from them (#2454). Its notes are run state, and no longer count: the #2443 amendment's "the notes are progress" no longer applies.
- A first try that ends `unusable` is still run again once (#2487), and a try whose repository writes the engine put back still did change something.

## Amendment 2026-11-23 (#2592) — text that can be large reaches a program through a file or stdin

- **Text that can be large is never passed as one command-line argument.** That covers an issue, a model's reply, a stage's result data, and a tool's whole output (lint). Linux caps one argument at 128 KiB, and macOS caps all of a call's arguments together at about 1 MiB (#1764 run 43220496101 died on an issue over 1 MiB). Such text reaches the program on stdin (`jq … <<< "$text"`, `jq -Rs`, `--slurpfile d /dev/stdin`) or through a file (`--rawfile`, `--body-file`).
- **This adds no processes.** A here-string is written by the shell itself.
- **Where it is done:**
  - `stage_result_write` (every stage's result data);
  - intake's result data (`_intake_result_data_v`, the whole issue);
  - the test results' lint block (`_fr_emit_lint`), for consistency: lint's detail is capped at 4 KB before it gets there;
  - the stage-io comment rendering (`_stage_io_to_gh_comment`, whose input is the whole prompt);
  - issue comments posted by `core/output/stage-io-dest.sh` (`gh … --body-file -`; `core/output/destinations.sh` is gone, #2681).
- **What stays an argument, because it is bounded:**
  - small fixed values: ids, numbers, names;
  - bodies GitHub itself caps at 65,536 characters (pull-request bodies);
  - a persona's prompt, which is a short file.

## Amendment 2026-11-23 (#2591) — §6a: a test already failing before the change does not send the round back

When the suite fails, the test stage checks each failing test file the branch did not change, on the starting code (the merge base). It runs the file alone, with the targeted command, in two places:
- the tested copy;
- a copy of it set to the base the same way, so the files git ignores are there too.

The file is **already failing** when three things hold:
- its base run gives counts the parser knows and fails;
- it fails again with the change;
- every check failing with the change (`✗` line) also failed on the base. A new failing check in the same file is never excused.

Such a file:
- is listed in `data.already_failing`, not as a finding;
- is left out of the red set and of the `failed` count, which the cycle reads;
- lets the stage pass when nothing else failed (`reason: already_failing`).

A narrowed run whose only failures are excused is still confirmed by the full suite (#2144), never passed on the subset. The open items name an excused file whether its result passed or not: "<file> already fails before this change", settled when it passes on the default branch.

A file the branch changed is never excused, so a test this branch wrote or edited cannot hide behind an old failure. This runs only when a file failed, so a passing run costs nothing more. The base copy is removed when the stage ends, however it ends.

In #2532, runs 45017980554 (C7) and 45102665787 (RG9) each had a test outside the change fail every round, and the cycle ran out of rounds.

**§7, written down: why C7's claim hook status read non-zero.** C7 sends a TERM from inside the claim hook. When that trapped signal lands while the runner waits on the hook, bash's `wait` returns 128+15 at once, whether or not the hook has finished.
- Looped 60 times on an Ubuntu 26.04 runner, idle: the hook's status was 0 every time.
- Under full CPU load: it was 143 in 27 of 60.
- In all 120 runs the claim was made and released.

So this is a race over whether the hook has exited before the signal is handled. It is not an Ubuntu fault, and it is more likely on a busy machine. #2586 already believes a reply that says acquired, whatever the status, so nothing more is changed.

## Amendment 2026-11-24 (#2605) — §6a: the test stage's copies have their own git

The test stage tests a copy of the run's folder, and the already-failing check (#2591) tests a copy of that copy set to the starting code. Each copy has a git of its own:
- its own HEAD, at the run's commit and detached;
- its own staged state;
- the run's history and branch names, read through the copy's `commondir`.

So switching a copy to the starting code, or rebuilding its staged state, never moves the run's HEAD, branch or staged state. After the test stage the run is on its branch, at its commit, with its files and staged state as they were.
- **What the copy shares:** the run's history, branch names, config and hooks. The test stage's own code changes none of them.
- **Left-out files:** the copy leaves out what the run's folder leaves out (`legacy-DoNotUse/`, ADR-059 §2), because it carries the folder's partial-checkout settings. Its staged state is built by `reset --hard`.
- **The nested run's state folder:** `.zbuild-nested-state/` (#1127) hides itself from git with a `*` ignore file inside it. A copy's `info/exclude` would be read from the shared history.
- **When the copy's git cannot be made:** git's answer is refused unless it gives absolute paths, the top of the checkout and a commit id. The copy then has no git, never the run's, and the stage says so. That happens with git older than 2.31, or a run folder below the top of its checkout.
- **With worktrees off** (`ZBUILD_NO_WORKTREE=1`), a copy of the operator's checkout shares that checkout's history, as a linked run's copy shares the run's.

On #2533 run 45403848593 the run's folder was a linked checkout, whose `.git` is a file pointing at the run's own git, and both copies kept that file:
- the check's switch to the starting code switched the run;
- the write guard then blamed the test stage, and its undo erased build's work;
- issue-acceptance judged the starting code;
- round 2 was built off the run's branch and never pushed;
- the second time, the run was stopped.

The check's tests used a plain git folder, where a copy's git is its own, so they never saw it. They now use a linked checkout too.

## Amendment 2026-11-24 (#2607) — §6: a loop member's stop is named and cleaned like a stage's

*(Amended, audit C1: "or whose result is terminal" no longer holds; a loop ends by its records.)* A member of a loop whose result stops the run (`misconfigured`, `broken`), or whose result is terminal, ends it as a leaf stage does: `stage_stopped:<member>:<its reason>`. It is built by `_runner_stage_stop_word_v`, so credentials are masked and private paths taken out before the reason reaches the events, the state or the comments.

Before, the loop passed "<word>: <its reason>" on as it was. On #2533 run 45403848593 that reached no comment, because the stop line had no words for it (ADR-064 §4). Once the stop line shows such a reason (#2607), it must be clean. A test showed the raw form carried a token into the run's events, its state and its end-of-run words.

## Amendment 2026-11-23 (#2598) — §5: build's round is its own place and its own commits

Build's round is keyed by its dispatch's place as well as run, cycle and iteration. The place is its seq label, which holds every enclosing loop's round. Build counts only the commits it made itself, which are marked `Zbuild-Stage: build` (test-author commits as the same author).

On #2532 run 45231040380, the outer loop's round 2 was again "iteration 1" of the inner cycle. Its build took itself for round 1's second pass (`over 2 pass(es)`) and reported test-author's commit (+34 / -1) as its own change, though it changed nothing.

## Amendment 2026-11-26 (#2616) — §6: a flow with no loop names a stage's stop

A flow with no loop runs on the runner's linear path, which ended every stop as "Stage <id> failed (rc=1)": a stage that ended `misconfigured` or `broken` was not named with its reason, and one that ended `unavailable` did not abort, resumable. It now reads the stage's own word as a loop's dispatch does (#2582, #2607): `unavailable` aborts, naming the stage (`stage_stopped:<stage>:<reason>`); `misconfigured` or `broken` in the stage's own words is named with its reason in `pipeline.end`, the state and the end-of-run words.

## Amendment 2026-11-26 (#2627) — §6a: a done after an earlier try's change is not sent back

- **A try that changed nothing keeps its `done` answers when any try of the stage's run this round changed its work** — what was done during the stage counts (ADR-068 §6, amended 2026-11-26): `plugin_hook_call` notes when any try changed the stage's work (`_ATTEMPT_LAST_WORK_CHANGED`, set by `attempt_archive_outputs`: its files, or its tracked repository files for a stage that writes the repository; new findings alone are not a change) and `stage_handoff_unchanged` then sends back no `done`. Its `wrong` and `not mine` are handed on as before. Whether a try is run again still asks only what that try changed (`_ATTEMPT_LAST_PROGRESS`). A stage's run within a round is one `plugin_hook_call`: every retry of it runs inside that call (§6a, #2439), so its tries are counted there; a cycle dispatches a member once a round.

## Amendment 2026-12-10 (#2679 follow-up) — §6a: a try that changed nothing hands nothing on

#2679 made every stage's answers records (ADR-077): no result carries an answers list any more. The hand-off step read that list, so it never found anything to hand on. It is removed: `stage_handoff_unchanged`, `stage_handoff_clear`, `scripts/lib/stage-handoff.sh` and the `handoff: true` output mark (test-author's `test_author_handoff` was the only one).

- **A last try that changed nothing, its findings the same, is still not run again** (`_ATTEMPT_LAST_PROGRESS` false, `stage_retry_next`).
- **What it answered goes where every answer goes:** a not mine or wrong is an answer on the record, shown to the record's creator (ADR-077). The 2026-11-18 and 2026-11-26 amendments' hand-off output, its clearing and its `done`-with-nothing-changed finding are retired with it, and so is the `stage.findings.handed_on` event.

## Amendment 2026-12-12 (audit 2026-12-10, PR C2) — §4: a stage fails by the records; §6a: progress is records, answers or files

- **§4: a stage outside any loop ends the run when it failed** by ADR-077's one rule (C2): it broke (its output could not be used; the run's end names its word, `stage_failed:<word>`), or something open still waits on it after its turn (`stage_open:<stage>`). A stage that reports `fail` and leaves nothing open goes on; one that reports `pass` and leaves a finding waiting on itself ends the run. `blocking: false` still opts out. This supersedes #1798's halt on the stage's `fail`.
- **§6a: a try made progress when its records changed, it answered something, or its files changed.** A stage that writes the repository: its tracked files (`__repository__`) or its records file (an answer is a record). Any other stage: a declared output other than its summary and result. New findings in a result's `.data.findings` are no longer progress (#2460's count is gone); a stage's own check's findings are its records.
- **§6a: a try that finished is run again when a finding still waits on it** (the records, never its own word): its disposition `complete`, and something open waits on it after its turn (ADR-077's done rule) — a finding routed to it it has not answered. It runs again only when it made progress, within its `retry:`. A try that finished with nothing waiting on it runs once, whatever it judged; one whose records cannot be read is not run again (the run's checks name the file).

## Amendment 2026-12-16 (#2743) — §4: what the guard holds, and the one raw-status reader

- **The rule binds every file a guarded engine file loads from its own folder**: what bash loads when the file is sourced (a path in a variable, a loop or a continued line included), and what a load inside a function names. A function moved out of a guarded file, into a part of it or a library beside it, stays under §4. The guard found five returns of 2 in such files, none read as anything but a failure; each is now 1.
- **The YAML reader's missing file is rc 1** (`yaml_get`, `yaml_get_v`, `manifest_index_get`, `manifest_index_get_v`; it was 2). A missing key is still rc 0 with no bytes, so the three cases stay apart: a value, no value, no file.
- **A child's raw exit status is read in one file, `core/pipeline/dispatch-rc.sh`**: a timeout's 124 and a signal's 130/143 can only be read as numbers, and that file turns them into §4a's words. No other engine file reads them, and that file reads no other number.

## Amendment 2026-12-17 (#2754) — §5: one output file per stage, the verdict first

A stage's verdict and its records are one file, its primary output: `<stage>-output.json`, of the engine's standard type `stage-output.json@1` (`config/output-types.json`). It is one JSON object, in this order:

- **The verdict:** `output` (the version of this file, `1`; it replaces `result_contract`, and a stage that gives none, or another, is refused), `outcome` (§6, the engine's closed list), `reason`, and `data` — every detail the stage reports: the writer puts nothing of it at the top level, and the engine reads a stage's details under `data` alone.
- **Its records** (ADR-077 §5), after the verdict: `by`, `next`, `records`, `answers`. A stage that keeps no records has none.

The verdict is written by `stage_result_write` (`scripts/lib/stage-result.sh`), which keeps the records already in the file and refuses a link at its path (it reads no file through one); the records by the records library, which keeps the verdict ahead of them. `stage_result_add` sets the verdict of a file a stage wrote its data into first. The engine refuses, naming the file and the type, a file whose records come before its verdict, one with no verdict, or one whose data is not an object (`output_format_problems_v`, `core/plugin-registry/output-format.sh`); the check after a try that died looks at the records part alone, since such a try leaves no verdict. A plugin's manifest says `provides.output: 1`.

A try's progress (§6a) counts the file's records part, never its verdict: a verdict said again, or said differently, with nothing else changed, is no progress (`attempt_outputs_fingerprint_v`); a file holding its verdict alone counts as no records, so a try cut off that only said so made none. A try whose verdict cannot be written to its one file leaves the engine no verdict of this try (never an earlier try's, below), which it reads as broken; build also exits 1.

A records write in a try after an earlier try's verdict leaves that verdict out of the file (ADR-068 §8: the file is newer than the stage's dispatch, so the verdict in it would read as this try's): a try that dies after writing records and before its verdict leaves none, never the earlier try's. A stage's signal callback that fired runs once more when its guard ends (`stage_signal_end`, `scripts/lib/stage-signal.sh`): a signal is handled between commands, so a records write under way when it came lands after the callback's verdict, from a copy made before it, and the callback's verdict is the stage's last word. A file that is not one JSON value (a verdict added after an earlier one) is no stage's result: the reader names it malformed.

The separate files (`<stage>-result.json`, `<stage>-records.json`, `build-summary.json`, `test-results.json`, design's verdict file) and the types `result.json@2` and `records.json@2` are gone. A run started before this change is not resumed after it: its finished stages have no one output file, and a resume refuses a finished stage whose primary output is absent.

## Enforced by

- §5 amendment 2026-12-17 (#2754: one output file per stage, the verdict first) → `tests/unit/stage-output-file-test.sh` SO1 (the verdict and the records written in either order: the verdict keys first, then the records; the check passes), SO2 (records before the verdict refused, naming the type), SO3 (a file with no verdict refused), SO4 (a stage file that splits its verdict and records into two files refused), SO5 (the standard types: the one file, no records.json@2, no result.json@2); `tests/unit/attempt-progress-test.sh` P15 (a verdict-only change to the one file is no progress; a records change is), P16 (no file, then its verdict alone: no progress); `plugins/agent/build/tests/build-records-test.sh` BR3 (a verdict build cannot write: rc 1); `tests/unit/vacuous-call-guard-test.sh` SPEC-11 (no test calls an `assert_*` nothing defines, so no check of this file is silently skipped); `tests/unit/stage-output-file-test.sh` SO3 (the check after a died try: the records part alone), SO6 (data not an object; the verdict ahead of the records), SO7 (an earlier try's verdict left out by a records write), SO8 (a link at the path refused), SO9 (a file of two values malformed; data not an object however spaced named), SO10 (the records part found after a verdict of any size, a `by` key in the data not it); `tests/unit/stage-signal-test.sh` G7 (a write under way does not undo the callback's verdict); `plugins/agent/review-lens/tests/review-lens-v2-budget-test.sh` SPEC-13 (the handler's result stands); `tests/unit/core-contract-version-test.sh` TC-2, TC-4, TC-8 (`output` 1 alone; none or another refused, at load too); `tests/unit/result-outcome-test.sh` O2b (`stage_result_add` keeps the data, sets the verdict); `plugins/tool/test/tests/test-targeted-test.sh` SPEC-7 and `tests/unit/test-plugin-result-write-fallback-test.sh` SPEC-11, SPEC-13 (details under data, none at the top level); `tests/integration/resume-rehydrate-test.sh` DSRHYD-2 (a finished stage with no primary output: no resume)
- §4 (no engine path returns or reads a legacy rc; amendment 2026-12-16) → `tests/unit/dispatch-rc-guard-test.sh` SPEC-1, SPEC-16 (dispatch-rc.sh the one raw-status reader), SPEC-18 (every file a guarded engine file loads from its own folder is guarded too); `tests/unit/yaml-get-cache-test.sh` SPEC-2, `tests/unit/manifest-index-test.sh` SPEC-6, `tests/unit/shell-work-cost-test.sh` W1 (a missing or unlisted file is rc 1)
- §4 §6a amendment 2026-12-12 (audit C2) → `tests/integration/leaf-verdict-halts-test.sh` C2, SPEC-1, SPEC-3; `tests/unit/runner-map-parallel-stage-envelope-test.sh` [C2] (a top-level map group); `tests/unit/run-open-items-test.sh` C2; `tests/unit/attempt-progress-test.sh` P10, P11, P13; `tests/unit/own-check-retry-test.sh` R4 (a finished try with a finding waiting on it is run again)

- §6a amendment 2026-12-10 (#2679 follow-up: a try that changed nothing hands nothing on) → `tests/unit/stage-retry-test.sh` R4 (still not run again); `tests/unit/stage-takes-topics-test.sh` T7 (test-author has no hand-off output)
- §6a amendment 2026-11-26 (#2627: a done after an earlier try's change stands) → (no-change-handoff-test.sh H12, gone with the hand-off, 2026-12-10: a stage's answers are records, ADR-077)

- §6 amendment 2026-11-26 (#2616: the linear path names a stop) → `tests/integration/stage-stop-names-cause-test.sh` S8

- §5 amendment 2026-11-23 (#2598: build's round is its own place and its own commits) → `tests/unit/build-round-summary-test.sh` R4, R5

- Amendment 2026-11-23 (#2591: §6a a test already failing before the change does not send the round back) → `tests/unit/test-already-failing-test.sh` AF1–AF7
- Amendment 2026-11-24 (#2607: §6 a loop member's stop is named and cleaned like a stage's) → `tests/integration/stage-stop-names-cause-test.sh` S6
- Amendment 2026-11-24 (#2605: §6a the test stage's copies have their own git — they never move the run's HEAD, branch or staged state; they leave out what the run's folder leaves out; the nested run's state folder is hidden from git) → `tests/unit/test-already-failing-test.sh` AF8–AF11, `tests/integration/state-root-isolation-test.sh` SPEC-F

- 2026-11-23 amendment (#2592: large text through stdin or a file) → `tests/unit/large-text-not-argv-test.sh` L1 (the result writer, 1.2 MiB), L2 (intake's data), L3 (a comment's body on stdin), L4 (lint detail), L6 (L5, the monitor's checks, went with monitor, #2680), (a stage-io comment for a 1.2 MiB prompt); L1 also refuses data that is two JSON values; `tests/unit/hydrate-issue-texts-test.sh` H8 (hydrate keeps an issue past one argument's limit in its result, audit D-2)

- §6a amendment 2026-11-22 (#2586: progress is a change to the tracked files) → `tests/unit/attempt-progress-test.sh` P6 (notes alone: no progress), P8 (a non-repository stage's cut-off steps: progress), P9 (the same steps again: none), P13 (#2532's build: notes, cut-off steps, a report and new findings, the repository unchanged — no progress; a change to its files is); `tests/unit/stage-retry-test.sh` R10 (amended: a code-writing stage's other output alone is no progress)

- §6 amendment 2026-11-21 (#2582: a stop says why; a delegate's work is reported) → `tests/unit/merge-v2-result-test.sh` R1 (a refused merge is misconfigured, with gh's error and the PR link), SPEC-30 (gh that cannot reach GitHub stays unavailable); `tests/integration/merge-policy-auto-test.sh` R3 (both merge policies: pr keeps the link and says the PR was opened and the merge refused); `tests/unit/merge-v2-result-test.sh` R1b (a rate limit, secondary included, "try again", "something went wrong" and no output stay unavailable; a refusal stays a refusal); `tests/integration/stage-stop-names-cause-test.sh` S1 (a stage with no model call that ends unavailable: the stop names it and its reason, never the model), S2 (one that ends misconfigured: pipeline.end and the state's reason), S3 (an empty model reply, the reason in the stage's own words: the model is named), S4 (a credential and a private path are cleaned from the stop), S5 (broken on an engine code, or interrupted: no stage_stopped word, no engine code); `tests/integration/cycle-gate-unavailable-aborts-run-test.sh` ADR-063 §4 (a router reason with no mark still says the model could not be reached); `tests/integration/router-loop-rate-limit-test.sh` R2 (a failed call is marked on both paths; a good call and a new dispatch clear it); `tests/unit/run-open-items-test.sh` R2 (the words)

- Amendment 2026-11-20 (#2573: one shared, forgiving reader of test output) → `tests/unit/test-output-reader-test.sh` TR1 (#1764's round 1: the unit file and both `e2e:` files, under three spellings of the staging folder, are findings with their reasons), TR2 (round 2's relative paths are findings), TR3 (the red set holds every failing file, repo-relative), TR4 (every failing file's output reaches the error channel), TR5 (colour codes, a carriage return, a suite name with digits, `_` and `-`; a TIMEOUT's suffix is not the path; a FAIL with no path names no file), TR6 (the runner summary counts every marker), TR7 (no code outside the reader reads the marker or tally lines with a pattern of its own, over a scan that read the engine's files), TR8 (an indented marker or tally is not one), TR9 (a check named like a marker is the reason), TR10 (a green run holding such lines stays green), TR11 (a nested runner fixture makes no finding), TR12 (a path with a space is whole), TR13 (a path that is not a file names none), TR14 (a column-0 `jq: error` line ends a check's message); `tests/unit/run-mutation-empty-dir-clean-gate-test.sh` SPEC-2 (the red set's marker pattern is the reader's)

- §6a amendment 2026-11-18 (#2565: a try that changed nothing hands its findings on) → (no-change-handoff-test.sh, gone with the hand-off, 2026-12-10: no result carries answers, so nothing is handed on — a finding answered not mine reaches its records' creator as every record answer does, ADR-077; the rule that a try that changed nothing is not run again stays, `tests/unit/stage-retry-test.sh` R4; retired: H1–H11)

- §11 amendment 2026-11-18 (#2563: only the runner's own tree) → `tests/integration/run-timed-out-test.sh` P1–P4 and `tests/integration/resume-after-run-timeout-test.sh` P4, (was P5 — in `tests/integration/run-timed-out-test.sh` P5) (a process a trap-less stage started is ended), both run under `tests/lib/timeout-child-only-stub.sh` (a `timeout` that dies on TERM and signals only its child)

- §6 amendment 2026-11-14 (#2543: a call told its time is up ends router_timeout) → `tests/unit/route-time-up-not-done-test.sh` T1, T3, T5

- §6a amendment 2026-11-14 (#1769: zero files changed is said however the call ended; the end-reason comment lists exactly the values) → `tests/unit/build-discrepancy-warn-inside-banner-test.sh` [#1769] cases; `tests/unit/route-loop-terminated-reasons-test.sh` DSEND-1

- §7 amendment 2026-11-08 (#2493: a signal that arrives while a handler runs is ignored) → `tests/integration/teardown-repeat-signal-test.sh` T3–T5 (TERM every 10 ms to the run's group: the run still ends rc 1, release (T4a) and persist (T4b) run, the stage is not run again); `tests/unit/signal-handler-hold-test.sh` H1, H3, H4 (each handler runs once when its first step TERMs its own shell)

- §7 amendment 2026-11-08 (#2489: a stop does not wait on a child it has just stopped) → `tests/unit/stage-stop-on-signal-test.sh` S11 (a trap that stops a bounded stage and exits ends within 1 s, 20 times in a row)

- §6a amendment 2026-11-07 (#2487: a first unusable try is run again) → `tests/unit/stage-retry-test.sh` R12
- §6a amendment 2026-11-02 (#2460: new own findings are progress — superseded 2026-12-12, audit C2: a records change is, `tests/unit/attempt-progress-test.sh` P10, P11; a stage's own check is a retry) → `tests/unit/own-check-retry-test.sh` R1–R3
- §6a amendment 2026-11-02 (#2454: a cut-off call's saved steps are progress) → `tests/unit/attempt-progress-test.sh` P8, P9
- §5 amendment 2026-11-01 (#1754: a failed result write leaves no result) → `tests/unit/test-plugin-result-write-fallback-test.sh` SPEC-1; `tests/unit/test-result-reason-contract-test.sh` SPEC-2; `plugins/agent/intake/tests/intake-result-test.sh` SPEC-3, SPEC-4; `tests/unit/plugin-primary-output-atomic-test.sh` SPEC-5–SPEC-8; `scripts/lib/lint-atomic-write-unchecked.sh`
- §6a amendment 2026-10-31 (#2439: the engine owns every retry, for every stage) → `tests/unit/stage-retry-test.sh` R1–R10; `tests/unit/route-one-call-per-try-test.sh` O1–O6; `tests/unit/retired-retry-settings-test.sh` T1–T6; `tests/unit/attempt-progress-test.sh` P1–P5
- §6a amendment 2026-11-01 (#2443: the result file is not progress; the notes are; each try knows its number) → `tests/unit/attempt-progress-test.sh` P1, P5–P7; `tests/unit/stage-retry-test.sh` R10, R11; `tests/integration/write-boundary-revert-test.sh` D7
- §7: a second signal during teardown does not cut it short; release finishes and persist
  still runs → `tests/integration/teardown-repeat-signal-test.sh`
- §11: limit resolution precedence (template > env > 20700), misconfigured validation →
  `tests/unit/run-limit-precedence-test.sh`
- §11: run ends `timed_out`, `pipeline.end` event carries stage + `limit_s`, watchdog
  fires between dispatches, TERM-ignoring stage reaped within TERM+10 s, always-run
  stages execute →
  `tests/integration/run-timed-out-test.sh`
- §11: watchdog reaped on clean exit, pipeline status unchanged after normal run →
  `tests/unit/run-watchdog-clean-exit-test.sh`
- §11: resumed run gets fresh watchdog; `get_resume_recommendation(timed_out)` =
  `manual_resume_only` → `tests/integration/resume-after-run-timeout-test.sh`
