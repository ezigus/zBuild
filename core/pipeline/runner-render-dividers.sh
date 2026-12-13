#!/usr/bin/env bash
# core/pipeline/runner-render-dividers.sh — the dividers and banners drawn between stages, loops and parallel groups
# Part of: core/pipeline/runner.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _render_stage_divider <stage> (#492, ts: #508) ──────────────────────────
# Emits a blank line + a heavy horizontal rule (━ U+2501) with the stage name
# centered in stage-color, then another blank line — written to fd 2 so it
# survives the same redirection rules as ▸/✓/✗ info lines. Used on every
# stage transition (between eb_emit_event "stage.start" and "▸ Running stage")
# so the operator's eye finds the next stage boundary at a glance.
#
# #508: right-align an HH:MM:SS UTC timestamp on the divider, mirroring the
# stage-io banner header right-alignment (_stage_io_compose_banner). Width
# math (no bookend glyphs in this layout — just bars + label + sep + ts):
#   visible = left_bar + len(label) + mid_bar + 1 (space) + len(ts)
#   left_bar = (width - len(label) - len(ts) - 1) / 2
#   mid_bar  = width - left_bar - len(label) - len(ts) - 1
# Degrade rule: when mid_bar <= 2 (very narrow terminals) we drop the
# timestamp and emit the legacy symmetric divider so layout stays legible.
_render_stage_divider() {
    local stage="$1"
    local width
    width="$(_term_width)"
    local color
    color="$(_stage_color "$stage")"
    local label=" ${stage} "
    local ts; ts="$(_runner_now_short)"

    # Layout: <left_bar><label><mid_bar> <ts>
    # Visible width = left_bar + len(label) + mid_bar + 1 (sep) + len(ts).
    local left_bar=$(( (width - ${#label} - ${#ts} - 1) / 2 ))
    local mid_bar=$(( width - left_bar - ${#label} - ${#ts} - 1 ))

    if [[ "$mid_bar" -le 2 ]]; then
        # Degraded: legacy symmetric divider, no timestamp (narrow terminal).
        local sides=$(( (width - ${#label}) / 2 ))
        [[ "$sides" -lt 2 ]] && sides=2
        local bar
        printf -v bar '%*s' "$sides" ''
        bar="${bar// /━}"
        {
            printf '\n'
            printf '%b%s%b%s%b%b%s%b\n' "$color" "$bar" "${BOLD:-}" "$label" "${RESET:-}" "$color" "$bar" "${RESET:-}"
            printf '\n'
            # #523: trailing blank line — combined with the existing leading
            # \n above, produces two stacked blanks between consecutive stages.
            # Cycle sub-dividers (ADR-015 §v6) intentionally do NOT add this.
            printf '\n'
        } >&2
        return 0
    fi

    local lbar rbar
    printf -v lbar '%*s' "$left_bar" ''; lbar="${lbar// /━}"
    printf -v rbar '%*s' "$mid_bar"  ''; rbar="${rbar// /━}"
    {
        printf '\n'
        # %b on colored fragments so \033[...] resolves like echo -e elsewhere.
        # Timestamp is plain text outside color escapes — NO_COLOR keeps it.
        printf '%b%s%b%s%b%b%s%b %s\n' \
            "$color" "$lbar" "${BOLD:-}" "$label" "${RESET:-}" \
            "$color" "$rbar" "${RESET:-}" "$ts"
        printf '\n'
        # #523: trailing blank line — combined with the leading \n above,
        # produces two stacked blanks between consecutive stages. Cycle
        # sub-dividers (ADR-015 §v6) intentionally do NOT add this.
        printf '\n'
    } >&2
}

# ─── Cycle banner helpers (#524, ADR-015 §v6, ADR-021) ───────────────────────
# Operator-fd-2 chrome for outer cycles (ADR-021). These render a visual
# hierarchy that nests cleanly with the existing stage-transition divider
# (_render_stage_divider) so the operator can see cycle entry, per-iter
# boundaries, per-iter outcomes, and cycle exit in the scrollback.
#
# Glyph + color ladder (heaviest → lightest):
#   ━━━ (U+2501) stage transition   — BOLD BLUE (handled in _render_stage_divider)
#   ═══ (U+2550) cycle entry/exit   — LIGHT_BLUE
#   ─── (U+2500) cycle iter divider — CYAN
#
# Routing contract (silent-failure mitigations):
#   - All 4 helpers write to fd 2 ONLY. Hardcoded `>&2`. NEVER capture in $(…)
#     — output would vanish. Banner emit follows event emit (event=durable,
#     banner=best-effort).
#   - `{ ...; } >&2 2>/dev/null || true` is used so a broken stderr can never
#     abort the cycle. Each block is a single printf wrapped in the redirect
#     group so SIGINT during banner emit cannot race on partial writes.
#   - These banners are fd-2 ONLY and NEVER appear in the PR comment body
#     rendered by gh_comment. Operator chrome only.
#
# Determinism: honors ZBUILD_TERM_WIDTH_OVERRIDE + ZBUILD_STAGE_IO_NOW_MS_OVERRIDE
# via _term_width / _runner_now_short (same contract as _render_stage_divider).

# ─── _render_cycle_entry <cycle_id> <max> <stages_csv> ───────────────────────
# Heavy `═` LIGHT_BLUE divider + `▸ Entering cycle <id>` line + DIM trailer
# (max + stages). Emitted by the runner BEFORE cycle_orchestrator_run so the
# operator's eye finds the cycle boundary before the first iter divider.
_render_cycle_entry() {
    local cycle_id="$1" max="$2" stages_csv="${3:-}" description="${4:-}"
    local width; width="$(_term_width)"
    local label=" cycle: ${cycle_id} "
    local sides=$(( (width - ${#label}) / 2 ))
    [[ "$sides" -lt 2 ]] && sides=2
    local bar
    printf -v bar '%*s' "$sides" ''
    bar="${bar// /═}"
    {
        printf '\n'
        printf '%b%s%b%s%b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "$bar" "${BOLD:-}" "$label" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "$bar" "${RESET:-}"
        printf '%b%b▸%b Entering cycle: %b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "${BOLD:-}" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "${BOLD:-}" "$cycle_id" "${RESET:-}"
        # #831: operator-facing description on its own DIM line, between the
        # Entering-cycle headline and the (max_iterations=…) trailer. Skipped
        # entirely when description is empty so templates without it render
        # identically to the pre-#831 banner (golden tests stay valid).
        if [[ -n "$description" ]]; then
            printf '%b  %s%b\n' "${DIM:-}" "$description" "${RESET:-}"
        fi
        printf '%b  (max_iterations=%s · stages=%s)%b\n' \
            "${DIM:-}" "$max" "$stages_csv" "${RESET:-}"
        printf '\n'
    } >&2 2>/dev/null || true
}

# ─── _render_parallel_entry <group_id> <max_parallel> <members_csv> ──────────
# ADR-039 (#1131): clone of _render_cycle_entry for a parallel stage group.
# Heavy `═` LIGHT_BLUE divider + `▸ Entering parallel group <id>` line + DIM
# trailer (max_parallel + members). Emitted by the runner BEFORE
# parallel_group_run so the operator's eye finds the group boundary first.
_render_parallel_entry() {
    local group_id="$1" max="$2" members_csv="${3:-}"
    local width; width="$(_term_width)"
    local label=" parallel: ${group_id} "
    local sides=$(( (width - ${#label}) / 2 ))
    [[ "$sides" -lt 2 ]] && sides=2
    local bar
    printf -v bar '%*s' "$sides" ''
    bar="${bar// /═}"
    {
        printf '\n'
        printf '%b%s%b%s%b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "$bar" "${BOLD:-}" "$label" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "$bar" "${RESET:-}"
        printf '%b%b▸%b Entering parallel group: %b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "${BOLD:-}" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "${BOLD:-}" "$group_id" "${RESET:-}"
        printf '%b  (max_parallel=%s · members=%s)%b\n' \
            "${DIM:-}" "$max" "$members_csv" "${RESET:-}"
        printf '\n'
    } >&2 2>/dev/null || true
}

# ─── _render_parallel_group_complete <group_id> <member_count> <failure_count> ─
# Issue OUT (ADR-039): DIM trailer after a parallel group's per-member lines,
# mirroring _render_cycle_exit's role for cycles. e.g.
# `▸ review_lenses complete — 5 members, 0 blocking`.
_render_parallel_group_complete() {
    local group_id="$1" count="${2:-0}" fail="${3:-0}"
    {
        printf '%b▸ %s complete — %s members, %s blocking%b\n' \
            "${DIM:-}" "$group_id" "$count" "$fail" "${RESET:-}"
    } >&2 2>/dev/null || true
}

# ─── _render_cycle_iter_divider <cycle_id> <iter> <max> ───────────────────────
# Light `─` CYAN sub-divider for each iter boundary, e.g.
# `─── build_test_cycle iter 2/5 ─────`. When this cycle is nested inside
# another cycle the orchestrator has already set ZBUILD_SEQ_PREFIX (e.g.
# `4.1`) — surface it as a `[<prefix>]` prefix so operators can tell at a
# glance which outer iter this divider belongs to:
#   outer (no prefix): `─── build_review_cycle iter 1/2 ───`
#   inner (prefix set): `─── [4.1] build_test_cycle iter 1/3 ───`
# Reuses the seq-prefix machinery from Wave 19-B #718 / cycle-orchestrator.sh:888
# — no new plumbing, no hook-signature change. Emitted by the orchestrator's
# iter-begin hook BEFORE the first per-stage banner of the iter.
_render_cycle_iter_divider() {
    local cycle_id="$1" iter="$2" max="$3"
    local prefix="${ZBUILD_SEQ_PREFIX:-}"
    local label
    if [[ -n "$prefix" ]]; then
        label=" [${prefix}] ${cycle_id} iter ${iter}/${max} "
    else
        label=" ${cycle_id} iter ${iter}/${max} "
    fi
    local width; width="$(_term_width)"
    local sides=$(( (width - ${#label}) / 2 ))
    [[ "$sides" -lt 2 ]] && sides=2
    local bar
    printf -v bar '%*s' "$sides" ''
    bar="${bar// /─}"
    {
        printf '\n%b%s%b%s%b%b%s%b\n' \
            "${CYAN:-}" "$bar" "${BOLD:-}" "$label" "${RESET:-}" \
            "${CYAN:-}" "$bar" "${RESET:-}"
    } >&2 2>/dev/null || true
}

# ─── _render_cycle_iter_complete <iter> <verdict> <score> <fc> <elapsed_s> ──
# Per-iter DIM trailer line e.g. `↳ iter 2 complete: verdict=pass score=-1
# failure_count=1 elapsed=4s`. Emitted by the orchestrator's iter-complete
# hook AFTER the `cycle.iteration.complete` event is durable. #1254: the
# `score` axis (progress − defects) replaced the retired `velocity` label so
# the per-iter line matches the OUTPUT banner's health score.
_render_cycle_iter_complete() {
    local iter="$1" verdict="$2" score="$3" failure_count="$4" elapsed_s="$5"
    {
        printf '%b↳ iter %s complete: verdict=%s score=%s failure_count=%s elapsed=%ss%b\n' \
            "${DIM:-}" "$iter" "$verdict" "$score" "$failure_count" "$elapsed_s" "${RESET:-}"
    } >&2 2>/dev/null || true
}

# ─── _render_cycle_exit <cycle_id> <reason> <iter> <max> ──────────────────────
# Heavy `═` LIGHT_BLUE divider + verdict-glyph line mapping termination reason
# to glyph + color (see #524 spec).
#   converged       → ✓ GREEN+BOLD
#   max_iterations  → ✗ RED+BOLD
#   plateau         → ✗ RED+BOLD
#   divergence      → ✗ RED+BOLD
#   aborted         → ⚠ YELLOW+BOLD
#   verdict_missing → ⚠ YELLOW+BOLD
#   blocked         → ✗ RED+BOLD (sibling #528)
#   error/config_invalid → ✗ RED+BOLD
#   unknown (typo)  → ✗ RED+BOLD (fail loud)
# Emitted by the runner AFTER cycle_orchestrator_run via _cycle_handle_terminal.
_render_cycle_exit() {
    local cycle_id="$1" reason="$2" iter="$3" max="$4"
    local glyph color text
    case "$reason" in
        converged)
            glyph="✓"; color="${GREEN:-}"
            text="Cycle ${cycle_id} converged in ${iter}/${max} iters"
            ;;
        max_iterations)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} exhausted max_iterations (${iter}/${max})"
            ;;
        plateau)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} halted: plateau"
            ;;
        divergence)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} halted: divergence"
            ;;
        aborted)
            glyph="⚠"; color="${YELLOW:-}"
            text="Cycle ${cycle_id} aborted: ${reason}"
            ;;
        verdict_missing)
            glyph="⚠"; color="${YELLOW:-}"
            text="Cycle ${cycle_id} halted: verdict missing"
            ;;
        blocked)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} halted: blocked"
            ;;
        error|config_invalid)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} failed: ${reason}"
            ;;
        *)
            # Fail loud on typo — default RED ✗ so operators see unknown reasons.
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} halted: ${reason}"
            ;;
    esac
    local width; width="$(_term_width)"
    local label=" cycle: ${cycle_id} "
    local sides=$(( (width - ${#label}) / 2 ))
    [[ "$sides" -lt 2 ]] && sides=2
    local bar
    printf -v bar '%*s' "$sides" ''
    bar="${bar// /═}"
    {
        printf '\n'
        printf '%b%s%b%s%b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "$bar" "${BOLD:-}" "$label" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "$bar" "${RESET:-}"
        printf '%b%b%s%b %s\n' \
            "$color" "${BOLD:-}" "$glyph" "${RESET:-}" "$text"
        printf '\n'
    } >&2 2>/dev/null || true
}
