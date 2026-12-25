# issue-acceptance

issue-acceptance checks whether a finished change does what its GitHub issue asked. It helps maintainers catch work that is incomplete, was never asked for, or is poorly tested.

## How to use

The engine runs it as a stage in a template's `flow:`. Add it after the build and test stages:

```yaml
flow:
  - issue-acceptance
```

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| tier_default | T2 (stated in the plugin header) |
| hooks | see `plugins/agent/issue-acceptance/manifest.yaml` |
| requires | see `plugins/agent/issue-acceptance/manifest.yaml` |
| inputs | the issue, its requirements and limits, the design's requirements, the issue's defined terms (if any), the change (base commit and changed files), and the test verdict |
| outputs | `issue-acceptance-output.json` (result) and `issue-acceptance-summary.md` (report), in the stage's artifact directory |

**What it judges.** One model call each run judges every open requirement and limit, answering in the record reply form:

- `<id>: holds`: the change meets the requirement or keeps the limit.
- A finding with `type: unmet`: a requirement the change does not meet in full.
- A finding with `type: broken-limit`: code the change adds or changes does something a limit forbids.
- A finding with `type: unasked`: a part of the change that no requirement asks for, to be taken out of the change.
- A finding with `type: question`: issue wording that could be read two ways. It never counts as a verdict, and the requirement still gets a `holds` or a finding.

Unmet and broken-limit findings carry `about:` (the requirement's id), `fix:` (one or more of the run's kinds, as its prompt lists them; the code must change if absent) and `quote:` (`<file> | <line>`, copied as it is and checked against the file).

**Outcome.** The stage fails when any requirement or limit is not met, or a part of the change is unasked. A question alone is not a failure. Every exit path writes a contract-3 result.

**Judging rules.**

- The issue's own words are the standard, not the design's SPECs. A requirement met only in part is unmet.
- Code that nothing calls, a test put off, or behavior made optional without the issue asking for it does not meet a requirement.
- When it cannot tell whether a requirement is met, the requirement is unmet, and the finding says what it cannot tell.
- Doc changes and "already done" requirements are checked by reading the branch.
- A failing test it cannot trace to the change within a few reads makes the related requirement unmet.
- It never changes files or suggests code.

**Placeholder issue.** If intake could only write "GitHub issue #N" because the fetch failed, the issue is treated as a placeholder, and a change judged against it must not read as satisfied.

## Advanced

_Newcomers can skip this section._

- **Read-only GitHub checks.** For outside assumptions about GitHub (that a label, branch or setting exists), it can check with `zbuild-gh-get <endpoint> [jq-filter]` rather than guess. The shared outside-assumptions rule (#2584) applies, as it does for design, build and the lenses.
- **No requirements drawn.** When ISSUE REQUIREMENTS is empty, it judges the change against the issue's text. An unmet issue becomes one finding with no `about:` line, and with nothing to raise it answers `LOOP_COMPLETE`.
- **Earlier work by content.** It finds earlier stage output by what it contains, never by naming the stage that made it (`scripts/lib/earlier-output.sh`; ADR-067 §1).
- **Result contract.** Results come from `stage_result_write` (`scripts/lib/stage-result.sh`, #2366) per ADR-054.
- **Routing and redaction.** Model choice goes through `core/router` reading `config/models.json` (ADR-003). Text bound for the model passes through the redaction chokepoint.
- **Finding ids.** Ids use the stage's prefix, falling back to `IA`, plus 3 or 4 capital letters or digits, starting with a letter and containing no sequence number.
- **Notes.** What the record take left out or kept unchecked is appended to the verdict reason.

_See docs/DOC-STYLE.md for the full prose standard._
