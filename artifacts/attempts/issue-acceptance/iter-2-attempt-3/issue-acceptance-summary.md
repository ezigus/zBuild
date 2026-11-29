## issue-acceptance — pass

- judged the change against the issue: every requirement is met

- every requirement the issue states is met by the change
- answered: IAFND-1: done — `_release_prepend_changelog` now takes the lock only when `_gd` is non-empty. A CHANGELOG outside a git checkout writes unlocked, and a "not a git repository" error no longer aborts the call. That resolves it.
- answered: IAFND-2: done — it has the same cause as IAFND-1 and the same guard fixes it. That resolves it.
- answered: IAFND-3: done — the test verdict is now pass, so the failing-test finding no longer holds.
- answered: IAFND-4: done — the test verdict is pass, so `release-sh-test.sh` is not failing. RQLOCK-17 holds.
