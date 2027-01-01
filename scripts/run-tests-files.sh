#!/usr/bin/env bash
# scripts/run-tests-files.sh — running one test file: the time bound, failure reports, the checkout guard, worker counts and serial pins.
# Sourced by scripts/run-tests.sh only, at the point its code ran there: a
# companion file for the 500-line cap (ADR-065), not a separate mechanism. It
# uses run-tests.sh's variables and runs in its shell.

# A wait a signal the runner traps cuts short reaps no job (ADR-012 §1): each wait
# here goes on until what it waits for has ended. _rt_wait_one leaves the pid of
# the job that ended in _RT_DONE, and is 1 when no job is left to wait for.
_RT_DONE=""
_rt_wait_one() {
    local _rc
    while :; do
        _RT_DONE="" _rc=0
        wait -n -p _RT_DONE 2>/dev/null || _rc=$?
        [[ -n "${_RT_DONE:-}" ]] && return 0
        (( _rc == 127 )) && return 1
    done
}
_rt_wait_all() { until wait 2>/dev/null; do :; done; }

# #2684 (ADR-065 §5): the order cache the harness learns from its own runs.
# Named (ZBUILD_TEST_ORDER_CACHE) → that file, `off` → none; the repository's
# own tests → the repository's cache; another test tree (a test's nested run)
# → none, so a test never writes a developer's cache. Each file run adds one
# `file <ms> <path>` line to _RT_ORDER_LOG; the run merges it on exit.
# shellcheck source=./lib/test-order-cache.sh
source "$SCRIPT_DIR/lib/test-order-cache.sh"
_RT_ORDER_CACHE="${ZBUILD_TEST_ORDER_CACHE:-}"
[[ "$_RT_ORDER_CACHE" == off ]] && _RT_ORDER_CACHE=""
_RT_ORDER_INSIDE=""
if [[ -z "${ZBUILD_TEST_ORDER_CACHE:-}" && "$TESTS_DIR" == "$REPO_ROOT/tests" && "$PLUGINS_DIR" == "$REPO_ROOT/plugins" ]]; then
  zb_test_order_cache_path_v _RT_ORDER_CACHE "$REPO_ROOT"
  _RT_ORDER_INSIDE=inside   # the default cache takes only the repository's own files
fi
# Every test file this run starts sees the cache off: a run it starts itself
# (a nested run) writes none unless it names one.
export ZBUILD_TEST_ORDER_CACHE=off
_RT_ORDER_LOG=""
if [[ -n "$_RT_ORDER_CACHE" ]]; then
  _RT_ORDER_LOG="$(mktemp -t zbuild-order.XXXXXX 2>/dev/null)" || _RT_ORDER_LOG=""
fi

# ADR-078 §3: each file's result lines and exit code, for scripts/test-results.sh.
# A run started inside a run, in the same working folder, keeps none, whatever its
# temp folder (a test tier's is not the run's, and its files share it): it never
# clears a folder another run writes to.
# shellcheck source=./lib/test-results-store.sh
source "$SCRIPT_DIR/lib/test-results-store.sh"
zb_test_results_store_v _RT_RESULTS
if [[ "$PWD" == "${ZBUILD_RESULTS_REPO:-}" ]]; then
  _RT_RESULTS=""
else
  rm -rf "$_RT_RESULTS"; mkdir -p "$_RT_RESULTS"
  export ZBUILD_RESULTS_REPO="$PWD"
fi

_rt_record_check() {
  [[ -n "$_RT_RESULTS" ]] || return 0
  printf '%s\t%s\t%s\n' "$3" "$2" "$1" > "$_RT_RESULTS/_check_${1// /_}.rc"
  [[ "$3" -eq 0 || -z "${4:-}" ]] || _rt_keep_tail "$4" "$_RT_RESULTS/_check_${1// /_}.tail"
}
# What starts is recorded failed and passes only when it finishes (ADR-078 §3):
# the run itself (id `run`) until a success path calls _rt_run_ended, and each
# file (_rt_run) until its exit code is written. A run or file killed, stopped
# or ended early never reads as a pass.
[[ -z "$_RT_RESULTS" ]] || printf '%s\n' "the run ended before it finished" > "$_RT_RESULTS/_check_run.tail"
[[ -z "$_RT_RESULTS" ]] || printf '1\tscripts/run-tests.sh\trun\n' > "$_RT_RESULTS/_check_run.rc"
# _rt_run_ended [rc] — the run reached its end; returns rc, so a caller keeps its
# status (under set -e, a caller catches a failing tier's rc to get here).
_rt_run_ended() { _rt_record_check run scripts/run-tests.sh 0; return "${1:-0}"; }

