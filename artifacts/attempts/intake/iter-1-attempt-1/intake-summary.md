## intake — pass

- 19 requirement(s): RQISS-1, RQISS-2, RQISS-3, RQFLR-1, RQFLR-2, RQFLR-3, RQCLS-1, RQSAF-1, RQDRY-1, RQISS-4, RQDRY-2, RQMNT-1, RQMNT-2, RQMNT-3, RQWRK-1, RQADR-1, RQADR-2, RQTST-1, RQTST-2

- RQISS-1: When a release is prepared, it opens its own issue, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`).
- RQISS-2: The issue lists the issues closed since the last release and mentions the maintainer.
- RQISS-3: The issue's number is written in the Release PR's description; publishing and any rerun read it from there, so a release never opens a second issue and never looks for its issue by title.
- RQFLR-1: When a job of the release fails at or after its first step, the release's issue gets a comment naming the failed job and linking to its run.
- RQFLR-2: A failure that comes before the issue exists opens it first.
- RQFLR-3: A run that loses its runner before any step runs is not reported: its failed Actions run is its trace.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQSAF-1: A report that cannot be made never changes the job's own result: the job still passes or fails for its real reason, and its log says why the report was not made.
- RQDRY-1: A release is any run of the release workflow, scheduled or started by hand.
- RQISS-4: Both get an issue.
- RQDRY-2: A dry run is not a release: it publishes nothing, so it gets no issue and no failure report.
- RQMNT-1: The maintainer is the user named in config (default: the repository's owner).
- RQMNT-2: They are notified by an @mention in the issue body, never by assigning the issue.
- RQMNT-3: When no maintainer is identified, the release still opens its issue and reports on it; the issue body, where the mention would be, and the job's log say "no maintainer identified".
- RQWRK-1: An issue titled like a release is never listed in a release and never counts toward its size.
- RQADR-1: Amend ADR-048 (releases): each release's own issue, its title, what it lists, where its number is kept, when it is closed, and failures reported on it.
- RQADR-2: The amendment names its tests in ADR-048's Enforced by section.
- RQTST-1: The tests replace GitHub with a fake `gh` that keeps the issues, comments and pull requests written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
- RQTST-2: Each outcome has a test that fails on today's code and passes with the change.
