#!/usr/bin/env bash
# core/pipeline/runner-render-end.sh — the run's end: its duration, status glyph and colour, end banner, open items
# Part of: core/pipeline/runner.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _runner_pipeline_duration_token (#525) ──────────────────────────────────
# Parallel to _runner_duration_token but for the pipeline-wide window. No stage
# argument — reads _RUNNER_PIPELINE_START_MS directly. Returns "?s" on cache
# miss so the banner still renders during very-early failures.
_runner_pipeline_duration_token() {
    local start="${_RUNNER_PIPELINE_START_MS:-}"
    if [[ -z "$start" || ! "$start" =~ ^[0-9]+$ ]]; then
        printf '?s'
        return 0
    fi
    local now; now="$(_runner_now_ms)"
    if [[ -z "$now" || ! "$now" =~ ^[0-9]+$ ]]; then
        printf '?s'
        return 0
    fi
    local ms=$(( now - start ))
    (( ms < 0 )) && ms=0
    if (( ms < 60000 )); then
        awk -v m="$ms" 'BEGIN{printf "%.1fs", m/1000}'
    else
        local total_s=$(( ms / 1000 ))
        local mins=$(( total_s / 60 ))
        local secs=$(( total_s % 60 ))
        printf '%dm%02ds' "$mins" "$secs"
    fi
}

# ─── _pipeline_status_glyph <status> (#525) ──────────────────────────────────
# Thin shim mapping the ADR-021 pipeline status enum to a verdict class glyph
# (delegates to verdict_glyph from core/pipeline/verdict.sh, #507). The
# pipeline status enum is distinct from plugin verdicts on purpose — this is
# a render-only mapping for the terminal banner, NOT an extension of the
# verdict table itself.
#
# Mapping:
#   complete (banner-only; persisted event payload still says "success")
#                                          → pass  → ✓
#   failed | interrupted | aborted         → fail  → ✗
#   preflight_failed                       → warn  → ⚠
#   anything else                          → ⚠ (defensive)
_pipeline_status_glyph() {
    local status="${1:-}"
    case "$status" in
        complete|success)                        verdict_glyph "pass" ;;
        failed|interrupted|aborted|timed_out)    verdict_glyph "fail" ;;
        preflight_failed)                        verdict_glyph "warn" ;;
        *)                                       printf '%s' "?" ;;
    esac
}

# ─── _pipeline_status_color <status> (#525) ──────────────────────────────────
# Companion to _pipeline_status_glyph; delegates to verdict_color so NO_COLOR
# behavior matches the per-stage indicator line exactly.
_pipeline_status_color() {
    local status="${1:-}"
    case "$status" in
        complete|success)                        verdict_color "pass" ;;
        failed|interrupted|aborted|timed_out)    verdict_color "fail" ;;
        preflight_failed)                        verdict_color "warn" ;;
        *)                                       printf '%s' "${YELLOW:-}" ;;
    esac
}

# ─── _render_pipeline_end <status> [stage] [rc] (#525) ───────────────────────
# Emits the terminal banner that closes a pipeline run, framed with ═ (U+2550)
# to distinguish the pipeline boundary from the stage divider (━) and stage-io
# banners (─). Two-line layout:
#
#   ════════════════ pipeline.end ════════════════ HH:MM:SS UTC
#   <glyph> Pipeline <status_word>: status=<X> run_id=<Y> issue=<N> (took <dur>)
#
# Frame bars colored BLUE (chrome). Glyph + leading status word inherit the
# verdict class color (foreground signal). Right-aligned timestamp via the
# same width math as _render_stage_divider — degrades to a symmetric divider
# (no timestamp) when mid_bar <= 2.
#
# Writes to fd 2 so it composes correctly with other operator lines (info /
# success / error) under the same output redirection rules. Banner is emitted
# AFTER the pipeline.end JSONL event so the durable event is fail-closed
# against banner-write failures.
# _runner_restore_stderr — point fd 2 back at the runner's own stderr, saved at
# startup in _RUNNER_ERR_FD (ADR-054 §7). A trap that fires inside a call made
# with 2>/dev/null runs under that redirect, so the abort banner went to
# /dev/null when SIGTERM landed during one. A no-op when nothing was saved.
_runner_restore_stderr() {
    # Guard against a repeat signal (e.g. `timeout` forwarding its own SIGTERM
    # to the process group after the first already fired). Called only from
    # _runner_abort_trap (EXIT trap). Setting the guard here — as the very first
    # instruction inside the function body — closes the race window that exists
    # AFTER this function returns to _runner_abort_trap: bash checks pending
    # signals at function-return boundaries, so a pending second TERM would fire
    # _runner_signal_trap TERM (→ exit 1) before the explicit guard in
    # _runner_abort_trap could execute. By setting it HERE the guard is already
    # active by the time the function returns. B3 is satisfied because
    # _runner_restore_stderr is still the first call in _runner_abort_trap.
    # Ignored, not trapped with ':' (#2493): a handler run inside the trap broke
    # it off on bash 5.2, and a TERM to the group ended the trap's own command
    # substitutions, which take the default TERM.
    trap '' INT TERM
    [[ -n "${_RUNNER_ERR_FD:-}" ]] && exec 2>&"$_RUNNER_ERR_FD"
    return 0
}

