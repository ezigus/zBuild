## test-author — unusable

- 5 test file(s) hold its assertions (tests/integration/release-issue-test.sh, tests/integration/release-report-failure-test.sh, tests/integration/release-report-workflow-test.sh, tests/integration/release-sh-ship-test.sh, tests/integration/release-version-count-test.sh), 5 changed this try; 4 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/integration/release-issue-test.sh — DSRISU-1, DSRLST-1, DSNOWN-1, DSNLIS-1, DSRRRN-1, DSRSRF-1, DSRCLS-1, DSRCLF-1, DSRFAK-1, DSLONG-1, DSPOSE-1, DSPOSC-1, DSPOSN-1, DSNTFY-1, DSRACE-1, DSLAGR-1, DSCLSF-1, DSCLSS-1, DSPING-1
- tests/integration/release-report-failure-test.sh — DSRLST-1, DSROLD-1, DSRFRP-1, DSRFRO-1, DSRFRX-1, DSSRFR-1, DSPOSF-1, DSNTFR-1, DSRACR-1, DSHELD-1, DSTWIC-1, DSMANY-1
- tests/integration/release-sh-ship-test.sh — DSRCLS-1
- tests/integration/release-report-workflow-test.sh — DSRYML-1, DSRYMP-1, DSSCHP-1, DSCADN-1, DSMRGF-1, DSDRYR-1
- tests/integration/release-version-count-test.sh — DSDCNT-1, DSUNCP-1
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
