#!/usr/bin/env bash
# tests/unit/timeout-group-run-test.sh — a command run under a timeout leaves
# nothing behind, whatever the `timeout` binary does (#2563, ADR-059).
#
# Why: Ubuntu 26.04's Rust coreutils `timeout -k` KILLs only its direct child.
# The test runner, the acceptance check and build's summary run test files that
# way and relied on GNU `timeout` signalling the whole group; a test whose child
# ignores TERM outlived its timeout.
#
# G1 [change] zb_timeout_run under a child-only `timeout`: a grandchild that
#             ignores TERM is gone when it returns — known from the pipe it
#             held closing, never from a clock (#2655)
# G2 [guard]  it returns the command's own status, and a timed-out run is
#             non-zero
# G4 [change] a shell stopped (TERM) while zb_timeout_run waits leaves nothing
#             of its command running — known from the pipe its command held
#             closing; the shell still ends on the signal
# G5 [change] under a child-only `timeout`, a run whose shell starts its own
#             command in a group of its own (zb_timeout_run, as a test runner
#             does) leaves nothing of it running when the run times out
# G6 [change] a subshell stopped (TERM) while zb_timeout_run waits ends on the
#             signal, as it would have: the handler of the shell that started
#             it never runs there, and it goes on to nothing more
# G8 [change] a TERM that lands after zb_timeout_run arms its handler and
#             before it waits stops the command at once, not when the command
#             ends (a test runner's tier held 30 s, CI ubuntu)
# G7 [change] zb_timeout_run starts no process of its own: the processes a run
#             takes are the ones its command does (ADR-065)
# G3 [change] no engine site runs a command under the timeout prefix itself —
#             each goes through zb_timeout_run (the model call and the gh call
#             are listed: they kill their own groups, or start none)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a command run under a timeout leaves nothing behind (#2563)"
setup_test_env "timeout-group-run"

_STUB_BIN="$TEST_TEMP_DIR/stub-timeout-bin"; mkdir -p "$_STUB_BIN"
ln -sf "$REPO_ROOT/tests/lib/timeout-child-only-stub.sh" "$_STUB_BIN/timeout"
ln -sf "$REPO_ROOT/tests/lib/timeout-child-only-stub.sh" "$_STUB_BIN/gtimeout"
export PATH="$_STUB_BIN:$PATH"
# shellcheck source=../../scripts/lib/timeout-cmd.sh
source "$REPO_ROOT/scripts/lib/timeout-cmd.sh"

print_test_section "G1/G2"
GC="$TEST_TEMP_DIR/gc.pid"
_acceptance_timeout_prefix 1 1
# #2655 (ADR-059): the grandchild holds this read's pipe as its stdout, so the
# read ends only when every process holding it has exited — an event, no clock.
# A grandchild left alive keeps it open, and the runner's file timeout fails it.
rc=0
_g1="$(zb_timeout_run _ACCEPTANCE_TOUT bash -c "trap '' TERM; bash -c 'trap \"\" TERM; printf \"%s\\n\" \"\$\$\" > \"$GC\"; exec sleep 600' & wait" </dev/null 2>/dev/null; printf 'pipe-closed %s' "$?")"; rc="${_g1##* }"
_gc="$(cat "$GC" 2>/dev/null || true)"
assert_eq "[G1] the grandchild wrote its pid" "yes" "$([[ "$_gc" =~ ^[0-9]+$ ]] && echo yes || echo no)"
assert_eq "[G1] a grandchild that ignores TERM has exited: the pipe it held is closed" "pipe-closed" "${_g1% *}"
assert_eq "[G2] a timed-out run is non-zero" "yes" "$([[ $rc -ne 0 ]] && echo yes || echo no)"
_acceptance_timeout_prefix 30 1
rc=0; zb_timeout_run _ACCEPTANCE_TOUT bash -c 'exit 7' || rc=$?
assert_eq "[G2] the command's own status comes back" "7" "$rc"

