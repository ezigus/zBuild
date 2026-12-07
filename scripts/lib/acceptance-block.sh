#!/usr/bin/env bash
# The acceptance contract's readers: design's SPECs, read from design's records
# by their fields (#2678; ADR-069, ADR-077). The first argument of every reader
# is design's records file (earlier_acceptance_contract finds it); nothing here
# parses a design's text (design-records.sh loads the records once a file).
#
# This file is source-only (a pure function, never executed directly), so it
# deliberately does NOT `set -euo pipefail` at top level: doing so mutates the
# shell options of any caller that sources it (e.g. plugins/agent/design),
# altering their control flow. This matches the no-side-effect-on-source
# convention of the sibling core/ and scripts/lib/ libraries.
#
# #2525: split, so no file is over 500 lines — acceptance-run.sh,
# acceptance-testfiles.sh and acceptance-judge.sh, sourced at the end.
#
# Every `source` here records a failed load in _ZBUILD_CONTRACT_LOAD_ERRORS
# rather than swallowing it; the gates fail on a non-empty list (#1752).

[[ -n "${_ACCEPTANCE_BLOCK_LOADED:-}" ]] && return 0
_ACCEPTANCE_BLOCK_LOADED=1
# shellcheck source=record-jq.sh
source "${BASH_SOURCE[0]%/*}/record-jq.sh"

# A SPEC's id (#2462, ADR-069 §1): its stage's two-letter prefix and a code of
# 3 or 4 capital letters or digits that describes it, starting with a letter, a
# dash, and a number — DSFSTG-1 (#2482). The old `SPEC-<n>` and the ids from
# before the prefix (FSTG-1) are ids of this shape, so earlier issues' ids and
# tags still read. Every reader matches ids with this one pattern. No interval:
# awk reads it too, and mawk does not read every interval.
_ACCEPTANCE_ID_ERE='[A-Z][A-Z0-9][A-Z0-9][A-Z0-9]?[A-Z0-9]?[A-Z0-9]?-[0-9]+'
# The shared timeout helper (#1752), loaded as a same-directory
# `source "$DIR/<file>.sh"` line so _runner_contract_lib_closure lists it too.
# Its own folder, from its own path: no subshell (ADR-065); it is used only to
# source its neighbours, while it loads.
_ACCEPTANCE_BLOCK_DIR="${BASH_SOURCE[0]%/*}"
[[ "$_ACCEPTANCE_BLOCK_DIR" == "${BASH_SOURCE[0]}" ]] && _ACCEPTANCE_BLOCK_DIR="."
# shellcheck source=./timeout-cmd.sh
source "$_ACCEPTANCE_BLOCK_DIR/timeout-cmd.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" timeout-cmd.sh"
# The repository's test folders, where a SPEC's test is found by its tag (#2508).
# shellcheck source=./test-paths.sh
source "$_ACCEPTANCE_BLOCK_DIR/test-paths.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" test-paths.sh"

# #2010: zbuild_engine_tmpdir names where engine code writes temp files (the
# run memo, #2110). Lazy-sourced, same pattern acceptance-reachability.sh uses:
# this file is sourced from several entry points and cannot assume helpers.sh
# arrived first. helpers.sh sources only compat.sh, so there is no cycle.
if ! declare -F zbuild_engine_tmpdir >/dev/null 2>&1; then
    # shellcheck source=./helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/helpers.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" helpers.sh"
fi

# shellcheck source=./design-records.sh
source "$_ACCEPTANCE_BLOCK_DIR/design-records.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" design-records.sh"

# acceptance_spec_tag <spec_id> — the tag an assertion carries for a SPEC: the
# id alone, [<id>] (#2520, ADR-069 §11). The issue number it once carried
# (#1845: two issues' [SPEC-3] in one shared test collided) is not needed now a
# SPEC's tests are found only in files the branch wrote (#2517) and a new id is
# numbered past every one the repository's tests use.
acceptance_spec_tag() {
    printf '[%s]' "${1:-}"
}

