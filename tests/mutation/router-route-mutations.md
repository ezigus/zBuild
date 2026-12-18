## File
`core/router/route-prepare.sh` (the model lookup, sourced by `core/router/route.sh`)

## Mutation
Swap the candidate picker from `candidates[0]` to `candidates[1]` (intentional off-by-one). The default `config/models.json` has a single candidate per tier, so this causes every route to read `null` and either select an empty model_id or fail outright.

## Patch
```bash
sed -i.mutbak 's|candidates\[0\]|candidates[1]|g' core/router/route-prepare.sh
```

## Expected failing test
`tests/integration/core-router-route-test.sh` — asserts deterministic tier→model_id selection (e.g., T2 → the sonnet family, T3 → the opus family, via the anthropic provider module).

## Test
```bash
bash tests/integration/core-router-route-test.sh
```

## Result
The mutation is caught: router tests fail because the wrong candidate index is read; `model_id` ends up empty or pointing at a non-existent second candidate.
