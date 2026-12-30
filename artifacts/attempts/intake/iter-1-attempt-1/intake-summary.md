## intake — pass

- 22 requirement(s): RQONE-1, RQFND-1, RQLST-1, RQRUN-1, RQFAIL-1, RQPRE-1, RQNOT-1, RQCLS-1, RQSRCH-1, RQSAFE-1, RQKIND-1, RQKIND-2, RQNTF-1, RQNTF-2, RQWORK-1, RQAMB-1, RQLOCK-1, RQLOCK-2, RQADR-1, RQADR-2, RQTEST-1, RQFAKE-1

- RQONE-1: Every weekly release has exactly one issue, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`) and the version the release computes.
- RQFND-1: The release's issue is found by that title alone, open or closed; nothing else about it, such as its assignee or its author, is used to recognise it.
- RQLST-1: It lists the issues closed since the last release.
- RQRUN-1: Running the same release again uses that issue, however old it is; it never opens a second one.
- RQFAIL-1: When a job of the release workflow fails at or after its first step, the issue of the version the prepare job computed gets a comment naming the failed job and linking to its run.
- RQPRE-1: A failure that comes before the issue exists opens it first.
- RQNOT-1: A run that loses its runner before any step runs is not reported: its failed Actions run is its trace.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQSRCH-1: When GitHub cannot be searched, no second issue is opened, and the run says why.
- RQSAFE-1: A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.
- RQKIND-1: A release is any run of the release workflow, scheduled or started by hand.
- RQKIND-2: Both get an issue.
- RQNTF-1: The maintainer is the user named in config (default: the repository's owner).
- RQNTF-2: They are notified by an @mention in the issue body, never by assigning the issue.
- RQWORK-1: Release issues are never listed in a release and never count toward its size.
- RQAMB-1: If they cannot be told apart, the release does not go ahead on a guess: the run stops and says why.
- RQLOCK-1: Two runs never write the same release's issue at once: the run takes the issue with the engine's existing issue claim (`core/claim`).
- RQLOCK-2: No other lock is added.
- RQADR-1: Amend ADR-048 (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it.
- RQADR-2: The amendment names its tests in ADR-048's Enforced by section.
- RQTEST-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAKE-1: The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
