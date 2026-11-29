## test-author — pass

- tests for DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-10, DSCLG-9

- the test files, and the requirements each covers:
- tests/integration/release-sh-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-10
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TAFND-3: wrong — the contract now marks DSCLG-1 as [done], i.e. the old code already meets it, so the test passes on both old and new code. That is what the contract asks for, so the test stays.
