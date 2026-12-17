# zBuild Architecture

System view, plugin contract, data flow, state model, glossary. Complements [KEEPERS.md](KEEPERS.md), which catalogs what we preserve from legacy. This document is the new system zBuild is building.

---

## 1. System diagram

```
┌──────────────────────────────────────────────────────────────────────┐
│                              zbuild CLI                              │
│  zbuild pipeline start | zbuild plugin list | zbuild status --json  │
└────────────────────────────┬─────────────────────────────────────────┘
                             │
┌────────────────────────────▼─────────────────────────────────────────┐
│                          core/ (engine)                              │
│                                                                      │
│  ┌────────────────┐  ┌────────────────┐  ┌────────────────────────┐  │
│  │ plugin-        │  │   event-bus    │  │      redaction         │  │
│  │ registry       │◀▶│ (JSONL)        │  │   (chokepoint helper)  │  │
│  │ (manifest,     │  │                │  │                        │  │
│  │  discovery,    │  └────────────────┘  └────────────────────────┘  │
│  │  lifecycle)    │  ┌────────────────┐  ┌────────────────────────┐  │
│  └───────┬────────┘  │     state      │  │       locks            │  │
│          │           │ (atomic, flock,│  │ (admission gate,       │  │
│          │           │  resume, .bak) │  │  in-process, per-host) │  │
│          │           └────────────────┘  └────────────────────────┘  │
│          │           ┌────────────────┐                              │
│          │           │     github     │                              │
│          │           │ (label contract,│                             │
│          │           │  live comment) │                              │
│          │           └────────────────┘                              │
└──────────┼──────────────────────────────────────────────────────────┘
           │
┌──────────▼──────────────────────────────────────────────────────────┐
│                            plugins/                                 │
│                                                                     │
│   kind: agent         kind: tool         kind: orchestrator         │
│   (LLM-driven:        (non-LLM:          (patrol)                   │
│    8 review lenses,    git, gh, CLI                                 │
│    stage handlers:     integrations)                                │
│    intake, design,                                                  │
│    test-author, build,                                              │
│    review-lens,                                                     │
│    issue-acceptance)                                                │
│                                                                     │
│   kind: claim-        kind: daemon                                  │
│   coordinator         (poll, triage,                                │
│   (github-labels       patrol,                                      │
│    default,            fleet-failover)                              │
│    ttl-leases later)                                                │
└─────────────────────────────────────────────────────────────────────┘
```

