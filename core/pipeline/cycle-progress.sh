#!/usr/bin/env bash
# core/pipeline/cycle-progress.sh — a loop's rounds: outcomes, summaries and progress
# Part of: core/pipeline/cycle-orchestrator.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _cycle_record_iter_outcome ──────────────────────────────────────────────
# Appends a JSONL row to the per-cycle history file. Schema:
#   {"n":N,"verdict":..,"status":..,"failure_count":N,"ts":"..."}
# Failure to write is HIGH severity — emit cycle.history.lost and propagate.
_cycle_record_iter_outcome() {
    local history_file="$1" n="$2" verdict="$3" status="$4" failure_count="$5"
    local ts; TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    local line
    line="$(jq -nc \
        --argjson n "$n" \
        --arg verdict "$verdict" \
        --arg status "$status" \
        --argjson fc "$failure_count" \
        --arg ts "$ts" \
        '{n:$n, verdict:$verdict, status:$status, failure_count:$fc, ts:$ts}' \
        2>/dev/null)" || {
        _cycle_emit "cycle.history.lost" "iter=$n" "reason=jq_render_failed"
        return 1
    }
    local _hd; zb_dirname_v _hd "$history_file"
    [[ -d "$_hd" ]] || mkdir -p "$_hd" 2>/dev/null || true
    if ! printf '%s\n' "$line" >> "$history_file" 2>/dev/null; then
        _cycle_emit "cycle.history.lost" "iter=$n" "reason=append_failed" \
            "history_file=$history_file"
        return 1
    fi
    return 0
}

