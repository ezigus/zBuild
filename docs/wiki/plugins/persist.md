# persist

Persist is the last stage of a zBuild run: it saves the run's artifacts to a state branch and pushes it to the remote, so the work survives however the run ended.

## How to use

Persist runs by itself. The template declares it as an always-run stage after release, so you add nothing to run it. It makes no model calls.

```yaml
flow:
  - persist   # always-run, after release
```

It needs an issue number or a goal to name the branch. Without either, it has nothing to save under and ends with a passing result and no push.

To see what happened, read `persist-output.json` in the run's artifact directory. It reports the verdict, the reason, the snapshot status and whether the push happened.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| tier | T0 (no LLM calls) |
| branch | `zbuild/state/issue-<N>` |
| exit code | always 0 |

Steps, in order:

1. **Identity.** The issue and goal are read from `pipeline-state.json` first, then from `ZBUILD_ISSUE_NUMBER` or `ZBUILD_ISSUE`. With neither, the stage stops with a passing result.
2. **Snapshot.** The artifact area is committed to the state branch.
3. **Result write.** `persist-output.json` is written, then a second snapshot carries it onto the branch. It amends the first commit when that one was newly saved.
4. **Push.** The branch is pushed once. The push scans what it pushes: a file holding what looks like a secret is left out of the pushed commit and named (`artifact.save.left_out`, and a line of the run's status); everything else is pushed.
5. **Final local result.** The local `persist-output.json` gets the real push outcome.

Events: `persist.start`, `persist.complete`, `persist.snapshot.failed`, `persist.push.failed`.

Environment read: `ZBUILD_STATE_DIR`, `ZBUILD_ARTIFACT_DIR`, `ZBUILD_ISSUE_NUMBER`, `ZBUILD_ISSUE`, `ZBUILD_GOAL`.

Result fields: a verdict (`pass` or `fail`), a reason, `snapshot` status, `pushed` and whether an identity was present.

## Advanced

_Newcomers can skip this section._

- **Why a stage.** The engine snapshots at six stage boundaries (ADR-021 §7). Nothing covered the end of the run, and a seventh call site could be dropped by an edit. Declaring the stage in the template makes "on every exit path" a property of the flow. See also ADR-059 §3.
- **Advisory by design.** The stage always returns 0 and never changes a run's verdict. A failed push leaves state local only, which is how local runs already behave. It still records `fail` in its own result and emits a loud event (ADR-054 §4).
- **`pushed` is null on the branch.** The push cannot record its own outcome. The branch copy of `persist-output.json` holds `pushed: null`, which does not mean the push failed. The local copy and the CI log hold the real value.
- **Secret scan.** The push scans the branch's tip as it pushes it, so `persist-output.json` is scanned too. Publishing a credential cannot be undone by a later run, so a flagged file is left out of what is pushed; the rest of the run's work is still saved. A scan that cannot run pushes nothing. The patterns come from `scripts/lib/secret-patterns.sh`. Binary files are skipped.
- **Path-free reasons.** Reasons omit absolute paths because they can be quoted into GitHub comments (ADR-027).
- **Result contract.** The result is written through `scripts/lib/stage-result.sh`, contract 3 (ADR-054 §5).
- **CI backstop.** Identity comes from the state file because a fresh CI step after a cancel, timeout or kill does not inherit the runner's exports (#2178). `identity_present` lets the backstop tell "nothing to push" from "did not push" (#1966).

_See docs/DOC-STYLE.md for the full prose standard._
