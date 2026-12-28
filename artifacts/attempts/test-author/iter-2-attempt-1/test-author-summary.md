## test-author — unusable

- 2 test file(s) hold its assertions (tests/integration/release-report-failure-test.sh, tests/integration/release-sh-scheduled-test.sh), 3 changed this try; 1 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/integration/release-sh-scheduled-test.sh — DSRISU-1, DSRLST-1, DSNOWN-1, DSNLIS-1, DSRRRN-1, DSRSRF-1, DSRCLS-1, DSRCLF-1, DSRFAK-1
- tests/integration/release-report-failure-test.sh — DSROLD-1, DSRFRP-1, DSRYML-1, DSRYMP-1, DSSCHP-1, DSRFRO-1, DSCADN-1, DSRFRX-1, DSSRFR-1, DSMRGF-1
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
