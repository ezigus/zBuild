## build — pass

- changed no file

- over 1 pass(es), 1 iteration(s)
- DSSTEP-1: done — scripts/lib/secret-patterns.sh | def zb_mask_secrets: walk(if type != "string" then . else (holds)
- DSSTEP-2: done — scripts/lib/judge.sh | judge_base_path_v() { (holds)
- DSSTEP-3: done — core/router/tool-hook.sh |         --read-dir)   places+=("$2"); shift 2 ;; (holds)
- DSSTEP-4: done — core/router/tool-hook.sh | if [[ "${1:-}" == --mask-reads ]]; then (holds)
- DSSTEP-5: done — core/router/call-tools.sh |     _route_run_copy_v copy (holds)
- DSSTEP-6: done — core/router/permissions.sh |         _ROUTE_MASK_LOG="$_scratch_dir/.zb-read-mask.log" (holds)
- DSSTEP-7: done — core/router/route-loop-parts.sh | _route_report_masked_reads() { (holds)
- DSSTEP-8: done — config/event-schema.json |     "router.read.redacted", (holds)
- DSSTEP-9: done — docs/adr/ADR-004-redaction.md | ### §6 — File reads are fenced and checked (holds)
- DSSTEP-10: done — docs/adr/ADR-003-model-calls.md | - `read-files`: a Read, Grep or Glob reaches only the repository, the old copy of the code from before the change (for any call of a run that has one) and the given test folders, plus the call's own notes file and stage scratch files. A path is resolved (`~`, `..`, links) before it is judged. The shell of `run-commands` is not fenced. (holds)
- DSSTEP-11: done — core/router/route.sh |     _route_report_masked_reads (holds)
- DSSTEP-12: done — config/file-size-always-shrink.txt | 1354|core/router/route.sh (holds)
- DSSTEP-13: not needed: plugins/agent/design/lib/run.sh is the same as before this change: it passes the old copy's path only as the local _DESIGN_BASE_DIR and exports no ZBUILD_ROUTE_READ_BASE
