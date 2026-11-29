## review-lens-security — pass

- found: low: If `git rev-parse` fails inside a real checkout, the write runs unlocked with no message, so the race this change closes comes back without any sign. A fail-closed writer that ignores this failure is inconsistent. (scripts/release.sh)

- score: 9
