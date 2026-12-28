# intake

Intake is the first planning stage of a zBuild run: it takes in the goal or GitHub issue a person wrote and, for an issue, turns it into a numbered list of requirements. This gives later stages the same plain statement of what is wanted.

## How to use

Intake runs as a stage in a template's `flow:`; you do not call it directly. Give the run an issue number or a goal:

```bash
zbuild run --issue 123
```

For an issue run, intake reads the issue text that the `hydrate` stage has already fetched, so `hydrate` must come earlier in the flow. For a goal run, set `ZBUILD_GOAL`:

```bash
ZBUILD_GOAL="add a --json flag to the status command" zbuild run
```

For an issue, a model call writes the requirement list and a second call checks it. Where a part of the issue can be read two ways, intake records a question instead of guessing. Only an issue has a requirement list.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| tier_default | not set in the manifest |

**Inputs**

- `ZBUILD_GOAL`: the goal text (optional when running an issue).
- `ZBUILD_ISSUE`: the issue number (optional when running a goal).
- Hydrate's issue-text records, found by content among the earlier stages' outputs.
- `platforms.json` in the state directory, written by platform detection before intake runs. If it lists no platform, intake uses `generic`.

**Outputs**

- `intake-output.json` in the artifact directory: the stage result.
- `scope-manifest.md` in the state directory, with one `+ <platform>/` line per platform.
- `intake.md` in the state directory.
- The requirement list, kept as intake's records. Limits are counted and listed apart from requirements.
- `intake-summary.md`: the stage summary. On a pass with a requirement list, it shows each requirement by id with its words.

**Outcomes**

| Outcome | Examples of when |
|---|---|
| `pass` | Intake finished its work. |
| `misconfigured` | No goal or issue, an empty goal after sanitization, or no earlier stage read the issue. |
| `broken` | The engine gave no state file, or a write to the records failed. |

A signal received before the result is written is recorded as the stage's outcome, and the stage exits 1. A late signal after a pass leaves the result alone.

## Advanced

_Newcomers can skip this section._

- Intake never asks GitHub for the issue. Hydrate reads it at the start of every run, refuses a closed issue, and fails closed when GitHub does not answer. If no stage read the issue, intake stops as `misconfigured`.
- In an offline smoke run, a stand-in goal takes the place of the issue. It holds none of the issue's words, so no requirement list is written.
- A result that does not pass carries forward the last list's `input_fp` and `issue_ids`, so an unchanged issue can still keep its list next time. If the try already wrote to the records, the old fingerprint is dropped because it no longer describes them.
- Intake's records are never started again (ADR-077 §1). A failed try leaves them for the next try.
- The result data records the goal's length rather than its text, along with the platform count and, where present, changed requirements and notes.
- Issue text reaches `jq` on stdin, not as an argument, so very large issues do not hit argument-size limits (#2592, ADR-054).
- The result follows contract 3 (ADR-054): one `outcome` from the engine's closed list, a `reason`, and detail under `data`. If the artifact directory is not set or the result cannot be written, intake reports an error.
- Limits and requirements are counted apart (#2550, ADR-069 §2). The pass summary follows ADR-064 §3.
- The prompt is composed and redacted by the engine's router, like every stage's.

_See docs/DOC-STYLE.md for the full prose standard._
