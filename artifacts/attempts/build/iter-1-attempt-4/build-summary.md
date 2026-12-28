## build — unusable

- changed .github/workflows/release.yml, docs/adr/ADR-048-releases.md, scripts/lib/release-issue.sh, scripts/lib/release-lock.sh, scripts/lib/release-notes.sh, scripts/lib/versioning/initiative-count.sh (+109 / -40)

- over 1 pass(es), 1 iteration(s)
- DSSTEP-1: done — scripts/lib/release-issue.sh |         release_lock_take "$_RELISSUE_LOCK" || return 1
- DSSTEP-2: done — scripts/lib/release-notes.sh | release_notes_maintainer() {
- DSSTEP-3: done — scripts/release.sh | issue_num="$(release_issue_ensure "$version" "$_RELEASE_SINCE")" || exit 1 (holds)
- DSSTEP-4: done — scripts/lib/release-ship.sh | release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}" \ (holds)
- DSSTEP-5: done — scripts/release-report-failure.sh | release_issue_comment "$num" "The ${job} job failed: ${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}" (holds)
- DSSTEP-6: done — .github/workflows/release.yml |         if: failure() && inputs.dry_run != true
- DSSTEP-7: done — .github/workflows/zbuild-release-scheduled.yml | issues: write (holds)
- DSSTEP-8: done — docs/adr/ADR-048-releases.md | - **Empty week.** A week is skipped only when nothing has merged since the last release tag and no issue but a release's own has closed, so merged work is released whether or not an issue closed. A failed closed-issue lookup is an unknown count, never zero, and stops the release.
- DSSTEP-9: done — scripts/lib/versioning/initiative-count.sh |     n=$(( n - own ))
- DSSTEP-10: done — scripts/lib/release-lock.sh |     local sha out ref="${1:-$_RL_REF}"
