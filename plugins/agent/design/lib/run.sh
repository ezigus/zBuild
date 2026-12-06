#!/usr/bin/env bash
# plugins/agent/design/lib/run.sh — one design try: the call, its checks, and the
# result (moved from plugin.sh, #2565: plugin.sh under 500 lines).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_RUN_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_RUN_LOADED=1
# shellcheck source=prompt-text.sh
source "${BASH_SOURCE[0]%/*}/prompt-text.sh"

# _design_draft_unfinished <draft> <artifact_dir> — rc 0 when the working copy is a try not finished
# (#2569 review): no acceptance block, or design's last result (written below) says its call was cut
# off (_DESIGN_CUT_MARK) or is a pass — no check judged this copy: the stage stopped in its call.
_DESIGN_CUT_MARK=" — its call was cut off before it ended"
_design_draft_unfinished() {
    extract_acceptance_block "$1" >/dev/null 2>&1 || return 0
    local _r=""; [[ -s "$2/design-verdict.json" ]] || return 1
    _r="$(jq -r '"\(.outcome // "")\t\(.reason // "")"' "$2/design-verdict.json" 2>/dev/null || true)"
    [[ "${_r%%$'\t'*}" == pass || "$_r" == *"$_DESIGN_CUT_MARK"* ]]
}

# _design_stage_run_inner <scope_manifest> <output_design_md> [artifact_dir] — unit-testable with explicit paths.
_design_stage_run_inner() {
    local scope_manifest="$1"
    local output_design_md="$2"
    local artifact_dir="${3:-$(dirname "$output_design_md")}"

    if [[ -z "$scope_manifest" || -z "$output_design_md" ]]; then
        error "_design_stage_run_inner: requires <scope_manifest> <output_design_md> [artifact_dir]"
        return 1
    fi

    mkdir -p "$artifact_dir"

    # The result of design's last run stays on disk: it is what tells this
    # run's prompt (under Previous work) why the last try was rejected. Every
    # exit path after the model call replaces it.

    # ADR-068 §8: the model writes a working copy; design.md is replaced only by
    # a design that passes design's checks, so it is always the last good one.
    # A working copy still on disk is a try that did not pass. Otherwise the
    # working copy starts as the last good design, so a design is on disk from
    # the first turn.
    local output_draft="$artifact_dir/design-draft.md" _draft_rejected=0 _draft_unfinished=0
    if [[ -s "$output_draft" ]]; then
        _draft_rejected=1; _design_draft_unfinished "$output_draft" "$artifact_dir" && _draft_unfinished=1
    elif [[ -s "$output_design_md" ]]; then
        cp "$output_design_md" "$output_draft" 2>/dev/null || true
    fi

    # Design REFINES its prior design rather than re-creating it, spliced exactly ONCE (#1825, #1979);
    # Previous work carries the check's findings. Its own latest design.md, whichever try or run wrote it
    # (ADR-068 §8): a rerun continues it; what moved since is under Previous work.
    local _prior_design_body=""
    local _si_design_path=""
    if [[ -n "${ZBUILD_STAGE_INPUTS:-}" && -s "${ZBUILD_STAGE_INPUTS:-}" ]]; then
        _si_design_path="$(jq -r '.inputs.design // empty' "$ZBUILD_STAGE_INPUTS" 2>/dev/null || true)"
    fi
    if [[ -z "$_si_design_path" || ! -s "$_si_design_path" ]]; then
        _si_design_path="$(_design_prior_design_path "$output_design_md" 2>/dev/null || true)"
    fi
    [[ -n "$_si_design_path" ]] && _prior_design_body="$(cat "$_si_design_path" 2>/dev/null || true)"
    # #2569 (ADR-068 §8): after a rejected try the design to refine is the
    # working copy, the newest try; the last design that passed is reference
    # only. #1764 run 44530053809 re-added, word for word, a step the working
    # copy had removed: the passed design was the one shown in full.
    # A try not finished (#2569 review) is no design to refine: the last that passed is, the working copy
    # starts as it again, and the try is shown after it. With none that passed, the try is finished.
    local _passed_body="" _unfinished_body=""
    if (( _draft_unfinished )) && [[ -n "$_prior_design_body" ]]; then
        _unfinished_body="$(<"$output_draft")"
        cp "$_si_design_path" "$output_draft" 2>/dev/null || true
        _draft_rejected=0
    elif (( _draft_rejected )); then
        _passed_body="$_prior_design_body"
        _prior_design_body="$(<"$output_draft")"
    fi

    # #2299 (ADR-050 §6): design always runs. A restored prior design reaches
    # the prompt below as a reference to check — never this run's design as is.
    # #2035 run 37289704344 kept an untested design in 1 second.

    local prompt_input_file="$artifact_dir/design-prompt.txt"
    # #2550 (ADR-069 §1): new SPEC numbers from the last design that passed,
    # counted by the function design's id check uses — the prompt states no
    # rule of its own.
    local _id_line="" _id_pa="" _id_pr=""
    [[ -s "$output_design_md" ]] && _dck_block_ids_v _id_pa _id_pr "$(extract_acceptance_block "$output_design_md" 2>/dev/null)"
    local _id_used=""; zb_test_tag_ids_v _id_used "${repo_root:-${ZBUILD_REPO_ROOT:-$PWD}}" "$_DCK_ID_PREFIX"
    zb_ids_highest_line_v _id_line "$_id_pa" "$_id_pr" "$_DCK_ID_PREFIX" SPEC "$_id_used"

    # The persona (ADR-051) reaches the model through the provider, not this
    # text: the stage writes only its own job.
    local _framing="Your job: write the design — the change's decisions and its acceptance contract — in the working copy at the path below. When it passes design's checks it becomes design.md. Save it as you go: a design on disk when your time runs out still counts."
    local _start _unf="Your last try was not finished (it was cut off, or it has no acceptance block)."
    if (( _draft_unfinished && _draft_rejected )); then
        _start="$_unf It is YOUR LATEST DESIGN (below): finish it, and fix what Previous work names. No design has passed yet."
    elif (( _draft_rejected )); then
        _start="The working copy holds your last try, which was rejected: Previous work says why. It is YOUR LATEST DESIGN (below): refine it and fix what Previous work names."
        if [[ -n "$_passed_body" ]]; then _start+=" The last design that passed is shown after it for reference only."; else _start+=" No design has passed yet."; fi
    elif [[ -n "$_unfinished_body" ]]; then
        _start="$_unf The working copy holds the last design that passed, YOUR LATEST DESIGN (below): refine it, and fix what Previous work names. Your unfinished try is shown after it, for reference."
    elif [[ -s "$output_draft" ]]; then
        _start="The working copy already holds YOUR LATEST DESIGN (below). Change only what needs to change."
    else
        _start="There is no design yet. Write a first version in your first few turns, then improve it."
    fi
    local _judged; _design_judged_rules_v _judged  # #2668 (ADR-073 §5): the check's rules, in its words
    local _triage="Previous work may hold findings from later stages. A finding is yours only if changing the design would fix it: its acceptance contract. Answer each of those in the design. Leave the others — a bug in the code, a test that does not run, a lint failure — and do not investigate them. In a Findings section of the design, list every finding: what you changed for it, or why you left it. You do not debug code or work out why a test fails."

    # The prompt's text, moved to prompt-text.sh (ADR-076); it reads this function's locals.
    _design_prompt_text > "$prompt_input_file"
    # #2306 (ADR-070 §3): the issue's requirements, numbered by the engine; every
    # one is covered by a SPEC, and design's own checks see to that by script.
    # #2364: found by what it contains.
    # #2678: intake's records and its result (the terms, the issue's ids), found in one look.
    local _req_f="" _ir_f="" _reqs; earlier_requirements_pair_v _req_f _ir_f "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null
    _reqs="$(acceptance_requirements_list "$_req_f")"
    # #2550 (ADR-070 §1): what the change must not do — no SPEC, no step.
    local _lims; _lims="$(acceptance_limits_list "$_req_f")"
    # #2555 (ADR-070): the issue's own terms, word for word.
    local _terms; acceptance_terms_v _terms "$_ir_f"
    # #2482 (ADR-069 §2): the code a [done] claim is checked on, as the judges
    # are shown it (ADR-072 §2). On #1805 run 42293991602 design had only the
    # working copy and took code this branch added for the code from before.
    # Read once a run of this stage: the coverage check reads the same copy
    # (_DESIGN_BASE_DIR, set when this has run).
    local _base_dir=""
    judge_base_dir_v _base_dir "${ZBUILD_REPO_ROOT:-$PWD}" 2>/dev/null || _base_dir=""
    local _DESIGN_BASE_DIR="$_base_dir"
    [[ -n "$_base_dir" ]] && printf '\n### The code from before this change\nThe commit this branch started from is a copy at %s. A [done] SPEC is checked\nthere: to see whether the code from before your change already does something,\nopen the file there, not in the working copy — the working copy holds every\nchange this branch made, in this round and in earlier ones.\n' "$_base_dir" >> "$prompt_input_file"
    [[ -n "$_reqs" ]] && printf '\n### Requirements from the issue (each with its id)\n%s\n\nEvery requirement above must be covered by at least one SPEC. End each SPEC line with ` covers: ` and the ids of the requirements it covers, before any ` evidence: ` — for example `'"${_DCK_ID_PREFIX}"'LOOP-1[code]: <behaviour> covers: <requirement ids>`. A requirement the code already meets is covered by a [done] SPEC with evidence.\n' "$_reqs" >> "$prompt_input_file"
    [[ -n "$_terms" ]] && printf '\n### Terms from the issue — each means this, and only this\n%s\n\nUse each term as the issue defines it here, in every SPEC and step.\n' "$_terms" >> "$prompt_input_file"
    [[ -n "$_lims" ]] && printf '\n### Limits from the issue — what this change must not do\n%s\n\nWrite no SPEC for a limit, and no step that does what one forbids: a limit is met by not building it, and it is checked against the change once it is made.\n' "$_lims" >> "$prompt_input_file"

    if [[ -n "$_prior_design_body" ]]; then
        printf '\n### YOUR LATEST DESIGN (refine it; Previous work says what moved since you wrote it)\n' >> "$prompt_input_file"
        printf 'Every claim it makes about the repository — an ADR it relies on, a file it lists, a hook, field or convention it declares — is re-checked against the tree as it is NOW, and every SPEC it keeps against the issue'"'"'s requirements as they are NOW, not only the new ones: anything that no longer holds is dropped or re-derived — a SPEC a requirement now contradicts is rewritten or removed — and the design says what changed and why. Keep what still holds; do not start over.\n' >> "$prompt_input_file"
        printf '\n%s\n' "$_prior_design_body" >> "$prompt_input_file"
        # #2470 (ADR-073 §1): the SPECs it keeps that still need their parts,
        # named before design writes, not learned from a failed check.
        local _one_line=""
        _design_one_line_specs_v _one_line "$_prior_design_body"
        [[ -n "$_one_line" ]] && printf '\nThese [code] and [done] SPECs of YOUR LATEST DESIGN are still written on one line. Each one you keep is rewritten with its parts on the lines under it — Given, When, Then, And, Cleanup:\n%s' "$_one_line" >> "$prompt_input_file"
        # Review on #2571 (ADR-069 §12): an old-form UNCLEAR line is named now, not learned from a failed try.
        local -a _old_u=(); local _ou _oul=""; zb_unclear_lines_text_v _old_u "$_prior_design_body"
        for _ou in ${_old_u[@]+"${_old_u[@]}"}; do [[ "$_ou" == UNCLEAR:* ]] && _oul+="- $_ou"$'\n'; done
        [[ -n "$_oul" ]] && printf '\nThese UNCLEAR lines of YOUR LATEST DESIGN are in the old form. Rewrite each in the one form above, under the same id, quoting the issue'"'"'s words:\n%s' "$_oul" >> "$prompt_input_file"
        printf '\nRefine YOUR LATEST DESIGN.\n' \
            >> "$prompt_input_file"
        [[ -n "$_passed_body" ]] && printf '\n### The last design that passed — for reference; do not copy back what your newest try removed\n\n%s\n' \
            "$_passed_body" >> "$prompt_input_file"
        [[ -n "$_unfinished_body" ]] && printf '\n### Your last try, not finished — for reference; it was cut off or has no acceptance block\n\n%s\n' "$_unfinished_body" >> "$prompt_input_file"
    fi

    # A [code] requirement whose test already passes: what design can do (ADR-036). #2304: no relabel
    # offer, [done] needs evidence. #2372: said whenever design refines; the condition is in the words.
    if [[ -n "$_prior_design_body" ]]; then
        # #2269: plain words; no other stage named (ADR-061), no ADR number.
        printf '\nIf Previous work says a [code] requirement'"'"'s test already passes on the code from before this change, rewrite that requirement so its test fails on the old code and passes after — or, if the code already does it, mark it [done] and name the evidence (a file and one of its lines, or an existing test file) after " evidence: ". The evidence is checked. The tests cannot be changed later in this run, so this is where it is fixed. Check the other acceptance entries against the feedback too, and fix any it shows is wrong.\n' \
            >> "$prompt_input_file"
    fi

    # #2464 (ADR-072 §5, ADR-068 §6): a finding of design's own check that
    # design says is wrong is answered, not designed around; the check judges
    # it again with the answer.
    printf '\nIf a finding of your design'"'"'s own check (under Previous work, by its id) is wrong, do not change the design for it: answer it on its own line in your reply, ANSWER <its id>: wrong — <why>. The check judges it again, with your answer.\n' \
        >> "$prompt_input_file"

    # #2308: the limits close the stage's own text.
    local _dp_limits
    _dp_limits="$(cat <<DESIGN_LIMITS

## What you must not do
- Do not write any file other than the working copy above and your notes file.
  Do not change the code: the design says what changes, it does not make the
  change.
- Do not write the design anywhere else (./design.md, design.md): it is read
  from the absolute path above only.
DESIGN_LIMITS
)"

    local repo_root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
    local tier; tier="$(resolve_tier design "$_DESIGN_DIR")" || return 1

    # ADR-067 §8: design's three parts and the engine's blocks — the
    # repository's guidance for design, its budget and notes file — in the one
    # prompt order.
    local _dp_composed
    if ! _dp_composed="$(stage_prompt_compose_parts "$(cat "$prompt_input_file")
${_dp_limits}")"; then
        error "_design_stage_run_inner: the prompt could not be composed — the engine's blocks are missing"
        _design_write_outcome "$artifact_dir" "broken" "prompt_not_composed"
        return 1
    fi
    printf '%s\n' "$_dp_composed" > "$prompt_input_file"

    # ADR-068 §8: ONE model call per run; the engine re-runs the stage (retry:) with this one's result.
    # A valid design counts when the call ended normally, or when this call wrote it before it was cut off.
    local router_rc=0 _draft_before _draft_after _dp_reply=""
    _draft_before="$(cksum 2>/dev/null < "$output_draft" || printf 'absent')"
    # #2464: the reply is kept for its ANSWER lines, through a file — the call
    # stays in this shell, as before (no $( ), ADR-065 §5).
    local _dp_reply_f="${ZBUILD_STAGE_SCRATCH:-$artifact_dir}/design-reply.txt"
    route_to_model "$tier" "$_dp_composed" > "$_dp_reply_f" || router_rc=$?
    [[ -f "$_dp_reply_f" ]] && { IFS= read -r -d '' _dp_reply < "$_dp_reply_f" || true; }
    # ADR-068 §6: a finding it was shown and did not answer stays open.
    _DESIGN_ANSWERS=()
    zb_answers_finish _DESIGN_ANSWERS "$_dp_composed" "$_dp_reply" "$artifact_dir/design-verdict.json"
    if [[ $router_rc -eq 130 ]]; then
        warn "_design_stage_run_inner: the model call was interrupted (SIGINT) — propagating abort"
        return 130
    fi

    # ADR-018 Pattern 2 (#817): a model that wrote design.md to the repo root
    # despite the path in the prompt, and nothing to the working copy.
    # Untracked → moved into the working copy; tracked → operator-owned, refused.
    local _stray="$repo_root/design.md"
    _draft_after="$(cksum 2>/dev/null < "$output_draft" || printf 'absent')"
    if [[ -f "$_stray" && "$_draft_after" == "$_draft_before" ]]; then
        if git -C "$repo_root" ls-files --error-unmatch "design.md" >/dev/null 2>&1; then
            error "_design_stage_run_inner: tracked design.md at repo root; refusing to relocate (operator-owned)"
            _design_write_outcome "$artifact_dir" "unusable" "stray_conflict"
            stage_summary_write "$artifact_dir/design-summary.md" "design" "error" \
                "design.md was written to the repo root, where a tracked file already lives" \
                "The model ignored the destination path in the prompt. The root design.md is git-tracked and operator-owned, so it is left untouched."
            emit_event "design.stray.conflict" "plugin=design" "path=$_stray" "reason=tracked"
            return 1
        fi
        if ! mv "$_stray" "$output_draft" 2>/dev/null; then
            # Checking the unchanged working copy would pass the last good design
            # off as this call's (review on PR #2399).
            error "_design_stage_run_inner: could not move the stray design.md from the repo root into $output_draft"
            _design_write_outcome "$artifact_dir" "unusable" "stray_not_moved"
            stage_summary_write "$artifact_dir/design-summary.md" "design" "error" \
                "design.md was written to the repo root and could not be moved into place" \
                "The model ignored the destination path in the prompt. The root design.md is left where it is; design.md is unchanged."
            emit_event "plugin.result" "outcome=unusable" "plugin=design" "reason=stray_not_moved"
            return 1
        fi
        warn "_design_stage_run_inner: recovered design.md from repo root → $output_draft"
        emit_event "design.stray.recovered" "plugin=design" "from=$_stray" "to=$output_draft"
    fi

    _draft_after="$(cksum 2>/dev/null < "$output_draft" || printf 'absent')"
    if [[ ! -s "$output_draft" ]] || { [[ $router_rc -ne 0 ]] && [[ "$_draft_after" == "$_draft_before" ]]; }; then
        # A working copy that is still only the copy of design.md made above is
        # no try of this run's: it goes, so the next run does not take it for a
        # rejected one.
        if [[ -s "$output_design_md" ]] && cmp -s "$output_draft" "$output_design_md"; then
            rm -f "$output_draft"
        fi
        _design_no_design "$artifact_dir" "$router_rc" "$output_design_md"
        return 1
    fi

    # #825: the run log shows the design this call wrote, not the model's
    # stdout summary ("Design document written to...").
    _design_show "$output_draft"

    # #2369: design checks the working copy — by script, then, when the issue
    # has numbered requirements, by a second model call that asks whether the
    # SPECs cover them. #2550 (ADR-069): every try gets both, so it returns every
    # problem at once — even when a script check failed. A coverage call that
    # cannot run does not hide the script findings (review on PR #2399): they
    # are returned, saying coverage was not checked.
    local -a _fnd=()
    local _v _u _cut=""
    # #2569 review: a working copy its call did not finish says so in the result (_design_draft_unfinished).
    (( router_rc == 0 )) || _cut="$_DESIGN_CUT_MARK"
    # #2462: held to the ids of the last design that passed (and, through the
    # requirement list, to the ids the issue's words write).
    _design_checks "$output_draft" "$repo_root" "$_req_f" "$output_design_md" "" "$_ir_f"
    for _v in "${_DESIGN_VIOLATIONS[@]}"; do _fnd+=("$(_dck_plain "$_v")"); done
    if [[ -n "$_reqs" || -n "$_lims" ]] && extract_acceptance_block "$output_draft" >/dev/null 2>&1; then
        local _dp_ans="" _a
        for _a in ${_DESIGN_ANSWERS[@]+"${_DESIGN_ANSWERS[@]}"}; do
            [[ "$_a" == "design finding "* || "$_a" == "$_DESIGN_FCODE-"* ]] && _dp_ans+="$_a"$'\n'
        done
        _design_coverage "$output_draft" "$_reqs" "$tier" "$_dp_ans" "$_lims" "$_terms" "$_ir_f"
        for _u in ${_DESIGN_COV_NOTES[@]+"${_DESIGN_COV_NOTES[@]}"}; do warn "design: $_u"; done
        if [[ -n "$_DESIGN_COV_OUTCOME" && ${#_fnd[@]} -gt 0 ]]; then
            _fnd+=("the check that the design covers the issue could not be run ($_DESIGN_COV_OUTCOME), so coverage was not checked this try")
        elif [[ -n "$_DESIGN_COV_OUTCOME" ]]; then
            error "_design_stage_run_inner: the coverage check could not be run ($_DESIGN_COV_OUTCOME)"
            _design_write_outcome "$artifact_dir" "$_DESIGN_COV_OUTCOME" "coverage_check_failed${_cut}"
            stage_summary_write "$artifact_dir/design-summary.md" "design" "error" \
                "the check that the design covers the issue could not be run ($_DESIGN_COV_OUTCOME)" \
                "The new design is kept as the working copy, unchecked; design.md is unchanged."
            emit_event "plugin.result" "outcome=$_DESIGN_COV_OUTCOME" "plugin=design" "reason=coverage_check_failed"
            return 1
        elif [[ ${#_DESIGN_REQ_NONE[@]} -gt 0 ]]; then
            # #2565 (ADR-073 §5): a requirement no test could observe is the
            # issue's to fix, not design's: the run stops for the issue's owner.
            local _none; printf -v _none '%s; ' "${_DESIGN_REQ_NONE[@]}"; _none="${_none%; }"
            _design_write_outcome "$artifact_dir" misconfigured "no test could observe the issue's requirement — fix the issue: $_none"
            stage_summary_write "$artifact_dir/design-summary.md" "design" "error" \
                "no test could observe a requirement of the issue: $_none" \
                "The issue's owner must make the requirement something a test can observe. design.md is unchanged."
            emit_event "plugin.result" "outcome=misconfigured" "plugin=design" "reason=requirement_unobservable"
            return 1
        else
            while IFS= read -r _u; do [[ -n "$_u" ]] && _fnd+=("$_u"); done < <(_design_coverage_findings)
        fi
    fi

    # A design that fails its checks cannot be used: `unusable`, so the engine
    # runs design again, handing it this result. design.md stays the last good
    # design; this try stays as the working copy, for the next run to fix.
    if [[ ${#_fnd[@]} -gt 0 ]]; then
        emit_event "design.checks.failed" "plugin=design" "findings=${#_fnd[@]}"
        local _fj; _fj="$(printf '%s\n' "${_fnd[@]}" | stage_findings_json "$artifact_dir" "$_DESIGN_FCODE")"
        _design_write_outcome "$artifact_dir" "unusable" "the design fails ${#_fnd[@]} of its checks${_cut}" "${_fj:-[]}"
        # #2470 (ADR-055 §9): the findings are in the result, shown once; the
        # summary says where they are, never copies them.
        local _fsa=""; zb_answers_summary_v _fsa _DESIGN_ANSWERS
        stage_summary_write "$artifact_dir/design-summary.md" "design" "fail" \
            "the design fails ${#_fnd[@]} check(s)" \
            "The findings are in design's result. This try is kept as the working copy for the next run; design.md is unchanged."$'\n'"$_fsa"
        emit_event "plugin.result" "outcome=unusable" "plugin=design" "reason=checks_failed"
        return 1
    fi

    # The design passes: it becomes design.md, and the working copy is cleared.
    # v2 result contract (#1834): the result is on disk before design.md is.
    _design_write_outcome "$artifact_dir" "pass" "design_produced" "[]" "$output_draft"
    if ! atomic_write "$output_design_md" < "$output_draft"; then
        error "_design_stage_run_inner: could not write $output_design_md"
        _design_write_outcome "$artifact_dir" "broken" "design_unwritable"
        return 1
    fi
    rm -f "$output_draft"
    # #2445: the design's work steps, as the file every reader finds as the
    # work plan (a `steps` list, earlier_work_plan).
    _design_write_steps "$output_design_md" "$artifact_dir/design-steps.json"

    # ADR-055 §9: the SPECs a later stage is held to, and the boundary it may
    # touch; #2476: by name, each with what it covers.
    _design_pass_summary_write "$artifact_dir" "$output_design_md"
    emit_event "plugin.result" "stage=design" \
        "plugin=design" \
        "artifact=design.md"

    return 0
}
