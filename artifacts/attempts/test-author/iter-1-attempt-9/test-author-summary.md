## test-author — unusable

- changed 0 test file(s); 2 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TAFND-14: done — an earlier try already gave the DSCLG-1 test its own Given, When and Then comments, each directly above its own code. The repeated-rounds setup, the `_dsclg_pair` call and the section-count checks each sit under their own heading.
- answered: TAFND-15: done — an earlier try already gave the DSCLG-2 test separate Given, When and Then comments above its repo setup, the `_dsclg_overlap_pair` call and the checks.
- answered: TAFND-16: wrong — the DSCLG-1 test passes on the code from before this change. I ran the file against a copy of that code, and no DSCLG-1 assertion failed.
- answered: RLTESTS-7: done — an earlier try already made DSCLG-2 deterministic. `_dsclg_overlap_pair` holds each call just before its `mv` until the other call reaches its own. The wait is a bounded spin on a counter, not a clock. On the old code the DSCLG-2 assertion failed, because a section was lost. The DSCLG-1 same-version rounds are still a race, but DSCLG-1 is the already-done requirement and is not meant to fail on the old code.
- answered: RLSCOPE-3: done — `git diff` shows no change under `tests`, so `tests/integration/release-sh-test.sh` is back to its pre-change copy and the blank-line edit is gone.
