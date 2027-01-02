## build — pass

- changed core/plugin-registry/hook-call-once.sh (+1 / -2)

- over 1 pass(es), 1 iteration(s)
- DSSTEP-18: done — code: scripts/lib/secret-patterns.sh | def zb_mask_secrets: walk(if type != "string" then . else (holds)
- DSSTEP-19: done — code: scripts/lib/judge.sh | judge_base_path_v() { (holds)
- DSSTEP-20: done — code: core/router/tool-hook.sh |         ver="$(claude --version </dev/null 2>/dev/null)" || ver="" (holds)
- DSSTEP-21: done — code: core/router/call-tools.sh |     _ROUTE_HOOK_FLAGS+=(--read-dir "$1" --read-dir "$d") (holds)
- DSSTEP-22: done — code: scripts/lib/merge-base.sh |         _zcf_say="The change, as a patch, is in $_zcf_copy: open it to read the change. The files in it:" (holds)
- DSSTEP-23: done — code: core/router/permissions.sh |         printf -v _post 'bash %q --mask-reads %q || { echo withheld >> %q; printf %q %q; }' \ (holds)
- DSSTEP-24: done — code: core/router/route-loop-parts.sh |         warn "router: a read result was withheld: it could not be checked for secrets, or the CLI may not mask it, so the model's turn was ended" >&2 (holds)
- DSSTEP-25: done — code: config/event-schema.json |     "router.read.redacted", (holds)
- DSSTEP-26: done — code: core/router/route.sh |     _route_report_masked_reads (holds)
- DSSTEP-27: done — code: config/file-size-always-shrink.txt | 1354|core/router/route.sh (holds)
- DSSTEP-28: done — code: core/plugin-registry/stage-stop.sh | _lc_report_masked_reads() { (holds)
- DSSTEP-29: done — code: core/plugin-registry/hook-call-once.sh |     [[ "$hook_name" != run ]] || { _lc_report_masked_reads "${ZBUILD_STAGE_SCRATCH:-}"; zb_branch_commit_export; }   # #2660: report a stopped call's reads
- DSSTEP-30: done — code: docs/adr/ADR-004-redaction.md | A stage's file reads (Read, Grep, Glob) stay inside the places the call may read (ADR-003 §4). What a read returns is held to the same secret check (`scripts/lib/secret-patterns.sh`): each value it detects is redacted before the model sees it. A result that cannot be checked is withheld: the model's turn ends on it, and no read is allowed when the check cannot be loaded. A result that holds a secret value is withheld the same way when the CLI may not replace it: Claude Code older than 2.1.319, or of a version that cannot be told. The run says which happened, redacted or withheld (`router.read.redacted`), also when the stage's time limit or a signal stops it before the call returns, a map's members included. (holds)
- DSSTEP-31: done — code: docs/adr/ADR-003-model-calls.md | - `read-files`: a Read, Grep or Glob reaches only the repository, the old copy of the code from before the change (for any call of a run that has one) and the given test folders, plus the call's own notes file and stage scratch files. A path is resolved (`~`, `..`, links) before it is judged. The shell of `run-commands` is not fenced. (holds)
- DSSTEP-32: done — code: docs/adr/ADR-067-what-a-stage-is-shown.md | A check call reads the code and git for itself, is pointed at the change, and is never shown its own stage's reasoning or earlier verdict. It quotes what it complains about. Design's check, test-author's check and intake's repository check read the code from before the change in a read-only copy of the base commit, `<run state>/base-code`, outside the repository and made once per base commit; teardown removes it. A check pointed at a patch is pointed at a copy of it in its stage scratch, which it may read (ADR-003 §4); when the copy cannot be written it is told so and given the changed files, never the patch text. (holds)
