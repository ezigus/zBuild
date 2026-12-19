# Test stage summary

- failed: tests/unit/docs-adr-structure-test.sh
- verdict: fail
- passed: 992
- failed: 1
- exit_code: 1

## Failing files

- tests/unit/docs-adr-structure-test.sh — ✗ [F6] every ADR in docs/adr has the form — expected: , got: "ADR-057-build-mode.md: an unexpected section: ## Amendment 2026-11-29 — origin's tip is the branch's own ref⏎"

## Failing lines (extracted)

```
  ✗ [F6] every ADR in docs/adr has the form ⏎ expected: , got: "ADR-057-build-mode.md: an unexpected section: ## Amendment 2026-11-29 — origin's tip is the branch's own ref⏎"
  ✗ [F6] every ADR in docs/adr has the form
unit: FAIL /home/runner/work/_temp/zbuild-state/scratch/test/zbuild-test-stage.gZ24Pt/tests/unit/docs-adr-structure-test.sh
  ✓ [F5] a Status other than Live or Retired fails
    expected: , got: "ADR-057-build-mode.md: an unexpected section: ## Amendment 2026-11-29 — origin's tip is the branch's own ref⏎"
  ──────────────────────────────────────────
  1 of 6 tests failed
```

## The checks of this run
- the acceptance check failed: the acceptance check failed — plugins/tool/pr-delivery/lib/merge.sh/plugins/tool/pr-delivery/lib/open.sh is not changed by this change — name a file the change touches, or write WIRING: none
