#!/usr/bin/env bash
# core/output/stage-io-end.sh — stage_io_end, a stage's output phase, and
# capture_stage_io, which does both phases in one call.
#
# Split from stage-io.sh, which sources it, to keep each file under 500 lines
# (ADR-076); moved as it was. Sourced library: inherits the caller's shell
# options and stage-io.sh's globals.

[[ -n "${_ZBUILD_STAGE_IO_END_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_IO_END_LOADED=1

# ─── stage_io_end — #481 output-phase emitter ─────────────────────────────────
# Usage:
#   stage_io_end --stage <id> --kind k --seq <N> --output <s> \
#                [--exit-code N] [--duration-ms N] [--metadata k=v]...
#
# Effects:
#   - computes duration_ms from begin's stash (unless --duration-ms overrides)
#   - emits "── stage-io: <stage> [<kind>] seq=N output STATUS DUR ──\n<output tail>\n── end stage-io: <stage> ──\n"
#   - writes a single merged file record at the reserved seq path
#   - renders gh_comment once with the merged record
#   - emits stage.io.captured event (one per pair)
stage_io_end() {
    local stage="" kind="" seq=""
    local output="__ZBUILD_STAGE_IO_UNSET__"
    local exit_code="" duration_ms=""
    local -a meta_keys=() meta_vals=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --stage)        stage="${2:-}"; shift 2 ;;
            --kind)         kind="${2:-}"; shift 2 ;;
            --seq)          seq="${2:-}"; shift 2 ;;
            --output)       output="${2:-}"; shift 2 ;;
            --exit-code)    exit_code="${2:-}"; shift 2 ;;
            --duration-ms)  duration_ms="${2:-}"; shift 2 ;;
            --metadata)
                local kv="${2:-}"
                if [[ "$kv" != *"="* ]]; then
                    error "stage_io_end: malformed --metadata '$kv'"
                    return 2
                fi
                meta_keys+=("${kv%%=*}"); meta_vals+=("${kv#*=}"); shift 2
                ;;
            *)
                error "stage_io_end: unknown flag '$1'"
                return 2
                ;;
        esac
    done
    [[ -z "$stage" ]] && { error "stage_io_end: --stage required"; return 2; }
    [[ -z "$kind"  ]] && { error "stage_io_end: --kind required";  return 2; }
    [[ -z "$seq"   ]] && { error "stage_io_end: --seq required (call stage_io_begin first)"; return 2; }
    [[ "$output" == "__ZBUILD_STAGE_IO_UNSET__" ]] && \
        { error "stage_io_end: --output required"; return 2; }

    local key="${stage}:${seq}"
    if [[ -z "${_STAGE_IO_PENDING[$key]+x}" ]]; then
        # No matching begin — bad pairing.
        eb_emit_event "stage.io.error" \
            "stage=$stage" "seq=$seq" "kind=$kind" "reason=end_without_begin" \
            2>/dev/null || true
        error "stage_io_end: no matching stage_io_begin for ${stage}:${seq}"
        return 2
    fi

    local input="${_STAGE_IO_PENDING_INPUT[$key]:-}"
    local dests_nl="${_STAGE_IO_PENDING_DESTS[$key]:-}"
    # #682: snapshot the hierarchical seq label before pending unset below.
    # Empty string means "render cardinal seq" (back-compat fallback).
    local seq_label_snap="${_STAGE_IO_PENDING_LABEL[$key]:-}"

    # Merge metadata: begin's stash first, then end's.
    local meta_blob="${_STAGE_IO_PENDING[$key]}"
    local mi
    for (( mi=0; mi<${#meta_keys[@]}; mi++ )); do
        meta_blob+="${meta_keys[$mi]}=${meta_vals[$mi]}"$'\n'
    done

    # Compute duration unless override.
    if [[ -z "$duration_ms" ]]; then
        local start_ms="${_STAGE_IO_START_NS[$key]:-}"
        local now_ms; now_ms="$(_stage_io_now_ms)"
        if [[ -n "$start_ms" && "$start_ms" =~ ^[0-9]+$ && "$now_ms" =~ ^[0-9]+$ ]]; then
            duration_ms=$(( now_ms - start_ms ))
            (( duration_ms < 0 )) && duration_ms=0
        fi
    fi

    # Clean up pending state — finalize is now happening.
    unset '_STAGE_IO_PENDING[$key]'
    unset '_STAGE_IO_PENDING_INPUT[$key]'
    unset '_STAGE_IO_PENDING_KIND[$key]'
    unset '_STAGE_IO_PENDING_DESTS[$key]'
    unset '_STAGE_IO_PENDING_LABEL[$key]'
    unset '_STAGE_IO_START_NS[$key]'

    # If no destinations were configured, nothing more to do.
    if [[ -z "$dests_nl" ]]; then
        return 0
    fi

    # ── Build merged record via jq --arg ────────────────────────────────────
    local ts; TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    local run_id="${ZBUILD_RUN_ID:-}"
    local metadata_json='{}'
    while IFS='=' read -r mk mv; do
        [[ -z "$mk" ]] && continue
        metadata_json="$(printf '%s' "$metadata_json" | \
            jq -c --arg k "$mk" --arg v "$mv" '. + {($k): $v}')" || {
            error "stage_io_end: failed to assemble metadata"
            return 2
        }
    done <<< "$meta_blob"

    # The input and output go to jq through files: as arguments the OS caps
    # them (128 KB each on Linux, 1 MB in all on macOS), and a large prompt's
    # record was lost with "Argument list too long" (#1801, #1944).
    local record _io_in _io_out
    _io_in="$(mktemp "${TMPDIR:-/tmp}/stage-io-in.XXXXXX")" \
        && _io_out="$(mktemp "${TMPDIR:-/tmp}/stage-io-out.XXXXXX")" || {
        rm -f "${_io_in:-}"
        error "stage_io_end: could not make a temp file"
        return 2
    }
    printf '%s' "$input" > "$_io_in"; printf '%s' "$output" > "$_io_out"
    record="$(jq -n \
        --arg schema_version "1" \
        --arg run_id "$run_id" \
        --arg stage "$stage" \
        --arg kind "$kind" \
        --arg seq "$seq" \
        --rawfile input "$_io_in" \
        --rawfile output "$_io_out" \
        --arg exit_code "$exit_code" \
        --arg duration_ms "$duration_ms" \
        --argjson metadata "$metadata_json" \
        --arg ts "$ts" \
        '{
            schema_version: ($schema_version|tonumber),
            run_id: $run_id,
            stage: $stage,
            kind: $kind,
            seq: ($seq|tonumber),
            input: $input,
            output: $output,
            exit_code: (if $exit_code == "" then null else ($exit_code|tonumber) end),
            duration_ms: (if $duration_ms == "" then null else ($duration_ms|tonumber) end),
            metadata: $metadata,
            ts: $ts
        }')" || {
        rm -f "$_io_in" "$_io_out"
        error "stage_io_end: jq assembly failed"
        eb_emit_event "stage.io.error" "stage=$stage" "reason=jq_assembly_failed" 2>/dev/null || true
        return 2
    }
    rm -f "$_io_in" "$_io_out"

    # Validate against locked schema
    if ! printf '%s' "$record" | jq -e \
        'has("schema_version") and .schema_version==1 and has("stage") and has("kind") and (.kind|IN("llm","command","computed","cycle")) and has("input") and has("output") and has("ts")' \
        >/dev/null 2>&1; then
        eb_emit_event "stage.io.error" "stage=$stage" "reason=schema_invalid" 2>/dev/null || true
        return 2
    fi

    local dests_comma
    dests_comma="$(printf '%s' "$dests_nl" | tr '\n' ',' | sed 's/,$//')"

    # Dispatch destinations.
    local dest artifact_path=""
    local IFS_save="$IFS"; IFS=$'\n'
    local -a dests_arr=()
    # shellcheck disable=SC2206
    dests_arr=( $dests_nl )
    IFS="$IFS_save"

    for dest in "${dests_arr[@]}"; do
        [[ -z "$dest" ]] && continue
        case "$dest" in
            file)
                local _p
                _p="$(_stage_io_to_file "$stage" "$seq" "$record")" || return 2
                [[ -z "$artifact_path" ]] && artifact_path="$_p"
                ;;
            stdout)
                # Output-phase banner only (begin already emitted the input
                # section). Uses the same fd-3 convention.
                # #682: pass seq-display label (e.g. "1.2") so output heading
                # matches the input heading. Empty label → cardinal seq.
                _stage_io_stdout_end "$record" "$seq_label_snap" \
                    >&"${ZBUILD_STAGE_IO_FD:-2}" || true
                ;;
            gh_comment)
                _stage_io_to_gh_comment "$record" || true
                ;;
            *)
                error "stage_io_end: unknown destination '$dest'"
                return 2
                ;;
        esac
    done

    eb_emit_event "stage.io.captured" \
        "stage=$stage" "kind=$kind" "seq=$seq" \
        "dest_list=$dests_comma" "artifact_path=${artifact_path:-}" \
        2>/dev/null || true

    return 0
}

