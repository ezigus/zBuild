## test-author — unusable

- 6 test file(s) hold its assertions (tests/integration/release-issue-publish-test.sh, tests/integration/release-issue-test.sh, tests/integration/release-report-failure-test.sh, tests/integration/release-report-workflow-test.sh, tests/integration/release-sh-ship-test.sh, tests/integration/release-version-count-test.sh), 1 changed this try; 3 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/integration/release-issue-test.sh — DSRISU-1, DSFIND-1, DSRRRN-1, DSRLST-1, DSSRFR-1, DSNTCF-1, DSNTFD-1, DSNTFY-1, DSNLIS-1, DSNOWN-1, DSNOLK-1, DSOUTW-1, DSBODY-1, DSBODF-1
- tests/integration/release-report-failure-test.sh — DSFIND-1, DSRRRN-1, DSRFRP-1, DSRFRO-1, DSSRFR-1, DSRFRX-1, DSCLAM-1, DSCLAR-1, DSNOLR-1, DSMENT-1, DSMENF-1, DSCLSG-1
- tests/integration/release-issue-publish-test.sh — DSRFRP-1, DSRCLS-1, DSSRFR-1, DSCLAR-1, DSCLAP-1, DSNOLP-1
- tests/integration/release-report-workflow-test.sh — DSRFRP-1, DSCVER-1, DSRFRO-1, DSNORN-1, DSSCHD-1, DSHAND-1, DSPUBV-1
- tests/integration/release-sh-ship-test.sh — DSRCLS-1
- tests/integration/release-version-count-test.sh — DSDCNT-1, DSUNCP-1
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
