## test-author — fail

- DSRCLF-1 already met by the code from before this change — its status must change; notes: line 6: kind of TADONE-1 is a finding's field: only your stage's check changes it; line 7: about of TADONE-1 is a finding's field: only your stage's check changes it

- the test files, and the requirements each covers:
- tests/integration/release-sh-scheduled-test.sh — DSRISU-1, DSRRRN-1, DSROLD-1, DSRSRF-1, DSRCLS-1, DSRCLF-1
- tests/integration/release-report-failure-test.sh — DSRFRP-1, DSRFRO-1, DSRFRX-1, DSRYML-1, DSRYMP-1
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
