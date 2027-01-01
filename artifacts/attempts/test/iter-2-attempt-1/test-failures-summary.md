# Test stage summary

- failed: tests/unit/discover-plugins-memo-test.sh
- verdict: fail
- passed: 21904
- failed: 2
- exit_code: 1

## Failing files

- tests/unit/discover-plugins-memo-test.sh — [SPEC-4] a second cold lookup, in a new subshell, does not walk again — expected: 2, got: 4 (and 1 more failing test in this file)

## Failing tests

```
failed | tests/unit/discover-plugins-memo-test.sh | [SPEC-4] a second cold lookup, in a new subshell, does not walk again | expected: 2, got: 4
failed | tests/unit/discover-plugins-memo-test.sh | tests/unit/discover-plugins-memo-test.sh | exited 1: /Users/ericziegler/.zbuild/repos/ezigus/zBuild/issues/2535/runs/20270101011849-98397/scratch/test/zbuild-test-stage.tjcOQZ/tests/lib/fork-census.sh: line 38: BASH_XTRACEFD: 7: invalid value for trace file descriptor ⏎   ✓ [SPEC-10] a warm lookup costs one process (find) ⏎   ✓ [SPEC-11] flushing one root keeps the other root's memo (1 file left, and it is the other root's) ⏎   ────────────────────────────────────────── ⏎   1 of 18 tests failed ⏎   ✗ [SPEC-4] a second cold lookup, in a new subshell, does not walk again
```
