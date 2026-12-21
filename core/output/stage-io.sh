#!/usr/bin/env bash
# core/output/stage-io.sh — ADR-015 v1 stage-io capture chokepoint (issue #438)
# All stage I/O artifacts (LLM prompt/response, computed outputs) flow through
# capture_stage_io and are persisted under
# ${ZBUILD_STATE_DIR:-$HOME/.zbuild/state}/artifacts/stage-io/<stage>-<seq>.json
# when the template's stage declares io.destinations. When no destinations
# are configured, this is a hot-path no-op (zero I/O, zero events).
#
# v1 scope: --kind=llm only (router call-site). command/computed deferred to
# downstream issues. Recognized destinations: file (functional), stdout and
# gh_comment (stubs — log "deferred to #440", return 0).
#
# Sourced library: inherits caller's pipefail settings; do not add
# set -euo pipefail at file scope (would mutate caller options).

[[ -n "${_ZBUILD_STAGE_IO_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_IO_LOADED=1

# ── #481: per-process begin/end pairing state ─────────────────────────────────
# Bash 5+ associative arrays. zBuild already enforces Bash 5.3 (scripts/lib/compat.sh).
# Keyed by "<stage>:<seq>" so multiple in-flight captures (per stage) can coexist.
declare -gA _STAGE_IO_START_NS
declare -gA _STAGE_IO_PENDING        # holds the begin-time metadata JSON keyed by stage:seq
declare -gA _STAGE_IO_PENDING_INPUT  # holds the begin-time input by stage:seq
declare -gA _STAGE_IO_PENDING_KIND   # holds the begin-time kind by stage:seq
declare -gA _STAGE_IO_PENDING_DESTS  # holds the begin-time dests by stage:seq
declare -gA _STAGE_IO_PENDING_LABEL  # #682: holds the begin-time seq label (e.g. "1.2") by stage:seq
_STAGE_IO_LAST_SEQ=""

_STAGE_IO_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_ZBUILD_ROOT_FOR_STAGE_IO="$(cd "$_STAGE_IO_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$_ZBUILD_ROOT_FOR_STAGE_IO/scripts/lib/helpers.sh"
# shellcheck source=./stage-colors.sh
source "$_ZBUILD_ROOT_FOR_STAGE_IO/core/output/stage-colors.sh"
# shellcheck source=../event-bus/event-bus.sh
source "$_ZBUILD_ROOT_FOR_STAGE_IO/core/event-bus/event-bus.sh"
# shellcheck source=../pipeline/template.sh
source "$_ZBUILD_ROOT_FOR_STAGE_IO/core/pipeline/template.sh"
# shellcheck source=../redaction/scope-redaction.sh
source "$_ZBUILD_ROOT_FOR_STAGE_IO/core/redaction/scope-redaction.sh"
# shellcheck source=../../scripts/lib/artifact-render.sh
source "$_ZBUILD_ROOT_FOR_STAGE_IO/scripts/lib/artifact-render.sh"

# ─── _stage_io_validate_fd — refuse 0/1 and require an open fd ────────────────
# #491 §v4: the banner fd MUST NOT collide with stdin (0) or the action's
# stdout (1). Routing the banner to fd 1 would interleave it with $() captures
# and corrupt downstream parsing; routing to fd 0 is nonsensical. Default is
# fd 2 (stderr), which the chokepoint's caller-level redirect already targets.
# Called once at module load time so the failure shows up at source-time, not
# at the moment a stage tries to emit a banner.
_stage_io_validate_fd() {
    local fd="${ZBUILD_STAGE_IO_FD:-2}"
    if [[ ! "$fd" =~ ^[0-9]+$ ]]; then
        error "ZBUILD_STAGE_IO_FD must be a non-negative integer; got '$fd'"
        return 2
    fi
    if [[ "$fd" == "0" || "$fd" == "1" ]]; then
        error "ZBUILD_STAGE_IO_FD=$fd is forbidden (0=stdin, 1=stdout would collide with action capture); use fd 2 (default) or a dedicated >=3 fd"
        return 2
    fi
    # Verify the fd is actually open in the caller's shell. `>&"$fd"` succeeds
    # only if fd is open for write. Defensive guard wrapped in a subshell so a
    # closed fd error doesn't leak to the caller's terminal.
    #
    # #586: relaxed from hard `error → return 2` to warn-once + fall back to
    # fd 2 (stderr). The production runner (core/pipeline/runner.sh:869)
    # opens fd 3 before any plugin spawn, so this branch should never fire
    # in normal pipeline operation; if it does fire, we emit a structured
    # `stage_io.fd_fallback` event so the fallback is grep-able in
    # events.jsonl (suppressed under ZBUILD_TEST_MODE=1 to keep the test
    # event stream clean).
    if ! ( : >&"$fd" ) 2>/dev/null; then
        if [[ -z "${_STAGE_IO_FD_FALLBACK_WARNED:-}" ]]; then
            warn "ZBUILD_STAGE_IO_FD=$fd not open for write; falling back to fd 2 (stderr)"
            _STAGE_IO_FD_FALLBACK_WARNED=1
            if [[ "${ZBUILD_TEST_MODE:-}" != "1" ]]; then
                eb_emit_event "stage_io.fd_fallback" \
                    "requested_fd=$fd" \
                    "actual_fd=2" \
                    "pid=$$" 2>/dev/null || true
            fi
        fi
        export ZBUILD_STAGE_IO_FD=2
    fi
    return 0
}

# Run validation exactly once per process at module load. The outer guard at
# the top of this file (`_ZBUILD_STAGE_IO_LOADED`) ensures we don't re-validate
# on re-source. Failure here aborts the source via `return 2` so the caller
# sees an immediate, actionable error instead of a silently swallowed banner.
_stage_io_validate_fd || return $?

# ─── _stage_io_now_ms — millisecond clock with override hook ──────────────────
# Used by stage_io_begin/_end for deterministic golden snapshots.
# When ZBUILD_STAGE_IO_NOW_MS_OVERRIDE is set, returns its value verbatim
# (single test-injected timestamp). Otherwise reads $EPOCHREALTIME (Bash 5+).
_stage_io_now_ms() {
    if [[ -n "${ZBUILD_STAGE_IO_NOW_MS_OVERRIDE:-}" ]]; then
        printf '%s' "$ZBUILD_STAGE_IO_NOW_MS_OVERRIDE"
        return 0
    fi
    local us="${EPOCHREALTIME/./}"
    # us is microseconds when EPOCHREALTIME is "<sec>.<usec>"
    printf '%s' $(( 10#${us} / 1000 ))
}

# ─── _stage_io_now_short — HH:MM:SS UTC clock for banner heading (#492) ──────
# Used by _stage_io_stdout_begin/_end to right-align a wall-time stamp on the
# banner heading. Honors ZBUILD_STAGE_IO_NOW_MS_OVERRIDE so goldens / visual
# determinism tests can pin the timestamp. macOS BSD `date -r <sec>` and GNU
# `date -d @<sec>` differ — we use `-r` first (BSD/macOS) with a GNU fallback.
_stage_io_now_short() {
    local sec
    if [[ -n "${ZBUILD_STAGE_IO_NOW_MS_OVERRIDE:-}" ]]; then
        sec=$(( ZBUILD_STAGE_IO_NOW_MS_OVERRIDE / 1000 ))
    else
        sec=${EPOCHSECONDS:-$(date -u +%s)}
    fi
    # BSD date (macOS): `date -u -r <sec>`. GNU date: `date -u -d @<sec>`.
    # Try BSD form first; fall back to GNU; final fallback is current time.
    local out
    # The shell's clock, in UTC (ADR-065 §5); the date forms stay as the fallback.
    TZ=UTC printf -v out '%(%H:%M:%S UTC)T' "$sec" 2>/dev/null && [[ -n "$out" ]] && { printf '%s' "$out"; return 0; }
    out="$(date -u -r "$sec" +'%H:%M:%S UTC' 2>/dev/null \
        || date -u -d "@$sec" +'%H:%M:%S UTC' 2>/dev/null \
        || date -u +'%H:%M:%S UTC')"
    printf '%s' "$out"
}

# ─── _stage_io_orphan_finalizer — EXIT trap helper for unpaired begins ────────
# Walks any keys still in _STAGE_IO_PENDING and emits a stage.io.error with
# reason=output_never_emitted, plus a partial file record at the reserved seq.
# Best-effort: failures are swallowed (already on the exit path).
_stage_io_orphan_finalizer() {
    local key stage seq kind input
    for key in "${!_STAGE_IO_PENDING[@]}"; do
        stage="${key%%:*}"
        seq="${key##*:}"
        kind="${_STAGE_IO_PENDING_KIND[$key]:-llm}"
        input="${_STAGE_IO_PENDING_INPUT[$key]:-}"
        eb_emit_event "stage.io.error" \
            "stage=$stage" "seq=$seq" "kind=$kind" \
            "reason=output_never_emitted" 2>/dev/null || true
        # #833: kind=cycle is fd-2-only chrome and must NEVER touch the
        # filesystem (SPEC-5 "NEVER file"). An orphaned cycle begin (e.g. the
        # cycle aborted between the INPUT begin and OUTPUT end) still gets the
        # diagnostic event above, but no .partial.json artifact. This branch
        # matters now that the runner's MAIN process sources stage-io (#833) —
        # the orphan finalizer is armed for all kinds there, not just plugin
        # subshells.
        if [[ "$kind" == "cycle" ]]; then
            continue
        fi
        # Best-effort partial record so the operator can still inspect the input.
        local state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
        local io_dir="$state_dir/artifacts/stage-io"
        mkdir -p "$io_dir" 2>/dev/null || continue
        local path="$io_dir/${stage}-${seq}.partial.json"
        local ts; TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
        local rec _in_f
        # The input goes to jq through a file: as an argument the OS caps it
        # (128 KB on Linux) and the record is lost (#1801, #1944).
        _in_f="$(mktemp "${TMPDIR:-/tmp}/stage-io-in.XXXXXX")" || continue
        printf '%s' "$input" > "$_in_f"
        rec="$(jq -n \
            --arg stage "$stage" --arg kind "$kind" --arg seq "$seq" \
            --rawfile input "$_in_f" --arg ts "$ts" \
            '{schema_version:1, stage:$stage, kind:$kind, seq:($seq|tonumber),
              input:$input, output:"", exit_code:null, duration_ms:null,
              metadata:{partial:"output_never_emitted"}, ts:$ts}' 2>/dev/null)" || { rm -f "$_in_f"; continue; }
        rm -f "$_in_f"
        printf '%s\n' "$rec" > "$path" 2>/dev/null || true
    done
}

# Install the orphan trap exactly once per process when stage-io is sourced.
# CAUTION: do NOT compose with the inherited EXIT trap. Bash subshells
# INHERIT trap definitions for the purpose of `trap -p` reads but the
# inherited trap is reset (does not fire) on subshell exit. If we read the
# parent's body and re-install it here, the subshell will erroneously fire
# the parent's trap on its own exit — which, for the runner's
# `_runner_abort_trap`, mistakenly emits pipeline.abort once per plugin
# subshell (regression caught by tests/e2e/parity-local-vs-ci-test.sh).
# Install only our own finalizer. The runner's own EXIT trap continues to
# fire when the runner process exits, independently of our trap here.
if [[ -z "${_ZBUILD_STAGE_IO_TRAP_INSTALLED:-}" ]]; then
    _ZBUILD_STAGE_IO_TRAP_INSTALLED=1
    trap '_stage_io_orphan_finalizer' EXIT
fi

# ─── stage_io_begin — #481 input-phase emitter ────────────────────────────────
# Usage:
#   stage_io_begin --stage <id> --kind llm|command|computed \
#                  --input <s> [--metadata k=v]...
#
# Effects (when stage has destinations configured):
#   - reserves the next seq under <stage>-*.json
#   - emits "── stage-io: <stage> [<kind>] seq=N input ──\n<input head>\n" to
#     stdout destination (via ZBUILD_STAGE_IO_FD; default fd 2)
#   - stashes start time and pending metadata in per-process maps
#   - does NOT yet write the file artifact or post the gh_comment (deferred
#     to stage_io_end so the comment is a single merged record).
#
# Output:
#   stdout: the reserved seq (so callers can pass it to stage_io_end --seq N)
#   also exports _STAGE_IO_LAST_SEQ
#
# Returns:
#   0 — success (or no-op when no destinations configured; still prints seq 0)
#   2 — usage error
stage_io_begin() {
    local stage="" kind=""
    local input="__ZBUILD_STAGE_IO_UNSET__"
    local persist_input_path=""
    # #682 (Wave 15-D): hierarchical seq label. When non-empty, the rendered
    # banner heading uses this string verbatim in place of `seq=N`. The
    # internal cardinal counter (_STAGE_IO_LAST_SEQ + the seq stored in the
    # artifact record) is unchanged — only the on-screen label diverges.
    # Operator effect: cycle members render `seq=1.1`, `seq=1.2`, ...;
    # linear stages render `seq=1`, `seq=2`, ... while pairing logic stays
    # cardinal-integer-keyed for stage_io_end.
    local seq_label="${ZBUILD_STAGE_IO_SEQ_LABEL:-}"
    local -a meta_keys=() meta_vals=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --stage)    stage="${2:-}"; shift 2 ;;
            --kind)     kind="${2:-}"; shift 2 ;;
            --input)    input="${2:-}"; shift 2 ;;
            --seq-label) seq_label="${2:-}"; shift 2 ;;
            # #505: optional override — banner uses --input (operator-facing,
            # possibly deduped), but artifact .input reads from this file
            # (full LLM payload, postmortem fidelity). Default off; plan/
            # review/security-lens callers untouched. See ADR-027 §Pattern 2.5.
            --persist-input) persist_input_path="${2:-}"; shift 2 ;;
            --metadata)
                local kv="${2:-}"
                if [[ "$kv" != *"="* ]]; then
                    error "stage_io_begin: malformed --metadata '$kv'"
                    return 2
                fi
                meta_keys+=("${kv%%=*}"); meta_vals+=("${kv#*=}"); shift 2
                ;;
            *)
                error "stage_io_begin: unknown flag '$1'"
                return 2
                ;;
        esac
    done

    [[ -z "$stage" ]] && { error "stage_io_begin: --stage required"; return 2; }
    [[ -z "$kind"  ]] && { error "stage_io_begin: --kind required";  return 2; }
    # #833: `cycle` joins the kind enum for per-iter cycle boundary banners.
    case "$kind" in llm|command|computed|cycle) : ;;
        *) error "stage_io_begin: unknown --kind '$kind'"; return 2 ;;
    esac
    [[ "$input" == "__ZBUILD_STAGE_IO_UNSET__" ]] && \
        { error "stage_io_begin: --input required"; return 2; }

    local dests_nl
    dests_nl="$(template_stage_io_dests "$stage" 2>/dev/null || true)"
    # #833: cycles have NO template io: block, so template_stage_io_dests is
    # empty and the dest-gated banner path below would suppress the cycle
    # banner. Force stdout-only (fd-2 routing) so the banner renders; never
    # file, never gh_comment — mirrors the §v6 cycle-divider operator-chrome.
    if [[ "$kind" == "cycle" ]]; then dests_nl="stdout"; fi

    # Reserve seq even when no destinations (callers may still pair end);
    # but skip filesystem ls when no io_dir exists.
    local state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
    local io_dir="$state_dir/artifacts/stage-io"
    local existing_count=0
    if [[ -d "$io_dir" ]]; then
        # shellcheck disable=SC2012
        # `|| true` suffix: `ls` returning rc=2 (no match) is normal and would
        # otherwise trip set -e in callers that wrap with pipefail.
        existing_count=$( { ls -1 "$io_dir"/"${stage}"-*.json 2>/dev/null || true; } | wc -l | tr -d ' ')
    fi
    # Also count already-reserved-but-not-yet-finalized seqs for this stage
    # so back-to-back begins reserve distinct numbers. Use `if` rather than
    # `[[ ]] && ...` so a false test result doesn't trip `set -e` in callers.
    local pending_for_stage=0 _k
    for _k in "${!_STAGE_IO_PENDING[@]}"; do
        if [[ "${_k%%:*}" == "$stage" ]]; then
            pending_for_stage=$((pending_for_stage + 1))
        fi
    done
    local seq=$((existing_count + pending_for_stage + 1))
    _STAGE_IO_LAST_SEQ="$seq"

    # Build a metadata-keys list as TSV in pending map (so end can merge).
    local meta_blob=""
    local mi
    for (( mi=0; mi<${#meta_keys[@]}; mi++ )); do
        meta_blob+="${meta_keys[$mi]}=${meta_vals[$mi]}"$'\n'
    done

    local key="${stage}:${seq}"
    _STAGE_IO_PENDING[$key]="$meta_blob"
    # #505: artifact .input stores the persisted file's contents when caller
    # passed --persist-input <path>; otherwise the begin-time --input string.
    # Banner (below) always uses $input — divergence is intentional.
    if [[ -n "$persist_input_path" && -f "$persist_input_path" ]]; then
        _STAGE_IO_PENDING_INPUT[$key]="$(cat "$persist_input_path")"
    else
        _STAGE_IO_PENDING_INPUT[$key]="$input"
    fi
    _STAGE_IO_PENDING_KIND[$key]="$kind"
    _STAGE_IO_PENDING_DESTS[$key]="$dests_nl"
    # #682: stash label for stage_io_end to use on the output heading.
    # Empty string means "fall back to cardinal seq" (back-compat).
    _STAGE_IO_PENDING_LABEL[$key]="$seq_label"
    _STAGE_IO_START_NS[$key]="$(_stage_io_now_ms)"

    # Banner — only emit if stdout destination is configured.
    if [[ -n "$dests_nl" ]] && grep -qx "stdout" <<< "$dests_nl"; then
        # Find metadata.artifact key if provided (so #470's input-side renderer
        # dispatch can run during the input phase, before end-time merge).
        local _artifact_id="" _i
        for (( _i=0; _i<${#meta_keys[@]}; _i++ )); do
            if [[ "${meta_keys[$_i]}" == "artifact" ]]; then
                _artifact_id="${meta_vals[$_i]}"
                break
            fi
        done
        # #682: display label (e.g. "1.2") for banner; empty falls back to seq.
        local _display_seq="${seq_label:-$seq}"
        _stage_io_stdout_begin "$stage" "$kind" "$_display_seq" "$input" "$_artifact_id" \
            >&"${ZBUILD_STAGE_IO_FD:-2}" || true
    fi

    # Return the seq on stdout so callers can capture it.
    printf '%s' "$seq"
    return 0
}

# The rest of stage-io, split by what it does (ADR-065). A part that does not
# load fails the load, as a missing line of one file would have.
# shellcheck source=./stage-io-end.sh
source "$_STAGE_IO_DIR/stage-io-end.sh" || return 1
# shellcheck source=./stage-io-render.sh
source "$_STAGE_IO_DIR/stage-io-render.sh" || return 1
# shellcheck source=./stage-io-stdout.sh
source "$_STAGE_IO_DIR/stage-io-stdout.sh" || return 1
# shellcheck source=./stage-io-dest.sh
source "$_STAGE_IO_DIR/stage-io-dest.sh" || return 1
