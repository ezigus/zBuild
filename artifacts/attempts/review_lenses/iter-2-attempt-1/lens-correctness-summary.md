## review-lens-correctness — fail

- reviewed the change through the correctness lens: found no problem

- suspected, not confirmed: The lock is released only on the skip path and after the final `mv`. If `mktemp` or the write loop fails between lock and `mv` (for example a full disk), the function returns or exits under `set -e` with the temp file left behind. The lock fd then closes when the process exits, so that part is harmless. A leftover `.changelog.XXXXXX` file in the working tree would make `--ship`'s dirty-tree preflight refuse the next run. The code before the change had the same leftover-file behaviour, so this is not new. (scripts/release.sh: "mv "$tmp" "$path"") — what would confirm it: Force `mktemp` or the write loop to fail in a temp repo, then check `git status --porcelain` and whether the lock is still held.
- score: 9
