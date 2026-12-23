# test-author notes (#1762)
All 5 SPECs written (DSONEI-1, DSTEST-1, DSENFC-1, DSLIST-1, DSKEEP-1) in
tests/integration/one-install-path-test.sh. tests/unit/installer-test.sh is deleted, with its line in
tests/test-durations.tsv. Nothing left to write.
TACHCK-1 (own check, about DSDOCS-1) holds and waits on design: the repo-wide absence of the removed
script's name needs a SPEC of its own. No test for it until such a SPEC is in the contract.
The test must never spell the removed script's name (DSDECI-5).
