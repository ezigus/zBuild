# Test stage summary

- failed: tests/integration/release-report-failure-test.sh
- verdict: fail
- passed: 21422
- failed: 2
- exit_code: 1

## Failing files

- tests/integration/release-report-failure-test.sh — [#2535/DSCLSG-1] the issue no longer carries the claim label — expected: no, got: yes (and 1 more failing test in this file)

## Failing tests

```
failed | tests/integration/release-report-failure-test.sh | [#2535/DSCLSG-1] the issue no longer carries the claim label | expected: no, got: yes
failed | tests/integration/release-report-failure-test.sh | tests/integration/release-report-failure-test.sh | exited 1:   ✓ it holds the first job's comment ⏎   ✓ and the second job's ⏎   ✓ with no owner preset, the issue @mentions the repository's owner ⏎   ────────────────────────────────────────── ⏎   1 of 61 tests failed ⏎   ✗ [#2535/DSCLSG-1] the issue no longer carries the claim label
```

## The checks of this run
- the acceptance check failed: the acceptance check failed — DSCLSG-1: its test does not pass on the new code — the code or the test is wrong
