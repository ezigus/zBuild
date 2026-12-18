# CLI Reference

The `zbuild` command-line tool is the main way you interact with zBuild. You use it to start pipelines, resume interrupted runs, check status, and maintain your installation.

**Basic pattern:** `zbuild <command> [args…]`

Run `zbuild --help` at any time for a built-in summary.

---

## Start here — the everyday commands

If you're new to zBuild, these five commands cover most of what you'll do day-to-day:

1. **Start a pipeline on a GitHub issue:**
   ```
   zbuild pipeline start --issue 42
   ```

2. **Start a pipeline with a plain-text goal:**
   ```
   zbuild pipeline start --goal "Add pagination to the search results page"
   ```

3. **Resume a pipeline that was interrupted:**
   ```
   zbuild --resume-latest
   ```

4. **Check the status of the current pipeline:**
   ```
   zbuild status
   ```

5. **Validate your installation (run this if something seems broken):**
   ```
   zbuild doctor
   ```

---

## Session shortcuts

These flags can be used directly without a subcommand:

| Flag | What it does |
|---|---|
| `zbuild --resume <run_id>` | Resume a specific interrupted run (shorthand for `pipeline resume --run-id <id>`) |
| `zbuild --resume-latest` | Resume the most recent interrupted run |
| `zbuild --attach <run_id>` | Follow live output (`events.jsonl`) for a running pipeline, filtered to that run |

---

## Commands

### `pipeline start`

Start a new pipeline run. You must provide either `--issue` or `--goal`.

```
zbuild pipeline start --issue <N> | --goal "<text>"
                      [--dry-run]
                      [--platform-override <p>]
                      [--scope <path>]...        (repeatable; validated: no absolute, no ..)
                      [--no-resume]
                      [--dev-engine]
                      [--mcp-server <url>]...     (repeatable)
                      [--mcp-transport stdio|sse]
                      [--mcp-timeout <seconds>]
```

