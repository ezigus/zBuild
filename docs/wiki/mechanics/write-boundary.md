# write-boundary

The write boundary is the engine's check on where a pipeline stage writes files. It is for anyone running or building zBuild pipelines, and it catches a stage that changes the run's repository without declaring that it will.

## How to use

You do not invoke the write boundary yourself. The engine runs it around stage dispatch:

- `write_boundary_mark` runs before the stage starts.
- `write_boundary_check` runs after the stage exits 0, next to `scan_plugin_outputs`.

Two things are yours to set:

- **Let a stage change the repository.** Declare it in the stage's manifest:

  ```yaml
  capabilities:
    writes_repository: true
  ```

- **Capture diagnostics.** Set `ZBUILD_WRITE_BOUNDARY_LOG` to a file path to get an append-only copy of boundary messages. This helps when the runner's stderr is discarded.

  ```bash
  export ZBUILD_WRITE_BOUNDARY_LOG=/tmp/wb.log
  ```

## Reference

Defined in `core/pipeline/write-boundary.sh`. The watch list, allow list, sweep and classifier live in `write-boundary-sweep.sh`. The run-worktree snapshot lives in `write-boundary-repo.sh`.

| Function | Role |
|---|---|
| `write_boundary_mark <state_file> [stage]` | Before dispatch: touches a per-stage marker and snapshots the run's worktree by content. A no-op unless `state_file` is an absolute path. |
| `write_boundary_check` | After dispatch: sweeps for writes and judges the worktree against the snapshot. |
| `write_boundary_violation_recorded` | Records a violation. |

**Write areas.** ADR-058 defines five write areas, including per-stage scratch and run bookkeeping.

**Marker files** are keyed by stage and element, under `<state_dir>/runtime/`, as `write-boundary.<key>.marker`. Nested teardown, map elements and parallel members share one state file, so a shared name would let a sibling's mark move this dispatch's window.

**What counts as a violation.** A stage whose manifest does not declare `capabilities.writes_repository` changes the content of the run's own worktree during its dispatch. The check happens after the stage has run. If there is no engine-owned worktree, the repository check is off.

**What is only recorded.** A sweep hit in a shared location (`$HOME`, `~/.zbuild`, the engine's own tree, any operator-added root) is recorded and never halts the run. Other processes also write there, so the hit cannot be tied to the stage.

**Violation outputs**
- A line on stderr naming the stage and the offending path.
- The path written as the content of `<state_dir>/runtime/write-boundary-violated`.
- The event `stage.write_boundary.violated` with `stage=` and `path=`.
- A `stage=... path=...` line appended to `ZBUILD_WRITE_BOUNDARY_LOG`, if set.

**Unattributable writes** are also reported without halting. The event is `stage.write_boundary.unattributable` with `reason=shared_location`.

**Degraded check.** If the boundary cannot do its job, it reports this on stderr, the log sink and the event stream, as `stage.write_boundary.<kind>`. Kinds include `mark_failed` and `window_unbounded`.

**Config lines.** Entries expand `${VAR}` and `${VAR:-default}`. An unset plain `${VAR}` stops expansion instead of becoming an empty string, so an entry never turns into a root path.

## Advanced

_Newcomers can skip this section._

- **Spec.** ADR-058 (C9, C12) governs the boundary. ADR-065 sets the 500-line cap behind the companion files and the shell-builtin style in `write_boundary_mark`. ADR-054 covers a stage's file and the plugin it runs.
- **Ownership, not time.** `find -newer` records when a file was written, not who wrote it. ADR-058 C12 therefore stopped attributing shared-location hits by timing and removed the C10 settle-window witness. Only the run's own worktree is attributable, because ADR-059's issue lock makes it exclusive to the run and git records exactly what changed.
- **Marker clock tick.** `_wb_clock_advance_past` waits, for up to 200 probes, until a new file is strictly newer than the marker. This closes a coarse-clock gap on Linux where `find -newer` skipped a write made in the marker's own tick (#1956).
- **Retry state.** Marking a new dispatch clears the stage's earlier "reverted" record, so each attempt is judged on its own. The offence count carries across attempts.
- **Terminal disposition.** A violation resolves the stage to `broken`, which is terminal and not retryable. The state dir survives the run, so the offending path is kept there as evidence.
- **Shared resolver.** The boundary uses the same output-path resolver as `scan_plugin_outputs` (`core/plugin-registry/output-paths.sh`), so the two halves cannot drift apart.
- **Library rules.** The file is sourced, inherits the caller's `pipefail` settings, and must not set `-euo pipefail`.

_See docs/DOC-STYLE.md for the full prose standard._
