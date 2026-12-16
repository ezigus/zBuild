## File
`scripts/lib/stages-root.sh` — a stage file's `runs:` must name a plugin id **exactly** (ADR-078 §3). Prefix matching would hand a stage the wrong plugin's code when ids overlap (e.g. `runs: intak` reaching `intake`).

## Mutation
Loosen the exact `[[ "$_id" == "$_r" ]]` comparison in `zb_manifest_code_dir_v` to a prefix glob `[[ "$_id" == "$_r"* ]]`. Now any plugin whose id starts with the stage's `runs:` value matches.

## Patch
```bash
sed -i.mutbak 's|\[\[ "$_id" == "$_r" \]\]|[[ "$_id" == "$_r"* ]]|' scripts/lib/stages-root.sh
```

## Expected failing test
`tests/unit/core-pipeline-dispatch-test.sh` — Section 5 ("runs: matches a plugin id exactly") asserts that the stage file reader finds no plugin for a stage whose `runs:` is `intak` (a prefix of `intake`). With the mutation, `intake` matches the `intak*` glob and its folder is returned.

## Test
```bash
bash tests/unit/core-pipeline-dispatch-test.sh
```

## Result
The mutation is caught: `assert_eq "the stage file reader finds no plugin for runs: intak" "" "$_cd"` reports `expected: , got: …/plugins/agent/intake`. Test exits non-zero.
