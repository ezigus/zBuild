## review-lens-sre — pass

- found: low: A malformed `ZBUILD_CHANGELOG_LOCK_WAIT` (for example `5s` or `-1`) is silently replaced by 30 seconds, so the operator's setting is ignored with no status line. (scripts/release.sh)

- score: 8
