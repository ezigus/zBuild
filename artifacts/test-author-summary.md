## test-author — pass

- tests for DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: RLTESTS-4: done — DSCLG-8 now runs with a real `flock` held by another process and a zero wait, so only the unlocked path can succeed.
- answered: RLTESTS-5: wrong — the lock-timeout tests (DSCLG-3 and DSCLG-4) prove the lock deterministically with a held lock and a zero wait. The race tests are a behavioural check on top and run 12 rounds each. A scheduler-free version would need a seam inside the unlocked code, and the requirements don't ask for one.
- answered: RLTESTS-6: not mine — the ADR-041 amendment's Enforced-by list is `docs/adr/ADR-041-flock-serialization-chokepoint.md`, which is not a test file. Tests `[DSCLG-11]`, `[DSCLG-12]` and `[DSCLG-13]` exist and carry those tags. The file name changed, so the ADR also needs to point at `release-sh-changelog-lock-test.sh`.
- answered: RLRULES-3: done — the new lock cases moved to `release-sh-changelog-lock-test.sh`, so no test file is over 500 lines. `scripts/release.sh` is code, not mine.
