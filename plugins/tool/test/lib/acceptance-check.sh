#!/usr/bin/env bash
# The test stage's acceptance check (ADR-069 §6): the design's SPECs against
# their tests. Sourced by plugins/tool/test/plugin.sh after its bootstrap.
#
# Level 0: a change that edits production code needs ≥1 [code] requirement
#          (ADR-069 §6, #2304) — otherwise it fails as unclaimed_code.
# Level 1: every SPEC in the design's records must have ≥1
#          [SPEC-n]-tagged assertion in the test folders (#2508).
# Level 2: each code SPEC-n's tagged test must fail at the merge-base baseline
#          and pass at HEAD (negative control — rejects tautological "green but
#          inert" tests, the #844 defect class). Done and no-code SPECs are not
#          run (ADR-069 §6).
# Level 3: each changed code file is put back to merge-base on its own
#          (all other changes kept at HEAD), and ≥1 test file must flip
#          pass→fail — proving the change is load-bearing.
# Preconditions (manifest `preconditions`): when any is unmet the gate NO-OPS
# (verdict=pass, reason=precondition_unmet) so it is safe to compose into repos
# that do not use the SPEC methodology. No model call.

# The gate's failure vocabulary → disposition → reason mapping lives in this
# plugin (here and in lib/reason.sh), not in the cycle engine: ADR-021 keeps the
# engine generic, knowing none of this gate's vocabulary.

[[ -n "${_ZBUILD_ACCEPTANCE_GATE_LOADED:-}" ]] && return 0
_ZBUILD_ACCEPTANCE_GATE_LOADED=1

# shellcheck source=../../../../scripts/lib/plugin-bootstrap.sh
_AG_ROOT="$_ZBUILD_PLUGIN_ROOT"
# shellcheck source=../../../../scripts/lib/acceptance-disposition.sh
source "$_AG_ROOT/scripts/lib/acceptance-disposition.sh"
# shellcheck source=../../../../core/event-bus/event-bus.sh
source "$_AG_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../../../scripts/lib/stage-summary.sh
source "$_AG_ROOT/scripts/lib/stage-summary.sh"
# #2366: the one writer of a stage's result (contract 3).
# shellcheck source=../../../../scripts/lib/stage-result.sh
source "$_AG_ROOT/scripts/lib/stage-result.sh"
# #1241: mechanical gates open no router/command span, so this plugin sources the
# stage-io chokepoint directly (router plugins get it via route.sh) to frame its
# operator summary. Load-once sentinel makes this a no-op when the runner already
# sourced it; a standalone/subprocess dispatch still gets stage_io_begin/end.
# shellcheck source=../../../../core/output/stage-io.sh
source "$_AG_ROOT/core/output/stage-io.sh"
# #963: source the read-only grammar libs from _ZBUILD_CONTRACT_LIB_DIR (set by
# zbuild_plugin_bootstrap above) so a self-host run reads the working-tree grammar.
# A lib that fails to load is recorded, never swallowed: the gate fails on it
# (ADR-069 amendment 2026-10-09, #1752). The libs record their own dependencies
# in the same list.
# shellcheck source=../../../../scripts/lib/acceptance-block.sh
source "$_ZBUILD_CONTRACT_LIB_DIR/acceptance-block.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-block.sh"
# shellcheck source=../../../../scripts/lib/acceptance-coverage.sh
source "$_ZBUILD_CONTRACT_LIB_DIR/acceptance-coverage.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-coverage.sh"
# shellcheck source=../../../../scripts/lib/acceptance-negctl.sh
source "$_ZBUILD_CONTRACT_LIB_DIR/acceptance-negctl.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-negctl.sh"
# shellcheck source=../../../../scripts/lib/acceptance-reachability.sh
source "$_ZBUILD_CONTRACT_LIB_DIR/acceptance-reachability.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-reachability.sh"
# merge-base.sh (zbuild_resolve_merge_base) — needed by the precondition check;
# also sourced transitively by negctl/reachability. Load-once sentinel = no-op.
# shellcheck source=../../../../scripts/lib/merge-base.sh
source "$_ZBUILD_CONTRACT_LIB_DIR/merge-base.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" merge-base.sh"
# The gate's reason, operator summary and small helpers (#2304: keeps this file under 500 lines).
# shellcheck source=./acceptance-reason.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/acceptance-reason.sh"

