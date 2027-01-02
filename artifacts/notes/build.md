# build notes (#2660) — complete
- All plan steps DSSTEP-18..32 implemented.
- IALINT-2 fixed: the masked-read report in _plugin_hook_call_once shares the line with zb_branch_commit_export
  (function must stay at or under its count in config/function-size-always-shrink.txt).
- lint-function-size, lint-file-size, the lints after them and tests/unit/read-stopped-test.sh pass.
- Records written to scratch/build/build-reply.txt. Nothing left.
