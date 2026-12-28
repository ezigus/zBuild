## intake — pass

- 12 requirement(s): RQISS-1, RQLST-1, RQREU-1, RQFAIL-1, RQPRE-1, RQCLS-1, RQSRC-1, RQKEEP-1, RQADR-1, RQAEN-1, RQRED-1, RQFAKE-1

- RQISS-1: Every weekly release has exactly one issue, titled `Release v<version>` with the version the release computes.
- RQLST-1: It lists the issues closed since the last release.
- RQREU-1: Running the same release again uses that issue, however old it is; it never opens a second one.
- RQFAIL-1: When any job of the release workflow fails, the release's issue gets a comment naming the failed job and linking to its run.
- RQPRE-1: A failure that comes before the issue exists opens it first.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQSRC-1: When GitHub cannot be searched, no second issue is opened, and the run says why.
- RQKEEP-1: A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.
- RQADR-1: **Amend ADR-048** (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it.
- RQAEN-1: The amendment names its tests in ADR-048's Enforced by section.
- RQRED-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAKE-1: The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
