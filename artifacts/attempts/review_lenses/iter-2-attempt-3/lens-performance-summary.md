## review-lens-performance — pass

- found: low: The locked write adds one command substitution (a subshell) and one `git` process to each `_release_prepend_changelog` call. The change does not check whether this stays within the process budgets that ADR-065 and `tests/e2e/fork-budget-test.sh` enforce. (scripts/release.sh)

- score: 9
