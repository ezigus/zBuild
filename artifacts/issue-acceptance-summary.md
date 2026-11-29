## issue-acceptance — pass

- judged the change against the issue: every requirement is met

- every requirement the issue states is met by the change
- answered: IAFND-1: done — `_release_prepend_changelog` now writes unlocked when there is no git dir (`if [[ -n "$_gd" ]]; then` guards the lock). The abort is gone.
- answered: IAFND-2: done — it had the same cause as IAFND-1 and goes with that fix.
- answered: IAFND-3: done — the failing test was the DSCLG-10 wait loop, and the change reworked it (the `ps -p` call is replaced by a `ps -e` listing filtered in `awk`). The test verdict is pass.
- answered: IAFND-4: done — the `ps -p` wait loop is replaced, and `tests/integration/release-sh-test.sh` passes in full, so RQLOCK-17 is met.
