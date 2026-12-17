# ADR-078 — Stage files: a stage is told to the engine apart from its code

**Status:** Accepted (2026-12-13); amended 2026-12-17 (#2754: a stage file declares one output of type stage-output.json@1); amended 2026-12-14 (audit D-2: C4 a called plugin is no stage, C5 a map member's log line, C9 no made-up lens stage name); amended 2026-12-13 (#2737: §6, `type: parallel` removed)
**Issue:** none (audit 2026-12-10, the stage-files work, decided with the user 2026-12-13)
**Related:** ADR-001 (plugin contract), ADR-039 (parallel stage groups), ADR-047 (map), ADR-051 (personas), ADR-055 §1 (a stage finds what it needs by content), ADR-077 (records)

## Context

A plugin's manifest held two things: its code (id, kind, hooks, what it requires and provides) and what one stage of the pipeline is (its records prefix, what it takes and sees, its calls, personas, outputs and config). A template reached a stage's code through `roles:` and the manifest's `provides.role`. One plugin could only be one stage: the eight review lenses were one plugin run eight times by a `map` that put each lens's name (`as: ZBUILD_REVIEW_LENS_ID`) into the plugin's output paths, and all eight shared one records identity, so one lens's status counted for all.

## Decision

### §1 — Every stage has a stage file

A stage is told to the engine in `config/stages/<stage>.yaml` (`ZBUILD_STAGES_ROOT` names another folder): its `id`, `runs: <plugin id>`, and the stage keys — `description`, `id_prefix`, `takes`, `records`, `calls`, `personas`, `results`, `outputs`, `config`. The engine reads every stage key from the stage file, never from a plugin manifest. A stage file's `id` is its name. A stage file is held to the checks a manifest's stage keys were (router limits, call tools, personas, a JSON primary output), read with the manifest of the plugin it runs; `runs:` is read one way everywhere.

### §2 — A plugin manifest holds code only

A manifest keeps `id`, `name`, `kind`, `version`, `hooks`, `requires`, `provides` (its `output` version and `events`; #2754), `capabilities`, `state` and `platform`. A manifest of a plugin a stage runs holds no stage key and gives no `provides.role`. What the code can do (`capabilities`) is read from the manifest of the plugin the stage runs. A plugin no stage runs (a backend: a cache, an orchestrator, a persona; a hand-off tool another stage's code calls, `pr-open`) keeps its own settings, its outputs among them: they are another stage's, which no stage may edit.

### §3 — Templates name stages; roles are gone

A template names stages. The engine finds a stage's code through its stage file's `runs:`. A template stage that gives `roles:` is refused, naming the stage. A template names each stage once — in its flow, a map or `always_run` — by a stage name (letters, digits, `-`, `_`); a stage listed twice, or a name that is not one, refuses the template. A stage with no stage file, and a `runs:` naming no plugin, each refuse the dispatch, named, and never fall back to a plugin of the stage's name; an always-run stage that cannot run refuses the run before it starts, since at the run's end nothing would be released or saved.

### §4 — Two stages may run one plugin

Each is its own stage: its own records prefix, records file and identity (`by` is the stage id), outputs and personas. The eight lenses are the stages `lens-security`, `lens-performance`, `lens-red-team`, `lens-correctness`, `lens-tests`, `lens-scope`, `lens-sre` and `lens-rules`, each running `review-lens`; the lens a stage is comes from its stage file's `config.lens`, never from the environment or the stage's name; `config.lens` picks only the lens's charter: the files a lens writes are its stage's, named by the stage.

### §5 — Loop and map are mechanisms, not stages

A `map` lists stage names in `elements:` and runs them at once, each dispatched as itself through its own stage file. `over:`, `as:` and an element's own settings (`persona:`) are refused. What the template sets on a map (`fail_on`, `router`, `io`, `timeout_s`) is set on each stage it lists. In the run's flow a map stands for the stages it lists: the input index, earlier work, who sees and who makes what, the pre-run contract check and the dry-run plan name those stages, never the map. No engine or plugin code reads a map element (`ZBUILD_MAP_ELEMENT`, `ZBUILD_MAP_DIMENSION`, `ZBUILD_REVIEW_LENS_ID`).

### §6 — Stages at once are a map; `type: parallel` is gone

A map is the one way to run stages at once (amended 2026-12-13, #2737; supersedes ADR-039). A template with a `type: parallel` group, at the top level or inside a loop, is refused at load: the error names the group and says a map runs stages at once (`type: map`, `elements:`). Nothing in the engine reads or runs a parallel group. A map's events are named for it — `map.group.start`, `map.group.complete`, `map.member.dispatch.complete` — and a map's entry on the run's log reads `Entering map: <id>`. Each stage a map lists has one line on the run's log when the map ends, in its status row's words: `✓ <stage> — finished`, or `✗ <stage> — <its own word>: <why>`; never its raw result. A map stage's report (its owned and wiring files) is recorded with the run's stage reports, as a loop member's is.

## Consequences

- A new stage is a stage file; a plugin reused as another stage needs no code change.
- A map's outputs are its stages' outputs, each with its own id; the engine no longer puts a map value into a path.
- A stage of one unit (one platform) is called directly, with no orchestrator pool; a stage of more than one unit goes to the pool.
- A run started before this change is not resumed after it: its lens records are by `review-lens-<lens>`, and a lens stage writes as `lens-<lens>`; it is started again.
- `type: parallel` is removed (§6): a map does the same.

## Amendment 2026-12-14 (audit D-2: C4, C5, C9)

- **A plugin another stage's code calls is no stage** (C4): it has no stage file, and its manifest holds its outputs (`deploy-release`, as `pr-open`).
- **A map member's line on the run's log follows the one failed rule** (C5): `✓ <member> — finished`, or `✗ <member> — failed — <why>` when something open waits on it (`zb_stage_failed`).
- **A lens with no stage file has no stage name** (C9): none is made up from the lens's name; it reviews nothing and says so.

## Amendment 2026-12-17 (#2754) — one output file per stage

A stage file declares its verdict and its records as one output, its primary: `<stage>_output`, path `${artifact_dir}/<stage>-output.json`, type `stage-output.json@1` (ADR-054 §5, ADR-077, amended). A stage file that creates records and whose primary output is not of that type is refused, naming the stage file; so is an output of the gone types `result.json@2` or `records.json@2`, and a `stage-output.json@1` output at any other path (`zb_manifest_records_check`, `scripts/lib/manifest-records.sh`). Only a stage's primary output may be of that type (`scripts/lib/lint-output-types.sh`).

## Enforced by
- Amendment 2026-12-17 (#2754: one output file per stage) → `tests/unit/stage-output-file-test.sh` SO4 (a stage file splitting its verdict and records refused; an output of a gone type, `records.json@2` or `result.json@2`, refused beside the one file; the one output accepted); `tests/unit/manifest-records-test.sh` M2 (a stage-output.json@1 output at another path refused; a stage file's named by another stage's name refused); `tests/unit/output-format-test.sh` OF6 (only a primary is of that type); `tests/unit/core-contract-version-test.sh` TC-8 (§2: `provides.output` 1, another refused at load)
- Amendment 2026-12-14 (audit D-2) → `tests/unit/stage-files-test.sh` SF16 (a called plugin has no stage file; its manifest holds its outputs); `tests/integration/map-members-reported-test.sh` MR9 (a member something waits on is failed on the log); `plugins/agent/review-lens/tests/review-lens-test.sh` #1140-7 (no lens-<lens> made up)
- §1 → `tests/unit/stage-files-test.sh` SF1 (a stage's file by its name), SF7 (the lint: a template stage with no stage file, a map's and an always-run one too; a stage file whose id is not its name; one a manifest's checks refuse; a `runs:` the engine cannot read)
- §2 → `tests/unit/stage-files-test.sh` SF7 (the lint: a manifest holding a stage's key or giving a role); `tests/unit/stage-prompt-contract-test.sh` R2 (what the code may do, from its manifest, given its stage file); `tests/unit/lifecycle-testfile-deny-role-test.sh` SPEC-3 (a plugin's outputs no stage runs are denied to the stages)
- §3 → `tests/unit/stage-files-test.sh` SF2 (the code through `runs:`), SF4, SF5 (no stage file; `runs:` naming no plugin), SF6 (a template giving `roles:` refused), SF11 (each stage once, by a stage name); `tests/unit/template-always-run-test.sh` SPEC-4 (an always-run stage with no stage file refuses the run before it starts); `tests/unit/template-resolvability-preflight-test.sh` SPEC-8 (no fallback to a plugin of the stage's name); `tests/integration/core-pipeline-runner-test.sh` Test 9 (a stage that cannot run, or a map listing one, ends the run saying why)
- §4 → `tests/unit/stage-files-test.sh` SF3 (two stages running one plugin, each its own records identity), SF8 (the lens from the stage file; its files its stage's)
- §5 → `tests/unit/stage-files-test.sh` SF9 (nothing reads a map element), SF10 (`over:`, `as:`, `persona:` refused), SF12 (a map's `fail_on`, `io` and time limit reach each stage it lists); `tests/integration/map-review-lenses-dispatch-test.sh` SPEC-1, SPEC-3 (the map lists the lens stages; each runs as itself); `tests/integration/call-limits-agree-test.sh` CL4 (the map's router reaches each stage it lists); `tests/unit/runner-unit-test.sh` Section 11b (the dry-run plan and the contract check see a map's stages)
- §6 → `tests/unit/stage-files-test.sh` SF13 (a `type: parallel` group refused, named, at the top level and in a loop), SF15 (no engine line names a parallel group's type, dispatch, settings or events); `tests/integration/map-members-reported-test.sh` MR8 (a map stage's report reaches the run's stage reports, as a loop member's does); `tests/integration/map-members-reported-test.sh` MR7 (a map's events and its entry line named for the map), SPEC-9 (one line per stage on the run's log, no raw result); `tests/integration/cycle-map-member-test.sh` SPEC-11, SPEC-12 (a map in a loop recorded in the run's state)

## Implementation Notes

- A stage's file is found by `zb_stage_file_v` (`ZBUILD_STAGE_FILE`, else `<stages root>/<ZBUILD_CURRENT_STAGE>.yaml`), and its code's folder by `zb_stage_plugin_dir_v`, both read in the shell with no process (`scripts/lib/item-ids.sh`, `core/plugin-registry/manifest-index.sh`; the stages root from `scripts/lib/stages-root.sh`).
- A stage's code that reads its stage file when it is sourced (design's `id_prefix`) is sourced with `ZBUILD_CURRENT_STAGE` set to that stage, as dispatch does.
- `scripts/lib/run-status-text.sh` reads a stage's file only when the engine is beside it: post-run's checkout holds `scripts/lib` alone.
- A test makes its plugins' stage files with `tests/lib/stage-fixtures.sh` (`zb_test_stages`, `zb_test_stage_of`); a test plugin is a stage of its own id, or of a stage name the test gives. No other name stands for a stage.
