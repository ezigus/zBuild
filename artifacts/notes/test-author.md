# test-author notes (#1762)
All SPECs (DSONEI/DSTEST/DSENFC/DSLIST/DSKEEP/DSABSN-1) are in tests/integration/one-install-path-test.sh
(31 checks pass on this tree; shellcheck clean; 340+ lines, under 500).
tests/unit/installer-test.sh is deleted with its durations line.
DSONEI-1 search judges a script as a whole (names zbuild + command dir + placing command, or
fetch + repo + unpack/run); on base-code it finds only install.sh and the removed installer.
Lens findings about its gaps are answered in scratch/test-author/test-author-reply.txt.
The test must never spell the removed script's name.
Nothing left to do.
