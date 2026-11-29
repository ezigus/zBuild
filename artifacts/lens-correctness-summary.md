## review-lens-correctness — pass

- found: low: A set but non-numeric `ZBUILD_CHANGELOG_LOCK_WAIT`, such as `5s` or `-1`, silently becomes 30. The design dropped digit validation, and DSCLG-12 says a set value is the wait the call uses. (scripts/release.sh)

- score: 9
