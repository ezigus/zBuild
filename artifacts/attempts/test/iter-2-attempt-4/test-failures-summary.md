# Test stage summary

- failed: tests/integration/release-notes-coverage-test.sh, tests/integration/release-orchestrates-docs-test.sh
- verdict: fail
- passed: 17
- failed: 2
- exit_code: 1

## Failing files

- tests/integration/release-notes-coverage-test.sh — ✗ T6: --force should bypass the gate (rc=1) (and 3 more failing checks in this file)
- tests/integration/release-orchestrates-docs-test.sh — ✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git (and 1 more failing check in this file)

## Failing lines (extracted)

```
  ✗ T6: --force should bypass the gate (rc=1)
  ✗ T6: --force run should have prepended to the CHANGELOG
✗ release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: fatal: not a git repository (or any of the parent directories): .git
  ✗ [SPEC-0] prepare release.sh exits 0
unit: FAIL tests/integration/release-notes-coverage-test.sh
unit: FAIL tests/integration/release-orchestrates-docs-test.sh
  ✓ [#2640/SPEC-4] ...and both are counted
  ✓ [#2640/SPEC-4] the coverage check reads the same rows
  ──────────────────────────────────────────
  2 of 19 tests failed
▸ release-gate: checking doc-style conformance (DOC-STYLE.md / #1406)…
lint-doc-style: OK — 13 in-scope page(s) have a plain-language newcomer opening (README + docs/wiki/*.md, excluding _Sidebar.md and generated subdirs).
▸ release-gate: checking per-issue notes coverage…
release-notes-coverage: OK — all 1 closed issue(s) in the release window are referenced in the notes.
```
