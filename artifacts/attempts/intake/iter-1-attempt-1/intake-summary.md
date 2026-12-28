## intake — pass

- 16 requirement(s): RQRELI-1, RQRELI-2, RQFIND-1, RQFIND-2, RQFIND-3, RQLIST-1, RQPREP-1, RQCLS-1, RQCLS-2, RQYML-1, RQRPT-1, RQRPT-2, RQEXIT-1, RQADR-1, RQADR-2, RQTEST-1; 1 limit(s): RQTEST-2

- RQRELI-1: A weekly release opens one issue titled `Release v<version>`, listing the issues closed since the last release; a rerun of the same release does not open another.
- RQRELI-2: A rerun of the same release reuses it; it never opens a second one.
- RQFIND-1: The release's issue is found by its exact title: `Release v<version>`, where `<version>` is the version `scripts/release.sh` computes.
- RQFIND-2: Finding it asks GitHub's search for open and closed issues with that title (`in:title`), then keeps the one whose title matches exactly, so an issue of any age is found; a list of the newest issues is not enough.
- RQFIND-3: A search that fails stops the step with a status line, so it never opens a second issue.
- RQLIST-1: The issue lists the issues closed since the last release: the same set `release_notes_issue_count` (`scripts/lib/release-notes.sh`) counts, closed after the last release tag's commit date (`release_notes_last_tag`), one `- #<n> <title>` line each.
- RQPREP-1: `_release_prepare` (`scripts/release.sh`) finds or opens the issue when it prepares the release branch.
- RQCLS-1: The publish step closes it: after `gh release create` succeeds in `scripts/release.sh`, the release's issue is closed with a comment linking the release.
- RQCLS-2: A successful `gh release create` closes the release's issue.
- RQYML-1: **`release.yml` calls it**: each job of `.github/workflows/release.yml` ends with a step that runs only when the job failed (`if: failure()`) and calls `scripts/release-report-failure.sh <job-name>`.
- RQRPT-1: `scripts/release-report-failure.sh <job-name>` finds the release's issue (opening it when the failure came before `_release_prepare` ran) and comments the failed job's name and a link to the run, built from `GITHUB_SERVER_URL`, `GITHUB_REPOSITORY` and `GITHUB_RUN_ID`.
- RQRPT-2: `scripts/release-report-failure.sh <job>` comments on the release's issue with the job's name and the run's link, opening the issue first if it does not exist yet.
- RQEXIT-1: It exits 0 when it cannot reach GitHub, so a report never hides the real failure.
- RQADR-1: **Amend ADR-048** (release, versioning, signing): each release's own issue, its title, what it lists, who closes it, and failures reported on it.
- RQADR-2: The amendment names its tests in ADR-048's Enforced by section.
- RQTEST-1: `gh` is replaced with a **fake** `gh` program, reached through `ZBUILD_GH_CMD` as `scripts/release.sh`'s other `gh` calls are: one that keeps the issues and comments written to it, because these steps read back what our own code wrote there.
- RQTEST-2: Never a mock that answers with what the test's author assumed our code writes. (limit)
