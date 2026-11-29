# Test stage summary

- failed: tests/integration/release-notes-coverage-test.sh, tests/integration/release-orchestrates-docs-test.sh, tests/integration/release-sh-apply-test.sh, tests/integration/release-sh-cadence-test.sh, tests/integration/release-sh-scheduled-test.sh, tests/integration/release-sh-ship-idempotent-test.sh, tests/integration/release-sh-ship-test.sh, tests/integration/release-sh-test.sh, tests/integration/release-wrapper-test.sh
- verdict: fail
- passed: 982
- failed: 9
- exit_code: 1

## Failing files

- tests/integration/release-notes-coverage-test.sh — ✗ T6: --force should bypass the gate (rc=1) (and 3 more failing checks in this file)
- tests/integration/release-orchestrates-docs-test.sh — ✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-orchestrates-docs.CPSNra; cannot take the CHANGELOG lock (and 1 more failing check in this file)
- tests/integration/release-sh-apply-test.sh — ✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-apply.nTYqOb; cannot take the CHANGELOG lock (and 1 more failing check in this file)
- tests/integration/release-sh-cadence-test.sh — exited non-zero without a failing check, after its last passing check: [SPEC-4] --minor --major exits rc=2
- tests/integration/release-sh-scheduled-test.sh — ✗ [SPEC-3] --skip-if-no-issues does NOT skip when D>0 (rc=0) — expected: 0, got: 1 (and 3 more failing checks in this file)
- tests/integration/release-sh-ship-idempotent-test.sh — ✗ [SPEC-13] --ship must exit 0 when resuming from existing open PR (rc=1) — output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-ship-idempotent.agIFBu; cannot take the CHANGELOG lock (and 4 more failing checks in this file)
- tests/integration/release-sh-ship-test.sh — ✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-ship.3gQBc2; cannot take the CHANGELOG lock (and 1 more failing check in this file)
- tests/integration/release-sh-test.sh — exited non-zero without a failing check, after its last passing check: [SPEC-10] T2: --dry-run does not mutate the configured CHANGELOG
- tests/integration/release-wrapper-test.sh — ✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-wrapper.29Zya8; cannot take the CHANGELOG lock (and 12 more failing checks in this file)

## Failing lines (extracted)

```
  ✗ T6: --force should bypass the gate (rc=1)
  ✗ T6: --force run should have prepended to the CHANGELOG
✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-orchestrates-docs.CPSNra; cannot take the CHANGELOG lock
  ✗ [SPEC-0] prepare release.sh exits 0
✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-apply.nTYqOb; cannot take the CHANGELOG lock
  ✗ [SPEC-P1] prepare (default apply) release.sh exits 0
  ✗ [SPEC-3] --skip-if-no-issues does NOT skip when D>0 (rc=0) ⏎ expected: 0, got: 1
  ✗ [SPEC-3] VERSION file written — release proceeded, not skipped ⏎ file not found: /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-scheduled.rvx112/sandbox-VERSION-spec3
  ✗ [SPEC-3] --skip-if-no-issues does NOT skip when D>0 (rc=0)
  ✗ [SPEC-3] VERSION file written — release proceeded, not skipped
  ✗ [SPEC-13] --ship must exit 0 when resuming from existing open PR (rc=1) ⏎ output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-ship-idempotent.agIFBu; cannot take the CHANGELOG lock
  ✗ [SPEC-13] pr-checks → pr-merge → tag-a must appear in order on PR-exists resume ⏎ ORDER_LOG:  pch= pm= ta=
  ✗ [SPEC-14] --ship must exit 0 when branch at origin, no PR (rc=1) ⏎ output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-ship-idempotent.agIFBu; cannot take the CHANGELOG lock
  ✗ [SPEC-14] pr-create must appear when no open PR exists in branch-resume path ⏎ ORDER_LOG: 
  ✗ [SPEC-15] preflight must accept HEAD on release/* (rc=1) ⏎ output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-ship-idempotent.agIFBu; cannot take the CHANGELOG lock
✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-sh-ship.3gQBc2; cannot take the CHANGELOG lock
  ✗ [SPEC-1] --ship exits 0
✗ release: no git dir found for /home/runner/work/_temp/zbuild-state/scratch/test/release-wrapper.29Zya8; cannot take the CHANGELOG lock
  ✗ [SPEC-9] --ship --yes exits 0
  ✗ [SPEC-9] --ship --yes must drive through to publish (tag-a missing) ⏎ SHIP_ORDER_LOG: 
  ✗ [SPEC-11] --ship output has [1/7] banner ⏎ output missing: [1/7]
  ✗ [SPEC-11] --ship output has [4/7] banner ⏎ output missing: [4/7]
  ✗ [SPEC-11] --ship output has [7/7] banner ⏎ output missing: [7/7]
  ✗ [SPEC-10] confirm 'y' without --yes must proceed to publish ⏎ rc=1 SHIP_ORDER_LOG: 
  ✗ [SPEC-9] --ship --yes must drive through to publish (tag-a missing)
  ✗ [SPEC-11] --ship output has [1/7] banner
  ✗ [SPEC-11] --ship output has [4/7] banner
  ✗ [SPEC-11] --ship output has [7/7] banner
  ✗ [SPEC-10] confirm 'y' without --yes must proceed to publish
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-notes-coverage-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-orchestrates-docs-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-sh-apply-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-sh-cadence-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-sh-scheduled-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-sh-ship-idempotent-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-sh-ship-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-sh-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.qvlK59/tests/integration/release-wrapper-test.sh
  ✓ [#2640/SPEC-4] ...and both are counted
  ✓ [#2640/SPEC-4] the coverage check reads the same rows
  ──────────────────────────────────────────
  2 of 19 tests failed
▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)…
lint-doc-style: OK — 13 in-scope page(s) have a plain-language newcomer opening (README + docs/wiki/*.md, excluding _Sidebar.md and generated subdirs).
▸ release-gate: checking per-issue notes coverage…
release-notes-coverage: OK — all 1 closed issue(s) in the release

[truncated]

## The checks of this run
- the acceptance check failed: the acceptance check failed — DSCLG-9: no assertion in the test files carries its tag — add one labelled with it; scripts/release.sh was put back to its old version and every test still passed, so it is not what runs the new behaviour — name the file whose code calls it, or write WIRING: none; DSCLG-2 (the file stopped after SPEC-10), DSCLG-3 (the file stopped after SPEC-10), DSCLG-4 (the file stopped after SPEC-10), DSCLG-7 (the file stopped after SPEC-10), DSCLG-10 (the file stopped after SPEC-10): its test never ran on the new code — an earlier step in its test file stops the file before the assertion, so it was not checked
