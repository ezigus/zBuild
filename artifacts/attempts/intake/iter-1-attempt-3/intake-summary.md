## intake — pass

- 7 requirement(s): RQREL-1, RQREL-2, RQREL-3, RQREL-4, RQREL-5, RQREL-6, RQREL-7

- RQREL-1: A week with merged changes ends with a published release: the weekly release opens a Release PR, the PR runs the same required checks as any other zBuild PR, and it merges itself once they pass, which publishes the release.
- RQREL-2: When any part of the release fails, the weekly run shows as failed.
- RQREL-3: ADR-048 §3 describes the release as it runs.
- RQREL-4: A Release PR merges only after every required check has passed.
- RQREL-5: Two releases never run at once.
- RQREL-6: Secrets are never printed.
- RQREL-7: A week has merged changes when anything merged into main that week, whether or not it closed an issue.
- the requirements changed since the last run:
  - added: RQREL-7 A week has merged changes when anything merged into main that week, whether or not it closed an issue.
