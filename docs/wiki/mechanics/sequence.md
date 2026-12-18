# sequence

Sequence runs a stage's plugins one after another, so a failure stops the run before later members start. It is for pipeline authors who need work done in a fixed order with a clear halt point.

## How to use

Name the members under a stage's `runs:` entry in the stage file, and the engine runs them in the order listed. No extra configuration is needed. Sequence is the default way a stage dispatches its plugin folders.

```yaml
runs:
  - plugin-a
  - plugin-b
```

## Reference

- **Defined in:** `core/pipeline/strategies/sequential.sh` (function `_strategy_run_sequential`).
- **Arguments:** `pool_id`, `stage`, `plugin_dirs` (newline-delimited plugin folders), `state_file`.
- **Dispatch:** each plugin folder is run once per detected platform, one work unit at a time, through `orch_dispatch` and `orch_collect`.
- **Halting:** the first dispatch or collect failure stops the run; later members and platforms do not start.
- **Time limit:** each collect waits at most the stage's time limit; on expiry the outcome is `timed_out`.
- **Cleanup:** `orch_shutdown` is always called on exit, whether the run succeeds or fails.
- **Return codes:**
  - `0`: every work unit succeeded.
  - `1`: any dispatch or collect failure, or no plugin folder was given.
- **Outcome word:** the reason for the return code is set in `_ZB_STRATEGY_OUTCOME` for the caller to read: `ok`, `no_plugin`, `timed_out`, or `failed`.

## Advanced

_Newcomers can skip this section._

- **ADR-011:** platforms run one at a time, and the strategy always halts on the first collect failure.
- **ADR-054 §4:** the return code is only 0 or 1; the reason is carried by `_ZB_STRATEGY_OUTCOME`, which the caller reads in the same shell.
- **Artifacts:** required-output enforcement happens per work unit inside `plugin_hook_call` (#1906), not in this strategy.
- **Loading:** the file is a sourced library that depends on `core/orch/contract.sh` being sourced first by `runner.sh`. It inherits the caller's `pipefail` and does not set shell options itself.
- **Source guard:** `_ZBUILD_STRATEGY_SEQUENTIAL_LOADED` makes repeated sourcing a no-op.
- **Declared but unused here:** the header comment lists the outcome words `partial`, `empty`, `bad_dimension` and `infra_failed`. This strategy never sets them; they belong to other strategies.

_See docs/DOC-STYLE.md for the full prose standard._
