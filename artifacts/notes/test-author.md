# test-author notes (#1762)
All SPECs (DSONEI/DSTEST/DSENFC/DSLIST/DSKEEP/DSABSN-1) are in tests/integration/one-install-path-test.sh:
31/31 pass on this tree, shellcheck clean; on pre-change code DSONEI/DSTEST/DSABSN/DSENFC fail as intended.
tests/unit/installer-test.sh is deleted with its durations line. Lens findings answered in
scratch/test-author/test-author-reply.txt (LCCHLG-1 -> design; LTADRE-1 -> not-mine).
The test must never spell the removed script's name (DSDECI-5). Nothing left to do.