# _rt_order_note <t0> <file> — this run's log line for one file (the lib's writer).
_rt_order_note() { zb_test_order_note "${_RT_ORDER_LOG:-}" "$1" "$2"; }

# _rt_order_merge — merge this run's order log into the cache, once, from the
# top-level shell's exit (a tier's subshell runs no EXIT trap).
_rt_order_merge() {
  [[ -n "${_RT_ORDER_LOG:-}" && -n "${_RT_ORDER_CACHE:-}" ]] || return 0
  # A coverage run's times are its tracer's, not the tests': it merges nothing.
  if [[ -n "${_RT_COVERAGE_TRACE:-}" ]]; then
    rm -f "$_RT_ORDER_LOG" 2>/dev/null || true; _RT_ORDER_LOG=""; return 0
  fi
  zb_test_order_merge "$_RT_ORDER_LOG" "$_RT_ORDER_CACHE" "$REPO_ROOT" "$_RT_ORDER_INSIDE" || true
  rm -f "$_RT_ORDER_LOG" 2>/dev/null || true
  _RT_ORDER_LOG=""
}

# _rt_is_timeout_rc <rc> — true when the rc is the shape a killed file exits
# with (#1613). 124 = GNU timeout/gtimeout gave up; 137 = SIGKILL (128+9);
# 143 = SIGTERM (128+15), which is what the file sees when `timeout` signals it.
# A test that deliberately exits one of these is indistinguishable — accepted:
# the bound is the far likelier cause, and mislabelling a hang as an assertion
# failure is the failure mode this exists to stop.
_rt_is_timeout_rc() {
  case "${1:-}" in 124|137|143) return 0 ;; *) return 1 ;; esac
}

# Sole renderer of a summary note; concatenated, not IFS-joined (that join uses only IFS's first char and drops the space).
_rt_build_note() {
    local _sk="${1:-0}" _to="${2:-0}" _note=""
    [[ "${_sk:-0}" -gt 0 ]] && _note="$_sk skipped"
    [[ "${_to:-0}" -gt 0 ]] && _note="${_note:+$_note, }$_to timed out"
    [[ -n "$_note" ]] && printf ' (%s)' "$_note"
    return 0
}

# _rt_report_failure <tier> <file> <rc> <out_file> — emit the one-line marker for
# a non-passing file, then replay its captured output (#1613).
#
# A bound-exceeded file gets `TIMEOUT` naming the bound instead of `FAIL`, and its
# output is fenced with a warning: those assertions ran against a process being
# torn down, so they are noise, not findings. Conflating the two is what made
# #1609 unsolvable — two investigations chased fabricated assertion failures that
# were only a timeout, one of them filing a bogus durability bug against
# core/state/atomic.sh.
#
# The marker SHAPE is load-bearing: scripts/lib/test-output-read.sh matches
# `^<tier>: (FAIL|TIMEOUT) <path>`. Changing either side alone breaks the other.
_rt_report_failure() {
  local _name="$1" _file="$2" _rc="$3" _out="$4"
  if _rt_is_timeout_rc "$_rc"; then
    echo "$_name: TIMEOUT $_file (exceeded ${_RT_FILE_TIMEOUT}s, rc=$_rc)" >&2
    echo "--- output below ran against a process being killed at its time bound;" >&2
    echo "--- any assertion failures in it are UNTRUSTWORTHY (#1613) ---" >&2
  else
    echo "$_name: FAIL $_file" >&2
  fi
  [[ -n "$_out" && -f "$_out" ]] && { cat "$_out" >&2 || true; }
  return 0
}

