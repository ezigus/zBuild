## test-author — fail

- DSCLG-1 already met by the code from before this change — its status must change

- the test files, and the requirements each covers:
- tests/integration/release-sh-test.sh — DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TAFND-1: done — DSCLG-4 now copies the CHANGELOG to a file before the call and compares it afterwards with `cmp -s`, which is byte-for-byte.
- answered: TAFND-2: done — the DSCLG-1 test is removed, because the old code already leaves one section (reported as already_done above).
