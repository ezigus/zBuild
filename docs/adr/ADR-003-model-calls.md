# ADR-003 — Model calls: tiers, providers, tools and limits

**Status:** Live

Every model call goes through the router (`core/router/`), and no code names a model.

## Decision

### §1 — Models are data

Code names a model only by tier, T0–T4 (T0: no model; T1: micro; T2: standard; T3: heavyweight; T4: experimental, opt-in). `config/models.json` maps each tier to `{provider, family}` (an `id` may pin one exact model), and carries no prices. A stage's tier is its stage file's `config.tier_default`, or a call's own `tiers:` entry; the operator's `ZBUILD_<PLUGIN>_TIER` (named for the plugin the stage runs, so the eight lens stages share `ZBUILD_REVIEW_LENS_TIER`) and the template's tier win over it. A stage with no tier fails loudly; a tier must be `T0`–`T4`.

### §2 — Providers

Each provider is a module, `core/router/providers/<provider>.sh`, that resolves a family to the model to ask for, reports each call's cost and the model that answered, and turns zBuild's tool words into its own arguments. The router never knows a provider's model names or prices. A tier naming a provider with no module fails loudly. A call's stream is judged only by the CLI's own records: a `rate_limit_event` whose status is `rejected`, or the final `result` line. For Anthropic a family resolves to its alias, so every run uses the newest model of that family, and the CLI is installed at its latest. `model.outcome` records `model_used`, `cost_usd` and `cli_version` for every call, failed ones included. An unknown cost is never 0: under a spending cap (`ZBUILD_BUDGET_USD`) the router then refuses further calls.

### §3 — Every call is listed, with its tools

A stage file lists every model call its stage makes, by name, with its tools in zBuild's words: `read-files`, `edit-files`, `run-commands`, `read-git`, `read-github`, `web-search`, `subagents`, `todo-list`. A call that lists none has none. The router refuses a call its stage does not list, before the model runs; a word a provider cannot supply refuses the run at start. Every call gets no MCP server.

### §4 — The call's hook guards what the words let through

- test-author's hook refuses a Read or Grep of a working-copy file outside the test folders, naming that file in the read-only copy.
- `read-git` without `run-commands`: the shell runs only `git diff`, `git log`, `git show` and `git status`, nothing chained or redirected.
- `read-github`: the shell runs only the engine's wrapper `zbuild-gh-get <endpoint> [jq-filter]`, a GET of GitHub's REST API with no field or header; the model's environment holds no GitHub token, and what the wrapper returns is redacted.
- `subagents`: a subagent runs on its call's model; one asked for a model is refused.
- `web-search`: see ADR-004 §4.
- A refusal says what may run, and is valid JSON whatever the refused command holds.

### §5 — Limits per call

A call's seconds come from the template's `router:` for its stage, then `ZBUILD_ROUTER_TIMEOUT`, then the stage file (`config.router`, or a call's own `limits:` entry), then 300 s; its turns the same way with `ZBUILD_ROUTER_MAX_TURNS`, then 0, which is none. After a stage's call timed out in a loop, its next try's turn limit is raised by half (at most double the first), and that raised limit wins over all of them. One call a try: the router does not retry a call. A call runs with the CLI's background tasks off, so a command that passes its tool limit is stopped and the model told, and the call ends with its answer rather than waiting on a command left running; it is set in the engine's own settings for the call, which a repository's settings cannot undo. A call is told its budget in its prompt, from the same values the router enforces; it is told its time is up when its limit passes, and is killed a grace later (`ZBUILD_CALL_GRACE_S`, 300 s). A call told its time is up ends `router_timeout`, and is not done; it was told only when its tool hook refused it a tool for time and marked that, never because its stream holds the words it is told. A call that ends without its done word (`LOOP_COMPLETE`), and not for a limit, a signal or a failure, ends the try `unusable` (`no_done_sentinel`); a re-ask a take makes of a stage's records is read as ADR-067 §5 says, done word or not.

### §6 — Effort

A call's `effort` is medium unless its stage file says otherwise.

## Why

Model names and prices change faster than code; tools named in zBuild's words let any provider run any stage, and a guard on each call keeps what a model can touch to what its job needs.

## Enforced by

- §1 → `tests/unit/tier-resolve-test.sh`; `tests/unit/call-tier-limits-test.sh` CT1, CT3
- §2 → `tests/unit/router-provider-modules-test.sh`; `tests/unit/router-rc-classify-test.sh`; `tests/integration/router-loop-emits-model-events-test.sh`; `tests/unit/ci-claude-code-latest-test.sh` SPEC-1
- §3 → `tests/unit/call-tools-test.sh` C1, C2, C4, C5
- §4 → `tests/unit/call-hook-test.sh`; `tests/unit/read-github-tool-test.sh` RG1, RG2, RG4; `tests/unit/judge-tools-test.sh`
- §5 → `tests/integration/router-timeout-precedence-e2e-test.sh`; `tests/unit/call-tier-limits-test.sh` CT2, CT4; `tests/integration/call-limits-agree-test.sh` CL5; `tests/unit/route-one-call-per-try-test.sh`; `tests/unit/call-time-up-hook-test.sh`; `tests/unit/call-hook-test.sh` G9; `tests/unit/route-time-up-not-done-test.sh` T4, T6 (told only by the hook's mark); `tests/unit/record-loop-reask-test.sh` LA1; `tests/unit/router-call-isolation-test.sh` RI1, RI2
- §6 → `tests/unit/router-effort-test.sh` E1
