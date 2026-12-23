# Test stage summary

- failed: tests/unit/docs-adr-structure-test.sh
- verdict: fail
- passed: 20805
- failed: 3
- exit_code: 1

## Failing files

- tests/unit/docs-adr-structure-test.sh — [F6] every ADR in docs/adr has the form — expected: , got: "ADR-023-install-and-ci.md: names an issue ([#1762/): - §1 → `tests/integration/install-copy-flow-test.sh`; `tests/integration/zbuild-version-subcommand-test.sh`; `tests/integration/zbuild-upgrade-subcommand-test.sh`; `tests/integration/one-install-path-test.sh` [#1762/DSONEI-1] (one installer)⏎" (and 2 more failing tests in this file)

## Failing tests

```
failed | tests/unit/docs-adr-structure-test.sh | [F6] every ADR in docs/adr has the form | expected: , got: "ADR-023-install-and-ci.md: names an issue ([#1762/): - §1 → `tests/integration/install-copy-flow-test.sh`; `tests/integration/zbuild-version-subcommand-test.sh`; `tests/integration/zbuild-upgrade-subcommand-test.sh`; `tests/integration/one-install-path-test.sh` [#1762/DSONEI-1] (one installer)⏎"
failed | tests/unit/docs-adr-structure-test.sh | tests/unit/docs-adr-structure-test.sh | exited 1:   ✓ [F8] a dated amendment note fails: B. Amended on 2026-12-18 for X. ⏎   ✗ [F6] every ADR in docs/adr has the form ⏎     expected: , got: "ADR-023-install-and-ci.md: names an issue ([#1762/): - §1 → `tests/integration/install-copy-flow-test.sh`; `tests/integration/zbuild-version-subcommand-test.sh`; `tests/integration/zbuild-upgrade-subcommand-test.sh`; `tests/integration/one-install-path-test.sh` [#1762/DSONEI-1] (one installer)⏎" ⏎   ────────────────────────────────────────── ⏎   1 of 22 tests failed ⏎   ✗ [F6] every ADR in docs/adr has the form
not-built | tests/unit/docs-adr-structure-test.sh | [#123/SPEC-1] | the file exited 1 before this ran
failed | tests/unit/repo-tests-config-test.sh | [RT10] a tier that gave no result is a failed line | output missing: failed scripts/run-tests.sh tier integration 
failed | tests/unit/repo-tests-config-test.sh | tests/unit/repo-tests-config-test.sh | exited 1:   ✓ [RT7] results hold the last run only: no line of the run before it ⏎   ✓ [RT8] run_some given the mutation runner runs the mutation check again ⏎   ✓ [RT8] the mutation run is a line of its own, its file the mutation runner ⏎   ────────────────────────────────────────── ⏎   1 of 83 tests failed ⏎   ✗ [RT10] a tier that gave no result is a failed line
```
