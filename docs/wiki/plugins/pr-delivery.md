# pr-delivery

pr-delivery is the final stage of a zBuild run, for anyone who wants a finished change delivered to GitHub. It merges the change when the merge policy and the engine allow it, and otherwise opens a pull request for a person to review.

## How to use

The plugin runs as the `pr` stage. Place it in a template's `flow:` after the stages that build and test the change:

```yaml
flow:
  - pr
```

The stage makes no model call. It reads the merge policy from `_TPL_MERGE_POLICY`, which comes from the template and defaults to `auto_unless_flagged`.

To try a run without touching GitHub, set `ZBUILD_DRY_RUN=1`. The stage then writes a placeholder pull request address and calls no `gh` command.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| stage | `pr` |
| tier_default | none (no model call) |
| run hook | `pr_stage_run` |
| cleanup hook | none, because it holds nothing open |

**Merge policy:**

| Policy | When the stage takes the merge route |
|---|---|
| `auto` | Every loop that ran passed. |
| `auto_unless_flagged` | Every loop that ran passed, and every stage this stage requires passed. |
| Any other value | Never. It opens a pull request. |

The review is advisory and never blocks delivery. A review report that needs attention stops an automatic merge under `auto_unless_flagged`, and the change is still delivered as a pull request. If the merge code finds that the run did not pass, it opens a pull request instead of merging.

**Engine inputs** (set at dispatch):

| Variable | Meaning |
|---|---|
| `ZBUILD_RUN_LOOPS_PASSED` | `yes` when every loop that ran passed. Anything else is not a pass. |
| `ZBUILD_STAGE_REQUIRES_MET` | `yes` when the stages this one requires passed. |
| `ZBUILD_DRY_RUN` | `1` for a dry run. |
| `ZBUILD_PR_DELIVER` | The run's hand-off to the CI delivery job: `merge` or `open`. |
| `ZBUILD_BRANCH` | The branch recorded in the result. |

**Outputs** (in the run's `artifacts/` directory):

| File | Contents |
|---|---|
| `pr-output.json` | A contract-3 result with one `outcome` and a `reason`. Under `data`: `branch`, `pr_url`, `draft`, and, when set, `handoff` and `mode` (`merge` or `pr_fallback`). |
| `pr-url.txt` | The pull request address. |
| `pr-delivery-summary.md` | A short summary of what the stage did. |

**Exit codes:** 0 or 1. Read the `outcome` in `pr-output.json` to learn what happened, since an exit code of 0 alone does not mean the change was delivered as intended.

**Events:**

| Event | When |
|---|---|
| `pr.delivery.dry_run` | A dry run finished. |
| `pr.delivery.opened` with `via=merge` | The change was merged. |
| `pr.delivery.opened` with `via=pr_fallback` | A pull request was opened instead of merging. |

## Advanced

_Newcomers can skip this section._

- **Delegates.** The stage delegates to `lib/merge.sh` or `lib/open.sh`. A delegate that returns non-zero keeps its own failing outcome. If its result says `pass` or cannot be read, the stage reports `unavailable` (ADR-069 §9).
- **Refused or unfinished merges.** If the merge code opened a pull request before the merge was refused or left unfinished, the stage keeps the link and says so in the reason (#2582, ADR-064).
- **Unreadable merge results.** If the merge code returns 0 but its result cannot be read, the stage reports `unavailable` and never calls the change merged (ADR-069 §9).
- **Delivery job in CI (#2652, ADR-057).** A separate job delivers with a token minted for it, because the run's token starts no checks and a token minted before the run has expired by its end. The job passes the run's decision in `ZBUILD_PR_DELIVER`. A value other than `merge` or `open` fails the stage and pushes nothing.
- **Tested-commit guard.** Before delivering, the stage compares origin's work branch with the commit the run tested. If origin is ahead, absent or cannot be read, it refuses. In a CI delivery run that opens a pull request, it also fails if the pull request's head differs from the tested commit or cannot be read. The merge route needs no such second check, because GitHub checks the named commit when it turns on auto-merge.
- **Signals.** `stage_signal_begin` guards everything that can write a result, the dry run included. On a signal the stage writes a result, `interrupted` by default, and exits 1 (ADR-021 §4, #2225).
- **Contract.** The result follows ADR-054 §5 (#2366) and is written by `scripts/lib/stage-result.sh`. The pull request address form is defined by ADR-077.
- **Legacy.** Derived from `stage_pr` (`pipeline-stages-delivery.sh:81`).

_See docs/DOC-STYLE.md for the full prose standard._
