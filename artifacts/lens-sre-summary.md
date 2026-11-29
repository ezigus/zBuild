## review-lens-sre — fail

- found: medium: Any failure of `git rev-parse` silently drops the lock. The answer given last time, that the design decided on no warning, does not resolve this. That decision covers a CHANGELOG outside any checkout. It does not cover a real checkout where git fails, and the deliberate fail-open leaves no event or status line. (scripts/release.sh)

- score: 6
