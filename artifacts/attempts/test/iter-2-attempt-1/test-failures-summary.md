# Test stage summary

- failed: package.json
- verdict: fail
- passed: 21386
- failed: 1
- exit_code: 1

## Failing files

- package.json — lint — exited 1: lint-adr-enforced-by: 25 live ADR(s) checked, every one enforced or baselined ⏎ lint-adr-citations: 5722 citation(s) checked, each names an ADR and section that exist ⏎ lint-plain-prompts: 87 model-facing source(s) checked, plain ⏎ lint-stage-output-names: OK — no stage names another stage's output ⏎ tests/integration/release-report-workflow-test.sh:363: replaces _release_run, which our own code defines, with a stand-in: _release_run() { ⏎ lint-test-determinism: mock the remote service (mock_binary <cmd>), or wait for a marker the process writes before signalling it; a line that must stay may be marked '# determinism-ok: <reason>' (ADR-012)
  - points at: tests/integration/release-report-workflow-test.sh

## Failing tests

```
failed | package.json | lint | exited 1: lint-adr-enforced-by: 25 live ADR(s) checked, every one enforced or baselined ⏎ lint-adr-citations: 5722 citation(s) checked, each names an ADR and section that exist ⏎ lint-plain-prompts: 87 model-facing source(s) checked, plain ⏎ lint-stage-output-names: OK — no stage names another stage's output ⏎ tests/integration/release-report-workflow-test.sh:363: replaces _release_run, which our own code defines, with a stand-in: _release_run() { ⏎ lint-test-determinism: mock the remote service (mock_binary <cmd>), or wait for a marker the process writes before signalling it; a line that must stay may be marked '# determinism-ok: <reason>' (ADR-012)
```
