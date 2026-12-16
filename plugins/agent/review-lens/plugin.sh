#!/usr/bin/env bash
# plugins/agent/review-lens — ONE advisory review lens as an isolated LLM stage.
#
# ADR-040 §3 (EPIC #1129 C1). Each advisory lens becomes its own first-class
# `kind: agent` stage so lenses are add/subtract-able and run as members of the
# ADR-039 `aggregate: advisory` parallel group. This evolves ADR-038's hand-rolled
# single-stage fan-out into composable lens stages while preserving its core
# discipline: ONE isolated LLM call per lens (ADR-038 §2 — not one prompt with N
# sections), fed redacted evidence through the ADR-004 chokepoint.
#
# Its findings are records (#2679 R2 R3, ADR-077): under the lens's own id
# prefix, in its own records file; its check call is the validator that closes
# them. When it fails is the template's to say (fail_on, #2368).
#
# ADR refs: ADR-001 (plugin contract), ADR-003/017 (models-as-data, per-stage
#           tier), ADR-004 (redaction chokepoint), ADR-018 (JSON envelope),
#           ADR-038 (lens content + isolated-call), ADR-040 (lens taxonomy).

[[ -n "${_ZBUILD_REVIEW_LENS_LOADED:-}" ]] && return 0
_ZBUILD_REVIEW_LENS_LOADED=1

# shellcheck source=../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]}"
# shellcheck source=../../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-summary.sh"
# #2366: the one writer of a stage's result (contract 3).
# shellcheck source=../../../scripts/lib/stage-result.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-result.sh"
# shellcheck source=../../../scripts/lib/manifest-records.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/manifest-records.sh"
_RL_DIR="$_ZBUILD_PLUGIN_DIR"
_RL_ROOT="$_ZBUILD_PLUGIN_ROOT"
# shellcheck source=../../../core/event-bus/event-bus.sh
source "$_RL_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../../core/router/route.sh
source "$_RL_ROOT/core/router/route.sh"
# ADR-028: shared LLM-agent framework (schema-gated reply parser, envelope parse).
# shellcheck source=../../../scripts/lib/llm-agent.sh
source "$_RL_ROOT/scripts/lib/llm-agent.sh"
# shellcheck source=../../../scripts/lib/test-paths.sh
source "$_RL_ROOT/scripts/lib/test-paths.sh"
# #896/#952: shared merge-base change-bundle resolver — the lens judges the same
# full-branch diff as `review`, not the (often empty) incremental build diff.patch.
# shellcheck source=../../../scripts/lib/merge-base.sh
source "$_RL_ROOT/scripts/lib/merge-base.sh"
# shellcheck source=../../../scripts/lib/judge.sh
source "$_RL_ROOT/scripts/lib/judge.sh"
# #721: strip stage-io banners and ANSI from input before the LLM prompt.
# shellcheck source=../../../scripts/lib/test-output-sanitize.sh
source "$_RL_ROOT/scripts/lib/test-output-sanitize.sh"
# ADR-050 (#1581): unified prior-work seam — seed from this lens's prior finding.
# shellcheck source=../../../scripts/lib/prior-output-reader.sh
source "$_RL_ROOT/scripts/lib/prior-output-reader.sh"
# #2364: earlier work is found by what it contains, never by which stage made it.
# shellcheck source=../../../scripts/lib/earlier-output.sh
source "$_RL_ROOT/scripts/lib/earlier-output.sh"
# The acceptance readers: the SPECs a lens judges the change against (design's records).
# shellcheck source=../../../scripts/lib/acceptance-block.sh
source "$_RL_ROOT/scripts/lib/acceptance-block.sh"
# registry.sh is idempotent (guard flag).
# shellcheck source=../../../core/plugin-registry/registry.sh
source "$_RL_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=lib/charters.sh
source "$_RL_DIR/lib/charters.sh"
# shellcheck source=lib/check.sh
source "$_RL_DIR/lib/check.sh"
# #2679 R2 R3: its findings as records, under its own prefix.
# shellcheck source=lib/records.sh
source "$_RL_DIR/lib/records.sh"
# shellcheck source=../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "$_RL_ROOT/scripts/lib/record-render.sh"
# shellcheck source=lib/result.sh
source "$_RL_DIR/lib/result.sh"
# shellcheck source=lib/context.sh
source "$_RL_DIR/lib/context.sh"

