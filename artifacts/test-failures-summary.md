# Test stage summary

- failed: tests/integration/release-sh-test.sh
- verdict: fail
- passed: 8
- failed: 1
- exit_code: 1

## Failing files

- tests/integration/release-sh-test.sh — ✗ [DSCLG-10] check inside the lock: exit zero and section reported skipped — output missing: RC=0 SKIPPED=1 (and 1 more failing check in this file)

## Failing lines (extracted)

```
  ✗ [DSCLG-10] check inside the lock: exit zero and section reported skipped ⏎ output missing: RC=0 SKIPPED=1
  ✗ [DSCLG-10] check inside the lock: exit zero and section reported skipped
unit: FAIL tests/integration/release-sh-test.sh
  ✓ [DSCLG-11] no zbuild-changelog.lock created in the directory
  ✓ [DSCLG-9] idempotent re-run through the locked writer exits 0 and is skipped
  ✓ [DSCLG-9] idempotent re-run leaves exactly one section, CHANGELOG unchanged
  ──────────────────────────────────────────
  1 of 54 tests failed
```

## The checks of this run
- the acceptance check failed: the acceptance check failed — DSCLG-10: its test does not pass on the new code — the code or the test is wrong
