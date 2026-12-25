# design

The design plugin is the zBuild stage that turns an issue into a design for anyone building with zBuild. The design records its decisions, acceptance contract, steps and wired files, so later stages know what to build and how to check it.

## How to use

Design runs as a stage in a template's `flow:`, so you do not call it by hand. The engine dispatches it with a state file, and it writes its result into the run's artifact directory.

```yaml
flow:
  - design
```

When it finishes, read the result at `state/artifacts/design-output.json` and the plain-words report at `state/artifacts/design-summary.md`.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| tier_default | not set in the source given |
| hooks | `design_stage_run`, `design_stage_cleanup` (a no-op, as the engine brackets the hook) |
| requires | none stated in the source given |
| inputs | the state file the engine passes, and the scope manifest, found among earlier outputs by what it contains |
| outputs | `design-output.json`, `design-summary.md` |

What `design-output.json` holds:

- The stage's records: its decisions, acceptance contract, steps and wiring. It names no test files.
- One outcome from the engine's closed list, plus a reason.
- `authored_at` and `authored_at_commit`, so a later run that inherits the design can say what moved since.
- `wiring_files`: the files the acceptance contract wires. The list is empty unless the design passes.
- `notes`: notes from the design's validator, present only when there are any.

Outcomes when the writing call leaves no reply:

| Cause | Outcome | Reason |
|---|---|---|
| The call succeeded but left no reply | `unusable` | `no_reply` |
| The router call failed | the outcome the router maps to the failure, such as `timed_out`, `out_of_turns` or `rate_limited` | the router's reason, or `router_rc_nonzero` if it gives none |
| The router call failed and its reason maps to no outcome | `unavailable` | as above |

In each of these cases, design's records stay as they were, a summary is written, and a `plugin.result` event is emitted.

## Advanced

_Newcomers can skip this section._

- Design makes one writing call per try (ADR-067 §1): the engine re-runs the stage, never the stage itself. The stage is tier T2 (ADR-027), and model selection goes through the router.
- Design checks its own records by script and then with its validator.
- Earlier work is found by what it contains, never by which stage made it (#2364, ADR-067 §1). There is no plan stage, so design writes the steps (#2445).
- Design keeps its output as records (#2678, ADR-077). It names no test files (#2508, ADR-069 §3).
- Its open questions are part of its records, and every report reads them from there (#2680).
- Results are written through the shared writer, `stage_result_write` (#2366).
- If the engine dispatches the stage without a state file, it returns 1 without writing `design-output.json`. It writes a summary if `ZBUILD_ARTIFACT_DIR` is set. This is an engine contract violation, not a fault in the change.
- Legacy origin: `pipeline-stages-intake.sh:1004` (`stage_design`).

_See docs/DOC-STYLE.md for the full prose standard._
