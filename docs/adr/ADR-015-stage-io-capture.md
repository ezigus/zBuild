# ADR-015 — Stage I/O capture

**Status:** Live

## Decision

### §1 — One chokepoint

Every stage's input and output is recorded through one helper, `capture_stage_io` (`core/output/stage-io.sh`), in three kinds: `llm` (prompt and reply), `command` (argv, output and exit code) and `computed` (a file derived from another). Nothing else writes `artifacts/stage-io/`. A stage that runs an outside command records it as `command`.

### §2 — Every stage declares its capture

Every stage, map and always-run stage in a shipped template declares `io:` — its `destinations` (`file`, `stdout`, or `gh_comment`, a comment on the issue, skipped when the run has none) and `tail_lines`. A stage with no `io:` has its capture off. A destination off that list refuses the template at load.

### §3 — Records are whole and in order

A record reaches its file through files, never command-line arguments, so it is kept whatever its size; a stage cut off before its end leaves its partial record. Records are written in the order things happened; a failure keeps its raw output.

### §4 — The terminal shows the run's shape

Banners mark each stage, each loop round and the run's end; a loop's banner names what waits on its stages. The loop events the engine marks as high also print one `⚠` line to stderr.

## Why

A run that leaves no trace of what a stage was given and said cannot be diagnosed.

## Enforced by

- §1 → `tests/integration/stage-io-capture-test.sh`; `tests/integration/stage-io-command-capture-test.sh`; `tests/unit/core-output-stage-io-test.sh`
- §2 → `tests/unit/template-every-stage-io-test.sh` S1, S2; `tests/unit/core-output-stage-io-test.sh`; `tests/unit/core-pipeline-template-test.sh`
- §3 → `tests/unit/stage-io-large-capture-test.sh`; `tests/integration/stage-io-ordering-invariant-test.sh`
- §4 → `tests/unit/event-high-banner-test.sh`; `tests/unit/core-pipeline-cycle-high-banner-integration-test.sh`; `tests/unit/stage-io-cycle-kind-test.sh`; `tests/unit/core-output-stage-io-banner-goldens-test.sh`
