#!/usr/bin/env bash
# core/pipeline/cycle-state.sh — a loop's saved state and its members' reuse
# Part of: core/pipeline/cycle-orchestrator.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _cycle_state_init <state_file> ──────────────────────────────────────────
# Schema-additive: ensure .cycle_iterations[<cycle_id>] exists. Defensive init
# guards against older state files crashing on `.cycle_iterations` access
# (silent-failure finding #7).
_cycle_state_jq_init() {
    local _now; TZ=UTC0 printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    jq --arg id "$_ZB_CYCLE_ID" \
       --arg history "$_ZB_CYCLE_HISTORY" \
       --argjson max "$_ZB_CYCLE_MAX" \
       --arg now "$_now" \
       '(.cycle_iterations //= {})
        | (.cycle_iterations[$id] //= {
            status: "in_progress",
            current_iter: 0,
            max_iterations: $max,
            history_file: $history,
            iter: []
          })
        | .updated_at = $now'
}

_cycle_state_init() {
    local state_file="$1" cycle_id="$2" history_file="$3" max_iter="$4"
    export _ZB_CYCLE_ID="$cycle_id" _ZB_CYCLE_HISTORY="$history_file" \
           _ZB_CYCLE_MAX="$max_iter"
    locked_state_update "$state_file" "_cycle_state_jq_init" || return 1
    unset _ZB_CYCLE_ID _ZB_CYCLE_HISTORY _ZB_CYCLE_MAX
}

