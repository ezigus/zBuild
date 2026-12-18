# Getting Started

zBuild takes a GitHub issue and builds the change it asks for, through the same series of steps every time: list the requirements, design the change, write the tests, write the code, run the tests, review it, then merge it or open a pull request. This page walks you through your first runs.

Before you begin, complete [[Installation]], and work inside a git repository whose issues live on GitHub.

## Step 1: Try a dry run

A *dry run* goes through the pipeline without changing files or branches — a safe way to see what zBuild would do.

```bash
zbuild pipeline start --goal "Add an e2e test for the checkout flow" --dry-run
```

zBuild loads a *template* (the file that lists the steps; the default is `simple`) and walks through each *stage* (one step). To watch, run `zbuild --attach <run_id>` in a second terminal.

## Step 2: Run an issue

```bash
zbuild pipeline start --issue 42
```

zBuild posts a status comment on the issue and keeps it up to date: which stage is running, what each one found, and what is still open. When it ends, the change is merged or its pull request is open — or the comment says what is left.

Useful flags:

- `--scope src/payment --scope tests/` — limit which files the run may change (repeatable).
- `--no-resume` — start a new run instead of carrying on the last one.

## Step 3: Answer a question

When the issue is unclear, zBuild stops and its status comment says what it needs to know. Answer by **editing the issue's text** — zBuild reads the issue's title and body, never comments — then run it again:

```bash
zbuild pipeline start --issue 42
```

The new run keeps the earlier run's work and judges again only what your edit changed.

## Step 4: Resume a run that was cut off

```bash
zbuild pipeline status            # what would resume, and from which stage
zbuild --resume-latest            # resume the newest run
zbuild --resume <run_id>          # resume a given run
```

---

Where to go next:

- **[[Configuration]]** — models, templates, per-repository settings.
- **[[Pipeline-and-Stages]]** — what each stage does.
- **[[CLI-Reference]]** — every command and flag.

## Advanced: what happens inside a stage

*Newcomers can skip this section.*

Each stage gets every earlier stage's latest output and writes one output file of its own, with its records. Every text it sends to a model passes through the [[mechanics/redaction-chokepoint]] first. Every action is an event in `~/.zbuild/state/runs/<run_id>/events.jsonl`.
