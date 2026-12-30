## intake — pass

- 20 requirement(s): RQONE-1, RQLST-1, RQHND-1, RQDUP-1, RQRPT-1, RQPRE-1, RQNOT-1, RQCLS-1, RQCHK-1, RQKEEP-1, RQBOTH-1, RQMNT-1, RQMAI-1, RQSIZ-1, RQTOLD-1, RQCLM-1, RQADR-1, RQADE-1, RQDON-1, RQFAK-1; 1 limit(s): RQLCK-1

- RQONE-1: Every weekly release opens its own issue when it prepares, titled with the name the release already gives itself (its GitHub Release title, today `zbuild v<version>`).
- RQLST-1: It lists the issues closed since the last release.
- RQHND-1: The issue a run opens is handed on to that run's later jobs and to any rerun of that run, so running the same release again uses it and never opens a second one.
- RQDUP-1: Any other open issue with the same title gets one comment marking it as a duplicate of the release's issue, mentioning the maintainer, for the owner to close; the release writes nothing else to it and never uses it.
- RQRPT-1: When a job of the release workflow fails at or after its first step, the issue of the version the prepare job computed gets a comment naming the failed job and linking to its run.
- RQPRE-1: A failure that comes before the issue exists opens it first.
- RQNOT-1: A run that loses its runner before any step runs is not reported: its failed Actions run is its trace.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQCHK-1: When GitHub cannot be read to look for duplicates, the release goes on with its own issue and says the check was not done.
- RQKEEP-1: A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.
- RQBOTH-1: A release is any run of the release workflow, scheduled or started by hand. Both get an issue.
- RQMNT-1: They are notified by an @mention in the issue body, never by assigning the issue.
- RQMAI-1: The maintainer is the user named in config (default: the repository's owner).
- RQSIZ-1: Release issues are never listed in a release and never count toward its size.
- RQTOLD-1: If they cannot be told apart, the release does not go ahead on a guess: the run stops and says why.
- RQCLM-1: Two runs never write the same release's issue at once: the run takes the issue with the engine's existing issue claim (`core/claim`).
- RQLCK-1: Never add a lock other than the issue claim: No other lock is added. (limit)
- RQADR-1: **Amend ADR-048** (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it.
- RQADE-1: The amendment names its tests in ADR-048's Enforced by section.
- RQDON-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAK-1: The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
