# orch-mock

A synchronous, test-only orchestrator backend that runs each dispatched work unit immediately in a subshell, so tests of orchestration code stay deterministic without real workers or background processes.

## How to use

Source the plugin in a test, build a work unit, dispatch it to a pool, then collect the results:

```bash
source plugins/tool/orch-mock/plugin.sh

unit="$(orch_work_unit 'echo hello')"
pool_id="test-pool-$$"

orch_spawn    "$pool_id" 1 ""     # optional: dispatch creates the pool if missing
orch_dispatch "$pool_id" "$unit"
orch_collect  "$pool_id"          # prints each unit's output, in dispatch order
orch_shutdown "$pool_id"          # removes the pool directory
```

Set `ORCH_MOCK_DIR` before sourcing to choose where pool state is kept. It defaults to `${TEST_TEMP_DIR:-/tmp}/orch-mock`.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| tier_default | none (no model is called) |
| capabilities | `sequential`, `fanout` |

### Functions

| Function | Behavior |
|---|---|
| `orch_work_unit <body>` | Returns the body string unchanged. The body must be a single line; join statements with semicolons. |
| `orch_spawn <pool_id> <count> <role_arg>` | Creates the pool directory. `count` and `role_arg` are accepted and ignored. |
| `orch_dispatch <pool_id> <task_body>` | Runs the body with `bash -c`, saves its output and exit code, and always returns 0. Creates the pool if `orch_spawn` was not called. |
| `orch_collect <pool_id> [--timeout S]` | Prints every unit's output in dispatch order and sets the result. `--timeout` is accepted and ignored. |
| `orch_shutdown <pool_id>` | Deletes the pool directory. |
| `orch_capabilities` | Prints the JSON array `["sequential","fanout"]`. |
| `orch_has_capability <name>` | Returns 0 if the capability is declared, otherwise 1. |
| `orch_mock_run` | Lifecycle hook; does nothing and returns 0. |

### Collect results

`orch_collect` returns 0 when every unit exited 0, and 1 otherwise. The variable `_ORCH_COLLECT_OUTCOME` names the result:

| Outcome | Meaning | Return code |
|---|---|---|
| `passed` | All units exited 0, or the pool was never initialized | 0 |
| `partial` | At least one unit passed and at least one failed | 1 |
| `failed` | Every unit exited non-zero | 1 |

### Pool layout

```
${ORCH_MOCK_DIR}/<pool_id>/
  seq                    # dispatch counter
  pending/
  results/<seq>.stdout   # combined stdout and stderr of the unit
  results/<seq>.rc       # exit code of the unit
```

The pool id is sanitized for use as a directory name: characters other than letters, digits, `_` and `-` become `_`.

## Advanced

_Newcomers can skip this section._

- **Dispatch means accepted, not succeeded.** `orch_dispatch` returns 0 even when the unit fails, matching the asynchronous orchestrator contract, so callers under `set -e` are not aborted. Failures surface only through `orch_collect`.
- **No background work.** The mock never spawns background subshells; every operation completes before it returns. Nothing in a test needs a sleep or a clock wait.
- **Contract layer.** `orch_has_capability` is checked by `core/orch/contract.sh`. The collect return codes follow the orchestrator contract (#269, #1850), where the `partial` outcome was previously return code 2.
- **Unused directory.** `pending/` is created but dispatch runs units immediately, so nothing is ever queued there.
- **Test-only.** It is not a production backend. For real parallel execution see `orch-bash-parallel`.
- **Idempotent load.** A guard variable, `_ZBUILD_ORCH_MOCK_LOADED`, makes repeated sourcing a no-op.

_See docs/DOC-STYLE.md for the full prose standard._
