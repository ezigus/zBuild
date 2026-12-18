# scope-governance

Scope governance decides which files a stage may read, which security-sensitive paths stay off limits, and which test folders the build stage may not change. It is for anyone running or extending a zBuild pipeline who wants to know why a stage was refused access to a path.

## How to use

There is no command to run. The engine applies scope governance on its own during every pipeline run, so you only configure what it protects.

- To change which test folders build may not touch, edit `.zbuild/test-paths.txt` (ADR-069 §4).
- To check that a pipeline's stages are well-formed before anything runs, start the pipeline normally. The pre-flight validator halts it before the first stage if a manifest breaks the contract.

## Reference

- **Summary:** read scope, the security floor, and the test folders build may not change (ADR-069).
- **Defined in:** `core/pipeline/contract-validator.sh`.
- **Test folders:** listed in `.zbuild/test-paths.txt`. Build may not change anything under them.
- **Pre-flight contract checks** (the behavior of the defined-in file):
  - Each output `id` is claimed by exactly one stage (`OUTPUT_DUP`).
  - Each output `type:` carries an `@version` (`TYPE_UNVERSIONED`).
  - Each output declares a `format:` from the closed set the engine implements (`FORMAT_MISSING`, `FORMAT_UNKNOWN`).
  - Each stage declares exactly one summary output (`SUMMARY_MISSING`, `SUMMARY_DUP`).
  - A manifest may not carry an `inputs:` block (`INPUTS_RETIRED`).
- **Failure behavior:** the check is always on, with no switch. A violation returns 1, emits `pipeline.preflight.fail`, writes a state stub with `status: preflight_failed`, and stops the run before any stage starts.

## Advanced

_Newcomers can skip this section._

- The scope rules come from ADR-069. The contract checks come from ADR-077 (output uniqueness, §D), ADR-067 (§1 stage inputs, §8 one summary per stage) and ADR-054 (stage manifests).
- Stages are resolved from their own manifest file, as dispatch reads it, never by plugin name. A stage with no manifest is skipped by the validator, and the runner's own fail-closed "no plugin registered" path handles it.
- The validator walks the resolved flow against the configured plugins root. That lets it catch a stage authored outside this repository, which a lint over `plugins/` cannot see.
- Violations are reported in a stable order: by template position, then by id within the stage.

_See docs/DOC-STYLE.md for the full prose standard._
