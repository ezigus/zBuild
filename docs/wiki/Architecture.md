# Architecture

zBuild takes a GitHub issue and builds the change it asks for. It has four layers: a **template** says which jobs a run has and in what order; each job is a **stage**; each stage runs the code of a **plugin**; and the **engine** runs the template, following the same rules for every stage. This page shows how those pieces fit together.

The full reference is [`docs/ARCHITECTURE.md`](https://github.com/ezigus/zBuild/blob/main/docs/ARCHITECTURE.md) and the decisions in [`docs/adr/`](https://github.com/ezigus/zBuild/tree/main/docs/adr). This page is an orientation.

## The four layers

| Layer | What it holds | Where |
|---|---|---|
| Template | Which stages a run has, in what order, in which loops, and each stage's limits. | `config/templates/` |
| Stage | One job: what it sees, what it creates, which plugin it runs. | `config/stages/<stage>.yaml` |
| Plugin | The code a stage runs. | `plugins/` |
| Engine | The rules every layer follows. | `core/`, `scripts/` |

The engine knows no stage by name. It runs what the template says, reads each stage's file to know what to expect from it, and decides what happens next from what the stages wrote down.

## Records: how stages talk

Every statement a stage makes is a **record**, of one of six kinds: `issue-text`, `requirement`, `design-part`, `test`, `change` and `finding`. Only the stage that made a record changes it. Other stages that see its kind state their status on it: it **holds**, or they raise a **finding** — a problem, meant for the stage that can fix it.

A record is **done** when every stage that sees its kind has stated its status since its latest change, and no finding about it is open. A loop goes round while something open waits on one of its stages. The run succeeds when every record is done.

## How a run flows

```
zbuild pipeline start --issue 42
  → read the template, and the stage file of every stage in it
  → bring back this issue's earlier work
  → for each stage:
      give it every earlier stage's latest output, and the records it sees
      → run it, under its time limit
      → check its one output file, its records, and where it wrote
  → decide from the records: next stage, another round, or the end
  → at the end, on every exit: release, persist
```

## Where things live

| Directory | What's in it |
|---|---|
| `core/` | The engine: runner, loops, records, router, redaction, events, state. |
| `plugins/` | One directory per plugin. |
| `config/` | Templates, stage files, record kinds (`records/`), `models.json`, `event-schema.json`. |
| `scripts/` | The `zbuild` command and shared libraries. |
| `docs/` | ARCHITECTURE, KEEPERS, ADRs, this wiki. |
| `legacy-DoNotUse/` | A frozen reference copy of the project zBuild came from. Not zBuild code. |

---

## Advanced — engine services and decisions (newcomers can skip)

### Engine services

- **Router** ([[mechanics/router-models-as-data]]) — every model call goes through it. It picks a model by tier (T0–T4) from `config/models.json`; code never names a model (ADR-003).
- **Redaction** ([[mechanics/redaction-chokepoint]]) — every prompt sent to a model passes through one redaction step first (ADR-004). What a tool returns to the model during a call is not redacted; private paths are kept from the model by its read and edit permissions.
- **Events** ([[mechanics/event-bus]]) — every action is an event in the run's `events.jsonl`.
- **State and resume** ([[mechanics/state-and-resume]]) — state is written atomically; a run that was cut off carries on where it stopped, and an issue's work is saved to its state branch, `zbuild/state/issue-<n>` (ADR-021, ADR-059).
- **Write boundary** ([[mechanics/write-boundary]]) — after each stage that exits cleanly, the engine checks it wrote only where it may (ADR-058). A stage that exits 1 is not checked.

### What a stage is given

The engine gives every stage every earlier stage's latest output, its own included, through an index in `$ZBUILD_STAGE_INPUTS`. A stage finds what it needs by what an output contains, never by another stage's name. A stage that calls a model writes three parts of its prompt; the engine adds three of its own (ADR-067).

### What a stage gives back

Every stage writes one output file, `<stage>-output.json`, on every exit path: its outcome, a reason a person can read, its data, then its records. It exits 0 or 1. Its outcome is shown to people; the engine decides what runs next from the records (ADR-054, ADR-021).

### Decisions

| ADR | Topic |
|---|---|
| ADR-021 | Runs: loops, maps, retries, resume |
| ADR-027 | Templates |
| ADR-054 | Stages and plugins |
| ADR-067 | What a stage is shown |
| ADR-068 | Findings |
| ADR-069 | What each stage does |
| ADR-077 | Records |
| ADR-003, ADR-004 | Model calls; redaction |
| ADR-011, ADR-005 | Backends and platforms; claims |
| ADR-023, ADR-048 | Install and CI; releases |
| ADR-058, ADR-059 | Write boundary; issue and run state |
| ADR-064, ADR-065 | Showing people; limits and cost |
