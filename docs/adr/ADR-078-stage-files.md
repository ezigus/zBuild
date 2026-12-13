# ADR-078 — Stage files: a stage is told to the engine apart from its code

**Status:** Accepted (2026-12-13)
**Issue:** none (audit 2026-12-10, the stage-files work, decided with the user 2026-12-13)
**Related:** ADR-001 (plugin contract), ADR-039 (parallel stage groups), ADR-047 (map), ADR-051 (personas), ADR-055 §1 (a stage finds what it needs by content), ADR-077 (records)

## Context

A plugin's manifest held two things: its code (id, kind, hooks, what it requires and provides) and what one stage of the pipeline is (its records prefix, what it takes and sees, its calls, personas, outputs and config). A template reached a stage's code through `roles:` and the manifest's `provides.role`. One plugin could only be one stage: the eight review lenses were one plugin run eight times by a `map` that put each lens's name (`as: ZBUILD_REVIEW_LENS_ID`) into the plugin's output paths, and all eight shared one records identity, so one lens's status counted for all.

## Decision

### §1 — Every stage has a stage file

A stage is told to the engine in `config/stages/<stage>.yaml` (`ZBUILD_STAGES_ROOT` names another folder): its `id`, `runs: <plugin id>`, and the stage keys — `description`, `id_prefix`, `takes`, `records`, `calls`, `personas`, `results`, `outputs`, `config`. The engine reads every stage key from the stage file, never from a plugin manifest. A stage file's `id` is its name.

### §2 — A plugin manifest holds code only

A manifest keeps `id`, `name`, `kind`, `version`, `hooks`, `requires`, `provides` (its `result_contract` and `events`), `capabilities`, `state` and `platform`. A manifest of a plugin a stage runs holds no stage key. What the code can do (`capabilities`) is read from the manifest of the plugin the stage runs. A plugin no stage runs (a backend: a cache, an orchestrator, a persona) keeps its own settings.

### §3 — Templates name stages; roles are gone

A template names stages. The engine finds a stage's code through its stage file's `runs:`. A template stage that gives `roles:` is refused, naming the stage. A stage with no stage file, and a `runs:` naming no plugin, each refuse the dispatch, named.

### §4 — Two stages may run one plugin

Each is its own stage: its own records prefix, records file and identity (`by` is the stage id), outputs and personas. The eight lenses are the stages `lens-security`, `lens-performance`, `lens-red-team`, `lens-correctness`, `lens-tests`, `lens-scope`, `lens-sre` and `lens-rules`, each running `review-lens`; the lens a stage is comes from its stage file's `config.lens`, never from the environment.

### §5 — Loop and map are mechanisms, not stages

A `map` lists stage names in `elements:` and runs them at once, each dispatched as itself through its own stage file. `over:`, `as:` and an element's own settings (`persona:`) are refused. What the template sets on a map (`fail_on`, `router`, `io`, `timeout_s`) is set on each stage it lists. In the run's flow a map stands for the stages it lists: the input index, earlier work, and who sees and who makes what name those stages, never the map. No engine or plugin code reads a map element (`ZBUILD_MAP_ELEMENT`, `ZBUILD_MAP_DIMENSION`, `ZBUILD_REVIEW_LENS_ID`).

## Consequences

- A new stage is a stage file; a plugin reused as another stage needs no code change.
- A map's outputs are its stages' outputs, each with its own id; the engine no longer puts a map value into a path.
- A stage of one unit (one platform) is called directly, with no orchestrator pool; a stage of more than one unit goes to the pool.
- `type: parallel` is to be removed (decided with the user 2026-12-13), in the change after this one: a map does the same.

## Enforced by
- §1 → `tests/unit/stage-files-test.sh` SF1 (a stage's file by its name), SF7 (the lint: a template stage with no stage file; a stage file whose id is not its name)
- §2 → `tests/unit/stage-files-test.sh` SF7 (the lint: a manifest holding a stage's key)
- §3 → `tests/unit/stage-files-test.sh` SF2 (the code through `runs:`), SF4, SF5 (no stage file; `runs:` naming no plugin), SF6 (a template giving `roles:` refused)
- §4 → `tests/unit/stage-files-test.sh` SF3 (two stages running one plugin, each its own records identity), SF8 (the lens from the stage file)
- §5 → `tests/unit/stage-files-test.sh` SF9 (nothing reads a map element), SF10 (`over:`, `as:`, `persona:` refused); `tests/integration/map-review-lenses-dispatch-test.sh` SPEC-1, SPEC-3 (the map lists the lens stages; each runs as itself); `tests/integration/call-limits-agree-test.sh` CL4 (the map's router reaches each stage it lists)

## Implementation Notes

- A stage's file is found by `zb_stage_file_v` (`ZBUILD_STAGE_FILE`, else `<stages root>/<ZBUILD_CURRENT_STAGE>.yaml`), and its code's folder by `zb_stage_plugin_dir_v`, both read in the shell with no process (`scripts/lib/item-ids.sh`, `core/plugin-registry/manifest-index.sh`; the stages root from `scripts/lib/stages-root.sh`).
- A stage's code that reads its stage file when it is sourced (design's `id_prefix`) is sourced with `ZBUILD_CURRENT_STAGE` set to that stage, as dispatch does.
- `scripts/lib/run-status-text.sh` reads a stage's file only when the engine is beside it: post-run's checkout holds `scripts/lib` alone.
- A test makes its plugins' stage files with `tests/lib/stage-fixtures.sh` (`zb_test_stages`, `zb_test_stage_of`); a test plugin is a stage of its own id, or of a stage name the test gives. No other name stands for a stage.