# ─── capture_stage_io — chokepoint (now a compat shim over begin+end) ────────
# Usage:
#   capture_stage_io --stage <id> --kind llm|command|computed \
#                    --input <str> --output <str> \
#                    [--exit-code N] [--duration-ms N] \
#                    [--metadata k=v]...
#
# Returns:
#   0 — success (capture written, or no destinations configured: no-op)
#   2 — usage error (missing required flag, unknown --kind, bad --metadata,
#                    schema-invalid built record)
capture_stage_io() {
    if [[ $# -eq 0 ]]; then
        error "capture_stage_io: usage: --stage <id> --kind llm|command|computed --input <s> --output <s> [--exit-code N] [--duration-ms N] [--metadata k=v]..."
        return 2
    fi

    local stage="" kind=""
    local input="__ZBUILD_STAGE_IO_UNSET__"
    local output="__ZBUILD_STAGE_IO_UNSET__"
    local exit_code="" duration_ms=""
    local -a begin_args=() end_args=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --stage)        stage="${2:-}"; shift 2 ;;
            --kind)         kind="${2:-}"; shift 2 ;;
            --input)        input="${2:-}"; shift 2 ;;
            --output)       output="${2:-}"; shift 2 ;;
            --exit-code)    exit_code="${2:-}"; shift 2 ;;
            --duration-ms)  duration_ms="${2:-}"; shift 2 ;;
            --metadata)
                local kv="${2:-}"
                if [[ "$kv" != *"="* ]]; then
                    error "capture_stage_io: malformed --metadata '$kv' (expected key=value)"
                    return 2
                fi
                # Forward to begin so end's merge preserves both halves.
                begin_args+=( --metadata "$kv" )
                shift 2
                ;;
            *)
                error "capture_stage_io: unknown flag '$1'"
                return 2
                ;;
        esac
    done

    # Required-flag validation (own checks so the error messages stay
    # capture_stage_io-prefixed for existing tests).
    if [[ -z "$stage" ]]; then
        error "capture_stage_io: --stage is required"
        return 2
    fi
    if [[ -z "$kind" ]]; then
        error "capture_stage_io: --kind is required"
        return 2
    fi
    case "$kind" in
        llm|command|computed|cycle) : ;;
        *) error "capture_stage_io: unknown --kind '$kind' (valid: llm, command, computed, cycle)"; return 2 ;;
    esac
    if [[ "$input" == "__ZBUILD_STAGE_IO_UNSET__" ]]; then
        error "capture_stage_io: --input is required"
        return 2
    fi
    if [[ "$output" == "__ZBUILD_STAGE_IO_UNSET__" ]]; then
        error "capture_stage_io: --output is required"
        return 2
    fi

    # Shim over begin+end. We MUST NOT capture begin via $(...) — its assoc-array
    # side effects would be lost in the subshell. Instead call directly and
    # read the reserved seq from _STAGE_IO_LAST_SEQ. Suppress stdout so the
    # printed seq doesn't leak to the caller (capture_stage_io has never
    # printed to stdout).
    stage_io_begin --stage "$stage" --kind "$kind" \
        --input "$input" "${begin_args[@]}" >/dev/null || return 2
    local _reserved_seq="$_STAGE_IO_LAST_SEQ"

    [[ -n "$exit_code"   ]] && end_args+=( --exit-code   "$exit_code"   )
    [[ -n "$duration_ms" ]] && end_args+=( --duration-ms "$duration_ms" )

    stage_io_end --stage "$stage" --kind "$kind" --seq "$_reserved_seq" \
        --output "$output" "${end_args[@]}" || return $?

    return 0
}
