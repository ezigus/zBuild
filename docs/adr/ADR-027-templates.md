# ADR-027 — Templates: which stages a run has, in what order

**Status:** Live
**Design:** Templates

A template is data, in `config/templates/`. The engine runs what the template says and knows no stage by name.

## Decision

### §1 — What a template says

- `flow:` — the stages and groups a run has, in order. A group is a loop (`type: cycle`) or a map (`type: map`), declared by name at the top level, with its own `flow:` or `elements:`; groups nest.
- `always_run:` — the stages run on every exit path, after the flow ends.
- Per stage, its limits: `timeout_s` (the whole stage), `retry` (tries are `retry` plus one), `router:` (per-call `timeout_s`, 1 to 3600, and `max_turns`, 0 to 200), `requires`, `blocking`, and how its output is shown (`io:`).
- Per loop: `max_iterations`, required, 1 to 10; `on_max` (`halt` or `continue`) and `stop_run_on_fail`. A loop that includes itself, through a loop inside it, is refused at load, as is a loop name of anything but letters, digits, `-` and `_`, or two loop names that differ only by `-` and `_`. Per map: `max_parallel`, and what it sets for each stage it lists (a lens map's `fail_on`, the severities held against the change); in every shipped template a map's stages fit its own time: `ceil(stages / max_parallel) × per-call limit ≤ timeout_s`.
- For the run: `merge_policy` (`auto`, `auto_unless_flagged` or `manual`; `auto_unless_flagged` when unset, and any other value is refused) and `branch`, the work branch's name.
- Keys that are gone are refused at load, naming the key: a stage's `gate:`, `roles:` and `router.retries`/`router.max_iterations`; a loop's `route_back`, `unowned:`, `feedback:` and its own exit conditions (`exit_when`, `until`, `abort_when`, `plateau`, `divergence`, `velocity_plateau`); a group's `type: parallel`, and a map's `over:`/`as:`.

### §2 — A template names stages, never plugins

Each stage is named once, by its stage file's id (ADR-054 §1). A template that names a stage with no stage file, or a stage twice, is refused at load, before anything runs.

### §3 — Where a template is found

`--template <id>` loads `config/templates/<id>.yaml` from the zBuild install. A repository may replace one with `.zbuild/templates/<id>.yaml`, which must say `extends:` (the shipped template it replaces, or `null`); what it declares replaces the shipped template's, whole, with no deep merge.

### §4 — The shipped templates

- **simple** — builds a change for one issue and opens its pull request: hydrate; a delivery loop of intake, a build-and-test loop (design, test-author, build, test, issue-acceptance) and the eight review lenses run as a map; then pr; release and persist always.
- **deliver** — carries out a building run's hand-off in CI: hydrate, pr; release always.

## Why

The order of the work is a decision about the work, not about the engine: kept as data, it can change without touching code, and every stage's limits sit in one place.

## Enforced by

- §1 → `tests/unit/template-loader-recursive-flow-test.sh`; `tests/unit/core-pipeline-template-cycles-test.sh` (T3b; T4 and bad-max, `max_iterations`; T10–T12, a loop that includes itself, and loop names); `tests/unit/core-pipeline-template-test.sh`; `tests/unit/template-merge-policy-test.sh`; `tests/unit/map-group-budget-test.sh`; `tests/unit/router-claude-flags-test.sh` T7; `tests/unit/stage-files-test.sh` SF6, SF10, SF13; `tests/unit/retired-retry-settings-test.sh`; `tests/unit/no-fault-routing-test.sh`; `tests/unit/engine-keeps-only-stage-outputs-test.sh`; `tests/integration/loop-ends-by-records-test.sh`; `tests/unit/template-always-run-test.sh`; `tests/integration/cycle-orchestrator-nested-cycle-test.sh`
- §2 → `tests/unit/stage-files-test.sh`; `tests/unit/template-resolvability-preflight-test.sh`
- §3 → `tests/unit/template-resolver-search-path-test.sh`; `tests/unit/template-resolver-new-shape-overlay-test.sh`; `tests/integration/template-resolver-extends-test.sh`
- §4 → `tests/unit/template-simple-yaml-test.sh`; `tests/unit/deliver-template-test.sh`
