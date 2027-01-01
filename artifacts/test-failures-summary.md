# Test stage summary

- all 22003 tests passed
- verdict: pass
- passed: 22003
- failed: 0
- exit_code: 0

The suite ran to completion with no failing assertions.

## The checks of this run
- the acceptance check failed: the acceptance check failed — core/plugin-registry/hook-call-once.sh/core/plugin-registry/stage-stop.sh/scripts/lib/merge-base.sh was put back to its old version on its own and every test still passed, and the plan names it nowhere — not in a step, a SPEC, WIRING or its text: nothing asks for this change — take it out, or name what asks for it
- assertion files were changed after their tests were written
