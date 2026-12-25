# design

The design plugin is the zBuild stage that turns an issue into a design: its decisions, its acceptance contract, its steps, and the files its contract wires, so later stages know what to build and how to check it.

## How to use

Design runs as a stage in a template's `flow:`; you do not call it by hand. The engine dispatches it with a state file, and it writes its result into the run's artifact directory.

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
| hooks | `design_stage_run`, `design_stage_cleanup` (a no-op; the engine brackets the hook) |
| requires | none stated in the source given |
| inputs | the state file the engine passes; the scope manifest, found among earlier outputs by what it contains |
| outputs | `design-output.json`, `design-summary.md` |

What `design-output.json` holds:

- The stage's records: its decisions, acceptance contract, steps and wiring. It names no test files.
- One outcome from the engine's closed list, plus a reason.
- `authored_at` and `authored_at_commit`, so a later run that inherits the design can say what moved since.
- `wiring_files`: the files the acceptance contract wires. The list is empty unless the design passes.
- `notes`: notes from design's validation, present only when there are any.

Outcomes when the writing call leaves no reply:

| Cause | Outcome |
|---|---|
| Ran out of time | `timed_out` |
| Ran out of turns | `out_of_turns` |
| Rate-limited | `rate_limited` |
| Any other router failure | the outcome the router's reason maps to, or `unavailable` if it maps to none |
| The call succeeded but left no reply | `unusable`, with reason `no_reply` |

In each case the earlier records stay as they were, a summary is written, and a `plugin.result` event is emitted.

## Advanced

_Newcomers can skip this section._

- One writing call per try (ADR-067 §1): the engine re-runs the stage, never the stage itself. Model selection goes through the router (ADR-027, tier T2).
- Design checks its own records twice: by script (`lib/checks.sh`), then by its validator (`lib/run.sh`).
- Earlier work is found by what it contains, never by which stage made it (#2364, ADR-067 §1). There is no plan stage; design writes the steps (#2445).
- Design's records are the record form of #2678 (ADR-077). It names no test files (#2508, ADR-069 §3). Its open questions are part of those records, and reports read them there (#2680).
- The result is written through the one writer, `stage_result_write` (#2366).
- If the engine dispatches the stage without a state file, it returns 1 without writing `design-output.json`. It writes a summary if `ZBUILD_ARTIFACT_DIR` is set. This is an engine contract violation, not a fault in the change.
- Legacy origin: `pipeline-stages-intake.sh:1004` (`stage_design`).

_See docs/DOC-STYLE.md for the full prose standard._
