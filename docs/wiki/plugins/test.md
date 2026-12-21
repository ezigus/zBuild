# test

The test plugin runs a project's test suite on a clean copy of the committed repository and reports each failing test as a finding. It is for pipeline authors who want a stage that checks a change without calling any model.

## How to use

Add the stage to a template `flow:`, and the engine calls `test_run <stage> <state_file>` for you. The repository declares how to build, run and read its tests in `.zbuild/config.yaml` (ADR-078):

```yaml
test:
  build: ""                                       # may be empty, never left out
  run: bash tests/run-all.sh
  run_some: bash scripts/run-tests.sh --files {files}
  results: bash scripts/test-results.sh           # one line per test
```

The stage writes `test-output.json` into the run's artifact directory (`ZBUILD_ARTIFACT_DIR`). If that is unset, it uses `artifacts/` beside the state file.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.1.0 |
| tier | T0 (no model calls) |
| hook prefix | `test_` |
| entry point | `test_run <stage> <state_file>` |
| output | `test-output.json`, one finding per failing test |

Environment variables:

- `ZBUILD_REPO_ROOT`: the repository to test. Default is the git top level, or the state directory if there is no repository.
- `ZBUILD_ARTIFACT_DIR`: where `test-output.json` is written.

Behavior:

- Copies the repository as committed into a temporary folder and runs the suite there.
- Builds, runs the suite (or `run_some` with the files to re-run), then reads the result lines: `<status> TAB <test file> TAB <test id> [TAB <message>]`. The verdict comes from the lines alone; no lines, or a bad one, is `broken`.
- Strips stage banners, ANSI codes and redaction tags from captured output before truncating it to 10 KB.
- Checks the run's acceptance contract, and that the assertion files are the ones their author wrote.
- Finds earlier work by what it contains, never by naming another stage.

## Advanced

_Newcomers can skip this section._

- **No LLM calls.** The plugin never calls `route_to_model` (ADR-027).
- **Stage I/O ordering.** `stage_io_begin` and `stage_io_end` wrap the test run to keep input-before-action and output-after-action order (ADR-015, #497).
- **Environment.** The suite runs in a fresh user shell (ADR-058, #671).
- **Result contract.** The stage writes one outcome from the engine's list through `stage-result.sh` (#2366, ADR-054).
- **Contract libraries.** The acceptance grammar is read through the contract-reader seam (#963, #2372), so a run that edits the grammar is checked by its own copy. A library that fails to load is recorded.
- **Framework results.** Lint, coverage and mutation read-outs are opt-in through `framework-result.sh` (ADR-069, #1133).
- **Cleanup.** `test_cleanup` was retired in #2024 (ADR-054 §7). `teardown(release)` frees the suite's process group, and `teardown(purge)` deletes `<run>/scratch/`. The in-process `RETURN` trap that kills the staging process group remains, because it runs while the stage is alive.

_See docs/DOC-STYLE.md for the full prose standard._
