# issue-acceptance

issue-acceptance is a T2 agent plugin that checks whether a finished change does what its GitHub issue asked, for maintainers who want the pipeline to catch work that is incomplete, unasked-for, or untested.

## How to use

The engine runs it as a stage in a template's `flow:`; there is no standalone command. Add it after the build and test stages:

```yaml
flow:
  - issue-acceptance
```

It reads the issue, the requirements and limits drawn from it, the design's requirements, the change (the branch's base commit and the files it changed), and the test verdict. It writes `issue-acceptance-output.json` (the result) and `issue-acceptance-summary.md` (a report) into the stage's artifact directory.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| tier_default | T2 (set in the plugin header; the manifest field is empty) |
| summary / usage | not set in the manifest |

**What it judges.** One model call each run judges every open requirement and limit, answering in the record reply form:

- `<id>: holds` — the change meets the requirement or keeps the limit.
- A finding with `type: unmet` — a requirement the change does not meet in full.
- A finding with `type: broken-limit` — code the change adds or changes does something a limit forbids.
- A finding with `type: unasked` — a part of the change that no requirement asks for; it is taken out of the change.
- A finding with `type: question` — issue wording that could be read two ways. It never counts as a verdict, and the requirement still gets a `holds` or a finding.

Unmet and broken-limit findings carry `about:` (the requirement's id), `fix:` (`change`, `test` or `design-part`; the code must change if absent) and `quote:` (`<file> | <line>`, copied as it is and checked against the file).

**Outcome.** The stage fails when any requirement or limit is not met, or a part of the change is unasked. A question alone is not a failure. Every exit path writes a contract-3 result.

**Judging rules.**
- The issue's own words are the standard, not the SPECs; a requirement met only in part is unmet.
- Code that nothing calls, a test put off, or behavior made optional does not meet a requirement.
- When it cannot tell whether a requirement is met, it is unmet, and the finding says what it cannot tell.
- Doc changes and "already done" requirements are checked by reading the branch, since no test covers them.
- A failing test it cannot trace to the change within a few reads makes the related requirement unmet.
- It never changes files or suggests code.

**Placeholder issue.** If intake could only write "GitHub issue #N" because the fetch failed, the issue is treated as empty and cannot count as satisfied.

## Advanced

_Newcomers can skip this section._

- **Read-only GitHub checks.** For outside assumptions about GitHub (that a label, branch or setting exists), it may check with `zbuild-gh-get <endpoint> [jq-filter]` rather than guess. The shared outside-assumptions rule (#2584) applies, as it does for design, build and the lenses.
- **No requirements drawn.** When ISSUE REQUIREMENTS is empty, it judges the change against the issue's text; an unmet issue becomes one finding with no `about:` line, and with nothing to raise it answers `LOOP_COMPLETE`.
- **Earlier work by content.** It finds earlier stage output by what it contains, never by naming the stage that made it (`scripts/lib/earlier-output.sh`; ADR-067 §1).
- **Result contract.** Results come from `stage_result_write` (`scripts/lib/stage-result.sh`, #2366) per ADR-054.
- **Routing and redaction.** Model choice goes through `core/router` reading `config/models.json` (ADR-003). Text bound for the model passes through the redaction chokepoint.
- **Finding ids.** Ids use the stage's prefix, falling back to `IA`, plus 3 or 4 letters or digits with no number.
- **Notes.** What the record take left out or left unchecked is appended to the verdict reason.

_See docs/DOC-STYLE.md for the full prose standard._
