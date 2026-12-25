# map

A map runs several independent stages at the same time, so a single step in a template (for example, a set of review lenses) can fan out over a list and finish faster than running them one by one.

## How to use

Declare a map in the template's flow and list the stages it should run. Each listed stage runs as itself, through the plugin its stage file names. The group is configured with three settings:

```yaml
# template flow fragment (shape; names are illustrative)
- map: review-lenses
  elements: [lens-security, lens-tests, lens-operability]
  max_parallel: 4          # integer (at most 8), or "auto" (default)
  on_member_error: continue  # or "collect"
```

- `elements`: the stages to run. Each needs a stage file whose `runs:` names a plugin.
- `max_parallel`: the concurrency cap. A positive integer is used up to a maximum of 8. `auto` (or unset) uses `ZBUILD_PARALLEL_JOBS` if set, else the CPU count, also capped at 8.
- `on_member_error`: `continue` (the default when run from a template) lets the map succeed even if some stages fail. `collect` fails the map if any stage fails.

## Reference

Defined in `core/pipeline/strategies/map.sh`.

**Entry points**
- `map_group_run <gid> <state_file> <plugins_root>`: runs one map. The runner calls it for a map in the top-level flow; the loop calls it for a map among its members. Returns 1, with `_ZB_MAP_ERROR` saying why, when the map fails or cannot run.
- `_strategy_run_map`: dispatches the stages in batches.
- `_strategy_map_resolve_max`: resolves the concurrency cap.

**Concurrency cap**

| Raw value | Result |
|---|---|
| positive integer | used, capped at 8 |
| `auto` or empty | `ZBUILD_PARALLEL_JOBS`, else CPU count (4 if undetectable), capped at 8 |
| anything else (typo, `0`, negative) | clamped to 1 |

**Outcomes** (`_ZB_STRATEGY_OUTCOME`; return code is always 0 or 1)

| Outcome | Meaning |
|---|---|
| `ok` | all stages succeeded |
| `partial` | some stages failed |
| `empty` | no stages listed (rc 0) |
| `no_plugin` | a listed stage has no stage file, or its `runs:` names no plugin; the map is refused before any stage starts |
| `unit_name_conflict` | a stage is listed twice; the map is refused and a `strategy.unit_name_conflict` event is emitted |
| `infra_failed` | a batch's pool could not be created; dispatch stops and the map fails regardless of `on_member_error` |
| `failed` | the map failed otherwise |

**Behaviors**
- Stages are dispatched in batches of at most `max_parallel`, each batch in its own sub-pool, and a batch is collected before the next starts.
- With `on_member_error: continue`, later batches still run after an earlier batch fails.
- The group waits for the stage time limit plus the call grace (`ZBUILD_CALL_GRACE_S`, default 300 s) plus 30 s; each member's own limits stop it first.
- The map's numbering comes from the runner (`ZBUILD_SEQ_PREFIX`), and each member gets a numbered label under it.
- The map's summary is written by `_map_write_summary` and `_map_group_verdict` in `map-summary.sh`.

## Advanced

_Newcomers can skip this section._

- A map is a mechanism, not a stage (ADR-054). It does not run a plugin of its own; every member runs as itself.
- Members are named by their stage, so a stage listed twice would run twice under one name. ADR-054 §3.1 therefore refuses the map (#1706).
- An invalid `max_parallel` clamps to 1 rather than falling back to CPU-count concurrency, so a typo cannot silently remove the cap (#1312).
- Sub-pool ids must match `^[a-zA-Z0-9_-]{1,64}$`. When the pool id exceeds 54 characters, the map keeps a 45-character prefix plus an 8-character hash of the full id, so distinct pools do not collide through truncation and the `-b<N>` batch suffix fits (#1312).
- A failure to create a batch's sub-pool is treated as an infrastructure failure, not a member failure, and fails closed (#1312).
- Batch advancement follows the next unprocessed index, not a fixed stride, so a failed dispatch never causes a unit to be skipped or repeated.
- The group wait bound follows ADR-021 and #2517 (#2611).
- Results follow the ADR-054 §4 contract: return code 0 or 1, with the reason carried in `_ZB_STRATEGY_OUTCOME`.

_See docs/DOC-STYLE.md for the full prose standard._
