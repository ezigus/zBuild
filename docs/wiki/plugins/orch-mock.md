# orch-mock

orch-mock is a stand-in orchestrator backend for people writing tests of zBuild's orchestration code. It runs each task immediately, one at a time, so tests get predictable results without real workers or background processes.

## How to use

Source the plugin in a test, build a work unit (a one-line piece of bash), dispatch it to a named pool, then collect the results:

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
| lifecycle hook function | `orch_mock_run` |

### Functions

| Function | Behavior |
|---|---|
| `orch_work_unit <body>` | Returns the body string unchanged. Pass it as a single line, joining statements with semicolons. |
| `orch_spawn <pool_id> <count> <role_arg>` | Creates the pool directory and resets its dispatch counter. `count` and `role_arg` are accepted and ignored. |
| `orch_dispatch <pool_id> <task_body>` | Runs the body with `bash -c`, saves its output and exit code, and returns 0 even if the body fails. Creates the pool if it does not exist. |
| `orch_collect <pool_id> [--timeout S]` | Prints every unit's output in dispatch order and reports the overall result. `--timeout` is accepted and ignored. |
| `orch_shutdown <pool_id>` | Deletes the pool directory. |
| `orch_capabilities` | Prints the JSON array `["sequential","fanout"]`. |
| `orch_has_capability <name>` | Returns 0 if the capability is declared, otherwise 1. |
| `orch_mock_run` | Does nothing and returns 0. |

### Collect results

`orch_collect` returns 0 when no unit failed, and 1 otherwise. The variable `_ORCH_COLLECT_OUTCOME` names the result:

| Outcome | Meaning | Return code |
|---|---|---|
| `passed` | All units exited 0, or the pool has no results directory | 0 |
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

The pool id is sanitized for use as a directory name. Characters other than letters, digits, `_` and `-` become `_`, and consecutive underscores are collapsed into one. Different ids can therefore share a directory: `a.b`, `a_b` and `a__b` all become `a_b`.

## Advanced

_Newcomers can skip this section._

- **Dispatch means accepted, not succeeded.** `orch_dispatch` returns 0 when the unit fails, matching the asynchronous orchestrator contract, so callers under `set -e` are not aborted at dispatch. Failures surface through `orch_collect`.
- **No background work.** The mock never spawns background subshells. Every operation completes before it returns, so a test needs no sleep or clock wait.
- **Reading the outcome.** `_ORCH_COLLECT_OUTCOME` is a shell variable. Call `orch_collect` directly if you need it, because a `$(...)` capture runs in a subshell and loses the value.
- **Contract layer.** `orch_has_capability` is checked by `core/orch/contract.sh`. The collect return codes follow the orchestrator contract (#269, #1850), under which a partial result once returned 2.
- **Unused directory.** `pending/` is created, but dispatch runs units immediately, so nothing is queued there.
- **Test-only.** This backend was added for testing (issue #219) and is not meant for production use.
- **Idempotent load.** The guard variable `_ZBUILD_ORCH_MOCK_LOADED` makes repeated sourcing a no-op.

_See docs/DOC-STYLE.md for the full prose standard._
