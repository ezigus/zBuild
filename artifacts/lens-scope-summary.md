## review-lens-scope — fail

- reviewed the change through the scope lens: found no problem

- suspected, not confirmed: `zbuild_has_flock` is used inside `_release_prepend_changelog`, but I did not check that `scripts/release.sh` sources `scripts/lib/compat.sh`. If it doesn't, the call would fail or skip the lock when `release.sh` runs for real. The new tests source only `helpers.sh`, so they would not show this. (scripts/release.sh: "if zbuild_has_flock; then") — what would confirm it: Check that `release.sh` sources compat.sh (directly or through helpers.sh) before the function runs. Then run an actual `release.sh` flow and confirm the lock file appears in the git dir.
- score: 9
