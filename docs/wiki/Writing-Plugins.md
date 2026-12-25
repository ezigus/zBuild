# Writing Plugins

In zBuild, a **plugin** is the code a stage runs. A **stage** is one job in a run — "write the tests", "run the tests" — and its stage file names the plugin it runs. To add a job to the pipeline you write a plugin and a stage file for it; to change how a job is done you change its plugin.

A plugin is a directory, `plugins/<kind>/<name>/`, holding a `manifest.yaml` that says what the code needs and a `plugin.sh` that is the code.

## Before you write one

```bash
zbuild plugin list
```

You may find a plugin that already does what you need, or one close enough to copy. Every plugin has a page under [[Plugins]].

## Kinds of plugin

| Kind | What it is |
|---|---|
| `agent` | Code that makes model calls, through the engine's router. |
| `tool` | Code that runs no model: git, GitHub, the test suite. |
| `persona` | The point of view a model call takes; a stage file names one per call. |
| `claim-coordinator` | Decides which machine works on an issue; when the coordinator fails or none is installed, the run goes ahead without a claim (hooks `claim`, `release`, `heartbeat`, `takeover`, `list_claims`). |
| `orchestrator` | Runs other work and hands on its artifacts (hook `run`); none ships today. |
| `daemon` | Polls on an interval and sends events to the bus (hook `tick`); none ships today. |

## A minimal plugin

The code manifest says only what the code needs:

```yaml
# plugins/tool/my-linter/manifest.yaml
id: my-linter
name: My Linter
kind: tool
version: 0.1.0
hooks:
  run: run_my_linter          # the function in plugin.sh
requires:
  core: [event-bus, state]
provides:
  output: 1                   # it writes the one output file
```

What the job is goes in a stage file, which a template names:

```yaml
# config/stages/lint.yaml
id: lint
runs: my-linter
id_prefix: LN                 # two letters, unique in the run
description: "Runs the project linter."
outputs:
  - id: lint_output
    path: "${artifact_dir}/lint-output.json"
    type: stage-output.json@1
    format: json
    required: true
    primary: true
```

`run_my_linter` does its job and writes `lint-output.json` on every exit path — its `outcome`, a `reason` a person can read, and its `data` — then exits 0 or 1.

## Rules every plugin follows

1. **Never call a model directly.** Every model call goes through the router, and all text sent to a model through the [[mechanics/redaction-chokepoint]].
2. **Never name another stage.** A stage is given every earlier stage's latest output and finds what it needs by what an output contains, not by whose it is.
3. **Register new events.** A plugin lists its own events under `provides.events`. See [[mechanics/event-bus]].
4. **Write one output file on every exit path**, and only where the stage may write ([[mechanics/write-boundary]]).

---

## Advanced — the contract in full (newcomers can skip)

### Stage file and code manifest

The stage file, `config/stages/<stage>.yaml`, holds what the stage is: `id`, `id_prefix`, `runs:`, `takes:` (the topics of earlier stages' output its prompt's Previous work holds, ADR-067 §1), its model `calls` with their tools, tier, `personas` and limits, its `outputs`, its `records:` — the kinds it `creates` and `sees`, the types it declares, `stops_run` — and its `config`. The plugin's manifest holds only its code: `id`, `kind`, `hooks`, `requires`, `provides`, `capabilities`. A manifest that holds stage information is refused. Several stages may run one plugin: the eight review lenses are eight stage files running `review-lens` (ADR-054).

### Records

A stage writes what it found as records, through the record library: new records of the kinds it creates, changes to its own, its status on each record it sees that changed — it holds, or a finding — and its answers to findings meant for it. Each kind is defined by a rules file beside the stage file of the stage that makes it, which names it; `finding` is the engine's, in `config/records/` (ADR-077); findings in ADR-068.

### The prompt contract (ADR-067 §2)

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

### No declared inputs

A stage declares only what it writes. It declares no `inputs:`: the index in `$ZBUILD_STAGE_INPUTS` lists every stage's latest output, and a file the index does not list does not exist for the stage (ADR-067).

### Discovery

Manifests are found at startup under `plugins/`. `zbuild plugin list` shows each one that passed validation; a manifest that fails it is left out of the list, so check a new plugin appears there.

### Worked examples

- **[[plugins/review-lens]]** — an `agent` plugin run by eight stages.
- **[[plugins/claim-coordinator-github-labels]]** — a `claim-coordinator` with all five hooks.

The full contract is ADR-054; redaction is ADR-004.
