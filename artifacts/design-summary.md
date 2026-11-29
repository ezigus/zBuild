## design — pass

- 14 SPEC(s): DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9

- DSCLG-1 (covers RQLOCK-1 RQLOCK-5 RQLOCK-15): Two concurrent prepends of the same version leave exactly one section
- DSCLG-2 (covers RQLOCK-2 RQLOCK-15): Two concurrent prepends of different versions keep both sections, newest first
- DSCLG-3 (covers RQLOCK-3 RQLOCK-4 RQLOCK-8 RQLOCK-9 RQLOCK-10 RQLOCK-14 RQLOCK-19 RQTEST-1): A lock timeout fails the release naming the lock
- DSCLG-4 (covers RQLOCK-3 RQLOCK-14 RQLOCK-19): A lock timeout leaves the CHANGELOG unchanged
- DSCLG-5 (covers RQADR-1 RQADR-3 RQADR-4 RQADR-5): ADR-041 records that the release CHANGELOG writer fails closed on a lock timeout, as an exception to its "fail soft" rule, with its wait variable ZBUILD_CHANGELOG_LOCK_WAIT and lock path
- DSCLG-6 (covers RQADR-2): ADR-041's amendment names its enforcing tests inline, by test file and SPEC tag
- DSCLG-7 (covers RQLOCK-6 RQLOCK-7): A successful call leaves only the CHANGELOG change in the working tree
- DSCLG-8 (covers RQLOCK-11): Without flock the write still happens, unlocked
- DSCLG-11 (covers RQLOCK-11): A CHANGELOG outside any git checkout is still written, unlocked, and no lock file appears
- DSCLG-14 (covers RQLOCK-4 RQLOCK-19): A write in a real checkout whose git dir cannot be determined fails closed
- DSCLG-12 (covers RQLOCK-8): A set ZBUILD_CHANGELOG_LOCK_WAIT is the lock wait the call uses
- DSCLG-13 (covers RQLOCK-8): With ZBUILD_CHANGELOG_LOCK_WAIT unset the lock wait is 30 seconds
- DSCLG-10 (covers RQLOCK-12): The existing-section check runs inside the lock
- DSCLG-9 (covers RQLOCK-16 RQLOCK-17 RQLOCK-18): An existing section is skipped, not rewritten, under the locked writer
- answered: BUFND-9: wrong — The design already settles where the lock handling lives. Its Placement line puts it inline in `_release_prepend_changelog`, reusing the `core/state/atomic.sh` acquire pattern, and says why `locked_state_update` doesn't fit. `scripts/release.sh` was already over 500 lines before this change. The issue's scope names no other code file, so splitting it would be unrelated work. The `[DSCLG-10]` hit in `tests/integration/release-sh-test.sh` is the test author's to fix, not the design's.
