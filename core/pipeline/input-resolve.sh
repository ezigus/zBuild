#!/usr/bin/env bash
# core/pipeline/input-resolve.sh — the previous-work index (ADR-067, amended).
#
# Every stage gets the latest output of every stage that has run, its own
# included; stages declare no inputs (ADR-067, amended 2026-10-12). The index,
# ${state_dir}/stage-inputs/<stage>.json, lists every output id in the flow whose
# file exists — {"schema_version": 2, "stage": "build", "inputs": {"design":
# "/abs/design.md", "lens_result": ["/a.json", "/b.json"]}} — a `map` producer's
# id listing its members' paths (ADR-067 §1.4).
#
# Sourced library: inherits the caller's pipefail settings; do NOT add set -euo.

[[ -n "${_ZBUILD_INPUT_RESOLVE_LOADED:-}" ]] && return 0
_ZBUILD_INPUT_RESOLVE_LOADED=1

_ZBUILD_IR_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_ZBUILD_IR_ROOT="$(cd "$_ZBUILD_IR_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/manifest-graph.sh
declare -F manifest_graph_get_outputs >/dev/null 2>&1 || \
    source "$_ZBUILD_IR_ROOT/scripts/lib/manifest-graph.sh"
# atomic_write lives in helpers.sh; core/state/atomic.sh only re-exports it.
# shellcheck source=../../scripts/lib/helpers.sh
declare -F atomic_write >/dev/null 2>&1 || \
    source "$_ZBUILD_IR_ROOT/scripts/lib/helpers.sh"
# _verdict_resolve_path is the engine's single path-interpolation helper.
# shellcheck source=./verdict.sh
declare -F _verdict_resolve_path >/dev/null 2>&1 || \
    source "$_ZBUILD_IR_ROOT/core/pipeline/verdict.sh"
# shellcheck source=../plugin-registry/output-paths.sh  # _registry_output_rows_v
declare -F _registry_output_rows_v >/dev/null 2>&1 || \
    source "$_ZBUILD_IR_ROOT/core/plugin-registry/output-paths.sh"
# #2152: the manifest index _inputs_scan_manifests reads from.
# shellcheck source=../plugin-registry/manifest-index.sh
declare -F manifest_index_rows >/dev/null 2>&1 || \
    source "$_ZBUILD_IR_ROOT/core/plugin-registry/manifest-index.sh"
declare -F _inputs_index_memo_read >/dev/null 2>&1 || source "$_ZBUILD_IR_ROOT/core/pipeline/index-memo.sh"

# Bounds (ADR-021). Per-iteration prompt growth caused three consecutive 900s
# max_turns timeouts; the block is capped and LATEST-WINS per stage so it stays
# flat in the number of stages, never in the number of iterations.
# #2124: 8192, matching the largest producer (the test stage caps its own summary
# there and puts the extracted ✗ lines LAST) — at 4096 the cut landed on the
# one part the builder needed.
_ZB_SUMMARY_MAX_BYTES="${ZBUILD_SUMMARY_MAX_BYTES:-8192}"
# #2183: the bound on a stage's declared error output. Smaller than a summary —
# it rides ALONGSIDE one, and ADR-021 records what unbounded prompt growth costs.
_ZB_ERRORS_MAX_BYTES="${ZBUILD_ERRORS_MAX_BYTES:-4096}"

