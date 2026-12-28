## intake — pass

- 12 requirement(s): RQONE-1, RQONE-2, RQONE-3, RQFAIL-1, RQFAIL-2, RQCLS-1, RQSAFE-1, RQSAFE-2, RQADR-1, RQADR-2, RQTST-1, RQFAKE-1

- RQONE-1: Every weekly release has exactly one issue, titled `Release v<version>` with the version the release computes.
- RQONE-2: It lists the issues closed since the last release.
- RQONE-3: Running the same release again uses that issue, however old it is; it never opens a second one.
- RQFAIL-1: When any job of the release workflow fails, the release's issue gets a comment naming the failed job and linking to its run.
- RQFAIL-2: A failure that comes before the issue exists opens it first.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQSAFE-1: When GitHub cannot be searched, no second issue is opened, and the run says why.
- RQSAFE-2: A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.
- RQADR-1: **Amend ADR-048** (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it.
- RQADR-2: The amendment names its tests in ADR-048's Enforced by section.
- RQTST-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAKE-1: The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
