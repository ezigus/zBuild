# teardown

Teardown is for anyone running zBuild pipelines: when a run ends, it stops leftover stage processes and lets each stage clean up after itself. This keeps a finished or failed run from holding on to live resources, while its saved evidence stays unless you ask to purge it.

## How to use

You don't need to start teardown yourself after a run, because the engine dispatches it at every pipeline exit path with the `release` scope. To preview a cleanup or to delete a run's files, use `zbuild clean` with these flags:

```bash
# Report what would be cleaned, without running any cleanup
zbuild clean --dry-run

# Delete the run's scratch files and saved outputs
zbuild clean --purge
```

The plugin reads its settings from the environment:

```bash
# Default: stop leftover stage processes, run cleanup hooks, keep the run's files
ZBUILD_TEARDOWN_SCOPE=release

# Also delete the run's scratch/ and artifacts/ directories
ZBUILD_TEARDOWN_SCOPE=purge

# Dry run
ZBUILD_CLEAN_DRY_RUN=1
```

An unrecognised scope falls back to `release`, which keeps the run's files.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| tier_default | none (T0, no model calls) |
| entry point | `teardown_run <stage_id> <state_file>` |
| scope | `ZBUILD_TEARDOWN_SCOPE`: `release` (default) or `purge` |
| output | `release-output.json` in the artifacts directory, with one entry per stage: `ok`, `failed` or `no_op` |
| exit code | always 0 |

What it does:

1. Lists the stages that ran: those marked `complete` or `failed` in `pipeline-state.json`, plus every stage with a `.started` or `.pgid` marker under `runtime/stages/`.
2. On `purge`, deletes `scratch/` and `artifacts/` under the run directory and emits `teardown.scratch.purged`.
3. On `release`, kills the process groups recorded at dispatch, except its own, and emits `teardown.pgroups.killed` if it killed any.
4. Calls each stage plugin's `cleanup` hook with the scope. A stage with no matching plugin or no cleanup hook is recorded as `no_op`. A missing hook also emits `plugin.cleanup.absent`.
5. Emits `stage.cleanup.failed` for a hook that returns non-zero.
6. Frees the judges' copy of the code from before the change.

A dry run emits `teardown.dry_run.would_clean` for each stage, then `teardown.complete`. It deletes nothing, kills nothing and runs no hooks.

Events: `teardown.start`, `teardown.complete`, `teardown.scope.invalid`, `teardown.dry_run.would_clean`, `teardown.scratch.purged`, `teardown.pgroups.killed`, `plugin.cleanup.absent`, `stage.cleanup.failed`.

## Advanced

_Newcomers can skip this section._

- **Never changes the verdict.** Teardown failures are events, not verdict changes, and it always exits 0 (ADR-054 §7).
- **What purge keeps.** `purge` removes `scratch/` and `artifacts/`, but keeps `pipeline-state.json` so the run is still known. Each target is checked to sit under the run directory at delete time. Teardown then writes its own `release-output.json`, by default into a new `artifacts/` directory.
- **Stages killed mid-flight are still freed.** `stage_statuses` is written only after a stage returns, so teardown also reads the dispatch markers (ADR-059 §7). It reads each process group record with `zbuild_pg_record_pgid`, because the record carries a start-time field.
- **No model calls.** Teardown is tier T0 and never calls `route_to_model`.
- **Skips itself.** The `teardown` stage is excluded from cleanup dispatch to avoid circular calls.
- **Judges' pre-change copy.** This copy is run infrastructure, so it is freed on every exit path other than a dry run (ADR-067 §7).

_See docs/DOC-STYLE.md for the full prose standard._
