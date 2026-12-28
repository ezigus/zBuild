## build — unusable

- changed .github/workflows/release.yml, .github/workflows/zbuild-release-scheduled.yml, docs/adr/ADR-048-releases.md, scripts/lib/release-notes.sh, scripts/release-report-failure.sh, scripts/release.sh (+30 / -16)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: done — scripts/lib/release-issue.sh | release_issue_ensure() { (holds)
- DSSTEP-2: done — scripts/lib/release-notes.sh | # A release's own issue becomes an empty row, which every reader skips and (holds)
- DSSTEP-3: done — scripts/release.sh |         printf 'ZBUILD_RELEASE_ISSUE=%s\n' "$issue_num" >> "$GITHUB_ENV" (holds)
- DSSTEP-4: done — scripts/lib/release-ship.sh |                 || warn "release: could not close the release issue #${issue_num}" (holds)
- DSSTEP-5: done — scripts/release-report-failure.sh |     local job="$1" merged="$2" num="${ZBUILD_RELEASE_ISSUE:-}" version (holds)
- DSSTEP-6: done — .github/workflows/release.yml |         run: bash scripts/release-report-failure.sh publish --merged (holds)
- DSSTEP-7: done — .github/workflows/zbuild-release-scheduled.yml |   issues: write (holds)
- DSSTEP-8: done — docs/adr/ADR-048-releases.md | A release's own issue does not keep a week from being empty, and neither the release notes nor the issue's list names it.
