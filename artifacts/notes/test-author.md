# test-author notes (#1762)
All SPECs (DSONEI/DSTEST/DSENFC/DSLIST/DSKEEP/DSABSN-1) are in tests/integration/one-install-path-test.sh
(32 checks pass on this tree; shellcheck clean; 364 lines, under 500).
tests/unit/installer-test.sh is deleted with its durations line.
DSONEI-1 search: candidates = (names zbuild + command dir) or (fetch + names ezigus/zbuild), minus a
reviewed list in the test; on base-code only install.sh and the removed installer remain.
Findings answered in scratch/test-author/test-author-reply.txt (CHANGELOG ones are design-part's).
The test must never spell the removed script's name.
Nothing left to do.
