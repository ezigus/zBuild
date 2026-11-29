## review-lens-tests — pass

- found: low: The same-version overlap test also passes on code without the lock. Both calls read the original file and each writes one section for the same version. The later `mv` replaces the earlier file, so the count is still 1 and `[1.0.0]` is still present. (tests/integration/release-sh-changelog-lock-test.sh)

- score: 8