The engine is intentionally small. All behavior is plugin-delivered. The seams between engine and plugins are: the **manifest contract** (what a plugin's code declares), the **stage file** (what a stage is, ADR-078), the **lifecycle hooks** (what the engine calls), and the **event bus** (what plugins emit).

---

## 2. Plugin contract

Every plugin lives in `plugins/<kind>/<name>/` and contains at minimum:

```
plugins/agent/review-lens/
├── manifest.yaml
├── plugin.sh        # implements lifecycle hooks
├── lib/             # the plugin's own sourced libraries
├── lenses/          # each lens's job, one file per lens (#2548)
└── tests/           # the plugin's own tests
```

**Every plugin — except `kind: persona` — requires a wiki page at `docs/wiki/plugins/<id>.md`.** The `lint-doc-freshness` gate (`scripts/lib/lint-doc-freshness.sh`) checks the real repo at test time and fails if the page is absent or lacks a prose opening paragraph. A new plugin ships with its page. `kind: persona` plugins are data-only and share a single index at `docs/wiki/plugins/personas.md`; the gate enforces that the index exists and lists every persona id.

### Manifest schema (`manifest.yaml`) — the code (ADR-078 §2)

```yaml
id: review-lens                   # globally unique; lowercase-kebab
name: Review Lens (single, advisory)  # human-readable
kind: agent                       # agent | tool | orchestrator | claim-coordinator | daemon
version: 0.1.0

# Lifecycle entry points (function names in plugin.sh)
hooks:
  run: review_lens_run            # called by the engine for each dispatch — REQUIRED
                                  # cleanup: OPTIONAL, for a plugin that holds live resources

# Dependencies on core subsystems
requires:
  core:
    - redaction         # I emit model-bound text
    - event-bus         # I emit events
    - state             # I persist my last result
    - router            # I call route_to_model
  plugins: []           # other plugins I depend on (cross-plugin contracts)

# What the code provides
provides:
  output: 1             # my one output file's version (ADR-054 §5)
  events:               # my own events, composed into the engine's known set
    - review_lens.failed
```

A manifest of a plugin a stage runs holds no stage key; a backend (a cache, a
memory store, an orchestrator, a claim coordinator) keeps its own settings and
its `provides.role`.

### Stage file (`config/stages/<stage>.yaml`) — what a stage is (ADR-078 §1)

A template names stages. Each stage has a stage file that names the plugin it
runs; two stages may run one plugin (the eight lenses run `review-lens`), each
its own stage, with its own prefix, records and outputs.

```yaml
id: lens-security                 # the stage's name, as templates name it
runs: review-lens                 # the plugin whose code it runs
id_prefix: LY                     # the ids this stage writes start with it (ADR-001, #2482)

# The topics of earlier stages' output its prompt's Previous work holds (ADR-071).
takes:
  - topic: ask
    for: "what the change is meant to do"
  - topic: change
    for: "the change to review"

# Configuration surface
config:
  lens: security        # which lens this stage is: lenses/<lens>.md
  tier_default: T2      # T0–T4 routing tier; resolved by core router
  router:               # ADR-017 §11: its own budget defaults (a template still wins)
    timeout_s: 600      # 1..3600   (constant: 300)
    max_turns: 20       # 0..200    (constant: 25)

# Every model call it makes, by name, with its tools in zbuild's words (ADR-017
# §12): read-files, edit-files, run-commands, read-git, web-search, subagents,
# todo-list, mcp. The provider module turns them into its own; [] is no tools;
# a call not listed here is refused. The stage's own call is main.
calls:
  main: [read-files, read-git, web-search, subagents]

# The persona each call runs as (ADR-051).
personas:
  main: security

# I/O contract (ADR-055). A stage declares only what it writes; it declares no
# inputs — every stage gets every stage's latest output, by id, in its index.
outputs:
  - id: lens_security_output
    path: "${artifact_dir}/lens-security-output.json"
    type: stage-output.json@1   # its verdict, then its records (ADR-054 §5)
    format: json
    required: true
    primary: true
```

### Required interfaces per `kind`

| Kind | Required hook | Inputs | Output |
|---|---|---|---|
| `agent` | `run` | scope manifest, input artifact, tier | structured artifact (typed) |
| `tool` | `run` | typed args | exit code + structured stdout/stderr |
| `orchestrator` | `run` | upstream artifacts | downstream artifact(s) + verdict |
| `claim-coordinator` | `claim`, `release`, `heartbeat`, `list_claims` | issue id | acquired flag + lease id |
| `daemon` | `tick` | poll interval | events to bus |

### Lifecycle ordering (ADR-056 — two hooks only)

For each plugin discovered in a run, the engine calls:

1. `run` (or kind-specific entry: `claim`/`tick`) — possibly many times. On resume, `ZBUILD_RESUMING=1` is set; the `run` preamble reconstructs any needed state.
2. `cleanup` — dispatched by a `teardown` stage with a `scope` (ADR-054 §7); release locks, write tombstone event. Absent `cleanup` emits `plugin.cleanup.absent` and returns rc=0 — the absence is distinguishable on the event, since rc is binary (ADR-054 §4).

The engine is responsible for: discovery, manifest validation, lifecycle ordering, redaction enforcement, event emission. It does not call business logic directly.

### Error semantics

- Plugins return exit codes `0` or `1` only (ADR-054 §4). Everything a plugin used to
  express with a third code — timed out, interrupted, rate-limited, misconfigured, broken … (ADR-054 §6a) —
  is carried by `disposition` in the result file, and the engine's response table
  decides recoverability (ADR-054 §6).
- Nothing routes a failure to a plugin for classification, and there are no `recovery.*`
  events. `kind: recovery` was retired (#1900): a stage does not get to suggest what
  should happen to it — it declares `disposition` and the engine's response table above
  decides. The four action verbs that kind existed to return are all owned elsewhere now
  — retry, escalate and halt by `disposition` (ADR-054 §6), backtrack by nested loops (`route_back` was removed, #2271).
- The engine MUST emit a synthetic blocking finding if a plugin declares `provides.artifact_type` but no artifact exists at `outputs[].path` after `run` completes. (Fail-closed scanner from Keepers §C.4.)

### Discovery + lockfile

- `plugins/<kind>/<name>/manifest.yaml` is discovered via filesystem glob at engine startup.
- A discovered set is captured in `~/.zbuild/state/plugins.lock` (manifest hashes + paths) on first successful run.
- Subsequent runs validate against the lockfile; checksum mismatch → warn (config flag determines block-vs-warn).
- Plugins can be disabled per-run via `config/plugins.disabled` (line-delimited plugin IDs).

---

## 3. Data flow: a `zbuild pipeline start` traversal

```
zbuild pipeline start --issue 42
   │
   ▼
[CLI parses → pipeline-state.json created → atomic_write]
   │
   ▼
[plugin-registry.discover() → load all manifests, validate against lockfile]
   │
   ▼
[locks.admission_gate() → reap → count → memcheck → write → release-on-exit]
   │
   ▼
[github.claim(42) → claim-coordinator plugin returns {acquired:true, lease_id}]
   │
   ▼
[event-bus.emit("pipeline.start", {issue:42, ...})]
   │
   ▼
[pre-flight: contract-validator checks inter-stage data contract — see ADR-055]
   │
   ▼
[engine traverses stages from template; per stage — see ADR-013 for canonical stage list]
   │
   ├─▶ [redaction.apply(prompt_text, scope_manifest) → wrapped text]
   ├─▶ [router.route(tier, complexity) → model selection]
   ├─▶ [plugin.run(stage_id, state_file, resolved_inputs) → artifact + result — ADR-054 §2]
   ├─▶ [event-bus.emit("stage.complete", {stage, plugin, artifact_path})]
   ├─▶ [state.update(stage_status, CURRENT_ITERATION) → atomic_write + .bak]
   │
   ▼
[delivery_loop: each stage runs when something waits on it; a loop and the run end by the records — nothing open waits (ADR-077) — see simple.yaml]
   │
   ▼
[github.update_live_comment(pipeline-progress-marker, new_status)]
   │
   ▼
[emit "pipeline.end" → release claim]
```

Every box that emits LLM-bound text passes through `redaction.apply()`. There is no other path. If a plugin tries to call an LLM directly, the engine refuses to start it (lockfile check).

---

## 4. State model

### Persisted (survives crash, kill -9, host restart)

- `state/pipeline-state.json` — stage statuses, SELF_HEAL_COUNT, scope manifest hash, **CURRENT_ITERATION**, cost ledger pointer.
- `state/events.jsonl` — single-writer append-only log (truncated atomically during rotation).
- `state/artifacts/` — per-stage output artifacts (findings, plans, reviews).
- `state/scope-manifest.md` — fenced markdown contract (artifact-as-contract).
- `state/locks/` — admission gate locks, plugin runtime locks.
- `state/plugins.lock` — discovered plugin set + checksums.

### Reconstructed on resume

- `CURRENT_ITERATION`: read from `pipeline-state.json` if present; if absent (legacy resume), reconstructed from `events.jsonl` tail (last `iteration.start` event).
- Runtime caches (git diff, env-var snapshots, computed model recommendations).
- `loop-state.md` (debugging-only; gitignored; regenerated each iteration).

### Resume best-effort contract

Plugins declare in their manifest whether they require persisted state across resume:

```yaml
state:
  persisted: [findings, last_cycle_score]
  reconstructed: [git_diff, repo_hash]
```

Engine validates: every key in `persisted` must be written via `core/state/atomic_write`; every key in `reconstructed` MUST have a regeneration path — the `run` hook preamble reconstructs state on resume (checks `ZBUILD_RESUMING=1`).

### Redaction chokepoint

`core/redaction/apply_scope_redaction(text, scope_manifest, allowlist, cycle_id)` is the single function any plugin uses to emit LLM-bound text. It:
1. Refuses to emit if `scope_manifest` is unset (synthetic blocking finding).
2. Strips paths outside scope (allowlist + path-token regex).
3. Adds `<out-of-scope-context>` markers around stripped sections.
4. Records redaction stats to the event bus.
5. Idempotent — running twice produces identical output.

No other entry point may emit LLM-bound text. This is enforced by code review + a test that greps for raw model invocations outside `core/redaction/`.

---

## 5. GitHub label contract (external API)

The upstream innovation we preserve verbatim: **GitHub labels are the entire control plane.** No SDK, no API tokens, no dashboard required. Operators can pause / retry / redirect from the web UI.

- `zbuild` — input: "process this issue."
- `pipeline/in-progress` — claim-coordinator owns this issue.
- `pipeline/complete` — pipeline succeeded.
- `pipeline/failed` — pipeline gave up (after retries).
- `zbuild:claimed` — a run, on any machine, is working on this issue; who it is is in that run's run-status comment (ADR-005 §2).
- `priority:high` / `priority:low` — affects triage scoring.
- Other labels emit events but don't change control flow.

Polling is canonical; webhooks (when configured) only emit observability events.

---

## 6. Event bus schema

Events are appended, under `flock`, to one JSONL file (`events.jsonl`), which is also what every reader reads; the SQLite mirror was removed (ADR-065 §5). Schema:

```json
{
  "ts": "2026-05-24T12:34:56.789Z",
  "run_id": "uuid",
  "issue": 42,
  "type": "stage.complete",
  "plugin": "review-lens",
  "kind": "agent",
  "data": { /* type-specific */ },
  "schema_version": 1
}
```

Required event types (lifted from legacy; carry forward):

- `pipeline.{start,end,abort}`
- `stage.{start,complete,fail,skip}`
- `plugin.{run,cleanup,error}` (ADR-056 removed `init` and `finalize`)
- `redaction.{applied,refused}`
- `model.{route,outcome}`
- `claim.{acquire,renew,release,expire}`
- `cycle.{start,complete}` (a loop ends by its records; plateau and divergence are gone, ADR-077)

Schema-as-warn: unknown event types are logged with a warning but never block the pipeline.

Terminal escape sequences never reach the log: `eb_emit_event` (`core/event-bus/event-bus.sh`) strips CSI sequences and then bare `ESC <char>` sequences (`_eb_strip_ansi`, run under `LC_ALL=C` so non-UTF-8 bytes do not abort BSD `sed`) from every payload value and from the `run_id`, `plugin` and `kind` envelope fields. Payload keys, `type` and `ts` are not stripped — they are structural or engine-generated — and `issue` is cast to a non-negative integer instead.

---

## 6.5. Two Memory Models (distinct, independent)

zBuild has two distinct kinds of "memory." They share no storage and have independent failure modes; conflating them was a source of confusion in the early design rounds.

| | **Pipeline-resume memory** | **Learning memory** |
|---|---|---|
| **Purpose** | Continue an interrupted pipeline at the failure point | Remember patterns / decisions / embeddings across pipelines |
| **Lifetime** | Per pipeline run (created on `pipeline.start`, cleared on `pipeline.end:success`) | Spans pipelines and runs; accumulates over months |
| **Data shape** | Stage statuses, CURRENT_ITERATION, claim lease, scope manifest hash, plugin state blobs | Vector embeddings, success patterns, skill-success scores, error signatures |
| **Where it lives** | `~/.zbuild/state/pipeline-state.json` + `state/events.jsonl` + `state/artifacts/` | `~/.zbuild/state/memory.db` (default) or ruflo HNSW namespaces (optional) |
| **Storage backend** | Always-on; baked into `core/state/` | Pluggable via [ADR-011](adr/ADR-011-pluggable-backends.md): sqlite default, ruflo optional |
| **Cross-CI transport** | Via cache backend ([ADR-010](adr/ADR-010-ci-cli-parity.md)): local, gh-actions-cache, s3 | May share the same cache OR use its own remote (ruflo MCP); independent choice |
| **Failure mode** | If lost → pipeline restarts from scratch (warns, continues) | If lost / unavailable → pipeline still works; loses optimization edge |
| **Defining ADR** | [ADR-006](adr/ADR-006-resume-contract.md) | [ADR-011](adr/ADR-011-pluggable-backends.md) |
| **In CI** | Bootstrap restores it; teardown snapshots it. **Auto-resume** detects in-progress state and continues. | Bootstrap restores it the same way; backends drive whether it persists across runners. |

### Why this split matters

- **Resume memory must always work.** Even with no learning memory backend installed, a pipeline that crashes at stage 4 of 7 must come back at stage 4 — not start over. This is non-negotiable; baked into core.
- **Learning memory is optional polish.** It makes future runs faster and smarter, but its absence doesn't break correctness. Users can opt in to advanced backends (ruflo HNSW) at their own pace.
- **CI/CLI parity holds for both.** Same `zbuild bootstrap` restores both; same `zbuild teardown` snapshots both. The pluggability is at the backend layer, not the lifecycle layer.

---

## 7. Glossary

- **Keeper** — a behavior we preserve from legacy (catalog in [KEEPERS.md](KEEPERS.md)). Each keeper has a citation and a 5-test trial.
- **Plugin kind** — the type discriminator on a manifest: `agent | tool | orchestrator | claim-coordinator | daemon`. Determines required lifecycle hooks.
- **Chokepoint** — a single function/seam through which all data of a certain kind must pass (e.g., redaction). Enforced by code review + test, not by language-level access control.
- **Tier (T0–T4)** — model routing ordinal. T0 = no LLM (Agent Booster / WASM); T1 = micro / haiku; T2 = sonnet; T3 = opus; T4 = experimental. Models are data in `config/models.json`; tier numbers are stable, model names are not referenced in code.
- **Scope manifest** — fenced markdown block in `design.md` (or runtime equivalent) listing allowed paths *(Retired: ADR-030 §8, ADR-069 §11 — design writes no scope block; what build may change is the design steps' areas, ADR-075 §2.)* Artifact-as-contract: humans edit visually, the engine reads it line by line. Design and build each carry a copy of `_extract_scope_from_design` (`plugins/agent/design/plugin.sh`, `plugins/agent/build/lib/scope.sh`) that accepts trailing whitespace on the opening and closing fence lines and drops whitespace-only lines inside the block, because build's guard for the block's presence matches only the start of the fence line, so an exact match there would silently fall back to `plan.json` on a padded fence.
- **Atomic write** — `tmp file + mv + fsync + .bak rotation`. Every state write goes through this.
- **State read** — every read of a state file validates it first (`validate_json`, `scripts/lib/helpers.sh`); a corrupt file is restored from its `.bak` atomically. When both are corrupt, `get_state_field` (`core/state/resume.sh`) returns the caller's default, while `read_state` and `locked_state_update` (`core/state/atomic.sh`) fail closed with rc 2; `locked_state_update` also emits `state.corruption.unrecoverable`.
- **Legacy citation** — a `legacy-DoNotUse/path/file:line` reference in a KEEPERS section or issue body. Resolves until that file is `git rm`'d when its keeper's replacement lands.
- **5-test trial** — the keeper acceptance gate: (1) behavior preserved, (2) regression test exists, (3) citation discoverable, (4) mapping matches, (5) removal reproduces symptom.
- **Admission gate** — sequence of checks before a pipeline starts: reap stale locks → count actives → memory floor → write lock → (eventually) release. Sequentially dependent, not parallel.
- **Pipeline-resume memory** — operational state that lets an interrupted pipeline continue from the failure point. Defined by ADR-006; transported across CI runs by ADR-010 cache. Always-on, baked into core/state/. Distinct from learning memory.
- **Learning memory** — patterns, embeddings, decisions, and success scores that accumulate across pipelines and runs. Defined by ADR-011; pluggable backends (sqlite default, ruflo HNSW optional). Distinct from pipeline-resume memory.

---

## 8. What lives where (file-system tour)

| Path | Purpose |
|---|---|
| `core/state/` | atomic writes, flock, resume contract |
| `core/redaction/` | the single chokepoint for LLM-bound text |
| `core/plugin-registry/` | manifest schema, discovery, lifecycle, lockfile |
| `core/event-bus/` | JSONL emit + schema validation |
| `core/locks/` | admission gate, in-process, per-host |
| `core/github/` | label contract, live-updating comment, claim coordination glue |
| `plugins/<kind>/<name>/` | one plugin per directory, manifest-driven |
| `config/models.json` | T0–T4 ordinal + model details (data, not code) |
| `config/event-schema.json` | ENGINE-emitted event types; a plugin's own events live in its manifest's `provides.events` and are composed in at load (ADR-001 §Declared events, #1717) |
| `scripts/` | CLI entry (`zbuild`, `zb`) + shared lib |
| `scripts/lib/` | `helpers.sh`, `compat.sh`, `test-helpers.sh` |
| `tests/` | migrated + new tests; `tests/golden/` for snapshot diffs |
| `docs/adr/` | architecture decision records |
| `legacy-DoNotUse/` | frozen upstream import, kept only so KEEPERS citations resolve; shrinks to zero as keepers land (ADR-002) |
| `.github/workflows/` | CI/CD |
| `.claude/` | hook settings, conventions for AI agents |

---

## 9. Out of scope for this document

- Specific plugin implementations — see `plugins/<name>/README.md`.
- Phase-by-phase migration plan — see [KEEPERS.md §O Phase 0 Sequence](KEEPERS.md#phase-0--final-sequence).
- Individual ADRs — see `docs/adr/`.
