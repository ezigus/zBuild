## build — unusable

- changed .github/workflows/release.yml, docs/adr/ADR-048-releases.md, scripts/lib/release-issue.sh, scripts/lib/release-ship.sh, scripts/release-report-failure.sh, scripts/release.sh (+139 / -8)

- over 3 pass(es), 3 iteration(s)
- DSSTEP-1: done — scripts/lib/release-issue.sh | release_issue_ensure() {
- DSSTEP-2: done — scripts/release.sh | release_issue_ensure "$version" "$_RELEASE_SINCE" >/dev/null || exit 1
- DSSTEP-3: done — scripts/lib/release-ship.sh | release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}" \
- DSSTEP-4: no answer
- DSSTEP-5: no answer
- DSSTEP-6: no answer