print_test_section "G4: a stopped shell takes its command with it"
# A runner that starts each test file in a group of its own (zBuild's does) is
# itself stopped by the acceptance check's limit: its files must go with it.
G4D="$TEST_TEMP_DIR/g4"; mkdir -p "$G4D"
cat > "$G4D/m.sh" <<EOF
source "$REPO_ROOT/scripts/lib/timeout-cmd.sh"
_t=()
printf '%s' "\$\$" > "$G4D/m.pid"
zb_timeout_run _t bash -c 'printf "%s" "\$\$" > "$G4D/c.pid"; exec sleep 600'
EOF
_g4="$(
    bash "$G4D/m.sh" </dev/null 2>/dev/null &
    _m=$!
    for (( _i = 0; _i < 400; _i++ )); do [[ -s "$G4D/c.pid" ]] && break; sleep 0.05; done
    kill -TERM "$_m" 2>/dev/null
    _mrc=0; wait "$_m" || _mrc=$?
    printf 'shell-ended %s ' "$_mrc"
)"; printf '%s' "$_g4" > "$G4D/out"
assert_eq "[G4] its command wrote its pid" "yes" "$([[ "$(cat "$G4D/c.pid" 2>/dev/null)" =~ ^[0-9]+$ ]] && echo yes || echo no)"
assert_eq "[G4] the shell ends on the signal (143), and the pipe its command held is closed" "shell-ended 143 " "$_g4"

print_test_section "G5: a timed-out run takes its runner's own groups with it"
: > "$G4D/c.pid"
_acceptance_timeout_prefix 1 1
_g5="$(zb_timeout_run _ACCEPTANCE_TOUT bash -c "bash '$G4D/m.sh'; true" </dev/null 2>/dev/null; printf 'pipe-closed %s' "$?")"
assert_eq "[G5] the runner's command wrote its pid" "yes" "$([[ "$(cat "$G4D/c.pid" 2>/dev/null)" =~ ^[0-9]+$ ]] && echo yes || echo no)"
assert_eq "[G5] it has exited when the timed-out run returns: the pipe it held is closed" "pipe-closed" "${_g5% *}"

print_test_section "G6: a stopped subshell ends on the signal"
# A runner's tiers are subshells of a shell with a handler of its own; a tier
# stopped while it waits must not run that handler, nor its next file.
G6D="$TEST_TEMP_DIR/g6"; mkdir -p "$G6D"; : > "$G6D/log"
cat > "$G6D/m.sh" <<EOF
source "$REPO_ROOT/scripts/lib/timeout-cmd.sh"
_t=()
trap 'printf "handler %s\\n" "\$BASHPID" >> "$G6D/log"' TERM
( for _i in 1 2; do
      zb_timeout_run _t bash -c 'printf "%s" "\$\$" > "$G6D/c.pid"; exec sleep 600'
      printf 'after %s\n' "\$_i" >> "$G6D/log"
  done ) &
printf '%s' "\$!" > "$G6D/s.pid"
wait
EOF
bash "$G6D/m.sh" </dev/null >/dev/null 2>&1 &
_m=$!
for (( _i = 0; _i < 400; _i++ )); do [[ -s "$G6D/c.pid" && -s "$G6D/s.pid" ]] && break; sleep 0.05; done
_s="$(cat "$G6D/s.pid" 2>/dev/null)"
kill -TERM "$_s" 2>/dev/null
# The subshell ends: wait for it to be gone, at most 20 s.
for (( _i = 0; _i < 400; _i++ )); do kill -0 "$_s" 2>/dev/null || break; sleep 0.05; done
_g6alive=no; kill -0 "$_s" 2>/dev/null && _g6alive=yes
# Whatever is left is stopped here, so a red run leaves nothing behind.
kill -KILL "$_s" "$(cat "$G6D/c.pid" 2>/dev/null)" 2>/dev/null; wait "$_m" 2>/dev/null
assert_eq "[G6] the stopped subshell is gone" "no" "$_g6alive"
assert_eq "[G6] ...it ran no handler of its parent's, and no next file" "" "$(cat "$G6D/log")"