- `--issue <N>` — run the pipeline against GitHub issue number N.
- `--goal "<text>"` — run the pipeline against a free-text goal (use this if you don't have a GitHub issue).
- `--dry-run` — plan and evaluate without making any changes to files or branches.
- `--no-resume` — start a new run instead of carrying on the last one. A new run still keeps the issue's earlier work: its records, open findings and answers.
- `--dev-engine` — allow running the engine from inside the repository it works on. For local debugging only: an edit to the engine mid-run changes the run's later stages.
- `--scope <path>` — name a path the run is about (see [[mechanics/scope-governance]]); it does not stop writes elsewhere. Repeatable.
- `--mcp-server`, `--mcp-transport`, `--mcp-timeout` — configure MCP (Model Context Protocol) connections. These export `ZBUILD_MCP_SERVERS`, `ZBUILD_MCP_TRANSPORT`, and `ZBUILD_MCP_TIMEOUT` respectively.

### `pipeline resume`

Resume the most recent interrupted or in-progress run, or a specific run by id.

```
zbuild pipeline resume [--run-id <id>] [--from-stage <stage>] [--force]
```

- `--run-id <id>` — target a specific run (omit to resume the most recent).
- `--from-stage <stage>` — restart from a specific stage instead of where the run left off.
- `--force` — override an abort status and resume anyway.

A run that was cut off (interrupted, or in progress and less than a day old) resumes by itself on the next `pipeline start`. Stages it finished are not run again; a loop carries on at the round it reached. `--from-stage` starts at that stage instead: every stage before it must have its output, and every loop it enters starts at round 1.

### `pipeline status`

Show the resume recommendation for the current (or specified) state file.

```
zbuild pipeline status [--run-id <id>]
```

### `cleanup`

Prune stale artifacts left behind by previous runs. Every category is reported whether or not it has anything in it, so you can see what is accumulating without deleting a thing.

**Default behavior: dry-run, all categories except `--worktrees`.** Nothing is deleted unless you pass `--apply` or `--force`.

```
zbuild cleanup [--branches] [--state-dirs] [--stashes] [--tmpdirs]
               [--scratch] [--state-branches] [--orch-pools] [--cache]
               [--pgroups] [--remote] [--worktrees]
               [--dry-run|--apply|--force]
               [--age-days N]   (default 7 — see "two clocks" below)
               [--age-hours N]  (stashes, tmpdirs, orch pools; default 1)
               [--restore-stash <N> --apply]
               [--quiet]
```

| Category | What it reclaims |
|---|---|
| `--branches` | `zbuild/issue-*` work branches |
| `--state-branches` | `zbuild/state/issue-*` prior-work snapshots |
| `--state-dirs` | whole job folders — each run's folder and everything in them (artifacts, events, stage I/O, scratch), plus legacy flat state files |
| `--scratch` | per-stage scratch — usually the largest consumer on disk |
| `--stashes` | `zb-applycheck-*` git stashes |
| `--tmpdirs` | leaked zbuild temp directories |
| `--orch-pools` | orchestrator slot pools from runs that did not exit cleanly |
| `--cache` | the content cache at `~/.zbuild/cache/` |
| `--pgroups` | process groups left behind by runs that did not exit cleanly |
| `--worktrees` | dead-run worktrees + stale git worktree registrations (opt-in) |

`--remote` makes `--state-branches` act on origin instead of the local clone — the scope that matters in CI, where every runner starts fresh.

**The memory store is never reclaimed.** It is deliberately agnostic to the issues it supports, so no category targets it.

#### Two clocks

There is one retention number, but it is measured from different starting points depending on what the thing is:

- **Things keyed to an issue** — `--branches`, `--state-branches` — age from the moment the **issue closes**. While an issue is open, its work branch holds unmerged code and its state branch holds the prior work the next run reuses, so ageing them from last touch would delete live work mid-flight.
- **Everything else** ages from its own **last touch**. Scratch, temp dirs, pools and cache entries are garbage or regenerable.

If the issue's state cannot be established — no `gh`, an API error, an unreadable answer — the target is **kept, never pruned**. An issue that no longer exists falls back to plain age.

`--worktrees` stays opt-in because reclaiming a worktree discards a whole checkout. It honours `--age-days`, so `--age-days 0` reclaims a run that died today. It never touches a tree with uncommitted work, and the branch itself always survives — a branch ref lives in the repository, not in the worktree holding it.

### `clean`

Frees what a finished run still holds, by running the teardown plugin for it.

```
zbuild clean --run-id <id> [--dry-run] [--purge]
```

- `--dry-run` — say what would be freed; change nothing.
- `--purge` — also delete the run's `scratch/` working folder (never its outputs). Only a person can ask for this; no run ever does it.

### `release`

Cuts a release: works out the version, writes the release notes and `CHANGELOG.md`, stamps `VERSION`, tags and publishes. See [[Release-Model]].

```
zbuild release [--dry-run] [--major|--minor|--patch] [--force] [--ship] [--yes] [--milestone <name>]
```

### Other commands

| Command | Purpose |
|---|---|
| `zbuild status` | A placeholder that prints a stub JSON status; use `zbuild pipeline status` |
| `zbuild status-comment --run <run_id>` | Re-attach the live status comment to a run (`--once` to update it once) |
| `zbuild doctor` | Check the install and the software zBuild needs |
| `zbuild plugin list` | List all discovered plugins |
| `zbuild vision init` | Write or update `.zbuild/vision.md` (`--blank`, `--condense`, `--output <path>`) |
| `zbuild docs generate <plugin:id\|mechanic:name\|--all>` | Regenerate the wiki's plugin and mechanic pages |
| `zbuild docs publish` | Regenerate the pages and push the wiki |
| `zbuild upgrade --from <dir>` | Re-run `install.sh` from a source clone (pulls the clone's checked-out branch first) |
| `zbuild upgrade --tag <vX>` | Install a release tarball, checking its checksum first (and its signature when the signing backend provides one) |
| `zbuild --version`, `version` | Print version — semver from `config/VERSION`; sha/branch from install metadata when set |
| `zbuild --help`, `help`, `-h` | Show help |

---

## Exit codes

`0` means success. Any non-zero value means the run did not succeed; the status comment and the run's `events.jsonl` say why. Every stage exits 0 or 1, and says how it ended in its output file. See [[Troubleshooting]].
