# leaf

A leaf is the smallest unit of work in a zBuild pipeline: it runs a single plugin as one stage, so a pipeline author can add one concrete step without composing anything larger.

## How to use

Name one plugin folder in a stage file's `runs:` entry; the engine dispatches that plugin once per detected platform, one at a time, and stops at the first failure.

```yaml
# stage file
runs: plugins/tool/hydrate
```

The engine calls the strategy for you; there is no separate CLI command. The strategy function is `_strategy_run_sequential <pool_id> <stage> <plugin_dirs> <state_file>`, called by the runner.

## Reference

- **Defined in:** `core/pipeline/strategies/sequential.sh`
- **Dispatch order:** for each plugin folder, for each detected platform, build one work unit, dispatch it, then collect its result before starting the next.
- **Time limit:** each collect waits at most the stage's time limit (`template_stage_time_limit`).
- **Cleanup:** `orch_shutdown` runs on every exit path, success or failure; the work-unit file is removed after each collect.
- **Return codes:** `0` all work units succeeded; `1` any failure. Per ADR-054 §4 the return code is only 0 or 1.
- **Why it ended:** the reason is set in `_ZB_STRATEGY_OUTCOME`, which the caller reads in the same shell:

| Value | Meaning |
|---|---|
| `ok` | every work unit succeeded |
| `no_plugin` | no plugin folder was given (or none ran) |
| `timed_out` | a collect exceeded the stage time limit |
| `failed` | a work-unit creation, dispatch, or collect failed (the default until set) |

The strategy header also lists `partial`, `empty`, `bad_dimension` and `infra_failed`; this file does not set them.

## Advanced

_Newcomers can skip this section._

- **Serialized platforms (ADR-011):** platforms run one at a time, and the first collect failure halts the rest. It never continues to the next platform or plugin.
- **Artifact enforcement:** required-output checks run per work unit inside `plugin_hook_call` (#1906), not in this strategy.
- **Load order:** the file needs `core/orch/contract.sh` sourced first by `runner.sh`, and it sources `common.sh` from the same directory. It is a sourced library, so it inherits the caller's `pipefail` and sets no shell options itself. A load guard (`_ZBUILD_STRATEGY_SEQUENTIAL_LOADED`) makes re-sourcing a no-op.
- **Inputs:** `plugin_dirs` is a newline-delimited list of plugin folders named by the stage file's `runs:` (ADR-054); `pool_id` is supplied by the caller and already validated.

_See docs/DOC-STYLE.md for the full prose standard._
