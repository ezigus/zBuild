# orch-bash-parallel

A parallel orchestrator backend for zBuild that runs work units as background bash jobs on the local machine. It is for anyone who wants to fan work out across several processes without installing a heavier orchestrator.

## How to use

Select it as the orchestrator backend; zBuild then calls its contract functions for you. The same functions can be sourced and called directly:

```bash
source plugins/tool/orch-bash-parallel/plugin.sh

orch_spawn    my-pool                 # create the pool directories
orch_dispatch my-pool "<work_unit>"   # start one work unit as a background job
orch_collect  my-pool --timeout 60    # wait for results (0 = no timeout)
orch_shutdown my-pool                 # stop jobs and remove the pool
```

A `pool_id` must match `^[a-zA-Z0-9_-]{1,64}$`; anything else is rejected with a warning and a return of 1.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| provides | `orchestrator-backend` / `bash-parallel` |
| tier_default | none declared |

Functions:

| Function | Behavior |
|---|---|
| `orch_spawn <pool_id> [count] [role_arg]` | Creates `results/` and `pids/` under the pool directory. |
| `orch_dispatch <pool_id> <work_unit>` | Starts the work unit as a background job. |
| `orch_collect <pool_id> [--timeout S]` | Waits for results. Returns 0, 1 or 2 per the orchestrator contract. |
| `orch_shutdown <pool_id>` | Sends SIGTERM, then SIGKILL, then removes the pool directory. |
| `orch_capabilities` | Prints `{"backend":"bash-parallel","capabilities":["parallel","fanout_parallel"]}`. |

Pool directory, in order of precedence:

1. `$ZBUILD_POOL_ROOT/zbuild-pool-<pool_id>`
2. `$ZBUILD_STATE_DIR/pool/zbuild-pool-<pool_id>`
3. `${ZBUILD_DATA_ROOT:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild}}/runs/${ZBUILD_RUN_ID:-default}/pool/zbuild-pool-<pool_id>`

Each pool contains `results/` and `pids/`.

## Advanced

_Newcomers can skip this section._

- Dispatch, collect, poll and shutdown logic lives in `core/orch/local_engine.sh`, shared with `orch-ruflo-hive` (#281). This plugin only supplies pool-directory naming, `pool_id` validation and the capability declaration.
- Pool directories sit under `runs/<run_id>/pool/` so a reclaimer can find them (ADR-059 §1, #898). Nothing falls back to `${TMPDIR}`, which would leave pools unreclaimable (#2004).
- Backend defined by issue #220 and ADR-011.
- The file is a sourced library: it inherits the caller's `pipefail` and sets no shell options of its own.
- Source data supplied no `summary` or `usage`; the text above was inferred from the code.

_See docs/DOC-STYLE.md for the full prose standard._
