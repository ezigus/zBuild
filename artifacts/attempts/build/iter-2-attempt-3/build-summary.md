## build — pass

- changed docs/adr/ADR-048-releases.md, scripts/lib/release-issue.sh, scripts/lib/release-notes.sh, scripts/release-report-failure.sh (+28 / -13)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: done — code: scripts/lib/release-notes.sh | release_name() { printf '%s%s' "$_RN_NAME_PREFIX" "$1"; } (holds)
- DSSTEP-2: done — code: scripts/lib/versioning/initiative-count.sh | n=$(( n - own )) (holds)
- DSSTEP-3: done — code: scripts/lib/release-issue.sh | if ! pr="$(_relissue_pr "$1")" || { [[ -z "$pr" ]] && ! found="$(_relissue_open_named "$name")"; }; then (holds)
- DSSTEP-4: done — code: scripts/release.sh | printf 'ZBUILD_RELEASE_ISSUE=%s\n' "$issue_num" >> "$GITHUB_ENV" (holds)
- DSSTEP-5: done — code: scripts/lib/release-ship.sh | elif ! release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}"; then (holds)
- DSSTEP-6: done — code: scripts/release-report-failure.sh | if version="$(_report_version "$merged")"; then (holds)
- DSSTEP-7: done — code: .github/workflows/release.yml | run: bash scripts/release-report-failure.sh publish --merged (holds)
- DSSTEP-8: done — code: .github/workflows/zbuild-release-scheduled.yml | issues: write (holds)
- DSSTEP-9: done — code: docs/adr/ADR-048-releases.md |   - *Closing.* Every publish, by a job or by hand, comments the release's link on it and closes it. A release that is not published keeps it open.
- DSSTEP-10: done — code: scripts/lib/release-issue.sh | issues="$(_relissue_gh issue list --state open --app github-actions --search "\"${1}\" in:title" --limit 1000 --json number,title)" \ (holds)
- DSSTEP-11: done — code: docs/adr/ADR-048-releases.md |   - *Opening.* `scripts/release.sh` opens it when it prepares the release in a release workflow run (`ZBUILD_RELEASE_LOCK_HELD=1`); `--ship`, a by-hand prepare and a dry run open none. Only when no Release PR of the version exists is an open issue titled exactly with the release's name, and opened by the release workflow itself (the GitHub Actions app), reused, newest first, instead of opening one; one anyone else opened with that name is never taken; a list of issues that cannot be read opens nothing. Publishing never looks up by title. (holds)
