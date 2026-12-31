## build — unusable

- changed .github/workflows/release.yml, docs/adr/ADR-005-claims.md, docs/adr/ADR-048-releases.md, scripts/lib/release-issue.sh, scripts/lib/release-notes.sh, scripts/lib/release-ship.sh, scripts/release-report-failure.sh, scripts/release.sh (+105 / -156)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: done — code: scripts/lib/release-notes.sh | release_name() { printf '%s%s' "$_RN_NAME_PREFIX" "$1"; } (holds)
- DSSTEP-2: done — code: scripts/lib/versioning/initiative-count.sh |     n=$(( n - own )) (holds)
- DSSTEP-3: done — code: scripts/lib/release-issue.sh | release_issue_number() { (holds)
- DSSTEP-4: done — code: scripts/release.sh |         if issue_num="$(release_issue_number "$version")" && [[ -z "$issue_num" ]]; then (holds)
- DSSTEP-5: done — code: scripts/lib/release-ship.sh |         elif ! release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}"; then (holds)
- DSSTEP-6: done — code: scripts/release-report-failure.sh |         num="$(release_issue_number "$version")" || return 1 (holds)
- DSSTEP-7: done — code: .github/workflows/release.yml |           [[ -z "${ZBUILD_RELEASE_ISSUE:-}" ]] || body+=$'\n\n'"Release issue: #${ZBUILD_RELEASE_ISSUE}" (holds)
- DSSTEP-8: done — code: .github/workflows/zbuild-release-scheduled.yml |   issues: write (holds)
- DSSTEP-9: done — code: docs/adr/ADR-048-releases.md |   - *Opening.* `scripts/release.sh` opens it when it prepares the release in a release workflow run (`ZBUILD_RELEASE_LOCK_HELD=1`); `--ship`, a by-hand prepare and a dry run open none. (refused)
- DSSTEP-10: not needed: docs/adr/ADR-005-claims.md now holds exactly its text from before this change (restored from the merge base), with no release claim statement (holds)
