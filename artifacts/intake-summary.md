## intake — pass

- 20 requirement(s): RQISS-1, RQLST-1, RQNUM-1, RQFND-1, RQPRF-1, RQREP-1, RQPRE-1, RQLOS-1, RQCLS-1, RQKEEP-1, RQRUN-1, RQDRY-1, RQMNT-1, RQMNA-1, RQNOM-1, RQEXC-1, RQADR-1, RQADT-1, RQRED-1, RQFAK-1

- RQISS-1: When a release is prepared, it opens its own issue, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`).
- RQLST-1: The issue lists the issues closed since the last release and mentions the maintainer.
- RQNUM-1: The issue's number is written in the Release PR's description; publishing and any rerun read it from there, so a release never opens a second issue.
- RQFND-1: A release looks for its issue by title in one case only: a run that opened its issue and failed before its Release PR existed leaves the number in no description, so the next run of that release reuses the open issue titled with the same release name instead of opening another.
- RQPRF-1: Once a Release PR exists, the number in its description is the one used.
- RQREP-1: When a job of the release fails at or after its first step, the release's issue gets a comment naming the failed job and linking to its run.
- RQPRE-1: A failure that comes before the issue exists opens it first.
- RQLOS-1: A run that loses its runner before any step runs is not reported: its failed Actions run is its trace.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQKEEP-1: A report that cannot be made never changes the job's own result: the job still passes or fails for its real reason, and its log says why the report was not made.
- RQRUN-1: Every run of the release workflow, scheduled or started by hand, belongs to the release it names, and all the runs of one release share that release's one issue.
- RQDRY-1: A dry run is not a release: it publishes nothing, so it gets no issue and no failure report.
- RQMNT-1: The maintainer is the GitHub user named in the repository's `.zbuild/config.yaml` (default: the repository's owner).
- RQMNA-1: They are notified by an @mention in the issue body, never by assigning the issue.
- RQNOM-1: When no maintainer is identified, the release still opens its issue and reports on it; the issue body, where the mention would be, and the job's log say "no maintainer identified".
- RQEXC-1: An issue titled like a release is never listed in a release's notes and never counted in the number of issues that sets the release's version.
- RQADR-1: Amend ADR-048 (releases): each release's own issue, its title, what it lists, where its number is kept, when it is closed, and failures reported on it.
- RQADT-1: The amendment names its tests in ADR-048's Enforced by section.
- RQRED-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAK-1: The tests replace GitHub with a fake `gh` that keeps the issues, comments and pull requests written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
