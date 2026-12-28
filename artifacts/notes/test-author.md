# test-author hand-off (#2535)
All code/no-code SPECs have tagged tests (DSADRM-1, DSADEN-1 are doc). Reply file written; TACHCK-8 and TACHCK-9 fixed.
Files: tests/integration/release-issue-test.sh, release-report-failure-test.sh, release-report-workflow-test.sh,
release-version-count-test.sh (DSDCNT-1), tests/lib/release-gh-fake.sh.
release-report-workflow-test.sh on the current worktree: 39/43 pass. The four failing DSDRYR-1 lines are a gap in the
change, not the test: the preparing job's report step still runs on a dry run. The step's `if` needs a dry_run term
(or its run/env must pass `${{ inputs.dry_run }}` so the script skips).
