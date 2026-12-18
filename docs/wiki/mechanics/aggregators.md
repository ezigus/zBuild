# aggregators

The engine combines a group of stage results, such as a map's members, into one summary that names each member that did not pass.

## How to use

Aggregators run inside the engine; you do not call them. Declare a group (a map or a cycle) in a template's `flow:` and the engine reads each member's result and builds the summary. To see which members did not pass, read the summary the group writes.

## Reference

- **Defined in:** `core/pipeline/verdict.sh`
- **Result words:** every stage writes one `outcome` from the engine's closed list (result contract 3, ADR-054 §5). The reader turns it into one of `pass`, `fail`, or `error` (a stage that did not finish). No stage has its own verdict words.
- **Classes:** `verdict_classify` maps a raw outcome to `pass`, `fail`, or `unknown`.
- **Indicator:** `verdict_glyph` and `verdict_color` pick the per-stage display.

  | Class | Glyph | Color |
  |---|---|---|
  | pass | ✓ | green |
  | fail | ✗ | red |
  | unknown | ⚠ | yellow |

- **Reading a result:** the engine reads the manifest's primary output (the `outputs[]` entry marked `primary: true`) once per stage and shares the parse with its other readers.
- **Contract violations:** a result that is missing, not one JSON value, lacks `outcome` or `reason`, or has no `output` version in range reads as `error` and emits `stage.verdict.contract_violation`.
- **Exit code:** a non-zero exit code always wins and shows as ✗.

## Advanced

_Newcomers can skip this section._

- The primary output path is expanded with the canonical templating variables (`${state_dir}`, `${artifact_dir}`, `${stage_io_dir}`, `${run_id}`; ADR-067 §2). `run_id` is sanitized so a hostile value cannot traverse paths.
- A dispatch that left no readable result is a structural failure at exit code 0. At a non-zero exit code the dispatch-rc reader classifies how the stage died.
- Each shell keeps its own parse marks under the run's `runtime/read-marks`. A parse is reused only while its mark is newer than the result file (ADR-065 §5).
- References: ADR-054 (result contract), ADR-067 (what a stage is shown), ADR-065 (process budget), ADR-068 and ADR-077 (verdict table).
- The source shown to me was truncated at 12,000 bytes, so the group-summary logic that names failing members was not visible. This page describes only the verdict reading in the visible part; check the summary behavior against the full `core/pipeline/verdict.sh`.

_See docs/DOC-STYLE.md for the full prose standard._
