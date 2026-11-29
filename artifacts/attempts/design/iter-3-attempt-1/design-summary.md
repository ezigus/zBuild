## design — pass

- 11 SPEC(s): DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-10, DSCLG-9

- DSCLG-1 (covers RQLOCK-1 RQLOCK-5 RQLOCK-15): Two concurrent prepends of the same version leave exactly one section
- DSCLG-2 (covers RQLOCK-2 RQLOCK-13 RQLOCK-15): Two concurrent prepends of different versions keep both sections, newest first
- DSCLG-3 (covers RQLOCK-3 RQLOCK-4 RQLOCK-8 RQLOCK-9 RQLOCK-10 RQLOCK-14): A lock timeout fails the release naming the lock
- DSCLG-4 (covers RQLOCK-3 RQLOCK-14): A lock timeout leaves the CHANGELOG unchanged
- DSCLG-5 (covers RQADR-1 RQADR-3 RQADR-4): ADR-041 records that the release CHANGELOG writer fails closed on a lock timeout, as an exception to its "fail soft" rule, with its wait variable ZBUILD_CHANGELOG_LOCK_WAIT and lock path
- DSCLG-6 (covers RQADR-2): ADR-041's amendment names its enforcing tests inline, by test file and SPEC tag
- DSCLG-7 (covers RQLOCK-6 RQLOCK-7): A successful call leaves only the CHANGELOG change in the working tree
- DSCLG-8 (covers RQLOCK-11): Without flock the write still happens, unlocked
- DSCLG-11 (covers RQLOCK-11): A CHANGELOG outside any git checkout is still written, unlocked, and no lock file appears
- DSCLG-10 (covers RQLOCK-12): The existing-section check runs inside the lock
- DSCLG-9 (covers RQLOCK-16 RQLOCK-17 RQLOCK-18): The idempotent skip, release and apply flows keep their behaviour
- answered: BUFND-3: done — I settled the no-git-dir conflict in the design. A CHANGELOG outside a git checkout is written unlocked, so `tests/integration/release-sh-test.sh` T2, which uses a CHANGELOG in a temp directory, no longer aborts. DSCLG-11 covers it.
- answered: TEFND-2: done — WIRING stays `scripts/release.sh`, because `_release_prepend_changelog` lives there and is called from its release flow. I think the old file passed because T2 aborted early on the fail-closed no-git case, before reaching the new assertions. With that fixed, the tests should reach DSCLG-2, 3, 4, 7 and 10 and fail on the old file, though I haven't run that.
