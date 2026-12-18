# Getting Started

zBuild takes a GitHub issue and builds the change it asks for, through the same series of steps every time: list the requirements, design the change, write the tests, write the code, run the tests, review it, then merge it or open a pull request. This page walks you through your first runs.

Before you begin, complete [[Installation]], and work inside a git repository whose issues live on GitHub.

## Step 1: Write the vision

zBuild reads `.zbuild/vision.md` — what the project is for — before it starts any run, a dry run included. Create it once:

```bash
zbuild vision init
```

## Step 2: Try a dry run

A *dry run* goes through the pipeline without changing files or branches — a safe way to see what zBuild would do.

```bash
zbuild pipeline start --goal "Add an e2e test for the checkout flow" --dry-run
```

zBuild loads a *template* (the file that lists the steps; the default is `simple`) and prints each *stage* (one step) and the plugin that runs it. Nothing runs and no run is made.

## Step 3: Run an issue

```bash
zbuild pipeline start --issue 42
```

zBuild posts a status comment on the issue and keeps it up to date: which stage is running, what each one found, and what is still open. When it ends, the change is merged or its pull request is open — or the comment says what is left. To watch it live, run `zbuild --attach <run_id>` in a second terminal.

Useful flags:

- `--scope src/payment --scope tests/` — name the paths the run is about (repeatable). It does not stop the run writing elsewhere.
- `--no-resume` — start a new run instead of carrying on the last one.

## Step 4: Answer a question

When the issue is unclear, zBuild stops and its status comment says what it needs to know. Answer by **editing the issue's text** — zBuild reads the issue's title and body, never comments — then run it again:

```bash
zbuild pipeline start --issue 42
```

The new run keeps the earlier run's work and judges again only what your edit changed.

## Step 5: Resume a run that was cut off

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

Each stage gets every earlier stage's latest output and writes one output file of its own, with its records. Every prompt it sends to a model passes through the [[mechanics/redaction-chokepoint]] first. Every action is an event in the run folder's `events.jsonl` (see [[Troubleshooting]]).
