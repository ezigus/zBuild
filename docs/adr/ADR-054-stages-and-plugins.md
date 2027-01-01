# ADR-054 — Stages and plugins: what a job is, and the code it runs

**Status:** Live
**Design:** Stages; Plugins

A stage is one job in a run, declared as data. A plugin is the code a stage runs. The engine reads stage files without running anything, so it knows how to run each stage and what to expect from it, and it names no stage in its own code.

## Decision

### §1 — Every stage has a stage file

A stage is declared in `config/stages/<stage>.yaml`, which holds:

- `id` and `id_prefix` (two letters, unique in the run);
- `runs:`, the plugin whose code it runs;
- `description:`, one line saying what the stage does;
- its model `calls`, each with its tools and its persona, and its tier and limits;
- its `outputs`;
- `records:` — the kinds it `creates`, `answers` (owes a status on) and `sees` (only reads; ADR-077 §6), and of those it answers, the ones whose status its own code states (`states_itself`), the types it declares with their fields, the words it uses, `stops_run`, and `checks_every_finding` (its check judges every not-required answer to a finding of its own; ADR-068 §4);
- its readers, and `holds:`, the hold that judges each call's reply after the shared take (ADR-067 §5): the one place a stage's hold is named; its code takes each call's hold from it, and names none itself.

The engine identifies a stage by its stage file everywhere: records, statuses, routing, outputs. A stage file that does not load, or names a plugin that does not exist, refuses the run before anything starts. So does the contract check, on every run: each output id is claimed by one stage, each output has a versioned type and a known format, each stage declares exactly one summary output, and no stage declares `inputs:`.

At dispatch the engine exports the stage's identity to its plugin as `local -x`: `ZBUILD_CURRENT_STAGE`, `ZBUILD_PLUGIN`, `ZBUILD_PLUGIN_KIND`, `ZBUILD_PLUGIN_DIR` and `ZBUILD_UNIT` (the stage, with a map element's name). Two units with one name never start together (`strategy.unit_name_conflict`).

### §2 — A plugin is code only

A plugin lives in `plugins/<kind>/<plugin>/` with a code manifest, `manifest.yaml`, that says:

- `kind`: `agent` (its stages call a model through the router; it requires `router`), `tool` (no model call, tier T0), `persona` (data only, no hooks), `claim-coordinator`, `orchestrator` or `daemon`. A plugin is `agent` exactly when it requires the router;
- `hooks`: `run`, always; `cleanup`, only when it holds something to free. A missing `cleanup` hook is no error (`plugin.cleanup.absent`, 0); any other missing hook is refused (`plugin.<hook>.refused`, 1);
- `requires.core`, from a closed list: `router`, `redaction`, `event-bus`, `state`; a `kind: agent` plugin without `redaction` is refused;
- `provides.output: 1` (it writes the one output file) and `provides.events` (the events it emits);
- `capabilities`: what the engine does for it or allows it (for example `writes_repository`).

