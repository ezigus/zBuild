## test-author — unusable

- changed 2 test file(s); 1 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: RLTESTS-7: done — DSCLG-2 now forces the two calls to overlap before the `mv` (the bounded spin above). It fails on the base code every time and passes with the lock. DSCLG-1 is the already-done requirement and stays as it was.
- answered: RLSCOPE-3: done — I restored `tests/integration/release-sh-test.sh` to the pre-change copy, so the blank-line edit is gone.
