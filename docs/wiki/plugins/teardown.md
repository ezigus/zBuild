# teardown

Teardown frees everything a pipeline run left behind: it stops leftover stage processes and runs each stage's cleanup hook, so a finished or failed run doesn't leave processes or scratch files lying around.

## How to use

Teardown is not run by hand. The engine dispatches it at every pipeline exit path, with the scope set through the environment:

```bash
# Default: stop leftover stage processes, run cleanup hooks, delete nothing
ZBUILD_TEARDOWN_SCOPE=release

# Also delete the run's scratch/ directory
ZBUILD_TEARDOWN_SCOPE=purge

# Report what would be cleaned, change nothing (set by `zbuild clean --dry-run`)
ZBUILD_CLEAN_DRY_RUN=1
```

An unrecognised scope falls back to `release`, the scope that deletes nothing.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| tier_default | none: teardown makes no model calls |
| entry point | `teardown_run <stage_id> <state_file>` |
| scope | `ZBUILD_TEARDOWN_SCOPE`: `release` (default) or `purge` |
| output | `release-output.json` in the artifacts directory, with one entry per stage: `ok`, `failed` or `no_op` |
| exit code | always 0 |

What it does, in order:

1. Lists the stages that ran: those marked `complete` or `failed` in `pipeline-state.json`, plus every stage with a `.started` or `.pgid` marker under `runtime/stages/`.
2. On `purge` (not a dry run), deletes `scratch/` and `artifacts/` under the run directory and emits `teardown.scratch.purged`.
3. On `release`, kills the process groups recorded at dispatch, except its own, and emits `teardown.pgroups.killed`.
4. Calls each stage plugin's `cleanup` hook with the scope. A plugin with no cleanup hook is recorded as `no_op` and emits `plugin.cleanup.absent`.
5. Emits `stage.cleanup.failed` for a hook that returns non-zero.

With `ZBUILD_CLEAN_DRY_RUN=1` it emits `teardown.dry_run.would_clean` for each stage and runs no hooks.

Events: `teardown.start`, `teardown.complete`, `teardown.scope.invalid`, `teardown.dry_run.would_clean`, `teardown.scratch.purged`, `teardown.pgroups.killed`, `plugin.cleanup.absent`, `stage.cleanup.failed`.

## Advanced

_Newcomers can skip this section._

- **Never fails the run.** Teardown failures are events, not verdict changes (ADR-054 §7). It always exits 0.
- **Evidence is kept.** `purge` removes `scratch/` only, never `artifacts/`, `pipeline-state.json` or `runtime/`. The target is re-checked to sit under the run directory at delete time.
- **Stages killed mid-flight are still freed.** `stage_statuses` is written only after a stage returns, so teardown also reads the dispatch markers (ADR-059 §7). It reads the record with `zbuild_pg_record_pgid`, because the record carries a start-time field.
- **No model calls.** Tier T0; it never calls `route_to_model`.
- **Skips itself.** The `teardown` stage is excluded from cleanup dispatch to avoid circular calls.
- **Judges' pre-change copy.** The copy of the code from before the change is freed on every exit path (ADR-067 §7, #2464). The source shown to me was truncated here, so the exact behaviour is not documented.

_See docs/DOC-STYLE.md for the full prose standard._
