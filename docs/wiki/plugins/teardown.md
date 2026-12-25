# teardown

Teardown is zBuild's end-of-run cleanup step for anyone running a pipeline. It stops leftover stage processes and runs each stage's cleanup hook, so a finished or failed run doesn't keep using live resources.

## How to use

You don't run teardown by hand. The engine dispatches it at every pipeline exit path with the `release` scope, which keeps the run's files.

To delete a run's `scratch/` and `artifacts/` directories, or to preview cleanup, use `zbuild clean`:

```bash
# Delete the run's scratch files and saved outputs
zbuild clean --purge

# Report which stages would be cleaned, without running cleanup hooks
zbuild clean --dry-run
```

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| tier | T0: teardown makes no model calls |
| entry point | `teardown_run <stage_id> <state_file>` |
| scope | `ZBUILD_TEARDOWN_SCOPE`: `release` (default) or `purge` |
| dry run | `ZBUILD_CLEAN_DRY_RUN=1` |
| output | `release-output.json` in the artifacts directory, with a per-stage outcome of `ok`, `failed` or `no_op` (not written by a dry run) |
| exit code | always 0 |

An unrecognised scope emits `teardown.scope.invalid` and falls back to `release`, which deletes no run files.

What teardown does, in order:

1. Lists the stages that ran: those marked `complete` or `failed` in `pipeline-state.json`, plus every stage with a `.started` or `.pgid` marker under `runtime/stages/`.
2. In a dry run, emits `teardown.dry_run.would_clean` for each stage and `teardown.complete`, then stops.
3. On `purge`, deletes `scratch/` and `artifacts/` under the run directory and emits `teardown.scratch.purged`. The state file is kept.
4. Emits `teardown.start`.
5. On `release`, kills the process groups recorded at dispatch, except its own, and emits `teardown.pgroups.killed` if it killed any.
6. Calls each stage plugin's `cleanup` hook with the scope. A stage with no resolvable plugin or no cleanup hook is recorded as `no_op`. A missing hook also emits `plugin.cleanup.absent`.
7. Emits `stage.cleanup.failed` for each hook that returns non-zero.
8. Frees the judges' copy of the code from before the change.

## Advanced

_Newcomers can skip this section._

- **Cleanup failures don't change the run's verdict.** They are reported as events, and teardown still exits 0 (ADR-054 §7).
- **Evidence is kept until you purge.** `release` leaves a failed run's files in place. `purge` removes `scratch/` and `artifacts/`, after checking that each sits under the run directory. A new `artifacts/` directory can then be created to hold teardown's own result.
- **Stages killed mid-flight are still freed.** `stage_statuses` is written only after a stage returns, so teardown also reads the dispatch markers (ADR-059 §7). It reads process group records with `zbuild_pg_record_pgid`, because each record also carries a start-time field.
- **Teardown skips itself.** The `teardown` stage is excluded from cleanup dispatch to avoid circular calls.
- **Judges' pre-change copy.** This copy is run infrastructure and is released like a stage's live resources (ADR-067 §7, #2464).

_See docs/DOC-STYLE.md for the full prose standard._
