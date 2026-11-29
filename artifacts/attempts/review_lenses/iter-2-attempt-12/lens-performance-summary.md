## review-lens-performance — pass

- found: low: Each call to `_release_prepend_changelog` now starts one extra `git` process and a command-substitution subshell, and it starts them even when the version section already exists and the call will skip. (scripts/release.sh)

- score: 9
