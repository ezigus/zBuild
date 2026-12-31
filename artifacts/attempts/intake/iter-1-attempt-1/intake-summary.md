## intake — pass

- 18 requirement(s): RQISS-1, RQLST-1, RQNUM-1, RQFAIL-1, RQPRE-1, RQLOST-1, RQCLS-1, RQNOCH-1, RQRUN-1, RQDRY-1, RQMAIN-1, RQMENT-1, RQNOMN-1, RQNOTW-1, RQADR-1, RQADT-1, RQTEST-1, RQFAKE-1

- RQISS-1: When a release is prepared, it opens its own issue, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`).
- RQLST-1: The issue lists the issues closed since the last release and mentions the maintainer.
- RQNUM-1: The issue's number is written in the Release PR's description; publishing and any rerun read it from there, so a release never opens a second issue and never looks for its issue by title.
- RQFAIL-1: When a job of the release fails at or after its first step, the release's issue gets a comment naming the failed job and linking to its run.
- RQPRE-1: A failure that comes before the issue exists opens it first.
- RQLOST-1: A run that loses its runner before any step runs is not reported: its failed Actions run is its trace.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQNOCH-1: A report that cannot be made never changes the job's own result: the job still passes or fails for its real reason, and its log says why the report was not made.
- RQRUN-1: A release is any run of the release workflow, scheduled or started by hand. Both get an issue.
- RQDRY-1: A dry run is not a release: it publishes nothing, so it gets no issue and no failure report.
- RQMAIN-1: The maintainer is the user named in config (default: the repository's owner).
- RQMENT-1: They are notified by an @mention in the issue body, never by assigning the issue.
- RQNOMN-1: When no maintainer is identified, the release still opens its issue and reports on it; the issue body, where the mention would be, and the job's log say "no maintainer identified".
- RQNOTW-1: An issue titled like a release is never listed in a release and never counts toward its size.
- RQADR-1: Amend ADR-048 (releases): each release's own issue, its title, what it lists, where its number is kept, when it is closed, and failures reported on it.
- RQADT-1: The amendment names its tests in ADR-048's Enforced by section.
- RQTEST-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAKE-1: The tests replace GitHub with a fake `gh` that keeps the issues, comments and pull requests written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
