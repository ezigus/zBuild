#!/usr/bin/env bash
# plugins/agent/design/lib/checks.sh — design's scripted checks of its own
# design.md (#2369, ADR-040, ADR-046; was the design-gate stage, #1218).
#
# No model, nothing executed: every check reads design.md and the files it
# names. _design_checks reports ALL violations in one pass; a design with any
# cannot be used, and the engine runs design again, handed them (ADR-068 §10).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_CHECKS_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_CHECKS_LOADED=1
# shellcheck source=../../../../scripts/lib/test-paths.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../../scripts/lib/test-paths.sh"
# shellcheck source=../../../../scripts/lib/item-ids.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/item-ids.sh"
# shellcheck source=../../../../scripts/lib/unclear.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"
# #2584: the rule on outside assumptions, named in design's prompt (lib/run.sh).
# shellcheck source=../../../../scripts/lib/outside-assumptions.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/outside-assumptions.sh"
# shellcheck source=../../../../scripts/lib/judge-quotes.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/judge-quotes.sh"
# shellcheck source=checks-trace.sh
source "${BASH_SOURCE[0]%/*}/checks-trace.sh"
# shellcheck source=../../../../scripts/lib/design-steps.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/design-steps.sh"
_DCK_LIB_DIR="${BASH_SOURCE[0]%/*}/../../../../scripts/lib"
# #2482 (ADR-001): design's id prefix, from its manifest — every SPEC id starts with it.
zb_id_prefix_v _DCK_ID_PREFIX "${BASH_SOURCE[0]%/*}/../manifest.yaml"

# The checks' helpers (_dck_*), moved to checks-lib.sh (ADR-076).
# shellcheck source=checks-lib.sh
source "${BASH_SOURCE[0]%/*}/checks-lib.sh"