# ─── review_lens_run ──────────────────────────────────────────────────────────
# Hook: review_lens_run(stage, state_file). Derives the lens id + artifact paths
# and delegates to the unit-testable inner function.
review_lens_run() {
    local state_file="${2:-}"
    if [[ -z "$state_file" ]]; then
        error "review_lens_run: state_file argument required"
        # Exit 0 or 1, with a result where one can be written (audit C1, ADR-054).
        [[ -n "${ZBUILD_ARTIFACT_DIR:-}" ]] && _review_lens_write_result "$ZBUILD_ARTIFACT_DIR/${1:-review-lens}.json" misconfigured \
            "the engine dispatched this stage with no state file, so it could not run"
        stage_summary_write "${ZBUILD_ARTIFACT_DIR:+$ZBUILD_ARTIFACT_DIR/${1:-review-lens}-summary.md}" "review-lens" "error" \
            "the engine dispatched this stage with no state file, so it could not run" \
            "No work was attempted. This is an engine contract violation, not a fault in the change."
        return 1
    fi
    local state_dir; state_dir="$(dirname "$state_file")"
    local artifact_dir="$state_dir/artifacts"
    mkdir -p "$artifact_dir"

    # Its files are its stage's (ADR-078 §4); config.lens picks only its charter.
    local stage="${1:-${ZBUILD_CURRENT_STAGE:-review-lens}}" lens; lens="$(_review_lens_id)"
    if [[ -z "$lens" ]]; then
        _review_lens_write_result "$artifact_dir/$stage.json" misconfigured "the stage $1 names no lens (config.lens in its stage file), so it reviewed nothing"
        return 0
    fi

    # #896/#952: every lens judges the whole branch's change, from the commit
    # it started from (the round's diff.patch when no base resolves) — the same
    # change for every lens, as for any stage.
    _review_lens_run_inner \
        "$lens" \
        "$(earlier_scope_manifest "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null || true)" \
        "$(earlier_change_patch "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null || true)" \
        "$artifact_dir/$stage.json" \
        "$artifact_dir"
}