# _rt_run <test_file> <out_file> — run one test file in isolation:
#   - stdin from /dev/null  → a file that reads stdin gets EOF, never blocks
#   - fd 3 → /dev/null      → #586 stage-io load-time guard (LOAD-BEARING)
#   - time-bounded          → a hung/looping file is killed (rc 124/137/143),
#                             which lands in the caller's failure branch (the
#                             honest outcome for a hang), never an infinite wait
#                             — reported as TIMEOUT, not FAIL (#1613)
# Returns the child's exit code.
# Optional 3rd arg: a per-invocation trace file. When set, fd 8 is opened to it
# so a child bash with BASH_XTRACEFD=8 (coverage mode — see --coverage-trace
# below) writes its xtrace there. One file per test means parallel workers never
# share one trace handle, which is what corrupted coverage before (#993).
#
# 8, not 9. Fd 9 is this repo's flock descriptor — core/state/atomic.sh,
# core/event-bus/event-bus.sh (twice per emit), core/router/route.sh and three
# plugins all do `) 9>"$lock_file"`. With BASH_XTRACEFD=9 those subshells
# re-point the tracer at their own LOCK FILE, so bash writes the whole trace of
# each critical section into it — measured at 33 bytes for a two-line probe, and
# the event bus locks on every event. The I/O lands inside the held lock, so
# every waiter queues behind it. That is what timed out the Coverage job on a
# test whose own assertions all passed: not a slow tracer, a tracer
# writing the trace into files that are not trace files. Fd 3 (stage-io) is
# also taken, and bash REJECTS any BASH_XTRACEFD outside 3-9 outright
# ("invalid value for trace file descriptor"), silently falling back to stderr —
# so 10+ is not an option however free it looks. That leaves 4-8; 8 is the one
# furthest from stage-io. tests/unit/coverage-trace-fd-collision-test.sh pins
# both constraints: in range, and not redirected by engine code.
# _rt_checkout_state → "<HEAD> <branch> <tracked-tree-hash>" of REPO_ROOT, or
# "nogit" when REPO_ROOT is not a repository (the pipeline's rsync'd staging
# tree). Read before and after every test file: the pair disagreeing is the one
# fact that catches a fixture running in the real checkout, whatever the route
# in — a cd that failed, an unset TEST_TEMP_DIR, a wrong variable (#2103).
# #2126: reads only. `git diff HEAD` refreshes a stat-stale index, which takes
# .git/index.lock in the REAL checkout before and after every test file — under
# the parallel pool that lock was a write-boundary violation for whichever
# integration test was sweeping at that moment. The refresh runs against a
# private copy of the index (GIT_INDEX_FILE), so the checkout's own index is
# never locked or rewritten by the runner.
_rt_checkout_state() {
  local _h _b _t _idx _tmp
  _h="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null)" || { printf 'nogit'; return 0; }
  _b="$(git -C "$REPO_ROOT" symbolic-ref --short -q HEAD 2>/dev/null || printf 'detached')"
  _idx="$(git -C "$REPO_ROOT" rev-parse --git-path index 2>/dev/null)"
  [[ "$_idx" != /* ]] && _idx="$REPO_ROOT/$_idx"
  _tmp="$(mktemp -t zbuild-rt-index.XXXXXX 2>/dev/null)" || _tmp=""
  if [[ -n "$_tmp" && -f "$_idx" ]] && cp "$_idx" "$_tmp" 2>/dev/null; then
    _t="$(GIT_INDEX_FILE="$_tmp" git -C "$REPO_ROOT" diff HEAD --name-only 2>/dev/null | cksum | cut -d' ' -f1)"
  else
    _t="$(git -C "$REPO_ROOT" diff HEAD --name-only 2>/dev/null | cksum | cut -d' ' -f1)"
  fi
  [[ -n "$_tmp" ]] && rm -f "$_tmp"
  printf '%s %s %s' "$_h" "$_b" "$_t"
}

# _rt_checkout_guard <before> <after> <test_file> <out_file> → 0 if unchanged;
# otherwise appends the diagnosis to <out_file> and returns 1.
_rt_checkout_guard() {
  [[ "$1" == "$2" ]] && return 0
  local _b0 _b1 _h0 _h1 _t0 _t1
  read -r _h0 _b0 _t0 <<< "$1"; read -r _h1 _b1 _t1 <<< "$2"
  {
    echo "run-tests: $3 mutated the checkout at $REPO_ROOT (#2103, ADR-058) —"
    [[ "$_h0" != "$_h1" ]] && echo "  HEAD ${_h0:0:8} -> ${_h1:0:8}"
    [[ "$_b0" != "$_b1" ]] && echo "  branch $_b0 -> $_b1"
    [[ "$_t0" != "$_t1" ]] && echo "  tracked working tree changed"
    echo "  a test fixture ran its git commands in the real checkout instead of its temp repo."
    echo "  In the parallel tier the culprit may be another file that ran concurrently with"
    echo "  this one. The checkout is NOT restored — inspect it before running anything else."
  } >> "$4" 2>/dev/null
  return 1
}

_rt_run() {
  local _st0 _st1 _guard_rc=0 _rk="${_RT_RESULTS:+$_RT_RESULTS/${1//\//_}}"
  local -x ZBUILD_RESULT_LINES="${_rk:+$_rk.lines}"
  [[ -z "$_rk" ]] || { : > "$ZBUILD_RESULT_LINES"; printf '1\t%s\n' "$1" > "$_rk.rc"; printf 'it never finished\n' > "$_rk.tail"; }
  _st0="$(_rt_checkout_state)"
  _rt_run_inner "$@" || _guard_rc=$?
  _st1="$(_rt_checkout_state)"
  # A changed checkout is a failure even when the file's own rc was 0 — but a
  # timeout rc is kept, since that outcome is reported differently (#1613).
  if ! _rt_checkout_guard "$_st0" "$_st1" "$1" "$2"; then
    [[ "$_guard_rc" -eq 0 ]] && _guard_rc=1
  fi
  [[ -z "$_rk" ]] || printf '%s\t%s\n' "$_guard_rc" "$1" > "$_rk.rc"
  [[ -z "$_rk" || "$_guard_rc" -eq 0 ]] || _rt_keep_tail "$2" "$_rk.tail"
  return "$_guard_rc"
}

# _rt_record_check <id> <file> <rc> [output] — a check of the suite that is no
# test file (the lint tier, the mutation run) as a test of its own in the store,
# named by the file that declares it (ADR-078 §3); a failed one keeps its
# output's tail as its reason.


# _rt_print_aborts — each tier that gave no result (#1662): its line, and a
# failed check of its own, so the result never reads as a pass without it.
# Reads run-tests.sh's _rt_abort_lines.
# shellcheck disable=SC2154
_rt_print_aborts() {
  local l
  for l in "${_rt_abort_lines[@]}"; do
    printf '%s\n' "$l"
    [[ -n "$_RT_RESULTS" && "$l" =~ tier\ ([A-Za-z0-9_-]+) ]] || continue
    printf '%s\n' "$l" > "$_RT_RESULTS/_check_tier_${BASH_REMATCH[1]}.out"
    _rt_record_check "tier ${BASH_REMATCH[1]}" scripts/run-tests.sh 1 "$_RT_RESULTS/_check_tier_${BASH_REMATCH[1]}.out"
  done
}

# _rt_run_mutation — the mutation run, recorded as a check.
_rt_run_mutation() {
  local _mrc=0
  bash "$SCRIPT_DIR/run-mutation.sh" || _mrc=$?
  _rt_record_check mutation scripts/run-mutation.sh "$_mrc"
  return "$_mrc"
}

# _rt_files_checks [file...] — a --files run given a check's file runs the check
# (ADR-078 §3–§4): package.json the lint tier, scripts/run-mutation.sh the mutation run.
_rt_files_checks() {
  local f rc=0
  for f in "$@"; do
    case "$f" in
      package.json) declare -F run_lint_tier >/dev/null || source "$SCRIPT_DIR/run-tests-tiers.sh"; run_lint_tier || rc=1 ;;
      scripts/run-mutation.sh) _rt_run_mutation || rc=1 ;;
    esac
  done
  return "$rc"
}

# _rt_keep_tail <output> <tail_file> — a failed file's last 6 non-blank output
# lines, on one line (⏎ between), colour and tabs taken out: the results
# command's reason a file stopped (ADR-078 §3). Builtins only: no process.
_rt_keep_tail() {
  local -a _l=(); local _x _t="" _i _n=0 _esc=$'\e'
  mapfile -t _l 2>/dev/null < "$1" || return 0
  for (( _i = ${#_l[@]} - 1; _i >= 0 && _n < 6; _i-- )); do
    _x="${_l[_i]//$'\t'/ }"; _x="${_x//$'\r'/}"
    while [[ "$_x" =~ $_esc\[[0-9\;]*[A-Za-z] ]]; do _x="${_x/"${BASH_REMATCH[0]}"/}"; done
    [[ "$_x" =~ [^[:space:]] ]] || continue
    _t="$_x${_t:+ ⏎ $_t}"; _n=$((_n + 1))
  done
  printf '%s' "$_t" > "$2" 2>/dev/null || true
}

# _rt_noclock — run in each test file's own process before it starts: the file
# runs clock-free, in its own timer folder, never the one its runner was given.
_rt_noclock() { unset _ZB_TEST_TIMER_DIR _ZB_TOUT_PRE _ZB_TEST_NO_CLOCK; [[ -z "${_rt_nc:-}" ]] || export _ZB_TEST_NO_CLOCK="$_rt_nc"; }
_rt_run_inner() {
  # Each file's limit is named for it, so a test fires the one it means (ADR-012 §3).
  _rt_tout[2]="test-file-${1##*/}"
  # Each file runs clock-free, in a timer folder of its own, gone when it ends:
  # a limit it never fires ends only with the file's own limit (ADR-012 §3).
  local _ZB_TOUT_PRE=_rt_noclock _rt_nc=""
  _rt_nc="$(mktemp -d "${_RT_NC_ROOT:-${TMPDIR:-/tmp}}/f.XXXXXX" 2>/dev/null)" \
      || { _rt_nc=""; printf 'run-tests: no timer folder for %s: its limits run on the clock\n' "$1" >&2; }
  # #1058 Phase A: per-test-file wall-clock instrumentation. Entirely gated on
  # ZBUILD_TEST_TIMING_FILE being set+non-empty — when unset this function's
  # behavior + output is byte-identical to the pre-#1058 version (the parallel
  # path's byte-identical-output guarantee depends on this). EPOCHREALTIME is a
  # bash builtin (free, no fork); the unset path also appends the order log's
  # one line (#2684), with builtins only (the timer folder costs a mktemp and an rm). The
  # timing append never affects the test rc (`|| true`) — instrumentation must
  # never turn a green run red.
  if [[ -z "${ZBUILD_TEST_TIMING_FILE:-}" ]]; then
    local _o0="$EPOCHREALTIME" _orc=0
    if [[ -n "${3:-}" ]]; then
      zb_timeout_run _rt_tout bash "$1" </dev/null 3>/dev/null 8>"$3" >"$2" 2>&1 || _orc=$?
    else
      zb_timeout_run _rt_tout bash "$1" </dev/null 3>/dev/null >"$2" 2>&1 || _orc=$?
    fi
    _rt_order_note "$_o0" "$1"
    [[ -z "$_rt_nc" ]] || rm -rf "$_rt_nc"
    return "$_orc"
  fi
  local _t0 _t1 _rc=0
  # CPU time as well as wall-clock. The two answer different questions and the
  # difference is the whole diagnosis: when the unit tier's total work doubled
  # (1,631s -> 3,242s of file time at a constant 4.0x parallelism), wall-clock
  # alone could not say whether more work was being done or more time spent
  # waiting — and those have opposite fixes. Six explanations of the Coverage
  # timeout (#2090) were guesses for want of this number.
  #
  # user vs sys stay SEPARATE deliberately: user is computation, sys is
  # fork/exec and syscalls. A local run of the slowest file measures
  # real 150.12 / user 52.32 / sys 81.24 — kernel time 1.55x user, i.e. the cost
  # is spawning processes, not computing. Collapsing them to one figure would
  # hide exactly that.
  #
  # `times` is a bash BUILTIN reporting cumulative CHILD cpu, so this costs no
  # fork — which matters in a function whose own overhead is under measurement.
  # Redirected to a file, NOT captured with $( ) or piped: both run `times` in
  # a subshell, which has reaped no children and therefore reports 0.000s. That
  # is the third time a subshell boundary has silently voided a measurement in
  # this file's history; the SPEC-2 "non-zero for a fork-heavy file" assertion
  # exists to catch exactly it.
  local _cpuf="${ZBUILD_TEST_TIMING_FILE}.cpu.$$"
  local _c0 _c1
  times > "$_cpuf" 2>/dev/null || true
  _c0="$(tail -1 "$_cpuf" 2>/dev/null || true)"
  _t0="$EPOCHREALTIME"
  if [[ -n "${3:-}" ]]; then
    zb_timeout_run _rt_tout bash "$1" </dev/null 3>/dev/null 8>"$3" >"$2" 2>&1 || _rc=$?
  else
    zb_timeout_run _rt_tout bash "$1" </dev/null 3>/dev/null >"$2" 2>&1 || _rc=$?
  fi
  _t1="$EPOCHREALTIME"
  _rt_order_note "$_t0" "$1"
  [[ -z "$_rt_nc" ]] || rm -rf "$_rt_nc"
  times > "$_cpuf" 2>/dev/null || true
  _c1="$(tail -1 "$_cpuf" 2>/dev/null || true)"
  rm -f "$_cpuf" 2>/dev/null || true
  # `times` prints "<user> <sys>" as 0m0.000s pairs; convert to ms and delta.
  awk -v a="$_c0" -v b="$_c1" -v p="$1" '
    function ms(x,   m,s) { split(x, t, "m"); m=t[1]; s=t[2]; sub(/s$/,"",s); return (m*60+s)*1000 }
    BEGIN {
      split(a, A, /[ \t]+/); split(b, B, /[ \t]+/)
      u = ms(B[1]) - ms(A[1]); y = ms(B[2]) - ms(A[2])
      if (u < 0) u = 0; if (y < 0) y = 0
      printf "cpu %d %d %s\n", u, y, p
    }' >> "$ZBUILD_TEST_TIMING_FILE" 2>/dev/null || true
  # One small line per file → atomic under POSIX (< PIPE_BUF) so concurrent
  # pool workers `>>`-appending the shared file never interleave a line.
  awk -v t0="$_t0" -v t1="$_t1" -v p="$1" \
    'BEGIN { d = (t1 - t0) * 1000; if (d < 0) d = 0; printf "file %d %s\n", d, p }' \
    >> "$ZBUILD_TEST_TIMING_FILE" 2>/dev/null || true
  # Trace VOLUME, recorded only when tracing is on. Coverage broke on main at a
  # single commit (563aab3b, #2065) that added +89.5MB of trace — +40% — to this
  # tier, which is what pushed one file past the per-file bound on CI. Measured
  # on the boundary: 224,730,454 bytes before, 314,276,976 after, for the same
  # file. None of it was visible: the job reported only "TIMEOUT … exceeded
  # 480s" with every assertion in that file passing, so the natural readings
  # were "it hangs" or "the bound is too tight". Both wrong, both expensive.
  # Volume is the quantity that actually moved, so record it next to duration
  # and a regression becomes a number rather than a mystery kill.
  #
  # Gated on a trace file existing, so the untraced path is byte-identical —
  # the parallel tier's output guarantee depends on that (#1058).
  if [[ -n "${3:-}" && -f "${3:-}" ]]; then
    awk -v b="$(wc -c 2>/dev/null < "$3" | tr -d ' ')" -v p="$1" \
      'BEGIN { printf "trace %d %s\n", b, p }' \
      >> "$ZBUILD_TEST_TIMING_FILE" 2>/dev/null || true
  fi
  return "$_rc"
}

# _zb_max_jobs — the cap on any tier's worker count (#2158): ZBUILD_TEST_MAX_JOBS,
# default 6, so a many-core host doesn't oversubscribe the bounded pool. The
# tiers run at once and are fork-bound: on a 10-CPU Mac, 6 per tier finished
# the suite in 473s where 8 took 519–531s (ADR-065, 2026-10-24).
_zb_max_jobs() {
  local m="${ZBUILD_TEST_MAX_JOBS:-6}"
  [[ "$m" =~ ^[1-9][0-9]*$ ]] || m=6
  printf '%s' "$m"
}

# _zb_default_jobs — portable CPU-count for the #984 parallel-by-default path.
# Linux has `nproc`; macOS does not (uses `sysctl -n hw.ncpu`). Falls back to 4
# and caps at _zb_max_jobs.
_zb_default_jobs() {
  local n m
  n="$( { nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null; } | head -1 )"  # sigpipe-ok: writer emits exactly one line
  [[ "$n" =~ ^[1-9][0-9]*$ ]] || n=4
  m="$(_zb_max_jobs)"
  (( n > m )) && n=$m
  printf '%s' "$n"
}

# _rt_tier_budget — the per-tier worker count the cross-tier-concurrency path
# (#997) hands EVERY parallel tier (#2158: no longer split between them).
# Defaults to the CPU count; ZBUILD_TIER_BUDGET overrides it so the rule is
# deterministic in tests regardless of host CPU count.
_rt_tier_budget() {
  if [[ "${ZBUILD_TIER_BUDGET:-}" =~ ^[1-9][0-9]*$ ]]; then
    printf '%s' "$ZBUILD_TIER_BUDGET"
  else
    _zb_default_jobs
  fi
}

# Defined here, above the --files early exit, because #2123 runs the targeted
# subset through the same pin-aware pool as a tier.
# #991 serial-pin escape hatch: basename globs of integration tests that MUST
# stay serial even though the tier is parallel-safe by default. EMPTY by default
# — the #989/#990 hermeticity work made all 150 integration tests parallel-safe.
# Populate ONLY when the 10× stability run proves a specific file flakes under
# concurrency, each entry with a one-line reason comment. ZBUILD_SERIAL_TESTS
# (space/newline-separated basename globs) merges with this array at runtime so
# an operator can pin a file without editing source.
# #991: these integration tests assert a TIGHT wall-clock budget (signal-abort
# latency / kill-mid-run timing, 4–8s) that is only reliable on an un-saturated
# host. They pass serially (the 170/170 baseline) but fail when the parallel pool
# runs 8 heavy tests at once and CPU saturation stretches signal delivery + runner
# startup past the budget. Pinned to the serial bucket so they run un-loaded after
# the pool. (Follow-up: make the budgets load-tolerant so they can parallelize.)
_ZBUILD_SERIAL_PIN=(
  'core-pipeline-runner-test.sh'        # sleep-stub + kill-mid-run timing (~193s)
  'compound-quality-pipeline-test.sh'   # heavy full-pipeline timing under load
  'full-pipeline-sigint-test.sh'        # asserts pipeline halts within 6–8s
  'sigint-aborts-pipeline-test.sh'      # asserts total wall-clock < 4s
  'sigterm-aborts-pipeline-test.sh'     # asserts wall-clock <= 5s
)

# _rt_is_serial_pinned <basename> — true if the basename matches any pin glob
# from _ZBUILD_SERIAL_PIN or the ZBUILD_SERIAL_TESTS env override.
_rt_is_serial_pinned() {
    local base="$1" glob
    # `set -f` for the loop word-split: ZBUILD_SERIAL_TESTS is intentionally
    # split on whitespace into globs, but must NOT undergo pathname expansion —
    # an unquoted pin like `*-test.sh` would otherwise expand to matching files
    # in the CWD before being used as a pattern. noglob disables that expansion
    # only; it does NOT affect the `[[ "$base" == $glob ]]` pattern match below.
    local _had_noglob=0
    [[ $- == *f* ]] && _had_noglob=1
    set -f
    for glob in "${_ZBUILD_SERIAL_PIN[@]+"${_ZBUILD_SERIAL_PIN[@]}"}" ${ZBUILD_SERIAL_TESTS:-}; do
        [[ -n "$glob" ]] || continue
        # shellcheck disable=SC2053
        if [[ "$base" == $glob ]]; then
            [[ "$_had_noglob" -eq 0 ]] && set +f
            return 0
        fi
    done
    [[ "$_had_noglob" -eq 0 ]] && set +f
    return 1
}
