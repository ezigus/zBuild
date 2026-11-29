## test-author — pass

- tests for DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-5, DSCLG-6, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TAFND-19: done — in the DSCLG-8 block, the code that releases the lock holder (`echo go > "$_nf_fifo"` and `wait "$_nf_pid"`) is now under its own `# Cleanup — release the holder` heading. It sits after the Then assertion, so the When no longer contains cleanup. I did not run the test file.
- answered: RLTESTS-7: done — an earlier try already changed this. The DSCLG-2 and DSCLG-1 blocks use the forced overlap (`_dsclg_overlap_pair`), so without the lock they lose a section every time, not by timing. The 12 timing-dependent rounds are gone.
- answered: RLSCOPE-3: done — an earlier try restored `release-sh-test.sh`. `git status` shows no edit to it.
