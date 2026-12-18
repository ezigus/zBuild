# admission-gate

The admission gate is the set of fail-closed checks zBuild makes before a pipeline run starts, so a run that cannot succeed is refused up front instead of failing partway through.

## How to use

The gate runs automatically at the start of every run; there is nothing to configure or call. Starting a run is enough:

```bash
zbuild pipeline start --issue 123
```

If any precondition fails, the run stops before the first stage dispatches. The runner prints the reason to stderr and exits non-zero.

## Reference

- **Defined in:** `core/pipeline/runner.sh`. `main()` sources the admission step from `runner-main-admit.sh`.
- **Behavior:** fail-closed. A check that cannot confirm its precondition counts as a failure, so the run does not start.
- **Checks visible in the runner source:**
  - The orchestrator backend must load. If it is misconfigured, the runner prints `runner: orchestrator backend misconfigured: <alias>` and exits 1 before any strategy module is sourced or any stage is dispatched.
  - The memory backend must initialize. Otherwise the runner prints `runner: memory backend failed to initialize` and exits 1.
- **Related startup helpers sourced by the runner:** the issue lock (`core/state/issue-lock.sh`), the claim (`core/claim/claim.sh`), the run cap (`core/state/run-cap.sh`), and the startup preflight (`runner-preflight.sh`).

The source excerpt was truncated before `main()`'s body, so this page lists only the checks that are visible. The full set lives in `runner-main-admit.sh` and `runner-preflight.sh`.

## Advanced

_Newcomers can skip this section._

- ADR-011: a misconfigured orchestrator backend is a hard error, raised before any stage runs.
- ADR-021: the resume contract and the run-level wall-clock limit (#1944) are set up around the same startup path.
- ADR-054: the plugin contract the stages dispatched after admission must follow.
- ADR-065: the runner is split into `runner-*.sh` files, moved whole, to stay under the 500-line limit. The admission logic sits in `runner-main-admit.sh`, not in `runner.sh` itself.
- Environment variables named `ZBUILD_*` are set by the engine and are trusted engine inputs, not user input.

_See docs/DOC-STYLE.md for the full prose standard._