Events are owned by namespace (an event's first part):

- **Engine** (`config/event-schema.json`): `pipeline.*`, `stage.*`, `stage_io.*`, `plugin.*`, `cycle.*`, `router.*`, `loop.*`, `state.*`, `registry.*`, `map.*`, `redaction.*`, `template.*`, `strategy.*`, `artifact.*`, `model.*`, `cost.*`, and the contract layers' `orch.*`, `memory.*`, `backend.*`, `detection.*`, `llm.*`, `selfhost.*`.
- **Plugin** (its `provides.events`): every other namespace, each owned by the one plugin that emits it.

A plugin a stage runs keeps no stage information in its manifest; a lint refuses it. Several stages may run one plugin: the eight lens stages run review-lens.

A stage's plugin is checked against `plugins.lock` at dispatch, before it is sourced: a changed plugin emits `plugin.tamper.detected` and warns, and `ZBUILD_STRICT_PLUGIN_LOCK=1` refuses it; a plugin with no lock entry, or no lockfile, passes. Backends and the CLI load plugins without this check. `config/plugins.disabled` leaves plugins out of a run. An event of a type the schema does not know is logged and never blocks.

### §3 — Every stage does the same four things each try

1. Reads what it is given: its own open records and the answers to them first.
2. Does its job, with its model through the router, with tools, or both.
3. Writes what it found as records, through the record library (ADR-077).
4. Writes its one output file, `<stage>-output.json`, on every exit path, verdict first and records after, and exits 0 or 1.

A stage has two kinds of step: a **maker** (a model step that creates and changes the stage's own records, and never closes a finding) and a **check** (a model call or a script that finds problems and states its status). Only a check of the raising stage closes a finding.

### §4 — Exit codes are 0 and 1, everywhere

`0` means the output file is written; read it. `1` means the stage failed; read the output file if present, and a stage that left none is `broken`. `0` with a missing or unreadable output is a failure, not a warning. Everything else a stage has to say is in its output file. The engine's own paths use 0 and 1 too; nothing reads meaning from any other number, except the record library's own codes (ADR-077 §8). A result older than the stage's latest dispatch is read as absent.

### §5 — The output file

`<stage>-output.json` (type `stage-output.json@1`) holds `output: 1`, one `outcome`, a `reason` a person can read, `data`, then the stage's records and answers (ADR-077 §1). `outcome` is one word from the engine's closed list: `pass` or `fail` when the stage finished and judged its work, otherwise how it failed to finish — `unusable`, `timed_out`, `out_of_turns`, `interrupted`, `throttled`, `rate_limited`, `unavailable`, `misconfigured` or `broken`. A word off the list is a failure. A write of the output file that fails leaves no output, never half of one; every write piped into `atomic_write` checks it, and a lint refuses one that does not. After a 0 exit every declared required output but the records file exists, is not empty and meets its standard (the standards are data, `config/output-types.json`, checked by a lint), or the engine emits `plugin.artifact.*` and `plugin.contract.violated` and the try is `broken`; an output that is not the stage's primary one may be empty under `capabilities.empty_diff_legitimate`. The records file is checked as ADR-077 §8 says. A stage whose own output says it did not finish (`timed_out`, `out_of_turns`, `interrupted`) is not checked: its word stands and it is retried. The engine never reads `outcome` to decide what runs next (ADR-021 §3); it is shown to people and drives retries of a try that did not finish.

### §6 — Text that can be large reaches a program through a file or stdin

Never through a command-line argument.

### §7 — Stopping and freeing

- At dispatch the engine records the stage's process group; freeing a stage reads that record, not a status map, and stops the whole group. A spawn whose whole tree must die owns its own group.
- A signal stops the running stage: the engine sends TERM, waits a grace, then KILL. A stop does not `wait` on a child it has just stopped, except the model call's own handler, which waits for the call's leader and then kills its group; a signal that arrives while a handler runs is ignored, not handled inside it. A stage records being stopped only through `scripts/lib/stage-signal.sh`; a lint refuses a raw TERM or INT trap in `plugins/`.
- `release` (the teardown plugin) frees every live resource the run's stages hold, on every exit path. `zbuild clean` runs the same code; `zbuild clean --purge` also deletes the saved outputs, and is the only path that does. `zbuild clean --dry-run` deletes nothing, `--purge` included, and `zbuild cleanup` given a category cleans only the categories named.
- A plugin declares a `cleanup` hook only when it holds something the engine cannot free by the process group.
- `zbuild cleanup --pgroups` kills a recorded group only when its leader's start time matches the record; otherwise it skips it and names it.

### §8 — Personas

A persona is a `kind: persona` plugin: a role and how it thinks, never a job. A stage file names a persona per model call. The router gives the persona to a provider that runs the call as an agent; for one that cannot, the engine puts `## Who you are` and the persona's perspective before the prompt. No stage frames a persona in its own text. A persona is resolved from `ZBUILD_<STAGE>_PERSONA`, then the template's persona for the stage (its main call only), then the stage file's call, then the template's default. The repository's `.zbuild/plugins/persona/` overrides the installed one, and the start-up check refuses a persona the template, a stage file or a stage's `ZBUILD_<STAGE>_PERSONA` names that is found in neither.

## Why

A job told apart from its code lets one plugin serve several stages, lets the engine know every stage's shape before it runs, and keeps stage names out of the engine.

## Enforced by

- §1 → `tests/unit/stage-files-test.sh`; `tests/unit/call-types-every-stage-test.sh` CT4, CT6; `tests/unit/manifest-records-test.sh` M6; `tests/unit/template-resolvability-preflight-test.sh`; `tests/integration/contract-checks-always-on-test.sh`; `tests/unit/summary-mandatory-test.sh`; `tests/unit/contract-validator-output-uniqueness-test.sh`; `tests/unit/core-pipeline-contract-validator-test.sh`; `tests/unit/dispatch-identity-test.sh`; `tests/unit/unit-name-test.sh`; `tests/unit/not-required-answer-test.sh` NR15
- §2 → `tests/unit/plugin-manifests-test.sh` K1, K2, K3; `tests/unit/plugin-hook-contract-test.sh`; `tests/unit/event-schema-emitted-coverage-test.sh`; `tests/unit/requires-core-resolution-test.sh`; `tests/integration/core-plugin-registry-test.sh`; `tests/unit/core-event-bus-test.sh`
- §3 → `tests/unit/stage-output-file-test.sh`; `tests/unit/manifest-records-test.sh`
- §4 → `tests/unit/dispatch-rc-guard-test.sh`; `tests/unit/stage-output-file-test.sh` SO7b; `tests/unit/record-file-test.sh`
- §5 → `tests/unit/result-outcome-test.sh`; `tests/unit/core-contract-version-test.sh`; `tests/unit/test-plugin-result-write-fallback-test.sh`; `tests/unit/lifecycle-required-output-test.sh`; `tests/integration/artifact-contract-test.sh`; `tests/unit/unfinished-stage-output-check-test.sh`; `tests/unit/output-format-test.sh`; `tests/unit/lint-multiline-test.sh`
- §6 → `tests/unit/large-text-not-argv-test.sh`
- §7 → `tests/unit/pgid-sweep-test.sh`; `tests/integration/route-fast-abort-test.sh`; `tests/integration/teardown-pgroup-kill-test.sh`; `tests/integration/cleanup-release-test.sh`; `tests/integration/zbuild-clean-purge-not-in-run-test.sh`; `tests/integration/teardown-repeat-signal-test.sh`; `tests/unit/stage-signal-test.sh`; `tests/unit/teardown-purge-scratch-test.sh` [ADR-054 §7]; `tests/integration/cleanup-cli-e2e-test.sh` [PG1]
- §8 → `tests/unit/persona-resolver-test.sh`; `tests/unit/manifest-call-persona-test.sh`; `tests/unit/persona-agent-delivery-test.sh`; `tests/unit/persona-kind-validation-test.sh`
