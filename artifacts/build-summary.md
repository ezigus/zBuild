## build — pass

- changed .github/workflows/release.yml, docs/adr/ADR-048-releases.md (+18 / -10)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: done — code: scripts/lib/release-notes.sh | release_name() { printf '%s%s' "$_RN_NAME_PREFIX" "$1"; } (holds)
- DSSTEP-2: done — code: scripts/lib/versioning/initiative-count.sh | n=$(( n - own )) (holds)
- DSSTEP-3: done — code: scripts/lib/release-issue.sh | if ! pr="$(_relissue_pr "$1")" || { [[ -z "$pr" ]] && ! found="$(_relissue_open_named "$name")"; }; then (holds)
- DSSTEP-4: done — code: scripts/release.sh | printf 'ZBUILD_RELEASE_ISSUE=%s\n' "$issue_num" >> "$GITHUB_ENV" (holds)
- DSSTEP-5: done — code: scripts/lib/release-ship.sh | elif ! release_issue_close "$issue_num" "Published: https://github.com/$(_rn_repo_slug)/releases/tag/${tag}"; then (holds)
- DSSTEP-6: done — code: scripts/release-report-failure.sh | if version="$(_report_version "$merged")"; then (holds)
- DSSTEP-7: done — code: .github/workflows/release.yml | run: bash scripts/release-report-failure.sh publish --merged (holds)
- DSSTEP-8: done — code: .github/workflows/zbuild-release-scheduled.yml | issues: write (holds)
- DSSTEP-9: done — code: docs/adr/ADR-048-releases.md |   - *Closing.* Every publish, by a job or by hand, comments the release's link on it and closes it. A release that is not published keeps it open. (holds)
- DSSTEP-10: done — code: scripts/lib/release-issue.sh | issues="$(_relissue_gh issue list --state open --app github-actions --search "\"${1}\" in:title" --limit 1000 --json number,title)" \ (holds)
- DSSTEP-11: done — code: docs/adr/ADR-048-releases.md |   - *Opening.* `scripts/release.sh` opens it when it prepares the release in a release workflow run (`ZBUILD_RELEASE_LOCK_HELD=1`); `--ship`, a by-hand prepare and a dry run open none. Only when no Release PR of the version exists is an open issue titled exactly with the release's name, and opened by the release workflow itself (the GitHub Actions app), reused, newest first, instead of opening one; one anyone else opened with that name is never taken; a list of issues that cannot be read opens nothing. Publishing never looks up by title. (holds)
- DSSTEP-12: done — code: scripts/lib/release-issue.sh |         body="${head}They could not be listed."$'\n' nums="$body" (holds)
- DSSTEP-13: done — code: scripts/lib/release-notes.sh |     [[ -z "${3:-}" ]] || run=(_rn_timed gh) (holds)
- DSSTEP-14: done — code: docs/adr/ADR-048-releases.md |   - Release issue → title: `tests/integration/release-issue-test.sh` (`DSOPEN-1`, `DSSCHD-1`); contents: `tests/integration/release-issue-test.sh` (`DSLIST-1`, `DSMENT-1`, `DSOWNR-1`, `DSNOMN-1`), `tests/integration/release-report-failure-test.sh` (`DSNOMF-1`, `DSNOLS-1`); number: `tests/integration/release-issue-test.sh` (`DSPRNO-1`, `DSRRUN-1`), `tests/integration/release-report-failure-test.sh` (`DSKEEP-1`, `DSPRWN-1`, `DSPUBF-1`); opening: `tests/integration/release-issue-test.sh` (`DSDRYI-1`, `DSFIND-1`, `DSAUTH-1`), `tests/integration/release-report-failure-test.sh` (`DSFRPT-1`); closing: `tests/integration/release-issue-publish-test.sh` (`DSCLOS-1`, `DSCLAU-1`, `DSHAND-1`); failures: `tests/integration/release-report-failure-test.sh` (`DSFAIL-1`, `DSPFAL-1`, `DSCKOU-1`, `DSPRIS-1`), `tests/integration/release-report-workflow-test.sh` (`DSLOST-1`, `DSDRYF-1`); never worse: `tests/integration/release-issue-test.sh` (`DSNOCP-1`), `tests/integration/release-report-failure-test.sh` (`DSNOCH-1`), `tests/integration/release-issue-publish-test.sh` (`DSNOCC-1`); not work: `tests/integration/release-issue-test.sh` (`DSNOTE-1`, `DSEMPT-1`), `tests/integration/release-version-count-test.sh` (`DSDCNT-1`) (holds)
