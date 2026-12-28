## build — unusable

- changed .github/workflows/release.yml, .github/workflows/zbuild-release-scheduled.yml, docs/adr/ADR-048-releases.md, scripts/lib/release-notes.sh, scripts/release-report-failure.sh, scripts/release.sh (+30 / -16)

- over 3 pass(es), 3 iteration(s)
- DSSTEP-1: done — scripts/lib/release-issue.sh | release_issue_ensure() {
- DSSTEP-2: done — scripts/lib/release-notes.sh | local jq_row="${_RN_CUT}"' | [.[] | select($since == "" or (.closedAt != null and (.closedAt | fromdateiso8601) >= $cut)) | if .title | test("^Release v[0-9]+(\\.[0-9]+){2,3}$") then "\u0000\u0000\u0000" else "\(.number)\u0000\(.title)\u0000\([.labels[].name] | join(","))\u0000" end] | join("")'
- DSSTEP-3: done — scripts/release.sh | issue_num="$(release_issue_ensure "$version" "$_RELEASE_SINCE")" || exit 1
- DSSTEP-4: done — scripts/lib/release-ship.sh | release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}" \
- DSSTEP-5: done — scripts/release-report-failure.sh | release_issue_comment "$num" "The ${job} job failed: ${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}"
- DSSTEP-6: done — .github/workflows/release.yml | run: bash scripts/release-report-failure.sh publish --merged
- DSSTEP-7: done — .github/workflows/zbuild-release-scheduled.yml | issues: write
- DSSTEP-8: done — docs/adr/ADR-048-releases.md | - **Release issue.** Each release has its own issue, titled `Release v<version>`, found by that exact title among open and closed issues of any age; a search that fails, or returns 1000 or more, opens nothing and says why. `scripts/release.sh` opens it when it prepares the release, listing the issues closed since the last release (`- #<n> <title>`), and a rerun reuses it. A release's own issue does not keep a week from being empty, and neither the release notes nor the issue's list names it. Publishing closes it with a comment linking the release, after `gh release create` succeeds; a release that is not published keeps it open. A failed job of the release workflow comments its name and a link to the run on it, through `scripts/release-report-failure.sh`: on the issue prepare opened in that job; else, for a job publishing a merged release, on the issue of the version its `VERSION` file names; else on the issue of the version the run's cadence gives. It opens the issue first when there is none, and never replaces the job's own failure.
