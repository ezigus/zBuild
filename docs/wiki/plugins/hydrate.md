# hydrate

Hydrate puts an issue's earlier work back into a zBuild run, so a rerun continues where the last one stopped instead of starting over.

## How to use

Hydrate is the first stage of the flow, before intake. It runs on its own, with no setup.

```yaml
flow:
  - hydrate
  - intake
  # ...remaining stages
```

- On a rerun, the earlier run's outputs are restored from the `zbuild/state/issue-<N>` branch into the run's artifacts folder.
- To start fresh and skip restoring prior work, run with `--no-resume` (sets `ZBUILD_RESUME=0`). The saved history is still adopted, so the next snapshot extends it.
- A `--goal` run has no issue. Hydrate keeps the goal text as the run's issue text.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| tier | T0 (no model calls) |
| tier_default | none declared |

**What it does**

1. Fetches origin's copy of the state branch (a failed fetch is logged as `hydrate.fetch.failed`, not fatal).
2. Extracts the saved snapshot into a staging directory.
3. Drops run-only hand-offs, old per-item logs and outdated records files from the staging tree.
4. Copies the complete tree into the live artifacts folder. A file the run already has is newer and is kept.
5. Reads the issue and keeps its texts in `hydrate-output.json`.
6. Writes its result.

**Results**

- `pass`: prior work was restored, there was none (first run), `--no-resume` was used, or the run has no identity (neither issue nor goal).
- `fail`: prior work exists but could not be restored, or the restored tree could not be put in place.
- If the issue cannot be read, or a goal cannot be kept, the stage writes the matching outcome and stops the run (exit 1). Otherwise it exits 0, because prior work is an optimisation.

**Events**

`hydrate.start`, `hydrate.complete`, `hydrate.fetch.failed`, `hydrate.restore.failed`, `hydrate.adopt.failed`.

**Environment**

`ZBUILD_ISSUE_NUMBER` / `ZBUILD_ISSUE`, `ZBUILD_ARTIFACT_DIR`, `ZBUILD_STATE_DIR`, `ZBUILD_RESUME`, `ZBUILD_GOAL`.

## Advanced

_Newcomers can skip this section._

- **Specs:** ADR-021 §6 and §7 (continuing an issue, run-only files), ADR-054 (contract-3 result, exit 0 or 1), ADR-059 §3 (issue-keyed state). Issue #1074.
- **Latest-output model:** an earlier run's output is that stage's latest output until the stage writes a newer one. There is no separate "restored" area.
- **No partial trees:** extraction goes to `hydrate.staging` and only a complete tree is copied in. A half-extracted tree is discarded whole (PR #1880 review).
- **Fetch writes only `refs/remotes/origin/<branch>`:** it never moves `refs/heads`, so an unpushed local snapshot is not lost.
- **Adopt remote:** after restoring, hydrate adopts the remote history as the local branch if none exists (#1921), so the next snapshot chains onto it instead of force-pushing over it. The restore source is read before adopt, which resets the outcome channel.
- **Path-free reasons:** the result reason carries no absolute paths, which differ between runs and must not leak into GitHub comments (ADR-027). Detail goes to the local event and warning.
- **Shared put-back:** `_artifact_persist_put_back` in `core/state/artifact-persist.sh` is shared with the runner's resume path, so both use the same traversal guards.
- **Rule:** hydrate never calls `route_to_model`.
