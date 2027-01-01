#!/usr/bin/env bash
# Per-tier test runner. Usage: scripts/run-tests.sh --tier {unit,integration,e2e,golden,mutation,lint,all}
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck disable=SC2034  # read by run-tests-tiers.sh, sourced below
TESTS_DIR="${ZBUILD_TESTS_DIR:-$REPO_ROOT/tests}"
# shellcheck disable=SC2034  # read by run-tests-tiers.sh, sourced below
PLUGINS_DIR="${ZBUILD_PLUGINS_DIR:-$REPO_ROOT/plugins}"

# #929: per-file isolation so a non-test or hanging file can never wedge the run
# (a markdown mutation spec executed as bash blocked on stdin for 3.5h in a
# #911 dogfood). Bounds EACH individual test-file invocation in both the
# --files and tier loops — NOT the mutation orchestrator, which is a separate
# long-running invocation. Override the bound via ZBUILD_TEST_FILE_TIMEOUT
# (seconds; 0 disables).
# #1157: default 300→480. The spawn-heavy core-pipeline-runner suite (un-gated
# onto macOS) legitimately needs ~300s on the slow shared macOS runner, leaving
# no headroom for runner-speed variance. 480 gives margin without masking a real
# hang (a genuinely wedged file still fails, just later). Overridable as before.
_RT_FILE_TIMEOUT="${ZBUILD_TEST_FILE_TIMEOUT:-480}"
# #1660: plain `timeout` sends TERM only, so a file that traps or ignores TERM
# outruns its bound entirely. `-k` escalates to KILL after a grace period
# (ZBUILD_TEST_KILL_GRACE, default 10s), making the bound real; worst-case
# per-file wall-clock becomes _RT_FILE_TIMEOUT + the grace. The flag is probed,
# not assumed — a `timeout` that lacks it would exit 125 on every single file
# rather than running it, so an unsupporting binary degrades to the TERM-only
# bound instead of failing the suite.
# The binary and the -k probe come from the shared helper (#1752).
_RT_KILL_GRACE="${ZBUILD_TEST_KILL_GRACE:-10}"
source "$SCRIPT_DIR/lib/required-software.sh"; zb_required_software_check || exit 1  # ADR-023 §3
# shellcheck source=./lib/timeout-cmd.sh
source "$SCRIPT_DIR/lib/timeout-cmd.sh"
_rt_tout=()
if [[ "$_RT_FILE_TIMEOUT" != "0" ]]; then
  _acceptance_timeout_prefix "$_RT_FILE_TIMEOUT" "$_RT_KILL_GRACE" test-file
  _rt_tout=(${_ACCEPTANCE_TOUT[@]+"${_ACCEPTANCE_TOUT[@]}"})
fi

# Running one file (the time bound, failure reports, the checkout guard,
# worker counts, serial pins): a companion file for the 500-line cap (ADR-065).
# shellcheck source=./run-tests-files.sh
source "$SCRIPT_DIR/run-tests-files.sh"

# #846: targeted subset mode — run ONLY the given files (each in its own process,
# so a failing file never blocks the rest — no `&&` short-circuit), emitting the
# same `unit: N/M passed` + `unit: FAIL <f>` format run_tier uses. This keeps the
# build_test_cycle targeted re-run's output format identical to the full run, so
# the test plugin's verdict parser and red-set extractor recognise it.
# #2103 / ADR-058: no test may push to the checkout's real origin. A fixture
# whose temp clone failed once ran `git push origin HEAD:master` from the real
# worktree and created a branch on GitHub. git's url.<base>.pushInsteadOf
# rewrites any push whose URL starts with the real origin URL onto a dead path,
# and GIT_CONFIG_{COUNT,KEY_n,VALUE_n} carries that rule into every git the
# tests spawn without touching any config file. Only the real origin URL is
# matched, so a test pushing to its own temp origin is unaffected.
# Set BEFORE the --files early exit so a targeted rerun of one file is fenced
# too. tests/unit/fixture-cd-escape-guard-test.sh SPEC-6 pins all three.
_rt_origin_url="$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null || true)"
if [[ -n "$_rt_origin_url" ]]; then
  _rt_gc_n="${GIT_CONFIG_COUNT:-0}"
  export "GIT_CONFIG_KEY_${_rt_gc_n}=url./nonexistent/zbuild-tests-must-not-push-to-origin/.pushInsteadOf"
  export "GIT_CONFIG_VALUE_${_rt_gc_n}=$_rt_origin_url"
  export GIT_CONFIG_COUNT=$((_rt_gc_n + 1))
