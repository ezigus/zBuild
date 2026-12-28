## test-author — unusable

- its reply could not be used, even when asked again: line 5: TADONE is about DSRCLF-1, which is no [code] SPEC: only a [code] SPEC's test must fail on the code from before this change, so only it can be already met — write its test

- the test files, and the requirements each covers:
- tests/integration/release-sh-scheduled-test.sh — DSRISU-1, DSRLST-1, DSRRRN-1, DSROLD-1, DSRSRF-1, DSRCLS-1, DSRCLF-1, DSRFAK-1
- tests/integration/release-report-failure-test.sh — DSRFRP-1, DSRFRO-1, DSRFRX-1, DSRYML-1, DSRYMP-1
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
