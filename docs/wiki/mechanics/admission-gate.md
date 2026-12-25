# admission-gate

The admission gate is the set of checks zBuild makes before a pipeline run starts, so a run that cannot succeed is refused up front instead of failing partway through.

## How to use

The gate is part of starting a run, so you do not call it separately. Start a run as usual:

```bash
zbuild pipeline start --issue 123
```

The checks are fail-closed: if a precondition is not met, the run does not start.

## Reference

- **Defined in:** `core/pipeline/runner.sh`, which loads its admission step from `core/pipeline/runner-main-admit.sh` and its preflight helpers from `core/pipeline/runner-preflight.sh`.
- **Behavior:** fail-closed preconditions, checked before a run starts.
- **Startup checks in `runner.sh`:** these run as the runner loads, before `main()` is called.

| Precondition | Message on failure | Result |
|---|---|---|
| The memory backend initializes. | `runner: memory backend failed to initialize` | Exit 1 |
| The orchestrator backend is not misconfigured. | `runner: orchestrator backend misconfigured: <alias>` | Exit 1, before any strategy module is loaded or any stage is dispatched |

## Advanced

_Newcomers can skip this section._

- **ADR-011:** a misconfigured orchestrator backend is a hard error.
- **ADR-065:** files are kept under 500 lines, so groups of runner functions live in `runner-*.sh` files beside `runner.sh`. To change the admission step, look in `runner-main-admit.sh` as well as `runner.sh`.
- **ADR-077:** `runner.sh` also loads `core/pipeline/contract-validator.sh`, the pre-flight validator for the data contract between stages.

_See docs/DOC-STYLE.md for the full prose standard._
