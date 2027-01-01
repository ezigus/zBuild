#!/usr/bin/env bash
# tests/unit/test-wait-for-exit-test.sh — a test that signals a process waits for
# it with a limit (wait_for_exit, tests/lib/test-helpers.sh; #2639, ADR-012).
#
# run-tests-killed-tier-test.sh [SPEC-3] sent SIGTERM to the test runner and
# then waited for it with no limit. A runner that ignores the signal — the bug
# that test exists to catch — hung the test until CI killed the job (Coverage
# on #2633, over 480 s), with nothing saying why.
#
# [#2639/SPEC-3] a process that ends on its own: its exit status comes back
# [#2639/SPEC-3] a process that ends on the signal: 128 + the signal comes back
# [#2639/SPEC-3] a process that ignores the signal: 124 within the limit, and
#                it and everything under it are gone
# [#2903/SPEC-1] a run in a group of its own (set -m) whose first process exits
#                while another is still cleaning up: it returns only once the
#                whole group has ended, with the leader's status
# [#2903/SPEC-2] such a run that outlives the limit: 124, and the whole group
#                is gone
# [#2910/SPEC-W1] at its limit, wait_for_exit writes out every process still
#                running under the run: its id, what it is, what it is doing
#                and its processor use
# [#2918/SPEC-G1] wait_for_gone: a process the test did not start, killed, is
#                waited for until it is gone (0); one still running is 1 at the limit
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "wait_for_exit: a signalled process is waited for with a limit"
setup_test_env "test-wait-for-exit"

if ! declare -F wait_for_exit >/dev/null; then
    assert_fail "[#2639/SPEC-3] wait_for_exit exists" "not defined in tests/lib/test-helpers.sh"
    cleanup_test_env; print_test_results; exit 1
fi

# started <marker>: until the fixture has written its marker (10 s at most).
started() { local i; for (( i = 0; i < 200; i++ )); do [[ -e "$1" ]] && return 0; sleep 0.05; done; return 1; }

print_test_section "a process that ends on its own"
bash -c 'exit 7' &
_p=$!
_rc=0; wait_for_exit "$_p" 200 0.05 || _rc=$?
assert_eq "[#2639/SPEC-3] its exit status comes back" "7" "$_rc"

print_test_section "a process that ends on the signal"
_m="$TEST_TEMP_DIR/term.started"
bash -c 'touch "$1"; while :; do sleep 0.2; done' _ "$_m" &
_p=$!
if started "$_m"; then
    kill -TERM "$_p" 2>/dev/null
    _rc=0; wait_for_exit "$_p" 200 0.05 || _rc=$?
    assert_eq "[#2639/SPEC-3] 128 + SIGTERM comes back" "143" "$_rc"
else
    zb_test_kill_tree "$_p"; assert_fail "[#2639/SPEC-3] the fixture started" "no start marker"
fi

print_test_section "a process that ignores the signal, with a child that outlives it"
# The child ignores TERM too and runs until killed, and names itself in a file:
# only killing the whole tree, not just the parent, leaves nothing behind.
_m="$TEST_TEMP_DIR/ignore.started" _cf="$TEST_TEMP_DIR/ignore.child"
bash -c 'trap "" TERM
         bash -c "trap \"\" TERM; echo \$\$ > \"\$1\"; while :; do sleep 0.2; done" _ "$2" &
         while [[ ! -s "$2" ]]; do sleep 0.05; done
         touch "$1"; while :; do sleep 0.2; done' _ "$_m" "$_cf" &
_p=$!
if started "$_m"; then
    _child="$(cat "$_cf")"
    kill -TERM "$_p" 2>/dev/null
    _rc=0; wait_for_exit "$_p" 40 0.05 2> "$TEST_TEMP_DIR/ignore.report" || _rc=$?
    assert_eq "[#2639/SPEC-3] 124 comes back once the limit passes" "124" "$_rc"
    _rep="$(cat "$TEST_TEMP_DIR/ignore.report" 2>/dev/null)"
    # A process's own line: its id first, then parent, group, state, processor use, command.
    _own_line() { printf '^ +%s +[0-9]+ +[0-9]+ +[^ ]+ +[0-9.,]+ +.*bash' "$1"; }
    assert_contains_regex "[#2910/SPEC-W1] the report gives the process its line: state, processor use, command" "$_rep" "$(_own_line "$_p")"
    assert_contains_regex "[#2910/SPEC-W1] ...and its child, which ignored the signal too" "$_rep" "$(_own_line "$_child")"
    if [[ -r "/proc/$_child/status" || -d /proc/self ]]; then
        assert_contains "[#2910/SPEC-W1] ...and on Linux the signals each ignores and blocks" "$_rep" "SigIgn:"
    fi
    _gone() { kill -0 "$1" 2>/dev/null && echo alive || echo gone; }
    assert_eq "[#2639/SPEC-3] the process is gone" "gone" "$(_gone "$_p")"
    assert_eq "[#2639/SPEC-3] …and so is its child, which ignored the signal too" "gone" "$(_gone "$_child")"