print_test_section "G8: a TERM before the wait stops the command at once"
# _ZB_TEST_HOLD_BEFORE_WAIT=<file> holds zb_timeout_run after it starts the
# command and before it waits ("<file>.at" marks it held) until <file> exists.
G8D="$TEST_TEMP_DIR/g8"; mkdir -p "$G8D"
cat > "$G8D/m.sh" <<EOF
source "$REPO_ROOT/scripts/lib/timeout-cmd.sh"
_t=()
( _ZB_TEST_HOLD_BEFORE_WAIT="$G8D/go" zb_timeout_run _t bash -c 'printf "%s" "\$\$" > "$G8D/c.pid"; exec sleep 600' ) &
printf '%s' "\$!" > "$G8D/s.pid"
wait
EOF
bash "$G8D/m.sh" </dev/null >/dev/null 2>&1 &
_m=$!
for (( _i = 0; _i < 400; _i++ )); do [[ -e "$G8D/go.at" && -s "$G8D/s.pid" && -s "$G8D/c.pid" ]] && break; sleep 0.05; done
_s="$(cat "$G8D/s.pid" 2>/dev/null)"
kill -TERM "$_s" 2>/dev/null
# Released at once: the handler runs as the hold's sleep returns, before it looks for the release.
: > "$G8D/go"
for (( _i = 0; _i < 200; _i++ )); do kill -0 "$_s" 2>/dev/null || break; sleep 0.05; done
_g8alive=no; kill -0 "$_s" 2>/dev/null && _g8alive=yes
kill -KILL "$_s" "$(cat "$G8D/c.pid" 2>/dev/null)" 2>/dev/null; wait "$_m" 2>/dev/null
assert_eq "[G8] it was held before its wait when the TERM came" "yes" "$([[ -e "$G8D/go.at" ]] && echo yes || echo no)"
assert_eq "[G8] the subshell held when the TERM came ends within 10 s of its release, its command stopped" "no" "$_g8alive"

print_test_section "G7: no process of its own"
# shellcheck source=../lib/fork-census.sh
source "$REPO_ROOT/tests/lib/fork-census.sh"
_TCMD="$REPO_ROOT/scripts/lib/timeout-cmd.sh"
fork_census_traced "$TEST_TEMP_DIR/g7a.trace" bash -c 'source "$1"; ( exec true ) & wait "$!"' _ "$_TCMD" >/dev/null 2>&1
fork_census_traced "$TEST_TEMP_DIR/g7b.trace" bash -c 'source "$1"; _t=(); zb_timeout_run _t true' _ "$_TCMD" >/dev/null 2>&1
assert_eq "[G7] a run under zb_timeout_run takes the processes a bare run of its command does" \
    "$(fork_census_processes "$TEST_TEMP_DIR/g7a.trace")" "$(fork_census_processes "$TEST_TEMP_DIR/g7b.trace")"

print_test_section "G3: one way to run under the timeout"
# A command position that expands the prefix array: "${X[@]}" bash|… or
# ${X[@]+"${X[@]}"} bash … — anything but building the array.
_hits="$(cd "$REPO_ROOT" && git grep -nE '("\$\{_[a-z_]*tout\[@\]\}"|\$\{_ACCEPTANCE_TOUT\[@\]\+"\$\{_ACCEPTANCE_TOUT\[@\]\}"\}) +(bash|exec|"\$)' \
    -- scripts core plugins ':!scripts/lib/timeout-cmd.sh' ':!core/router/route.sh' 2>/dev/null || true)"
assert_eq "[G3] no site runs a command under the timeout prefix itself" "" "$_hits"
_arr="$(cd "$REPO_ROOT" && git grep -nE 'runner=\("\$\{_ACCEPTANCE_TOUT\[@\]\}"' -- scripts core plugins 2>/dev/null || true)"
assert_eq "[G3] ...nor builds it into a runner it calls" "" "$_arr"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
