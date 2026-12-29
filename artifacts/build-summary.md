## build — pass

- changed docs/adr/ADR-048-releases.md, scripts/lib/release-issue.sh, scripts/lib/release-lock.sh, scripts/lib/release-notes.sh, scripts/lib/release-ship.sh (+29 / -24)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: done — scripts/lib/release-issue.sh |         --json number,title --limit "$_RN_ALL" 2> "$err")" || rc=$? (holds)
- DSSTEP-2: done — scripts/lib/release-notes.sh |         --assignee "$who" --json "number,title,assignees,closedAt" --jq "$jq_count" --limit "$_RN_ALL" (holds)
- DSSTEP-3: done — scripts/release.sh | issue_num="$(release_issue_ensure "$version" "$_RELEASE_SINCE")" || exit 1 (holds)
- DSSTEP-4: done — scripts/lib/release-ship.sh |             warn "release: could not look up the release issue for v${version}; it may still be open" (holds)
- DSSTEP-5: done — scripts/release-report-failure.sh | release_issue_comment "$num" "The ${job} job failed: ${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}" (holds)
- DSSTEP-6: done — .github/workflows/release.yml |         if: failure() && inputs.dry_run != true (holds)
- DSSTEP-7: done — .github/workflows/zbuild-release-scheduled.yml | issues: write (holds)
- DSSTEP-8: done — docs/adr/ADR-048-releases.md |   - Release issue → `tests/integration/release-issue-test.sh` (`DSRISU-1`, `DSRLST-1`, `DSNOWN-1`, `DSNLIS-1`, `DSRRRN-1`, `DSRSRF-1`, `DSRCLS-1`, `DSRCLF-1`, `DSCLSF-1`, `DSCLSS-1`, `DSRFAK-1`, `DSLONG-1`, `DSPOSE-1`, `DSPOSC-1`, `DSPOSN-1`, `DSNTFY-1`, `DSRACE-1`, `DSLAGR-1`, `DSPING-1`); `tests/integration/release-report-failure-test.sh` (`DSROLD-1`, `DSSRFR-1`, `DSRFRP-1`, `DSRFRO-1`, `DSRFRX-1`, `DSPOSF-1`, `DSNTFR-1`, `DSRACR-1`, `DSHELD-1`, `DSTWIC-1`, `DSMANY-1`); `tests/integration/release-report-workflow-test.sh` (`DSRYML-1`, `DSRYMP-1`, `DSSCHP-1`, `DSCADN-1`, `DSMRGF-1`, `DSDRYR-1`); `tests/integration/release-version-count-test.sh` (`DSDCNT-1`, `DSUNCP-1`) (holds)
- DSSTEP-9: done — scripts/lib/versioning/initiative-count.sh |     n=$(( n - own )) (holds)
- DSSTEP-10: done — scripts/lib/release-lock.sh |     local sha out ref="${1:-$_RL_REF}"
- DSSTEP-11: done — scripts/lib/release-issue.sh |         num="$(release_issue_find "$1")" || rc=1 (holds)
- DSSTEP-12: done — docs/adr/ADR-048-releases.md |   - Release issue → `tests/integration/release-issue-test.sh` (`DSRISU-1`, `DSRLST-1`, `DSNOWN-1`, `DSNLIS-1`, `DSRRRN-1`, `DSRSRF-1`, `DSRCLS-1`, `DSRCLF-1`, `DSCLSF-1`, `DSCLSS-1`, `DSRFAK-1`, `DSLONG-1`, `DSPOSE-1`, `DSPOSC-1`, `DSPOSN-1`, `DSNTFY-1`, `DSRACE-1`, `DSLAGR-1`, `DSPING-1`); `tests/integration/release-report-failure-test.sh` (`DSROLD-1`, `DSSRFR-1`, `DSRFRP-1`, `DSRFRO-1`, `DSRFRX-1`, `DSPOSF-1`, `DSNTFR-1`, `DSRACR-1`, `DSHELD-1`, `DSTWIC-1`, `DSMANY-1`); `tests/integration/release-report-workflow-test.sh` (`DSRYML-1`, `DSRYMP-1`, `DSSCHP-1`, `DSCADN-1`, `DSMRGF-1`, `DSDRYR-1`); `tests/integration/release-version-count-test.sh` (`DSDCNT-1`, `DSUNCP-1`)
