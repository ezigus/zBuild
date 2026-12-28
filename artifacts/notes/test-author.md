# test-author hand-off (#2535)
All code/no-code SPECs have tagged assertions (DSADRM-1, DSADEN-1 are doc). TACHCK-1..6 fixed; records written to the reply file.
- tests/integration/release-sh-scheduled-test.sh, release-report-failure-test.sh, tests/lib/release-gh-fake.sh
Last run on the working copy: failing DSSCHP-1, DSCADN-1 (minor: report gets empty version and no cadence, reads VERSION),
DSRFAK-1, DSNOWN-1, DSNLIS-1. These are behaviour the code does not yet show, not test faults.
Nothing left.
