# convergence

A loop in a zBuild pipeline repeats its stages round after round, and convergence is the rule that says the loop's work is done: nothing open still waits on a stage in the loop.

## How to use

You don't invoke convergence directly. Declare a loop (a cycle) in your pipeline template and the engine applies the rule after each round:

```yaml
cycles:
  - id: build_test_cycle
    stages: [build, test]
    max_iterations: 5
    on_max: fail
```

The orchestrator in `core/pipeline/cycle-orchestrator.sh` runs the members in order, then checks the records. If nothing open waits on any stage in the loop, the loop has converged and ends. Otherwise it starts another round, until `max_iterations` is reached. A loop also stops early, with the reason `no_progress`, when a round leaves the next round the same input.

## Reference

- **Defined in:** `core/pipeline/cycle-orchestrator.sh` (entry point `cycle_orchestrator_run <cycle_id> <state_dir> <state_file>`).
- **Converged:** nothing open waits on a stage in the loop after its latest round. The check reads the records (`zb_loop_waits_v` in `core/pipeline/loop-waits.sh`), not a verdict a stage claims for itself.
- **No progress:** a round that leaves the next one the same input stops the loop (`no_progress`).
- **Out of rounds:** when `max_iterations` is reached without converging, the loop ends and `on_max` decides what happens next.
- **Hard ceiling:** the orchestrator caps `max_iterations` at 10 (`_CYCLE_ABSOLUTE_MAX`). A template asking for more is clamped and emits `cycle.config.invalid`.
- **Return codes:** 0 = converged, 1 = max iterations, 130 = aborted, 4 = invalid template config.
- **Globals set after a run:**
  - `_CYCLE_LAST_TERMINATED_REASON`: why the loop ended.
  - `_CYCLE_LAST_ITERATIONS`: rounds run.
  - `_CYCLE_LAST_HISTORY_FILE`: path to the round history.
  - `_CYCLE_LAST_MEMBER_HALT`: `<word>: <reason>` when a member's result halted the run, else empty.
  - `_CYCLE_LAST_WAITS`: what still waits on the loop's stages, one `<id> <stage>…` per line; empty when nothing does.
- **Events:** `cycle.complete` reports why the loop ended. `_cycle_handle_terminal` is the single point for the loop's exit banner.

## Advanced

_Newcomers can skip this section._

- **Records, not claims (audit C1, ADR-077):** convergence is read from what is open in the records after the round, so a stage cannot end a loop by saying it is done.
- **Round outcomes (ADR-054 §4):** a round that cannot finish reports a word (`failed`, `interrupted`, `aborted`, `error`), never a raw return code.
- **Nesting (ADR-021, ADR-027):** a loop may be a member of another loop. A nested loop that converges counts as a pass; any other end counts as a fail, except an abort, which propagates outward unchanged. An inner loop restarts at round 1 each outer round; only the outermost loop publishes `ZBUILD_OUTER_ROUND`.
- **Timeouts (ADR-021 G2/G3):** consecutive router timeouts are counted per member, and the `max_turns` budget is escalated from the original base. Counts persist across re-entry of the same `cycle_id`.
- **Sourced library:** the file is sourced, not executed; it must not set `set -euo pipefail`. Its helpers live in `cycle-events.sh`, `cycle-progress.sh`, `cycle-state.sh`, `cycle-run.sh`, `cycle-member.sh` and `cycle-member-run.sh`, split out to keep each file under 500 lines (ADR-065).

_See docs/DOC-STYLE.md for the full prose standard._