_render_pipeline_end() {
    local status="${1:-unknown}"
    local stage_hint="${2:-}"
    local rc_hint="${3:-}"
    local run_id="${_runner_run_id:-?}"
    local issue="${_runner_issue:-?}"
    # Best-effort value gathering. Each `$(...)` here forks a helper that may
    # itself fork an external (awk in the duration token, date/tput in the
    # clock/width helpers). Most call sites invoke this banner DIRECTLY under the
    # runner's `set -e` (e.g. the cycle/stage abort + LLM/scope-abort paths) —
    # not wrapped in `|| true` — so a transient under-load fork failure in any
    # one of these bare assignments would trip errexit and abort the render
    # BEFORE the printf block, silently dropping the operator's terminal banner
    # mid-teardown. `|| fallback` neutralizes errexit at each assignment so the
    # banner is always emitted once the function is reached, on every call site.
    # (#1156)
    local dur; dur="$(_runner_pipeline_duration_token)" || dur='?s'
    local glyph; glyph="$(_pipeline_status_glyph "$status")" || glyph='✗'
    local color; color="$(_pipeline_status_color "$status")" || color=''
    local frame="${BLUE:-}"
    local ts; ts="$(_runner_now_short)" || ts='??:??:?? UTC'
    local width; width="$(_term_width)" || width=80

    # Map status → operator-friendly verb for line 2. Tracks event payload
    # verbatim so "status=<X>" agrees with the verb. ("success" in legacy
    # event payloads renders as "complete" — see ADR-015 §v5 amendment).
    local word
    case "$status" in
        success|complete)        word="complete" ;;
        failed)                  word="failed" ;;
        interrupted)             word="interrupted" ;;
        aborted)                 word="aborted" ;;
        timed_out)               word="timed_out" ;;
        preflight_failed)        word="preflight_failed" ;;
        *)                       word="$status" ;;
    esac

    local label=" pipeline.end "
    # Layout: <left_bar><label><mid_bar> <ts>
    local left_bar=$(( (width - ${#label} - ${#ts} - 1) / 2 ))
    local mid_bar=$(( width - left_bar - ${#label} - ${#ts} - 1 ))

    local detail_status="status=${status}"
    [[ -n "$stage_hint" ]] && detail_status+=" stage=${stage_hint}"
    [[ -n "$rc_hint"    ]] && detail_status+=" rc=${rc_hint}"

    if [[ "$mid_bar" -le 2 ]]; then
        # Degraded layout — drop timestamp from the header.
        local sides=$(( (width - ${#label}) / 2 ))
        [[ "$sides" -lt 2 ]] && sides=2
        local bar
        printf -v bar '%*s' "$sides" ''
        bar="${bar// /═}"
        {
            printf '\n'
            printf '%b%s%b%s%b%b%s%b\n' "$frame" "$bar" "${BOLD:-}" "$label" "${RESET:-}" "$frame" "$bar" "${RESET:-}"
            printf '%b%b%s%b Pipeline %s: %s run_id=%s issue=%s (took %s)\n' \
                "$color" "${BOLD:-}" "$glyph" "${RESET:-}" \
                "$word" "$detail_status" "$run_id" "$issue" "$dur"
        } >&2
        _runner_render_open_items "$status" || true
        return 0
    fi

    local lbar rbar
    printf -v lbar '%*s' "$left_bar" ''; lbar="${lbar// /═}"
    printf -v rbar '%*s' "$mid_bar"  ''; rbar="${rbar// /═}"
    {
        printf '\n'
        printf '%b%s%b%s%b%b%s%b %s\n' \
            "$frame" "$lbar" "${BOLD:-}" "$label" "${RESET:-}" \
            "$frame" "$rbar" "${RESET:-}" "$ts"
        printf '%b%b%s%b Pipeline %s: %s run_id=%s issue=%s (took %s)\n' \
            "$color" "${BOLD:-}" "$glyph" "${RESET:-}" \
            "$word" "$detail_status" "$run_id" "$issue" "$dur"
    } >&2
    _runner_render_open_items "$status" || true
}

# _runner_render_open_items <status> — #2330 (ADR-067 §1): a run that did not
# pass ends by saying why in words and naming each open item, with what would
# settle it. pipeline.end keeps the engine's code; this is what a reader sees.
_runner_render_open_items() {
    case "${1:-}" in failed|interrupted|aborted|timed_out) ;; *) return 0 ;; esac
    [[ -n "${_runner_state_file:-}" ]] && declare -F open_items_markdown >/dev/null 2>&1 || return 0
    local sd="${_runner_state_file%/*}" items n reason="${_RUNNER_END_REASON:-${_CYCLE_LAST_TERMINATED_REASON:-}}"
    # The watchdog fires outside any cycle, so the status is the reason (#1944).
    [[ "$1" == timed_out ]] && reason=timed_out
    items="$(open_items_markdown "$sd")" || items=""
    n=0; [[ -n "$items" ]] && n="$(grep -c '^[0-9][0-9]*\. ' <<< "$items" || true)"
    {
        printf 'The run %s.\n' "$(run_end_words "$reason" "$n" "$(run_end_why "$sd" "$reason")")"
        [[ -n "$items" ]] && printf '%s\n' "$items"
        # #2508: and the questions design could not settle.
        local q; q="$(open_items_questions_text "$sd")" || true   # a read failure is said in it
        [[ -n "$q" ]] && printf '\n%s\n' "$q"
    } >&2
}
