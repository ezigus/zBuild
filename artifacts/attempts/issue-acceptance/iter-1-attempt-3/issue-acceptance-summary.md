## issue-acceptance — pass

- judged the change against the issue: every requirement is met

- every requirement the issue states is met by the change
- answered: IAFND-1: done — the `if [[ -n "$_gd" ]]` guard in `_release_prepend_changelog` writes a CHANGELOG with no git dir unlocked, so the abort is gone.
- answered: IAFND-2: done — it has the same cause as IAFND-1 and the same guard fixes it.
- answered: IAFND-3: done — the test verdict is now pass.
- answered: IAFND-4: done — `release-sh-test.sh` passes, so RQLOCK-17 holds.