# ─── _inputs_flow_stages ─────────────────────────────────────────────────────
# The resolved flow, one stage per line.
#
# _TPL_STAGES is a bash ARRAY, so it cannot be exported — and the `map:` dispatch
# arm runs a generated standalone script (strategies/common.sh) that sources only
# helpers/event-bus/registry. ZBUILD_INPUTS_FLOW is the scalar the runner exports
# for exactly that arm; it is set only when the flag is on.
_inputs_flow_stages() {
    if declare -p _TPL_STAGES >/dev/null 2>&1 && [[ ${#_TPL_STAGES[@]} -gt 0 ]]; then
        local -a _ifs=(); template_flow_stages_v _ifs
        printf '%s\n' "${_ifs[@]}"
        return 0
    fi
    local s
    for s in ${ZBUILD_INPUTS_FLOW:-}; do printf '%s\n' "$s"; done
}

# _inputs_scan_manifests, _inputs_stage_manifest(_v): the id/role → manifest
# maps, built from the manifest index (core/plugin-registry/manifest-index.sh).

# ─── _inputs_output_paths <stage> <raw_path> <state_dir> ─────────────────────
# The resolved path a stage's declared output resolves to, one line.
_inputs_output_paths() {
    _verdict_resolve_path "$2" "$3"; printf '\n'
}

# _inputs_output_paths_v <var> <stage> <raw_path> <state_dir> — the same paths,
# newline-joined, into <var>, read in this shell: the producer index asks once
# per declared output at every start (#2556, ADR-065: no subshell an output).
_inputs_output_paths_v() {
    local -n _iopv="$1"; shift
    _verdict_resolve_path_v _iopv "$2" "$3"
}

# ─── _inputs_build_producer_index <plugins_root> <state_dir> ─────────────────
# Populates the three globals below, keyed by OUTPUT ID. Legal because ADR-067
# §5 requires each output id to be claimed by exactly one stage per resolved
# flow (OUTPUT_DUP), which is the whole reason a consumer need not name a stage.
declare -gA _IR_PRODUCER=()   # output_id → producing stage
declare -gA _IR_PATHS=()      # output_id → newline-joined resolved paths
declare -ga _IR_ORDER=()      # the output ids, nearest stage first: the index's order (ADR-067)
declare -gA _IR_FORMAT=()                   # output_id → the producer's declared format (#1895)
declare -gA _IR_TYPE=()                     # output_id → the producer's declared type (stage-output.json@1 …)
declare -gA _IR_RECOUT=()                  # output_id → 1: a records file (the one output file of a stage that creates records, #2754)
_IR_RECORDS=""                              # the last index's records files, a path a line (audit B: F29)
_IR_INPUT_PATHS=""                          # the last index's inputs, a path a line (audit D2/D3)
# The in-shell memo's key; index-memo.sh keeps the index for the shells after it.
_IR_INDEX_KEY=""
_IR_READERS="" _IR_READERS_TSV=""      # each flow stage's reader by kind: kind=path lines, and kind<TAB>path lines
# _inputs_template_flow <template> — its flow's stages, each then a space,
# found in the main checkout as the run's own template was (never a file on the
# work branch), loaded in a subshell so the run's own template stays; nothing when it cannot
# be found (the done rule then says the run's stages cannot be read).
_IR_BUILT_TPL=""
_inputs_template_flow() {
    ( unset _TPL_STAGES
      declare -F resolve_template_file >/dev/null 2>&1 || source "$_ZBUILD_IR_ROOT/core/pipeline/template-resolver.sh" 2>/dev/null || exit 1
      _itf="$(resolve_template_file "$1" "${ZBUILD_MAIN_REPO_ROOT:-$PWD}" 2>/dev/null)" && load_template "$_itf" >/dev/null 2>&1 || {
          printf 'input-resolve: the template that built the change (%s) cannot be found\n' "$1" >&2; exit 1; }
      _itf_s=(); template_flow_stages_v _itf_s; printf '%s ' "${_itf_s[@]}" )
}
_inputs_build_producer_index() {
    local plugins_root="$1" state_dir="$2"
    local flow="" key s
    # _inputs_flow_stages' list, each stage then a space, joined by the shell:
    # this runs before the memo check on every call (ADR-065 §5).
    if declare -p _TPL_STAGES >/dev/null 2>&1 && [[ ${#_TPL_STAGES[@]} -gt 0 ]]; then
        local -a _ibp=(); template_flow_stages_v _ibp
        for s in "${_ibp[@]}"; do flow+="$s "; done
    else
        for s in ${ZBUILD_INPUTS_FLOW:-}; do flow+="$s "; done
    fi
    # #2680: a delivery run reads the records of the run that built the change:
    # that run's template's stages first, then its own (one subshell a template).
    if [[ -n "${ZBUILD_RECORDS_TEMPLATE:-}" ]]; then
        [[ "${_IR_BUILT_TPL%%|*}" == "$ZBUILD_RECORDS_TEMPLATE" ]] \
            || _IR_BUILT_TPL="$ZBUILD_RECORDS_TEMPLATE|$(_inputs_template_flow "$ZBUILD_RECORDS_TEMPLATE")"
        local _ibf="${_IR_BUILT_TPL#*|}"
        for s in $flow; do [[ " $_ibf" == *" $s "* ]] || _ibf+="$s "; done
        flow="$_ibf"
    fi
    # The stage files are read too (ADR-054): another stages folder, another index.
    key="${plugins_root}|${ZBUILD_STAGES_ROOT:-}|${state_dir}|${flow}|${ZBUILD_RUN_ID:-}"
    [[ "$key" == "$_IR_INDEX_KEY" ]] && return 0
    _IR_INDEX_KEY="$key"
    _inputs_index_memo_read "$key" "$state_dir" "$plugins_root" && return 0
    _IR_PRODUCER=(); _IR_PATHS=(); _IR_ORDER=(); _IR_FORMAT=(); _IR_TYPE=(); _IR_RECOUT=(); _IR_READERS=""; _IR_READERS_TSV=""
    declare -F zb_manifest_records_reader_v >/dev/null 2>&1 || source "$_ZBUILD_IR_ROOT/scripts/lib/manifest-records.sh"
    local stage manifest out_id out_path paths _rrel _rcr _rk _rp
    while IFS= read -r stage; do
        [[ -z "$stage" ]] && continue
        _inputs_stage_manifest_v manifest "$stage" "$plugins_root" 2>/dev/null || true
        [[ -n "$manifest" ]] || continue
        # Its readers — of its records, keyed by each kind it creates but the
        # shared finding, and of its results, keyed by each name it provides —
        # handed on by the dispatch (decided with the user 2026-12-07; ADR-077).
        # The first stage to declare a key keeps it.
        _rrel=""; zb_manifest_readers_v _rrel "$manifest" "$plugins_root"
        while read -r _rcr _rk _rp; do
            [[ -n "$_rk" && $'\n'"$_IR_READERS" != *$'\n'"$_rk="* ]] || continue
            _IR_READERS_TSV+="$_rk"$'\t'"$_rp"$'\n'
            _IR_READERS+="${_IR_READERS:+$'\n'}$_rk=$_rp"
        done <<< "$_rrel"
        # Each output's declared format and type, in one read in this shell
        # (no process): the index lists the records files by type, never by
        # a file name.
        local -A _fmts=() _typs=(); local _orow="" _oi _op _ot _orq _opr _ofm _ocr=""; local -a _sids=()
        # #2754: its one output file holds records when it creates a kind.
        zb_manifest_records_v _ocr "$manifest" creates 2>/dev/null || _ocr=""
        _registry_output_rows_v _orow "$manifest" 2>/dev/null || _orow=""
        while IFS=$'\x1f' read -r _oi _op _ot _orq _opr _ofm; do
            [[ -n "$_oi" ]] && { _typs[$_oi]="$_ot"; _fmts[$_oi]="$_ofm"; }
        done <<< "$_orow"
        # The same rows give each output's id and path: no second read.
        while IFS=$'\x1f' read -r out_id out_path _; do
            [[ -z "$out_id" || -z "$out_path" ]] && continue
            # First producer wins; a second is an OUTPUT_DUP the validator owns.
            [[ -n "${_IR_PRODUCER[$out_id]:-}" ]] && continue
            _inputs_output_paths_v paths "$stage" "$out_path" "$state_dir"
            _IR_PRODUCER["$out_id"]="$stage"
            _sids+=("$out_id")
            _IR_PATHS["$out_id"]="$paths"
            # #1895: the producer DECLARES how its artifact is checked. Captured
            # here because the producer index is the only place that already
            # knows which manifest owns this id — all of a manifest's formats in
            # one read (_registry_output_rows_v), not one read per output.
            _IR_FORMAT["$out_id"]="${_fmts[$out_id]:-}"
            _IR_TYPE["$out_id"]="${_typs[$out_id]:-}"
            [[ -n "$_ocr" && "${_typs[$out_id]:-}" == stage-output.json@1 ]] && _IR_RECOUT["$out_id"]=1
        done <<< "$_orow"
        # Nearest stage first: a reader's first match is the latest word.
        _IR_ORDER=(${_sids[@]+"${_sids[@]}"} ${_IR_ORDER[@]+"${_IR_ORDER[@]}"})
    done <<< "${flow// /$'\n'}"
    _inputs_index_memo_write "$key" "$state_dir"
}

# ─── _inputs_resolve_stage <stage> <plugins_root> <state_dir> [manifest] ─────
# PUBLIC ENTRY. Writes the index of every stage's latest output — every output
# id in the flow whose file is there, the stage's own included, nearest stage
# first (a reader's first match is the latest stage's) — and echoes its path.
# A map producer's id lists the members that are there.
#
# Only the latest output is listed: the live file, whichever try or run wrote
# it (ADR-067 §1). A file that is there but unusable (#1894: empty, or JSON
# that does not parse) is left out and the omission is announced, so a reader
# sees it exactly as it sees an absent one.
_inputs_resolve_stage() { local _irs; _inputs_resolve_stage_v _irs "$@" || return 1; printf '%s\n' "$_irs"; }
# _inputs_resolve_stage_v <var> <stage> <plugins_root> <state_dir> — the same,
# the index's path into <var>: written in the dispatching shell.
_inputs_resolve_stage_v() {
    local -n _irso="$1"; shift
    _irso=""; _IR_RECORDS=""; _IR_INPUT_PATHS=""
    local stage="$1" plugins_root="$2" state_dir="$3"
    # The stage id is interpolated into a filesystem path: a value with '/' or
    # '..' must never traverse.
    [[ "$stage" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]] || return 1
    [[ -n "$state_dir" ]] || return 1

    _inputs_build_producer_index "$plugins_root" "$state_dir"

    local id paths line tsv="" joined recs=""
    for id in ${_IR_ORDER[@]+"${_IR_ORDER[@]}"}; do
        paths="${_IR_PATHS[$id]}"
        joined=""
        while IFS= read -r line; do
            # #2519: an empty file is empty — an errors log nothing failed into —
            # and is left out without a word; only a broken one is announced.
            # A records file is listed even when empty or damaged: its reader
            # stops the stage naming it, never reads it as no records (audit B).
            [[ -n "$line" && -e "$line" && -n "${_IR_RECOUT[$id]:-}" ]] && ! _inputs_verdict_only "$line" && recs+="${line}"$'\n'
            [[ -n "$line" && -s "$line" ]] || continue
            if _inputs_damaged "$line" "$id" "$state_dir/runtime/form-ok"; then
                if declare -F eb_emit_event >/dev/null 2>&1; then
                    eb_emit_event "stage.input.degraded" \
                        "stage=$stage" "input=$id" "reason=damaged" \
                        "format=$(_inputs_format_for "$line" "$id")" "path=$line" 2>/dev/null || true
                fi
                continue
            fi
            joined+="${line}"$'\x1f'
        done <<< "$paths"
        [[ -n "$joined" ]] || continue
        tsv+="${id}"$'\t'"S"$'\t'"${joined%%$'\x1f'*}"$'\n'
    done

    # Each flow stage's reader of its records, keyed by kind (built with the
    # producer index above, once a run: _IR_READERS_TSV, _IR_READERS).
    local rd="${_IR_READERS_TSV:-}"

    local index="${state_dir}/stage-inputs/${stage}.json"
    mkdir -p "${state_dir}/stage-inputs" 2>/dev/null || return 1
    # Built into a variable first: piping jq straight into atomic_write would let
    # a jq failure write a zero-byte index and still return 0.
    local json
    json="$(jq -nR --arg stage "$stage" --arg rd "$rd" --arg recs "$recs" '
        {schema_version: 2, stage: $stage,
         records: ($recs | split("\n") | map(select(length > 0))),
         readers: ($rd | split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: .[1]}) | from_entries),
         inputs: ([inputs | select(length > 0) | split("\t")
                   | {key: .[0],
                      value: (if .[1] == "A"
                              then (.[2] | split("\u001f") | map(select(length > 0)))
                              else .[2] end)}]
                  | from_entries)}' 2>/dev/null <<< "${tsv%$'\n'}")"
    [[ -n "$json" ]] || return 1
    atomic_write "$index" <<< "$json" || return 1
    _IR_RECORDS="${recs%$'\n'}"
    # The inputs' paths, a line each, in the index's order: a stage's search
    # lists them with no process (audit D2/D3, ADR-065).
    local _irl _irp; _IR_INPUT_PATHS=""
    while IFS=$'\t' read -r _ _ _irl; do
        while [[ -n "$_irl" ]]; do
            _irp="${_irl%%$'\x1f'*}"; [[ -n "$_irp" ]] && _IR_INPUT_PATHS+="$_irp"$'\n'
            [[ "$_irl" == *$'\x1f'* ]] && _irl="${_irl#*$'\x1f'}" || _irl=""
        done
    done <<< "${tsv%$'\n'}"
    _IR_INPUT_PATHS="${_IR_INPUT_PATHS%$'\n'}"
    _irso="$index"
}

# _inputs_stage_env <stage> <plugins_root> <state_dir> — what the dispatch
# hands a stage of its inputs, set in this shell: ZBUILD_STAGE_INPUTS (the
# index), ZBUILD_STAGE_READERS (each kind's reader) and ZBUILD_STAGE_RECORDS
# (the index's records files, a path a line) and ZBUILD_STAGE_INPUT_PATHS (its
# inputs, a path a line). The dispatch and tests call it alike. rc 1, all
# empty, when the index cannot be written.
# shellcheck disable=SC2034  # set for the caller's dispatch, which exports them
_inputs_stage_env() {
    ZBUILD_STAGE_INPUTS="" ZBUILD_STAGE_READERS="" ZBUILD_STAGE_RECORDS="" ZBUILD_STAGE_INPUT_PATHS=""
    _inputs_resolve_stage_v ZBUILD_STAGE_INPUTS "$@" || return 1
    ZBUILD_STAGE_READERS="${_IR_READERS:-}" ZBUILD_STAGE_RECORDS="${_IR_RECORDS:-}" ZBUILD_STAGE_INPUT_PATHS="${_IR_INPUT_PATHS:-}"
}

# ─── _inputs_render_violations <header> <fix_text> <violation...> ────────────
# The shared render-all-at-once renderer. Each violation is "stage|CODE|id|msg".
# Extracted from _runner_validate_startup_preflight (#1318) so the pre-dispatch
# presence check below is not a third aggregation loop; that function now
# delegates here and its output is unchanged.
_inputs_render_violations() {
    local header="$1" fix="$2"; shift 2
    {
        printf '\n'
        printf '⚠ %s\n\n' "$header"
        local v vs vc vid vmsg
        for v in "$@"; do
            IFS='|' read -r vs vc vid vmsg <<< "$v"
            printf '  %s: %s (id=%s)\n    %s\n\n' "$vs" "$vc" "$vid" "$vmsg"
        done
        [[ -n "$fix" ]] && printf '%s\n' "$fix"
    } >&2
}

# ─── _inputs_format_for <path> [output_id] ───────────────────────────────────
# The artifact's FORMAT — what kind of check applies — as distinct from its
# type, which is what artifact it is. #1895 splits those into two declared
# fields; until it lands the format is inferred from the extension, which is why
# this is one function rather than an inline test: when `format:` becomes a
# declared field there is exactly one site to change.
_inputs_format_for() { local _iff; _inputs_format_for_v _iff "${1-}" "${2-}"; printf '%s' "$_iff"; }
_inputs_format_for_v() {
    local _iffv="$1" pth="${2-}" in_id="${3-}"
    # #1895: the producer's DECLARED format wins. The extension fallback below is
    # what #1826 shipped as an interim and is kept only for an artifact whose
    # producer declares none — it guesses, and a name not ending in a recognised
    # extension would silently get no check at all, which is why the field exists.
    if [[ -n "$in_id" && -n "${_IR_FORMAT[$in_id]:-}" ]]; then
        printf -v "$_iffv" '%s' "${_IR_FORMAT[$in_id]}"
        return 0
    fi
    case "${pth##*.}" in
        json)      printf -v "$_iffv" json ;;
        md)        printf -v "$_iffv" markdown ;;
        patch|diff) printf -v "$_iffv" patch ;;
        *)         printf -v "$_iffv" text ;;
    esac
}

