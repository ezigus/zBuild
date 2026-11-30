# Test stage summary

- failed: tests/integration/release-sh-changelog-lock-test.sh
- verdict: fail
- passed: 991
- failed: 1
- exit_code: 1

## Failing files

- tests/integration/release-sh-changelog-lock-test.sh — ✗ [DSCLG-2] different-version overlap lost or misplaced a section: # Changelog||Keep a Changelog header.||## [1.0.1.2]|- entry 1.0.1.2||## [1.0.0]|- first| (and 1 more failing check in this file)

## Failing lines (extracted)

```
  ✗ [DSCLG-2] different-version overlap lost or misplaced a section: # Changelog||Keep a Changelog header.||## [1.0.1.2]|- entry 1.0.1.2||## [1.0.0]|- first|
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.Z2Q1KJ/tests/integration/release-sh-changelog-lock-test.sh
  ✓ [DSCLG-12] call with a 7 second wait exits zero and writes the section
  ✓ [DSCLG-13] the default lock wait flock is given is 30 seconds
  ✓ [DSCLG-13] call with the default wait exits zero and writes the section
  ──────────────────────────────────────────
  1 of 23 tests failed
```
