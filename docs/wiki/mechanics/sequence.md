# sequence

Sequence runs members in order, one at a time, with each seeing the previous output. It is for pipeline authors who need work done step by step, with a clear stop when something fails.

## How to use

The engine runs this strategy for you, so there is no separate command to call. In the stage file, the `runs:` entry names the stage's plugin folder, and the strategy runs that plugin once for each detected platform. If one run fails, the remaining platforms do not start.

## Reference

- **Defined in:** `core/pipeline/strategies/sequential.sh` (function `_strategy_run_sequential`).
- **Arguments:** `pool_id`, `stage`, `plugin_dirs` (newline-delimited plugin folders) and `state_file`.
- **Order:** plugin folders are taken in the order given. Each one runs across all detected platforms before the next starts.
- **Dispatch:** one work unit runs at a time, through `orch_dispatch` and then `orch_collect`.
- **Halting:** a failure to create, dispatch or collect a work unit stops the run.
- **Time limit:** each collect is given the stage's time limit. If it times out, the outcome is `timed_out`.
- **Cleanup:** `orch_shutdown` is called before the function returns, on success or failure.
- **Return codes:**
  - `0`: every work unit succeeded.
  - `1`: a work unit failed, or there was nothing to run.
- **Outcome word:** `_ZB_STRATEGY_OUTCOME` tells the caller why the function returned:
  - `ok`: every work unit succeeded.
  - `no_plugin`: no plugin folder and platform pair was available to run.
  - `timed_out`: a collect reached the time limit.
  - `failed`: any other failure.

## Advanced

_Newcomers can skip this section._

- **ADR-011:** platforms run one at a time, and the strategy always halts on the first collect failure.
- **ADR-054:** the stage file names the plugin folder through `runs:`. The return code is 0 or 1, and the reason is carried by `_ZB_STRATEGY_OUTCOME`, which the caller reads in the same shell (§4).
- **Artifacts:** required-output enforcement happens for each work unit inside `plugin_hook_call` (#1906), not in this strategy.
- **Loading:** this is a sourced library. The caller (`runner.sh`) must source `core/orch/contract.sh` first. The library inherits the caller's `pipefail` and does not set shell options itself.
- **Source guard:** `_ZBUILD_STRATEGY_SEQUENTIAL_LOADED` makes repeated sourcing a no-op.
- **Header comment differences:** the comments list a return code of `4` for a missing plugin folder, but the code returns `1` with `no_plugin`. They also list the outcome words `partial`, `empty`, `bad_dimension` and `infra_failed`, which this strategy never sets.

_See docs/DOC-STYLE.md for the full prose standard._
