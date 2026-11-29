## test-author — unusable

- changed 0 test file(s); 1 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/integration/release-sh-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TAFND-8: done — DSCLG-9 was rewritten as the new SPEC: a CHANGELOG already holding V's section, a second `_release_prepend_changelog` call, exit 0 with the skip reported, and the CHANGELOG byte-for-byte unchanged. The assertions are in `tests/integration/release-sh-test.sh`.
- answered: TEFND-1: done — the file now has assertions tagged `[DSCLG-9]`.
- answered: TEFND-3: not mine — the code must change: `scripts/release.sh`: `_release_prepend_changelog` must write unlocked outside a git checkout, as DSCLG-11 requires. Today it errors with "no git dir found". That stops `release-sh-test.sh` before the DSCLG-2, 3, 4, 7 and 10 assertions run.
- answered: IAFND-1: not mine — the code must change: `scripts/release.sh`: the non-git fail-closed error aborts the file before the different-version test runs. The DSCLG-2 test itself is right.
- answered: IAFND-2: not mine — the code must change: `scripts/release.sh`: same cause as IAFND-1. The newest-first assertion is DSCLG-2.
- answered: IAFND-3: not mine — the code must change: `scripts/release.sh`: it must fall back to an unlocked write outside git, as DSCLG-11 requires. That also restores the `release-wrapper-test.sh` and `--ship` tests that now fail.
