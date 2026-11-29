## review-lens-sre — fail

- found: medium: Any failure of `git rev-parse` drops the lock, and nothing says so. Only "not in a checkout" is a safe reason to skip it. A real checkout where git fails looks the same, for example a missing `git`, a `safe.directory` refusal or a corrupt repo. The release then writes the CHANGELOG with no lock, and stderr is discarded. (scripts/release.sh)

- score: 6
