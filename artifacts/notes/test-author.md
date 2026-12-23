# test-author notes (#1762)
All SPECs (DSONEI/DSTEST/DSENFC/DSLIST/DSKEEP/DSABSN-1) are in tests/integration/one-install-path-test.sh.
tests/unit/installer-test.sh is deleted with its durations line.
DSONEI-1 was narrowed by design: the test only checks the removed script is not there to run
(the earlier general installer search is removed).
The test must never spell the removed script's name.
Findings answered in scratch/test-author/test-author-reply.txt. Nothing left to do.
