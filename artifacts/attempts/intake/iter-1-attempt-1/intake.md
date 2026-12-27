each weekly release has its own issue, and its failures are commented there (ADR-048, part 2 of #1602)

## Goal

Each weekly release has its own issue, and anything that goes wrong with that release is reported on it, so the maintainer is notified.

Part 2 of 3 of #1602. #2536 bases the docs update on this issue.

## What is wrong today

- A weekly release leaves no record anyone is notified about. When it fails, the only trace is a failed Actions run, which nobody is told about.

- No step in `.github/workflows/release.yml` reports a failure anywhere, and `scripts/release-report-failure.sh` does not exist.

## Decision

- **The release's issue is found by its exact title**: `Release v<version>`, where `<version>` is the version `scripts/release.sh` computes. Finding it asks GitHub's search for open and closed issues with that title (`in:title`), then keeps the one whose title matches exactly, so an issue of any age is found; a list of the newest issues is not enough. A search that fails stops the step with a status line, so it never opens a second issue. A rerun of the same release reuses it; it never opens a second one.

- **The issue lists the issues closed since the last release**: the same set `release_notes_issue_count` (`scripts/lib/release-notes.sh`) counts, closed after the last release tag's commit date (`release_notes_last_tag`), one `- #<n> <title>` line each.

- **`_release_prepare` (`scripts/release.sh`) finds or opens the issue** when it prepares the release branch.

- **The publish step closes it**: after `gh release create` succeeds in `scripts/release.sh`, the release's issue is closed with a comment linking the release.

- **`release.yml` calls it**: each job of `.github/workflows/release.yml` ends with a step that runs only when the job failed (`if: failure()`) and calls `scripts/release-report-failure.sh <job-name>`.

- **`scripts/release-report-failure.sh <job-name>`** finds the release's issue (opening it when the failure came before `_release_prepare` ran) and comments the failed job's name and a link to the run, built from `GITHUB_SERVER_URL`, `GITHUB_REPOSITORY` and `GITHUB_RUN_ID`. It exits 0 when it cannot reach GitHub, so a report never hides the real failure.

## ADR

**Amend ADR-048** (release, versioning, signing): each release's own issue, its title, what it lists, who closes it, and failures reported on it. The amendment names its tests in ADR-048's Enforced by section.

## Required behavior

Write each as a test first and watch it fail.

- **R1.** A weekly release opens one issue titled `Release v<version>`, listing the issues closed since the last release; a rerun of the same release does not open another.

- **R2.** `scripts/release-report-failure.sh <job>` comments on the release's issue with the job's name and the run's link, opening the issue first if it does not exist yet.

- **R3.** A successful `gh release create` closes the release's issue.

`gh` is replaced with a **fake** `gh` program, reached through `ZBUILD_GH_CMD` as `scripts/release.sh`'s other `gh` calls are: one that keeps the issues and comments written to it, because these steps read back what our own code wrote there. Never a mock that answers with what the test's author assumed.

## Scope

- **Code:** `scripts/release.sh`, new `scripts/release-report-failure.sh`, and `.github/workflows/release.yml` (the failure step; a workflow edit, so Build Mode is By-hand).

- **ADR:** `docs/adr/ADR-048-releases.md`.

- **Tests:** `tests/integration/release-sh-scheduled-test.sh`, and a new `tests/integration/release-report-failure-test.sh`.
