# orch-ruflo-hive

An orchestrator backend that runs zBuild's parallel work units as local bash subshells while notifying a ruflo hive-mind for coordination, for pipeline operators who want hive-mind visibility without giving up local execution.

## How to use

Select it as the orchestrator backend; the engine then calls its contract functions. Requires the `ruflo` binary on `PATH` (`orch_spawn` returns 1 without it).

```bash
source plugins/tool/orch-ruflo-hive/plugin.sh

orch_spawn    my-pool 4             # create pool dirs, init hive-mind (best-effort)
orch_dispatch my-pool "unit-1"      # run locally, notify ruflo, print slot_id
orch_collect  my-pool --timeout 120 # wait for results (0/1/2 per the orch contract)
orch_shutdown my-pool               # stop local work, notify ruflo
orch_capabilities                   # {"backend":"ruflo-hive",...}
```

Call `orch_dispatch` directly rather than inside `$(...)`: the source warns that an exit trap in a command substitution subshell can kill a newly spawned work unit.

A `pool_id` must match `^[a-zA-Z0-9_-]{1,64}$`; anything else is rejected with a warning and return 1.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| tier_default | T2 |
| provides | `orchestrator-backend` / `ruflo-hive` |
| requires | `ruflo` binary on `PATH` |

**Functions**

| Function | Behavior |
|---|---|
| `orch_spawn <pool_id> [count] [role_arg]` | Validates `pool_id`, checks for `ruflo`, creates `results/` and `slots/`, runs `ruflo hive-mind init --max-agents <count, default 8> --persist false`. |
| `orch_dispatch <pool_id> <work_unit>` | Dispatches locally first, then sends `ruflo hive-mind task --description "zbuild:<slot_id>:<work_unit>"`, then prints the `slot_id`. |
| `orch_collect <pool_id> [--timeout S]` | Delegates to the shared local engine; returns 0, 1 or 2 per the orch contract. |
| `orch_shutdown <pool_id>` | Local shutdown, then `ruflo hive-mind shutdown`. |
| `orch_capabilities` | Prints `{"backend":"ruflo-hive","capabilities":["parallel","hive_mind","distributed"]}`. |

**Pool directory**

`<root>/zbuild-hive-<pool_id>/{results,slots}/`, where `<root>` is, in order of precedence:

1. `$ZBUILD_POOL_ROOT`
2. `$ZBUILD_STATE_DIR/pool`
3. `${ZBUILD_DATA_ROOT:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild}}/runs/${ZBUILD_RUN_ID:-default}/pool`

ruflo notifications are best-effort: a failing `ruflo hive-mind` call never aborts local execution.

## Advanced

_Newcomers can skip this section._

- **Hybrid model (ADR-011):** ruflo hive-mind handles coordination and notification only; work runs in local bash subshells. Dispatch, collect, poll and shutdown logic lives in `core/orch/local_engine.sh` and is shared with `orch-bash-parallel`. This plugin keeps only the pool-dir naming, `pool_id` validation, ruflo hooks and capabilities.
- **Pool placement (ADR-059 §1):** pools live under the run's area (`runs/<run_id>/pool`) so a reclaimer can name them. There is deliberately no `${TMPDIR}` fallback, since such a path would be unreclaimable (#2004).
- **Slot id handoff:** `orch_dispatch` reads `_ORCH_LOCAL_LAST_SLOT_ID` from the local engine rather than using command substitution, because a subshell's EXIT trap would kill the wrapper just spawned (#282).
- **Sourcing:** a sourced library guarded by `_ZBUILD_ORCH_RUFLO_HIVE_LOADED`; it inherits the caller's `pipefail` and sets no shell options of its own.

_See docs/DOC-STYLE.md for the full prose standard._