fi

# One plugin-discovery memo for the whole run (ADR-065 §5): every test file has its own data
# root, so each paid a full walk of the plugin tree before its own memo existed. Reused only while
# nothing it read is newer, so sharing it is safe; a nested run (a test that runs this script)
# keeps its parent's. Removed on exit by _rt_memo_cleanup, which each EXIT trap below calls.
_RT_OWN_MEMO_DIR=""
if [[ -z "${ZBUILD_DISCOVERY_MEMO_DIR:-}" ]]; then
  if ZBUILD_DISCOVERY_MEMO_DIR="$(mktemp -d -t zbuild-discovery-memo.XXXXXX 2>/dev/null)"; then
    export ZBUILD_DISCOVERY_MEMO_DIR
    _RT_OWN_MEMO_DIR="$ZBUILD_DISCOVERY_MEMO_DIR"
  else
    unset ZBUILD_DISCOVERY_MEMO_DIR
  fi
fi
# Every test file's clock-free timer folder lies in this one, so a stopped run leaves none (ADR-012 §3).
_RT_NC_ROOT="$(mktemp -d -t zbuild-noclock.XXXXXX 2>/dev/null)" || _RT_NC_ROOT=""
_rt_memo_cleanup() { [[ -z "$_RT_OWN_MEMO_DIR$_RT_NC_ROOT" ]] || rm -rf ${_RT_OWN_MEMO_DIR:+"$_RT_OWN_MEMO_DIR"} ${_RT_NC_ROOT:+"$_RT_NC_ROOT"}; _rt_order_merge; }
trap '_rt_memo_cleanup' EXIT

