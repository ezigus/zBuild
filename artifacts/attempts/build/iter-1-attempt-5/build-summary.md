## build — pass

- changed .github/workflows/release.yml, docs/adr/ADR-048-releases.md, scripts/lib/release-issue.sh, scripts/lib/release-lock.sh, scripts/lib/release-notes.sh, scripts/lib/versioning/initiative-count.sh (+110 / -41)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: done — scripts/lib/release-issue.sh |         release_lock_take "$_RELISSUE_LOCK" || return 1 (holds)
- DSSTEP-2: done — scripts/lib/release-notes.sh | release_notes_maintainer() { (holds)
- DSSTEP-3: done — scripts/release.sh | issue_num="$(release_issue_ensure "$version" "$_RELEASE_SINCE")" || exit 1 (holds)
- DSSTEP-4: done — scripts/lib/release-ship.sh | release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}" \ (holds)
- DSSTEP-5: done — scripts/release-report-failure.sh | release_issue_comment "$num" "The ${job} job failed: ${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}" (holds)
- DSSTEP-6: done — .github/workflows/release.yml |         if: failure() && inputs.dry_run != true (holds)
- DSSTEP-7: done — .github/workflows/zbuild-release-scheduled.yml | issues: write (holds)
- DSSTEP-8: done — docs/adr/ADR-048-releases.md | - §1 → `tests/unit/compute-version-test.sh`; `tests/integration/release-lock-test.sh` (`DSVERS-1`, the count of releases); `tests/integration/release-version-count-test.sh` (`DSCOUNT-1`, `DSCOUNT-2`, `DSNOLESS-1`, `DSCFAIL-1`, `DSDCNT-1`)
- DSSTEP-9: done — scripts/lib/versioning/initiative-count.sh |     n=$(( n - own )) (holds)
- DSSTEP-10: done — scripts/lib/release-lock.sh |     local sha out ref="${1:-$_RL_REF}" (holds)
