## build — pass

- changed config/event-schema.json, config/file-size-always-shrink.txt, core/router/call-tools.sh, core/router/permissions.sh, core/router/route-loop-parts.sh, core/router/route.sh, core/router/tool-hook.sh, docs/adr/ADR-003-model-calls.md, docs/adr/ADR-004-redaction.md, plugins/agent/design/lib/run.sh, scripts/lib/judge.sh, scripts/lib/secret-patterns.sh (+251 / -25)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: done — scripts/lib/secret-patterns.sh | def zb_mask_secrets: walk(if type != "string" then . else
- DSSTEP-2: done — scripts/lib/judge.sh | judge_base_path_v() {
- DSSTEP-3: done — core/router/tool-hook.sh |         --read-dir)   places+=("$2"); shift 2 ;;
- DSSTEP-4: done — core/router/tool-hook.sh | if [[ "${1:-}" == --mask-reads ]]; then
- DSSTEP-5: done — core/router/call-tools.sh |     _ROUTE_HOOK_FLAGS+=(--read-dir "$2" --read-dir "$d")
- DSSTEP-6: done — core/router/permissions.sh |         _ROUTE_MASK_LOG="$_scratch_dir/.zb-read-mask.log"
- DSSTEP-7: done — core/router/route-loop-parts.sh | _route_report_masked_reads() {
- DSSTEP-8: done — config/event-schema.json |     "router.read.redacted",
- DSSTEP-9: done — docs/adr/ADR-004-redaction.md | ### §6 — File reads are fenced and checked
- DSSTEP-10: done — docs/adr/ADR-003-model-calls.md | - `read-files`: a Read, Grep or Glob reaches only the repository, the old copy of the code from before the change (for a judge, a call with neither `edit-files` nor `run-commands`, and for a call the engine sends to it) and the given test folders, plus the call's own notes file and stage scratch files. A path is resolved (`~`, `..`, links) before it is judged. The shell of `run-commands` is not fenced.
- DSSTEP-11: done — core/router/route.sh |     _route_report_masked_reads
- DSSTEP-12: done — config/file-size-always-shrink.txt | 1354|core/router/route.sh
- DSSTEP-13: done — plugins/agent/design/lib/run.sh |     local -x ZBUILD_ROUTE_READ_BASE="$_base_dir"