# _design_checks <design_md> <repo_root> <requirement records> [last_design] [issue_text] [intake result]
# Fills _DESIGN_VIOLATIONS with one code per violation (C2, C3, C5, C7, C9,
# C10, C11, C12, C13); empty
# when design.md passes. The requirements file is absent on a goal run;
# [last_design] is the last design that passed, [issue_text] the issue's words
# (the stage passes none: the requirement list carries the ids they write).
_design_checks() {
    local design_md="$1" repo_root="$2" req_json="${3:-}" last="${4:-}" _txt="${5:-}" _iss="${5:-}" _irf="${6:-}"
    _DESIGN_VIOLATIONS=()
    local -a violations=()
    local _spec_covers="" _covered=" " _base="" _base_done="" _evw="" _req_rows="" _rr_k _rr_id _rr_t
    # #2550: which SPECs cover each id, so a SPEC that covers a limit is named.
    local -A _DCK_COVERS_OF=()
    # The requirements, read once: "A<US>id<US>text" for each ("L" for a limit,
    # #2550), "R<US>id" for
    # each removed one, "I<US>id" for each id the issue's words write — C7 reads
    # the first, C9 the issue's ids.
    if [[ -s "$req_json" ]]; then
        # Unit separator, not @tsv: @tsv would double every backslash in the
        # text (review #2320). Intake strips control characters, so it never occurs.
        # #2678: intake's records; the ids the issue writes are in its result.
        _req_rows="$(jq -r 'if has("records") then (.records[] | select(.kind == "requirement") | if .state == "removed" then "R\u001f" + .id + "\u001f"
                            else (if .fields.limit == true then "L" else "A" end) + "\u001f" + .id + "\u001f" + ((([.history[]? | .text // empty] | last) // .text) | gsub("[[:cntrl:]]"; " ")) end)
                            else (.data.issue_ids[]? | "I\u001f" + . + "\u001f") end' "$req_json" ${_irf:+"$_irf"} 2>/dev/null || true)"
        while IFS=$'\x1f' read -r _rr_k _rr_id _rr_t; do
            [[ -n "$_rr_id" ]] || continue
            # #2462: the ids the issue's own words write, as intake recorded them.
            [[ "$_rr_k" == I ]] && _txt+=" $_rr_id"
        done <<< "$_req_rows"
    fi

    # C1 (a scope block), C4 (a test file per [code] SPEC) and C8 (each listed
    # test file in a test folder) are gone: design names no files (#2508,
    # ADR-069 §11). A SPEC's test is found from its tag.

    # ── C2 ACCEPTANCE: block present + parseable ─────────────────────────────
    local _accept_ok=0
    if [[ -f "$design_md" ]] && extract_acceptance_block "$design_md" >/dev/null 2>&1; then
        _accept_ok=1
    else
        violations+=("ACCEPTANCE_MISSING (design.md has no parseable \`\`\`acceptance block)")
    fi

    # ── C3 STATUS (#2304, ADR-069 §1–§3) ───────────────────────────────────
    # Every requirement carries a status. [done] names evidence that exists, so
    # "already done" is a claim the gate can check, not a way to skip the red
    # step (#2035).
    if [[ $_accept_ok -eq 1 ]]; then
        local _blk _spec _ev _ev_n _na="" _nr=""
        _blk="$(extract_acceptance_block "$design_md" 2>/dev/null || true)"
        # The ids, read once from the block: C3 walks them, C9 checks them.
        _dck_block_ids_v _na _nr "$_blk"
        # C10: a part with no SPEC above it, or under a REMOVED line.
        local _bl _rre="^REMOVED:[[:space:]]*(${_ACCEPTANCE_ID_ERE})"
        while IFS= read -r _bl; do
            if [[ "$_bl" =~ $_ACCEPTANCE_PART_RE ]]; then
                violations+=("GWT_ORPHAN_PART (${_bl%%$'\x1f'*})")
            elif [[ "$_bl" =~ $_rre && "$_bl" == *$'\x1f'* ]]; then
                violations+=("GWT_PART_ON_REMOVED ${BASH_REMATCH[1]} (a part under a REMOVED line)")
            fi
        done <<< "$_blk"
        for _spec in $_na; do
            _acceptance_spec_line "$_blk" "$_spec" || continue
            _covered+="${_ACC_SPEC_COVERS//,/ } "; _spec_covers+="$_spec"$'\x1f'"${_ACC_SPEC_COVERS//,/ }"$'\n'
            local _cv; for _cv in ${_ACC_SPEC_COVERS//,/ }; do _DCK_COVERS_OF[$_cv]+="$_spec "; done
            # ── C10 PARTS (#2467, ADR-073 §3): a [code] or [done] SPEC is written
            # as Given/When/Then — one action, at least one thing to observe.
            # #2525 (ADR-069 §1): a [doc] requirement is one line — no test runs it.
            if [[ "$_ACC_SPEC_STATUS" == "doc" ]]; then
                [[ -n "$_ACC_SPEC_PARTS" ]] && violations+=("DOC_HAS_PARTS $_spec (a [doc] requirement has no Given/When/Then)")
                continue
            fi
            _dck_parts "$_spec" "$_ACC_SPEC_STATUS" "$_ACC_SPEC_PARTS"
            # ADR-069 §9 (amended #2474): every SPEC, whatever its tag, says what
            # someone could see the code do, not what a file contains — except a
            # [doc] one, which says what a doc tells a reader (#2525).
            [[ -n "$_ACC_SPEC_STATUS" ]] && _dck_describes_contents "$_ACC_SPEC_TEXT" \
                && violations+=("CONTENTS_NOT_BEHAVIOUR $_spec (describes file contents, not behaviour)")
            case "$_ACC_SPEC_STATUS" in
                "")      violations+=("NO_STATUS $_spec (requirement carries no [code], [no-code], [doc] or [done] status)") ;;
                no-code|code) : ;;
                done)
                    if [[ "$_ACC_SPEC_TAG" == "guard" ]]; then
                        violations+=("UNKNOWN_STATUS $_spec [guard] (the retired tag; use [done] with evidence)")
                        continue
                    fi
                    _ev_n=0
                    while IFS= read -r _ev; do
                        [[ -z "$_ev" ]] && continue
                        _ev_n=$((_ev_n + 1))
                        # The base commit is resolved once, and only when a [done] needs it.
                        if [[ -z "$_base_done" ]]; then
                            # shellcheck source=../../../../scripts/lib/merge-base.sh
                            declare -F zbuild_resolve_merge_base >/dev/null 2>&1 || source "$_DCK_LIB_DIR/merge-base.sh"
                            _base="$(zbuild_resolve_merge_base "$repo_root" 2>/dev/null || true)"; _base_done=1
                        fi
                        _dck_evidence_v _evw "$repo_root" "$_ev" "$_base"
                        case "$_evw" in
                            "")         : ;;
                            LINE)       violations+=("DONE_LINE_EVIDENCE $_spec $_ev (a line number)") ;;
                            NO_TEXT)    violations+=("DONE_NO_TEXT $_spec $_ev (a source file with no text)") ;;
                            MISSING)    violations+=("DONE_TEXT_MISSING $_spec $_ev (the text is not in the file)") ;;
                            NOT_BEFORE) violations+=("DONE_NOT_BEFORE $_spec $_ev (not in the code from before the change)") ;;
                            *)          violations+=("DONE_BAD_EVIDENCE $_spec $_ev (not a file in the repository)") ;;
                        esac
                    done < <(acceptance_spec_evidence "$design_md" "$_spec" 2>/dev/null || true)
                    [[ $_ev_n -eq 0 ]] && violations+=("DONE_NO_EVIDENCE $_spec ([done] names no evidence)") ;;
                *)       violations+=("UNKNOWN_STATUS $_spec [${_ACC_SPEC_TAG}] (not a status)") ;;
            esac
        done
    fi

    # ── C11 LINE NUMBERS (#2506, ADR-069 §2): none anywhere in the design ──
    # A [done] evidence line number is already DONE_LINE_EVIDENCE: not twice.
    if [[ -f "$design_md" ]]; then
        local _ln_all="" _ln_tok _ln_seen=" "
        local _ln_re='(^|[^A-Za-z0-9_./-])([A-Za-z0-9_./-]*[A-Za-z0-9_][.][A-Za-z0-9]+):([0-9]+)'
        IFS= read -r -d '' _ln_all < "$design_md" || true
        local _ln_v; for _ln_v in "${violations[@]+"${violations[@]}"}"; do
            [[ "$_ln_v" == DONE_LINE_EVIDENCE* ]] && { _ln_tok="${_ln_v#* * }"; _ln_seen+="${_ln_tok%% *} "; }
        done
        while [[ "$_ln_all" =~ $_ln_re ]]; do
            _ln_tok="${BASH_REMATCH[2]}:${BASH_REMATCH[3]}"
            _ln_all="${_ln_all#*"${BASH_REMATCH[0]}"}"
            [[ "$_ln_seen" == *" $_ln_tok "* ]] && continue
            _ln_seen+="$_ln_tok "
            violations+=("LINE_NUMBER $_ln_tok (a line number in the design)")
        done
    fi

    # ── C9 IDS (#2462, ADR-069 §1): each SPEC id describes it and never moves.
    # The last design that passed holds the ids to keep; REMOVED lines say why
    # one goes, and stay. Every id starts with design's prefix (#2482).
    if [[ $_accept_ok -eq 1 ]]; then
        local _pa="" _pr="" _bad _w
        local -a _iv=()
        if [[ -n "$last" && -s "$last" && "$last" != "$design_md" ]]; then
            # A working copy that is still the last design holds its ids: no second read.
            if [[ "$(<"$last")" == "$(<"$design_md")" ]]; then _pa="$_na" _pr="$_nr"
            else _dck_block_ids_v _pa _pr "$(extract_acceptance_block "$last" 2>/dev/null)"; fi
        fi
        # #2482: a REMOVED line may name a SPEC that a try of this run wrote and
        # that did not pass — its draft is in the try archive, under this
        # stage's own name, so no other stage's drafts are read.
        local _tried="" _tf _ta _tr _ast="${ZBUILD_CURRENT_STAGE:-design}"
        for _tf in "${design_md%/*}/attempts/${_ast//[^A-Za-z0-9_-]/_}"/*/design-draft.md; do
            [[ -s "$_tf" ]] || continue
            [[ -n "${ZBUILD_RUN_START_MARKER:-}" && -e "$ZBUILD_RUN_START_MARKER" && "$ZBUILD_RUN_START_MARKER" -nt "$_tf" ]] && continue
            _dck_block_ids_v _ta _tr "$(extract_acceptance_block "$_tf" 2>/dev/null)"
            _tried+="$_ta"
        done
        # #2550: an id tagged in the repository's tests is taken (a tag is the
        # id alone, #2520) — the same count design's prompt gives.
        local _used=""; zb_test_tag_ids_v _used "$repo_root" "$_DCK_ID_PREFIX"
        zb_ids_check_v _iv "$_pa" "$_pr" "$_na" "$_nr" "$_txt" "$_DCK_ID_PREFIX" 1 "$_tried" "$_used"
        for _w in "${_iv[@]+"${_iv[@]}"}"; do violations+=("$_w"); done
        local -a _bads=()
        _dck_bad_id_lines_v _bads "$design_md"
        for _bad in "${_bads[@]+"${_bads[@]}"}"; do violations+=("ID_BAD $_bad $_DCK_ID_PREFIX"); done
    fi

    # ── C7 REQUIREMENTS (#2306, ADR-070 §3): every requirement intake numbered
    # is covered by at least one SPEC, whatever its status. Read by script, so
    # no model decides what the issue asked for.
    if [[ $_accept_ok -eq 1 && -s "$req_json" ]]; then
        local _rid _rtext _rk
        while IFS=$'\x1f' read -r _rk _rid _rtext; do
            [[ -n "$_rid" ]] || continue
            # #2550 (ADR-069): a limit gets no SPEC — one that covers it is refused.
            if [[ "$_rk" == L ]]; then
                local _ls
                for _ls in ${_DCK_COVERS_OF[$_rid]:-}; do violations+=("LIMIT_COVERED $_ls $_rid ($_rtext)"); done
                continue
            fi
            [[ "$_rk" == A ]] || continue
            [[ "$_covered" == *" $_rid "* ]] \
                || violations+=("REQUIREMENT_NOT_COVERED $_rid ($_rtext)")
        done <<< "$_req_rows"
        # #2629 (ADR-075 §2): and every SPEC traces to what intake listed.
        _dck_specs_trace "$_req_rows" "$_spec_covers"
    fi

    # ── C5 WIRING: section present ("none" ok); each concrete path exists and is no test ─
    if [[ $_accept_ok -eq 1 ]]; then
        if ! acceptance_list_wiring "$design_md" >/dev/null 2>&1; then
            violations+=("WIRING_MISSING (design.md acceptance block has no WIRING: section)")
        else
            local _w
            while IFS= read -r _w; do
                [[ -z "$_w" || "$_w" == "none" ]] && continue
                [[ -e "$repo_root/$_w" ]] || { violations+=("WIRING_MISSING $_w (declared wiring path absent on disk)"); continue; }
                # #2429: reachability cannot prove a test file load-bearing.
                # #2508: a test is any file in the test folders.
                zb_is_test_path "$_w" "$repo_root" && violations+=("WIRING_IS_TEST $_w (a file in a test folder named as WIRING)")
            done < <(acceptance_list_wiring "$design_md" 2>/dev/null || true)
        fi
    fi

    # ── C13 STEPS: a step names code, never the test folders (ADR-071 §1,
    # 2026-11-14) — which tests, in which files and how is test-author's.
    local -a _sa=(); local _s
    [[ -f "$design_md" ]] && zb_design_step_areas_v _sa "$design_md"
    for _s in ${_sa[@]+"${_sa[@]}"}; do
        zb_is_test_path "$_s" "$repo_root" && violations+=("STEP_IS_TEST $_s (a work step names a file in the test folders)")
    done
    # #2586 #2655 (ADR-073 §5): a step, or a part of one, names one file, split as
    # build splits and reads it (commas, spaces, quotes); none, a folder, "." or a path outside leaves build unbounded.
    [[ -f "$design_md" ]] && zb_design_step_lines_v _sa "$design_md"
    for _s in ${_sa[@]+"${_sa[@]}"}; do
        zb_design_step_split "$_s"
        local -a _ap=(); IFS=$' \t\n' read -ra _ap <<< "${_ZB_STEP_AREAS//,/ }"; local _a1=""; zb_trace_path_v _a1 "${_ap[0]:-}"
        if [[ -z "$_a1" ]]; then violations+=("STEP_NO_AREA ($_ZB_STEP_DESC)")
        elif (( ${#_ap[@]} > 1 )); then violations+=("STEP_MANY_FILES $_ZB_STEP_DESC (areas:$_ZB_STEP_AREAS)")
        elif [[ "$_a1" == /* || "$_a1" == .. || "$_a1" == ../* || "$_a1" == */../* || "$_a1" == */.. ]]; then violations+=("STEP_AREA_OUTSIDE $_a1 ($_ZB_STEP_DESC)")
        elif [[ "$_a1" == . || "$_a1" == */ || -d "$repo_root/$_a1" ]]; then violations+=("STEP_AREA_FOLDER $_a1 ($_ZB_STEP_DESC)"); fi
        [[ -n "$_ZB_STEP_TWICE" ]] && violations+=("STEP_LABEL_TWICE $_ZB_STEP_TWICE ($_ZB_STEP_DESC)")   # #2649
    done
    # #2575: a step line with no list marker is read as the step above carrying on.
    [[ -f "$design_md" ]] && zb_design_steps_unmarked_v _sa "$design_md"
    for _s in ${_sa[@]+"${_sa[@]}"}; do
        violations+=("STEP_UNMARKED $_s (a step line with no list marker — start each step with \"- \")")
    done
    # #2579 (ADR-068): each step names the SPECs it serves, each a SPEC of the
    # block — its checks are shown them.
    [[ -f "$design_md" ]] && zb_design_step_lines_v _sa "$design_md"
    local _sn=0 _sv
    for _s in ${_sa[@]+"${_sa[@]}"}; do
        _sn=$((_sn + 1)); zb_design_step_split "$_s"
        if [[ -z "$_ZB_STEP_SERVES" ]]; then violations+=("STEP_NO_SPEC $_sn ($_ZB_STEP_DESC)"); continue; fi
        (( _accept_ok )) || continue
        local -a _svs=(); IFS=$' \t\n' read -ra _svs <<< "$_ZB_STEP_SERVES"
        for _sv in "${_svs[@]}"; do
            [[ " ${_na:-} " == *" $_sv "* ]] || violations+=("STEP_UNKNOWN_SPEC $_sv (step $_sn serves an id the acceptance block has no SPEC for)")
        done
    done

    # ── C12 UNCLEAR (#2508, #2571, ADR-069 §12): a question design could not
    # settle is in the one form, with its assumption, quoting the issue. The
    # issue's words are read only when the design has an UNCLEAR line.
    local -a _ub=(); local _u
    if [[ -f "$design_md" ]] && zb_unclear_lines_v _ub "$design_md" && [[ ${#_ub[@]} -gt 0 ]]; then
        [[ -z "$_iss" ]] && declare -F earlier_issue_text >/dev/null 2>&1 \
            && _iss="$(earlier_issue_text "${artifact_dir:-${ZBUILD_ARTIFACT_DIR:-}}" "${state_dir:-}" 2>/dev/null || true)"
        _dck_unclear_bad_v _ub "$design_md" "$_iss"
    fi
    for _u in ${_ub[@]+"${_ub[@]}"}; do violations+=("UNCLEAR_MALFORMED ($_u)"); done
    # Review on #2571: a question of the last design that passed stays until
    # design's check retires it — its finding in the result beside that design.
    if [[ -s "$last" && -f "$design_md" ]]; then
        local -a _uq_last=(); local -A _uq_now=(); local _uq _uq_id _uqv=""
        zb_unclear_lines_v _ub "$design_md"
        for _uq in ${_ub[@]+"${_ub[@]}"}; do [[ "$_uq" =~ ^UNCLEAR:?[[:space:]]*([^|:[:space:]]+) ]] && _uq_now["${BASH_REMATCH[1]}"]=1; done
        zb_unclear_list_v _uq_last "$last"
        [[ ${#_uq_last[@]} -gt 0 && -s "${last%/*}/design-verdict.json" ]] && { IFS= read -r -d '' _uqv < "${last%/*}/design-verdict.json" || true; }
        for _uq in ${_uq_last[@]+"${_uq_last[@]}"}; do
            _uq_id="${_uq%%$'\t'*}"; [[ -n "${_uq_now[$_uq_id]+x}" ]] && continue
            [[ "$_uqv" == *"UNCLEAR $_uq_id: the issue now answers it"* || "$_uqv" == *"UNCLEAR $_uq_id: no longer needed"* ]] && continue
            violations+=("UNCLEAR_DROPPED $_uq_id (a question of the last design that passed is gone, not retired by design's check)")
        done
    fi

    _DESIGN_VIOLATIONS=("${violations[@]}")
    return 0
}
