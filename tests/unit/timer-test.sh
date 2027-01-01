#!/usr/bin/env bash
# tests/unit/timer-test.sh — the engine's one timer (ADR-012 §3): every limit
# waits on it, and a test fires it at once instead of waiting a limit out.
#
# TM1 [change] zb_timer_wait returns when the test fires the limit by its name,
#     long before the limit; it marks itself armed first, so the test fires it
#     only once it waits
# TM2 [change] a limit the test never fires still ends at the limit: a test
#     never waits for ever
# TM3 [change] zb_timer_start starts the limit as a process of its own, gone
#     when the limit is reached: a caller waits on it beside its command
# TM4 [change] zb_timer_due says whether a limit set by zb_timer_deadline_v is
#     reached, and a test makes it reached by firing its name: the fire is used
#     up, and the limit stays reached for every later check
# TM5 [change] firing one limit leaves a limit of another name waiting
# TM6 [change] a fire is used up by the limit it reaches: the next limit of that
#     name waits until it is fired again
# TM7 [change] no engine code times a kill with a bare sleep: every limit,
#             a grace too, waits on the timer (ADR-012 §3)
# TM8 [change] a deadline is never shorter than its seconds: counted in whole
#             seconds, it ends no sooner than one more than asked
# TM9 [change] a limit runs on real time: a `sleep` first on PATH (a stand-in
#             that moves a simulated clock) is never what times it
# TM10 [change] a bounded wait a trapped signal cuts short goes on to its caller
# TM11 [change] the armed mark appears whole: never there and empty, so a test that
#     sees it reads what it holds, even when the limit is ended the moment after
#             under set -u: the wait that is cut short names no process
# TM14 [change] zb_timer_start marks its limit armed before it returns: the mark is
#     there even when its waiter is stopped before it ever runs (a loaded host)
# TM12 [change] clock-free (_ZB_TEST_NO_CLOCK, a folder the test runner gives each
#     file): a deadline never fired is never due, however long ago it was set;
#     fired, it is due
# TM13 [change] clock-free, an unfired wait waits until it is fired, or until its
#     folder is gone (the file it ran for has ended): never by the clock
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/timeout-cmd.sh
source "$REPO_ROOT/scripts/lib/timeout-cmd.sh"

# This file tests the timer's own clock as well: it runs outside the runner's
# clock-free mode, which TM12 and TM13 set for themselves.
unset _ZB_TEST_NO_CLOCK  # determinism-ok: it tests the timer's own clock
print_test_header "the engine's one timer: a test fires a limit at once"
setup_test_env "timer"

export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer"; mkdir -p "$_ZB_TEST_TIMER_DIR"

# ── TM1 ──────────────────────────────────────────────────────────────────────
( zb_timer_wait 600 call; : > "$TEST_TEMP_DIR/tm1.done" ) & _p=$!
wait_for_file "$_ZB_TEST_TIMER_DIR/call.armed"
assert_eq "[TM1] the limit marks itself armed while it waits" "armed|waiting" \
    "$([[ -e "$_ZB_TEST_TIMER_DIR/call.armed" ]] && echo armed)|$([[ -e "$TEST_TEMP_DIR/tm1.done" ]] && echo "done" || echo waiting)"
zb_test_timer_fire call
wait_for_exit "$_p" 200 >/dev/null 2>&1; _rc=$?
assert_eq "[TM1] fired by its name, a 600 s limit is reached at once" "0|done" \
    "$_rc|$([[ -e "$TEST_TEMP_DIR/tm1.done" ]] && echo "done")"

# ── TM2 ──────────────────────────────────────────────────────────────────────
( zb_timer_wait 0 never; : > "$TEST_TEMP_DIR/tm2.done" ) & _p=$!
wait_for_exit "$_p" 200 >/dev/null 2>&1
assert_eq "[TM2] a limit never fired still ends at the limit" "done" \
    "$([[ -e "$TEST_TEMP_DIR/tm2.done" ]] && echo "done")"

