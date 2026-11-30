# Test stage summary

- failed: tests/integration/release-notes-coverage-test.sh, tests/integration/release-orchestrates-docs-test.sh, tests/integration/release-sh-apply-test.sh, tests/integration/release-sh-changelog-lock-test.sh, tests/integration/release-sh-ship-idempotent-test.sh, tests/integration/release-sh-ship-test.sh
- verdict: fail
- passed: 986
- failed: 6
- exit_code: 1

## Failing files

- tests/integration/release-notes-coverage-test.sh — ✗ T6: --force should bypass the gate (rc=1) (and 3 more failing checks in this file)
- tests/integration/release-orchestrates-docs-test.sh — ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git (and 1 more failing check in this file)
- tests/integration/release-sh-apply-test.sh — ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git (and 1 more failing check in this file)
- tests/integration/release-sh-changelog-lock-test.sh — ✗ [DSCLG-2] different-version overlap lost or misplaced a section: # Changelog||Keep a Changelog header.||## [1.0.1.1]|- entry 1.0.1.1||## [1.0.0]|- first| (and 1 more failing check in this file)
- tests/integration/release-sh-ship-idempotent-test.sh — ✗ [SPEC-13] --ship must exit 0 when resuming from existing open PR (rc=1) — output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git (and 4 more failing checks in this file)
- tests/integration/release-sh-ship-test.sh — ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git (and 1 more failing check in this file)

## Failing lines (extracted)

```
  ✗ T6: --force should bypass the gate (rc=1)
  ✗ T6: --force run should have prepended to the CHANGELOG
✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git
  ✗ [SPEC-0] prepare release.sh exits 0
  ✗ [SPEC-P1] prepare (default apply) release.sh exits 0
  ✗ [DSCLG-2] different-version overlap lost or misplaced a section: # Changelog||Keep a Changelog header.||## [1.0.1.1]|- entry 1.0.1.1||## [1.0.0]|- first|
  ✗ [SPEC-13] --ship must exit 0 when resuming from existing open PR (rc=1) ⏎ output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git
  ✗ [SPEC-13] pr-checks → pr-merge → tag-a must appear in order on PR-exists resume ⏎ ORDER_LOG:  pch= pm= ta=
  ✗ [SPEC-14] --ship must exit 0 when branch at origin, no PR (rc=1) ⏎ output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git
  ✗ [SPEC-14] pr-create must appear when no open PR exists in branch-resume path ⏎ ORDER_LOG: 
  ✗ [SPEC-15] preflight must accept HEAD on release/* (rc=1) ⏎ output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git
  ✗ [SPEC-1] --ship exits 0
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.spzfB2/tests/integration/release-notes-coverage-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.spzfB2/tests/integration/release-orchestrates-docs-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.spzfB2/tests/integration/release-sh-apply-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.spzfB2/tests/integration/release-sh-changelog-lock-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.spzfB2/tests/integration/release-sh-ship-idempotent-test.sh
integration: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.spzfB2/tests/integration/release-sh-ship-test.sh
  ✓ [#2640/SPEC-4] ...and both are counted
  ✓ [#2640/SPEC-4] the coverage check reads the same rows
  ──────────────────────────────────────────
  2 of 19 tests failed
▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)…
lint-doc-style: OK — 13 in-scope page(s) have a plain-language newcomer opening (README + docs/wiki/*.md, excluding _Sidebar.md and generated subdirs).
▸ release-gate: checking per-issue notes coverage…
release-notes-coverage: OK — all 1 closed issue(s) in the release window are referenced in the notes.
release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes.
  ✓ [DSCLG-12] call with a 7 second wait exits zero and writes the section
  ✓ [DSCLG-13] the default lock wait flock is given is 30 seconds
  ✓ [DSCLG-13] call with the default wait exits zero and writes the section
  1 of 23 tests failed
  ✓ [SPEC-14] checkout-b NOT in ORDER_LOG (prepare skipped when branch already at origin)
  ✓ [SPEC-14] branch-push NOT in ORDER_LOG (step 2 also skipped when branch already at origin)
  ✗ [SPEC-14] pr-create must appear when no open PR exists in branch-resume path
    ORDER_LOG: 
  ✗ [SPEC-15] preflight must accept HEAD on release/* (rc=1)
    output: ▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)… ⏎ ▸ release-gate: checking per-issue notes coverage… ⏎ release-notes-coverage: OK — all 5 closed issue(s) in the release window are referenced in the notes. ⏎ ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git
  ══════════════════════════════════════════
  ✗ [SPEC-13] --ship must exit 0 when resuming from existing open PR (rc=1)
  ✗ [SPEC-13] pr-checks → pr-merge → tag-a must appear in order on PR-exists resume
  ✗ [SPEC-14] --ship must exit 0 when branch at origin, no PR (rc=1)
```
