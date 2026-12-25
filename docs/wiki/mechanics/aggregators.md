# aggregators

The engine combines the results of a group of stage runs, such as the members of a map, into one summary that names each member that did not pass. It helps anyone running a zBuild flow see which members need attention.

## How to use

There is no command for aggregators: the engine runs them itself. When your template's `flow:` includes a group such as a map, read the group's summary to find the members that did not pass.

## Reference

- **Defined in:** `core/pipeline/verdict.sh`
- **Key behavior:** a map's results are combined into a summary that names each member that did not pass.
- **Result words:** every stage writes one `outcome` from the engine's closed list (result contract 3, ADR-054 §5). The reader turns it into `pass`, `fail`, or `error` (a stage that did not finish, or a result the engine cannot read).
- **Classes:** `verdict_classify` maps `pass` to `pass`, `fail` and `error` to `fail`, and anything else to `unknown`.
- **Indicator:** `verdict_glyph` and `verdict_color` pick the per-stage display.

  | Class | Glyph | Color |
  |---|---|---|
  | pass | ✓ | green |
  | warn | ⚠ | yellow |
  | fail | ✗ | red |
  | unknown | ⚠ | yellow |

- **Reading a result:** the engine reads the manifest's primary output, which is the `outputs[]` entry marked `primary: true`.
- **Contract violations:** at exit code 0, a missing or malformed declared primary output reads as `error` and emits `stage.verdict.contract_violation`. A result without `outcome`, `reason`, or a supported `output` version is also a violation.
- **Exit code:** a non-zero exit code always wins and shows as ✗.

## Advanced

_Newcomers can skip this section._

- The primary output path is expanded with the canonical templating variables, including `${state_dir}`, `${artifact_dir}`, `${stage_io_dir}`, and `${run_id}` (ADR-067 §2). `run_id` is sanitized so a hostile value cannot traverse paths.
- At a non-zero exit code, a dispatch that left no readable result is classified by how the stage died (`core/pipeline/dispatch-rc.sh`).
- Each shell keeps its own parse marks under the run's `runtime/read-marks`. A parse is reused only while its mark is newer than the result file (ADR-065 §5).
- References: ADR-054 (result contract), ADR-065 (process budget), ADR-067 (what a stage is shown), ADR-068 and ADR-077 (verdict table).

_See docs/DOC-STYLE.md for the full prose standard._
