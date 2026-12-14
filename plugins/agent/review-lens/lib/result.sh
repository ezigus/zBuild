#!/usr/bin/env bash
# plugins/agent/review-lens/lib/result.sh — the result a lens that reviewed
# nothing writes, the notes it saved, and its signal handler (ADR-055 §3, ADR-063 §3).
# Split from plugin.sh (#2571: under 500 lines); its callers are there.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_REVIEW_LENS_RESULT_LOADED:-}" ]] && return 0
_ZBUILD_REVIEW_LENS_RESULT_LOADED=1
# shellcheck source=../../../../scripts/lib/unclear.sh
declare -F zb_unclear_from_records_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"

# ─── _review_lens_write_result <out> <verdict> <disposition> <reason> ────────
# Write a v2-compliant lens result file atomically. The output path is derived
# entirely from the $out parameter (no literal artifact filename strings inside).
# Called on every terminal exit path (degrade + success) so the file is always
# on disk — ADR-055 §3. Verdict appears here as a jq field, not a coercion token.
# _review_lens_saved_notes <artifact_dir> — what this lens saved as it went
# (#2270), capped; empty when nothing was saved. A call cut off by time, turns
# or a signal returns nothing; this is all it leaves.
_review_lens_saved_notes() {
    local cp
    declare -F stage_notes_path >/dev/null 2>&1 || return 0
    # The lens's notes file (ADR-067 §8), found in the artifacts folder it was
    # given, whatever that folder is called.
    cp="$(stage_notes_path "/_rl_sd" "${ZBUILD_CURRENT_STAGE:-review_lenses}")"
    cp="${1%/}/${cp#/_rl_sd/artifacts/}"
    [[ -s "$cp" ]] || return 0
    head -c 4000 "$cp" 2>/dev/null || true
}

# The lens's primary output, lens-<lens>.json (its stage file's), is written by
# stage_result_write, which writes through atomic_write.
# #2366 (contract 3): a lens that reviewed nothing, with the outcome saying how
# it ended; any partial notes under data.
# Its questions are kept in it too (#2679 LU6).
_review_lens_write_result() {
    local out="$1" outcome="$2" reason="$3" notes="${4:-}" name uq
    name="${out##*/}"; name="${name%.json}"; name="${name#lens-}"
    _rl_unclear_data_v uq "${out%.json}-records.json"
    stage_result_write "$out" "$outcome" "$reason" \
        "$(jq -nc --arg n "$name" --arg pn "$notes" --argjson uq "$uq" '{name: $n, open_findings: 0} + (if $pn != "" then {partial_notes: $pn} else {} end) + $uq')" >/dev/null 2>&1 || true
}

# _rl_unclear_data_v <var> <records> — the lens's questions for its result, in
# the shape every stage's has (zb_unclear_from_records_v): {unclear,
# unclear_dropped}, each only when it holds one; {} — and no jq (ADR-065) —
# when its records hold no question.
_rl_unclear_data_v() {
    local -n _rud="$1"; local _c="" _u="[]" _d="[]"
    _rud="{}"
    [[ -s "$2" ]] && IFS= read -r -d '' _c < "$2"
    [[ "$_c" == *'"type":"question"'* ]] || return 0
    zb_unclear_from_records_v _u _d "$2"
    [[ "$_u" != "[]" ]] && _rud="{\"unclear\":$_u"
    [[ "$_d" != "[]" ]] && { [[ "$_rud" == "{}" ]] && _rud="{\"unclear_dropped\":$_d" || _rud+=",\"unclear_dropped\":$_d"; }
    [[ "$_rud" == "{}" ]] || _rud+="}"
}

# ─── _review_lens_interrupt_handler ──────────────────────────────────────────
# Trap handler for SIGTERM/SIGINT: write disposition:interrupted and propagate.
# Reads $_rl_out_ref (set by _review_lens_run_inner before trap registration)
# so it can be invoked directly in tests for SIGTERM simulation (SPEC-13).
_review_lens_interrupt_handler() {
    local _rih_notes _rih_lens _rih_body
    _rih_notes="$(_review_lens_saved_notes "${_rl_out_ref%/*}")"
    _review_lens_write_result "${_rl_out_ref:-}" \
        "${1:-$STAGE_SIGNAL_DISPOSITION}" "${2:-$STAGE_SIGNAL_REASON}" "$_rih_notes"
    # #2611 (ADR-064 §4): its summary is written too, or an earlier run's stands.
    _rih_lens="$(_review_lens_id)"
    if [[ -n "${_rl_out_ref:-}" && -n "$_rih_lens" ]] && declare -F stage_summary_write >/dev/null 2>&1; then
        _rih_body="Nothing it found is known: it saved no notes."
        [[ -n "$_rih_notes" ]] && _rih_body="What it noted before it was stopped (partial):"$'\n\n'"$_rih_notes"
        local _rih_by=""; _rl_by_v _rih_by "$_rih_lens"
        stage_summary_write "${_rl_out_ref%.json}-summary.md" "${_rih_by:-the $_rih_lens lens}" "skip" \
            "the ${_rih_lens} lens was stopped before it finished" "$_rih_body" 2>/dev/null || true
    fi
    # Ctrl-C reaches the whole process group: this trap fires AND the router
    # subshell returns 130. Record the write so the rc=130 branch skips its own.
    _rl_interrupted=1
}

# Moved from plugin.sh (#2574: under 500 lines).
# ─── _review_lens_id ─────────────────────────────────────────────────────────
# The lens identity: the lens the stage's file names (config.lens, ADR-078 §4)
# — never read from a name or the environment.
_review_lens_id() {
    local lens="" _rli_f="" _rli_l _rli_in=0
    zb_stage_file_v _rli_f
    [[ -r "$_rli_f" ]] && while IFS= read -r _rli_l || [[ -n "$_rli_l" ]]; do
        if [[ "$_rli_l" == "config:"* ]]; then _rli_in=1; continue; fi
        (( _rli_in )) || continue
        [[ "$_rli_l" =~ ^[[:space:]] || -z "$_rli_l" ]] || break
        [[ "$_rli_l" =~ ^[[:space:]]+lens:[[:space:]]*\"?([a-z0-9-]+)\"? ]] && { lens="${BASH_REMATCH[1]}"; break; }
    done < "$_rli_f"
    printf '%s' "$lens"
}

# _rl_summary_head_v <var> <lens> <normalized-json> [body-var] — #2476: what
# the lens found, or that it found nothing (stage_lens_findings_head_v).
_rl_summary_head_v() {
    stage_lens_findings_head_v "$1" "$3" "reviewed the change through the $2 lens: found no problem" "${4:-}"
}
