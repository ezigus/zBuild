## build — unusable

- changed .github/workflows/release.yml, .github/workflows/zbuild-release-scheduled.yml, docs/adr/ADR-048-releases.md, scripts/lib/release-notes.sh, scripts/release-report-failure.sh, scripts/release.sh (+29 / -15)

- over 1 pass(es), 1 iteration(s)
- DSSTEP-1: done — scripts/lib/release-issue.sh | release_issue_ensure() {
- DSSTEP-2: done — scripts/lib/release-notes.sh | # A release's own issue becomes an empty row, which every reader skips and
- DSSTEP-3: done — scripts/release.sh |         printf 'ZBUILD_RELEASE_ISSUE=%s\n' "$issue_num" >> "$GITHUB_ENV"
- DSSTEP-4: done — scripts/lib/release-ship.sh |                 || warn "release: could not close the release issue #${issue_num}"
- DSSTEP-5: done — scripts/release-report-failure.sh |     local job="$1" merged="$2" num="${ZBUILD_RELEASE_ISSUE:-}" version
- DSSTEP-6: done — .github/workflows/release.yml |         run: bash scripts/release-report-failure.sh publish --merged
- DSSTEP-7: done — .github/workflows/zbuild-release-scheduled.yml |   issues: write
- DSSTEP-8: done — docs/adr/ADR-048-releases.md |   - Release issue → `tests/integration/release-sh-scheduled-test.sh` (`DSRISU-1`, `DSRLST-1`, `DSNOWN-1`, `DSNLIS-1`, `DSRRRN-1`, `DSRSRF-1`, `DSRCLS-1`, `DSRCLF-1`, `DSRFAK-1`); `tests/integration/release-report-failure-test.sh` (`DSROLD-1`, `DSSRFR-1`, `DSRFRP-1`, `DSRFRO-1`, `DSCADN-1`, `DSMRGF-1`, `DSRFRX-1`, `DSRYML-1`, `DSRYMP-1`, `DSSCHP-1`)