# ─── _cycle_write_round_summary <state_file> <iter> <blob> (#2368) ──────────
# The loop's summary of what happened this round: every member, its outcome and
# its one-line reason, in artifacts/<loop>-summary.md. Rewritten each round, so
# it always says what the latest round did. Fail-open.
_cycle_write_round_summary() {
    local art; zb_dirname_v art "$1"; art+="/artifacts"
    local cid="${_CYCLE_TRAP_CYCLE_ID:-}" m line body="" sk=$'\n'"${_CYCLE_ROUND_SKIPPED:-}"
    [[ -n "$cid" ]] || return 0
    for m in "${_CYCLE_STAGES[@]}"; do
        # A member nothing waited on this round (audit D): skipped, and why.
        if [[ "$sk" == *$'\n'"$m"$'\t'* ]]; then line="${sk#*$'\n'"$m"$'\t'}"; body+="- $m: skipped — ${line%%$'\n'*}"$'\n'; continue; fi
        line="$(jq -r --arg s "$m" '.[$s] // empty | "- \($s): \(.verdict // "missing")\(if (.reason // "") != "" then " — " + (.reason | gsub("[\r\n]+"; " ")) else "" end)"' <<< "$3" 2>/dev/null)"
        body+="${line:-- $m: missing}"$'\n'
    done
    mkdir -p "$art" 2>/dev/null || true
    printf '## %s — round %s\n\n%s' "$cid" "$2" "$body" > "$art/${cid//[^A-Za-z0-9_.-]/_}-summary.md" 2>/dev/null || true
    return 0
}

# ─── _cycle_render_feedback_digest <iter> <state_dir> (#833) ─────────────────
# The cycle INPUT-banner body. iter==1 → "(no feedback — first iteration)";
# later iterations → how many stage summaries the next stage's Records
# carries (#2124). Read-only, never trips errexit.
_cycle_render_feedback_digest() {
    local iter="$1" state_dir="$2"
    if [[ "$iter" == "1" ]]; then
        printf '(no feedback — first iteration)'
        return 0
    fi
    _cycle_render_summaries_digest "$state_dir"
}

# _cycle_render_summaries_digest <state_dir> (#2124) — how many stage summaries
# the next stage's Records carries, and how many of the run's records are
# open (audit C4: never a verdict).
_cycle_render_summaries_digest() {
    local counts n rec=""
    counts="$(stage_summaries_count "$1/pipeline-state.json" 2>/dev/null || true)"; n="${counts% *}"
    [[ "$n" =~ ^[1-9][0-9]*$ ]] || { printf '(no stage summaries)'; return 0; }
    zb_run_records_count_v rec "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "$1" 2>/dev/null || rec=""
    printf 'summaries(%s stage summaries%s)' "$n" "${rec:+, $rec}"
}

# ─── _cycle_read_progress <state_dir> (#1243) ────────────────────────────────
# Code-change PROGRESS axis for the cycle health score: the changes the members
# of ONE iteration reported (#2189 — the verdicts blob, not a stage's file),
# echoed as "<files_changed> <lines_added> <lines_removed>". No report, or a
# cycle whose members change nothing, reads as "0 0 0" (→ "no progress").
_cycle_read_progress() {
    local blob="${1:-}"
    [[ -n "$blob" ]] || blob='{}'
    local out
    out="$(jq -r '
        [ .[]? | (.report.changes // empty) ] as $cs
        | ([ $cs[] | (.files // [])[] ] | unique | length) as $f
        | ([ $cs[] | (.added // 0) ] | add // 0) as $a
        | ([ $cs[] | (.removed // 0) ] | add // 0) as $r
        | "\($f) \($a) \($r)"' <<< "$blob" 2>/dev/null || true)"
    local files add del
    read -r files add del <<< "$out"
    [[ "$files" =~ ^[0-9]+$ ]] || files=0
    [[ "$add"   =~ ^[0-9]+$ ]] || add=0
    [[ "$del"   =~ ^[0-9]+$ ]] || del=0
    printf '%s %s %s' "$files" "$add" "$del"
    return 0
}

# ─── _cycle_commit_member (#2189) ────────────────────────────────────────────
# The cycle member whose manifest declares capabilities.produces_commits — found
# by declaration (ADR-054 §2), never by the stage name `build`. Empty if none.
_cycle_commit_member() {
    local _root="${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" _m _mf
    _manifest_graph_ensure_yaml_get 2>/dev/null || true
    for _m in "${_CYCLE_STAGES[@]}"; do
        # A capability is the code's: the plugin the member's stage file names (ADR-054).
        zb_stage_plugin_dir_v _mf "$_m" "$_root" 2>/dev/null || continue
        if [[ "$(yaml_get "$_mf/manifest.yaml" "capabilities.produces_commits" 2>/dev/null || true)" == "true" ]]; then
            printf '%s' "$_m"; return 0
        fi
    done
    return 0
}

# ─── _cycle_reported_changed_files <blob> (#2189) ────────────────────────────
# Comma-separated union of the files the members of one iteration reported
# changing. Empty when none did.
_cycle_reported_changed_files() {
    jq -r '[ .[]? | (.report.changes.files // [])[] | tostring ] | unique | join(",")' \
        <<< "${1:-\{\}}" 2>/dev/null || true
}

# ─── _cycle_render_predicate_result <iter> [state_dir] (#833, #1243) ────────
# The cycle OUTPUT-banner body. Line 1 (audit C1): what the loop's end reads —
# "nothing waits on this loop's stages", or each open record still waiting and
# the stages it waits on (_CYCLE_LAST_WAITS). Line 2 (#1243): the health score,
# the code-change progress this round less its defects, with the arithmetic
# shown. Pure/read-only; no errexit hazard.
_cycle_render_predicate_result() {
    local fc="${_CYCLE_LAST_FAILURE_COUNT:-0}" files add del progress score w
    [[ "$fc" =~ ^[0-9]+$ ]] || fc=0
    read -r files add del <<< "$(_cycle_read_progress "${_CYCLE_LAST_VERDICTS_BLOB:-}")"
    progress=$(( add + del )); score=$(( progress - fc ))
    if [[ -n "${_CYCLE_LAST_WAITS_WHY:-}" ]]; then
        printf 'the records cannot be read: %s\n' "$_CYCLE_LAST_WAITS_WHY"
    elif [[ -z "${_CYCLE_LAST_WAITS:-}" ]]; then
        printf "nothing waits on this loop's stages\n"
    else
        printf 'waiting:'
        while IFS= read -r w; do [[ -n "$w" ]] && printf ' %s (waits on %s);' "${w%% *}" "${w#* }"; done <<< "$_CYCLE_LAST_WAITS"
        printf '\n'
    fi
    if [[ "$progress" -eq 0 ]]; then
        printf 'health: progress=0 (no progress) - defects=%s → score=%s' "$fc" "$score"
    else
        printf 'health: progress=%s (%s files, +%s/-%s) - defects=%s → score=%s' \
            "$progress" "$files" "$add" "$del" "$fc" "$score"
    fi
    return 0
}

# ─── _cycle_check_max_iterations <iter> <max> ────────────────────────────────
# Strict `iter >= max` → terminate. NO auto-extend.
# _cycle_same_input <cycle_id> — rc 0 when this round ends with the records
# saying what they said and waiting on whom they did, the repository at the
# commit it was at, and the same members' turn limits raised, when the round
# before it ended: the next round would run on the same input (ADR-021 §4).
# What the records say is the done check's (_ZB_LW_SAID, read in the jq it
# already runs). Every round is judged (#2888): an inner loop's round 1 against
# its last round in the outer round before.
declare -gA _CYCLE_ROUND_INPUT=()
_cycle_same_input() {
    local _was="${_CYCLE_ROUND_INPUT[$1]:-}" _in="${_ZB_LW_SAID:-}|${_ZB_LW_WAITS:-}|" _s
    _CYCLE_ROUND_INPUT[$1]=""
    [[ -n "${_ZB_LW_SAID:-}" ]] || return 1
    # Raised or not is the whole of a turn limit: the raise is one step (base
    # and a half, capped at twice it; cycle-member-run.sh), never more.
    for _s in "${!_CYCLE_TURNS_BASE[@]}"; do (( ${_CYCLE_TIMEOUT_RUN[$_s]:-0} >= 1 )) && _in+="$_s "; done; _in+="|"
    _in+="$(git -C "${ZBUILD_REPO_ROOT:-$PWD}" rev-parse -q --verify HEAD 2>/dev/null)"
    _CYCLE_ROUND_INPUT[$1]="$_in"
    [[ "$_in" == "$_was" ]]
}

_cycle_check_max_iterations() {
    local iter="$1" max="$2"
    if ! [[ "$iter" =~ ^[0-9]+$ && "$max" =~ ^[0-9]+$ ]]; then
        _cycle_emit "cycle.metric.invalid" "iter=$iter" "max=$max" \
            "reason=non_numeric"
        return 0  # treat as terminate-now, fail-closed
    fi
    [[ "$iter" -ge "$max" ]]
}

# _cycle_stage_max_turns_v <var> <stage> — the turn limit <stage>'s calls run
# under, resolved as the router resolves it, without any escalation in force;
# 0 when it has none (#2458).
_cycle_stage_max_turns_v() {
    local -n _csmt="$1"; local _st="$2" _pd=""
    _csmt=0
    if ! declare -F _route_resolve_max_turns >/dev/null 2>&1; then
        local _csl="${BASH_SOURCE[0]%/*}/../../scripts/lib/stage-limits.sh"
        # shellcheck source=../../scripts/lib/stage-limits.sh
        [[ -f "$_csl" ]] && source "$_csl" 2>/dev/null
    fi
    declare -F _route_resolve_max_turns >/dev/null 2>&1 || return 0
    declare -F resolve_stage_plugin >/dev/null 2>&1 \
        && _pd="$(resolve_stage_plugin "$_st" 2>/dev/null || true)"
    _csmt="$(unset ZBUILD_ROUTER_MAX_TURNS_OVERRIDE; ZBUILD_CURRENT_STAGE="$_st" ZBUILD_PLUGIN_DIR="$_pd" ZBUILD_STAGE_FILE="" \
        _route_resolve_max_turns 2>/dev/null || true)"
    [[ "$_csmt" =~ ^[0-9]+$ ]] || _csmt=0
}

# ─── _cycle_apply_feedback <iter_next> <state_dir> ──────────────────────────
# Before the next iteration: the targeted-test hand-offs for the test stage.
# (Template feedback wires are retired, ADR-067 §1: every stage reads every
# stage's latest output under Records.)
_cycle_apply_feedback() {
    local state_dir="$2"   # $1 (the next iteration) is kept in the call shape

    # ADR-069 / #846: wire targeted-test artifacts for the next iter's test stage.
    # ZBUILD_TEST_RED_SET  → path to test-red-set.json from the just-completed run.
    # ZBUILD_TEST_CHANGED_FILES → comma-separated files_changed[] from build-output.json.
    # Both are exported (or unset when absent) so _test_run_inner on iter N+1 can
    # build the targeted set without querying the state dir itself.
    local _tr_red_set="$state_dir/artifacts/test-red-set.json"
    if [[ -f "$_tr_red_set" ]]; then
        export ZBUILD_TEST_RED_SET="$_tr_red_set"
    else
        unset ZBUILD_TEST_RED_SET 2>/dev/null || true
    fi
    # #2189: the files the members of the iteration just finished reported
    # changing — not a stage's file read by name.
    local _changed_csv
    _changed_csv="$(_cycle_reported_changed_files "${_CYCLE_LAST_VERDICTS_BLOB:-}")"
    if [[ -n "$_changed_csv" ]]; then
        export ZBUILD_TEST_CHANGED_FILES="$_changed_csv"
    else
        unset ZBUILD_TEST_CHANGED_FILES 2>/dev/null || true
    fi

    return 0
}
