## test-author — fail

- DSCLG-9 cannot be proven by any test — design must rewrite it

- the test files, and the requirements each covers:
- tests/integration/release-sh-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TEFND-1: done — DSCLG-9 now has tagged assertions in `tests/integration/release-sh-test.sh`.
- answered: TEFND-3: not mine — the code must change: `scripts/release.sh`: `_release_prepend_changelog` errors "no git dir found" outside a git repo, which aborts `release-sh-test.sh` and breaks the `--ship` tests. It must write unlocked instead. That is what DSCLG-11 now asserts.
- answered: IAFND-1: not mine — the code must change: `scripts/release.sh`: the non-git fail-closed error aborts the file before the different-version test runs. The DSCLG-2 test itself is right.
- answered: IAFND-2: not mine — the code must change: `scripts/release.sh`: same cause as IAFND-1. The newest-first assertion is DSCLG-2.
- answered: IAFND-3: not mine — the code must change: `scripts/release.sh`: it must fall back to an unlocked write outside git, as DSCLG-11 requires. That also restores the `release-wrapper-test.sh` and `--ship` tests that now fail.
