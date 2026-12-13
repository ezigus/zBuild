#!/usr/bin/env bash
# core/pipeline/runner-report.sh — stage timing, the status-comment sidecar, the run report
# Part of: core/pipeline/runner.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _runner_now_ms (#508) ───────────────────────────────────────────────────
# Millisecond wall clock. Honors ZBUILD_STAGE_IO_NOW_MS_OVERRIDE so goldens
# can pin the timestamp (same env var as stage-io.sh — single test contract;
# do NOT introduce a runner-specific override name). Non-numeric override is
# treated as unset (defensive: a stray export shouldn't crash the runner).
# Empty stdout on failure → caller renders "??:??:?? UTC" / "?s" — no crash.
_runner_now_ms() {
    local ovr="${ZBUILD_STAGE_IO_NOW_MS_OVERRIDE:-}"
    if [[ -n "$ovr" && "$ovr" =~ ^[0-9]+$ ]]; then
        printf '%s' "$ovr"
        return 0
    fi
    if [[ -n "${EPOCHREALTIME:-}" ]]; then
        local us="${EPOCHREALTIME/./}"
        printf '%s' $(( 10#${us} / 1000 ))
        return 0
    fi
    printf '%s' "$(( ${EPOCHSECONDS:-$(date -u +%s)} * 1000 ))"
}

_runner_status_comment_spawn() {
    local state_dir="$1" events_jsonl="$2" repo_root="${3:-$PWD}"
    _RUNNER_STATUS_COMMENT_PID=""
    # The explicit kill switch leaves NO trace — not even a log line. The
    # parity golden lists every file in the state dir, and every test runs
    # with the switch on (run-tests.sh); a "disabled" file there would be
    # noise in every fixture for a fact the operator already knows.
    [[ "${ZBUILD_STATUS_COMMENT:-1}" == "0" ]] && return 0
    local lib="$_ZBUILD_ROOT/scripts/lib/run-status-comment.sh"
    [[ -f "$lib" ]] || return 0
    # shellcheck source=../../scripts/lib/run-status-comment.sh
    source "$lib" 2>/dev/null || return 0
    rsc_enabled "$state_dir" "$repo_root" || return 0
    local slug; slug="$(zbuild_repo_slug "$repo_root" 2>/dev/null || true)"
    ( exec 3>&- 2>/dev/null
      exec bash "$lib" --events "$events_jsonl" --state-dir "$state_dir" \
           --parent-pid $$ --slug "$slug" --issue "${ZBUILD_ISSUE:-0}" \
           --run-id "${ZBUILD_RUN_ID:-}" --repo-root "$repo_root" ) \
        </dev/null >>"$state_dir/status-comment.log" 2>&1 &
    _RUNNER_STATUS_COMMENT_PID=$!
    return 0
}

# ─── _runner_early_exit_trap ─────────────────────────────────────────────────
# ADR-005 §1: the exit trap from the claim until main() sets its own — it frees
# what the run holds by then (the claim, the issue lock, the run-cap slot).
_runner_early_exit_trap() {
    trap '' INT TERM
    zbuild_claim_release
    zbuild_issue_lock_release || true
    zbuild_run_cap_release || true
}

# ─── _runner_status_comment_reap ─────────────────────────────────────────────
# Idempotent (clears the pid first) and rc-neutral (`return 0`, every line
# tolerant): it runs inside the EXIT trap under `set -e`, and the process exit
# status must never depend on GitHub. TERM, bounded wait, KILL backstop.
_runner_status_comment_reap() {
    local pid="${_RUNNER_STATUS_COMMENT_PID:-}"
    [[ -n "$pid" ]] || return 0
    _RUNNER_STATUS_COMMENT_PID=""
    if kill -0 "$pid" 2>/dev/null; then
        kill -TERM "$pid" 2>/dev/null || true
        local i
        for (( i = 0; i < ${ZBUILD_STATUS_COMMENT_REAP_TIMEOUT:-45} * 10; i++ )); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.1
        done
        kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || true
    return 0
}

# ─── _runner_now_short (#508) — HH:MM:SS UTC for stage banners ───────────────
# Returns ??:??:?? UTC when the underlying clock primitive yields nothing
# (defensive — the operator-visible banner still renders without crashing).
_runner_now_short() {
    local ms; ms="$(_runner_now_ms)"
    if [[ -z "$ms" || ! "$ms" =~ ^[0-9]+$ ]]; then
        printf '??:??:?? UTC'
        return 0
    fi
    local sec=$(( ms / 1000 ))
    local out
    # The shell's clock, in UTC (ADR-065 §5); the date forms stay as the fallback.
    TZ=UTC printf -v out '%(%H:%M:%S UTC)T' "$sec" 2>/dev/null && [[ -n "$out" ]] && { printf '%s' "$out"; return 0; }
    out="$(date -u -r "$sec" +'%H:%M:%S UTC' 2>/dev/null \
        || date -u -d "@$sec" +'%H:%M:%S UTC' 2>/dev/null \
        || printf '??:??:?? UTC')"
    printf '%s' "$out"
}

# ─── _runner_duration_token <stage> (#508) ───────────────────────────────────
# Format the elapsed duration since the start cache was populated. Mirrors
# stage-io.sh::_stage_io_render_duration's "<N.N>s" for sub-minute durations;
# for >= 60 s we use "<m>m<ss>s" so a slow stage doesn't render as "127.4s".
# Cache miss → "?s" (no crash).
_runner_duration_token() {
    local stage="$1"
    local start="${_RUNNER_STAGE_START_MS[$stage]:-}"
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

# ─── _runner_record_report <state_dir> <stage> <report-json> (#2189) ─────────
# Merge one dispatch's report into the run's record, artifacts/stage-reports.json
# (under artifacts/ so it is snapshotted and restored with the run): wiring
# files are unioned; owned files are kept per reporting stage, so the
# deny list can exempt the owner. Engine setup reads THIS record — never a
# stage's artifact by name. Best-effort: a failed merge leaves the prior record.
# Parallel members record concurrently, so the read-merge-write holds a mkdir
# lock (portable; flock is absent on stock macOS) — else a sibling's merge is lost.
# A lock left by a killed holder is reclaimed after 10s.
_runner_record_report() {
    local state_dir="$1" stage="$2" report="${3:-}"
    [[ -n "$state_dir" && -n "$stage" && -n "$report" && "$report" != "{}" ]] || return 0
    # Most stages report none of the setup fields — skip the lock and the jq fork.
    [[ "$report" == *'"owned_files"'* || "$report" == *'"wiring_files"'* ]] || return 0
    local rec="$state_dir/artifacts/stage-reports.json"
    local lock="$state_dir/.stage-reports.lock" _tries=0
    [[ -d "$state_dir/artifacts" ]] || mkdir -p "$state_dir/artifacts" 2>/dev/null || return 0
    # #2565: a lock held 10s was broken as a dead holder's, and a slow live one
    # (twelve parallel writers on a busy runner) lost a report. flock is freed
    # by the kernel when its holder dies, so it is never broken by hand.
    if declare -F zbuild_has_flock >/dev/null 2>&1 && zbuild_has_flock; then
        ( flock 9 || exit 0; _runner_report_merge "$rec" "$stage" "$report" ) \
            9>"$state_dir/.stage-reports.flock" 2>/dev/null || true
        return 0
    fi
    # Without flock: the lock records its holder and is broken only when that
    # holder is gone.
    local _held
    until mkdir "$lock" 2>/dev/null; do
        if (( ++_tries > ${_ZB_REPORT_LOCK_TRIES:-200} )); then
            _runner_report_lock_stale_v _held "$lock" && _runner_report_lock_break "$lock" "$_held"
            _tries=0
        fi
        sleep 0.05
    done
    printf '%s' "$BASHPID" > "$lock/pid" 2>/dev/null || true
    _runner_report_merge "$rec" "$stage" "$report"
    # Released only while it is still ours: a lock broken under a holder (2
    # minutes) may be another writer's by now.
    local _mine=""; IFS= read -r _mine 2>/dev/null < "$lock/pid" || true
    [[ "$_mine" == "$BASHPID" ]] && { rm -f "$lock/pid"; rmdir "$lock" 2>/dev/null; }
    return 0
}

# _runner_report_merge <record> <stage> <report> — the report merged into the
# record; called under the record's lock.
_runner_report_merge() {
    local rec="$1" tmp="$1.tmp.$BASHPID"
    [[ -s "$rec" ]] || printf '{}' > "$rec"
    if jq --arg s "$2" --argjson r "$3" '
            .wiring_files = ((.wiring_files // []) + ($r.wiring_files // []) | unique)
          | if ($r.owned_files // null) != null
              then .owned_files = ((.owned_files // {}) + {($s): ($r.owned_files | unique)})
              else . end' "$rec" > "$tmp" 2>/dev/null; then
        mv -f "$tmp" "$rec"
    else
        rm -f "$tmp"
    fi
    return 0
}

# _runner_report_lock_stale_v <var> <lock_dir> — rc 0 when the lock's holder is
# gone, its recorded pid (or "" when it has none) into <var>. A holder is gone
# when its pid is not running, or when the lock is older than any merge takes
# (2 minutes): a pid can be reused, and a lock between its mkdir and its pid
# write has none.
_runner_report_lock_stale_v() {
    local -n _rls="$1"; _rls=""
    IFS= read -r _rls 2>/dev/null < "$2/pid" || true
    if [[ "$_rls" =~ ^[0-9]+$ ]] && kill -0 "$_rls" 2>/dev/null; then
        [[ -n "$(find "$2" -maxdepth 0 -mmin +2 2>/dev/null)" ]] && return 0
        return 1
    fi
    [[ "$_rls" =~ ^[0-9]+$ ]] && return 0
    [[ -n "$(find "$2" -maxdepth 0 -mmin +2 2>/dev/null)" ]]
}

# _runner_report_lock_break <lock_dir> <pid judged gone> — moved aside first, so
# two waiters cannot both break it; put back when another holder took it since.
_runner_report_lock_break() {
    local _dead="$1.dead.$BASHPID" _now=""
    mv "$1" "$_dead" 2>/dev/null || return 0
    IFS= read -r _now 2>/dev/null < "$_dead/pid" || true
    # Put back only where nothing stands: mv onto a new lock would move it inside.
    if [[ "$_now" != "$2" ]]; then [[ -e "$1" ]] || mv "$_dead" "$1" 2>/dev/null || true; return 0; fi
    rm -rf "$_dead" 2>/dev/null
    return 0
}
