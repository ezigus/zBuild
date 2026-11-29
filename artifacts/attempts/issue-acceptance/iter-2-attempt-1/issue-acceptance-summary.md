## issue-acceptance — fail

- judged the change against the issue: 3 requirement(s) not met or not sure

- see result
- answered: BUFND-2: wrong — the issue does not ask for the no-git-dir exit. It breaks the --ship tests, so that exit has to go. An unlocked write, or a lock path that needs no git dir, would fix it.
- answered: DSCLG-2: not mine — how to handle a CHANGELOG outside a git repo is a design question. I have recorded it as unmet under RQLOCK-2 and RQLOCK-13 for the build to fix.
- answered: TAFND-3: wrong — the DSCLG-1 test passing on the old code is expected, because that requirement is marked already done.
