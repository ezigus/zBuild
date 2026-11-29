## design — fail

- the design fails 1 check(s)

The findings are in design's result. This try is kept as the working copy for the next run; design.md is unchanged.
- answered: DSFND-13: done — I removed the digit-validation wording from the decision and from the outside-assumptions line. The decision now commits only to a wait set by `ZBUILD_CHANGELOG_LOCK_WAIT`, default 30, passed to `flock -w`.
- answered: DSFND-14: done — DSCLG-12's Given now says only that the wait setting is 7. Its Then says the lock wait the call uses is 7 seconds, and the call exits zero. The mention of a recording `flock` stand-in is gone.
- answered: DSFND-15: done — DSCLG-13 gets the same treatment. Its Given says only that the setting is unset. Its Then says the lock wait the call uses is 30 seconds, and the call exits zero.
