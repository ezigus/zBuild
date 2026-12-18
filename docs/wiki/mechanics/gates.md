# gates

Gates decide whether a pipeline stage counts as passed or failed, based on the verdict the stage writes in its result, so a run stops or carries on according to what each stage actually reported.

## How to use

Gates need no setup: the engine applies them to every stage. A stage reports its outcome in its result file (`outcome` and `reason`, result contract 3), and the engine turns that into a pass or fail indicator on the stage line.

To see how a result is read, source the library and classify a verdict:

```bash
source core/pipeline/verdict.sh
verdict_classify pass    # → pass
verdict_classify error   # → fail
verdict_glyph fail       # → ✗
```

## Reference

Defined in `core/pipeline/verdict.sh`.

| Raw outcome | Class | Glyph | Color |
|---|---|---|---|
| `pass` | pass | ✓ | green |
| `fail`, `error` | fail | ✗ | red |
| anything else | unknown | ⚠ | yellow |

Key behaviors:

- A non-zero exit code (`rc != 0`) always shows as red ✗, whatever the result says.
- A missing or malformed result on a stage's declared primary output is an `error` (red ✗), and the engine emits `stage.verdict.contract_violation`.
- A result must be one JSON value with a non-empty `outcome` and `reason`, and an `output` version within the engine's supported range. Anything else is a contract violation.
- Primary output: the first `outputs[]` entry in the plugin's manifest marked `primary: true`. Its `path:` may use `${state_dir}`, `${artifact_dir}`, `${artifacts_dir}`, `${stage_io_dir}` and `${run_id}`. Relative paths are anchored under the state directory.
- Public functions: `runner_read_stage_verdict <state_dir> <manifest_path> <stage> <rc>`, `verdict_classify`, `verdict_glyph`, `verdict_color`.
- Colors are empty when `NO_COLOR` is set.

## Advanced

_Newcomers can skip this section._

- The verdict table is pinned by ADR-068 and the ADR-077 amendment. Every stage writes one outcome from the engine's closed list (ADR-054 §5); no stage has its own verdict words, so `verdict_classify` knows only `pass`, `fail` and `error`.
- `runner_read_stage_verdict` passes `error` through unclassified (#550) so the cycle's blocked predicate can tell a stage that did not finish from a generic `fail`.
- The result is parsed once per shell by `_verdict_parse_result_v` and reused until the file is rewritten, using marks under the run's `runtime/read-marks` (ADR-065 §5). This keeps the per-stage process cost down.
- Dispositions are validated against the closed set in `core/pipeline/disposition.sh`. A dispatch that left no readable result is classified by `core/pipeline/dispatch-rc.sh`.
- `_verdict_resolve_path` is the engine's single path-interpolation helper (ADR-067 §2); `stage-prompt.sh` and `input-resolve.sh` delegate to it.
- A result counts only when its stage's latest run wrote it (`stage_result_is_current`, ADR-067 §1).

_See docs/DOC-STYLE.md for the full prose standard._
