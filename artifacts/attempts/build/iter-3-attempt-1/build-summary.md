## build — pass

- changed core/plugin-registry/hook-call-once.sh, core/plugin-registry/stage-stop.sh, docs/adr/ADR-004-redaction.md, docs/adr/ADR-067-what-a-stage-is-shown.md, scripts/lib/merge-base.sh, scripts/lib/secret-patterns.sh (+48 / -11)

- over 1 pass(es), 1 iteration(s)
- DSSTEP-1: done — code: scripts/lib/secret-patterns.sh |     | gsub("(?<k>" + $key + ")(?<q>[\"'])(?=" + $val + ")(?:\\\\.|\\k<q>(?=\\w)|(?!\\k<q>)[^\\n])*"; "\(.k)\(.q)<secret>"; "i")
- DSSTEP-2: done — scripts/lib/judge.sh | judge_base_path_v() { (holds)
- DSSTEP-3: done — code: core/router/tool-hook.sh |         --read-dir)   places+=("$2"); shift 2 ;;
- DSSTEP-4: done — core/router/tool-hook.sh | if [[ "${1:-}" == --mask-reads ]]; then (holds)
- DSSTEP-5: done — core/router/call-tools.sh |     _route_run_copy_v copy (holds)
- DSSTEP-6: done — core/router/permissions.sh |         _ROUTE_MASK_LOG="$_scratch_dir/.zb-read-mask.log" (holds)
- DSSTEP-7: done — core/router/route-loop-parts.sh | _route_report_masked_reads() { (holds)
- DSSTEP-8: done — config/event-schema.json |     "router.read.redacted", (holds)
- DSSTEP-9: done — code: docs/adr/ADR-004-redaction.md | A stage's file reads (Read, Grep, Glob) stay inside the places the call may read (ADR-003 §4). What a read returns is held to the same secret check (`scripts/lib/secret-patterns.sh`): each value it detects is redacted before the model sees it. A result that cannot be checked is withheld: the model's turn ends on it, and no read is allowed when the check cannot be loaded. The run says which happened, redacted or withheld (`router.read.redacted`), also when the stage's time limit or a signal stops it before the call returns, a map's members included.
- DSSTEP-10: done — docs/adr/ADR-003-model-calls.md | - `read-files`: a Read, Grep or Glob reaches only the repository, the old copy of the code from before the change (for any call of a run that has one) and the given test folders, plus the call's own notes file and stage scratch files. A path is resolved (`~`, `..`, links) before it is judged. The shell of `run-commands` is not fenced. (holds)
- DSSTEP-11: done — core/router/route.sh |     _route_report_masked_reads (holds)
- DSSTEP-12: done — config/file-size-always-shrink.txt | 1354|core/router/route.sh (holds)
- DSSTEP-13: not needed: plugins/agent/design/lib/run.sh is the same as before this change: it passes the old copy's path only as the local _DESIGN_BASE_DIR and exports no ZBUILD_ROUTE_READ_BASE (holds)
- DSSTEP-14: done — code: scripts/lib/merge-base.sh |     if { printf '%s' "$_zcf_body" > "$_zcf_copy"; } 2>/dev/null; then
- DSSTEP-15: done — code: core/plugin-registry/stage-stop.sh |     stage_scratch_dir_v d "" any && _lc_report_masked_reads "${d%/*}"/*
- DSSTEP-16: done — code: core/plugin-registry/hook-call-once.sh |     [[ "$hook_name" != run ]] || _lc_report_masked_reads "${ZBUILD_STAGE_SCRATCH:-}"   # #2660: a call stopped mid-way
- DSSTEP-17: done — code: docs/adr/ADR-067-what-a-stage-is-shown.md | A check call reads the code and git for itself, is pointed at the change, and is never shown its own stage's reasoning or earlier verdict. It quotes what it complains about. Design's check, test-author's check and intake's repository check read the code from before the change in a read-only copy of the base commit, `<run state>/base-code`, outside the repository and made once per base commit; teardown removes it. A check pointed at a patch is pointed at a copy of it in its stage scratch, which it may read (ADR-003 §4); when the copy cannot be written it is told so and given the changed files, never the patch text.