# ─── _inputs_damaged <path> [output_id] [mark_dir] ───────────────────────────
# rc 0 when the artifact is present but UNUSABLE (#1894). Damage is judged by
# FORM, never by meaning — a syntactically valid file whose contents are wrong
# stays the consumer's business.
#
#   json       : `jq empty` rejects it -> damaged (truncated / partial write)
#
# An EMPTY file is not damaged (#2519): the engine empties a stage's errors log
# and writes to it only on a failure, and an output a stage must write is
# refused empty when the stage ends (#1803). The resolver leaves it out.
#
# With <mark_dir>, JSON is parsed once per change (ADR-065 §5): a passing check
# leaves a mark made BEFORE its read; while the mark is strictly newer than the
# file, nothing has written it since. A failed check removes its mark.
#
# An ABSENT file is not damaged; absence is the caller's separate case, and
# conflating them is what #1894 opened with.
_inputs_damaged() {
    local pth="${1-}" in_id="${2-}" marks="${3-}"
    [[ -s "$pth" ]] || return 1
    local mark="" key fmt
    _inputs_format_for_v fmt "$pth" "$in_id"; [[ "$fmt" == json ]] || return 1
    if [[ -n "$marks" ]]; then
        key="${pth//%/%25}"; key="${key//\//%2F}"
        if (( ${#key} <= 240 )); then
            mark="$marks/$key"
            [[ "$mark" -nt "$pth" ]] && return 1
            { [[ -d "$marks" ]] || mkdir -p "$marks"; : > "$mark"; } 2>/dev/null || mark=""
        fi
    fi
    jq empty "$pth" >/dev/null 2>&1 && return 1
    [[ -z "$mark" ]] || rm -f "$mark"
    return 0
}

# ─── _summaries_stage_summary_path <stage> <plugins_root> <state_dir> ────────
# The resolved path of the ONE output <stage> marks `summary: true`, or empty.
_summaries_stage_summary_path() {
    local stage="$1" plugins_root="$2" state_dir="$3"
    local manifest rec out_id
    _inputs_stage_manifest_v manifest "$stage" "$plugins_root" 2>/dev/null || true
    [[ -n "$manifest" && -f "$manifest" ]] || return 0
    while IFS= read -r rec; do
        [[ -z "$rec" ]] && continue
        out_id="${rec%%|*}"
        [[ -n "$out_id" ]] || continue
        [[ "$(manifest_graph_output_summary "$manifest" "$out_id")" == "true" ]] || continue
        _inputs_output_paths "$stage" "${rec##*|}" "$state_dir"
        return 0
    done < <(manifest_graph_get_outputs "$manifest")
}

# ─── _summaries_collect <state_file> <plugins_root> ──────────────────────────
# One `stage|verdict|path` line per completed stage whose declared summary is
# present and non-empty, in completion order (the key order of .stage_statuses).
# Every stage is listed, the asking stage and aggregated members included: each
# stage's latest output reaches every later stage (ADR-067 §1).
_summaries_collect() {
    local state_file="$1" plugins_root="$2"
    local state_dir; zb_dirname_v state_dir "$state_file"
    local stage path verdict _sc_all _sc_p
    while IFS= read -r stage; do
        [[ -z "$stage" ]] && continue
        # #2480: a map group's summary is one file a member; it counts when
        # any member wrote one, not only the first. Its members are the stages
        # it lists, each with its own stage file (ADR-021 §1).
        path=""; _sc_all=""
        local _sc_e="_TPL_MAP_ELEMENTS_${stage//-/_}" _sc_s; local -a _sc_el=("$stage")
        [[ -n "${!_sc_e:-}" ]] && IFS=, read -r -a _sc_el <<< "${!_sc_e}"
        for _sc_s in "${_sc_el[@]}"; do
            _sc_all+="$(_summaries_stage_summary_path "$_sc_s" "$plugins_root" "$state_dir")"$'\n'
        done
        while IFS= read -r _sc_p; do
            [[ -n "$_sc_p" && -s "$_sc_p" ]] && { path="$_sc_p"; break; }
        done <<< "$_sc_all"
        [[ -n "$path" ]] || continue
        verdict="$(jq -r --arg s "$stage" '.stage_verdicts[$s] // "unknown"' "$state_file" 2>/dev/null || echo unknown)"
        printf '%s|%s|%s\n' "$stage" "$verdict" "$path"
    done < <(jq -r '(.stage_statuses // {}) | keys_unsorted[]' "$state_file" 2>/dev/null || true)
}

# _summaries_result_path <stage> <plugins_root> <state_dir> — the stage's
# primary (v2 result) file, resolved, when it exists; else "".
_summaries_result_path() {
    local stage="$1" plugins_root="$2" state_dir="$3" manifest raw res
    _inputs_stage_manifest_v manifest "$stage" "$plugins_root" 2>/dev/null || true
    [[ -n "$manifest" ]] || return 0
    _verdict_primary_output_path_v raw "$manifest" 2>/dev/null || true
    [[ -n "$raw" ]] || return 0
    _verdict_resolve_path_v res "$raw" "$state_dir"
    [[ "$res" == *.json && -s "$res" ]] && printf '%s' "$res"
    return 0
}

# ─── _summaries_stage_errors_path <stage> <plugins_root> <state_dir> ───────
# The resolved path of the output this stage declares as its ERROR CHANNEL
# (`errors: true`), or "" (#2183). A stage writes whatever error output it has
# — a subprocess's stderr, a tool's diagnostic — and the engine carries it. The
# engine classifies nothing: it does not parse, match or interpret the content,
# because error shapes are unbounded and a parser would only ever cover the
# ones we have already seen.
#
# #1841 run 35802918016: the test stage told every downstream stage
# "expected: 0, got: 1" while the nested runner's own stderr — the thing that
# said WHY — was written to a file and dropped. Six model calls went into
# rediscovering it.
_summaries_stage_errors_path() {
    local stage="$1" plugins_root="$2" state_dir="$3" manifest raw resolved
    _inputs_stage_manifest_v manifest "$stage" "$plugins_root" 2>/dev/null || true
    [[ -n "$manifest" && -f "$manifest" ]] || return 0
    # Review #2184: the entry is flushed at its BOUNDARY, so `errors: true` may
    # sit before or after `path:` — both are valid YAML, and an order-dependent
    # reader would silently skip the channel for a manifest that wrote them the
    # other way round.
    raw="$(awk '
        function flush() {
            if (want && cur != "") { print cur; found = 1 }
            cur = ""; want = 0
        }
        /^outputs:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[a-zA-Z_]/  { flush(); in_block = 0 }
        in_block && found        { next }
        in_block && /^[[:space:]]*-[[:space:]]/ { flush() }
        in_block && /^[[:space:]]+path:[[:space:]]*/ {
            line = $0
            sub(/^[[:space:]]+path:[[:space:]]*/, "", line)
            sub(/[[:space:]]*#.*/, "", line)
            gsub(/^["'"'"']|["'"'"']$/, "", line)
            cur = line; next
        }
        in_block && /^[[:space:]]+errors:[[:space:]]*true[[:space:]]*$/ { want = 1; next }
        END { flush() }
    ' "$manifest" 2>/dev/null || true)"
    [[ -n "$raw" ]] || return 0
    _verdict_resolve_path_v resolved "$raw" "$state_dir"
    [[ -s "$resolved" ]] && printf '%s' "$resolved"
    return 0
}


# ─── stage_declares_repo_writes <manifest> ──────────────────────────────────
# rc 0 when the manifest declares capabilities.writes_repository: true — the
# one fact (#2174) that says a stage may change the repository, and therefore
# may be asked to fix something. Its own reader, not yaml_get: route.sh calls it
# where the registry is not necessarily loaded. Same rule as
# _wb_declares_repo_writes (core/pipeline/write-boundary-repo.sh) — keep the two
# in step; they are separate only because neither file may source the other.
stage_declares_repo_writes() {
    local mf="${1:-}"
    [[ -n "$mf" && -f "$mf" ]] || return 1
    awk '
        /^[^[:space:]#]/ { inblk = ($0 ~ /^capabilities:[[:space:]]*(#.*)?$/); next }
        inblk && /^[[:space:]]+writes_repository:[[:space:]]*true[[:space:]]*(#.*)?$/ { found = 1 }
        END { exit(found ? 0 : 1) }' "$mf" 2>/dev/null
}


# ─── stage_summaries_count <state_file> [plugins_root] ───────────────────────
# "<stages> <failing>": how many stage summaries the next prompt carries, and
# how many of those stages failed. The cycle banner prints it (#2124).
stage_summaries_count() {
    local state_file="${1:-}" plugins_root="${2:-${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_IR_ROOT/plugins}}"
    local n=0 r=0 rec verdict
    if [[ -n "$state_file" && -s "$state_file" ]]; then
        while IFS= read -r rec; do
            [[ -n "$rec" ]] || continue
            IFS='|' read -r _ verdict _ <<< "$rec"
            n=$((n + 1))
            case "$verdict" in fail|failed) r=$((r + 1)) ;; esac
        done < <(_summaries_collect "$state_file" "$plugins_root")
    fi
    printf '%s %s' "$n" "$r"
}
