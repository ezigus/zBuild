## test-author — unusable

- changed 1 test file(s); 3 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/integration/release-sh-changelog-lock-test.sh — DSCLG-1, DSCLG-2, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-14, DSCLG-12, DSCLG-13, DSCLG-10, DSCLG-9
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
- answered: TAFND-13: done — the DSCLG-14 test in `tests/integration/release-sh-changelog-lock-test.sh` now takes a copy of the CHANGELOG before the call and runs the call with a `git` shim whose `rev-parse` fails with "Permission denied". It asserts three things, each as its own tagged line. The call exits non-zero. Its combined output names the lock. The CHANGELOG is byte-for-byte unchanged, checked with `cmp`. I did not run the file, as instructed.
- answered: RLTESTS-7: done — an earlier try this round changed it. DSCLG-2 uses `_dsclg_overlap_pair`, which holds each call just before its `mv` until the other call reaches its own. The wait is a bounded spin on a counter, not a clock. Without the lock, both calls have read the file by then, so the later `mv` drops the earlier section every time. DSCLG-1 is the already-done requirement and is not meant to fail on the old code.
- answered: RLSCOPE-3: done — an earlier try this round restored `tests/integration/release-sh-test.sh` to the pre-change copy. `git status` shows only `release-sh-changelog-lock-test.sh` as modified under `tests`.