# acceptance_spec_tags_v <array> <spec_id> — every tag that marks a SPEC's test:
# [<id>], and under an issue this issue's old [#<issue>/<id>], still read so
# tests written before #2520 are found (another issue's is not).
acceptance_spec_tags_v() {
    local -n _ast="$1"; local issue="${ZBUILD_ISSUE:-}"
    _ast=("[${2:-}]")
    [[ "$issue" =~ ^[1-9][0-9]*$ ]] && _ast+=("[#$issue/${2:-}]")
    return 0
}

# acceptance_list_spec_ids <design_records>  (ADR-036 / #922; #2678)
# Each SPEC's id, one per line, in the order design made them. Returns 0 when
# there is one, else 1.
acceptance_list_spec_ids() {
    zb_design_has_contract "${1:-}" || return 1
    printf '%s\n' "${_ZBD_SPECS[@]}"
}

# _acceptance_spec_line <design_records> <spec_id>  (#2304, ADR-069 §1; #2678)
# The SPEC's fields, set with no subshell once the records are loaded:
#   _ACC_SPEC_TAG    its tag, or empty
#   _ACC_SPEC_STATUS code | no-code | doc | done | unknown:<tag> | "" (no tag)
#   _ACC_SPEC_TEXT   what it requires, in its latest words
#   _ACC_SPEC_COVERS the issue requirement ids it covers, space separated
#   _ACC_SPEC_EVID   the evidence a done SPEC names (`<file> | <one line>`)
#   _ACC_SPEC_PARTS  its Given/When/Then/And/Cleanup parts, each
#                    "<Part>: <words>", joined by a unit separator (#2467)
# Returns 1 when design holds no such SPEC.
_acceptance_spec_line() {
    _ACC_SPEC_TAG="" _ACC_SPEC_STATUS="" _ACC_SPEC_TEXT="" _ACC_SPEC_COVERS="" _ACC_SPEC_PARTS="" _ACC_SPEC_EVID=""
    [[ -n "${2:-}" ]] || return 1
    zb_design_load "${1:-}" || return 1
    [[ -n "${_ZBD_TEXT[$2]+x}" ]] || return 1
    _ACC_SPEC_TAG="${_ZBD_TAG[$2]}" _ACC_SPEC_TEXT="${_ZBD_TEXT[$2]}" _ACC_SPEC_COVERS="${_ZBD_COVERS[$2]}"
    _ACC_SPEC_PARTS="${_ZBD_PARTS[$2]}" _ACC_SPEC_EVID="${_ZBD_EVID[$2]:-}"
    # zb_design_status_of, in place: no subshell for every SPEC read (ADR-065).
    case "$_ACC_SPEC_TAG" in
        code|no-code|doc|done) _ACC_SPEC_STATUS="$_ACC_SPEC_TAG" ;;
        "") _ACC_SPEC_STATUS="" ;;
        *) _ACC_SPEC_STATUS="unknown:$_ACC_SPEC_TAG" ;;
    esac
    return 0
}

