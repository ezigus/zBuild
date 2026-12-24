## build — fail

- changed .github/workflows/release.yml, .github/workflows/zbuild-release-scheduled.yml, config/file-size-always-shrink.txt, docs/adr/ADR-048-releases.md, docs/wiki/Release-Model.md, scripts/lib/doc-publish.sh, scripts/lib/release-lock.sh, scripts/lib/release-notes.sh, scripts/lib/versioning/initiative-count.sh, scripts/release.sh (+294 / -134)

- over 3 pass(es), 3 iteration(s)
- DSSTEP-1: done — scripts/lib/release-notes.sh |     if wait "$!"; then printf '%s' "$n"; fi (holds)
- DSSTEP-2: not-mine — what DSSTEP-2 words is written in release.yml, but the step gives no cadence to the Publish job, so the last DSUNPB-1 case cannot pass until design decides it (BUFIND-1) (waits on the design)
- DSSTEP-3: done — .github/workflows/zbuild-release-scheduled.yml |     uses: ./.github/workflows/release.yml (holds)
- DSSTEP-4: done — docs/adr/ADR-048-releases.md | - **Weekly run.** Every Monday a scheduled workflow calls the Release workflow with a patch cadence. The release's jobs are part of that run, so the run fails when any part of the release fails. (holds)
- DSSTEP-5: done — scripts/lib/doc-publish.sh |     [[ "$remote" =~ ^([^:/]+://)[^/]*@(.*)$ ]] && shown="${BASH_REMATCH[1]}${BASH_REMATCH[2]}" (holds)
- DSSTEP-6: done — scripts/lib/release-notes.sh |     git log -1 --format=%H "$1..HEAD" (holds)
- DSSTEP-7: done — scripts/release.sh |     if $skip_if_no_issues && (( issues_since == 0 )) && [[ -n "$last_tag" ]]; then (holds)
- DSSTEP-8: done — config/file-size-always-shrink.txt | 783|scripts/release.sh (holds)
- DSSTEP-9: done — scripts/lib/versioning/initiative-count.sh | # Gathering helper (NOT pure): count prior release tags under this A.B, the (holds)
- DSSTEP-10: done — docs/wiki/Release-Model.md | A scheduled workflow, `.github/workflows/zbuild-release-scheduled.yml`, starts that same flow **every Monday at 09:00 UTC**; edit the cron expression's fifth field to change the day. It skips the release only when nothing has merged and no issue has closed since the last one. (holds)
- DSSTEP-11: done — scripts/lib/release-lock.sh | release_lock_take() { (holds)
- DSSTEP-12: done — scripts/release.sh |         trap release_lock_delete EXIT (holds)
- DSSTEP-13: done — .github/workflows/release.yml |         if: always() && steps.lock.outcome == 'success' (holds)
