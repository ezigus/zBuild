[ADR-048 §3] A week with merged changes ends with a published release, and a failed release shows

## Problem

No release has been cut since v1.2.0.0 on July 26. The weekly release fails every week, yet its scheduled run reports success, so nobody sees it.

## Why it matters

Merged work never reaches users, and a broken release stays hidden.

## Outcome

- A week with merged changes ends with a published release: the weekly release opens a Release PR, the PR runs the same required checks as any other zBuild PR, and it merges itself once they pass, which publishes the release.

- When any part of the release fails, the weekly run shows as failed.

- ADR-048 §3 describes the release as it runs.

- A week has merged changes when anything merged into main that week, whether or not it closed an issue.

## Limits

- A Release PR merges only after every required check has passed.

- Two releases never run at once.

- Secrets are never printed.

## Known causes (a starting point, not a design)

- The release job has no model command-line tool, so its docs step fails with "claude binary not found in PATH".

- The Release PR is opened with the workflow's own token. A PR opened that way starts none of the required checks, so auto-merge waits on checks that never run, and a merge made with that token does not start the publish job.

- The weekly job starts the release run and exits without waiting for it, so it shows green whatever the release does.

- When the GitHub lookup of closed issues fails (for example, with no token), the count reads as 0: the week is skipped as empty, and at publishing the version's last digit is 0. The last weekly release skipped this way.

- When the Release PR never merges (a required check fails, it is closed, or the wait runs out), the PR stays open but the weekly run shows green.

Part 1 of 3: #2535 gives each release its own issue and reports failures there; #2536 changes how a release updates docs.
