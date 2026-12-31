## build_test_cycle — round 3

- design: skipped — nothing waits on it
- test-author: pass — 5 test file(s) hold its assertions (tests/integration/release-issue-publish-test.sh, tests/integration/release-issue-test.sh, tests/integration/release-report-failure-test.sh, tests/integration/release-report-workflow-test.sh, tests/integration/release-version-count-test.sh), 1 changed this try; acceptance assertions for 26 SPEC(s) from the plan's SPECs
- build: error — reply_unusable: line 2: BUCHCK-1 is a finding of yours: An answer to a finding of yours has no fix: line; the reply is empty: write your records and answers, or LOOP_COMPLETE alone when there is nothing to raise
- test: fail — 53 of 21267 tests failed; the acceptance check failed: the acceptance check failed — DSOPEN-1/DSSCHD-1/DSLIST-1/DSMENT-1/DSOWNR-1/DSNOMN-1/DSNOMF-1/DSPRNO-1/DSRRUN-1/DSTTLE-1/DSFAIL-1/DSPFAL-1/DSCKOU-1/DSPRIS-1/DSCLOS-1/DSCLAU-1/DSNOCC-1/DSHAND-1/tests/integration/release-issue-test.sh/tests/integration/release-issue-test.sh: its test does not pass on the new code — the code or the test is wrong
- issue-acceptance: fail — judged the change against the issue: 2 finding(s) — RQTEST-1 unmet, IAHELP-1 (a part nothing asks for) (1 question(s) asked)
