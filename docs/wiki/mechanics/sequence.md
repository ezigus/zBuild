# sequence

Sequence is zBuild's way of running members one at a time, in order, with each seeing the previous output. It is for pipeline authors who need work done in a fixed order that stops at the first failure.

## How to use

You do not call sequence as a command. The engine runs it when it dispatches a stage, using the plugin folder that the stage file names under `runs:`. Replace the placeholder below with your plugin folder.

```yaml
runs: <plugin-folder>
```

The plugin runs once for each detected platform, and each run finishes before the next one starts.

## Reference

- **Defined in:** `core/pipeline/strategies/sequential.sh` (function `_strategy_run_sequential`).
- **Arguments:** `pool_id`, `stage`, `plugin_dirs` (newline-delimited plugin folders), `state_file`.
- **Order:** plugin folders are taken in the order given. Within each folder, detected platforms run one at a time.
- **Dispatch:** each work unit goes through `orch_dispatch` and then `orch_collect`.
- **Halting:** a failure to create, dispatch, or collect a work unit ends the strategy, and later work units do not start.
- **Time limit:** each collect is given the stage's time limit. If it expires, the outcome is `timed_out`.
- **Cleanup:** `orch_shutdown` is called on success and on failure.
- **Return codes:**
  - `0`: every work unit succeeded.
  - `1`: a work unit failed, or there was nothing to run (no plugin folder or no detected platform).
- **Outcome word:** `_ZB_STRATEGY_OUTCOME` holds the result for the caller: `ok`, `no_plugin`, `timed_out`, or `failed`.

## Advanced

_Newcomers can skip this section._

- **ADR-011:** platforms run one at a time, and the strategy always halts on the first collect failure.
- **ADR-054 §4:** the reason for a result is carried by `_ZB_STRATEGY_OUTCOME`, which the caller reads in the same shell.
- **Header comment mismatch:** the function's header lists return code `4` for a missing plugin folder, but the code returns `1` and sets `no_plugin`.
- **Other outcome words:** a comment in the function also lists `partial`, `empty`, `bad_dimension` and `infra_failed`. This strategy never sets them.
- **Artifacts:** required-output enforcement happens per work unit inside `plugin_hook_call` (#1906), not in this strategy.
- **Loading:** this sourced library needs `core/orch/contract.sh` to be sourced first by `runner.sh`. It inherits the caller's `pipefail` and does not set `set -euo pipefail` itself.
- **Source guard:** `_ZBUILD_STRATEGY_SEQUENTIAL_LOADED` makes repeated sourcing a no-op.

_See docs/DOC-STYLE.md for the full prose standard._
