each weekly release has its own issue, and its failures are commented there (ADR-048, part 2 of #1602)

## Goal

Each weekly release has its own issue, and anything that goes wrong with that release is reported on it, so the maintainer is notified.

Part 2 of 3 of #1602. #2536 bases the docs update on this issue.

## What is wrong today

- A weekly release leaves nothing anyone is notified about. When it fails, the only trace is a failed Actions run, and nobody is told.

## How a release runs today

These are facts of `.github/workflows/release.yml`; the change builds on them.

- A release is two workflow runs. The first, scheduled or started by hand, prepares the release and opens a Release PR. The second starts when that Release PR is merged, and publishes the release.

- The release's version counts the issues closed since the last release, so it cannot be worked out until they are listed.

- Releases run one at a time. Both jobs share one concurrency group that never cancels a waiting job, and a release lock refuses a new release while an earlier one is unfinished.

## What a release must do

**Its own issue**

- When a release is prepared, it opens its own issue, titled with the name the release gives itself (its GitHub Release title, today `zbuild v<version>`).

- The issue lists the issues closed since the last release, the same list the release's notes are made from, and mentions the maintainer.

- Every run of the release uses this one issue: publishing, and any rerun of one of its jobs, even after more issues have closed. A release never opens a second issue, and never takes as its own an issue it did not open, even one with the same title.

- A Release PR closed without being merged leaves its issue open, and a later release with the same name uses it.

**A failure is reported on it**

- When a job of the release fails, the release's issue gets a comment naming the failed job and linking to its run. A failure that comes before the issue exists opens it first.

- These are not reported; the Actions run is their only trace:

  - a job that is cancelled, by hand or at its time limit, or that never starts;

  - a failure before the release has worked out its version, since its issue would have no name;

  - a run refused because an earlier release is unfinished.

**A published release closes it**

- Once the release is published, its issue is closed with a link to the release.

**Reporting never makes things worse**

- A report that cannot be made never changes the job's own result: the job still passes or fails for its real reason, and its log says why the report was not made.

- A report waits on GitHub no longer than a set time. When GitHub does not answer in time, the log says so. The release's other GitHub calls are unchanged.

**Who is notified**

- The maintainer is the GitHub user named in the repository's `.zbuild/config.yaml`; when none is named, the repository's owner, if the owner is a user. They are notified by an @mention in the issue body, never by assigning the issue.

- When no maintainer is identified (none is named and the owner is an organization, or the named value is not a valid GitHub login), the release still opens its issue and reports on it. The issue body, where the mention would be, and the job's log say "no maintainer identified".

**What counts as a release**

- A run started by hand is a release like a scheduled one. A dry run is not: it publishes nothing, so it gets no issue and no failure report.

- A release's own issues are never listed in a release's notes and never counted toward its version. Issues people opened are listed and counted as today, whatever their title.

## ADR

**Amend ADR-048** (releases): each release's own issue (its title, what it lists, that every run of the release uses it, when it is closed), failures reported on it, and who is notified. The amendment names its tests in ADR-048's Enforced by section.

## Done when

- Each requirement above has a test that fails on today's code and passes with the change.

- The tests replace GitHub with a fake `gh` that keeps the issues, comments and pull requests written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.

## Scope

The release script and its libraries (`scripts/release.sh`, `scripts/lib/release-*.sh`, including a new one there), the release workflows (`.github/workflows/release.yml` and its scheduled caller `.github/workflows/zbuild-release-scheduled.yml`; a workflow edit, so Build Mode is By-hand), ADR-048, and the release tests.
