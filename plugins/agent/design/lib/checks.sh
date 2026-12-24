#!/usr/bin/env bash
# plugins/agent/design/lib/checks.sh — design's scripted checks of its own
# records (#2369, ADR-069, ADR-068; #2678: design keeps its design as records).
#
# No model, nothing executed: every check reads design's records (their fields,
# design-records.sh) and the files they name. _design_checks reports ALL
# violations in one pass; each is a finding of design's (records.sh), and a
# design with any cannot be used: the engine runs design again (ADR-069 §3).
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
# shellcheck source=./reader.sh
source "${BASH_SOURCE[0]%/*}/reader.sh"
_DCK_LIB_DIR="${BASH_SOURCE[0]%/*}/../../../../scripts/lib"
# #2482 (ADR-054): design's id prefix, from its manifest — every id it makes starts with it.
_DCK_SF=""; zb_stage_file_v _DCK_SF; zb_id_prefix_v _DCK_ID_PREFIX "$_DCK_SF"

# The checks' helpers (_dck_*), moved to checks-lib.sh (ADR-065).
# shellcheck source=checks-lib.sh
source "${BASH_SOURCE[0]%/*}/checks-lib.sh"

# _design_checks <design_records> <repo_root> <requirement records> [issue_text] [intake result]
# Fills _DESIGN_VIOLATIONS with one code per violation, each "<CODE> <id> …",
# and _DESIGN_VIOLATION_ABOUT with the part each is about (by index); empty
# when the records pass. The requirement records are absent on a goal run.
_design_checks() {
    local rec="$1" repo_root="$2" req_json="${3:-}" _txt="${4:-}" _irf="${5:-}"
    _DESIGN_VIOLATIONS=() _DESIGN_VIOLATION_ABOUT=()
    local -a violations=() about=()
    local _spec_covers="" _covered=" " _base="" _base_done="" _evw="" _req_rows="" _rr_k _rr_id _rr_t _i
    local -A _DCK_COVERS_OF=()
    _dck_add() { violations+=("$1"); about+=("${2:-}"); }
    if [[ -s "$req_json" ]]; then
        # #2754: intake's one file holds both its requirements and its issue's ids.
        [[ "$_irf" == "$req_json" ]] && _irf=""
        _req_rows="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ$ZB_REQUIREMENT_JQ"'(.records[]? | select(rq) | if .state == "removed" then "R\u001f" + .id + "\u001f"
                            else (if .fields.limit == true then "L" else "A" end) + "\u001f" + .id + "\u001f" + (rec_words | gsub("[[:cntrl:]]"; " ")) end),
                            (.data.issue_ids[]? | "I\u001f" + . + "\u001f")' "$req_json" ${_irf:+"$_irf"} 2>/dev/null || true)"
        while IFS=$'\x1f' read -r _rr_k _rr_id _rr_t; do
            [[ "$_rr_k" == I && -n "$_rr_id" ]] && _txt+=" $_rr_id"
        done <<< "$_req_rows"
    fi

    # ── C2: a contract — at least one SPEC ──────────────────────────────────
    local _accept_ok=0
    if zb_design_has_contract "$rec"; then _accept_ok=1
    else _dck_add "ACCEPTANCE_MISSING (the design has no SPEC)"; fi

    # ── C3 STATUS, C10 PARTS (#2304, #2467; ADR-069 §3) ─────
    if (( _accept_ok )); then
        local _spec _ev _ev_n
        for _spec in "${_ZBD_SPECS[@]}"; do
            _acceptance_spec_line "$rec" "$_spec" || continue
            _covered+="$_ACC_SPEC_COVERS "; _spec_covers+="$_spec"$'\x1f'"$_ACC_SPEC_COVERS"$'\n'
            local _cv; for _cv in $_ACC_SPEC_COVERS; do _DCK_COVERS_OF[$_cv]+="$_spec "; done
            # #2462: no SPEC takes an id the issue's own words write.
            [[ " $_txt " == *" $_spec "* ]] && _dck_add "ID_IN_ISSUE $_spec (the issue's own words write it)" "$_spec"
            if [[ "$_ACC_SPEC_STATUS" == "doc" ]]; then
                [[ -n "$_ACC_SPEC_PARTS" ]] && _dck_add "DOC_HAS_PARTS $_spec (a doc requirement has no Given/When/Then)" "$_spec"
                continue
            fi
            local _n0=${#violations[@]}
            _dck_parts "$_spec" "$_ACC_SPEC_STATUS" "$_ACC_SPEC_PARTS"
            for (( _i = _n0; _i < ${#violations[@]}; _i++ )); do about+=("$_spec"); done
            [[ -n "$_ACC_SPEC_STATUS" ]] && _dck_describes_contents "$_ACC_SPEC_TEXT" \
                && _dck_add "CONTENTS_NOT_BEHAVIOUR $_spec (describes file contents, not behaviour)" "$_spec"
            # A SPEC always has one of the four statuses: design's take refuses
            # one without (records.sh, _design_hold).
            case "$_ACC_SPEC_STATUS" in
                no-code|code) : ;;
                done)
                    _ev_n=0
                    while IFS= read -r _ev; do
                        [[ -z "$_ev" ]] && continue
                        _ev_n=$((_ev_n + 1))
                        if [[ -z "$_base_done" ]]; then
                            # shellcheck source=../../../../scripts/lib/merge-base.sh
                            declare -F zbuild_resolve_merge_base >/dev/null 2>&1 || source "$_DCK_LIB_DIR/merge-base.sh"
                            _base="$(zbuild_resolve_merge_base "$repo_root" 2>/dev/null || true)"; _base_done=1
                        fi
                        _dck_evidence_v _evw "$repo_root" "$_ev" "$_base"
                        case "$_evw" in
                            "")         : ;;
                            LINE)       _dck_add "DONE_LINE_EVIDENCE $_spec $_ev (a line number)" "$_spec" ;;
                            NO_TEXT)    _dck_add "DONE_NO_TEXT $_spec $_ev (a source file with no text)" "$_spec" ;;
                            MISSING)    _dck_add "DONE_TEXT_MISSING $_spec $_ev (the text is not in the file)" "$_spec" ;;
                            NOT_BEFORE) _dck_add "DONE_NOT_BEFORE $_spec $_ev (not in the code from before the change)" "$_spec" ;;
                            *)          _dck_add "DONE_BAD_EVIDENCE $_spec $_ev (not a file in the repository)" "$_spec" ;;
                        esac
                    done < <(acceptance_spec_evidence "$rec" "$_spec" 2>/dev/null || true)
                    [[ $_ev_n -eq 0 ]] && _dck_add "DONE_NO_EVIDENCE $_spec (done names no evidence)" "$_spec" ;;
            esac
        done
    fi

    # ── C11 LINE NUMBERS (#2506, ADR-069 §3): none anywhere in the design ──
    if [[ -n "$_ZBD_CONTENT" ]]; then
        local _ln_all="$_ZBD_CONTENT" _ln_tok _ln_seen=" " _ln_v
        local _ln_re='(^|[^A-Za-z0-9_./-])([A-Za-z0-9_./-]*[A-Za-z0-9_][.][A-Za-z0-9]+):([0-9]+)'
        for _ln_v in "${violations[@]+"${violations[@]}"}"; do
            [[ "$_ln_v" == DONE_LINE_EVIDENCE* ]] && { _ln_tok="${_ln_v#* * }"; _ln_seen+="${_ln_tok%% *} "; }
        done
        while [[ "$_ln_all" =~ $_ln_re ]]; do
            _ln_tok="${BASH_REMATCH[2]}:${BASH_REMATCH[3]}"
            _ln_all="${_ln_all#*"${BASH_REMATCH[0]}"}"
            [[ "$_ln_seen" == *" $_ln_tok "* ]] && continue
            _ln_seen+="$_ln_tok "
            _dck_add "LINE_NUMBER $_ln_tok (a line number in the design)"
        done
    fi

    # ── C7 REQUIREMENTS (#2306, ADR-069 §2): every requirement is covered ──
    if (( _accept_ok )) && [[ -s "$req_json" ]]; then
        local _rid _rtext _rk _ls
        while IFS=$'\x1f' read -r _rk _rid _rtext; do
            [[ -n "$_rid" ]] || continue
            if [[ "$_rk" == L ]]; then
                for _ls in ${_DCK_COVERS_OF[$_rid]:-}; do _dck_add "LIMIT_COVERED $_ls $_rid ($_rtext)" "$_ls"; done
                continue
            fi
            [[ "$_rk" == A ]] || continue
            [[ "$_covered" == *" $_rid "* ]] || _dck_add "REQUIREMENT_NOT_COVERED $_rid ($_rtext)" "$_rid"
        done <<< "$_req_rows"
        # #2629 (ADR-069 §3): and every SPEC traces to what intake listed.
        local _n1=${#violations[@]} _tv
        _dck_specs_trace "$_req_rows" "$_spec_covers"
        for (( _i = _n1; _i < ${#violations[@]}; _i++ )); do _tv="${violations[_i]#* }"; about+=("${_tv%% *}"); done
    fi

    # ── C5 WIRING: stated ("none" ok); each file exists and is no test ──────
    if (( _accept_ok )); then
        if ! acceptance_list_wiring "$rec" >/dev/null 2>&1; then
            _dck_add "WIRING_MISSING (the design states no wiring)"
        else
            local _w
            while IFS= read -r _w; do
                [[ -z "$_w" || "$_w" == "none" ]] && continue
                [[ -e "$repo_root/$_w" ]] || { _dck_add "WIRING_MISSING $_w (declared wiring path absent on disk)"; continue; }
                zb_is_test_path "$_w" "$repo_root" && _dck_add "WIRING_IS_TEST $_w (a file in a test folder named as WIRING)"
            done < <(acceptance_list_wiring "$rec" 2>/dev/null || true)
        fi
    fi

    # ── C13 STEPS (ADR-067 §1, ADR-069 §3, #2579): each names one file of the
    # code, never the test folders, and the SPECs it serves, each a SPEC ──
    local _sn _sid _sd _a1 _sv
    for _sn in "${!_ZBD_STEP_ID[@]}"; do
        _sid="${_ZBD_STEP_ID[_sn]}"; _sd="${_ZBD_STEP_TEXT[_sn]}"
        local -a _ap=(); IFS=$', \t\n' read -ra _ap <<< "${_ZBD_STEP_AREAS[_sn]}"
        _a1=""; zb_trace_path_v _a1 "${_ap[0]:-}"
        if [[ -z "$_a1" ]]; then _dck_add "STEP_NO_AREA ($_sd)" "$_sid"
        elif (( ${#_ap[@]} > 1 )); then _dck_add "STEP_MANY_FILES $_sd (areas:${_ZBD_STEP_AREAS[_sn]})" "$_sid"
        elif [[ "$_a1" == /* || "$_a1" == .. || "$_a1" == ../* || "$_a1" == */../* || "$_a1" == */.. ]]; then _dck_add "STEP_AREA_OUTSIDE $_a1 ($_sd)" "$_sid"
        # A test file or folder: the tests are test-author's, which says more than "a folder".
        elif zb_is_test_path "$_a1" "$repo_root"; then _dck_add "STEP_IS_TEST $_a1 (a work step names a file in the test folders)" "$_sid"
        elif [[ "$_a1" == . || "$_a1" == */ || -d "$repo_root/$_a1" ]]; then _dck_add "STEP_AREA_FOLDER $_a1 ($_sd)" "$_sid"; fi
        if [[ -z "${_ZBD_STEP_SERVES[_sn]// }" ]]; then _dck_add "STEP_NO_SPEC $_sid ($_sd)" "$_sid"; continue; fi
        (( _accept_ok )) || continue
        # Split on spaces whatever the caller's IFS (#2579 SV6).
        local -a _svs=(); IFS=' ' read -ra _svs <<< "${_ZBD_STEP_SERVES[_sn]}"
        for _sv in "${_svs[@]}"; do
            [[ -n "${_ZBD_TEXT[$_sv]+x}" ]] && continue
            # A code the reader left as written (#2828): two SPECs have it, or none.
            local _sm="" _sp
            [[ "$_sv" != *-* ]] && for _sp in "${_ZBD_SPECS[@]}"; do [[ "$_sp" == "$_sv"-* ]] && _sm+=" $_sp"; done
            if [[ "$_sm" == " "*" "* ]]; then _dck_add "STEP_AMBIGUOUS_SPEC $_sv (step $_sid; matches: ${_sm# })" "$_sid"
            else _dck_add "STEP_UNKNOWN_SPEC $_sv (step $_sid serves an id that is no SPEC of the design)" "$_sid"; fi
        done
    done

    _DESIGN_VIOLATIONS=("${violations[@]+"${violations[@]}"}")
    _DESIGN_VIOLATION_ABOUT=("${about[@]+"${about[@]}"}")
    return 0
}
