# test-author hand-off
Written (not yet run, per stage rules):
- tests/lib/release-gh-fake.sh: fake gh keeping issues/comments/releases in $RGF_STATE (rgf_install/seed/count/field/comments/calls).
- tests/integration/release-sh-scheduled-test.sh (appended section): DSRISU-1, DSRRRN-1, DSROLD-1, DSRSRF-1, DSRCLS-1, DSRCLF-1.
- tests/integration/release-report-failure-test.sh (new): DSRFRP-1, DSRFRO-1, DSRFRX-1, DSRYML-1, DSRYMP-1.
DSRADR-1 / DSRENF-1 are doc: no test.
Left: only fix tests if a run reports them failing for a test-side reason.
