## review-lens-tests — fail

- found: medium: The answer to RLTESTS-5 does not resolve the finding. The concurrent different-version test is still a probabilistic 12-round race, so DSCLG-2 does not fail every time on code without the lock. (tests/integration/release-sh-changelog-lock-test.sh)

- score: 7
