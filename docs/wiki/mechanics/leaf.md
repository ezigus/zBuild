# leaf

A leaf is the smallest unit of work in a zBuild pipeline: it runs a single plugin as one stage, so a pipeline author can add one concrete step without composing anything larger.

## How to use

Name one plugin folder in a stage file's `runs:` entry. The engine runs that plugin once per detected platform, one at a time, and stops at the first failure.

```yaml
# stage file
runs: plugins/tool/hydrate
```

The engine runs the leaf for you; there is no separate CLI command.

## Reference

- **Defined in:** `core/pipeline/strategies/sequential.sh`
- **Dispatch order:** for each plugin folder, for each detected platform, build one work unit, dispatch it, then collect its result before starting the next.
- **Time limit:** each collect waits at most the stage's time limit (`template_stage_time_limit`).
- **Cleanup:** `orch_shutdown` runs on every exit path, success or failure. The work-unit file is removed after each collect and after a failed dispatch.
- **Return codes:** `0` if all work units succeeded, `1` on any failure.
- **Why it ended:** the reason is set in `_ZB_STRATEGY_OUTCOME`, which the caller reads in the same shell:

| Value | Meaning |
|---|---|
| `ok` | every work unit succeeded |
| `no_plugin` | nothing ran, because no plugin folder was given or no platform was detected |
| `timed_out` | a collect exceeded the stage time limit |
| `failed` | creating, dispatching, or collecting a work unit failed (the default until set) |

## Advanced

_Newcomers can skip this section._

- **Serialized platforms (ADR-011):** platforms run one at a time, and the first collect failure halts the rest. It never continues to the next platform or plugin.
- **Return contract (ADR-054 §4):** the return code is only `0` or `1`, and the reason travels in `_ZB_STRATEGY_OUTCOME`. The function's header comment still lists a return code of `4` for a missing plugin folder, but the code returns `1` with `no_plugin`.
- **Other outcome words:** a comment in the function also lists `partial`, `empty`, `bad_dimension` and `infra_failed`; this file does not set them.
- **Entry point:** the runner calls `_strategy_run_sequential <pool_id> <stage> <plugin_dirs> <state_file>`.
- **Inputs:** `plugin_dirs` is a newline-delimited list of plugin folders named by the stage file's `runs:` (ADR-054). The caller supplies `pool_id`, already validated.
- **Artifact enforcement:** required-output checks run per work unit inside `plugin_hook_call` (#1906), not in this strategy.
- **Load order:** `runner.sh` must source `core/orch/contract.sh` first, and this file sources `common.sh` from its own directory. As a sourced library, it inherits the caller's `pipefail` and does not add `set -euo pipefail`. A load guard (`_ZBUILD_STRATEGY_SEQUENTIAL_LOADED`) makes re-sourcing a no-op.

_See docs/DOC-STYLE.md for the full prose standard._
