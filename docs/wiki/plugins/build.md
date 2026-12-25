# build

The build plugin is the zBuild stage that writes the code for people using zBuild to turn a design into a committed change. On each try it makes one model call that carries out the design's steps and answers any findings meant for build, then commits the result.

## How to use

Build is a pipeline stage that the engine dispatches, so you do not call it directly. Add it to a template's `flow:` after design (and after test authoring, where the template has it):

```yaml
flow:
  - design
  - build
```

The engine sets `ZBUILD_STAGE_INPUTS` (the index of earlier stages' outputs) and runs `build_stage_run`, passing the state file as its second argument. Build finds the design's work steps by what they contain, not by naming the design stage.

A try can produce:

- a commit holding the change,
- `diff.patch`, the working tree's diff, for people to read (nothing applies it),
- `build-output.json`, a contract-3 result with one outcome from the engine's list,
- `build-summary.md`, a plain-words summary of what changed, or that no file did.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| tier_default | not set; the tier is resolved by `resolve_tier build` through the router (`config/models.json`) |
| summary | not set |
| usage | not set |
| hooks | see `plugins/agent/build/manifest.yaml` |
| requires | see `plugins/agent/build/manifest.yaml` |

Inputs and outputs:

- **Inputs:** the engine's input index (`ZBUILD_STAGE_INPUTS`), the design's step records (optional), the repository's guidance for build, and the `ZBUILD_*` variables set at dispatch (such as `ZBUILD_ARTIFACT_DIR`, `ZBUILD_REPO_ROOT`, `ZBUILD_CYCLE_ITER` and `ZBUILD_STAGE_SCRATCH`).
- **Outputs:** `build-output.json`, `build-summary.md`, `build-prompt.txt`, `diff.patch`, and the model's records (`build-reply.txt`).

Early failure paths (both exit 1):

| Condition | Outcome | Reason | Result written |
|---|---|---|---|
| No state file given | `broken` | `missing_state_file` | only if `ZBUILD_ARTIFACT_DIR` is set |
| `ZBUILD_STAGE_INPUTS` unset or empty | `broken` | `missing_stage_inputs` | yes |

A try cut off at its time limit says so in its summary ("ran out of time; changed … so far").

## Advanced

_Newcomers can skip this section._

- **Prompt:** built from the design's steps (numbered as design numbers them, e.g. 1, 2.1, 2.2), the loop instructions and build's record instructions, then composed with the engine's blocks by `stage_prompt_compose_parts` (ADR-067 §2). Earlier stages' output reaches it under Previous work.
- **One call per try:** build makes a single model call per try (#2439).
- **Inputs by content:** the work plan is found by `earlier_work_plan` in `scripts/lib/earlier-output.sh`; a stage never names another stage's output (ADR-067 §1). Build has no file list (#2508).
- **Result contract:** results are written through `stage_result_write` (ADR-054 §4). When there is no state file and `ZBUILD_ARTIFACT_DIR` is unset, there is nowhere to write one.
- **Records:** build asks the model for one change record per design step and one answer per finding meant for build (#2565, #2678).
- **Secrets:** build scans its own change for secrets using `scripts/lib/secret-patterns.sh` (#2371).
- **Model selection:** goes through `resolve_tier` and `config/models.json`; no model is named in code (ADR-003).
- **Structure:** the plugin is split into `lib/` modules (context, diff, prompt, scope, commit, summary, round, steps, steps-trace, secrets) per #1533.
- **Redaction:** LLM-bound text passes through `core/redaction/apply_scope_redaction`.

_See docs/DOC-STYLE.md for the full prose standard._