# acceptance_parts_v <array_var> <parts> [problems_var] [written_var] — a SPEC's
# parts (_ACC_SPEC_PARTS) as "<label><TAB><words>", in order (#2467, ADR-073
# §1). The labels tell the parts apart inside the engine: "Given 1", "When",
# "Then 2", "Cleanup 1". And continues the Given, Then or Cleanup above it and
# takes its next number. With [problems_var], each thing wrong with them:
# NO_WHEN, MANY_WHEN, NO_THEN, AND_AFTER_WHEN, AND_FIRST, and "EMPTY <label>"
# for a part with no words. With [written_var], each part's word as design wrote
# it — Given, When, Then, And, Cleanup — which is all a model is ever shown
# (#2470).
acceptance_parts_v() {
    local -n _apv="$1"; local _apv_raw="${2:-}" _apv_pl="${3:-}" _apv_wl="${4:-}"
    local -a _apv_wr=()
    local _apv_g=0 _apv_w=0 _apv_t=0 _apv_c=0 _apv_last="" _apv_k _apv_x _apv_lab
    local -a _apv_pr=()
    _apv=()
    # read, not word splitting: a part's words may hold a * or a ?.
    local -a _apv_items=()
    [[ -n "$_apv_raw" ]] && IFS=$'\x1f' read -r -d '' -a _apv_items <<< "$_apv_raw"
    [[ ${#_apv_items[@]} -gt 0 ]] && _apv_items[-1]="${_apv_items[-1]%$'\n'}"
    for _apv_x in ${_apv_items[@]+"${_apv_items[@]}"}; do
        _apv_k="${_apv_x%%:*}"; _apv_x="${_apv_x#*:}"; _apv_x="${_apv_x# }"
        _apv_wr+=("$_apv_k")
        if [[ "$_apv_k" == And ]]; then
            case "$_apv_last" in
                "")   _apv_pr+=(AND_FIRST); _apv_k=Then ;;
                When) _apv_pr+=(AND_AFTER_WHEN); _apv_k=When ;;
                *)    _apv_k="$_apv_last" ;;
            esac
        fi
        case "$_apv_k" in
            Given)   _apv_g=$((_apv_g + 1)); _apv_lab="Given $_apv_g" ;;
            When)    _apv_w=$((_apv_w + 1)); _apv_lab="When"; (( _apv_w > 1 )) && _apv_lab="When $_apv_w" ;;
            Then)    _apv_t=$((_apv_t + 1)); _apv_lab="Then $_apv_t" ;;
            Cleanup) _apv_c=$((_apv_c + 1)); _apv_lab="Cleanup $_apv_c" ;;
            *)       _apv_lab="$_apv_k" ;;   # a word that is no part's label: kept, never a crash
        esac
        _apv_last="$_apv_k"
        [[ -n "${_apv_x//[[:space:]]/}" ]] || _apv_pr+=("EMPTY $_apv_lab")
        _apv+=("$_apv_lab"$'\t'"$_apv_x")
    done
    if [[ -n "$_apv_wl" ]]; then
        local -n _apv_w2="$_apv_wl"
        _apv_w2=(${_apv_wr[@]+"${_apv_wr[@]}"})
    fi
    if [[ -n "$_apv_pl" ]]; then
        local -n _apv_p="$_apv_pl"
        (( _apv_w == 0 )) && _apv_pr+=(NO_WHEN)
        (( _apv_w > 1 )) && [[ " ${_apv_pr[*]-} " != *" AND_AFTER_WHEN "* ]] && _apv_pr+=(MANY_WHEN)
        (( _apv_t == 0 )) && _apv_pr+=(NO_THEN)
        _apv_p=(${_apv_pr[@]+"${_apv_pr[@]}"})
    fi
    return 0
}

# acceptance_spec_parts_v <array_var> <design_records> <spec_id> — the SPEC's
# parts, as acceptance_parts_v gives them; none for a SPEC with none.
acceptance_spec_parts_v() {
    local -n _aspv="$1"
    _aspv=()
    _acceptance_spec_line "$2" "$3" || return 0
    acceptance_parts_v _aspv "$_ACC_SPEC_PARTS"
}

# acceptance_parts_shown_v <array_var> <parts> — a SPEC's parts as a model is
# shown them, "<word><TAB><words>", the word as design wrote it: Given, When,
# Then, And, Cleanup — never a number (#2470, ADR-073 §2).
acceptance_parts_shown_v() {
    local -n _aps="$1"; local -a _aps_p=() _aps_w=(); local _aps_i
    _aps=()
    acceptance_parts_v _aps_p "${2:-}" "" _aps_w
    for _aps_i in "${!_aps_p[@]}"; do _aps+=("${_aps_w[_aps_i]}"$'\t'"${_aps_p[_aps_i]#*$'\t'}"); done
}

# acceptance_spec_render_v <var> <design_records> <spec_id> [indent] — the
# SPEC's words and, under them, each of its parts by the word design wrote: how
# a SPEC is shown to a model (#2467, #2470, ADR-073 §2).
acceptance_spec_render_v() {
    local -n _asr="$1"; local _asr_i="${4-  }" _asr_x
    _asr=""
    _acceptance_spec_line "$2" "$3" || return 0
    _asr="$_ACC_SPEC_TEXT"
    local -a _asr_p=()
    acceptance_parts_shown_v _asr_p "$_ACC_SPEC_PARTS"
    for _asr_x in ${_asr_p[@]+"${_asr_p[@]}"}; do _asr+=$'\n'"${_asr_i}${_asr_x%%$'\t'*}: ${_asr_x#*$'\t'}"; done
    return 0
}

