# Test stage summary

- failed: package.json
- verdict: fail
- passed: 22060
- failed: 1
- exit_code: 1

## Failing files

- package.json — lint — exited 1: lint-adr-enforced-by: 25 live ADR(s) checked, every one enforced or baselined ⏎ lint-adr-citations: 5773 citation(s) checked, each names an ADR and section that exist ⏎ lint-plain-prompts: 87 model-facing source(s) checked, plain ⏎ lint-stage-output-names: OK — no stage names another stage's output ⏎ lint-test-real-tree: clean ⏎ lint-function-size: core/plugin-registry/hook-call-once.sh: _plugin_hook_call_once is 485 lines, more than the config/function-size-always-shrink.txt count of 484. A listed function never grows (ADR-065 §6).

## Failing tests

```
failed | package.json | lint | exited 1: lint-adr-enforced-by: 25 live ADR(s) checked, every one enforced or baselined ⏎ lint-adr-citations: 5773 citation(s) checked, each names an ADR and section that exist ⏎ lint-plain-prompts: 87 model-facing source(s) checked, plain ⏎ lint-stage-output-names: OK — no stage names another stage's output ⏎ lint-test-real-tree: clean ⏎ lint-function-size: core/plugin-registry/hook-call-once.sh: _plugin_hook_call_once is 485 lines, more than the config/function-size-always-shrink.txt count of 484. A listed function never grows (ADR-065 §6).
```
