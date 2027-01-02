## issue-acceptance — fail

- judged the change against the issue: 1 finding(s) — RQRSLT-1 unmet

- IALINT-2 unmet about RQRSLT-1: Detected values are redacted or the turn is ended, and the run says so, but the change that does this makes the repository's lint fail. The line it adds to `_plugin_hook_call_once` to report a stopped call takes that function to 485 lines, above its count of 484 in `config/function-size-always-shrink.txt`, and `lint-function-size` refuses this (ADR-065 §6). — ACCEPTED IF: "A read whose result holds text that looks like a secret value (`scripts/lib/secret-patterns.sh`, the one definition) is refused or redacted before the model sees it, and the run says so", with a change that passes lint and grows no listed function.
