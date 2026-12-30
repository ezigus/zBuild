each weekly release has its own issue, and its failures are commented there (ADR-048, part 2 of #1602)

## Goal

Each weekly release has its own issue, and anything that goes wrong with that release is reported on it, so the maintainer is notified.

Part 2 of 3 of #1602. #2536 bases the docs update on this issue.

## What is wrong today

- A weekly release leaves nothing anyone is notified about. When it fails, the only trace is a failed Actions run, and nobody is told.

## Outcomes

- **O1. One issue per release.** Every weekly release has exactly one issue, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`) and the version the release computes. It lists the issues closed since the last release. Running the same release again uses that issue, however old it is; it never opens a second one.

- **O2. A failure is reported on it.** When a job of the release workflow fails at or after its first step (D6), the release's issue gets a comment naming the failed job and linking to its run. A failure that comes before the issue exists opens it first.

- **O3. A published release closes it.** Once the release is published, its issue is closed with a link to the release.

- **O4. Reporting never makes things worse.** When GitHub cannot be searched, no second issue is opened, and the run says why. A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.

## Decisions

- **D1. What a release is.** A release is any run of the release workflow, scheduled or started by hand. Both get an issue.

- **D2. How the release's issue is found.** By its title alone (O1), open or closed. Nothing else about the issue, such as its assignee or its author, is used to recognise it.

- **D3. Who is notified, and how.** The maintainer is the user named in config (default: the repository's owner). They are notified by an @mention in the issue body, never by assigning the issue.

- **D4. Release issues are not work.** Release issues are never listed in a release and never count toward its size. If they cannot be told apart, the release does not go ahead on a guess: the run stops and says why.

- **D5. Two runs at once.** Two runs never write the same release's issue at once: the run takes the issue with the engine's existing issue claim (`core/claim`). No other lock is added.

- **D6. Which failures are reported.** A failure is reported when a job fails at or after its first step, on the issue of the version the prepare job computed. A run that loses its runner before any step runs is out of scope; its failed Actions run is its trace.

## ADR

**Amend ADR-048** (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it. The amendment names its tests in ADR-048's Enforced by section.

## Done when

- Each outcome has a test that fails on today's code and passes with the change.

- The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.

## Scope

The release script and workflow (`scripts/release.sh`, `.github/workflows/release.yml`; a workflow edit, so Build Mode is By-hand), ADR-048, and the release tests.
