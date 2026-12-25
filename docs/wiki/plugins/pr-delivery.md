# pr-delivery

pr-delivery is the final stage of a zBuild run: it takes the finished change and delivers it as a pull request, merging it when the merge policy allows or opening it for a human to review otherwise.

## How to use

The engine runs this stage as the `pr` stage. Add it to a template's `flow:` after the stages that build and test the change:

```yaml
flow:
  - pr-delivery
```

It makes no model call. The stage reads the merge policy from `_TPL_MERGE_POLICY`.

To try it without touching GitHub, run with `ZBUILD_DRY_RUN=1`. It writes a placeholder PR address and calls no `gh` command.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| stage | `pr` |
| model call | none (no `tier_default`) |
| cleanup hook | none; it holds nothing open |

**Merge policy** (`_TPL_MERGE_POLICY`, default `auto_unless_flagged`):

- `auto`: merge when every loop passed.
- `auto_unless_flagged`: merge when every loop passed and the stages this stage requires passed too.
- Any other policy, or any failed loop: open the pull request and leave the merge to a human.

The review is advisory and never blocks delivery. A report that needs attention only stops an automatic merge.

**Engine inputs** (set at dispatch, trusted):

- `ZBUILD_RUN_LOOPS_PASSED`: `yes` when every loop that ran passed. Anything else is not a pass.
- `ZBUILD_STAGE_REQUIRES_MET`: `yes` when the stages this one requires passed.
- `ZBUILD_DRY_RUN`: `1` for a dry run.
- `ZBUILD_PR_DELIVER`: in a CI delivery job, the run's hand-off, `merge` or `open`.

**Outputs** (in the run's `artifacts/` directory):

- `pr-output.json`: a contract-3 result with one `outcome` and a `reason`. Under `data`: `branch`, `pr_url`, `draft`, and, when set, `handoff` and `mode` (how it was delivered, such as `merge` or `pr_fallback`).
- `pr-url.txt`: the pull request address, in its standard form.
- `pr-delivery-summary.md`: a short stage summary.

**Exit codes:** 0 or 1. A result is written on every exit path. Read the `outcome` rather than relying on the exit code: the stage can exit 0 with a result that is not a pass, for example when a PR was opened but the merge was refused.

**Events** include `pr.delivery.dry_run` and `pr.delivery.opened` (with `via=merge` or `via=pr_fallback` when the merge code delivered).

## Advanced

_Newcomers can skip this section._

- **Delegates.** The stage delegates to `lib/merge.sh` or `lib/open.sh`.
  - If the merge code succeeds but opened a PR instead of merging (`pr_fallback`), the stage passes and says it did not merge.
  - If the merge code succeeds but its result cannot be read, the outcome is `unavailable` and the stage exits 1.
  - When a delegate fails, the stage keeps the delegate's own non-pass outcome, including `fail`. A `pass` or unreadable outcome becomes `unavailable` (#2582, ADR-064, ADR-069 §9).
  - If the merge code opened a PR before the merge failed, the link is kept and the reason says so.
- **Delivery job in CI (#2652, ADR-057).** A separate job delivers, with a token minted for it, because the run's token starts no checks and an earlier token would have expired. The run records what it would do, and its job passes that hand-off to the delivery job as `ZBUILD_PR_DELIVER`. A value other than `merge` or `open` fails the stage and pushes nothing.
- **Tested-commit guard.** Before delivering, the stage compares origin's work branch with the commit the run tested. If origin is ahead, absent or cannot be read, it refuses. In a delivery job that opens a PR, it also checks the PR's head against the tested commit and writes a `fail` result if they differ or the head cannot be read. The merge route needs no such check, because GitHub checks the named commit when it turns on auto-merge.
- **Signals.** `stage_signal_begin` guards everything that writes a result, the dry run included. On a signal the stage writes a result (`interrupted` by default) and exits 1 (ADR-021 §4, #2225).
- **Contract.** The result follows ADR-054 §5 (#2366) and is written by `scripts/lib/stage-result.sh`. The address form is ADR-077.
- **Legacy.** Derived from `stage_pr` (`pipeline-stages-delivery.sh:81`).

_See docs/DOC-STYLE.md for the full prose standard._
