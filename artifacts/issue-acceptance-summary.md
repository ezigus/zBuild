## issue-acceptance — pass

- judged the change against the issue: every requirement is met

- every requirement the issue states is met by the change
- answered: IAFND-1: done — the lock in `scripts/release.sh` is now guarded by `if [[ -n "$_gd" ]]`, so a CHANGELOG with no git dir is written unlocked and the abort is gone.
- answered: IAFND-2: done — it had the same cause as IAFND-1, and the same guard fixes it.
- answered: IAFND-3: done — the test verdict is now pass, and the reworked DSCLG-10 wait loop no longer fails.
- answered: IAFND-4: done — `tests/integration/release-sh-test.sh` passes, so RQLOCK-17 holds.
