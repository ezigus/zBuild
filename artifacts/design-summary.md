## design — fail

- the design fails 3 check(s)

The findings are in design's result. This try is kept as the working copy for the next run; design.md is unchanged.
- answered: DSFND-10: done — DSCLG-12 and DSCLG-13 now demand that the wait value reaches `flock -w`: the set value, and 30 when unset. I did not add a case where a held lock times out after a positive wait. That would make a test wait on a clock, which RQLOCK-9 forbids.
- answered: DSFND-11: done — I dropped the held-lock-released scenario from DSCLG-12, since the old code already skips on an existing section. DSCLG-12 now checks the wait value passed to `flock`.
- answered: DSFND-12: done — I dropped DSCLG-13's duplicate scenario and gave it its own action (the unset default, checked at `flock -w`). DSCLG-10 stays as the single held-lock-released case.