# _ag_negctl_line_id_v <var> <line> — the SPEC id a NEGCTL line is about, or
# empty. #1715: on an ERROR line it rides in the detail token after the colon.
# #2462: any id of the contract's shape, descriptive (FSTG-1) or old (SPEC-n).
_ag_negctl_line_id_v() {
    local -n _anl="$1"; _anl=""
    if [[ "$2" =~ ^NEGCTL\ (PASS|FAIL|SKIP)\ (${_ACCEPTANCE_ID_ERE}) ]]; then _anl="${BASH_REMATCH[2]}"
    elif [[ "$2" =~ ^NEGCTL\ ERROR\ interrupted:(${_ACCEPTANCE_ID_ERE}) ]]; then _anl="${BASH_REMATCH[1]}"; fi
    return 0
}

# _ag_cheap_levels <design> <repo> — Levels 0 and 1, which need no test run.
# Adds to the caller's failures, verdict and untagged_ids.
_ag_cheap_levels() {
    local design_md="$1" repo_root="$2" line sid
    # ── Level 0: code nobody claims (#2304, ADR-069 §6) ──────────────────────
    # A [no-code] or [done] requirement is never run against the old code, so
    # a change that edits production code needs at least one [code]
    # requirement — or nothing shows its tests fail without it. Reported with
    # the other levels in the same pass (#1220), not as an early exit.
    local _uc_path _uc_n=0 _uc_first=""
    while IFS= read -r line; do
        [[ "$line" == "UNCLAIMED_CODE "* ]] || continue
        _uc_path="${line#UNCLAIMED_CODE }"
        failures+=("unclaimed_code:$_uc_path")
        [[ -z "$_uc_first" ]] && _uc_first="$_uc_path"
        _uc_n=$((_uc_n + 1))
        verdict="fail"
    done < <(acceptance_unclaimed_code_check "$design_md" "$repo_root" || true)
    if [[ "$_uc_n" -gt 0 ]]; then
        eb_emit_event "acceptance.gate.unclaimed_code" "stage=acceptance-gate" \
            "files=$_uc_n" "first=$_uc_first"
    fi

    # ── Level 1: SPEC-n tag-presence ─────────────────────────────────────────
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        # line: "UNTAGGED SPEC-n"
        sid="${line#UNTAGGED }"
        failures+=("untagged_spec:$sid")
        untagged_ids="$untagged_ids$sid "
        verdict="fail"
        eb_emit_event "acceptance.gate.untagged_spec" "stage=acceptance-gate" "spec_id=$sid"
    done < <(acceptance_coverage_check "$design_md" "$repo_root" || true)
}

