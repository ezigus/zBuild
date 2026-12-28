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
| inputs | the issue's text, its requirement and limit records, the plan's parts and SPECs, the change records, the change (base commit and changed files), and the test verdict |
| outputs | `issue-acceptance-output.json` (result) and `issue-acceptance-summary.md` (report), in the stage's artifact directory |

**What it judges.** One model call each run judges every open requirement and limit, answering in the record reply form:

- `<id>: holds`: the change meets the requirement or keeps the limit.
- A finding with `type: unmet`: a requirement the change does not meet in full.
- A finding with `type: broken-limit`: code the change adds or changes does something a limit forbids.
- A finding with `type: unasked`: a part of the change that neither the issue's text, a requirement record nor the plan's SPECs ask for, to be taken out of the change.
- A finding with `type: question`: issue wording that could be read two ways. It never counts as a verdict, and the requirement still gets a `holds` or a finding.

A change record holds when it is the change that was judged.

Unmet and broken-limit findings name the requirement or limit on an `about:` line and show the evidence on a `quote:` line. A `fix:` line names the kind that must change; without one, the code must change. A quote has the form `<file> | <line>`, with at least three words copied as they are from the file, and it is checked. A `holds` needs no quote.

**Outcome.** The stage fails when any requirement or limit is not met, or a part of the change is unasked. A question alone is not a failure.

**Judging rules.**

- The issue's own words are the standard, not the plan's SPECs. A requirement met only in part is unmet.
- Code that nothing calls, a test put off, or behavior made optional without the issue asking for it does not meet a requirement.
- A requirement includes what its tests must catch. If the tests would not catch a broken change, it is unmet.
- When it cannot tell whether a requirement is met, the requirement is unmet, and the finding says what it cannot tell.
- A failing test it cannot trace to the change within a few reads makes the related requirement unmet.
- It never changes files or suggests code.

**SPEC tags.** Each SPEC in the plan has a tag that says what has been checked:

| Tag | Meaning |
|---|---|
| `code` | Its test failed on the old code and passes now. |
| `no-code` | Nothing checked it mechanically, so the stage judges it and whether its tests would catch it broken. |
| `done` | The plan says the code already does this, so the stage checks the named evidence against the code. |

Doc changes are checked by reading the doc on the branch.

**Placeholder issue.** If the issue fetch fails, intake writes only "GitHub issue #N". A change judged against that placeholder must not read as satisfied.

## Advanced

_Newcomers can skip this section._

- **No requirement records.** The stage judges the change against the issue's text. An unmet issue becomes one finding with no `about:` line, and with nothing to raise the answer is `LOOP_COMPLETE`.
- **Outside assumptions.** A requirement whose change rests on an unhandled outside assumption is unmet. Assumptions about GitHub (that a label, branch or setting exists) can be checked read-only with `zbuild-gh-get <endpoint> [jq-filter]`. The shared outside-assumptions rule (#2584) applies, as it does for design, build and the lenses.
- **Records shown once.** The issue's text, requirement records, plan parts and change records appear under Records, and the stage's own prompt text names none of them (ADR-067 §2).
- **Earlier work by content.** It finds earlier stage output by what it contains, never by naming the stage that made it (`scripts/lib/earlier-output.sh`; ADR-067 §1).
- **Result contract.** Results are written by `stage_result_write` (`scripts/lib/stage-result.sh`, #2366) using contract 3.
- **Routing.** Model choice goes through `core/router` (ADR-003).
- **Finding ids.** An id is the stage's prefix (falling back to `IA`) followed by 3 or 4 capital letters or digits that describe the finding, starting with a letter and with no sequence number.
- **Notes.** What the record take left out or kept unchecked is reported with the verdict.

_See docs/DOC-STYLE.md for the full prose standard._
