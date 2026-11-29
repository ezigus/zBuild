## review-lens-red-team — pass

- found: low: A failed `git rev-parse` inside a real checkout is treated the same as "not in a checkout", so the write runs unlocked and nothing is logged. The lock safeguard is silently turned off. (scripts/release.sh)

- score: 8