# ── TM3 ──────────────────────────────────────────────────────────────────────
_t=""; zb_timer_start _t 600 mutant
assert_eq "[TM3] the limit runs as a process of its own" "running" \
    "$(kill -0 "${_t:-none}" 2>/dev/null && echo running)"
wait_for_file "$_ZB_TEST_TIMER_DIR/mutant.armed"
zb_test_timer_fire mutant
wait_for_exit "${_t:-none}" 200 >/dev/null 2>&1; _rc=$?
assert_eq "[TM3] ...gone once the limit is reached" "0|gone" \
    "$_rc|$(kill -0 "${_t:-none}" 2>/dev/null && echo running || echo gone)"

# ── TM4 ──────────────────────────────────────────────────────────────────────
_d=""; zb_timer_deadline_v _d 600 orch
_due() { if zb_timer_due "$@"; then printf yes; else printf no; fi; }
_r="$(_due _d orch)"
assert_eq "[TM4] a 600 s limit just set is not reached" "no" "$_r"
zb_test_timer_fire orch
_r=no; zb_timer_due _d orch && _r=yes
assert_eq "[TM4] ...and is, once its name is fired" "yes" "$_r"
assert_eq "[TM4] ...the fire is used up" "gone" "$([[ -e "$_ZB_TEST_TIMER_DIR/orch" ]] && echo left || echo gone)"
assert_eq "[TM4] ...and the limit stays reached" "yes" "$(_due _d orch)"
zb_timer_deadline_v _d 0 other
assert_eq "[TM4] a limit of 0 s is reached at once" "yes" "$(_due _d other)"

# ── TM5 ──────────────────────────────────────────────────────────────────────
( zb_timer_wait 600 run; : > "$TEST_TEMP_DIR/tm5.done" ) & _p=$!
wait_for_file "$_ZB_TEST_TIMER_DIR/run.armed"
zb_test_timer_fire grace
_d=""; zb_timer_deadline_v _d 600 run
assert_eq "[TM5] firing another name leaves the limit waiting" "waiting|no" \
    "$([[ -e "$TEST_TEMP_DIR/tm5.done" ]] && echo "done" || echo waiting)|$(_due _d run)"
zb_test_timer_fire run
wait_for_exit "$_p" 200 >/dev/null 2>&1

# ── TM6 ──────────────────────────────────────────────────────────────────────
( zb_timer_wait 600 file; : > "$TEST_TEMP_DIR/tm6a.done"; zb_timer_wait 600 file; : > "$TEST_TEMP_DIR/tm6b.done" ) & _p=$!
wait_for_file "$_ZB_TEST_TIMER_DIR/file.armed"; zb_test_timer_fire file
wait_for_file "$TEST_TEMP_DIR/tm6a.done"; wait_for_file "$_ZB_TEST_TIMER_DIR/file.armed"
assert_eq "[TM6] the first limit is reached; the next of that name still waits" "done|waiting" \
    "$([[ -e "$TEST_TEMP_DIR/tm6a.done" ]] && echo "done")|$([[ -e "$TEST_TEMP_DIR/tm6b.done" ]] && echo "done" || echo waiting)"
zb_test_timer_fire file
wait_for_exit "$_p" 200 >/dev/null 2>&1
assert_eq "[TM6] ...until it is fired again" "done" "$([[ -e "$TEST_TEMP_DIR/tm6b.done" ]] && echo "done")"