# acceptance_spec_status <design_records> <spec_id>  (#2304, ADR-069 §1)
# Echoes the SPEC's status: code, no-code, doc, done, unknown:<tag>, or an empty
# line when it carries no tag or design holds no such SPEC.
acceptance_spec_status() {
    _acceptance_spec_line "${1:-}" "${2:-}" || { printf '\n'; return 0; }
    printf '%s\n' "$_ACC_SPEC_STATUS"
}

# acceptance_spec_evidence <design_records> <spec_id>  (#2304, ADR-069 §1)
# Echoes the evidence a done SPEC names — `<file> | <one line>` (#2519) — one
# per line. Empty for any other status, and when none is named.
acceptance_spec_evidence() { acceptance_spec_evidence_in_block "$@"; }

# acceptance_spec_evidence_in_block <design_records> <spec_id> — the same; the
# name a reader walking every SPEC calls (the records are loaded once).
acceptance_spec_evidence_in_block() {
    _acceptance_spec_line "${1:-}" "${2:-}" || return 0
    [[ "$_ACC_SPEC_STATUS" == "done" && -n "$_ACC_SPEC_EVID" ]] || return 0
    local -a _items=()
    _acceptance_evidence_items_v _items "$_ACC_SPEC_EVID"
    [[ ${#_items[@]} -gt 0 ]] && printf '%s\n' "${_items[@]}"
    return 0
}

# _acceptance_evidence_items_v <array> <evidence> — the items of a [done]
# requirement's evidence, split on spaces except inside a quoted text (#2462).
# `<file> | <one line>` is one item, the line running to the end (#2519).
_acceptance_evidence_items_v() {
    local -n _aei="$1"; local _s="$2" _re='^[[:space:]]*([^[:space:]"]+:"[^"]*"|[^[:space:]]+)(.*)$'
    _aei=()
    if [[ "$_s" =~ ^[[:space:]]*([^[:space:]|]+[[:space:]]+\|[[:space:]]+.*[^[:space:]])[[:space:]]*$ ]]; then
        _aei=("${BASH_REMATCH[1]}"); return 0
    fi
    while [[ "$_s" =~ $_re ]]; do _aei+=("${BASH_REMATCH[1]}"); _s="${BASH_REMATCH[2]}"; done
    return 0
}

# acceptance_evidence_split <item> <path_var> <text_var> <line_var> — one
# evidence item's parts: `<file> | <line>` and the old `file:"text"` set path
# and text, the old `file:N` sets path and line, a bare path sets path alone.
acceptance_evidence_split() {
    local -n _aesp="$2" _aest="$3" _aesl="$4"
    local _it="$1" _rt='^([^"]+):"(.*)"$' _rl='^(.+):([0-9]+)$' _rb='^([^[:space:]|]+)[[:space:]]+\|[[:space:]]+(.*)$'
    _aesp="$_it" _aest="" _aesl=""
    if [[ "$_it" =~ $_rb ]]; then _aesp="${BASH_REMATCH[1]}"; _aest="${BASH_REMATCH[2]}"
    elif [[ "$_it" =~ $_rt ]]; then _aesp="${BASH_REMATCH[1]}"; _aest="${BASH_REMATCH[2]}"
    elif [[ "$_it" =~ $_rl ]]; then _aesp="${BASH_REMATCH[1]}"; _aesl="${BASH_REMATCH[2]}"; fi
    return 0
}

# acceptance_list_removed_ids <design_records>  (#2462, ADR-069 §1)
# Each SPEC design removed, as "<id><TAB><why>".
acceptance_list_removed_ids() {
    zb_design_load "${1:-}" || return 0
    [[ ${#_ZBD_REMOVED[@]} -gt 0 ]] && printf '%s\n' "${_ZBD_REMOVED[@]}"
    return 0
}

# acceptance_spec_covers <design_records> <spec_id>  (#2306, ADR-070 §3)
# Echoes the issue requirement ids the SPEC covers, one per line.
acceptance_spec_covers() {
    _acceptance_spec_line "${1:-}" "${2:-}" || return 0
    local -a _ids=()
    read -ra _ids <<< "$_ACC_SPEC_COVERS"
    [[ ${#_ids[@]} -gt 0 ]] && printf '%s\n' "${_ids[@]}"
    return 0
}

# acceptance_requirements_list <intake-records.json>  (#2306, ADR-070 §4; #2678)
# The issue's requirements as every stage is shown them: one `- <id>: <text>`
# line each, in order — intake's requirement records not removed, each in its
# latest words (a move may carry new ones). Empty when
# the file is absent or unreadable (a goal run).
acceptance_requirements_list() {
    local f="${1:-}"
    [[ -n "$f" && -s "$f" ]] || return 0
    # #2550 (ADR-070 §1): a limit is not a requirement — acceptance_limits_list.
    jq -r "$ZB_REC_JQ"'.records[]? | select(.kind == "requirement" and .state != "removed" and .fields.limit != true) | "- \(.id): \(rec_words)"' "$f" 2>/dev/null || true
}

# acceptance_limits_list <intake-records.json>  (#2550, ADR-070 §1; #2678)
# What the change must not do, as intake listed it: one `- <id>: <Do not …>`
# line each. Empty when there is none.
acceptance_limits_list() {
    local f="${1:-}"
    [[ -n "$f" && -s "$f" ]] || return 0
    jq -r "$ZB_REC_JQ"'.records[]? | select(.kind == "requirement" and .state != "removed" and .fields.limit == true) | "- \(.id): \(rec_words)"' "$f" 2>/dev/null || true
}

# acceptance_terms_v <var> <intake result> — the issue's ## Terms, word for word (#2555, ADR-070; #2678: in intake's result, data.terms); no fork without them.
acceptance_terms_v() {
    local -n _atv="$1"; local _atc=""; _atv=""; [[ -n "${2:-}" && -s "$2" ]] || return 0
    IFS= read -r -d '' _atc < "$2" || true; [[ "$_atc" == *'"terms"'* ]] && _atv="$(jq -r '.data.terms // empty' "$2" 2>/dev/null)"; return 0; }

# acceptance_spec_text <design_records> <spec_id>  (#1978)
# Echoes what the SPEC requires, in its latest words. Empty when design holds
# no such SPEC.
acceptance_spec_text() {
    _acceptance_spec_line "${1:-}" "${2:-}" || return 0
    printf '%s\n' "$_ACC_SPEC_TEXT"
}

# acceptance_list_wiring <design_records>  (ADR-036 Level-3 / #956)
# The files where the new code joins the system, one per line; "none" as design
# wrote it for a change that joins nothing (a pure utility). Returns 0 when
# design stated its wiring (even "none"), 1 when it did not.
acceptance_list_wiring() {
    zb_design_load "${1:-}" || return 1
    (( _ZBD_WIRED )) || return 1
    local _w
    for _w in ${_ZBD_WIRING[@]+"${_ZBD_WIRING[@]}"}; do
        [[ "$_w" == /* || "/$_w/" == *"/../"* ]] && continue
        printf '%s\n' "$_w"
    done
    return 0
}

# #2525: the rest of the acceptance-block readers, split by what each does so
# no file passes 500 lines. Same-directory lines, so _runner_contract_lib_closure
# lists them too.
# shellcheck source=./acceptance-run.sh
source "$_ACCEPTANCE_BLOCK_DIR/acceptance-run.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-run.sh"
# shellcheck source=./acceptance-testfiles.sh
source "$_ACCEPTANCE_BLOCK_DIR/acceptance-testfiles.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-testfiles.sh"
# shellcheck source=./acceptance-judge.sh
source "$_ACCEPTANCE_BLOCK_DIR/acceptance-judge.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-judge.sh"
