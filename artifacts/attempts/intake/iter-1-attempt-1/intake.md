each weekly release has its own issue, and its failures are commented there (ADR-048, part 2 of #1602)

## Goal

Each weekly release has its own issue, and anything that goes wrong with that release is reported on it, so the maintainer is notified.

Part 2 of 3 of #1602. #2536 bases the docs update on this issue.

## What is wrong today

- A weekly release leaves nothing anyone is notified about. When it fails, the only trace is a failed Actions run, and nobody is told.

## Outcomes

- **O1. One issue per release.** Every weekly release has exactly one issue, titled `Release v<version>` with the version the release computes. It lists the issues closed since the last release. Running the same release again uses that issue, however old it is; it never opens a second one.

- **O2. A failure is reported on it.** When any job of the release workflow fails, the release's issue gets a comment naming the failed job and linking to its run. A failure that comes before the issue exists opens it first.

- **O3. A published release closes it.** Once the release is published, its issue is closed with a link to the release.

- **O4. Reporting never makes things worse.** When GitHub cannot be searched, no second issue is opened, and the run says why. A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.

## ADR

**Amend ADR-048** (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it. The amendment names its tests in ADR-048's Enforced by section.

## Done when

- Each outcome has a test that fails on today's code and passes with the change.

- The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.

## Scope

The release script and workflow (`scripts/release.sh`, `.github/workflows/release.yml`; a workflow edit, so Build Mode is By-hand), ADR-048, and the release tests.
