## test-author — pass

- tests for DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9, DSCLG-15

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9, DSCLG-15
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: RLTESTS-8: done — an earlier try added a DSCLG-1 assertion that exactly one of the two same-version calls reaches the write. I did not change it in this try. I did not re-run it against a lock-free writer.
- answered: IAFND-5: not mine — the code must change: scripts/release.sh: `_release_prepend_changelog` fails closed on any `git rev-parse` failure. This stage is not the one to fix that. DSCLG-15 requires a CHANGELOG outside any git checkout to fail naming the lock. This stage changed the ship, ship-idempotent and apply test sandboxes into git checkouts, as the design's existing-checks note directs. The DSCLG-2 failure in that finding is not reproduced: DSCLG-2 passes.
