## test-author — unusable

- changed 1 test file(s); 1 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TAFND-17: done — The DSCLG-1 block now has Given, When and Then comments, each directly above its own code. The same-version pair now uses the forced `_dsclg_overlap_pair`, so the run no longer depends on timing. I could not make it fail on the pre-change code, and it isn't required to.
- answered: TAFND-18: done — The DSCLG-2 block now has Given, When and Then comments, each directly above its own code. The repo setup, the overlapped call and the checks each sit under their own heading.
- answered: RLTESTS-7: done — DSCLG-2 already used the forced overlap, which loses a section every time without the lock. The DSCLG-1 same-version test no longer uses the 12 timing-dependent rounds; it is one round under the forced overlap. DSCLG-1 itself can't fail on the pre-change code, since the later `mv` replaces the file.
- answered: RLSCOPE-3: done — An earlier try already restored `release-sh-test.sh`. `git status` shows no edit to it.