# acceptance_quick_check <stage_id> <state_file> <repo_root> — the check's parts
# that need no test run, before the suite (ADR-069 §6). A problem found is
# written as the check's result and returns 1, so the try stops before any test
# runs; anything else writes nothing and returns 0, and the full check runs
# later, reusing the contract found (_TEST_AG_QUICK_DESIGN), the starting
# commit once looked up (_TEST_AG_QUICK_BASE, _TEST_AG_QUICK_TRIED) and, when
# these parts found nothing, not running them again (_TEST_AG_QUICK_CLEAN).
acceptance_quick_check() {
    local state_dir="${2%/*}" repo_root="$3" design_md
    local artifact_dir="$state_dir/artifacts"
    design_md="$(earlier_acceptance_contract "$artifact_dir" "$state_dir" 2>/dev/null || true)"
    _TEST_AG_QUICK_DESIGN="$design_md"
    [[ -z "$(_ag_load_problems)" && -f "$design_md" ]] && zb_design_load "$design_md" \
        && zb_design_has_contract "$design_md" || return 0
    _TEST_AG_QUICK_TRIED=1; zbuild_resolve_merge_base_v _TEST_AG_QUICK_BASE "$repo_root" 2>/dev/null || true
    [[ -n "$_TEST_AG_QUICK_BASE" ]] || return 0
    local verdict="pass" untagged_ids=" " severity reason; local -a failures=()
    _ag_cheap_levels "$design_md" "$repo_root"
    (( ${#failures[@]} )) || { _TEST_AG_QUICK_CLEAN=1; return 0; }
    severity="$(_ag_classify_disposition "${failures[@]}")"
    [[ "$severity" != advisory ]] || return 0
    reason="$(_ag_build_reason "${failures[@]}")"
    printf '%s\n' "$reason" | atomic_write "$artifact_dir/acceptance-summary.txt" || true
    _ag_write_result "$artifact_dir/acceptance-gate-result.json" fail "$reason" \
        "$(jq -cn --arg sv "$severity" --argjson f "$(printf '%s\n' "${failures[@]}" | jq -R . | jq -s .)" \
            --argjson p "$(_ag_problems_json "${failures[@]}")" '{severity:$sv,failures:$f,problems:$p}')"
    eb_emit_event "acceptance.gate.complete" "stage=acceptance-gate" "outcome=fail" "reason=$reason"
    return 1
}

acceptance_gate_run() {
    local _stage_id="$1"
    local state_file="$2"
    if [[ -z "$state_file" ]]; then
        error "acceptance_gate_run: requires <stage_id> <state_file>"
        return 2
    fi
    local state_dir; state_dir="$(dirname "$state_file")"
    local artifact_dir="$state_dir/artifacts"
    local result_file="$artifact_dir/acceptance-gate-result.json"
    # #2364: the acceptance contract, found by what it contains.
    local design_md="${_TEST_AG_QUICK_DESIGN:-}"
    [[ -n "$design_md" ]] || design_md="$(earlier_acceptance_contract "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null || true)"

    # ADR-069 #1188: plumb the per-test timeout knob and a diagnostic-log dir to
    # the negctl/reachability libs (they read these two env vars).
    export ZBUILD_NEGCTL_TIMEOUT; ZBUILD_NEGCTL_TIMEOUT="$(_ag_resolve_negctl_timeout "${_stage_id:-acceptance-gate}")"
    export ZBUILD_NEGCTL_ARTIFACT_DIR="$artifact_dir"
    # #2611 (ADR-021 §7): each per-item log type is in its own folder, emptied
    # here: a log for a SPEC or file this run does not check is not this run's.
    [[ -d "$artifact_dir/negctl" || -d "$artifact_dir/reachability" ]] \
        && { rm -rf "${artifact_dir:?}/negctl" "${artifact_dir:?}/reachability" 2>/dev/null || true; }
    # #2110: the measured per-file bound reads the declared `test_timing` input
    # (name-matched, ADR-067 §1); the libs never construct the path.
    local _timing_log=""
    if [[ -n "${ZBUILD_STAGE_INPUTS:-}" && -s "${ZBUILD_STAGE_INPUTS:-}" ]]; then
        _timing_log="$(jq -r '.inputs.test_timing // empty' "$ZBUILD_STAGE_INPUTS" 2>/dev/null || true)"
    fi
    export ZBUILD_NEGCTL_TIMING_LOG="$_timing_log"
    # One event per acceptance test file naming the bound each of its runs gets
    # and where it came from — how a run proves the measured path fired.
    local _ft_tf _ft_s
    while IFS= read -r _ft_tf; do
        [[ -n "$_ft_tf" ]] || continue
        _ft_s="$(_acceptance_file_timeout "$_ft_tf" "$ZBUILD_NEGCTL_TIMEOUT")"
        eb_emit_event "acceptance.gate.file_timeout" "stage=acceptance-gate" "testfile=$_ft_tf" \
            "timeout_s=$_ft_s" "source=$([[ "$_ft_s" != "$ZBUILD_NEGCTL_TIMEOUT" ]] && echo measured || echo stage)"
    done < <(acceptance_list_testfiles "$design_md" 2>/dev/null || true)

    # repo_root = git toplevel of the working tree (where build's commits live);
    # fall back to PWD when not in a git tree (degraded; negctl will report).
    local repo_root; repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

    eb_emit_event "acceptance.gate.start" "stage=acceptance-gate"

    # ── The gate's own code loaded (#1752) ───────────────────────────────────
    # Checked before anything else: a gate missing part of its code cannot even
    # read the preconditions, and whatever it concluded would be a guess.
    local _ag_load_problem
    _ag_load_problem="$(_ag_load_problems)"
    if [[ -n "$_ag_load_problem" ]]; then
        _ag_fail_load "$result_file" "$_ag_load_problem"
        return 1
    fi

    # ── Precondition 1: design's records hold a contract ────────────────────
    # The methodology-adoption discriminator (generalizes the historical no-block
    # skip; #2678: design's records). No design records → no-op; records with no
    # SPEC → fail closed (a contract with nothing in it must NOT bypass the gate).
    if [[ ! -f "$design_md" ]] || ! zb_design_load "$design_md"; then
        _ag_noop_precondition_unmet "$result_file" "design_acceptance_block"
        return 0
    fi
    if ! zb_design_has_contract "$design_md"; then
        _ag_write_result "$result_file" fail "malformed_acceptance_block" \
            '{"severity":"terminal","failures":["malformed_acceptance_block"]}'
        printf 'verdict=fail\nreason=malformed_acceptance_block\n' \
            | atomic_write "$artifact_dir/acceptance-summary.txt" || true
        eb_emit_event "acceptance.gate.untagged_spec" "stage=acceptance-gate" "reason=malformed_acceptance_block"
        eb_emit_event "acceptance.gate.complete" "stage=acceptance-gate" "outcome=fail" "reason=malformed_acceptance_block"
        return 1
    fi

    # ── Precondition 2: git merge-base resolvable ────────────────────────────
    # The negative control and reachability revert need a baseline: a merge-base
    # against the RESOLVED trunk (origin/HEAD → known names → local, #1655). A
    # shallow/non-git checkout resolves none, and since #1655 that is reported as
    # empty rather than papered over with a HEAD~1 guess; no-op rather than
    # hard-fail (a baseline-resolve miss is already an advisory disposition).
    if [[ -z "${_TEST_AG_QUICK_BASE:-}" ]] && { [[ -n "${_TEST_AG_QUICK_TRIED:-}" ]] || [[ -z "$(zbuild_resolve_merge_base "$repo_root" 2>/dev/null)" ]]; }; then
        _ag_noop_precondition_unmet "$result_file" "merge_base_resolvable"
        return 0
    fi

    # ── Precondition 3: block declares a contract to check ───────────────────
    # An empty/placeholder block (no SPEC ids AND no tagged test) is not adopted
    # methodology → no-op. A block that declares SPEC ids with no test holding
    # their tags falls through to Level 1 (untagged_spec fail) — teeth
    # preserved, NOT a no-op.
    if [[ -z "$(acceptance_list_spec_ids "$design_md" 2>/dev/null || true)" \
        && -z "$(acceptance_list_testfiles "$design_md" 2>/dev/null || true)" ]]; then
        _ag_noop_precondition_unmet "$result_file" "tagged_testfiles"
        return 0
    fi

    local verdict="pass"
    local -a failures=()
    # #2304: what the pass reason counts (ADR-069) — requirements checked on the
    # old and new code, already done, and needing no code.
    local _ag_n_checked=0 _ag_n_done=0 _ag_n_nocode=0 _ag_n_doc=0
    # #1752: SPECs a NEGCTL line named, whatever it said, and whether negctl
    # reported a run-wide error — together they tell "checked nothing" apart.
    local _ag_statused=" " _ag_negctl_error=0
    # #1211: one concise verdict line per SPEC (negctl) / per WIRING target
    # (reachability), surfaced to the operator after the checks run.
    local -a summary_lines=()
    local line
    # #1220: SPEC ids flagged untagged at Level 1, so Level 2 can suppress the
    # redundant no_testfile it would emit for the SAME id (one root cause, one
    # report). Space-delimited set (" SPEC-1 SPEC-2 ") — membership via glob
    # pattern `*" $sid "*`; simpler than declare -A for a small id set.
    local untagged_ids=" "

    # Levels 0 and 1: what needs no test run, unless the quick check found nothing there.
    [[ -n "${_TEST_AG_QUICK_CLEAN:-}" ]] || _ag_cheap_levels "$design_md" "$repo_root"

    # ── Level 2: baseline negative-control ───────────────────────────────────
    # #1220: runs REGARDLESS of Level 1's outcome so every violation class (e.g.
    # a tautological [code] SPEC) is reported in the SAME pass — no whack-a-mole.
    # #2508: each SPEC's test files, found by tag once, for the readout below.
    local -A _ag_files=()
    acceptance_spec_files_v _ag_files "$design_md" "$repo_root"
    {
        while IFS= read -r line; do
            [[ -z "$line" ]] && continue
            # Enrich NEGCTL PASS/FAIL/SKIP lines with SPEC desc and assertion label (#1684)
            local _e_enriched="$line" _e_eid=""
            _ag_negctl_line_id_v _e_eid "$line"
            [[ -n "$_e_eid" ]] && _ag_statused="$_ag_statused$_e_eid "
            if [[ -n "$_e_eid" ]]; then
                local _e_desc _e_label _e_tf_line
                _e_desc="$(acceptance_spec_desc "$design_md" "$_e_eid")"
                local -a _e_tf=()
                for _e_tf_line in ${_ag_files[$_e_eid]:-}; do _e_tf+=("$_e_tf_line"); done
                [[ -z "$_e_desc" ]] && _e_desc="<no description>"
                _e_label="$(acceptance_find_assertion_label "$repo_root" "$_e_eid" "${_e_tf[@]+"${_e_tf[@]}"}")"
                [[ -z "$_e_label" ]] && _e_label="<none found>"
                # #1684: the design's claim and the asserted label go on their
                # own lines, aligned. A mismatch between them is the failure this
                # readout exists to expose, and it is only legible side by side —
                # appended to the verdict line the pair runs past the terminal
                # edge and wraps, which is where the #1662 mismatch hid.
                _e_enriched="${line}"$'\n'"      design : ${_e_desc}"$'\n'"      asserts: ${_e_label//$'\n'/$'\n'      asserts: }"
            fi
            summary_lines+=("$_e_enriched")  # #1211: one operator line per SPEC (enriched)
            case "$line" in
                "NEGCTL PASS "*) _ag_n_checked=$((_ag_n_checked + 1)) ;;  # control confirmed
                "NEGCTL SKIP "*" already_done") _ag_n_done=$((_ag_n_done + 1)) ;;
                "NEGCTL SKIP "*" no_code")      _ag_n_nocode=$((_ag_n_nocode + 1)) ;;
                "NEGCTL SKIP "*" doc")          _ag_n_doc=$((_ag_n_doc + 1)) ;;
                "NEGCTL SKIP "*) : ;;  # no_impl_delta — legitimate skip
                "NEGCTL FAIL "*)
                    # "NEGCTL FAIL <spec_id> <reason>"
                    local rest="${line#NEGCTL FAIL }"
                    local sid="${rest%% *}" reason="${rest#* }" why=""
                    # A no-result line says which (ADR-078 §5): skipped or untested.
                    if [[ "$reason" == *" "* ]]; then why="${reason#* }"; reason="${reason%% *}"; fi
                    # #1220: an untagged SPEC necessarily has no tagged testfile;
                    # negctl reports no_testfile for it, but Level 1 already flagged
                    # it as untagged_spec — suppress the duplicate.
                    if [[ "$reason" == "no_testfile" && "$untagged_ids" == *" $sid "* ]]; then
                        continue
                    fi
                    failures+=("$reason${why:+:$why}:$sid")
                    verdict="fail"
                    eb_emit_event "acceptance.gate.tautology" "stage=acceptance-gate" \
                        "spec_id=$sid" "reason=$reason"
                    ;;
                "NEGCTL ERROR "*)
                    [[ -z "$_e_eid" ]] && _ag_negctl_error=1
                    local detail="${line#NEGCTL ERROR }"
                    verdict="fail"
                    # ADR-078 §5: commands or a result it cannot use checked nothing.
                    if _ag_unusable_failure "$detail"; then continue; fi
                    failures+=("negctl_error:$detail")
                    case "$detail" in
                        baseline_resolve_failed)
                            eb_emit_event "acceptance.gate.baseline_resolve_failed" "stage=acceptance-gate" ;;
                        worktree_failed*)
                            eb_emit_event "acceptance.gate.worktree_failed" "stage=acceptance-gate" "detail=$detail" ;;
                        interrupted:*)
                            # A run stopped before its end (ADR-078 §5): not measured, non-terminal.
                            eb_emit_event "acceptance.gate.negctl_timeout" "stage=acceptance-gate" \
                                "spec_id=${detail#interrupted:}" "timeout_s=${ZBUILD_NEGCTL_TIMEOUT:-60}" ;;
                    esac
                    ;;
            esac
        done < <(acceptance_negctl_check "$design_md" "$repo_root" || true)
    }

    # #1752: a block with SPEC lines where the negative control named none of
    # them evaluated nothing — its code died before reporting. Not a pass.
    if [[ "$_ag_statused" == " " && "$_ag_negctl_error" -eq 0 ]]; then
        local _ag_nspec
        _ag_nspec="$(acceptance_list_spec_ids "$design_md" 2>/dev/null | awk 'NF { n++ } END { print n + 0 }')"
        if [[ "$_ag_nspec" -gt 0 ]]; then
            failures+=("nothing_checked:$_ag_nspec")
            verdict="fail"
            eb_emit_event "acceptance.gate.nothing_checked" "stage=acceptance-gate" "specs=$_ag_nspec"
        fi
    fi

    # ── Level 3: reachability — each file put back on its own ────────────────
    # #1220: runs REGARDLESS of Level 1/2 outcome so its violations surface in
    # the SAME pass as any Level-1/2 violation; every changed code file is checked.
        {
            while IFS= read -r line; do
                [[ -z "$line" ]] && continue
                summary_lines+=("$line")  # #1211: one operator line per WIRING target
                case "$line" in
                    "REACHABILITY PASS "*) : ;;  # wiring / change is load-bearing
                    "REACHABILITY EXEMPT none")
                        eb_emit_event "acceptance.gate.wiring_exempt" "stage=acceptance-gate" ;;
                    "REACHABILITY SKIP "*)   : ;;  # no_impl_delta
                    "REACHABILITY FAIL inert_wiring "*)
                        local target="${line#REACHABILITY FAIL inert_wiring }"
                        failures+=("inert_wiring:$target")
                        verdict="fail"
                        eb_emit_event "acceptance.gate.inert_wiring" "stage=acceptance-gate" \
                            "target=$target"
                        ;;
                    # #2575: untested; unasked — and the design names it nowhere.
                    "REACHABILITY FAIL untested_change "*|"REACHABILITY FAIL unasked_change "*)
                        local _uc="${line#REACHABILITY FAIL }"; local _uf="${_uc#* }"; _uc="${_uc%% *}"
                        failures+=("$_uc:$_uf")
                        verdict="fail"
                        eb_emit_event "acceptance.gate.$_uc" "stage=acceptance-gate" "file=${_uf%@*}"
                        ;;
                    "REACHABILITY FAIL not_passing_at_head "*)
                        # #2109: "<target> <tf>" — the file is red at HEAD, so
                        # no revert can flip it. Same class negctl reports per
                        # SPEC (#2097: recoverable, escalates on iter≥2).
                        local _rest="${line#REACHABILITY FAIL not_passing_at_head }"
                        local _tgt="${_rest%% *}" _tf="${_rest#* }"
                        failures+=("not_passing_at_head:$_tf")
                        verdict="fail"
                        eb_emit_event "acceptance.gate.not_passing_at_head" "stage=acceptance-gate" \
                            "target=$_tgt" "testfile=$_tf" "source=reachability"
                        ;;
                    "REACHABILITY FAIL no_result "*)
                        failures+=("no_result_put_back:${line#REACHABILITY FAIL no_result }")
                        verdict="fail"
                        ;;
                    "REACHABILITY FAIL no_testfiles "*)
                        local _tgt="${line#REACHABILITY FAIL no_testfiles }"
                        failures+=("no_testfiles:$_tgt")
                        verdict="fail"
                        eb_emit_event "acceptance.gate.no_testfiles" "stage=acceptance-gate" \
                            "target=$_tgt"
                        ;;
                    "REACHABILITY FAIL wiring_not_on_path "*)
                        local target="${line#REACHABILITY FAIL wiring_not_on_path }"
                        failures+=("wiring_not_on_path:$target")
                        verdict="fail"
                        eb_emit_event "acceptance.gate.wiring_not_on_path" "stage=acceptance-gate" \
                            "target=$target"
                        ;;
                    "REACHABILITY ERROR "*)
                        local detail="${line#REACHABILITY ERROR }"
                        verdict="fail"
                        if _ag_unusable_failure "$detail"; then continue; fi
                        failures+=("reachability_error:$detail")
                        # A run stopped before its end (ADR-078 §5): not measured, non-terminal.
                        [[ "$detail" == interrupted:* ]] && eb_emit_event "acceptance.gate.reachability_timeout" \
                            "stage=acceptance-gate" "target=${detail#interrupted:}" "timeout_s=${ZBUILD_NEGCTL_TIMEOUT:-60}"
                        ;;
                esac
            done < <(acceptance_reachability_check "$design_md" "$repo_root" || true)
        }

    # ── Classify + compose operator reason ───────────────────────────────────
    # `disposition` is the GENERIC ADR-021 word; the loop no longer reads it —
    # it ends by its records (audit C1), and this stage's findings keep it
    # going. `reason` (#1220) is the human-readable message that NAMES the
    # offending SPEC ids + class.
    local failures_json="[]" disposition reason_msg=""
    # The diagnosis reaches the next prompts as this stage's numbered findings
    # and `summary: true` output (ADR-067 §8, #2271).
    # SPEC-vocabulary → generic-field mapping stays HERE (ADR-021). verdict /
    # disposition / rc UNCHANGED.
    # #2161: two words, two fields. `disposition` is ADR-054's closed set —
    # how THIS stage stopped — and the gate reached a conclusion on every one
    # of these paths, so it is `complete` whatever the verdict. The cycle-policy
    # word (`none`/`recoverable`/`advisory`/`terminal`, ADR-021) is `severity`:
    # the orchestrator halts on terminal and the aggregator demotes advisory
    # from there. #1840 run 6 passed all 19 SPECs and the run ended blocked —
    # the pass path wrote `disposition: none` and no `reason`, and the v2
    # reader (verdict.sh) refused it. The fail paths carried the same wrong
    # words and were only ever tolerated because rc≠0 skips the reader.
    local severity="none"
    disposition="complete"
    if [[ ${#failures[@]} -gt 0 ]]; then
        failures_json="$(printf '%s\n' "${failures[@]}" | jq -R . | jq -s .)"
        severity="$(_ag_classify_disposition "${failures[@]}")"
        reason_msg="$(_ag_build_reason "${failures[@]}")"
        # #1752: a check that reported on nothing did not do its work; nor
        # did one whose commands or results it could not use (ADR-078 §5).
        [[ " ${failures[*]} " =~ \ (nothing_checked|results_unusable|test_commands_unusable): ]] && disposition="broken"
        # #2368: failures this gate could only not MEASURE (advisory) do not
        # block the loop. gate-aggregator used to excuse them; it is retired,
        # so the gate says so itself — pass, with the reason naming them.
        [[ "$severity" == "advisory" ]] && verdict="pass"
    fi
    # ADR-054: reason is mandatory; a pass says what it verified. Kept apart
    # from reason_msg, which is the VIOLATION prose the operator summary leads
    # with (#1220) — a pass must not read as a finding there. #2304: it counts
    # each status, so a pass that checked nothing on the old code says so.
    local _pass_reason="the acceptance check passed — ${_ag_n_checked} checked on the old and new code, ${_ag_n_done} already done, ${_ag_n_nocode} no code"
    if (( _ag_n_doc > 0 )); then _pass_reason+=", ${_ag_n_doc} doc (judged by reading it)"; fi
    # #2271 (ADR-068): the gate states its findings; it never decides who fixes
    # them. Every stage answers each finding, and the loops carry what nobody in
    # the build loop owns back to design.

    # ── Operator summary (#1211) ─────────────────────────────────────────────
    # Surface the concise per-check verdict lines the operator actually needs;
    # the raw nested-test replay stays in the negctl/reachability diagnostic logs.
    # #1220: lead with the human reason so the full violation scope is visible.
    if [[ -n "$reason_msg" ]]; then
        if [[ ${#summary_lines[@]} -gt 0 ]]; then
            summary_lines=("$reason_msg" "${summary_lines[@]}")
        else
            summary_lines=("$reason_msg")
        fi
    fi
    # #2124: ADR-067 §8 — written on EVERY path. A block with no
    # SPEC ids yields no per-check line, and a `summary: true` output is not
    # cleared per iteration, so the previous iteration's file shipped as
    # this one's.
    if [[ ${#summary_lines[@]} -eq 0 ]]; then
        summary_lines=("verdict=$verdict reason=${reason_msg:-no_spec_lines}")
    fi
    if [[ ${#summary_lines[@]} -gt 0 ]]; then
        # #1684: persist BEFORE emitting. The emit above is a write to a terminal
        # fd and is gated on this stage having a stdout destination — on a
        # file-only install it produces nothing at all, and even when it fires it
        # survives only as long as the scrollback. The review lenses and any
        # post-hoc audit of a finished run read artifacts, so without this file
        # the design-vs-assertion pairing is visible to nobody after the run ends.
        mkdir -p "$state_dir/artifacts" 2>/dev/null || true
        printf '%s\n' "${summary_lines[@]}" \
            | atomic_write "$state_dir/artifacts/acceptance-summary.txt" || true
        _ag_emit_operator_summary "${_stage_id:-acceptance-gate}" "${summary_lines[@]}"
    fi

    # ── Write result artifact ────────────────────────────────────────────────
    # #2677 (ADR-077): each problem is one of test's records, written by test's
    # own checks from failures; the result holds no findings list.
    # #2366 (contract 3): one outcome — pass or fail, or `broken` when the gate
    # could not check anything. severity and failures stay top-level, where
    # the cycle and the aggregator read them.
    local _ag_outcome="$verdict" _ag_reason="${reason_msg:-$_pass_reason}"
    [[ "$disposition" != complete ]] && _ag_outcome="$disposition"
    _ag_write_result "$result_file" "$_ag_outcome" "$_ag_reason" \
        "$(jq -cn --arg sv "$severity" --argjson f "$failures_json" --argjson p "$(_ag_problems_json ${failures[@]+"${failures[@]}"})" \
            '{severity:$sv,failures:$f,problems:$p}')"

    eb_emit_event "acceptance.gate.complete" "stage=acceptance-gate" "outcome=$_ag_outcome" "reason=$_ag_reason"

    [[ "$verdict" == "fail" ]] && return 1
    return 0
}
