## build — pass

- changed docs/adr/ADR-048-releases.md, scripts/lib/release-issue.sh, scripts/lib/release-notes.sh (+35 / -16)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: done — code: scripts/lib/release-notes.sh | release_name() { printf '%s%s' "$_RN_NAME_PREFIX" "$1"; }
- DSSTEP-2: done — code: scripts/lib/versioning/initiative-count.sh |     n=$(( n - own )) (holds)
- DSSTEP-3: done — code: scripts/lib/release-issue.sh |     _relissue_gh pr edit "$n" --body "${body}"$'\n\n'"Release issue: #${2}" >/dev/null (holds)
- DSSTEP-4: done — code: scripts/release.sh |             printf 'ZBUILD_RELEASE_ISSUE=%s\n' "$issue_num" >> "$GITHUB_ENV" (holds)
- DSSTEP-5: done — code: scripts/lib/release-ship.sh |         elif ! release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}"; then (holds)
- DSSTEP-6: done — code: scripts/release-report-failure.sh |     release_issue_comment "$num" "The ${job} job failed: ${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}" (holds)
- DSSTEP-7: done — code: .github/workflows/release.yml |         run: bash scripts/release-report-failure.sh open-release-pr (holds)
- DSSTEP-8: done — code: .github/workflows/zbuild-release-scheduled.yml |   issues: write (holds)
- DSSTEP-9: done — code: docs/adr/ADR-048-releases.md |   - *Number.* Kept as the line `Release issue: #<n>` in the Release PR's description; the job that opened the issue also hands it to its later steps. Reruns, publishing and failure reports read it from the newest Release PR of this repository (never a fork's) titled `Release v<version>`, never from a title. A list of pull requests that cannot be read opens nothing and says why. An issue opened when the Release PR already exists and names none is written into its description. (holds)
