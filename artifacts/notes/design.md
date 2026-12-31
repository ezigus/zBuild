# Design notes, #2535

State: scratch/design/design-reply.txt holds the changes to the existing plan
(DSLIST-1, DSPRIS-1, new by-hand publish SPEC DSHAND, DSSTEP-3/5/7) answering
DSCOVR-1, DSCOVR-2, DSCHCK-1. Questions DSASKQ-1 and DSASKS-1 stay open.

Context: the worktree holds an earlier attempt (scripts/lib/release-issue.sh,
scripts/release-report-failure.sh) that looks the issue up by title and claims it;
the plan drops that and reads the number from the Release PR's description.
release.yml is near the 500-line limit.

Left: nothing.
