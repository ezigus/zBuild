# intake

Intake is the first planning stage of a zBuild run: it takes the goal or GitHub issue a person wrote and turns it into a numbered list of requirements, so every later stage works from the same plain statement of what is wanted.

## How to use

Intake runs as a stage in a template's `flow:`; you do not call it directly. Give the run a goal or an issue number:

```bash
zbuild run --issue 123
```

For an issue run, intake reads the issue text that the `hydrate` stage has already fetched, so `hydrate` must come earlier in the flow. For a goal run, set `ZBUILD_GOAL`:

```bash
ZBUILD_GOAL="add a --json flag to the status command" zbuild run
```

A model call writes the requirement list and a second call checks it. Where a part of the issue can be read two ways, intake records a question instead of guessing.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| tier_default | not set in the manifest |

**Inputs**

- `ZBUILD_GOAL`: the goal text (optional when running an issue).
- `ZBUILD_ISSUE`: the issue number (optional).
- Hydrate's issue-text records, found by content among the earlier stages' outputs.
- `platforms.json` in the state directory, written by platform detection before intake runs.

**Outputs**

- `intake-output.json` in the artifact directory: the stage result, written on every exit path.
- `scope-manifest.md` and `intake.md` in the state directory.
- The requirement list, kept as intake's records. Limits are counted and listed apart from requirements.
- `intake-summary.md`: a pass summary listing each requirement by id with its words.

**Outcomes**

| Outcome | When |
|---|---|
| `pass` | The list was written and checked. |
| `misconfigured` | No goal, an empty goal after sanitization, or no earlier stage read the issue. |
| `broken` | The engine gave no state file, or a write failed. |

A signal received before the result is written is recorded under its own outcome and the stage exits 1. A late signal after a pass leaves the result alone.

## Advanced

_Newcomers can skip this section._

- Intake never asks GitHub for the issue. Hydrate reads it at the start of every run, refuses a closed issue, and fails closed when GitHub does not answer. If no stage read the issue, intake stops as `misconfigured`.
- When a try ends before its check judged the list, intake keeps the last list's `input_fp`, `terms` and `issue_ids` in its result, so an unchanged issue still keeps its list next time. If the try already wrote to the records, the fingerprint is dropped, since it no longer describes them.
- Intake's records are never started again (ADR-077 §1). A failed try leaves them for the next try; a failed write ends intake as `broken`.
- Issue text reaches `jq` on stdin, not as an argument, so very large issues do not hit argument-size limits (#2592, ADR-054).
- The result follows contract 3 (ADR-054): one `outcome` from the engine's closed list, a `reason`, and detail under `data`.
- Limits versus requirements are counted apart (#2550, ADR-069 §2). The pass summary follows ADR-064 §3.
- The prompt is composed and redacted by the engine's router, like every stage's, and the model is chosen from `config/models.json`; intake never names a model.

_See docs/DOC-STYLE.md for the full prose standard._