# ─── _cycle_state_write_iter_atomic ──────────────────────────────────────────
# Single atomic write per iter boundary (silent-failure finding #12).
# Updates: current_iter, iter[] append, status. NEVER split.
_cycle_state_jq_write_iter() {
    local _now; TZ=UTC0 printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    jq --arg id "$_ZB_CYCLE_ID" \
       --argjson n "$_ZB_CYCLE_N" \
       --arg verdict "$_ZB_CYCLE_VERDICT" \
       --arg status "$_ZB_CYCLE_ITER_STATUS" \
       --argjson fc "$_ZB_CYCLE_FC" \
       --arg overall "$_ZB_CYCLE_OVERALL" \
       --arg now "$_now" \
       '(.cycle_iterations //= {})
        | (.cycle_iterations[$id] //= {iter:[]})
        | .cycle_iterations[$id].current_iter = $n
        | .cycle_iterations[$id].status = $overall
        | .cycle_iterations[$id].iter += [{
              n: $n,
              status: $status,
              verdict: $verdict,
              failure_count: $fc,
              ended_at: $now
          }]
        | .updated_at = $now'
}

_cycle_state_write_iter_atomic() {
    local state_file="$1" cycle_id="$2" n="$3" verdict="$4" iter_status="$5" \
          failure_count="$6" overall_status="$7"
    export _ZB_CYCLE_ID="$cycle_id" _ZB_CYCLE_N="$n" \
           _ZB_CYCLE_VERDICT="$verdict" _ZB_CYCLE_ITER_STATUS="$iter_status" \
           _ZB_CYCLE_FC="$failure_count" _ZB_CYCLE_OVERALL="$overall_status"
    locked_state_update "$state_file" "_cycle_state_jq_write_iter" || return 1
    unset _ZB_CYCLE_ID _ZB_CYCLE_N _ZB_CYCLE_VERDICT _ZB_CYCLE_ITER_STATUS \
          _ZB_CYCLE_FC _ZB_CYCLE_OVERALL
}

# ─── _cycle_state_write_iter_start ───────────────────────────────────────────
# Writes current_iter = N at the START of iteration N, before dispatch runs.
# This ensures that if the run is interrupted mid-iter, the state records the
# interrupted iteration number (not the last COMPLETED iteration number).
# A resume reading current_iter then starts from the correct iteration (#1805).
_cycle_state_jq_write_iter_start() {
    local _now; TZ=UTC0 printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    jq --arg id "$_ZB_CYCLE_ID" \
       --argjson n "$_ZB_CYCLE_N" \
       --arg now "$_now" \
       '(.cycle_iterations //= {})
        | .cycle_iterations[$id].current_iter = $n
        | .updated_at = $now'
}

_cycle_state_write_iter_start() {
    local state_file="$1" cycle_id="$2" n="$3"
    export _ZB_CYCLE_ID="$cycle_id" _ZB_CYCLE_N="$n"
    locked_state_update "$state_file" "_cycle_state_jq_write_iter_start" || return 1
    unset _ZB_CYCLE_ID _ZB_CYCLE_N
}

# _cycle_holds_stage <cycle> <stage> — rc 0 when <stage> is a member of
# <cycle> at any depth (#1805: --from-stage may name a stage inside a cycle).
_cycle_holds_stage() {
    local _chs_v="_TPL_CYCLE_STAGES_${1//-/_}" _chs_m
    local -a _chs_ms
    IFS=',' read -ra _chs_ms <<< "${!_chs_v:-}"
    for _chs_m in "${_chs_ms[@]}"; do
        [[ "$_chs_m" == "$2" ]] && return 0
        _cycle_holds_stage "$_chs_m" "$2" && return 0
    done
    return 1
}

# _cycle_first_leaf_v <var> <id> — <id> itself when it is a leaf, else its
# cycle's first leaf at any depth.
_cycle_first_leaf_v() {
    local -n _cfl="$1"; _cfl="$2"
    local _cfl_v="_TPL_CYCLE_STAGES_${2//-/_}"
    [[ -n "${!_cfl_v:-}" ]] && _cycle_first_leaf_v "$1" "${!_cfl_v%%,*}"
    return 0
}

# _cycle_member_from_state <s> <state_file> — a member not dispatched this
# round counts with its verdict from the run's state, added to the caller's
# `blob` (the round's summary and requires: read it).
_cycle_member_from_state() {
    local _cms_v=pass _cms_st=complete _cms_new
    IFS=$'\x1f' read -r _cms_v _cms_st < <(jq -r --arg s "$1" '"\(.stage_verdicts[$s] // "pass")\u001f\(.stage_statuses[$s] // "complete")"' "$2" 2>/dev/null || printf 'pass\x1fcomplete\n')
    _cms_new="$(jq -c --arg s "$1" --arg v "$_cms_v" --arg st "$_cms_st" \
        '. + {($s): {verdict: $v, status: $st}}' <<< "$blob" 2>/dev/null)" \
        && blob="$_cms_new" \
        || warn "cycle-orchestrator: failed to update verdict blob for skipped member '$1'; the round's summary may name it wrongly"
    _cycle_round_note "$1" "$_cms_v" "$_cms_st"
}

# _cycle_member_unwaited_v <var> <member> — "nothing waits on it" when
# <member> keeps records (the run's seen or makers lists name it) and no open
# record waits on it; empty otherwise (audit D, F11). A member that keeps none,
# or whose records cannot be read, is never skipped.
_cycle_member_unwaited_v() {
    local -n _cmu="$1"; _cmu=""
    local _cmu_r="${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" _cmu_sd="${state_dir:-${ZBUILD_STATE_DIR:-.}}"
    local _cmu_id _cmu_s="" _cmu_m="" _cmu_t="" _cmu_w=""
    _zb_lw_ids_v _cmu_id "$_cmu_r" "$2"; _cmu_id="${_cmu_id// /}"
    [[ -n "$_cmu_id" ]] && zb_records_seen_run_v _cmu_s && zb_records_makers_run_v _cmu_m || return 0
    for _cmu_t in $_cmu_s $_cmu_m; do
        _cmu_t="${_cmu_t#!}"; [[ ",${_cmu_t#*:}," == *",$_cmu_id,"* ]] && break
        _cmu_t=""
    done
    [[ -n "$_cmu_t" ]] || return 0
    zb_loop_waits_v _cmu_w "$_cmu_r" "$_cmu_sd" "$2" || return 0
    [[ -n "$_cmu_w" ]] || _cmu="nothing waits on it"
}

# _cycle_round_note <member> <verdict> [status] — #2640 (ADR-068 §3): one that ran
# unbroken (C2: its pass/fail not read); one that broke and blocks: round not done.
_cycle_round_note() {
    if [[ "${3:-complete}" == complete && "$2" != error ]]; then _CYCLE_ROUND_PASSED+="$1 "
    else local _b="_TPL_STAGE_BLOCKING_${1//-/_}"; [[ "${!_b:-}" == false ]] || _CYCLE_ROUND_BROKE+="$1 "; fi
    return 0
}

# _cycle_requires_unmet_v <var> <member> — members <member> requires that failed
# this round (broke, or something open waits on them — C2), ", "-joined.
_cycle_requires_unmet_v() {
    local -n _cru="$1"; local _v="_TPL_STAGE_REQUIRES_${2//-/_}" _n _fl="" _r; local -a _q=(); _cru=""
    for _n in ${!_v:-}; do [[ "$_CYCLE_ROUND_PASSED" == *" $_n "* ]] && _q+=("$_n" complete pass); done
    (( ${#_q[@]} == 0 )) || zb_stages_failed_v _fl "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "${state_dir:-${ZBUILD_STATE_DIR:-.}}" "${_q[@]}"
    _r=$'\n'"$_fl"
    for _n in ${!_v:-}; do   # the records read once for all of them (RQ13)
        [[ "$_CYCLE_ROUND_PASSED" == *" $_n "* && "$_r" != *$'\n'"$_n "* ]] || _cru+="${_cru:+, }$_n"
    done
}

# ─── _cycle_state_write_member_atomic ────────────────────────────────────────
# Persists a cycle member's terminal status and classified verdict into the
# top-level stage_statuses / stage_verdicts maps of pipeline-state.json.
# Uses locked_state_update (same pattern as _cycle_state_write_iter_atomic).
# All call sites use || true — a lock failure must never abort a cycle iter.
_cycle_state_jq_write_member() {
    local _now; TZ=UTC0 printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    jq --arg s "$_ZB_CYCLE_MEMBER" \
       --arg st "$_ZB_CYCLE_MEMBER_STATUS" \
       --arg v "$_ZB_CYCLE_MEMBER_VERDICT" \
       --arg now "$_now" \
       '(.stage_statuses //= {}) | .stage_statuses[$s] = $st
        | (.stage_verdicts //= {}) | .stage_verdicts[$s] = $v
        | .updated_at = $now'
}

_cycle_state_write_member_atomic() {
    local state_file="$1" member="$2" status="$3" verdict="$4"
    export _ZB_CYCLE_MEMBER="$member" \
           _ZB_CYCLE_MEMBER_STATUS="$status" \
           _ZB_CYCLE_MEMBER_VERDICT="$verdict"
    locked_state_update "$state_file" "_cycle_state_jq_write_member" || return 1
    unset _ZB_CYCLE_MEMBER _ZB_CYCLE_MEMBER_STATUS _ZB_CYCLE_MEMBER_VERDICT
}

# ─── _cycle_iter_dispatch <iter> <state_file> ────────────────────────────────
# Dispatches each stage in _CYCLE_STAGES[] via the runner's existing per-stage
# dispatch helper. F1 ships a HOOK-BASED stub: if the function
# `cycle_dispatch_stage` is declared (test harness OR runner), call it; else
# emit cycle.config.invalid and fail. Returns aggregate failure_count.
# Sets globals: _CYCLE_LAST_VERDICTS_BLOB (JSON), _CYCLE_LAST_FAILURE_COUNT.
# ─── #2117: an unchanged tree is not re-verified ────────────────────────────
# _cycle_tree_fingerprint — HEAD plus a digest of `git status --porcelain`
# (tracked edits AND untracked files); empty when not in a git tree, which
# means "never reuse". Overridable by tests.
_cycle_tree_fingerprint() {
    local h st
    h="$(git rev-parse HEAD 2>/dev/null || true)"
    [[ -n "$h" ]] || return 0
    st="$(git status --porcelain 2>/dev/null | LC_ALL=C sort | cksum)"
    printf '%s-%s' "$h" "${st%% *}"
}

# _cycle_member_reusable <member> — the previous verified iteration's entry for
# <member> is one the same tree would give again: it finished without breaking
# (#2117, #2170: pass or fail alike; audit C2: its word is never read). A member
# whose manifest declares `capabilities.iteration_aware: true` (#2097) or whose
# finding a later report did not reproduce (#2183) runs again; one that broke always does.
_cycle_member_reusable() {
    local s="$1" e st v
    e="$(jq -c --arg s "$s" '.[$s] // empty' <<< "${_CYCLE_VERIFIED_BLOB:-{}}" 2>/dev/null || true)"
    [[ -n "$e" ]] || return 1
    st="$(jq -r '.status // ""' <<< "$e" 2>/dev/null || true)"
    v="$(jq -r '.verdict // ""' <<< "$e" 2>/dev/null || true)"
    [[ "$st" == "complete" && -n "$v" && "$v" != error ]] || return 1
    _cycle_member_iteration_aware "$s" && return 1
    _cycle_member_not_reproduced "$s" && return 1
    return 0
}

# _cycle_member_not_reproduced <member> — a member of this cycle reported that a
# finding did not reproduce (#2183): the next member the reuse scan reaches —
# reuse starts right after the reporter, so the one after it in the flow, which
# checked its work and raised the finding — runs again on the same tree, once. The report's paths are never read; neither is any member's word (C2).
_cycle_member_not_reproduced() {
    local s="$1"
    [[ -n "${_CYCLE_NOT_REPRODUCED:-}" && "$_CYCLE_NOT_REPRODUCED" != "$s" ]] || return 1
    _CYCLE_NOT_REPRODUCED=""   # consumed once
    _cycle_emit "cycle.member.not_reproduced" "member=$s"
    return 0
}

# _cycle_member_iteration_aware <member> — the member's manifest declares
# capabilities.iteration_aware: true (its verdict depends on the iteration).
_cycle_member_iteration_aware() {
    local s="$1" plugins_root="${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" manifest v
    # A capability is the code's: the plugin the member's stage file names (ADR-078).
    declare -F zb_stage_plugin_dir_v >/dev/null 2>&1 || return 1
    zb_stage_plugin_dir_v manifest "$s" "$plugins_root" 2>/dev/null || return 1
    manifest+="/manifest.yaml"
    [[ -f "$manifest" ]] || return 1
    # Served from the manifest index (0 forks); yaml_get only under the cache
    # kill switch (ADR-065 §4).
    declare -F manifest_index_load >/dev/null 2>&1 && manifest_index_load "$plugins_root" 2>/dev/null || true
    v="$(manifest_index_get "$manifest" capabilities.iteration_aware 2>/dev/null)" \
        || yaml_get_v v "$manifest" "capabilities.iteration_aware" 2>/dev/null || true
    [[ "${v%$'\n'}" == "true" ]]
}
