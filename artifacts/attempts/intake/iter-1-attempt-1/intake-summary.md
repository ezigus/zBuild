## intake — pass

- 23 requirement(s): RQONE-1, RQLST-1, RQAGN-1, RQREP-1, RQREP-2, RQREP-3, RQCLS-1, RQSAF-1, RQSAF-2, RQDEF-1, RQDEF-2, RQFIN-1, RQFIN-2, RQWHO-1, RQWHO-2, RQNOT-1, RQAMB-1, RQCLM-1, RQCLM-2, RQADR-1, RQADR-2, RQTEST-1, RQFAK-1

- RQONE-1: Every weekly release has exactly one issue, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`) and the version the release computes.
- RQLST-1: It lists the issues closed since the last release.
- RQAGN-1: Running the same release again uses that issue, however old it is; it never opens a second one.
- RQREP-1: When a job of the release workflow fails at or after its first step, the release's issue gets a comment naming the failed job and linking to its run.
- RQREP-2: A failure that comes before the issue exists opens it first.
- RQREP-3: A failure is reported when a job fails at or after its first step, on the issue of the version the prepare job computed.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQSAF-1: When GitHub cannot be searched, no second issue is opened, and the run says why.
- RQSAF-2: A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.
- RQDEF-1: A release is any run of the release workflow, scheduled or started by hand.
- RQDEF-2: Both get an issue.
- RQFIN-1: By its title alone, open or closed.
- RQFIN-2: Nothing else about the issue, such as its assignee or its author, is used to recognise it.
- RQWHO-1: The maintainer is the user named in config (default: the repository's owner).
- RQWHO-2: They are notified by an @mention in the issue body, never by assigning the issue.
- RQNOT-1: Release issues are never listed in a release and never count toward its size.
- RQAMB-1: If they cannot be told apart, the release does not go ahead on a guess: the run stops and says why.
- RQCLM-1: Two runs never write the same release's issue at once: the run takes the issue with the engine's existing issue claim (`core/claim`).
- RQCLM-2: No other lock is added.
- RQADR-1: Amend ADR-048 (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it.
- RQADR-2: The amendment names its tests in ADR-048's Enforced by section.
- RQTEST-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAK-1: The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
