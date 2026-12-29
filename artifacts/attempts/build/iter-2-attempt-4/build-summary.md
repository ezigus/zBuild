## build — pass

- changed docs/adr/ADR-048-releases.md (+2 / -2)

- over 1 pass(es), 1 iteration(s)
- DSSTEP-1: done — scripts/lib/release-issue.sh |         release_lock_take "$_RELISSUE_LOCK" || return 1 (holds)
- DSSTEP-2: done — scripts/lib/release-notes.sh | release_notes_maintainer() { (holds)
- DSSTEP-3: done — scripts/release.sh | issue_num="$(release_issue_ensure "$version" "$_RELEASE_SINCE")" || exit 1 (holds)
- DSSTEP-4: done — scripts/lib/release-ship.sh | release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}" \
- DSSTEP-5: done — scripts/release-report-failure.sh | release_issue_comment "$num" "The ${job} job failed: ${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}" (holds)
- DSSTEP-6: done — .github/workflows/release.yml |         if: failure() && inputs.dry_run != true (holds)
- DSSTEP-7: done — .github/workflows/zbuild-release-scheduled.yml | issues: write (holds)
- DSSTEP-8: done — docs/adr/ADR-048-releases.md | - **Release issue.** Each release has its own issue: titled `Release v<version>` and assigned to the maintainer (`ZBUILD_RELEASE_MAINTAINER`, else the repository's owner), so the maintainer is notified. It is found by that exact title among the maintainer's issues, open and closed, listed without GitHub's search; a lookup that fails, or returns 1000 or more, opens nothing and says why. `scripts/release.sh` opens it when it prepares the release, and a rerun reuses it. It lists each issue closed since the last release (`- #<n> <title>`, no title able to mention anyone), or numbers alone when that is too long for GitHub. No release's own issue is listed there or in the notes, keeps a week from being empty, or is counted in `D`. It is looked for again and opened under a lock of its own (the ref `refs/zbuild/release-issue-lock`), so a held release lock never stops a failure report. Publishing closes it with a comment linking the release, after `gh release create` succeeds; a release that is not published keeps it open. A lookup or close that fails at publish only warns: the published release stands. A failed job of the release workflow, never one of a dry run, comments its name and a link to the run on it, through `scripts/release-report-failure.sh`: on the issue prepare opened in that job; else, for a job publishing a merged release, on the issue of the version its `VERSION` file names; else on the issue of the version the run's cadence gives. It opens the issue first when there is none, and never replaces the job's own failure.
- DSSTEP-9: done — scripts/lib/versioning/initiative-count.sh |     n=$(( n - own )) (holds)
- DSSTEP-10: done — scripts/lib/release-lock.sh |     local sha out ref="${1:-$_RL_REF}" (holds)
