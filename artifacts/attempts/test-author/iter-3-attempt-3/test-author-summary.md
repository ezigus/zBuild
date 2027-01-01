## test-author — pass

- tests for DSOPEN-1, DSSCHD-1, DSLIST-1, DSMENT-1, DSOWNR-1, DSNOMN-1, DSNOMF-1, DSPRNO-1, DSRRUN-1, DSPRWN-1, DSFIND-1, DSFRPT-1, DSKEEP-1, DSFAIL-1, DSPFAL-1, DSCKOU-1, DSPRIS-1, DSPUBF-1, DSLOST-1, DSDRYI-1, DSDRYF-1, DSCLOS-1, DSCLAU-1, DSHAND-1, DSNOCP-1, DSNOCH-1, DSNOCC-1, DSNOTE-1, DSEMPT-1, DSDCNT-1, DSADRD-1, DSAUTH-1, DSNOLS-1

- the test files, and the requirements each covers:
- tests/integration/release-issue-test.sh — DSOPEN-1, DSSCHD-1, DSLIST-1, DSMENT-1, DSOWNR-1, DSNOMN-1, DSPRNO-1, DSRRUN-1, DSFIND-1, DSDRYI-1, DSNOCP-1, DSNOTE-1, DSEMPT-1, DSAUTH-1
- tests/integration/release-report-failure-test.sh — DSLIST-1, DSNOMF-1, DSPRWN-1, DSFRPT-1, DSKEEP-1, DSFAIL-1, DSPFAL-1, DSCKOU-1, DSPRIS-1, DSPUBF-1, DSNOCH-1, DSNOLS-1
- tests/integration/release-report-workflow-test.sh — DSLOST-1, DSDRYF-1
- tests/integration/release-issue-publish-test.sh — DSCLOS-1, DSCLAU-1, DSHAND-1, DSNOCC-1
- tests/integration/release-version-count-test.sh — DSDCNT-1
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