if [[ "${1:-}" == "--files" ]]; then
  shift
  _tf_passed=0; _tf_failed=0; _tf_total=0; _tf_timedout=0
  # #2123: the subset runs through the same bounded pool a tier uses — a
  # 286-file targeted rerun ran one after another for 39 minutes on #1841.
  # Serial-pinned files run first, alone; the rest fan out to JOBS slots.
  # Results are reported in ARGUMENT order after every job returns, so the
  # `unit: FAIL <f>` / `unit: P/T passed` grammar scripts/lib/test-output-read.sh
  # reads is byte-identical to the serial run. ZBUILD_TEST_PARALLEL_JOBS=0 is
  # the serial escape hatch, as in run_tier.
  if [[ -z "${ZBUILD_TEST_PARALLEL_JOBS+x}" ]]; then
    _tf_jobs="$(_zb_default_jobs)"
  else
    _tf_jobs="$ZBUILD_TEST_PARALLEL_JOBS"
  fi
  [[ "$_tf_jobs" =~ ^[0-9]+$ ]] || _tf_jobs=0
  _tf_job_dir="$(mktemp -d -t zbuild-files-par.XXXXXX)"
  # shellcheck disable=SC2064  # expand now: the dir is fixed for this run
  trap "rm -rf '$_tf_job_dir'; _rt_memo_cleanup" EXIT
  export ZBUILD_RUN_TESTS_ACTIVE=1 TMPDIR="$_tf_job_dir/tmp"; mkdir -p "$TMPDIR"  # as under a tier (ADR-078 §3)
  # Slots go in ARGUMENT order up front, so results report in that order.
  _tf_slot=0; _tf_inflight=0
  _tf_serial=(); _tf_parallel=()
  for _tf in "$@"; do
    [[ -n "$_tf" ]] || continue
    # #929: only execute *-test.sh files. The targeted-rerun list can include
    # grep-referenced non-tests (mutation *.md specs, fixtures, sourced helpers)
    # that error or HANG when run as bash. Skip them BEFORE the count so the
    # `unit: N/M passed` denominator only reflects real tests.
    if [[ "$_tf" != *-test.sh ]]; then
      echo "skip non-test: $_tf" >&2
      continue
    fi
    # #1239: the targeted-rerun list is an ADVISORY hint. A path that does not
    # resolve against the current tree (e.g. a stale absolute path into a
    # destroyed per-iter temp dir) must be SKIPPED — executing `bash <missing>`
    # would surface a bogus "No such file" FAIL and inflate the failure count
    # (the #945 dogfood 5->10 phantom-failure bug). Skip before the count so the
    # denominator reflects only resolvable tests.
    if [[ ! -f "$_tf" ]]; then
      echo "skip missing: $_tf" >&2
      continue
    fi
    _tf_total=$((_tf_total + 1))
    _tf_slot=$((_tf_slot + 1))
    printf '%s' "$_tf" > "$_tf_job_dir/$_tf_slot.file"
    if [[ "$_tf_jobs" -gt 0 ]] && ! _rt_is_serial_pinned "$(basename "$_tf")"; then
      _tf_parallel+=("$_tf_slot")
    else
      _tf_serial+=("$_tf_slot")
    fi
  done
  # Serial-pinned files (and everything, at JOBS=0) run FIRST and ALONE, in
  # the foreground, on an unloaded host — the same partition run_tier makes
  # (#991): they are pinned for being wall-clock sensitive.
  for _tf_i in "${_tf_serial[@]+"${_tf_serial[@]}"}"; do
    _tf="$(cat "$_tf_job_dir/$_tf_i.file")"
    if _rt_run "$_tf" "$_tf_job_dir/$_tf_i.out"; then
      printf '0' > "$_tf_job_dir/$_tf_i.rc"; rm -f "$_tf_job_dir/$_tf_i.out"
    else
      printf '%s' "$?" > "$_tf_job_dir/$_tf_i.rc"
    fi
  done
  for _tf_i in "${_tf_parallel[@]+"${_tf_parallel[@]}"}"; do
    _tf="$(cat "$_tf_job_dir/$_tf_i.file")"
    (
      if _rt_run "$_tf" "$_tf_job_dir/$_tf_i.out"; then
        printf '0' > "$_tf_job_dir/$_tf_i.rc"; rm -f "$_tf_job_dir/$_tf_i.out"
      else
        printf '%s' "$?" > "$_tf_job_dir/$_tf_i.rc"
      fi
    ) &
    _tf_inflight=$((_tf_inflight + 1))
    if [[ "$_tf_inflight" -ge "$_tf_jobs" ]]; then
      _rt_wait_one && _tf_inflight=$((_tf_inflight - 1)) || _tf_inflight=0
    fi
  done
  _rt_wait_all
  for (( _tf_i = 1; _tf_i <= _tf_slot; _tf_i++ )); do
    _tf_rc="$(cat "$_tf_job_dir/$_tf_i.rc" 2>/dev/null || printf '1')"
    _tf="$(cat "$_tf_job_dir/$_tf_i.file" 2>/dev/null || printf 'unknown')"
    if [[ "$_tf_rc" -eq 0 ]]; then
      _tf_passed=$((_tf_passed + 1))
    else
      _tf_failed=$((_tf_failed + 1))
      _rt_is_timeout_rc "$_tf_rc" && _tf_timedout=$((_tf_timedout + 1))
      _rt_report_failure "unit" "$_tf" "$_tf_rc" "$_tf_job_dir/$_tf_i.out"
    fi
  done
  # Skips are 0 here, not counted: this path never arms ZBUILD_TEST_SKIP_LOG, so a
  # skipped file is invisible to it. Rendering still goes through the one helper.
  echo "unit: $_tf_passed/$_tf_total passed$(_rt_build_note 0 "$_tf_timedout")"
  _rt_files_checks "$@" || _tf_failed=$((_tf_failed + 1))
  _rt_run_ended; [[ $_tf_failed -eq 0 ]] && exit 0 || exit 1
