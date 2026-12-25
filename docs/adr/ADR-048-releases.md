# ADR-048 — Releases and versions

**Status:** Live

## Decision

### §1 — The default scheme is `A.B.C.D`

`A.B` is the last completed initiative (its release is `A.B.0.0`), `C` counts the releases cut since it, and `D` counts the issues closed since it, with no limit. `D` never gets smaller within one `A.B`, and a count that cannot be read gives no version. The `VERSION` file has no leading `v` (tags do) and accepts three or four parts.

### §2 — The scheme is a backend

Versioning is an ADR-011 backend (`initiative-count` by default); a repository may select another. The default strategy keeps a pure `compute_version` apart from the code that gathers its inputs from git and GitHub. An unknown backend fails loudly.

### §3 — Cutting a release

`zbuild --version` prints the stamped `VERSION` file, never a recomputed value. `scripts/release.sh` cuts a release; a major cut (`--major`) needs the milestone "Initiative <A+1>.0" to exist with no open issue, unless `--force`. Distribution is the one install path (ADR-023).

- **Weekly run.** Every Monday a scheduled workflow calls the Release workflow with a patch cadence. The release's jobs are part of that run, so the run fails when any part of the release fails.
- **Empty week.** A week is skipped only when nothing has merged since the last release tag and no issue has closed, so merged work is released whether or not an issue closed. A failed closed-issue lookup is an unknown count, never zero, and stops the release.
- **Release PR.** `zbuild-bot` opens it, so the required checks run, and it auto-merges when they pass. The review allows `zbuild-bot`, so the Release PR is reviewed like any other. The release is refused when `main` requires no checks. A required check GitHub cancelled is rerun once. A PR closed unmerged, a required check that failed or was cancelled again, or no merge within four hours fails the run, a GitHub call that never answers included; a run that fails or is cancelled while its PR is open turns the PR's auto-merge off.
- **Publishing.** The notes list every issue closed and pull request merged since the last release; a list that cannot be read in full (1000 or more, past what GitHub's search returns) stops the release. The run that opened an auto-merged PR publishes it. The Publish job publishes a hand-merged one, never a fork's, and skips a release published since its PR merged. A merged PR is published under the version its `VERSION` file names, never a recount. Notes longer than GitHub takes for a release's body are replaced by their heading and a link to their list in `CHANGELOG.md` at the release's tag.
- **One at a time.** Workflow release jobs wait for each other. Every release that publishes or ships, hand-run included, holds the release lock (the ref `refs/zbuild/release-lock`), so no two run at once. A lock that cannot be given back fails the run. A lock left behind by a killed run is cleared with `gh api -X DELETE 'repos/{owner}/{repo}/git/refs/zbuild/release-lock'`, once no release is running.
- **Unfinished releases.** The workflow prepares no release while an earlier Release PR of this repository (never a fork's) is open, or merged and unpublished. A person clears this by merging, closing or publishing it.

## Why

A version should say how far the work has come, and a major release should mean an initiative is really done.

## Enforced by

- §1 → `tests/unit/compute-version-test.sh`; `tests/integration/release-lock-test.sh` (`DSVERS-1`, the count of releases); `tests/integration/release-version-count-test.sh` (`DSCOUNT-1`, `DSCOUNT-2`, `DSNOLESS-1`, `DSCFAIL-1`)
- §2 → `tests/unit/versioning-backend-test.sh`
- §3 → `tests/integration/release-sh-major-guardrails-test.sh`; `tests/integration/release-sh-scheduled-test.sh`; `tests/integration/release-yml-version-test.sh`
  - Weekly run → `tests/integration/release-flow-test.sh` (`DSWKRN-1`)
  - Empty week → `tests/integration/release-flow-test.sh` (`DSMRGD-1`, `DSSEEN-1`); `tests/integration/release-lock-test.sh` (`DSCNT-1`, `DSPCNT-1`)
  - Release PR → `tests/integration/release-flow-test.sh` (`DSREVW-1`, `DSTOKN-1`, `DSREQ-1`, `DSAUTO-1`, `DSCLSD-1`, `DSFAIL-1`, `DSTIMO-1`, `DSCANC-1`, `DSCANC-2`, `DSAOFF-1`, `DSAOFF-2`, `DSHANG-1`)
  - Publishing → `tests/integration/release-publish-test.sh` (`DSPBLS-1`, `DSPUBW-1`, `DSHAND-1`, `DSMVER-1`, `DSMVER-2`, `DSFORK-2`); `tests/integration/release-repo-agnostic-test.sh` (`DSMVER-3`); `tests/integration/release-notes-limit-test.sh` (`DSNOTE-1`, `DSNOTE-2`, `DSNOTE-3`); `tests/integration/release-notes-complete-test.sh` (`DSLIST-1`, `DSLIST-2`, `DSLIST-3`, `DSLIST-4`)
  - One at a time → `tests/integration/release-lock-test.sh` (`DSQOPN-1`, `DSQPUB-1`, `DSHRUN-1`, `DSHFRC-1`, `DSWHLD-1`, `DSPHLD-1`, `DSGIVE-1`, `DSGIVE-2`, `DSWGIV-1`, `DSSHPL-1`)
  - Unfinished releases → `tests/integration/release-sim-gh-test.sh` (`DSOPNP-1`, `DSUNPB-1`, `DSFORK-1`)
