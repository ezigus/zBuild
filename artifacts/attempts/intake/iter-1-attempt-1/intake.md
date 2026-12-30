each weekly release has its own issue, and its failures are commented there (ADR-048, part 2 of #1602)

## Goal

Each weekly release has its own issue, and anything that goes wrong with that release is reported on it, so the maintainer is notified.

Part 2 of 3 of #1602. #2536 bases the docs update on this issue.

## What is wrong today

- A weekly release leaves nothing anyone is notified about. When it fails, the only trace is a failed Actions run, and nobody is told.

## Outcomes

- **O1. One issue per release.** Every weekly release opens its own issue when it prepares, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`). It lists the issues closed since the last release. The issue a run opens is handed on to that run's later jobs and to any rerun of that run, so running the same release again uses it and never opens a second one. Any other open issue with the same title gets one comment marking it as a duplicate of the release's issue, mentioning the maintainer, for the owner to close; the release writes nothing else to it and never uses it.

- **O2. A failure is reported on it.** When a job of the release workflow fails at or after its first step, the issue of the version the prepare job computed gets a comment naming the failed job and linking to its run. A failure that comes before the issue exists opens it first. A run that loses its runner before any step runs is not reported: its failed Actions run is its trace.

- **O3. A published release closes it.** Once the release is published, its issue is closed with a link to the release.

- **O4. Reporting never makes things worse.** When GitHub cannot be read to look for duplicates, the release goes on with its own issue and says the check was not done. A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.

## Decisions

- **D1. What a release is.** A release is any run of the release workflow, scheduled or started by hand. Both get an issue. A dry run is not a release: it publishes nothing, so it gets no issue and no failure report.

- **D2. Who is notified, and how.** The maintainer is the user named in config (default: the repository's owner). They are notified by an @mention in the issue body, never by assigning the issue. When no maintainer is identified, the release still opens its issue, reports failures on it and marks duplicates; it mentions nobody and says "no maintainer identified".

- **D3. Release issues are not work.** Release issues are never listed in a release and never count toward its size. If they cannot be told apart, the release does not go ahead on a guess: the run stops and says why.

- **D4. Two runs at once.** Two runs never write the same release's issue at once: the run takes the issue with the engine's existing issue claim (`core/claim`). No other lock is added.

## ADR

**Amend ADR-048** (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it. The amendment names its tests in ADR-048's Enforced by section.

## Done when

- Each outcome has a test that fails on today's code and passes with the change.

- The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.

## Scope

The release script and workflow (`scripts/release.sh`, `.github/workflows/release.yml`; a workflow edit, so Build Mode is By-hand), ADR-048, and the release tests.
