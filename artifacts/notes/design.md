# design notes #2535
Reply complete in scratch/design/design-reply.txt. Nothing left.
Last change (IAAENT-1): new SPEC DSPING (listed titles mention no one) + decision; ZBUILD_RELEASE_MAINTAINER override removed (DSDECI-6, DSSTEP-2). Worktree code (release-notes.sh, ADR-048) still has the override.
Choices: own issue = exact title + assigned to maintainer (repo owner); lookup by assignee, full list (1000) = failed; separate release-issue lock ref; no report in dry run; D excludes own release issues.
Plan is relative to base-code; worktree holds a first implementation.
