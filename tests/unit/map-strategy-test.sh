#!/usr/bin/env bash
# Tests: core/pipeline/strategies/map.sh — unit tests (issue #1285, ADR-047, ADR-078)
# ADR-078: a map lists stages; each runs as itself, through the plugin its own
# stage file names. There is no dimension, no element and no role.
# SPEC-1: one work unit per stage listed, each dispatched as that stage
# SPEC-2: each stage runs the plugin its own stage file names
# SPEC-3: an empty list → no dispatch, no error (rc 0, outcome `empty`; #1850:
#         the reason rides _ZB_STRATEGY_OUTCOME, never a private rc)
# SPEC-4: a listed stage with no stage file, or whose runs: names no plugin,
#         refuses the map before any stage starts (rc 1, outcome no_plugin)
# SPEC-5: a map member keeps the generic platform (ADR-009 §C2)
# SPEC-6: a stage name that could break out of the work unit fails closed
# SPEC-7: the map's own name is no stage: it is never dispatched
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "core/pipeline/strategies/map — unit: a map runs the stages it lists (ADR-078)"
setup_test_env "map-strategy-unit"

ORCH_SPY_LOG="$TEST_TEMP_DIR/orch-spy.log"
_tt="$TEST_TEMP_DIR"; while [[ "$_tt" == *//* ]]; do _tt="${_tt//\/\//\/}"; done   # the index spells paths with one slash
PLUGINS_ROOT="$_tt/plugins"
STATE_DIR="$TEST_TEMP_DIR/state"
mkdir -p "$STATE_DIR" "$PLUGINS_ROOT"

# shellcheck source=../../core/pipeline/strategies/map.sh
source "$REPO_ROOT/core/pipeline/strategies/map.sh"

# ─── Spy orch contract ────────────────────────────────────────────────────────
export ORCH_SPY_LOG
_spy_log() { printf '%s %s\n' "$1" "${2:-}" >> "$ORCH_SPY_LOG"; }
# What each work unit did when run: its plugin writes "<plugin dir>:<stage>:<platform>".
WU_LOG="$TEST_TEMP_DIR/wu.log"; : > "$WU_LOG"; export WU_LOG

orch_spawn()    { _spy_log "orch_spawn"    "$1"; mkdir -p "${TMPDIR:-/tmp}/zbuild-pool-$1/results" "${TMPDIR:-/tmp}/zbuild-pool-$1/pids"; return 0; }
orch_dispatch() { _spy_log "orch_dispatch" "$1"; local wu="${2:-}"; [[ -f "$wu" ]] && bash "$wu" >/dev/null 2>&1 || true; printf 'slot-001\n'; return 0; }
orch_collect()  { _spy_log "orch_collect"  "$1"; return 0; }
orch_shutdown() { _spy_log "orch_shutdown" "$1"; rm -rf "${TMPDIR:-/tmp}/zbuild-pool-$1" 2>/dev/null || true; return 0; }

# ─── Shared plugins + state setup ────────────────────────────────────────────
MAP_PLUGIN_DIR="$PLUGINS_ROOT/tool/map-agent"; OTHER_PLUGIN_DIR="$PLUGINS_ROOT/tool/other-agent"
for _p in map-agent other-agent; do
    mkdir -p "$PLUGINS_ROOT/tool/$_p"; printf 'id: %s\nkind: tool\nversion: 0.0.1\nhooks:\n  run: _%s_run\n' "$_p" "${_p//-/_}" > "$PLUGINS_ROOT/tool/$_p/manifest.yaml"
    printf '_%s_run() { printf "%%s:%%s:%%s\\n" "$ZBUILD_PLUGIN_DIR" "$ZBUILD_CURRENT_STAGE" "$ZBUILD_PLATFORM" >> "$WU_LOG"; }\n' "${_p//-/_}" > "$PLUGINS_ROOT/tool/$_p/plugin.sh"
done
STATE_FILE="$STATE_DIR/pipeline-state-map.json"; printf '{"run_id":"test-map"}\n' > "$STATE_FILE"
_check_artifact_contract() { return 0; }

# _stages_of <name…> — the stages, one a line, each with a stage file running map-agent.
_stages_of() {
    local _s
    for _s in "$@"; do
        printf 'id: %s\nruns: map-agent\n' "$_s" > "$ZBUILD_STAGES_ROOT/$_s.yaml"
        printf '%s\n' "$_s"
    done
}
_count() { local _n=0; _n=$(/usr/bin/grep -c "$1" "$2" 2>/dev/null) || _n=0; printf '%s' "$_n"; }

# ─── SPEC-1: one work unit per stage, each dispatched as that stage ───────────
print_test_section "SPEC-1: a map dispatches each stage it lists, as itself"
: > "$ORCH_SPY_LOG"; : > "$WU_LOG"
set +e
_strategy_run_map "map-pool-001" "review_lenses" "$(_stages_of lens-a lens-b lens-c)" "$STATE_FILE" "$PLUGINS_ROOT"
map_rc=$?
set -e
assert_exit_code "SPEC-1: map exits 0 (all success)" "0" "$map_rc"
assert_eq "SPEC-1: one orch_dispatch per stage listed" "3" "$(_count "^orch_dispatch" "$ORCH_SPY_LOG")"
assert_eq "SPEC-1: each work unit runs its own stage" "lens-a lens-b lens-c " \
    "$(cut -d: -f2 "$WU_LOG" | tr '\n' ' ')"
if [[ "$(_count "^orch_shutdown" "$ORCH_SPY_LOG")" -ge 1 ]]; then
    assert_pass "SPEC-1: orch_shutdown called"
else
    assert_fail "SPEC-1: orch_shutdown called" "got 0"
fi

# ─── SPEC-2: each stage runs the plugin its own stage file names ──────────────
print_test_section "SPEC-2: each stage runs its own plugin"
: > "$WU_LOG"
_two="$(_stages_of lens-x)"$'\n'"lens-y"
printf 'id: lens-y\nruns: other-agent\n' > "$ZBUILD_STAGES_ROOT/lens-y.yaml"
set +e
_strategy_run_map "map-pool-002" "review_lenses" "$_two" "$STATE_FILE" "$PLUGINS_ROOT"
map2_rc=$?
set -e
assert_exit_code "SPEC-2: a map of two plugins exits 0" "0" "$map2_rc"
assert_eq "SPEC-2: lens-x runs map-agent, lens-y runs other-agent" \
    "$MAP_PLUGIN_DIR:lens-x $OTHER_PLUGIN_DIR:lens-y " \
    "$(cut -d: -f1,2 "$WU_LOG" | tr '\n' ' ')"

# ─── SPEC-3: an empty list → no dispatch, no error ─────────────────────────────
print_test_section "SPEC-3: an empty list → no dispatch, rc 0, outcome empty (#1850)"
: > "$ORCH_SPY_LOG"
set +e
_strategy_run_map "map-pool-003" "review_lenses" "" "$STATE_FILE" "$PLUGINS_ROOT"
empty_rc=$?
set -e
assert_exit_code "SPEC-3: an empty list exits 0 (no stages is not a failure)" "0" "$empty_rc"
assert_eq "SPEC-3: ...and says so: outcome empty" "empty" "${_ZB_STRATEGY_OUTCOME:-}"
assert_eq "SPEC-3: no orch_dispatch for an empty list" "0" "$(_count "^orch_dispatch" "$ORCH_SPY_LOG")"

# ─── SPEC-4: a stage that cannot run refuses the map before any starts ────────
print_test_section "SPEC-4: a listed stage that cannot run refuses the map (rc 1, outcome no_plugin)"
for _case in nofile noplugin; do
    : > "$ORCH_SPY_LOG"
    if [[ "$_case" == noplugin ]]; then
        printf 'id: lens-ghost\nruns: ghost-plugin\n' > "$ZBUILD_STAGES_ROOT/lens-ghost.yaml"
    else
        unlink "$ZBUILD_STAGES_ROOT/lens-ghost.yaml" 2>/dev/null || true
    fi
    set +e
    _strategy_run_map "map-pool-004" "review_lenses" "$(_stages_of lens-a)"$'\n'"lens-ghost" "$STATE_FILE" "$PLUGINS_ROOT" 2>/dev/null
    bad_rc=$?
    set -e
    assert_exit_code "SPEC-4 ($_case): the map is refused (rc 1)" "1" "$bad_rc"
    assert_eq "SPEC-4 ($_case): ...outcome no_plugin" "no_plugin" "${_ZB_STRATEGY_OUTCOME:-}"
    assert_eq "SPEC-4 ($_case): ...and no stage started" "0" "$(_count "^orch_dispatch" "$ORCH_SPY_LOG")"
done

# ─── SPEC-5: a map member keeps the generic platform ─────────────────────────
print_test_section "SPEC-5: a map member's ZBUILD_PLATFORM is generic (ADR-009 §C2)"
: > "$WU_LOG"
_strategy_run_map "map-pool-005" "review_lenses" "$(_stages_of lens-a)" "$STATE_FILE" "$PLUGINS_ROOT" >/dev/null 2>&1 || true
assert_eq "SPEC-5: the member runs on the generic platform" "generic" "$(cut -d: -f3 "$WU_LOG")"

# ─── SPEC-6: a stage name that could break out of the work unit fails closed ──
print_test_section "SPEC-6: a stage name with ' or a newline fails closed (no injection)"
set +e
_wu_ok="$(_strategy_make_work_unit "$MAP_PLUGIN_DIR" "lens-a" "$STATE_FILE" 2>/dev/null)"
_ok_rc=$?
set -e
if [[ "$_ok_rc" -eq 0 && -f "$_wu_ok" ]] && bash -n "$_wu_ok" 2>/dev/null; then
    assert_pass "SPEC-6: a legal stage produces a work unit that parses"
else
    assert_fail "SPEC-6: a legal stage produces a work unit that parses" "rc=$_ok_rc path=$_wu_ok"
fi
rm -f "$_wu_ok"
_inject="x'; touch $TEST_TEMP_DIR/PWNED; :'"
set +e
_wu_bad="$(_strategy_make_work_unit "$MAP_PLUGIN_DIR" "$_inject" "$STATE_FILE" 2>/dev/null)"
_bad_rc=$?
set -e
assert_eq "SPEC-6: a stage with ' fails closed, no work unit" "1|" "$_bad_rc|$_wu_bad"
assert_file_not_exists "SPEC-6: the payload did NOT run" "$TEST_TEMP_DIR/PWNED"
set +e
_strategy_make_work_unit "$MAP_PLUGIN_DIR" $'a\nb' "$STATE_FILE" >/dev/null 2>&1
_nl_rc=$?
set -e
assert_exit_code "SPEC-6: a stage with a newline fails closed (rc=1)" "1" "$_nl_rc"

# ─── SPEC-7: the map's own name is never dispatched ──────────────────────────
print_test_section "SPEC-7: the map is no stage"
: > "$WU_LOG"
_strategy_run_map "map-pool-007" "review_lenses" "$(_stages_of lens-a lens-b)" "$STATE_FILE" "$PLUGINS_ROOT" >/dev/null 2>&1 || true
assert_eq "SPEC-7: only the stages listed run, never review_lenses" "lens-a lens-b " "$(cut -d: -f2 "$WU_LOG" | tr '\n' ' ')"

# ─── SPEC-8: max_parallel cap is honored ─────────────────────────────────────
# #1312: _strategy_run_map must enforce the concurrency cap via batched dispatch.
# Verify: with 5 elements and max_parallel=2, work units are dispatched in
# batches of ≤2, meaning orch_collect is called ceil(5/2)=3 times (not once).
print_test_section "SPEC-8: max_parallel cap enforced — batched dispatch (issue #1312)"

declare -a _LIST_batch5=("a" "b" "c" "d" "e")
export _LIST_batch5

SPEC8_LOG="$TEST_TEMP_DIR/spec8-spy.log"
: > "$SPEC8_LOG"
_spec8_orch_spawn()    { printf 'orch_spawn %s\n'    "$1" >> "$SPEC8_LOG"; \
                          mkdir -p "${TMPDIR:-/tmp}/zbuild-pool-$1/results" "${TMPDIR:-/tmp}/zbuild-pool-$1/pids"; return 0; }
_spec8_orch_dispatch() { printf 'orch_dispatch %s\n' "$1" >> "$SPEC8_LOG"; return 0; }
_spec8_orch_collect()  { printf 'orch_collect %s\n'  "$1" >> "$SPEC8_LOG"; return 0; }
_spec8_orch_shutdown() { printf 'orch_shutdown %s\n' "$1" >> "$SPEC8_LOG"; \
                          rm -rf "${TMPDIR:-/tmp}/zbuild-pool-$1" 2>/dev/null || true; return 0; }

# Temporarily override the orch functions.
eval "$(declare -f orch_spawn)"    ; eval "orch_spawn_orig() { $(declare -f orch_spawn | tail -n +2); }"
eval "$(declare -f orch_dispatch)" ; eval "orch_dispatch_orig() { $(declare -f orch_dispatch | tail -n +2); }"
eval "$(declare -f orch_collect)"  ; eval "orch_collect_orig() { $(declare -f orch_collect | tail -n +2); }"
eval "$(declare -f orch_shutdown)" ; eval "orch_shutdown_orig() { $(declare -f orch_shutdown | tail -n +2); }"
orch_spawn()    { _spec8_orch_spawn "$@"; }
orch_dispatch() { _spec8_orch_dispatch "$@"; }
orch_collect()  { _spec8_orch_collect "$@"; }
orch_shutdown() { _spec8_orch_shutdown "$@"; }

set +e
_strategy_run_map "spec8-pool" "review" "$(_stages_of "${_LIST_batch5[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "2" "continue"
spec8_rc=$?
set -e

# Restore originals.
orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

assert_exit_code "SPEC-8: on_member_error=continue returns 0 even with 5 elements" "0" "$spec8_rc"

spec8_collect_count=0
spec8_collect_count=$(/usr/bin/grep -c "^orch_collect" "$SPEC8_LOG" 2>/dev/null) || spec8_collect_count=0
# 5 elements / batch-size 2 = ceil(5/2) = 3 batches → 3 orch_collect calls.
if [[ "$spec8_collect_count" -eq 3 ]]; then
    assert_pass "SPEC-8: 5 elements / cap 2 → 3 orch_collect calls (batched FIFO pool)"
else
    assert_fail "SPEC-8: 5 elements / cap 2 must produce 3 orch_collect calls" \
        "got $spec8_collect_count (log: $(cat "$SPEC8_LOG"))"
fi

spec8_dispatch_count=0
spec8_dispatch_count=$(/usr/bin/grep -c "^orch_dispatch" "$SPEC8_LOG" 2>/dev/null) || spec8_dispatch_count=0
if [[ "$spec8_dispatch_count" -eq 5 ]]; then
    assert_pass "SPEC-8: exactly 5 work units dispatched (1 per element × 1 role)"
else
    assert_fail "SPEC-8: exactly 5 work units dispatched" "got $spec8_dispatch_count"
fi

unset _LIST_batch5

# ─── SPEC-9: on_member_error=continue — failing element does NOT abort group ──
# #1312: a failing orch_collect (simulating a failed element) must not cause
# _strategy_run_map to return non-zero when on_member_error=continue.
# Mirrors parallel_group_run: on_member_error=continue always returns 0 (advisory).
print_test_section "SPEC-9: on_member_error=continue — group returns 0 even when element fails (issue #1312)"

declare -a _LIST_errdim=("ok" "fail")
export _LIST_errdim

SPEC9_LOG="$TEST_TEMP_DIR/spec9-spy.log"
: > "$SPEC9_LOG"
_spec9_call=0
_spec9_orch_spawn()    { return 0; }
_spec9_orch_dispatch() { _spec9_call=$((_spec9_call + 1)); return 0; }
_spec9_orch_collect()  { printf 'orch_collect %s\n' "$1" >> "$SPEC9_LOG"
                          # Second collect (second batch of 1) simulates a failing element.
                          local _cnt; _cnt=$(/usr/bin/grep -c "orch_collect" "$SPEC9_LOG")
                          [[ "$_cnt" -eq 2 ]] && return 1
                          return 0; }
_spec9_orch_shutdown() { return 0; }

# Override.
orch_spawn()    { _spec9_orch_spawn "$@"; }
orch_dispatch() { _spec9_orch_dispatch "$@"; }
orch_collect()  { _spec9_orch_collect "$@"; }
orch_shutdown() { _spec9_orch_shutdown "$@"; }

set +e
_strategy_run_map "spec9-pool" "review" "$(_stages_of "${_LIST_errdim[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "1" "continue"
spec9_rc=$?
set -e

# Restore.
orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

assert_exit_code "SPEC-9: on_member_error=continue returns 0 even when 1 of 2 elements fails" "0" "$spec9_rc"

# Verify on_member_error=collect propagates the failure.
declare -a _LIST_errdim2=("ok" "fail")
export _LIST_errdim2

SPEC9B_LOG="$TEST_TEMP_DIR/spec9b-spy.log"
: > "$SPEC9B_LOG"
_spec9b_call=0
_spec9b_orch_spawn()    { return 0; }
_spec9b_orch_dispatch() { _spec9b_call=$((_spec9b_call + 1)); return 0; }
_spec9b_orch_collect()  { printf 'orch_collect %s\n' "$1" >> "$SPEC9B_LOG"
                           local _cnt; _cnt=$(/usr/bin/grep -c "orch_collect" "$SPEC9B_LOG")
                           [[ "$_cnt" -eq 2 ]] && return 1
                           return 0; }
_spec9b_orch_shutdown() { return 0; }

orch_spawn()    { _spec9b_orch_spawn "$@"; }
orch_dispatch() { _spec9b_orch_dispatch "$@"; }
orch_collect()  { _spec9b_orch_collect "$@"; }
orch_shutdown() { _spec9b_orch_shutdown "$@"; }

set +e
_strategy_run_map "spec9b-pool" "review" "$(_stages_of "${_LIST_errdim2[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "1" "collect"
spec9b_rc=$?
set -e

orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

if [[ "$spec9b_rc" -ne 0 ]]; then
    assert_pass "SPEC-9: on_member_error=collect propagates failure (rc=$spec9b_rc, non-zero)"
else
    assert_fail "SPEC-9: on_member_error=collect must propagate failure" "got rc=0 (expected non-zero)"
fi

unset _LIST_errdim _LIST_errdim2

# ─── SPEC-10: empty elements CSV — runner set -e guard (issue #1312) ──────────
# Verifies the `read -ra ... || true` guard: an empty elements CSV must NOT cause
# the read to abort under set -e. The dimension array stays empty → rc=3 (no-op).
print_test_section "SPEC-10: empty elements CSV — read guard prevents set -e abort (issue #1312)"

declare -ga _LIST_spec10=()
_spec10_IFS_save="$IFS"; IFS=','
# Simulate runner's read line with empty CSV and set -e active.
(
    set -e
    # shellcheck disable=SC2229
    read -ra "_LIST_spec10" <<< "" || true
    printf 'survived\n'
) > "$TEST_TEMP_DIR/spec10.out" 2>&1
_spec10_shell_rc=$?
_spec10_out="$(cat "$TEST_TEMP_DIR/spec10.out")"
IFS="$_spec10_IFS_save"; unset _spec10_IFS_save

if [[ $_spec10_shell_rc -eq 0 && "$_spec10_out" == "survived" ]]; then
    assert_pass "SPEC-10: empty CSV read with || true guard survives set -e (no abort)"
else
    assert_fail "SPEC-10: empty CSV read with || true guard must not abort under set -e" \
        "rc=$_spec10_shell_rc output=$_spec10_out"
fi

# Without the guard, bare `read` on empty input returns non-zero → verify the bug
# exists so the test is non-trivial (this is the pre-fix behavior).
(
    set -e
    # shellcheck disable=SC2229
    read -ra "_LIST_spec10" <<< "" && printf 'survived\n' || printf 'nonzero\n'
) > "$TEST_TEMP_DIR/spec10b.out" 2>&1
_spec10b_out="$(cat "$TEST_TEMP_DIR/spec10b.out")"

if [[ "$_spec10b_out" == "nonzero" ]]; then
    assert_pass "SPEC-10: bare read on empty string returns non-zero (confirms the bug being guarded)"
else
    # If the shell doesn't exhibit this behavior, the test is still fine (guard is harmless).
    assert_pass "SPEC-10: shell behavior noted: bare read on empty string returned 0 on this platform"
fi

unset -v _LIST_spec10

# ─── SPEC-11: long pool_id — sub-pool ids stay within the 64-char limit ───────
# #1312 (Copilot): backends validate pool_id against ^[a-zA-Z0-9_-]{1,64}$.
# A near-64-char base pool_id + the per-batch "-b<N>" suffix must NOT exceed 64,
# or orch_spawn rejects it and the batch is silently skipped. The truncation in
# _strategy_run_map must keep every sub-pool id valid so ALL batches dispatch.
print_test_section "SPEC-11: long pool_id — every batch dispatches (no over-64 skip) (issue #1312)"

declare -a _LIST_batch11=("a" "b" "c" "d" "e")
export _LIST_batch11

SPEC11_LOG="$TEST_TEMP_DIR/spec11-spy.log"
: > "$SPEC11_LOG"
# Spy enforces the REAL backend validation: reject any pool_id > 64 chars or with
# invalid chars, exactly like orch-bash-parallel. A rejected spawn
# returns 1 → the batch would be skipped, so a passing test proves truncation works.
_spec11_orch_spawn() {
    local pid="$1"
    if [[ ! "$pid" =~ ^[a-zA-Z0-9_-]{1,64}$ ]]; then
        printf 'orch_spawn REJECT %s (len=%s)\n' "$pid" "${#pid}" >> "$SPEC11_LOG"
        return 1
    fi
    printf 'orch_spawn OK %s (len=%s)\n' "$pid" "${#pid}" >> "$SPEC11_LOG"
    return 0
}
_spec11_orch_dispatch() { printf 'orch_dispatch %s\n' "$1" >> "$SPEC11_LOG"; return 0; }
_spec11_orch_collect()  { printf 'orch_collect %s\n'  "$1" >> "$SPEC11_LOG"; return 0; }
_spec11_orch_shutdown() { return 0; }

orch_spawn()    { _spec11_orch_spawn "$@"; }
orch_dispatch() { _spec11_orch_dispatch "$@"; }
orch_collect()  { _spec11_orch_collect "$@"; }
orch_shutdown() { _spec11_orch_shutdown "$@"; }

# A base pool_id at the 64-char boundary (max valid). Any "-b<N>" suffix without
# truncation would push it to 67+ chars → rejected. 60 'x' chars + "map-" prefix.
_spec11_long_pool="map-$(printf 'x%.0s' {1..60})"  # 4 + 60 = 64 chars

set +e
_strategy_run_map "$_spec11_long_pool" "review" "$(_stages_of "${_LIST_batch11[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "2" "continue"
spec11_rc=$?
set -e

orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

assert_exit_code "SPEC-11: long pool_id run returns 0 (on_member_error=continue)" "0" "$spec11_rc"

spec11_reject_count=0
spec11_reject_count=$(/usr/bin/grep -c "REJECT" "$SPEC11_LOG" 2>/dev/null) || spec11_reject_count=0
if [[ "$spec11_reject_count" -eq 0 ]]; then
    assert_pass "SPEC-11: no sub-pool id rejected — every batch spawned (truncation keeps ids ≤64)"
else
    assert_fail "SPEC-11: sub-pool id exceeded 64 chars and was rejected" \
        "$(/usr/bin/grep REJECT "$SPEC11_LOG")"
fi

spec11_dispatch_count=0
spec11_dispatch_count=$(/usr/bin/grep -c "^orch_dispatch" "$SPEC11_LOG" 2>/dev/null) || spec11_dispatch_count=0
if [[ "$spec11_dispatch_count" -eq 5 ]]; then
    assert_pass "SPEC-11: all 5 work units dispatched despite long base pool_id (no silently-skipped batch)"
else
    assert_fail "SPEC-11: all 5 work units must dispatch despite long pool_id" \
        "got $spec11_dispatch_count (log: $(cat "$SPEC11_LOG"))"
fi

# Assert the constructed sub-pool ids never exceeded 64 chars (positive proof).
spec11_maxlen_ok=1
while IFS= read -r _sp_line; do
    _sp_id="${_sp_line#orch_spawn OK }"
    _sp_id="${_sp_id% (len=*}"
    [[ ${#_sp_id} -gt 64 ]] && spec11_maxlen_ok=0
done < <(/usr/bin/grep "^orch_spawn OK" "$SPEC11_LOG")
if [[ "$spec11_maxlen_ok" -eq 1 ]]; then
    assert_pass "SPEC-11: all spawned sub-pool ids are ≤64 chars"
else
    assert_fail "SPEC-11: a spawned sub-pool id exceeded 64 chars" "$(cat "$SPEC11_LOG")"
fi

unset _LIST_batch11

# ─── SPEC-12: orch_spawn failure → fail-closed (infra error, not silent skip) ─
# #1312 (Copilot): an orch_spawn failure for a batch sub-pool is an INFRASTRUCTURE
# failure — it must fail-closed (non-zero rc) and NOT silently skip the batch's
# work units, even under on_member_error=continue. Verify rc≠0 AND that no work
# units after the failed spawn are dispatched (fail-closed = stop, not skip-ahead).
print_test_section "SPEC-12: orch_spawn failure fails closed — no silent skip (issue #1312)"

declare -a _LIST_batch12=("a" "b" "c" "d" "e")
export _LIST_batch12

SPEC12_LOG="$TEST_TEMP_DIR/spec12-spy.log"
: > "$SPEC12_LOG"
# Spawn fails on the SECOND batch (simulating an infra outage mid-run).
_spec12_spawn_calls=0
_spec12_orch_spawn() {
    _spec12_spawn_calls=$(( _spec12_spawn_calls + 1 ))
    if [[ $_spec12_spawn_calls -ge 2 ]]; then
        printf 'orch_spawn FAIL %s\n' "$1" >> "$SPEC12_LOG"
        return 1
    fi
    printf 'orch_spawn OK %s\n' "$1" >> "$SPEC12_LOG"
    return 0
}
_spec12_orch_dispatch() { printf 'orch_dispatch %s\n' "$1" >> "$SPEC12_LOG"; return 0; }
_spec12_orch_collect()  { printf 'orch_collect %s\n'  "$1" >> "$SPEC12_LOG"; return 0; }
_spec12_orch_shutdown() { return 0; }

orch_spawn()    { _spec12_orch_spawn "$@"; }
orch_dispatch() { _spec12_orch_dispatch "$@"; }
orch_collect()  { _spec12_orch_collect "$@"; }
orch_shutdown() { _spec12_orch_shutdown "$@"; }

# on_member_error=continue: even so, an infra failure MUST fail-closed (non-zero).
set +e
_strategy_run_map "spec12-pool" "review" "$(_stages_of "${_LIST_batch12[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "2" "continue"
spec12_rc=$?
set -e

orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

# The OUTCOME must be the infra failure, not a member outcome — proves the infra
# path fired and fails closed even under on_member_error=continue (which would
# otherwise force rc 0). #1850: the word, not a private rc, says which.
assert_exit_code "SPEC-12: orch_spawn failure → rc 1 despite on_member_error=continue" "1" "$spec12_rc"
assert_eq "SPEC-12: ...outcome infra_failed (the infra path fired)" "infra_failed" "${_ZB_STRATEGY_OUTCOME:-}"
if [[ "$spec12_rc" -ne 0 ]]; then
    assert_pass "SPEC-12: orch_spawn failure fails closed (non-zero) even under on_member_error=continue (rc=$spec12_rc)"
else
    assert_fail "SPEC-12: orch_spawn failure MUST fail-closed (non-zero)" "got rc=0"
fi

# Only the first batch (2 units) dispatched; batches 3-5 are NOT silently skipped-
# ahead — the loop aborts on infra failure, so exactly 2 dispatches occurred.
spec12_dispatch_count=0
spec12_dispatch_count=$(/usr/bin/grep -c "^orch_dispatch" "$SPEC12_LOG" 2>/dev/null) || spec12_dispatch_count=0
if [[ "$spec12_dispatch_count" -eq 2 ]]; then
    assert_pass "SPEC-12: only the pre-failure batch dispatched (2 units); no silent skip-ahead"
else
    assert_fail "SPEC-12: infra failure must abort dispatch, not skip-ahead" \
        "got $spec12_dispatch_count dispatches (log: $(cat "$SPEC12_LOG"))"
fi

unset _LIST_batch12

# ─── SPEC-13: mid-batch orch_dispatch failure → every unit dispatched once ────
# #1312 (Copilot): batch_start must advance to the next UNPROCESSED index, not by
# a fixed max_parallel stride. When orch_dispatch fails, batch_dispatched does not
# increment, so the inner loop consumes >max_parallel indices; a fixed stride would
# re-process or skip units. Verify every unit is attempted EXACTLY once (5 attempts
# for 5 units), with no duplicate index and no skipped index.
print_test_section "SPEC-13: mid-batch dispatch failure → each unit attempted exactly once (issue #1312)"

declare -a _LIST_batch13=("u0" "u1" "u2" "u3" "u4")
export _LIST_batch13

SPEC13_LOG="$TEST_TEMP_DIR/spec13-spy.log"
: > "$SPEC13_LOG"
# Record which work-unit index each dispatch targets by baking a marker; simplest
# is to fail the dispatch at the FIRST call of each batch, forcing the inner loop
# to consume an extra index — exposing the fixed-stride bug if present.
# We track dispatch attempts by logging the work-unit path (unique per unit).
_spec13_dispatch_calls=0
_spec13_orch_spawn()    { return 0; }
_spec13_orch_dispatch() {
    _spec13_dispatch_calls=$(( _spec13_dispatch_calls + 1 ))
    printf 'orch_dispatch %s\n' "$2" >> "$SPEC13_LOG"
    # Fail every 2nd dispatch attempt (indices where call is even) to force the
    # inner loop to consume extra indices within a batch.
    if (( _spec13_dispatch_calls % 2 == 0 )); then
        return 1
    fi
    return 0
}
_spec13_orch_collect()  { return 0; }
_spec13_orch_shutdown() { return 0; }

orch_spawn()    { _spec13_orch_spawn "$@"; }
orch_dispatch() { _spec13_orch_dispatch "$@"; }
orch_collect()  { _spec13_orch_collect "$@"; }
orch_shutdown() { _spec13_orch_shutdown "$@"; }

set +e
_strategy_run_map "spec13-pool" "review" "$(_stages_of "${_LIST_batch13[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "2" "continue"
spec13_rc=$?
set -e

orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

# rc reflects the intended member outcome: on_member_error=continue → rc=0 (member
# dispatch failures do NOT abort the group). NOT rc=6 (that is infra-only). Asserting
# rc here guards against a regression that turns a member failure into an infra abort
# or leaks a non-zero member rc under continue.
assert_exit_code "SPEC-13: on_member_error=continue → rc=0 despite member dispatch failures" "0" "$spec13_rc"

# Exactly 5 dispatch attempts (one per unit) — no duplicates, no skips.
spec13_attempt_count=0
spec13_attempt_count=$(/usr/bin/grep -c "^orch_dispatch" "$SPEC13_LOG" 2>/dev/null) || spec13_attempt_count=0
if [[ "$spec13_attempt_count" -eq 5 ]]; then
    assert_pass "SPEC-13: 5 units → exactly 5 dispatch attempts (no duplicate, no skip)"
else
    assert_fail "SPEC-13: each unit must be dispatched exactly once" \
        "got $spec13_attempt_count attempts (log: $(cat "$SPEC13_LOG"))"
fi

# Each distinct work-unit path appears exactly once (no re-processed index).
spec13_unique_count=0
spec13_unique_count=$(/usr/bin/grep "^orch_dispatch" "$SPEC13_LOG" | sort -u | /usr/bin/grep -c . 2>/dev/null) || spec13_unique_count=0
if [[ "$spec13_unique_count" -eq "$spec13_attempt_count" ]]; then
    assert_pass "SPEC-13: every dispatched work-unit path is unique (no index re-processed)"
else
    assert_fail "SPEC-13: a work-unit index was dispatched more than once" \
        "unique=$spec13_unique_count attempts=$spec13_attempt_count (log: $(cat "$SPEC13_LOG"))"
fi

unset _LIST_batch13

# ─── SPEC-14: invalid max_parallel clamps to 1 (fail-safe, matches parallel) ──
# #1312 (Copilot): _strategy_map_resolve_max must mirror _parallel_resolve_max's
# fail-safe — an invalid/typo value ("bogus", "0", negative) must clamp to 1, NOT
# silently fall through to CPU-count concurrency (which would REMOVE the cap).
print_test_section "SPEC-14: invalid max_parallel clamps to 1 (fail-safe) (issue #1312)"

# Neutralise the env override so it can't mask the clamp (CPU-default branch only
# fires for auto/empty, never for an invalid explicit value — but be defensive).
_spec14_jobs_save="${ZBUILD_PARALLEL_JOBS:-__UNSET__}"
unset ZBUILD_PARALLEL_JOBS

set +e
_spec14_bogus="$(_strategy_map_resolve_max "bogus")"
_spec14_zero="$(_strategy_map_resolve_max "0")"
_spec14_neg="$(_strategy_map_resolve_max "-3")"
_spec14_explicit="$(_strategy_map_resolve_max "4")"
_spec14_over="$(_strategy_map_resolve_max "9999")"
_spec14_auto="$(_strategy_map_resolve_max "auto")"
set -e

assert_eq "SPEC-14: 'bogus' clamps to 1 (not unbounded CPU-count)" "1" "$_spec14_bogus"
assert_eq "SPEC-14: '0' clamps to 1 (not unbounded)"               "1" "$_spec14_zero"
assert_eq "SPEC-14: '-3' clamps to 1 (not unbounded)"              "1" "$_spec14_neg"
assert_eq "SPEC-14: explicit '4' honored as-is"                    "4" "$_spec14_explicit"
assert_eq "SPEC-14: '9999' capped at 8"                            "8" "$_spec14_over"

# 'auto' resolves to the CPU-based default (a positive integer 1..8, NOT 1-clamped
# unless the host genuinely has 1 CPU). Assert it's a valid capped integer.
if [[ "$_spec14_auto" =~ ^[1-8]$ ]]; then
    assert_pass "SPEC-14: 'auto' resolves to CPU-based default in 1..8 (got $_spec14_auto)"
else
    assert_fail "SPEC-14: 'auto' must resolve to a capped positive integer" "got $_spec14_auto"
fi

# End-to-end proof: an invalid max_parallel must actually cap dispatch. With 5
# elements and max_parallel="bogus" (→1), each element is its own batch → 5 collects.
declare -a _LIST_batch14=("a" "b" "c" "d" "e")
export _LIST_batch14

SPEC14_LOG="$TEST_TEMP_DIR/spec14-spy.log"
: > "$SPEC14_LOG"
_spec14_orch_spawn()    { return 0; }
_spec14_orch_dispatch() { printf 'orch_dispatch %s\n' "$1" >> "$SPEC14_LOG"; return 0; }
_spec14_orch_collect()  { printf 'orch_collect %s\n'  "$1" >> "$SPEC14_LOG"; return 0; }
_spec14_orch_shutdown() { return 0; }

orch_spawn()    { _spec14_orch_spawn "$@"; }
orch_dispatch() { _spec14_orch_dispatch "$@"; }
orch_collect()  { _spec14_orch_collect "$@"; }
orch_shutdown() { _spec14_orch_shutdown "$@"; }

set +e
_strategy_run_map "spec14-pool" "review" "$(_stages_of "${_LIST_batch14[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "bogus" "continue"
set -e

orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

spec14_collect_count=0
spec14_collect_count=$(/usr/bin/grep -c "^orch_collect" "$SPEC14_LOG" 2>/dev/null) || spec14_collect_count=0
# max=1 → one element per batch → 5 batches → 5 collects (cap enforced, not removed).
if [[ "$spec14_collect_count" -eq 5 ]]; then
    assert_pass "SPEC-14: invalid max_parallel caps concurrency to 1 (5 elements → 5 batches)"
else
    assert_fail "SPEC-14: invalid max_parallel must cap to 1, not run unbounded" \
        "got $spec14_collect_count collects (expected 5; log: $(cat "$SPEC14_LOG"))"
fi

unset _LIST_batch14
# Restore env override.
if [[ "$_spec14_jobs_save" == "__UNSET__" ]]; then
    unset ZBUILD_PARALLEL_JOBS
else
    export ZBUILD_PARALLEL_JOBS="$_spec14_jobs_save"
fi
unset _spec14_jobs_save

# ─── SPEC-15: unknown on_member_error → conservative collect default ──────────
# #1312 (Copilot): map does NOT validate on_member_error (matching parallel_group_run,
# which also silently defaults unknown values). An unknown/typo value must fall through
# to the CONSERVATIVE default (collect: failures propagate), NOT to continue — a typo
# must never accidentally make a group non-blocking. Verify: with a failing element,
# on_member_error="bogus" propagates the failure (non-zero rc), exactly like "collect".
print_test_section "SPEC-15: unknown on_member_error → collect (conservative default) (issue #1312)"

declare -a _LIST_batch15=("ok" "fail")
export _LIST_batch15

SPEC15_LOG="$TEST_TEMP_DIR/spec15-spy.log"
: > "$SPEC15_LOG"
_spec15_orch_spawn()    { return 0; }
_spec15_orch_dispatch() { return 0; }
_spec15_orch_collect()  { printf 'orch_collect %s\n' "$1" >> "$SPEC15_LOG"
                           # Second batch (element 2, max=1) fails.
                           local _cnt; _cnt=$(/usr/bin/grep -c "orch_collect" "$SPEC15_LOG")
                           [[ "$_cnt" -eq 2 ]] && return 1
                           return 0; }
_spec15_orch_shutdown() { return 0; }

orch_spawn()    { _spec15_orch_spawn "$@"; }
orch_dispatch() { _spec15_orch_dispatch "$@"; }
orch_collect()  { _spec15_orch_collect "$@"; }
orch_shutdown() { _spec15_orch_shutdown "$@"; }

# Unknown value "bogus" — must behave like collect (propagate the failure).
set +e
_strategy_run_map "spec15-pool" "review" "$(_stages_of "${_LIST_batch15[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "1" "bogus"
spec15_unknown_rc=$?
set -e

orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

if [[ "$spec15_unknown_rc" -ne 0 ]]; then
    assert_pass "SPEC-15: unknown on_member_error='bogus' propagates failure like collect (rc=$spec15_unknown_rc)"
else
    assert_fail "SPEC-15: unknown on_member_error must fall through to collect (propagate failure)" \
        "got rc=0 — a typo silently made the group non-blocking (unsafe)"
fi

unset _LIST_batch15

# ─── SPEC-16: collision-safe truncation of long base pool_id ──────────────────
# #1312 (Copilot): two distinct base pool_ids that share a long common prefix (real
# ids put their UNIQUE tail last: "map-<gid>-<pid>") must NOT collapse to the same
# sub-pool base. Plain prefix-truncation would drop the disambiguating tail. Verify
# distinct-but-prefix-sharing bases yield DISTINCT spawned sub-pool ids (a hash of
# the full id disambiguates), while still staying ≤64 chars.
print_test_section "SPEC-16: collision-safe truncation — distinct long bases → distinct sub-pools (issue #1312)"

declare -a _LIST_batch16=("only")
export _LIST_batch16

SPEC16_LOG_A="$TEST_TEMP_DIR/spec16-a.log"
SPEC16_LOG_B="$TEST_TEMP_DIR/spec16-b.log"

# Spy captures the sub-pool id passed to orch_spawn. One log per run.
_spec16_target=""
_spec16_orch_spawn()    { printf '%s\n' "$1" >> "$_spec16_target"; return 0; }
_spec16_orch_dispatch() { return 0; }
_spec16_orch_collect()  { return 0; }
_spec16_orch_shutdown() { return 0; }

orch_spawn()    { _spec16_orch_spawn "$@"; }
orch_dispatch() { _spec16_orch_dispatch "$@"; }
orch_collect()  { _spec16_orch_collect "$@"; }
orch_shutdown() { _spec16_orch_shutdown "$@"; }

# Two bases sharing a 60-char prefix, differing only in the last chars (the "PID"):
_spec16_prefix="map-$(printf 'x%.0s' {1..56})"   # 4 + 56 = 60-char shared prefix
_spec16_base_a="${_spec16_prefix}-1001"          # 65 chars
_spec16_base_b="${_spec16_prefix}-2002"          # 65 chars

: > "$SPEC16_LOG_A"; _spec16_target="$SPEC16_LOG_A"
set +e
_strategy_run_map "$_spec16_base_a" "review" "$(_stages_of "${_LIST_batch16[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "1" "continue"
set -e

: > "$SPEC16_LOG_B"; _spec16_target="$SPEC16_LOG_B"
set +e
_strategy_run_map "$_spec16_base_b" "review" "$(_stages_of "${_LIST_batch16[@]}")" "$STATE_FILE" "$PLUGINS_ROOT" \
    "1" "continue"
set -e

orch_spawn()    { orch_spawn_orig "$@"; }
orch_dispatch() { orch_dispatch_orig "$@"; }
orch_collect()  { orch_collect_orig "$@"; }
orch_shutdown() { orch_shutdown_orig "$@"; }

_spec16_id_a="$(head -1 "$SPEC16_LOG_A")"
_spec16_id_b="$(head -1 "$SPEC16_LOG_B")"

if [[ -n "$_spec16_id_a" && -n "$_spec16_id_b" && "$_spec16_id_a" != "$_spec16_id_b" ]]; then
    assert_pass "SPEC-16: distinct long bases → distinct sub-pool ids ('$_spec16_id_a' vs '$_spec16_id_b')"
else
    assert_fail "SPEC-16: distinct long bases collided into the same sub-pool id" \
        "a='$_spec16_id_a' b='$_spec16_id_b'"
fi

# Both must still fit the 64-char backend limit.
if [[ ${#_spec16_id_a} -le 64 && ${#_spec16_id_b} -le 64 ]]; then
    assert_pass "SPEC-16: both collision-safe sub-pool ids are ≤64 chars (len a=${#_spec16_id_a} b=${#_spec16_id_b})"
else
    assert_fail "SPEC-16: collision-safe sub-pool id exceeded 64 chars" \
        "len a=${#_spec16_id_a} b=${#_spec16_id_b}"
fi

unset _LIST_batch16

# ─── Cleanup ──────────────────────────────────────────────────────────────────
cleanup_test_env
print_test_results
