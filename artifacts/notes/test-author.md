# test-author notes

Both test files are written: release-sh-scheduled-test.sh (DSRISU, DSRLST, DSRRRN, DSROLD, DSRSRF, DSRCLS, DSRCLF, DSRFAK) and release-report-failure-test.sh (DSRFRP, DSRFRO, DSRFRX, DSRYML, DSRYMP). DSRADR is doc, so it has no test.

This try:
- Removed the unasked checks: the DSRFRX-1 status line and the DSRYML-1 one-step count.
- Loosened the DSROLD-1 search check so it no longer needs the quoted form.
- DSRCLF-1 passes on the old code, so it is raised as TADONE with a quote from scripts/lib/release-ship.sh.

Nothing is left.
