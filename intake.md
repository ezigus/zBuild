each weekly release has its own issue, and its failures are commented there (ADR-048, part 2 of #1602)

## Goal

Each weekly release has its own issue, and anything that goes wrong with that release is reported on it, so the maintainer is notified.

Part 2 of 3 of #1602. #2536 bases the docs update on this issue.

## What is wrong today

- A weekly release leaves nothing anyone is notified about. When it fails, the only trace is a failed Actions run, and nobody is told.

## How a release runs today

These are facts of `.github/workflows/release.yml`; the change builds on them.

- A release is two workflow runs. The first, scheduled or started by hand, prepares the release and opens a Release PR. The second starts when that Release PR is merged, and publishes the release.

- Releases run one at a time. Both jobs share one concurrency group that never cancels a waiting job, and a release lock refuses a new release while an earlier one is unfinished.

## Outcomes

- **O1. One issue per release.** When a release is prepared, it opens its own issue, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`). The issue lists the issues closed since the last release and mentions the maintainer. The issue's number is written in the Release PR's description; publishing and any rerun read it from there, so a release never opens a second issue. A release looks for its issue by title in one case only: a run that opened its issue and failed before its Release PR existed leaves the number in no description, so the next run of that release reuses the open issue titled with the same release name instead of opening another. Once a Release PR exists, the number in its description is the one used.

- **O2. A failure is reported on it.** When a job of the release fails at or after its first step, the release's issue gets a comment naming the failed job and linking to its run. A failure that comes before the issue exists opens it first. A run that loses its runner before any step runs is not reported: its failed Actions run is its trace.

- **O3. A published release closes it.** Once the release is published, its issue is closed with a link to the release.

- **O4. Reporting never makes things worse.** A report that cannot be made never changes the job's own result: the job still passes or fails for its real reason, and its log says why the report was not made.

## Decisions

- **D1. What a release is.** Every run of the release workflow, scheduled or started by hand, belongs to the release it names, and all the runs of one release share that release's one issue. A dry run is not a release: it publishes nothing, so it gets no issue and no failure report.

- **D2. Who is notified, and how.** The maintainer is the GitHub user named in the repository's `.zbuild/config.yaml` (default: the repository's owner). They are notified by an @mention in the issue body, never by assigning the issue. When no maintainer is identified, the release still opens its issue and reports on it; the issue body, where the mention would be, and the job's log say "no maintainer identified".

- **D3. Release issues are not work.** An issue titled like a release is never listed in a release's notes and never counted in the number of issues that sets the release's version.

## ADR

**Amend ADR-048** (releases): each release's own issue, its title, what it lists, where its number is kept, when it is closed, and failures reported on it. The amendment names its tests in ADR-048's Enforced by section.

## Done when

- Each outcome has a test that fails on today's code and passes with the change.

- The tests replace GitHub with a fake `gh` that keeps the issues, comments and pull requests written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.

## Scope

The release script and its libraries (`scripts/release.sh`, `scripts/lib/release-*.sh`, including a new one there), the release workflows (`.github/workflows/release.yml` and its scheduled caller `.github/workflows/zbuild-release-scheduled.yml`; a workflow edit, so Build Mode is By-hand), ADR-048, and the release tests.
