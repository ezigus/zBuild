## intake — pass

- 20 requirement(s): RQGOAL-1, RQRELI-1, RQLIST-1, RQSAME-1, RQDUP-1, RQFAIL-1, RQFAIL-2, RQFAIL-3, RQPUB-1, RQNOGH-1, RQNOGH-2, RQREL-1, RQDRY-1, RQWHO-1, RQWHO-2, RQWORK-1, RQLOCK-1, RQADR-1, RQTEST-1, RQFAKE-1

- RQGOAL-1: Each weekly release has its own issue, and anything that goes wrong with that release is reported on it, so the maintainer is notified.
- RQRELI-1: Every weekly release opens its own issue when it prepares, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`).
- RQLIST-1: It lists the issues closed since the last release.
- RQSAME-1: The issue a run opens is handed on to that run's later jobs and to any rerun of that run, so running the same release again uses it and never opens a second one.
- RQDUP-1: Any other open issue with the same title gets one comment marking it as a duplicate of the release's issue, mentioning the maintainer, for the owner to close; the release writes nothing else to it and never uses it.
- RQFAIL-1: When a job of the release workflow fails at or after its first step, the issue of the version the prepare job computed gets a comment naming the failed job and linking to its run.
- RQFAIL-2: A failure that comes before the issue exists opens it first.
- RQFAIL-3: A run that loses its runner before any step runs is not reported: its failed Actions run is its trace.
- RQPUB-1: Once the release is published, its issue is closed with a link to the release.
- RQNOGH-1: When GitHub cannot be read to look for duplicates, the release goes on with its own issue and says the check was not done.
- RQNOGH-2: A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.
- RQREL-1: A release is any run of the release workflow, scheduled or started by hand. Both get an issue.
- RQDRY-1: A dry run is not a release: it publishes nothing, so it gets no issue and no failure report.
- RQWHO-1: The maintainer is the user named in config (default: the repository's owner). They are notified by an @mention in the issue body, never by assigning the issue.
- RQWHO-2: When no maintainer is identified, the release still opens its issue, reports failures on it and marks duplicates; it mentions nobody and says "no maintainer identified".
- RQWORK-1: Release issues are never listed in a release and never count toward its size. If they cannot be told apart, the release does not go ahead on a guess: the run stops and says why.
- RQLOCK-1: Two runs never write the same release's issue at once: the run takes the issue with the engine's existing issue claim (`core/claim`). No other lock is added.
- RQADR-1: **Amend ADR-048** (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it. The amendment names its tests in ADR-048's Enforced by section.
- RQTEST-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAKE-1: The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
