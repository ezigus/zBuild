## test-author — pass

- tests for DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9, DSCLG-15

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9, DSCLG-15
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: RLTESTS-8: done — added a DSCLG-1 assertion that exactly one of the two same-version calls reaches the write; an unserialised pair fails it, so it can now fail without the lock.
