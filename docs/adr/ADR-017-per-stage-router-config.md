# ADR-017: Per-Stage Router Configuration

**Status:** Accepted (2026-05-29); amended 2026-11-03 (#2464, §11: `tools: read`); amended 2026-11-09 (#2507, §12: every model call is listed by name, with its tools in zbuild's words — `tools:` is removed); amended 2026-11-22 (#2584, §12: `read-github`, a read-only lookup of GitHub for the judging stages); amended 2026-12-13 (ADR-078: templates name stages; roles gone); amended 2026-12-15 (audit E, §12: a call's own tier and limits, `tiers:` and `limits:`).
**Date:** 2026-05-29
**Amended:** 2026-10-31 (#2439, ADR-054 §6a) — `router.retries`, `router.retry_on_exhaustion` and `router.max_iterations` are removed: a stage makes one model call per try, and the template's per-stage `retry:` is the only retry (amendment at the end).
**Amended:** 2026-08-09 (#1820, ADR-054) — noting that #1816 inserts the manifest layer into ADR-017's resolution chain; per-stage router config is now resolved through the manifest-declared data path before falling through to the template/global config tiers documented here.

## Context

The router (`core/router/route.sh::route_to_model`) treats every LLM call
identically: same timeout, same tier resolution path, same budget posture,
regardless of which pipeline stage invoked it. The single global default
at `core/router/route.sh:48`:

```bash
local secs="${ZBUILD_ROUTER_TIMEOUT:-300}"
```

is the only knob, and the only escape hatch is the session-wide
`ZBUILD_ROUTER_TIMEOUT` env var.

That uniformity was fine when every stage's prompt was roughly the same
shape. It is no longer fine. Stages have very different workloads:

- **plan** sends a small prompt (intake goal + scope context), gets a
  structured JSON response, typically completes in 100–180s on Sonnet.
  300s is comfortable headroom.
- **build** sends the full plan + scope manifest + redaction context and
  expects a multi-file diff response. Empirically the prompt is the
  largest in the pipeline, the response is the largest, and 300s catches
  the easy cases but not the median.
- **review** sends a verdict prompt with the plan + diff and expects a
  small `{verdict, confidence, ...}` payload. Faster than plan.

Dogfood evidence from run `20260529124603-91950` on the live install:
`router.error rc=124 reason=claude_cli_failed` at exactly 300s after the
build-stage route. Retry returned an empty response (`input_tokens=0
output_tokens=0`). Build plugin wrote an empty diff. Review correctly
blocked. The chain was faithful, but the operator burned 5+ minutes of
wall-time before learning that the build prompt needed more headroom.

The naïve fix is to raise the global default. That's blunt:

- 300 → 600 doubles the failure-detection latency on plan and review
  stages where the original 300s was already generous.
- It doesn't actually express the operator's intent. The intent is
  *"build needs more time than plan does"*, not *"every stage gets more
  time."*

The architectural pattern for this kind of per-stage knob is already
established by ADR-015 v3, which added `io.destinations`, `io.tail_lines`,
and `io.redact` to the per-stage template block. Each is plumbed through:

1. Awk parser arm in `_tpl_parse_stage_data` (template.sh:107-145).
2. Name-mangled env var `_TPL_STAGE_<KNOB>_${safe_id}`, exported for
   plugin subshell inheritance (#448 lesson).
3. Accessor function `template_stage_<knob>` (template-accessors.sh).
4. Validator (`_tpl_validate_io_knobs`, template-validate.sh).
5. Consumer reads the accessor with a fall-back chain.

Adding a per-stage **router** configuration surface in the template is
the same pattern applied to a new sibling block. The router becomes
stage-aware via the already-exported `ZBUILD_CURRENT_STAGE` (PR #438).

## Decision Factors

**Global default vs. per-stage knob.**

- Global default: zero new code, but slow-failures on plan/review when
  raised, and doesn't match operator mental model. Rejected.
- Per-stage knob in template: ~150 LOC, matches ADR-015 v3 pattern,
  expresses the actual intent, ships sane defaults. Accepted.

**Separate ADR vs. ADR-015 amendment.**

- ADR-015 amendment: smaller. But ADR-015 is about *observability* (what
  the stage did, where to send the record). Router configuration is a
  different concern — it's about *how the stage's LLM call is shaped*.
  Folding them obscures both ADRs.
- Separate ADR (this one): makes the router-becomes-stage-aware contract
  change explicit. Accepted.

**`router:` block vs. flat `router_timeout_s:` field.**

- Flat field: simpler v1, but every future knob (tier, budget,
  model_override) needs another flat field at the stage level. Schema
  flattens, intent gets lost.
- Block (`router: { timeout_s: N, ... }`): mirrors the existing `io:`
  block. Future knobs slot in naturally without another ADR. Accepted.

**Override precedence: who wins?**

- Three layers: per-stage template, global env var, compile-time default.
- Per-stage MUST win the env var (otherwise operators can't pin a build
  stage's timeout regardless of what the env says).
- Env var MUST win the compile-time default (existing behavior; CLI
  invocations outside a pipeline still respect it).
- Decision: per-stage > env var > compile-time default.

**Default value retention.**

- Compile-time default stays at 300s. Single-shot CLI invocations and
  any stage that doesn't pin a template value still get the existing
  behavior. No silent behavior change for unmigrated templates.

## Decision

1. **Per-stage router configuration surface in the pipeline template.**
   New optional block under each stage:

   ```yaml
   stages:
     - id: build
       gate: auto
       roles: [builder]
       io:
         destinations: [file, stdout]
         tail_lines: 200
       router:
         timeout_s: 900
   ```

   First knob: `timeout_s`. Future knobs reserved (see §8). Absent
   `router:` block → no per-stage override (existing precedence kicks
   in).

2. **Resolution precedence** (highest first):
   1. Per-stage template `router.<knob>`.
   2. Global env var `ZBUILD_ROUTER_TIMEOUT` (and analogous future env
      vars).
   3. Compile-time default in `core/router/route.sh` (300 for
      `timeout_s`, unchanged).

3. **One chokepoint helper for resolution** — the router reads the
   resolved value via a small lookup that captures the precedence rule
   in one place. Pattern:

   ```bash
   _route_resolve_timeout() {
       local v
       v="$(template_stage_router_timeout "${ZBUILD_CURRENT_STAGE:-}" 2>/dev/null || true)"
       [[ -n "$v" ]] && { printf '%s' "$v"; return 0; }
       printf '%s' "${ZBUILD_ROUTER_TIMEOUT:-300}"
   }
   ```

   Centralising the precedence in `_route_resolve_*` helpers (rather
   than inlining at every consumer) means the rule is checkable by a
   future linter the same way ADR-004's redaction chokepoint is, and
   the same shape that ADR-015 used for `capture_stage_io`.

4. **Template parser extension.** Awk arm in
   `_tpl_parse_stage_data` for `router.timeout_s` inside a per-stage
   `router:` block. Pipe-delimited stage emit grows from 6 fields to 7
   (`id|roles|strategy|io_dests|io_tail|io_redact|router_timeout`).
   Name-mangled storage as `_TPL_STAGE_ROUTER_TIMEOUT_${safe_id}`,
   **exported** alongside the other `_TPL_STAGE_*` vars (#448 lesson:
   plugin subshells must inherit). Accessor `template_stage_router_timeout`.

5. **Validator.** Reject non-integer values and values outside
   `1..3600` at template load. Actionable error: `template: router.timeout_s for stage '<id>' must be integer in 1..3600, got: <val>`.

6. **Defaults shipped in `config/templates/standard.yaml`:**

   | stage | `router.timeout_s` | rationale |
   |---|---|---|
   | intake | (not set) | no router call — uses `gh issue view`, command-kind |
   | plan | 300 | structured JSON, observed 100–180s baseline (#424 evidence) |
   | build | 900 | plan + scope + redaction context, multi-file diff output, observed timeout at 300s (run `20260529124603-91950`) |
   | review | 300 | short verdict JSON, faster than plan |

   Future stages adopt explicit values when they wire into the router.

7. **Audit trail.** `model.route` event payload gains a `timeout_s`
   field showing the resolved value that was in effect for the call.
   Schema entry added to `config/event-schema.json`. Operators can
   answer "did my override take effect?" from `events.jsonl`.

8. **Sibling knobs in the `router:` block.**

   **`router.tier` — LIVE as of #1252.** A per-stage tier OVERRIDE. It pins a
   tier ORDINAL (`T0`–`T4`, ADR-003 — never a model name) for one stage, so a
   per-repo template can raise or lower a single stage's tier without touching
   the plugin manifest or an env var.

   - **Naming reconciliation.** §8 originally reserved this as
     `router.tier_default`. The shipped key is **`router.tier`**, deliberately
     *not* `tier_default`: at the template layer it is an *override*, and the
     word "default" stays with the manifest's `config.tier_default` (the
     fail-loud source of truth, #1231). Template layer = `router.tier`
     override; manifest layer = `config.tier_default` default.
   - **Precedence** (highest first), resolved in `resolve_tier`
     (`scripts/lib/tier-resolve.sh`), which is called BY THE PLUGIN with the
     current stage id (`ZBUILD_CURRENT_STAGE`, exported on every dispatch path):

         env ZBUILD_<ID>_TIER  >  template router.tier  >  manifest config.tier_default  >  fail-loud

     The template source sits BETWEEN the env override and the manifest default.
   - **Implementation differs from the other router knobs on purpose.** Unlike
     `timeout_s`/`max_turns`/`max_iterations`/`retries` (parser-array + name-
     mangled var + `_route_resolve_*` chokepoint in `core/router/route.sh`),
     `router.tier` is read LAZILY from the loaded template source via the
     accessor `template_stage_router_tier` (modelled on
     `template_stage_negctl_timeout`). It threads through NO parser array and
     changes no row shape. The accessor validates `^T[0-4]$` at read time and
     fails loud on a bad value (e.g. `T9` or a model name); it prints nothing
     when unset, so absence preserves the #1231 manifest-default behavior
     exactly. The tier is consumed by `resolve_tier` (which the plugin already
     calls), NOT by a `_route_resolve_*` router helper, because the tier is
     resolved before `route_to_model` is invoked.

   Still reserved as future siblings (same plumbing as `timeout_s`):

   - `router.budget_usd` (per-stage cost cap)
   - `router.model_override` (pin a specific model for one stage)

   Each future addition: validator update, accessor, `_route_resolve_*`
   helper, and `model.route` event field. Same shape as `timeout_s`.

## Consequences

**Positive:**

- Build stage's 5-minute median wall-time gets the room it needs without
  punishing plan/review's faster failure-detection.
- Operator intent (`"build needs more time than plan"`) becomes
  expressible directly in the template rather than via an awkward
  global env var that affects everything.
- The audit trail (`model.route` events) shows the resolved per-stage
  value, so a future operator debugging "why did this call take so
  long?" can answer it from the events log without re-reading config.
- The pattern (parser + name-mangled env var + accessor + validator)
  is already proven by ADR-015 v3; this is a deliberate small step.
- Reserved sibling knobs (`tier` [live, #1252], `budget_usd`,
  `model_override`) get implemented without further ADR overhead,
  reducing the future paperwork cost.

**Negative / costs:**

- Template schema grows. Operators authoring custom templates have
  more knobs to keep track of. Mitigation: per-stage `router:` is
  optional; absence preserves existing behavior.
- Pipe-delimited contract in `_tpl_parse_stage_data` grows from 6 to 7
  fields. Every consumer of the parsed stage data must update. (The
  same kind of churn ADR-015 v3 already absorbed without regression.)
- One more variable that has to be exported for plugin subshells
  (`_TPL_STAGE_ROUTER_TIMEOUT_${safe_id}`). Lesson from #448 says we
  must export, and lock it via a regression test that calls `printenv`
  in a child shell after `load_template`.
- `model.route` event schema change is a touch of schema churn. Mitigation:
  the field is additive (schema-as-warn passes unknown fields).

**Open follow-ups (file separately if/when needed):**

- Per-stage `router.tier` shipped in #1252 (renamed from the reserved
  `router.tier_default`; see §8). `router.budget_usd` and
  `router.model_override` remain reserved (covered by §8; implementation
  follows the same plumbing).
- Per-stage `router.retry_strategy` (would change the router's
  retry-on-rc=1 behavior; bigger semantic change, separate ADR).
- A CLI subcommand `zbuild template show <id>` that prints the
  resolved per-stage router config so operators can verify before a
  run.

## References

- [ADR-013](ADR-013-canonical-stage-list.md) — canonical stage list;
  this ADR's per-stage knobs apply across the same set.
- [ADR-015](ADR-015-stage-io-capture.md) — the per-stage knob pattern
  this ADR mirrors (`io.destinations`, `io.tail_lines`, `io.redact`).
  Same parser arm, same name-mangled env var, same export-for-plugin
  rule.
- `core/router/route.sh:48` — the current single-global-default line
  this ADR replaces with a precedence-aware resolver.
- `core/pipeline/template.sh:107-145` — awk parser to extend.
- `core/pipeline/template.sh:117-126` — name-mangled env var export
  pattern (#448 lesson: must export for plugin subshells).
- `core/pipeline/template-accessors.sh` — accessor pattern to mirror.
- `core/pipeline/template.sh:119-150` — validator pattern.
- `config/templates/standard.yaml` — defaults landing target.
- `config/event-schema.json` — `model.route` event extension.
- #424 (closed) — the previous router-timeout adjustment (120s → 300s).
  This ADR is the right architecture for what #424 attempted as a
  global default.

## Implementation Notes (Accepted — 2026-05-29)

Implemented in **PR for #455** on branch `feat/455-per-stage-router-timeout`:

- Awk parser extended in `core/pipeline/template.sh::_tpl_parse_stage_data`
  with a new `router:` block arm and `timeout_s:` field; pipe-delimited
  emit grows from 6 to 7 fields.
- Validator `_tpl_validate_io_knobs` extended with a 4th nameref arg
  (`rtimeouts_ref`) and rejects values outside `1..3600` with the
  actionable error `template: router.timeout_s for stage '<id>' must be
  integer in 1..3600, got: <val>`.
- Name-mangled env var `_TPL_STAGE_ROUTER_TIMEOUT_${safe_id}` is appended
  to the existing `export` statement (#448 lesson — plugin subshells
  must inherit; locked by `Tv3-16` and the
  `tests/integration/router-timeout-precedence-e2e-test.sh` subprocess-
  boundary test).
- Accessor `template_stage_router_timeout` added.
- Router gains the generic precedence chokepoint
  `_route_resolve_knob <accessor_fn> <env_var> <default>` and a concrete
  `_route_resolve_timeout` (per-stage > `ZBUILD_ROUTER_TIMEOUT` > 300s).
  When per-stage and env both set with different values, a
  `router.timeout.override_ignored` event is emitted for audit.
- `model.route` and `model.outcome` events both carry the resolved
  `timeout_s` field. `router.timeout.override_ignored` added to
  `config/event-schema.json::known_types`.
- `config/templates/standard.yaml` ships defaults: plan=300, build=900,
  review=300; intake stays without a router block (no router call).

Out-of-scope-for-v1 siblings reserved in §8 (`budget_usd`,
`model_override`) are deliberately *not* implemented here — they will
reuse the `_route_resolve_knob` chokepoint and the same parser/validator/
accessor pattern when they land.

A separate issue tracked alongside this ADR (**#456 — intake refuse-on-closed**)
is *not* covered here — it's a behavioral guard in the intake plugin, not a
router contract change, and has no interaction with this ADR's status.

## Amendment — `router.max_turns` accepts 0 sentinel (Wave 19-M, #762/#763)

`router.max_turns` uniquely accepts `0` as a sentinel meaning "omit the
`--max-turns` flag from claude argv" (semantics per ADR-018 §sentinel
amendment, Wave 19-M, #762). Other `router.*` knobs (`timeout_s`,
`max_iterations`, future additions) retain their strict positive lower bounds.
The validator-rejection invariant for `1..200` is explicitly widened to
`0..200` for this knob only.

The sentinel is honored at all three resolution points: per-stage template
field (`router.max_turns: 0`), env-var (`ZBUILD_ROUTER_MAX_TURNS=0`), and
the compile-time default (still `25`; `0` would only apply if the default
itself ever changed — see the ADR-018 amendment's forward-compat note).

## Amendment — `router.retries` retry-on-timeout knob (#1230)

Adds a fourth per-stage `router:` knob, `retries` (sibling of `timeout_s` /
`max_turns` / `max_iterations`), parsed/validated/exposed via the same pattern:

- Parser: `router.retries` collected at every stage/defs/recursive-flow site;
  name-mangled export `_TPL_STAGE_ROUTER_RETRIES_${safe_id}` appended to the
  `export` statement (#448 lesson).
- Validator: integer in `0..10`; `0` is the explicit opt-out (unlike the
  other knobs' positive lower bound, `0` is *valid* — it means "no retry").
- Accessor: `template_stage_router_retries`.
- Resolver: `_route_resolve_retries` via `_route_resolve_knob`
  (per-stage > `ZBUILD_ROUTER_RETRIES` > **default 0**). When per-stage and env
  differ, `router.retries.override_ignored` is emitted for audit.

Precedence table (unchanged shape; `retries` row added):

| knob             | per-stage field         | env var                      | default |
| ---------------- | ----------------------- | ---------------------------- | ------- |
| timeout_s        | `router.timeout_s`      | `ZBUILD_ROUTER_TIMEOUT`      | 300     |
| max_turns        | `router.max_turns`      | `ZBUILD_ROUTER_MAX_TURNS`    | 25      |
| max_iterations   | `router.max_iterations` | `ZBUILD_ROUTER_MAX_ITERATIONS` | 10    |
| retries          | `router.retries`        | `ZBUILD_ROUTER_RETRIES`      | 0       |

Unlike the other knobs, `retries` is honored by **both** leaf model-call paths
so every leaf node respects it wherever it sits: the single-shot
`_route_call_claude` (an internal retry loop) AND the agentic-loop
`route_to_model_loop` (an intra-iteration retry layered before the #1208
cross-iteration `timeout_recur` breaker). The retry-on-timeout escalation
semantics are specified in ADR-029. New events
`router.timeout.retry` + `router.retries.override_ignored` added to
`config/event-schema.json::known_types`.

## Amendment §11 — a plugin declares its own budget (#1816)

`timeout_s`, `max_turns` and `retries` resolved only from the template, so a
stage's budget was a property of whichever flow happened to run it rather than
of the work it does. The reasoning behind each number already lived in the
plugin's manifest — `plugins/agent/impact/manifest.yaml` explains a
`timeout_s` of 600 in a comment above `tier_default`, a value the manifest was
not allowed to hold — and the number itself was duplicated into the template,
where the justification argues from plugin-intrinsic facts.

The manifest becomes a fourth layer, below env and above the compile-time
constant:

```
template accessor  →  environment variable  →  manifest config.router.*  →  constant
```

Ordering rationale: the template still wins, so a flow can right-size a stage
for a fast lane; env stays the operator escape hatch; the manifest replaces the
compile-time constant as the **default**, which is what it always was — a
default nobody could state per stage.

| knob      | manifest key               | range  | constant |
| --------- | -------------------------- | ------ | -------- |
| timeout_s | `config.router.timeout_s`  | 1..3600 | 300     |
| max_turns | `config.router.max_turns`  | 0..200  | 25      |
| retries   | `config.router.retries`    | 0..10   | 0       |

Ranges are the template's ranges, deliberately: one value, two places it can be
written, one notion of "valid". `max_iterations` is **not** in the set — the
issue scopes to the three knobs that bound a single model call; how many times
a cycle re-enters a stage is a property of the cycle, and a plugin placed in
two different cycles has no answer for it.

- Reader: `manifest_router_knob <manifest> <knob>`
  (`core/plugin-registry/manifest-router-budget.sh`, sourced by
  `manifest-validation.sh` so every existing reader reaches it), addressing the block by
  PATH — a top-level `router:` is a different key and is not read. `yaml_get`
  cannot express this: its nested form is one level deep and would match a
  `timeout_s:` at any depth under `config:`.
- Resolver: `_route_manifest_knob` feeding `_route_resolve_knob`'s new fifth
  argument. Which plugin is being served comes from `ZBUILD_PLUGIN_DIR`, the
  dispatch identity the engine exports at `plugin_hook_call` (ADR-054 §3,
  #1862) — route.sh serves 25 plugins and, before that, had no way to reach the
  manifest of the one it was serving.
- Validator: `validate_manifest` rejects a non-numeric or out-of-range value
  and an unknown key inside `config.router`. A typo'd budget is inert rather
  than merely wrong, so it fails at the boundary.

**A manifest that declares nothing behaves exactly as before.** An absent
`config.router` block resolves to the same constant, byte-identical; no plugin
is required to migrate, and none does in this change. That fallback is what
keeps this one change rather than fourteen.

The `router.*.override_ignored` audit events are unchanged: they report the
env-vs-template conflict only. A manifest default losing to env or template is
not a conflict — it is the design — and eventing it would make every declaring
plugin noisy on every dispatch. The one record that did change is
`router.max_turns` telemetry: a plugin declaring the `0` sentinel now
classifies as `manifest` rather than `default`, which is the one source it is
not.

## Amendment 2026-10-31 (#2439) — the call-retry and call-limit knobs are removed

`router.retries` (#1230), `router.retry_on_exhaustion` (#1879) and `router.max_iterations` (#467) each
repeated a model call inside a stage, below the engine's own retry (ADR-054 §6a), so a timed-out stage was
retried at two or three levels at once. They are removed: a template stage that sets `router.retries` or
`router.max_iterations` is refused at load with a message pointing at `retry:`; a manifest's
`config.router` accepts only `timeout_s` and `max_turns`; `ZBUILD_ROUTER_RETRIES`,
`ZBUILD_ROUTER_RETRY_ON_EXHAUSTION` and `ZBUILD_ROUTER_MAX_ITERATIONS` are gone. The precedence rows for
these knobs in the amendments above no longer apply.

## Amendment 2026-11-01 (#2448) — §11: `tools: none`

A plugin may declare `config.router.tools: none`. Every one-shot model call it makes (`_route_call_claude`) then has no tools: the router passes `--strict-mcp-config --tools ""`, so no built-in tool and no MCP server from the machine's config is offered. `none` is the only value; `validate_manifest` refuses any other. It is a property of the work, not of the flow, so it has no template or env layer. The loop path (`route_to_model_loop`) is for work done with tools and does not read it.

## Amendment 2026-11-02 (#2454) — §11: `effort`, medium by default

A plugin may declare `config.router.effort`: `low`, `medium`, `high`, `xhigh` or `max`, which is how hard the model thinks on its calls. Every model call passes `--effort <word>`: the one-shot path (`_route_call_claude`) and the loop path (`route_to_model_loop`) alike. A plugin that declares none gets `medium`, so no call runs at a default nobody chose. `validate_manifest` refuses any other word. Like `tools`, it is a property of the work, so it has no template or env layer. Why: on #1805 run 41452299475 the router passed nothing, and one test-author thinking turn ran for seven minutes until it hit the 32,000-token output limit and was cut off.

## Amendment 2026-11-03 (#2464) — §11: `tools: read`

`config.router.tools` also takes `read`. Every one-shot call such a plugin makes judges, so the router passes `--strict-mcp-config --tools "Read,Grep,Glob"`: the call can open and search files and nothing else. A call from another plugin gets the same when its caller sets `ZBUILD_ROUTE_TOOLS=read` for it; the design coverage check and test-author's assertion check do this. `none` wins over both. `validate_manifest` accepts `none` and `read`, and refuses any other word. Why: on #1805's runs of 2026-11-03, every judge but intake's ran with every tool and write access to the repository (ADR-072 §1).

## Amendment 2026-11-09 (#2507) — §12: every model call is listed by name, with its tools in zbuild's words

On #1805 run 42556446368 tools were chosen in two places: a stage's main call from `config.router.tools` (`none`, `read`, or nothing — every tool the provider ships), and a check inside a stage in code (`ZBUILD_ROUTE_TOOLS=read`). Most calls got everything, and those also loaded every MCP server the machine had. The tool names were Claude's, so no other provider could run the manifests.

1. **A stage's manifest lists every model call it makes, by name, with its tools** (`core/plugin-registry/manifest-calls.sh`):
   ```yaml
   calls:
     main: [read-files, edit-files, run-commands, web-search, subagents, todo-list]
     coverage: [read-files, read-git, web-search, subagents]
   ```
   - `main` is the stage's own call. A check inside the stage names its call with `ZBUILD_ROUTE_CALL` (design: `coverage`; test-author and intake: `check`).
   - A call that lists no words (`[]`) has no tools.
   - The router refuses a call its stage's manifest does not list (rc 2, event `router.call.refused`), before the model runs. A call made outside any stage has no tools.
   - `validate_manifest` refuses a call that is not a list, and a word that is not one of the words below.
   - `config.router.tools` and `ZBUILD_ROUTE_TOOLS` are removed. The §11 amendments of 2026-11-01 (`tools: none`) and 2026-11-03 (`tools: read`) no longer apply: those calls now list `[]` and the judging set.
2. **The words are zbuild's:** `read-files`, `edit-files`, `run-commands`, `read-git` (git's reading commands: diff, log, show, status), `web-search`, `subagents`, `todo-list`, `mcp`. No word is a bundle of others. `mcp` is given to no call: how a manifest names the MCP servers a call may use is a later decision.
3. **The provider turns the words into its own arguments** (`provider_<name>_tool_args`, ADR-003). A word a stage's provider cannot supply refuses the run at start, with the reason (`_runner_validate_startup_preflight`, `TOOLS_UNSUPPORTED`; there is no warn mode since audit F25, 2026-12-15, ADR-001).
4. **Every call passes no MCP server** (`--strict-mcp-config` for Anthropic), whatever its words.
5. **Who gets what:**
   - build's, design's and test-author's own calls: read-files, edit-files, run-commands, web-search, subagents, todo-list;
   - every judge — issue-acceptance, review-lens, design's coverage check and test-author's assertion check: read-files, read-git, web-search, subagents;
   - intake's two calls and monitor's: none.
6. **The call's PreToolUse hook guards what the words let through** (`core/router/tool-hook.sh`, the hook of ADR-063's 2026-11-08 amendment; its guards ride in its command):
   - **read-git** (without run-commands): the shell runs only `git diff`, `git log`, `git show` and `git status`. `--output`, anything chained or redirected (`;`, `&`, `|`, `$(`, backticks, `<`, `>`, a newline), and any other command are refused, saying what may run. A format string holding `<` or `>` (`git log --format='%an <%ae>'`) is refused with them: the check reads the command as text, and does not tell a quoted `<` from a redirect.
   - **subagents:** a subagent asked for by its own model is refused; it runs on the call's model (ADR-003). Measured on CLI 2.1.319: a subagent gets only its parent's tools, the hook sees its tool calls, and its cost is in the call's total.
   - **web-search:** a query or fetched address holding text that looks like a secret value is refused, and the model is told why (ADR-004). A private file's name alone is not refused. If the definitions of a secret cannot be read, the search is refused: the guard fails closed.
   - **test-author's own call** reads the existing code in the copy of the code from before the change (ADR-072 §2).
   - The hook is given to every call with tools, and to every call with a deadline. Its refusal is valid JSON whatever the refused command holds (tabs, carriage returns, other control characters), so a refusal is never lost to a parse error.
   - **The provider module is loaded for the tools** when the model lookup has not loaded it.
7. **The rules a stage is given say what its calls can do** (`_route_stage_tools_v`, `scripts/lib/stage-limits.sh`): a stage whose own call has no tools is told so; a judging call is told it can open and search files, read git, search the web and hand part of its work to a subagent, and nothing else.

## Amendment 2026-11-22 (#2584) — §12: `read-github`, a read-only lookup of GitHub

On #1764 the engine claimed issues with a `zbuild:claimed` label that did not exist in the repository. The lenses read files and git only, so none could see it.

1. **A new word, `read-github`** (`core/plugin-registry/manifest-calls.sh`): a read-only lookup of GitHub's REST API, and nothing that writes. Like `read-git`, it is the shell, guarded.
2. **The model never builds a gh command line** (review of #2584). A guard that read gh's own command line word by word let grouped and quoted flags through — `gh api -iXPOST …`, `gh api -if title=x …`, `gh api "-f" title=x …`, `'-XPOST'`, `\-f` — and gh built POST and DELETE from them, under `bypassPermissions`, where the hook is the only guard. The one command it may run is the engine's wrapper `zbuild-gh-get <endpoint> [jq-filter]` (`core/router/gh-bin/zbuild-gh-get`, running `core/router/gh-get.sh`), which builds gh's argv itself: `gh api --method GET --paginate [--jq=<filter>] -- <endpoint>`. Exactly what it allows:
   - one or two arguments, taken as data: the endpoint, and a jq filter of at most 4,000 characters (`|` in a filter and `&` in a query are data, never the shell's);
   - the endpoint a REST path — segments of `[A-Za-z0-9._-]` or gh's `{owner}`, `{repo}`, `{branch}`, a leading `/` dropped, never `.` or `..` as a segment, never starting with `-`, not `graphql` — and optionally a query of `key=value` pairs joined by `&` (keys `[A-Za-z0-9._-]` not starting with `-`, values `[A-Za-z0-9._,:%+*-]`); anything else is refused before gh runs, saying the form;
   - gh is killed after `ZB_GH_GET_TIMEOUT` seconds (30 by default; rc 124, saying so), under the watchdog `rsc_gh` uses (`scripts/lib/run-status-comment.sh`).
   No input to it makes a write: gh always gets one `--method GET` and no field, input or header.
3. **The guard** (`core/router/tool-hook.sh --gh-read`, given to a call with `read-github` and no `run-commands`) lets the shell run only `zbuild-gh-get` and one or two words, each plain (`[A-Za-z0-9._/,:%+@-]`, `=` past its first character) or quoted — in single quotes anything, in double quotes no `$` or backtick and a backslash only before `"` or `\` — and nothing holding text that looks like a secret (ADR-004). Every gh command line is refused, and anything chained, expanded or redirected; an unquoted `?`, `&`, `|`, `*`, `[`, `]`, `{` or `}` is refused, telling the model to put it in single quotes. The provider allows `Bash(zbuild-gh-get *)` (`provider_anthropic_tool_args`); with `read-git` it is one shell, allowed both. Under `--git-only`, `git diff --no-index` (which reads any file) is refused too.
4. **No GitHub token in the model's environment.** In the shell that starts the model (`_route_call_env`, `core/router/call-tools.sh`), a `read-github` call's `PATH` leads with the wrapper's folder and `GH_TOKEN`, `GITHUB_TOKEN`, `GH_ENTERPRISE_TOKEN` and `GITHUB_ENTERPRISE_TOKEN` are unset. A token the engine has is written to `<stage scratch>/.zb-gh/token`, a folder only its owner opens, which the wrapper reads (`ZB_GH_TOKEN_FILE`) and gives gh alone; with none, gh's own login serves the wrapper. The hook (`--secret-dir`) keeps every other tool from it: Read and Grep refuse that folder, a path through `..`, and (Grep) any folder above it; no git command may name it, a folder above it, a path through `..`, `~`, `$` or a glob in a full path. The model runs as the same user, so the folder's mode guards against other users only; the hook is what keeps the model out.
5. **Who gets it:** the judging stages — issue-acceptance's call and both of the lens's calls (`main`, `check`). Design's coverage check, test-author's check and the building calls do not (the building calls run commands already).
6. **The rules say so:** a judge with it is told it can "look GitHub up, read-only, with zbuild-gh-get <endpoint> [jq-filter] (a GET of GitHub's REST API, …)" (`_route_tools_said_v`).
7. **What it returns is redacted before the model sees it:** the wrapper passes gh's reply (and its error text) through `apply_scope_redaction`, then the secret mask (`zbuild_mask_secrets_v`), and replaces the token itself; a reply over `ZB_GH_GET_MAX` characters (60,000 by default) is cut, saying so and how to narrow it with a jq filter.

## Amendment 2026-12-15 (audit E) — §12: a call's own tier and limits

Decided with the user 2026-12-15. A stage file names each call's tools (`calls:`) and persona (`personas:`); it may also give a call its own tier and limits, beside them:

```yaml
tiers:
  repo: T2
limits:
  repo: {timeout_s: 600, max_turns: 0}
```

1. **The tier:** a call `tiers:` names runs at it; every other call at the stage's `config.tier_default`. The operator's `ZBUILD_<STAGE>_TIER` and the template's tier still win (`resolve_tier`, `scripts/lib/tier-resolve.sh`).
2. **The limits:** a call `limits:` names gets its seconds and turns (0: no turn limit); every other call the stage's one record (ADR-018, #2584). The router, the time-up warning and the prompt's budget line read them (`zb_call_limits_v`, `scripts/lib/stage-limits.sh`; the budget line in `stage_prompt_compose`).
3. **Validated:** `validate_manifest` refuses an entry for a call `calls:` does not list, a tier outside T0–T4, and limits that are not two whole numbers (`_manifest_validate_call_settings`, `core/plugin-registry/manifest-calls.sh`).

## Enforced by

- Amendment 2026-12-15 (audit E, §12: a call's own tier and limits) → `tests/unit/call-tier-limits-test.sh` CT1 (the tier), CT2 (the limits), CT3 (validated), CT4 (the budget line)
- Amendment 2026-12-13 (ADR-078) → `tests/unit/stage-files-test.sh` SF6 (a template giving `roles:` is refused), SF7 (a manifest a stage runs giving a role is named)
- §12 amendment 2026-11-22 (#2584: `read-github`) → `tests/unit/read-github-tool-test.sh` RG1 (the word), RG2 (the provider allows only the wrapper), RG3 (the guard, its secret folder and the wrapper's folder are given; not to a call that runs commands), RG4 (the wrapper runs, `&` and `|` quoted as data), RG5 (the six bypasses and their separated forms, every gh command line, and anything chained, expanded or redirected refused), RG6 (with and without read-git; `--no-index` and every git path to the token refused), RG7 (who gets it), RG8 (the rules say so), RG9 (no token in the model's environment; Read and Grep kept from its folder); `tests/unit/gh-get-wrapper-test.sh` GW1 (gh's argv), GW2 (an endpoint not a REST path refused before gh runs), GW3 (no write from any input), GW4 (the token from its file), GW5 (the reply redacted and masked), GW6 (the size cap), GW7 (the time limit), GW8 (the shim); `tests/unit/call-tools-test.sh` C6 (amended: issue-acceptance and the lens have it)
- §12 amendment 2026-11-09 (#2507: every call listed by name, with its tools in zbuild's words) → `tests/unit/call-tools-test.sh` C1 (the calls read; none means none; unknown words and `config.router.tools` refused), C2 (the provider translates; `--strict-mcp-config`), C3, C4 (a call gets its tools; an unlisted call is refused; outside a stage, none), C5 (an unsupported word refuses the run at start), C6 (who gets what), C7 (each check names its call); `tests/unit/call-hook-test.sh` G1–G6 (the guards), G8 (a refusal is valid JSON; the web guard fails closed); `tests/unit/call-tools-test.sh` C8 (the provider module is loaded for the tools); `tests/unit/judge-tools-test.sh` T5 (the rules say what a judge can do); `tests/unit/intake-no-tools-test.sh` T1, T2, T4

- §11 amendment 2026-11-03 (#2464: `tools: read`; replaced by §12, #2507) → `tests/unit/call-tools-test.sh` C6, C7
- §11 amendment 2026-11-02 (#2454: `effort`, medium by default) → `tests/unit/router-effort-test.sh` E1–E3
- §11 amendment 2026-11-01 (#2448: `tools: none`; replaced by §12, #2507) → `tests/unit/intake-no-tools-test.sh` T1, T2
- Amendment 2026-10-31 (#2439: the call-retry and call-limit knobs are removed) → `tests/unit/retired-retry-settings-test.sh` T1–T4, T6; `tests/unit/route-one-call-per-try-test.sh` O4, O6
- §Per-stage `timeout_s:` (top-level stage block) is used by fanout, map, and sequential strategies via `template_stage_time_limit`; `ZBUILD_ORCH_TIMEOUT` flat deadline removed — `tests/integration/orch-timeout-applies-test.sh` [#1801/SPEC-1].
- §`_runner_dispatch_always_run` bounds each always-run stage with `template_stage_time_limit` (`timeout_s:` in the stage block); `ZBUILD_RELEASE_TIMEOUT` and `router.timeout_s` no longer read for this purpose — `tests/integration/runner-release-exit-paths-test.sh` [#1801/SPEC-5].
- §Override precedence (`per-stage template > env var > compile-time default`) — `tests/integration/router-timeout-precedence-e2e-test.sh`.

## Amendment 2026-12-13 (ADR-078: stage files)

Templates name stages: a stage's code is found through its stage file's `runs:` (`config/stages/<stage>.yaml`), and a plugin a stage runs gives no `provides.role` (ADR-078 §2, §3). The `roles:` lists and the `provides.role` bindings shown above are history; a template that gives `roles:` is refused.
