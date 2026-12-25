# admission-gate

The admission gate is the set of fail-closed checks zBuild makes before a pipeline run starts. It helps anyone running zBuild by refusing a run whose preconditions are not met, instead of letting it fail partway through.

## How to use

The gate is part of pipeline startup, so you do not invoke it separately. Start a run as usual:

```bash
zbuild pipeline start --issue 123
```

If a precondition fails, the run does not go ahead. Read the error output to find out which one failed.

## Reference

- **Defined in:** `core/pipeline/runner.sh`
- **Behavior:** fail-closed, meaning unmet preconditions stop the run before it starts.
- **Startup checks in `runner.sh`:**

| Precondition | Message on failure | Exit code |
|---|---|---|
| The memory backend initializes | `runner: memory backend failed to initialize` | 1 |
| The orchestrator backend is not misconfigured | `runner: orchestrator backend misconfigured: <alias>` | 1 |

- **Related files loaded by the runner:**
  - `core/pipeline/runner-main-admit.sh`
  - `core/pipeline/runner-preflight.sh`
  - `core/state/issue-lock.sh`
  - `core/claim/claim.sh`
  - `core/state/run-cap.sh`

The table is not a complete list of admission checks. It covers only those visible in the available part of `runner.sh`.

## Advanced

_Newcomers can skip this section._

- Both checks in the table run when `runner.sh` is loaded, before `main()` is called. The orchestrator check also comes before the strategy modules are sourced.
- ADR-011: a misconfigured orchestrator backend is a hard error.
- ADR-065: groups of runner functions live in separate `runner-*.sh` files to keep each file under the 500-line limit.

_See docs/DOC-STYLE.md for the full prose standard._