# ── TM7 ──────────────────────────────────────────────────────────────────────
# A sleep with a kill (not the liveness check kill -0) on its line or the next
# three: a limit the timer does not run. A poll in a loop zb_timer_due ends is
# the timer's own.
_tm7="$(cd "$REPO_ROOT" && git ls-files -z -- 'core/*.sh' 'scripts/*.sh' 'plugins/*.sh' ':!*/tests/*' ':!scripts/lib/timeout-cmd.sh' \
    | xargs -0 awk 'FNR == 1 { left = 0; due = -9 } /^[ \t]*#/ { next }
        { k = $0; gsub(/kill[ \t]+-0/, "", k); sig = (k ~ /kill[ \t]+-/)
          if ($0 ~ /zb_timer_due/) due = FNR
          if (left > 0 && sig) { print at; left = 0 } else if (left > 0) left--
          if ($0 ~ /(^|[^A-Za-z_.])sleep[ \t]+["$0-9]/ && FNR - due > 3) { at = FILENAME ":" FNR; if (sig) print at; else left = 3 } }')"
assert_eq "[TM7] no kill is timed by a bare sleep" "" "$_tm7"

# ── TM8 ──────────────────────────────────────────────────────────────────────
unset _ZB_TEST_TIMER_DIR
_t8=$EPOCHSECONDS; _d8=0; zb_timer_deadline_v _d8 1 grace
assert_eq "[TM8] a 1 s deadline ends no sooner than 2 whole seconds on" "yes" "$( (( _d8 >= _t8 + 2 )) && echo yes || echo "no: $(( _d8 - _t8 ))")"

# ── TM9 ──────────────────────────────────────────────────────────────────────
_fk="$TEST_TEMP_DIR/fake-sleep"; mkdir -p "$_fk"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\n' "$TEST_TEMP_DIR/fake-sleep.log" > "$_fk/sleep"; chmod +x "$_fk/sleep"
: > "$TEST_TEMP_DIR/fake-sleep.log"
(
    _p9="$PATH"; PATH="$_fk:$PATH"; _t9=""; _a9=""
    zb_timer_start _t9 600 tm9
    # Until the timer is its program (or the stand-in has run): a bounded poll.
    for _i in {1..400}; do
        _a9="$(ps -o args= -p "$_t9" 2>/dev/null || true)"
        [[ "$_a9" == *600* || -s "$TEST_TEMP_DIR/fake-sleep.log" ]] && break
        command -p sleep 0.05
    done
    printf '%s' "$_a9" > "$TEST_TEMP_DIR/tm9.args"
    PATH="$_p9"
    kill "$_t9" 2>/dev/null; wait_for_exit "$_t9" >/dev/null 2>&1 || true
)
assert_eq "[TM9] the timer never runs the sleep first on PATH" "" "$(cat "$TEST_TEMP_DIR/fake-sleep.log")"
assert_eq "[TM9] ...and it is a real sleep of its seconds" "yes" "$(_a="$(cat "$TEST_TEMP_DIR/tm9.args")"; [[ "$_a" == *600* && "$_a" != *"$_fk"* ]] && echo yes || echo "no: $_a")"

# ── TM10 ─────────────────────────────────────────────────────────────────────
# A caller under set -u, as every stage runs, waits on a call with a limit; its
# TERM handler ends the call, as the router's does. The signal itself is real.
export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer"
cat > "$TEST_TEMP_DIR/tm10.sh" <<TM10
set -uo pipefail
source "$REPO_ROOT/scripts/lib/timeout-cmd.sh"
set -m; command -p sleep 600 & w=\$!; set +m
trap 'kill -KILL -- "-\$w" 2>/dev/null; : > "$TEST_TEMP_DIR/tm10.handled"' TERM
t=(600 none tm10)
zb_bound_wait t "\$w"
echo "after" > "$TEST_TEMP_DIR/tm10.out"
TM10
bash "$TEST_TEMP_DIR/tm10.sh" 2> "$TEST_TEMP_DIR/tm10.err" & _p=$!
wait_for_file "$_ZB_TEST_TIMER_DIR/tm10.armed"
kill -TERM "$_p" 2>/dev/null
wait_for_exit "$_p" 200 >/dev/null 2>&1
# No error from the timer: bash's own note on the job the trap killed is no error of it.
_e10="$(cat "$TEST_TEMP_DIR/tm10.err")"; [[ "$_e10" == *timeout-cmd.sh* ]] || _e10=""
assert_eq "[TM10] cut short by a trapped TERM, the wait returns to its caller, with no error from the timer" "handled|after|" \
    "$([[ -e "$TEST_TEMP_DIR/tm10.handled" ]] && echo handled)|$(cat "$TEST_TEMP_DIR/tm10.out" 2>/dev/null)|$_e10"

# ── TM11 ─────────────────────────────────────────────────────────────────────
# A pipe at the mark's place holds back any writer that opens the mark itself.
_m11="$_ZB_TEST_TIMER_DIR/tm11.armed"; mkfifo "$_m11"
zb_timer_wait 600 tm11 & _p11=$!
_s11=""; for (( _i = 0; _i < 100; _i++ )); do [[ -f "$_m11" ]] && { _s11="whole|$(<"$_m11")"; break; }; sleep 0.05; done
[[ -p "$_m11" ]] && cat "$_m11" > /dev/null
zb_test_timer_fire tm11; wait_for_exit "$_p11" 200 >/dev/null 2>&1
assert_eq "[TM11] the armed mark appears whole, holding its seconds" "whole|600" "${_s11%%|*}|${_s11##* }"

# ── TM14 ─────────────────────────────────────────────────────────────────────
_n14=0
for (( _k = 0; _k < 20; _k++ )); do
    _t14=""; zb_timer_start _t14 600 "tm14-$_k"; kill -KILL "$_t14" 2>/dev/null; wait "$_t14" 2>/dev/null
    [[ -s "$_ZB_TEST_TIMER_DIR/tm14-$_k.armed" ]] && _n14=$(( _n14 + 1 ))
done
assert_eq "[TM14] the limit is marked armed when zb_timer_start returns, though its waiter never ran" "20" "$_n14"
# ── TM12 ─────────────────────────────────────────────────────────────────────
_nc="$TEST_TEMP_DIR/noclock12"; mkdir -p "$_nc"
_r12="$( unset _ZB_TEST_TIMER_DIR; export _ZB_TEST_NO_CLOCK="$_nc"
    _d=0; zb_timer_deadline_v _d 0 tm12; _a=due; zb_timer_due _d tm12 || _a=waits
    : > "$_nc/tm12"; _b=due; zb_timer_due _d tm12 || _b=waits; printf '%s|%s' "$_a" "$_b" )"
assert_eq "[TM12] clock-free, a deadline of 0 seconds is not due until it is fired" "waits|due" "$_r12"
_nc="$TEST_TEMP_DIR/noclock12b"; mkdir -p "$_nc"
_r12="$( unset _ZB_TEST_TIMER_DIR; export _ZB_TEST_NO_CLOCK="$_nc"
    _d=0; zb_timer_deadline_v _d 600 tm12b; mv "$_nc" "$_nc.gone"; zb_timer_due _d tm12b && echo due || echo waits )"
assert_eq "[TM12] ...and due once its folder is gone, so no loop outlives the file" "due" "$_r12"

# ── TM13 ─────────────────────────────────────────────────────────────────────
_nc="$TEST_TEMP_DIR/noclock13"; mkdir -p "$_nc"
( unset _ZB_TEST_TIMER_DIR; export _ZB_TEST_NO_CLOCK="$_nc"; zb_timer_wait 0 tm13 ) & _p13=$!
_a13=armed; wait_for_file "$_nc/tm13.armed" 100 || _a13=unarmed
_b13=waits; wait_for_gone "$_p13" 20 && _b13=ended   # gone within the bound, or still waiting: never killed
: > "$_nc/tm13"; _c13=ended; wait_for_exit "$_p13" 200 >/dev/null 2>&1 || _c13=waits
assert_eq "[TM13] clock-free, a wait of 0 seconds is armed in the folder and waits until it is fired" "armed|waits|ended" "$_a13|$_b13|$_c13"
( unset _ZB_TEST_TIMER_DIR; export _ZB_TEST_NO_CLOCK="$_nc"; zb_timer_wait 0 tm13b ) & _p13=$!
wait_for_file "$_nc/tm13b.armed" 100 || true
mv "$_nc" "$_nc.gone"; _d13=ended; wait_for_exit "$_p13" 200 >/dev/null 2>&1 || _d13=waits   # at its bound it stops and reaps it
assert_eq "[TM13] ...and ends, unfired, once its folder is gone" "ended" "$_d13"

cleanup_test_env
print_test_results
