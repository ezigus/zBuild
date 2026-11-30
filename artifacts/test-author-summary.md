## test-author — pass

- tests for DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9, DSCLG-15

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9, DSCLG-15
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: BUFND-12: done — `release-notes-coverage-test.sh` now runs `git init` on the temp dir before the T5/T6 sandbox CHANGELOGs are made, so the `--force` write can take its lock.
- answered: BUFND-13: done — `release-orchestrates-docs-test.sh` now runs `git init` on the temp dir before the sandbox CHANGELOG is copied in, so the non-dry-run write can take its lock.
- answered: RLTESTS-8: done — an earlier try added the DSCLG-1 assertion that exactly one of the two same-version calls reaches the write (the mv-count check in `release-sh-changelog-lock-test.sh`). Without the lock both calls pass the check and reach the write, so that assertion fails. I left it unchanged.
- answered: IAFND-5: not mine — the code must change: scripts/release.sh: `_release_prepend_changelog` fails closed on any `git rev-parse` failure, including "not a git repository". That is the behaviour DSCLG-15 requires. The remaining failing sandboxes were tests, which are now git checkouts. The DSCLG-2 loss is not reproduced: DSCLG-1 and DSCLG-2 pass in `release-sh-changelog-lock-test.sh`.