fi

# #983 re-entrancy guard: refuse a nested REAL-tier run (no fixture override)
# while already inside a run-tests.sh invocation. A test that runs the real suite
# would otherwise fork-bomb the run (the #983 dogfood failure mode). Fixture-
# isolated nested calls set ZBUILD_TESTS_DIR and are exempt. The var name has NO
# leading underscore so env-scrub's ^(ZBUILD_|_TPL_) clears it at every fresh-
# user-shell boundary (the pipeline test stage) — avoiding a stale-value false
# refusal. The --files targeted path above is exempt (it exits before here).
if [[ -n "${ZBUILD_RUN_TESTS_ACTIVE:-}" && -z "${ZBUILD_TESTS_DIR:-}" ]]; then
  echo "run-tests.sh: refusing nested real-tier invocation (re-entrancy guard #983)" >&2
  exit 2
fi
export ZBUILD_RUN_TESTS_ACTIVE=1
# #2131: no test may reach GitHub through the run-status comment sidecar. Set
# HERE (not inherited): the dogfood's test stage re-enters through a scrubbed
# fresh shell (ADR-058), so an outer value would be gone by the time a nested
# runner read it. The #2107 lesson — a test once reached the real claude CLI.
export ZBUILD_STATUS_COMMENT=0

tier="${1:-}"
if [[ "$tier" == "--tier" ]]; then
  tier="${2:-all}"
fi

# #993: coverage-trace ownership. check-coverage.sh delegates tracing to the
# runner via `--coverage-trace <path>` instead of wiring PS4/BASH_XTRACEFD/
# BASH_ENV itself. When set, the runner turns on xtrace line-tracing for each
# child test bash (PS4 emits `TRACE:<src>:<lineno>:`; BASH_ENV injects `set -x`
# into every child; BASH_XTRACEFD=8 routes it to fd 8), gives EACH test its own
# trace file (so parallel workers never share one fd-9 handle), and merges them
# into <path> at the end. The coverage script stays a dumb consumer.
_RT_COVERAGE_TRACE=""
_rt_expect_cov=0
for _rt_arg in "$@"; do
  if [[ $_rt_expect_cov -eq 1 ]]; then
    # Fail fast on a missing/flag-like value rather than silently mis-parsing
    # `--coverage-trace --tier` as a path, or ignoring a dangling flag (#993 review).
    if [[ -z "$_rt_arg" || "$_rt_arg" == --* ]]; then
      echo "run-tests.sh: --coverage-trace requires a file path argument" >&2
      exit 1
    fi
    _RT_COVERAGE_TRACE="$_rt_arg"; _rt_expect_cov=0; continue
  fi
  [[ "$_rt_arg" == "--coverage-trace" ]] && _rt_expect_cov=1
done
if [[ $_rt_expect_cov -eq 1 ]]; then
  echo "run-tests.sh: --coverage-trace requires a file path argument" >&2
  exit 1
fi
if [[ -n "$_RT_COVERAGE_TRACE" ]]; then
  _RT_BASH_ENV_FILE="$(mktemp -t zbuild-cov-bashenv.XXXXXX)"
  printf 'set -x\n' > "$_RT_BASH_ENV_FILE"
  # shellcheck disable=SC2064
  trap "rm -f '$_RT_BASH_ENV_FILE'; _rt_memo_cleanup" EXIT
  export PS4='TRACE:${BASH_SOURCE[0]-}:${LINENO}:'
  export BASH_XTRACEFD=8
  export BASH_ENV="$_RT_BASH_ENV_FILE"
fi

