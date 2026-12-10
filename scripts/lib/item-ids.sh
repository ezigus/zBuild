#!/usr/bin/env bash
# scripts/lib/item-ids.sh — the rules every id read from an issue or written by
# design keeps (#2462, ADR-070 §1, ADR-069 §1).
#
# An id is its stage's two-letter prefix (#2482, ADR-001: every stage declares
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

# zb_test_tag_ids_v <out> <repo> <prefix> — the ids of stage <prefix> that
# other work tagged in the repository's test folders, as `[<id>]`: a tag is the
# id alone since #2520, so one another piece of work tagged is taken. Read from
# the commit this branch started from — a tag this branch added is its own
# (ADR-069 §11) — or, with none (the default branch itself), from the tree.
# Done once for a repository and kept for the rest of this shell (#2550).
_ZB_TAG_IDS_KEY="" _ZB_TAG_IDS=""
zb_test_tag_ids_v() {
    local -n _zti="$1"; local repo="$2" px="$3" globs="" t base=""
    if [[ "$_ZB_TAG_IDS_KEY" == "$repo|$px" ]]; then _zti="$_ZB_TAG_IDS"; return 0; fi
    _zti=""
    [[ -n "$repo" && -n "$px" ]] && declare -F zb_test_path_globs_v >/dev/null 2>&1 \
        && zb_test_path_globs_v globs "$repo"
    if [[ -n "$globs" ]]; then
        declare -F zbuild_resolve_merge_base_v >/dev/null 2>&1 \
            || source "${BASH_SOURCE[0]%/*}/merge-base.sh" 2>/dev/null || true
        declare -F zbuild_resolve_merge_base_v >/dev/null 2>&1 && zbuild_resolve_merge_base_v base "$repo"
        # read -a: the globs reach git as written, never expanded by the shell.
        local -a pats=() where=(--untracked); read -r -a pats <<< "$globs"
        [[ -n "$base" ]] && where=("$base")
        while IFS= read -r t; do
            t="${t#\[}"; t="${t%\]}"
            [[ -n "$t" && " $_zti " != *" $t "* ]] && _zti+="${_zti:+ }$t"
        done < <(git -C "$repo" grep -h -o -E "\[${px}[A-Z][A-Z0-9]{2,3}-[0-9]+\]" "${where[@]}" -- "${pats[@]}" 2>/dev/null)
    fi
    _ZB_TAG_IDS_KEY="$repo|$px" _ZB_TAG_IDS="$_zti"
    return 0
}

# zb_id_prefixes_check <plugins_root> — every stage (a plugin of kind agent or
# tool) declares `id_prefix:`, two capital letters, its own (#2482, ADR-001):
# the ids a stage writes start with it, so no two stages' ids are the same. Each
# stage without one, with one of another form, or sharing one, is an `error`
# line; rc 1 when there is any. A map stage's elements' prefixes (id_prefixes,
# #2679) are checked with the rest. Read by the shell: no process.
zb_id_prefixes_check() {
    local root="$1" d m kind px rc=0 _ml
    local -a dirs=()
    local -A owner=()
    discover_plugins_into dirs "$root" || return 1
    for d in ${dirs[@]+"${dirs[@]}"}; do
        m="$d/manifest.yaml"
        yaml_get_v kind "$m" kind
        [[ "$kind" == agent || "$kind" == tool ]] || continue
        yaml_get_v px "$m" id_prefix
        if [[ -z "$px" ]]; then
            error "$m declares no id_prefix: — every stage declares its own, two capital letters (ADR-001)"; rc=1
        elif [[ ! "$px" =~ ^[A-Z][A-Z]$ ]]; then
            error "$m: id_prefix '$px' is not two capital letters (ADR-001)"; rc=1
        elif [[ -n "${owner[$px]:-}" ]]; then
            error "id_prefix '$px' is declared by both ${owner[$px]} and $m — each stage has its own (ADR-001)"; rc=1
        else
            owner[$px]="$m"
        fi
        # #2679 R3: a map stage's elements each write under their own prefix
        # (id_prefixes: <element>: <prefix>), checked with every other.
        local _in=0 _el _epx
        while IFS= read -r _ml || [[ -n "$_ml" ]]; do
            if [[ "$_ml" == "id_prefixes:"* ]]; then _in=1; continue; fi
            (( _in )) || continue
            [[ "$_ml" =~ ^[[:space:]] ]] || break
            [[ "$_ml" =~ ^[[:space:]]+\"?([A-Za-z0-9_-]+)\"?:[[:space:]]*\"?([^\"[:space:]]*)\"? ]] || continue
            _el="${BASH_REMATCH[1]}"; _epx="${BASH_REMATCH[2]}"
            if [[ ! "$_epx" =~ ^[A-Z][A-Z]$ ]]; then
                error "$m: the id prefix '$_epx' of $_el is not two capital letters (ADR-001)"; rc=1
            elif [[ -n "${owner[$_epx]:-}" ]]; then
                error "id_prefix '$_epx' is declared by both ${owner[$_epx]} and $m ($_el) — each stage has its own (ADR-001)"; rc=1
            else
                owner[$_epx]="$m ($_el)"
            fi
        done < "$m"
    done
    return "$rc"
}

# zb_id_prefix_v <var> <manifest> — the stage's id_prefix (ADR-001, #2482),
# read by the shell; empty when the manifest declares none.
zb_id_prefix_v() {
    local -n _zip="$1"; local _l _zipk="${3:-id_prefix}"
    _zip=""
    [[ -f "${2:-}" ]] || return 0
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ "$_l" =~ ^${_zipk}:[[:space:]]*([A-Z]+) ]] && { _zip="${BASH_REMATCH[1]}"; return 0; }
    done < "$2"
}

