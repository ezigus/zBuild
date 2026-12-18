#!/usr/bin/env bash
# scripts/lib/item-ids.sh — the rules every id read from an issue or written by
# design keeps (#2462, ADR-069 §2, ADR-069 §3).
#
# An id is its stage's two-letter prefix (#2482, ADR-054: every stage declares
# its own), then a code of 3 or 4 capital letters or digits that describes its
# item, starting with a letter, a dash, and a number: RQFSTG-1 is a requirement
# about --from-stage, DSFSTG-1 a SPEC about it. Ids were positions (R-1, R-2,
# …): when a list grew, shrank or reordered, every id after the change named a
# different item, and the stages that held the old ids judged the wrong things
# (#1805 run 41582195372). Now an id never moves, a removed one never comes
# back, and a new one takes the number after its code's highest. Two stages'
# ids are never the same: on #1805 run 42293991602 a SPEC took a requirement's
# code, and the rule that kept them apart told design "use GUAR-1" and "GUAR is
# the requirements'" at once. The engine checks the rules; no model judges
# them. Nothing here names a code or a prefix.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_ITEM_IDS_LOADED:-}" ]] && return 0
_ZBUILD_ITEM_IDS_LOADED=1

# Any id's form, with or without a prefix: what is read as an id. SPEC is the
# code of the old design ids (SPEC-1, …): still read everywhere, never written.
_ZB_ID_ANY_RE='^[A-Z][A-Z0-9]{2,5}-[0-9]+$'

# zb_id_prefixes_check — every stage file under the stages root declares
# `id_prefix:`, two capital letters, its own (#2482, ADR-054; ADR-054: a stage
# is its stage file): the ids a stage writes start with it, so no two stages'
# ids are the same. Each stage without one, with one of another form, or sharing one, is an
# `error` line; rc 1 when there is any. Read by the shell: no process.
zb_id_prefixes_check() {
    local root m px rc=0
    local -A owner=()
    declare -F zb_stages_root_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stages-root.sh"
    zb_stages_root_v root
    for m in "$root"/*.yaml; do
        [[ -f "$m" ]] || continue
        zb_id_prefix_v px "$m"
        if [[ -z "$px" ]]; then
            error "$m declares no id_prefix: — every stage declares its own, two capital letters (ADR-054)"; rc=1
        elif [[ ! "$px" =~ ^[A-Z][A-Z]$ ]]; then
            error "$m: id_prefix '$px' is not two capital letters (ADR-054)"; rc=1
        elif [[ -n "${owner[$px]:-}" ]]; then
            error "id_prefix '$px' is declared by both ${owner[$px]} and $m — each stage has its own (ADR-054)"; rc=1
        else
            owner[$px]="$m"
        fi
    done
    return "$rc"
}

# zb_stage_file_v <var> — the stage file of the stage being run (ADR-054):
# the one the engine names (ZBUILD_STAGE_FILE), else the current stage's
# (ZBUILD_CURRENT_STAGE) under the stages root; empty when there is neither.
zb_stage_file_v() {
    local -n _zsfv="$1"; _zsfv="${ZBUILD_STAGE_FILE:-}"
    [[ -n "$_zsfv" && -f "$_zsfv" ]] && return 0
    zb_stage_file_of_v _zsfv "${ZBUILD_CURRENT_STAGE:-}"
}

# zb_stage_file_of_v <var> <stage> — <stage>'s stage file under the stages
# root; empty when the name is no stage name or it has none.
zb_stage_file_of_v() {
    local -n _zsfo="$1"; _zsfo=""
    [[ "${2:-}" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || return 0
    local _zsfo_r="${ZBUILD_STAGES_ROOT:-${BASH_SOURCE[0]%/*}/../../config/stages}/$2.yaml"
    [[ -f "$_zsfo_r" ]] && _zsfo="$_zsfo_r"
    return 0
}

# zb_id_prefix_v <var> <manifest> — the stage's id_prefix (ADR-054, #2482),
# read by the shell; empty when the manifest declares none.
zb_id_prefix_v() {
    local -n _zip="$1"; local _l _zipk="${3:-id_prefix}"
    _zip=""
    [[ -f "${2:-}" ]] || return 0
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ "$_l" =~ ^${_zipk}:[[:space:]]*\"?([A-Z]+) ]] && { _zip="${BASH_REMATCH[1]}"; return 0; }
    done < "$2"
}

# ─── A stage's finding code ──────────────────────────────────────────────────
# Findings are records now (ADR-077); their ids come from the record writer.

# zb_finding_code_v <var> <manifest> [tag] — the code a stage's findings take:
# its id_prefix and <tag> (FND when none); empty when it declares no prefix.
zb_finding_code_v() {
    local -n _zfc="$1"; local _zfc_p=""
    zb_id_prefix_v _zfc_p "${2:-}"
    _zfc=""; [[ -n "$_zfc_p" ]] && _zfc="$_zfc_p${3:-FND}"
    return 0
}