# Running a tier (the pool, its order, summaries, run_tier, the lint tier): a
# companion file for the 500-line cap (ADR-065).
# shellcheck source=./run-tests-tiers.sh
source "$SCRIPT_DIR/run-tests-tiers.sh"

case "$tier" in
  unit|integration|e2e|golden)
    _rt_rc=0; run_tier "$tier" || _rt_rc=$?; _rt_run_ended "$_rt_rc"
    ;;
  mutation)
    _rt_rc=0; _rt_run_mutation || _rt_rc=$?; _rt_run_ended "$_rt_rc"
    ;;
  lint)
    _rt_rc=0; run_lint_tier || _rt_rc=$?; _rt_run_ended "$_rt_rc"
    ;;
  all)
    overall_rc=0
    total_passed=0
    total_count=0
    total_skipped=0
    total_timedout=0
    # Per-tier rc is written to this file from inside the subshell so an
    # aborted runner (no summary line emitted) is still reflected in the
    # overall exit code — relying only on parsed totals would mask infra
    # errors that crash before the "name: P/T passed" line prints.
    rc_file="$(mktemp -t zbuild-tier-rc.XXXXXX)"
    # #997: concurrency gate. The 5 tiers run concurrently by default so the
    # ~8min mutation tier overlaps the others. ZBUILD_TIER_CONCURRENCY=0 is the
    # serial escape hatch; UPDATE_GOLDEN forces serial because golden-snapshot
    # regeneration mutates shared fixtures and must not race the other tiers.
    _tier_conc=1
    [[ "${ZBUILD_TIER_CONCURRENCY:-1}" == 0 ]] && _tier_conc=0
    [[ "${UPDATE_GOLDEN:-0}" == 1 ]] && _tier_conc=0
    # buf_dir holds each tier's separately-captured stdout/stderr/trace for the
    # concurrent path; empty (and never created) on the serial path.
    buf_dir=""
    # Single authoritative tier list: first 4 are file-tiers (run concurrently as
    # background subshells AND in the serial fallback), last 2 are mutation and lint.
    # Every subsequent roster enumeration (launch loop, replay, presence check)
    # references this array rather than hand-repeated word lists.
    _TIER_ALL_MANIFEST=(unit integration e2e golden mutation lint)
    # Also clean the coverage BASH_ENV temp file here: this EXIT trap replaces the
    # one the --coverage-trace setup installed above, so fold its cleanup in to
    # avoid leaking that temp file on the `--tier all --coverage-trace` path (#993
    # review). buf_dir cleanup folds in for the #997 concurrent path.
    # Guard the buf_dir cleanup: on the serial path buf_dir is "" and an
    # unguarded `rm -rf ""` errors (and could perturb the trap's exit). The
    # `[[ -z ]] ||` form is a no-op (rc 0) when buf_dir is empty.
    # Declared unconditionally: the presence check only populates it on the
    # concurrent path, but the `total:` emission below reads it on both, and
    # this script runs under `set -u`.
    _rt_abort_lines=()
    # A function, not an inline trap string: the loop variable inside a quoted
    # trap body reads as unassigned to shellcheck (SC2154), and that warning is
    # invisible to `npm run lint` — it only lints scripts/lib, not scripts/ —
    # so it surfaces for the first time in CI. See #1682.
    _rt_all_cleanup() {
      rm -f "$rc_file" "${_RT_BASH_ENV_FILE:-}"
      [[ -z "${buf_dir:-}" ]] || rm -rf "$buf_dir"
      _rt_memo_cleanup
      local _ep
      for _ep in $(jobs -p); do kill -TERM "$_ep" 2>/dev/null || true; done
    }
    trap '_rt_all_cleanup' EXIT
    # INT/TERM handler: send TERM to every tier still running, wait, then re-raise so
    # the caller sees a proper signal-exit status (#1662). Idempotency flag prevents
    # double-print when a signal arrives while we are already inside the handler.
    _rt_abort_fired=0
    _rt_signal_abort() {
      [[ "$_rt_abort_fired" -eq 1 ]] && return
      _rt_abort_fired=1
      echo "total: ABORTED — interrupted" >&2   # before any wait: a runner that then hangs shows its stop ran
      # Every job this shell started (jobs -p), never a list kept after each
      # start: a signal handled between a tier's start and its record left that
      # tier running, and the wait below waited it out (CI run 47511809643).
      local _p; for _p in $(jobs -p); do kill -TERM "$_p" 2>/dev/null || true; done
      # Test hook: held on the timer (its folder the hook's value) until the test fires it.
      [[ -z "${_ZBUILD_TEST_HOLD_IN_STOP:-}" ]] || _ZB_TEST_TIMER_DIR="$_ZBUILD_TEST_HOLD_IN_STOP" zb_timer_wait 20 hold-in-stop
      wait 2>/dev/null || true
      # The re-raise ends the process: the caller's status comes from the signal.
      trap - INT TERM
      kill -TERM $$ 2>/dev/null || exit 143
    }
    trap '_rt_signal_abort' INT TERM
    if [[ $_tier_conc -eq 1 ]]; then
      # #2158: every parallel tier gets the FULL count, min(ZBUILD_TEST_MAX_JOBS,
      # CPUs). The old split — unit ceil(B/2), integration ceil(B/2), mutation
      # the rest — gave each tier 2 workers on a 4-vCPU runner: #1840 run 5's
      # test stage took 60 min with the box idle 54% of the time (111 CPU-min
      # of work, 240 available; unit's 54.8 min of files ÷ 2 = the 27.5-min
      # tier wall observed), while CI runs each tier alone at the full count
      # in 8–9 min. The tiers are fork-bound, not CPU-bound (sys > user on
      # every file), so the overlap at 4+4+4 on 4 vCPU is the point. e2e gets
      # the full count too (round 8: its ten files in a row held the suite open);
      # golden, one file, runs serial (JOBS=0).
      _B="$(_rt_tier_budget)"
      _M="$(_zb_max_jobs)"
      (( _B > _M )) && _B=$_M
      (( _B < 1 )) && _B=1
      _ujobs=$_B
      _ijobs=$_B
      _mjobs=$_B
      buf_dir="$(mktemp -d -t zbuild-tier-buf.XXXXXX)"
      # Launch each tier in its own background subshell. Each writes stdout and
      # stderr to SEPARATE files so they can be replayed to their ORIGINAL fds —
      # run_tier writes its summary to stdout but `name: FAIL <f>` to stderr, so a
      # 2>&1 merge would corrupt byte-parity with the serial path (the #997
      # make-or-break detail). A private TMPDIR per tier avoids cross-tier temp
      # collisions now that tiers run at once — nested UNDER buf_dir so it is
      # portable (mkdir -p, no templateless `mktemp -d` which fails on BSD/macOS)
      # and swept by the EXIT trap (no leak).
      for t in "${_TIER_ALL_MANIFEST[@]:0:4}"; do
        (
          # Test hook: simulate a tier subshell killed before rc_file write (#1662).
          [[ "${_ZBUILD_TEST_ABORT_TIER:-}" == "$t" ]] && exit 137
          export TMPDIR="$buf_dir/tmp-$t"; mkdir -p "$TMPDIR"
          case "$t" in
            unit)        export ZBUILD_TEST_PARALLEL_JOBS=$_ujobs ;;
            integration) export ZBUILD_TEST_PARALLEL_JOBS=$_ijobs ;;
            e2e)         export ZBUILD_TEST_PARALLEL_JOBS=$_ujobs ;;
            *)           export ZBUILD_TEST_PARALLEL_JOBS=0 ;;
          esac
          # #993: give each tier its OWN private trace file so concurrent tiers
          # never share the merged-trace fd. run_tier merges its per-test traces
          # into this path; the parent concatenates them in canonical order below.
          [[ -n "$_RT_COVERAGE_TRACE" ]] && _RT_COVERAGE_TRACE="$buf_dir/$t.trace"
          if run_tier "$t"; then rc=0; else rc=$?; fi
          echo "$t $rc" >> "$rc_file"
        ) > "$buf_dir/$t.out" 2> "$buf_dir/$t.err" &
        # Test hook: hold here, right after a tier starts, until the test's file
        # is there (SPEC-4 of run-tests-killed-tier-test.sh signals in between).
        # Nothing may stand between the start above and this hold.
        if [[ "${_ZBUILD_TEST_HOLD_AFTER_START:-}" == "$t:"?* ]]; then
          _h=0; while [[ ! -e "${_ZBUILD_TEST_HOLD_AFTER_START#*:}" ]] && (( _h++ < 400 )); do sleep 0.05; done
        fi
      done
      (
        [[ "${_ZBUILD_TEST_ABORT_TIER:-}" == "mutation" ]] && exit 137
        export TMPDIR="$buf_dir/tmp-mutation"; mkdir -p "$TMPDIR"
        export ZBUILD_MUTATION_PARALLEL_JOBS=$_mjobs
        if _rt_run_mutation; then rc=0; else rc=$?; fi
        echo "mutation $rc" >> "$rc_file"
      ) > "$buf_dir/mutation.out" 2> "$buf_dir/mutation.err" &
      # #1129 Change C: lint as a concurrent suite tier (ADR-012). Cheap (shellcheck)
      # so no job-budget split — runs alongside the file tiers and mutation.
      (
        [[ "${_ZBUILD_TEST_ABORT_TIER:-}" == "lint" ]] && exit 137
        export TMPDIR="$buf_dir/tmp-lint"; mkdir -p "$TMPDIR"
        if run_lint_tier; then rc=0; else rc=$?; fi
        echo "lint $rc" >> "$rc_file"
      ) > "$buf_dir/lint.out" 2> "$buf_dir/lint.err" &
      _rt_wait_all
      # Presence check (#1662). A tier subshell killed before writing its rc line
      # contributes 0 to both accumulators, so `total_passed -ne $total_count`
      # stays false and the run exits 0 with a silently smaller M.
      #
      # Only COLLECT here. The verdicts are printed at the `total:` line below so
      # the tiers that DID finish still report — an abort you cannot diagnose is
      # barely an improvement on a silent pass, and the EXIT trap deletes buf_dir
      # on the way out, so anything not replayed is gone for good.
      declare -A _rt_seen_rc=()
      while read -r _name _rc; do
        [[ -n "$_name" ]] && _rt_seen_rc["$_name"]="$_rc"
      done < "$rc_file"
      _rt_abort_lines=()
      for _t in "${_TIER_ALL_MANIFEST[@]}"; do
        # Each subshell writes its summary to stdout BEFORE appending its rc line,
        # so the two absences are distinguishable and mean different things.
        _has_sum=0
        grep -q "^$_t: " "$buf_dir/$_t.out" 2>/dev/null && _has_sum=1
        _has_rc=0
        [[ -n "${_rt_seen_rc[$_t]+x}" ]] && _has_rc=1
        if [[ "$_has_rc" -eq 0 && "$_has_sum" -eq 0 ]]; then
          _rt_abort_lines+=("total: ABORTED — tier $_t produced no result")
        elif [[ "$_has_rc" -eq 1 && "$_has_sum" -eq 0 ]]; then
          _rt_abort_lines+=("total: ABORTED — tier $_t exited ${_rt_seen_rc[$_t]} without a summary")
        elif [[ "$_has_rc" -eq 0 ]]; then
          # Summary written, rc line lost — killed in the window between the two.
          # #1662 does not name this case (it assumed the opposite ordering); it is
          # the narrow one that is actually reachable, so it gets its own wording
          # rather than being folded into "produced no result", which would be a lie.
          _rt_abort_lines+=("total: ABORTED — tier $_t recorded no exit code")
        fi
      done
    fi
    while IFS= read -r line; do
      echo "$line"
      # The note is captured WHOLE, then re-matched: a tier can emit "(N skipped)",
      # "(N timed out)", both, or "(empty tier)", and one optional group per shape
      # does not scale. Every BASH_REMATCH read below is hoisted into a named var
      # IMMEDIATELY, because each `=~` clobbers the array — the outer match's
      # groups are GONE inside the inner ifs, and bash scores arithmetic on a
      # non-numeric string as 0, so a mis-indexed read corrupts totals silently.
      # Plain assignment, not `local`: this loop is top-level script, not a function.
      if [[ "$line" =~ ^[a-z][a-z0-9-]*:\ ([0-9]+)/([0-9]+)\ passed(\ \((.+)\))?$ ]]; then
        _agg_passed="${BASH_REMATCH[1]}"
        _agg_count="${BASH_REMATCH[2]}"
        _agg_note="${BASH_REMATCH[4]}"
        total_passed=$((total_passed + _agg_passed))
        total_count=$((total_count + _agg_count))
        if [[ "$_agg_note" =~ ([0-9]+)\ skipped ]]; then
          _agg_n="${BASH_REMATCH[1]}"
          total_skipped=$((total_skipped + _agg_n))
        fi
        if [[ "$_agg_note" =~ ([0-9]+)\ timed\ out ]]; then
          _agg_n="${BASH_REMATCH[1]}"
          total_timedout=$((total_timedout + _agg_n))
        fi
      fi
    done < <(
      if [[ $_tier_conc -eq 1 ]]; then
        # Replay captured STDOUT in canonical tier order so summary lines + the
        # accumulator sums are byte-identical to the serial path.
        for _t in "${_TIER_ALL_MANIFEST[@]}"; do cat "$buf_dir/$_t.out"; done
      else
        for t in "${_TIER_ALL_MANIFEST[@]:0:4}"; do
          if run_tier "$t"; then rc=0; else rc=$?; fi
          echo "$t $rc" >> "$rc_file"
        done
        if _rt_run_mutation; then rc=0; else rc=$?; fi
        echo "mutation $rc" >> "$rc_file"
        # #1129 Change C: lint tier (ADR-012), last in canonical order.
        if run_lint_tier; then rc=0; else rc=$?; fi
        echo "lint $rc" >> "$rc_file"
      fi
    )
    if [[ $_tier_conc -eq 1 ]]; then
      # Replay captured STDERR (FAIL lines + child output) to fd 2 in canonical
      # order — these streamed live in the serial path and were never buffered.
      for t in "${_TIER_ALL_MANIFEST[@]}"; do
        cat "$buf_dir/$t.err" >&2 2>/dev/null || true
      done
      # Concatenate per-tier coverage traces in canonical order (mutation has no
      # trace). Each tier wrote its own private trace → no shared-fd race (#993).
      if [[ -n "$_RT_COVERAGE_TRACE" ]]; then
        cat "$buf_dir"/unit.trace "$buf_dir"/integration.trace \
            "$buf_dir"/e2e.trace "$buf_dir"/golden.trace \
            > "$_RT_COVERAGE_TRACE" 2>/dev/null || :
      fi
    fi
    while read -r _name rc; do
      [[ "$rc" -ne 0 ]] && overall_rc=1
    done < "$rc_file"
    if [[ $total_passed -ne $total_count ]]; then
      overall_rc=1
    fi
    echo
    # An aborted tier makes the N/M line a lie, so print the abort verdict INSTEAD
    # of it (#1662) — a green `total:` anywhere in the stream is exactly what people
    # grep for. One line per aborted tier, naming the tier and why.
    if [[ "${#_rt_abort_lines[@]}" -gt 0 ]]; then
      _rt_print_aborts
      exit 1
    fi
    echo "total: $total_passed/$total_count passed$(_rt_build_note "${total_skipped:-0}" "${total_timedout:-0}")"
    _rt_run_ended; exit $overall_rc
    ;;
  *)
    echo "Usage: $0 --tier {unit,integration,e2e,golden,mutation,lint,all}" >&2
    exit 1
    ;;
esac
