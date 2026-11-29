## test-author — pass

- tests for DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-10, DSCLG-9

- the test files, and the requirements each covers:
- tests/integration/release-sh-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TEFND-13: done — the `ps -p` pid list was malformed, so the blocked-caller wait could never succeed. I replaced it with a `ps -e` listing filtered in `awk`. The DSCLG-10 test and the whole file now pass.
- answered: IAFND-4: done — same `ps` fix as TEFND-13, in `tests/integration/release-sh-test.sh`. The file now passes in full, including the DSCLG-10 test.
- answered: BUFND-4: done — fixed the `ps` detection in the DSCLG-10 test.
- answered: BUFND-5: done — the only remaining failure was the `ps` detection, now fixed.
- answered: BUFND-6: done — the only red check was the DSCLG-10 `ps` detection, now fixed.