# Inner implementation — unit-testable with explicit paths.
# Args: $1=lens  $2=scope_manifest  $3=the round's patch, read only when no
#       starting commit is known  $4=out lens-<name>.json
#       $5=(optional) artifact dir for the intermediate redacted prompt
_review_lens_run_inner() {
    local IFS=$' \t\n'   # item lists split on blanks, whatever the caller's IFS
    # $2 (the scope manifest) is the redaction allow-list, not the plan.
    # Redaction of the assembled prompt is the router's, by construction (ADR-043).
    local lens="$1" evidence="$3" out="$4"
    local artifact_dir="${5:-$(dirname "$out")}"
    if [[ -z "$lens" || -z "$out" ]]; then
        error "_review_lens_run_inner: requires <lens> <scope_manifest> <evidence> <out>"
        return 1
    fi
    mkdir -p "$artifact_dir"
    local summary="${out%.json}-summary.md" rec="${out%.json}-records.json" px="" by="" sf=""
    _rl_prefix_v px "$lens"; _rl_by_v by "$lens"; _rl_stage_file_v sf "$lens"
    # Its stage file is what the router, its personas and its calls read too.
    [[ -n "$sf" ]] && local -x ZBUILD_STAGE_FILE="$sf"
    if [[ -z "$px" ]]; then
        _review_lens_write_result "$out" misconfigured "the ${lens} lens has no id prefix of its own in its stage file, so it reviewed nothing"
        stage_summary_write "$summary" "${by:-the $lens lens}" "skip" "the ${lens} lens has no id prefix of its own, so it reviewed nothing" \
            "No findings were produced. Absence here is not evidence of a clean change."
        return 0
    fi

    # #2507 (ADR-072 §7): the lens is pointed at the change — the commit the
    # branch started from and the files it changed — and reads it with git.
    local _rl_change="" _rl_cfp="" _rl_patch=""
    zbuild_change_files_v _rl_change _rl_cfp "$evidence" "${ZBUILD_REPO_ROOT:-$PWD}"
    local _rl_base="$_ZB_CHANGE_BASE"
    [[ -n "$evidence" && -s "$evidence" ]] && { IFS= read -r -d '' _rl_patch < "$evidence" || true; }

    # #2548 (ADR-038): a lens with no job of its own reviews nothing.
    local _rl_job=""
    if ! _rl_lens_job_v _rl_job "$lens"; then
        _review_lens_write_result "$out" misconfigured "the ${lens} lens has no job text, so it reviewed nothing"
        stage_summary_write "$summary" "$by" "skip" \
            "the ${lens} lens has no job text (plugins/agent/review-lens/lenses/${lens}.md), so it reviewed nothing" \
            "No findings were produced. Absence here is not evidence of a clean change."
        return 0
    fi
    # What it is shown of records, may answer and owes: the one router's
    # (zb_stage_msg_v): its own findings and those meant for it, each owed an
    # answer (ADR-068 §6).
    local msg="" shown=""
    local -a files=()
    if ! zb_stage_msg_v msg files "$by" "$sf" "$rec"; then
        # A records file that cannot be read stops the lens, named, before any
        # call: never read as "nothing to answer".
        _review_lens_write_result "$out" broken "the ${lens} lens could not read the records it is shown: ${_ZB_ABOUT_WHY:-a records file cannot be read}"
        stage_summary_write "$summary" "$by" "skip" "the lens could not read the records it is shown" \
            "No findings were produced. Absence here is not evidence of a clean change."
        return 0
    fi
    _RL_FILES=("${files[@]}")
    [[ "$msg" != *'"carries":[]'* ]] && shown="$(zb_rec_render_prompt "$msg" "${files[@]}" 2>/dev/null)"
    local prompt _rl_ctx=""; _RL_ISSUE=""; _rl_context_v _rl_ctx
    # The kinds its stage file sees, each record owed its status (#2737).
    prompt="$(_rl_build_lens_prompt "$lens" "$_rl_change" "$_rl_ctx" "$px" "$shown")"
    local _composed
    # #2458: it judges, so it composes fresh — no notes, and no rule to confirm earlier work.
    if ! _composed="$(stage_prompt_compose_parts --fresh "$prompt")"; then
        _review_lens_write_result "$out" misconfigured "the prompt could not be composed, so this lens reviewed nothing"
        stage_summary_write "$summary" "$by" "skip" "the prompt could not be composed, so this lens reviewed nothing" \
            "No findings were produced. Absence here is not evidence of a clean change."
        return 0
    fi

    # ─── Its call, in the record form, through the one take (ADR-077 §8) ────
    local tier
    if ! tier="$(resolve_tier review-lens "$_RL_DIR")"; then
        # A result on every path (ADR-054, audit C1 of D-2; D-3).
        stage_summary_write "$summary" "$by" "skip" "the ${lens} lens has no usable model tier, so it reviewed nothing" >/dev/null 2>&1 || true
        _review_lens_write_result "$out" misconfigured "the ${lens} lens has no usable model tier, so it reviewed nothing"
        return 1
    fi
    _rl_out_ref="$out"; _rl_interrupted=0
    stage_signal_begin _review_lens_interrupt_handler
    # It fills in what each entry is about from the quote (audit D5/F22).
    local rc=0 st="{\"by\":\"$by\",\"prefix\":\"$px\",\"creates\":[\"finding\"]}"
    _RL_REC="$rec" _RL_BASE="$_rl_base" _RL_REPO="${ZBUILD_REPO_ROOT:-$PWD}" _RL_PATCH="$_rl_patch"
    # ADR-018 Pattern 1: the call is tagged as the lens's; an outer caller's tag is kept.
    local _prev_artifact_env="${ZBUILD_ROUTER_ARTIFACT_ID-__UNSET__}"
    export ZBUILD_ROUTER_ARTIFACT_ID="review-lens"
    _RL_MSG="$msg"   # its hold writes a note as its status, by the message (2026-12-14)
    zb_rec_call_take "$rec" "$msg" "$st" _rl_hold "$_composed" "$tier" > /dev/null 2>&1 || rc=$?
    if [[ "$_prev_artifact_env" == "__UNSET__" ]]; then
        unset ZBUILD_ROUTER_ARTIFACT_ID
    else
        export ZBUILD_ROUTER_ARTIFACT_ID="$_prev_artifact_env"
    fi
    if [[ "${_rl_interrupted:-0}" == 1 || ( "$rc" == 4 && "$_ZB_REC_TAKE_ASK_RC" == 130 ) ]]; then
        stage_signal_end
        [[ "${_rl_interrupted:-0}" == 1 ]] || _review_lens_write_result "$out" interrupted "the lens was interrupted by a signal"
        return 1   # interrupted, in its result (audit C1: exit 0 or 1)
    fi
    stage_signal_end
    case "$rc" in
        0) ;;
        4)  if [[ "$_ZB_REC_TAKE_ASK_RC" == 10 ]]; then
                _review_lens_write_result "$out" out_of_turns "budget_exhausted" "$(_review_lens_saved_notes "$artifact_dir")"
                return 1
            fi
            emit_event "review_lens.failed" "lens=$lens" "router_rc=$_ZB_REC_TAKE_ASK_RC"
            local _rl_v="" _rl_r="" _rl_disp _rl_notes _rl_head _rl_body
            _router_rc_classify "$_ZB_REC_TAKE_ASK_RC" _rl_v _rl_r 2>/dev/null || true
            _rl_disp="$(router_reason_disposition "${_rl_r:-router_rc_nonzero}")"
            _rl_notes="$(_review_lens_saved_notes "$artifact_dir")"
            _review_lens_write_result "$out" "$_rl_disp" "the model call failed, so this lens reviewed nothing" "$_rl_notes"
            _rl_head="the model call failed, so this lens reviewed nothing"
            _rl_body="No findings were produced. Absence here is not evidence of a clean change."
            # A lens cut off by its time limit says so, and hands on what it noted (#2270).
            if [[ "$_rl_disp" == timed_out ]]; then
                _rl_head="the ${lens} lens ran out of time before it finished"
                if [[ -n "$_rl_notes" ]]; then _rl_body="What it noted before it was stopped (partial):"$'\n\n'"$_rl_notes"$'\n\n'"$_rl_body"
                else _rl_body="Nothing it found is known: it saved no notes. $_rl_body"; fi
            fi
            stage_summary_write "$summary" "$by" "skip" "$_rl_head" "$_rl_body"
            return 0 ;;
        2)  emit_event "review_lens.unparseable" "lens=$lens"
            _review_lens_write_result "$out" unusable "the reply could not be used, even when asked again: ${_ZB_REC_TAKE_WHY#unusable: }"
            stage_summary_write "$summary" "$by" "skip" \
                "the reply could not be used, even when asked again (${_ZB_REC_TAKE_WHY#unusable: }), so this lens reviewed nothing" \
                "No findings were produced. Absence here is not evidence of a clean change."
            return 0 ;;
        *)  _review_lens_write_result "$out" broken "the ${lens} lens could not write its records: ${_ZB_REC_TAKE_WHY:-the records write failed}"
            stage_summary_write "$summary" "$by" "skip" "the lens could not write its records" \
                "No findings were kept. Absence here is not evidence of a clean change."
            return 0 ;;
    esac

    # ─── Its check: the validator of its findings (#2552, ADR-038) ──────────
    _rl_check_v "$lens" "$rec" "$_rl_change" "$px" "$tier"
    if [[ "$_RL_CHECK_RC" -eq 130 ]]; then
        [[ "${_rl_interrupted:-0}" == "1" ]] || _review_lens_write_result "$out" interrupted "the lens was interrupted by a signal"
        return 1   # interrupted, in its result (audit C1: exit 0 or 1)
    fi
    if [[ "$_RL_CHECK_RC" -eq 10 ]]; then
        _review_lens_write_result "$out" out_of_turns "the check of the lens's findings ran out of turns"
        return 1
    fi

    # #2366, #2368: when a lens fails is the template's to say — its group's
    # fail_on lists the severities of a problem the change introduced that fail it.
    local _rl_stage="${ZBUILD_CURRENT_STAGE:-}"; _rl_stage="${_rl_stage//[^A-Za-z0-9_]/_}"
    local _rl_fail_var="_TPL_STAGE_FAIL_ON_${_rl_stage}" _rl_outcome _rl_reason _rl_oc="pass"$'\x1f' _rl_all
    # Its open suspicions go in its result too, for the reports a person reads
    # (data.suspected, #2584); what its take left out, in data.notes.
    local _rl_data _rl_uq _rl_src=/dev/null; [[ -s "$rec" ]] && _rl_src="$rec"
    zb_unclear_records_data_v _rl_uq "$rec"
    # One pass gives the outcome (its first line), the findings whose type
    # changes (its second: rl_notes) and the result's data.
    _rl_all="$(jq "${ZB_REC_RULES_ARGS[@]}" -nrc --slurpfile d "$_rl_src" --argjson uq "$_rl_uq" --arg n "$lens" --arg notes "${_ZB_REC_TAKE_NOTES:-}${_RL_CHECK_NOTE:+$_RL_CHECK_NOTE$'\n'}" \
        --arg on " ${!_rl_fail_var:-} " --arg now "${ZBUILD_RUN_ID:-}.${ZBUILD_STAGE_TRY:-0}" "$ZB_REC_JQ$_RL_OUTCOME_JQ$_RL_HELD_JQ$_RL_NOTES_JQ"'
        (($d[0] // {}) | rl_outcome($on; $now)),
        (($d[0] // {}) | rl_notes($on)),
        ([($d[0] // {}).records[]? | select(rec_isfinding and .fields.type != "question" and rec_live)] as $o
        | {name: $n, open_findings: ($o | length)} + $uq
        + ([$o[] | select(.fields.type == "suspicion") | (.fields.quote // "") as $q
            | {file: ($q | split(" | ")[0]), quote: ($q | split(" | ")[1:] | join(" | ")), suspicion: (.text | split(" — ACCEPTED IF:")[0]), confirm_by: (.fields.confirm_by // "")}]
           | if length > 0 then {suspected: .} else {} end)
        + ($notes | split("\n") | map(select(length > 0)) | if length > 0 then {notes: .} else {} end))' 2>/dev/null)"
    local _rl_nt=""
    if [[ -n "$_rl_all" ]]; then _rl_oc="${_rl_all%%$'\n'*}"; _rl_data="${_rl_all#*$'\n'}"; _rl_nt="${_rl_data%%$'\n'*}"; _rl_data="${_rl_data#*$'\n'}"
    elif [[ -s "$rec" ]]; then _rl_oc="broken"; fi
    # A finding the lens does not hold against the change is a note, and one it
    # holds a finding (audit C1): a note waits on no one and goes to a person.
    [[ -z "$_rl_nt" ]] || zb_rec_apply "$rec" "$by" "$_rl_nt" > /dev/null 2>&1 \
        || emit_event "review_lens.failed" "lens=$lens" "reason=note_write_failed"
    _rl_outcome_words _rl_outcome _rl_reason "$_rl_oc" "$lens" "${!_rl_fail_var:-}"
    [[ -n "$_rl_data" ]] || _rl_data="$(jq -nc --arg n "$lens" '{name: $n, open_findings: 0}')"
    stage_result_write "$out" "$_rl_outcome" "$_rl_reason" "$_rl_data" >/dev/null 2>&1 \
        || emit_event "review_lens.failed" "lens=$lens" "reason=result_write_failed"
    local body="" n=0; [[ "$_rl_data" =~ \"open_findings\":([0-9]+) ]] && n="${BASH_REMATCH[1]}"
    # A finding the check knocked down is named, with why: a person sees what
    # no stage is sent (#2552 K10).
    [[ -s "$rec" ]] && body="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and .state == rec_knockedto)
        | "- knocked down: \(.text | split(" — ACCEPTED IF:")[0]) — \(.history[-1].text // "")"]
        + [.records[]? | select(rec_isfinding and rec_live)
        | if .fields.type == "suspicion" then (.fields.quote // "") as $q
            | "- suspected, not confirmed: \(.text | split(" — ACCEPTED IF:")[0]) (\($q | split(" | ")[0]): \"\($q | split(" | ")[1:] | join(" | "))\") — what would confirm it: \(.fields.confirm_by // "")"
          else "- \(.id) \(.fields.type)\(if .fields.severity then ", " + .fields.severity else "" end): \(.text)" end] | join("\n")' "$rec" 2>/dev/null)"
    stage_summary_write "$summary" "$by" "$_rl_outcome" "$_rl_reason" "${body:-- no open finding}${_RL_CHECK_NOTE:+$'\n'- $_RL_CHECK_NOTE}"
    emit_event "plugin.result" "plugin=review-lens" "lens=$lens" "findings_count=${n:-0}"
    return 0
}

# ─── review_lens_cleanup ───────────────────────────────────────────────────────
