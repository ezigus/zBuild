# cycle

A cycle repeats a group of stages in rounds until nothing open waits on them, so a pipeline can keep working on a problem until it is done or a safety limit stops it.

## How to use

A cycle is declared in a pipeline template and run by the engine; there is no separate command. A stage in the template's `flow:` can be of type `cycle`, listing the member stages that run in order each round. The engine runs the members, reads their results, and starts another round while anything still waits on them.

A cycle can be a member of another cycle. The inner loop restarts at round 1 on each outer round.

## Reference

- **Defined in:** `core/pipeline/cycle-orchestrator.sh`, with its functions split across `cycle-events.sh`, `cycle-progress.sh`, `cycle-state.sh`, `cycle-run.sh`, `cycle-member.sh` and `cycle-member-run.sh` in the same directory.
- **Entry point:** `cycle_orchestrator_run <cycle_id> <state_dir> <state_file>`.
- **Return codes:**

  | rc | Meaning |
  |----|---------|
  | 0 | converged |
  | 1 | max_iterations reached |
  | 4 | config_invalid (template error) |
  | 130 | aborted |

- **Globals set for the caller:**
  - `_CYCLE_LAST_TERMINATED_REASON`: why the loop ended.
  - `_CYCLE_LAST_ITERATIONS`: how many rounds ran.
  - `_CYCLE_LAST_HISTORY_FILE`: absolute path of the round history.
  - `_CYCLE_LAST_MEMBER_HALT`: `<word>: <reason>` when a member's result halted the run, else empty.
- **Member kinds:** a member is a leaf stage, a nested cycle, or a map. A nested cycle that converges counts as a pass; any other ending counts as a fail, except an abort, which propagates outward unchanged.
- **Round outcome:** if a round cannot finish, it ends as `failed`, `interrupted`, `aborted` or `error`.
- **Bound:** the template's `max_iterations` is clamped to a hard ceiling of 10. A larger request is clamped and emits `cycle.config.invalid`.
- **Ending:** the loop ends by its records. It stops when no open item waits on the loop's stages.
- **Events and banners:** each cycle emits `cycle.complete` and shows INPUT/OUTPUT banners (kind `cycle`) through the stage-io chokepoint.
- **Timeouts:** consecutive router timeouts per member are counted, and a member's `max_turns` is raised after a timeout. The counts carry across re-entry of the same cycle id.

## Advanced

_Newcomers can skip this section._

- **ADR-021** defines the outer-cycle orchestrator, including nesting and abort propagation. **ADR-054 §4** requires that a failed round is reported by its word, never by an exit code. **ADR-065** is why the code is split into files under 500 lines. **ADR-077** covers ending a loop by its records.
- `ZBUILD_OUTER_ROUND` is published only by the outermost loop (depth 0). It tells a stage which outer round it runs in, because an inner loop restarts at round 1 each outer round.
- Each member dispatch publishes a hierarchical `<iter>.<position>` label in `ZBUILD_STAGE_IO_SEQ_LABEL`, so banners read `seq=1.2`.
- A member's output is never deleted before it runs again. A result its run did not rewrite is read as absent (ADR-068 §4).
- On resume, a member already saved complete is passed over for the round in which it finished.
- The orchestrator is a sourced library and must not set `set -euo pipefail`. It restores the caller's `ZBUILD_CURRENT_STAGE` and errexit state after dispatch.
- A single choke point, `_cycle_handle_terminal`, emits the exit banner and `cycle.complete` event.

_See docs/DOC-STYLE.md for the full prose standard._