# ─── Finding ids (#2574, ADR-068 §5) ─────────────────────────────────────────
# A finding has an id in the same scheme: its stage's prefix and a code of its
# own (<prefix>FND, or a tag a stage with several checks gives each, such as a
# lens), a dash and a number. Answers named a finding by its place in the list
# ("design finding 2"); the list changes between tries, so an answer could
# attach to another finding. The same finding — the same text — keeps its id;
# a new one takes the number after the highest its code has had, removed ones
# counted, so a removed id never comes back. What each code has given is kept
# beside the stage's outputs, in finding-ids-<code>.json: the stage's own
# record, read and written by the shell (no program, ADR-065 §5); the numbering
# is done in the one jq the writer already runs.

# zb_finding_code_v <var> <manifest> [tag] — the code a stage's findings take:
# its id_prefix and <tag> (FND when none); empty when it declares no prefix.
zb_finding_code_v() {
    local -n _zfc="$1"; local _zfc_p=""
    zb_id_prefix_v _zfc_p "${2:-}"
    _zfc=""; [[ -n "$_zfc_p" ]] && _zfc="$_zfc_p${3:-FND}"
    return 0
}

# zb_findings_reg_v <var> <dir> <code> — the record of the ids <code> has
# given, as JSON text ("{}" when there is none); rc 1 when <dir> or <code> is
# missing or the code is not of the id form.
zb_findings_reg_v() {
    local -n _zfr="$1"; _zfr="{}"
    [[ -n "${2:-}" && "${3:-}" =~ ^[A-Z][A-Z0-9]{2,23}$ ]] || return 1
    [[ -s "$2/finding-ids-$3.json" ]] && { IFS= read -r -d '' _zfr < "$2/finding-ids-$3.json" || true; }
    return 0
}

# zb_findings_reg_put <dir> <code> <json> — keep the record, written whole
# (atomic_write); one that cannot be written leaves the event
# stage.finding_ids.write_failed, and the next numbering starts from the last record
# kept. A record cut short is read as none (fromjson below), never as an error.
zb_findings_reg_put() {
    [[ -n "${1:-}" && "${2:-}" =~ ^[A-Z][A-Z0-9]{2,23}$ && "${3:-}" == "{"* ]] || return 0
    local _zfp_ok=1
    if declare -F atomic_write >/dev/null 2>&1; then
        atomic_write "$1/finding-ids-$2.json" <<< "$3" 2>/dev/null || _zfp_ok=0
    else
        printf '%s\n' "$3" > "$1/finding-ids-$2.json" 2>/dev/null || _zfp_ok=0
    fi
    (( _zfp_ok )) && return 0
    declare -F eb_emit_event >/dev/null 2>&1 && eb_emit_event stage.finding_ids.write_failed "code=$2" "dir=$1" >/dev/null 2>&1
    return 0
}

# The jq that gives each finding of an array its id: zb_fids($reg; $code) takes
# the record as text and gives {out: <findings with .id>, r: <the record>}. A
# text that comes twice in one list takes a new id the second time.
# shellcheck disable=SC2016  # jq text, not shell
# #2590 (ADR-068 §5): a finding's id is made from its text up to " ¶ ": the
# engine's own notes go after it (e.g. issue-acceptance's "answered before"), so
# a note never makes the same finding look new.
_ZB_FINDING_IDS_JQ='def zb_fids($reg; $code):
  (($reg | try fromjson catch {}) | if type == "object" then . else {} end) as $r0
  | reduce .[] as $f ({r: {highest: ($r0.highest // 0), ids: ($r0.ids // {})}, out: [], used: {}};
      (($f | if type == "object" then .text else . end) | tostring | split(" ¶ ")[0]) as $t
      | (.r.ids[$t] // null) as $have
      | if $have != null and (.used[$have] | not) then .out += [$f + {id: $have}] | .used[$have] = true
        else (.r.highest + 1) as $n | "\($code)-\($n)" as $id
          | .r.highest = $n | (if .r.ids[$t] == null then .r.ids[$t] = $id else . end)
          | .out += [$f + {id: $id}] | .used[$id] = true end);'