else
    zb_test_kill_tree "$_p"; assert_fail "[#2639/SPEC-3] the fixture started" "no start marker"
fi

print_test_section "a run in a group of its own whose first process exits first"
# The run is a group (set -m): a leader that ends on the signal, and a member
# that cleans up on it for a while (as a script's EXIT trap gives up a claim)
# and names itself in a file. The check comes after the whole run has ended.
_run="$TEST_TEMP_DIR/run.sh"
cat > "$_run" <<'EOF'
m="$1"
member() { echo "$BASHPID" > "$m.member"; touch "$m"; while :; do sleep 0.05; done; }
case "$2" in
    clean)  ( trap 'sleep 0.3; touch "$m.cleaned"; exit 0' TERM; member ) & ;;
    ignore) ( trap '' TERM; member ) & ;;
esac
while [[ ! -e "$1" ]]; do sleep 0.05; done
while :; do sleep 0.05; done
EOF
_m="$TEST_TEMP_DIR/group.started"
set -m; bash "$_run" "$_m" clean & _p=$!; set +m
if started "$_m"; then
    kill -TERM -- -"$_p" 2>/dev/null
    _rc=0; wait_for_exit "$_p" 200 0.05 || _rc=$?
    assert_eq "[#2903/SPEC-1] the leader's status comes back" "143" "$_rc"
    assert_eq "[#2903/SPEC-1] it returns only once the member has cleaned up" "yes" "$([[ -e "$_m.cleaned" ]] && echo yes || echo no)"
else
    assert_fail "[#2903/SPEC-1] the fixture started" "no start marker"
fi
kill -KILL -- -"$_p" 2>/dev/null  # whatever is left of the group, on a red run too

print_test_section "a run in a group of its own that outlives the limit"
# The member ignores TERM and is no longer the leader's child once the leader
# is gone, so only the group reaches it.
_m="$TEST_TEMP_DIR/ignore-group.started"
set -m; bash "$_run" "$_m" ignore & _p=$!; set +m
if started "$_m"; then
    _member="$(cat "$_m.member")"
    kill -TERM -- -"$_p" 2>/dev/null
    _rc=0; wait_for_exit "$_p" 40 0.05 || _rc=$?
    assert_eq "[#2903/SPEC-2] 124 comes back once the limit passes" "124" "$_rc"
    assert_eq "[#2903/SPEC-2] the member is gone too" "gone" "$(kill -0 "$_member" 2>/dev/null && echo alive || echo gone)"
else
    assert_fail "[#2903/SPEC-2] the fixture started" "no start marker"
fi
kill -KILL -- -"$_p" 2>/dev/null  # whatever is left of the group, on a red run too

print_test_section "a value that names no process the test started"
# Run in a group of its own: an unguarded helper would KILL the group named by
# 0, which is the caller's own, and must take down only this probe.
for _bad in 0 "" x; do
    _o="$TEST_TEMP_DIR/bad-pid.out"
    set -m; ( _r=0; wait_for_exit "$_bad" 3 0.01 || _r=$?; printf '%s' "$_r" > "$_o" ) & _p=$!; set +m
    wait_for_exit "$_p" 200 0.05 || true
    assert_eq "[#2903/SPEC-4] wait_for_exit '$_bad' refuses at once, signalling nothing" "2" "$(cat "$_o" 2>/dev/null || echo killed)"
done

# ── [#2918/SPEC-G1] ──────────────────────────────────────────────────────────
# Processes this shell did not start: each subshell leaves its sleep behind.
( command -p sleep 600 & printf '%s' "$!" > "$TEST_TEMP_DIR/g1a" ); _g1a="$(<"$TEST_TEMP_DIR/g1a")"
( command -p sleep 600 & printf '%s' "$!" > "$TEST_TEMP_DIR/g1b" ); _g1b="$(<"$TEST_TEMP_DIR/g1b")"
kill -KILL "$_g1a" 2>/dev/null
_r1=0; wait_for_gone "$_g1a" || _r1=$?
_r2=0; wait_for_gone "$_g1b" 4 0.01 || _r2=$?
kill -KILL "$_g1b" 2>/dev/null; wait_for_gone "$_g1b" >/dev/null 2>&1
assert_eq "[#2918/SPEC-G1] a killed process not the test's own: waited for until gone; one still running: 1 at the limit" "0|1" "$_r1|$_r2"
# 0 is the caller's own group, always there: refused at once, as wait_for_exit does.
_r3=0; wait_for_gone 0 2 || _r3=$?; _r4=0; wait_for_gone "" 2 || _r4=$?
assert_eq "[#2918/SPEC-G1] wait_for_gone given 0 or nothing refuses at once" "2|2" "$_r3|$_r4"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
