# aggregators

When zBuild runs a group of stages, such as a map, anyone following the run needs to know which members did not pass. The engine combines their results into one summary that names each of those members.

## How to use

Aggregators run inside the engine, so there is no command to call them. Declare a group, such as a map, in a template's `flow:` and the engine combines its members' results. To see which members did not pass, read the group's summary.

## Reference

- **Defined in:** `core/pipeline/verdict.sh`
- **Result words:** every stage writes one `outcome` from the engine's closed list (result contract 3, ADR-054 §5). No stage has its own verdict words.
- **Classes:** `verdict_classify` maps `pass` to `pass`, both `fail` and `error` (a stage that did not finish) to `fail`, and anything else to `unknown`.
- **Indicator:** `verdict_glyph` and `verdict_color` pick the per-stage display.

  | Class | Glyph | Color |
  |---|---|---|
  | pass | ✓ | green |
  | warn | ⚠ | yellow |
  | fail | ✗ | red |
  | unknown | ⚠ | yellow |

- **Reading a result:** the engine reads the manifest's primary output, which is the `outputs[]` entry marked `primary: true`.
- **Contract violations:** at exit code 0, a declared primary output that is missing or malformed reads as `error` and emits `stage.verdict.contract_violation`. A result must be one JSON value, carry `outcome` and `reason`, and have an `output` version in range.
- **Exit code:** a non-zero exit code always wins and shows as ✗.

## Advanced

_Newcomers can skip this section._

- The primary output path expands the canonical templating variables, including `${state_dir}`, `${artifact_dir}`, `${stage_io_dir}` and `${run_id}` (ADR-067 §2). `run_id` is sanitized so a hostile value cannot traverse paths.
- When a stage exits non-zero and leaves no readable result, the dispatch exit code fallback classifies how it died.
- Each shell keeps its own parse marks under the run's `runtime/read-marks`. A parse is reused only while its mark is newer than the result file (ADR-065 §5).
- References: ADR-054 (result contract), ADR-067 (what a stage is shown), ADR-065 (process budget), ADR-068 and ADR-077 (verdict table).
- This page covers how member results are read and classified. It does not describe how the group summary is assembled.

_See docs/DOC-STYLE.md for the full prose standard._
