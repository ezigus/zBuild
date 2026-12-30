## build — unusable

- changed docs/adr/ADR-005-claims.md, docs/adr/ADR-048-releases.md, scripts/lib/release-issue.sh, scripts/lib/release-notes.sh, scripts/release-report-failure.sh, scripts/release.sh (+73 / -34)

- over 1 pass(es), 1 iteration(s)
- DSSTEP-1: done — code: scripts/lib/release-notes.sh | release_name() { printf '%s%s' "$_RN_NAME_PREFIX" "$1"; }
- DSSTEP-2: done — code: scripts/lib/release-issue.sh |     if ! zbuild_claim_acquire "$num" "$state"; then
- DSSTEP-3: not needed: scripts/lib/release-lock.sh is back to its content from before this branch, where release_lock_take and release_lock_delete use only _RL_REF, with no lock name and no timeout. (holds)
- DSSTEP-4: done — code: scripts/lib/versioning/initiative-count.sh |     own="$(release_notes_own_closed_count "$since")" || { _iv_err "versioning: could not tell the release issues apart from the others: the issues closed since v${a}.${b}.0.0 cannot be listed"; return 1; } (holds)
- DSSTEP-5: done — code: scripts/release.sh |         info "release: not a release workflow run — no release issue is opened"
- DSSTEP-6: done — code: scripts/lib/release-ship.sh |             "--title" "$(release_name "$tag")" (holds)
- DSSTEP-7: done — code: scripts/release-report-failure.sh |         version="${ZBUILD_RELEASE_COMPUTED_VERSION:-}"
- DSSTEP-8: done — code: .github/workflows/release.yml |           ZBUILD_RELEASE_COMPUTED_VERSION: ${{ steps.validate.outputs.version }} (holds)
- DSSTEP-9: done — code: .github/workflows/zbuild-release-scheduled.yml |   issues: write (holds)
- DSSTEP-11: done — code: scripts/lib/release-issue.sh | release_issue_write_body() {
- DSSTEP-12: done — code: scripts/lib/release-issue.sh |     trap 'trap "" INT TERM; zbuild_claim_release; rm -rf "${state:?}"' EXIT
- DSSTEP-13: done — code: scripts/release.sh |             release_issue_write_body "$issue_num" "$version" "$_RELEASE_SINCE" \
- DSSTEP-14: done — code: scripts/release-report-failure.sh |         mention="@${who}: "
- DSSTEP-15: done — code: docs/adr/ADR-005-claims.md | - A release (ADR-048 §3) takes the claim on its own issue around each write and releases it on every way out, a signal included.
- DSSTEP-16: done — code: docs/adr/ADR-048-releases.md |   - Release issue → `tests/integration/release-issue-test.sh` (`DSRISU-1`, `DSFIND-1`, `DSRRRN-1`, `DSRLST-1`, `DSNTCF-1`, `DSNTFD-1`, `DSNTFY-1`, `DSNLIS-1`, `DSNOWN-1`, `DSNOLK-1`, `DSOUTW-1`, `DSSRFR-1`, `DSBODY-1`, `DSBODF-1`); `tests/integration/release-issue-publish-test.sh` (`DSRCLS-1`, `DSCLAR-1`, `DSCLAP-1`, `DSNOLP-1`, `DSRFRP-1`, `DSSRFR-1`); `tests/integration/release-report-failure-test.sh` (`DSRFRP-1`, `DSRFRO-1`, `DSRFRX-1`, `DSCLAM-1`, `DSCLAR-1`, `DSNOLR-1`, `DSMENT-1`, `DSMENF-1`, `DSCLSG-1`); `tests/integration/release-report-workflow-test.sh` (`DSRFRP-1`, `DSCVER-1`, `DSPUBV-1`, `DSRFRO-1`, `DSSCHD-1`, `DSHAND-1`, `DSNORN-1`); `tests/integration/release-sh-ship-test.sh` (`DSRCLS-1`); `tests/integration/release-version-count-test.sh` (`DSDCNT-1`, `DSUNCP-1`)
