# Writing Plugins

In zBuild, a **plugin** is the unit of behavior — every stage in a pipeline (planning, building, reviewing, and so on) is delivered by a plugin. If you want to add a new stage, change how an existing one works, or integrate an external tool, you write a plugin.

A plugin is a directory under `plugins/<kind>/<name>/` containing two files: a `manifest.yaml` that describes what the plugin does, and a `plugin.sh` that implements it.

## Before you write one

Check what already exists:

```bash
zbuild plugin list
```

You may find a plugin that already does what you need, or one close enough to copy as a starting point. The full per-plugin reference is under [[Plugins]].

## The five kinds of plugin

Choose the kind that matches what your plugin does:

| Kind | What it does |
|---|---|
| `agent` | LLM-driven work (writing code, drafting a plan). |
| `tool` | Non-LLM integration — git, GitHub, gates, caches. |
| `orchestrator` | Runs other plugins and aggregates their results. |
| `claim-coordinator` | Coordinates work across machines (lock / release / list). |
| `daemon` | Long-running background process. |

All kinds may also implement optional `init`, `finalize`, and `cleanup` hooks.

## A minimal manifest

```yaml
id: my-linter          # globally unique kebab-case id
name: My Linter
kind: tool
version: 0.1.0
description: |
  Runs the project linter and emits a pass/fail verdict.
hooks:
  run: run_my_linter   # name of the bash function in plugin.sh
requires:
  core: [event-bus, state]
provides:
  role: lint           # templates bind to role names, not ids
outputs:
  - id: lint-report
    path: ${artifact_dir}/lint-report.json
    type: json
    required: true
    primary: true
```

Save this as `plugins/tool/my-linter/manifest.yaml`. Then implement `run_my_linter` in `plugins/tool/my-linter/plugin.sh`.

## Two worked examples

- **[[plugins/review-lens]]** — an `agent` kind plugin: its manifest and `run` hook; its `plugin.sh` reads the model's reply with the shared envelope parser (ADR-028).
- **[[plugins/claim-coordinator-github-labels]]** — a `claim-coordinator` kind plugin: shows all four required hooks (`claim`, `release`, `heartbeat`, `list_claims`).

## Three rules every plugin must follow

1. **Agent plugins never call a model directly.** All text sent to a model must go through the [[mechanics/redaction-chokepoint]]. A plugin that bypasses this is a bug.
2. **New event names must be registered.** If your plugin emits a new event, add it to `config/event-schema.json` first. See [[mechanics/event-bus]].
3. **The `id` must be globally unique.** Templates bind to the plugin's `role`, not its `id`, but duplicate ids will cause a startup error.

---

## Advanced — full manifest schema and contract (newcomers can skip)

This section documents every manifest field and the complete plugin contract. You need it only when building a plugin for production use or reviewing ADR compliance.

### Complete manifest shape

```yaml
id: <kebab-case-unique>
name: <human-readable>
kind: agent | tool | orchestrator | claim-coordinator | daemon
version: <semver>
description: | <one paragraph>
hooks:      { init: <fn>, run: <fn>, finalize: <fn>, cleanup: <fn> }
requires:   { core: [redaction, event-bus, state, ...], plugins: [...] }
provides:   { role: <role-id>, artifact_type: <type>, schema_version: <int>, alias: <opt> }
config:     { <key>: <default> }
outputs:    [ { id, path: ${artifact_dir}/<file>, type, required, primary } ]
state:      { persisted: [...], reconstructed: [...] }
```

### The prompt contract (ADR-067 §8)

Every stage receives three blocks from the engine at dispatch, in `$ZBUILD_STAGE_BLOCKS`: **From the
repo** (the target repository's `.zbuild/vision.md`, its `.zbuild/rules.md` or zBuild's default
rules, and its `.zbuild/prompts/<stage>-overrides.md` if present), **Previous work** (the latest output of
every stage that has run, yours included, with what moved since) and **Rules for this stage** (your notes
file, your per-call budget, and how every stage works). The engine needs nothing from your
manifest to give them. A stage that calls a model writes only its own three parts —
`## What you own`, `## What you judge against`, `## What you must not do` — and passes that text to
`stage_prompt_compose_parts` (`scripts/lib/stage-prompt.sh`), which puts the prompt in the one order. The
router refuses a stage prompt that is not in that order. The index in `$ZBUILD_STAGE_INPUTS` lists every
stage's latest output by id; a stage checks for itself that what it needs is there.

### Stage files

Templates name stages. Each stage has a stage file, `config/stages/<stage>.yaml`, whose `runs:` names the plugin that is its code, and which holds what the stage is: its `id_prefix`, `takes`, `records`, `calls`, `personas`, `outputs` and `config`. The plugin's manifest holds only its code (`id`, `kind`, `hooks`, `requires`, `provides`, `capabilities`). Two stages may run one plugin: the eight review lenses are eight stage files running `review-lens` (ADR-078).

### No declared inputs

A stage declares only what it writes (`outputs:`). It declares no `inputs:` — every stage gets every
stage's latest output by id, and a manifest that still carries an `inputs:` block is refused at
preflight and by the contract lint (`INPUTS_RETIRED`, ADR-055).

### Discovery

Manifests are globbed at startup from `plugins/`. `zbuild plugin list` shows everything registered and whether it passed manifest validation.

### Authoritative contract

The full plugin contract is ADR-001. The redaction requirement is ADR-004.
