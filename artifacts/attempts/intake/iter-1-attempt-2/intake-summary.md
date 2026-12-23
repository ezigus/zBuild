## intake — pass

- 6 requirement(s): RQREL-1, RQREL-2, RQREL-3, RQREL-4, RQREL-5, RQREL-6

- RQREL-1: A week with merged changes ends with a published release: the weekly release opens a Release PR, the PR runs the same required checks as any other zBuild PR, and it merges itself once they pass, which publishes the release.
- RQREL-2: When any part of the release fails, the weekly run shows as failed.
- RQREL-3: ADR-048 §3 describes the release as it runs.
- RQREL-4: A Release PR merges only after every required check has passed.
- RQREL-5: Two releases never run at once.
- RQREL-6: Secrets are never printed.
- the requirements changed since the last run:
  - added: RQREL-1 A week with merged changes ends with a published release: the weekly release opens a Release PR, the PR runs the same required checks as any other zBuild PR, and it merges itself once they pass, which publishes the release.
  - added: RQREL-2 When any part of the release fails, the weekly run shows as failed.
  - added: RQREL-3 ADR-048 §3 describes the release as it runs.
  - added: RQREL-4 A Release PR merges only after every required check has passed.
  - added: RQREL-5 Two releases never run at once.
  - added: RQREL-6 Secrets are never printed.
  - removed: RQLIM-1 Do not merge a Release PR until every required check has passed. — the issue sentence does not start "Do not" or "Never", so it is a requirement, carried as a new RQREL record with the issue's own words.
  - removed: RQLIM-2 Never run two releases at once. — the issue sentence does not start "Do not" or "Never", so it is a requirement, carried as a new RQREL record with the issue's own words.
  - removed: RQLIM-3 Never print secrets. — the issue sentence does not start "Do not" or "Never", so it is a requirement, carried as a new RQREL record with the issue's own words.
