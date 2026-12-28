#!/usr/bin/env bash
# scripts/run-tests-tiers.sh — running a tier: the pool, its order, summaries, run_tier and the lint tier.
# Sourced by scripts/run-tests.sh only, at the point its code ran there: a
# companion file for the 500-line cap (ADR-065), not a separate mechanism. It
# uses run-tests.sh's variables and runs in its shell.

# _rt_slot_run <job_dir> <slot> [trace] — run one pool slot's file and leave
# its rc in <job_dir>/<slot>.rc (its output in .out when it failed).
_rt_slot_run() {
    local _b="$1/$2" _f
    _f="$(<"$_b.file")"
    if _rt_run "$_f" "$_b.out" "${3:-}"; then
        printf '0' > "$_b.rc"
        rm -f "$_b.out"
    else
        printf '%s' "$?" > "$_b.rc"
    fi
}

# _rt_duration_order <job_dir> <slot...> — the slots longest-first: by the
# order cache (_RT_ORDER_CACHE, what this machine measured, #2684), then by the
# seed ZBUILD_TEST_DURATIONS_FILE (default tests/test-durations.tsv: `<seconds>
# TAB<path>`, the path relative to the repo root). A file in neither goes
# first: it may be long, and a new file is where a long tail hides. Ties keep
# slot (file) order. Order only — every slot runs. Says on stderr how many
# files each source ordered.
_rt_duration_order() {
    local job_dir="$1"; shift
    (( $# == 0 )) && return 0
    local dfile="${ZBUILD_TEST_DURATIONS_FILE:-$REPO_ROOT/tests/test-durations.tsv}"
    local -A _dur=() _src=()
    local _s _p _i _f _k _nc=0 _ns=0 _nn=0 _from
    for _from in seed cache; do
        _f="$dfile"; [[ "$_from" == cache ]] && _f="${_RT_ORDER_CACHE:-}"
        [[ -n "$_f" && -s "$_f" ]] || continue
        while IFS=$'\t' read -r _s _p; do
            [[ -n "$_p" && "$_s" =~ ^[0-9]+([.][0-9]+)?$ ]] || continue
            _dur["$_p"]="$_s"; _src["$_p"]="$_from"
        done < "$_f"
    done
    local -a _rows=()
    for _i in "$@"; do
        _f="$(<"$job_dir/$_i.file")"
        _k="${_f#"$REPO_ROOT"/}"
        if [[ -z "${_dur[$_k]+x}" ]]; then
            _nn=$((_nn + 1)); _rows+=("999999999"$'\t'"$_i")
        else
            if [[ "${_src[$_k]}" == cache ]]; then _nc=$((_nc + 1)); else _ns=$((_ns + 1)); fi
            _rows+=("${_dur[$_k]}"$'\t'"$_i")
        fi
    done
    printf 'order (%s): %d from cache, %d from seed, %d new\n' "${name:-files}" "$_nc" "$_ns" "$_nn" >&2
    # LC_ALL=C: the cache's seconds have a '.', which a comma-decimal locale reads otherwise.
    printf '%s\n' "${_rows[@]}" | LC_ALL=C sort -t $'\t' -k1,1nr -k2,2n -s | cut -f2
}

# _rt_run_serial_file <tier> <file> <cov_dir> — run one test file serially,
# updating the caller's passed/failed/total. Factored so both the serial path
# and the parallel path's serial-pin bucket share one body (#991).
_rt_run_serial_file() {
    local name="$1" f="$2" cov_dir="$3"
    total=$((total + 1))
    local out rc=0
    out="$(mktemp -t "zbuild-test-$name.XXXXXX")"
    _rt_run "$f" "$out" "${cov_dir:+$cov_dir/s$total.trace}" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        passed=$((passed + 1))
        rm -f "$out"
    else
        failed=$((failed + 1))
        _rt_is_timeout_rc "$rc" && timedout=$((timedout + 1))
        _rt_report_failure "$name" "$f" "$rc" "$out"
        rm -f "$out"
    fi
}

# #1063 follow-up: emit a tier summary, appending "(N skipped)" when test files
# reported platform/capability skips during this tier (e.g. #996's
# skip_on_platform macos). A skipped file exits 0 and is tallied as a pass, so
# without this the gating is invisible ("172/172 passed" on every platform). The
# suffix is appended AFTER the "P/T passed" token so existing parsers (the
# build_test_cycle verdict parser, the --tier all aggregation) are unaffected.
# Reads and clears the per-tier ZBUILD_TEST_SKIP_LOG.
# #1613: a 4th arg carries the tier's timeout count. Appended to the SAME
# parenthetical as the skip note, AFTER the "P/T passed" token, so the
# `^<name>: N/M passed` anchor every parser keys on is untouched — a timed-out
# file must never be mistakable for an ordinary assertion failure in the summary.
_rt_emit_summary() {
    local _name="$1" _passed="$2" _total="$3" _to="${4:-0}" _sk=0
    if [[ -n "${ZBUILD_TEST_SKIP_LOG:-}" && -f "${ZBUILD_TEST_SKIP_LOG}" ]]; then
        # NB: `grep -c` PRINTS "0" and EXITS non-zero on zero matches, so the old
        # `|| echo 0` appended a SECOND "0" → "0\n0" → an arithmetic syntax error
        # below whenever the skip log existed but was empty (0 skips in the tier,
        # e.g. once core-pipeline-runner stopped skipping on macOS, #1157). Use
        # `|| true` (grep already emitted the "0") + a default for a missing read.
        _sk="$(grep -c . "$ZBUILD_TEST_SKIP_LOG" 2>/dev/null || true)"
        rm -f "$ZBUILD_TEST_SKIP_LOG"
    fi
    echo "$_name: $_passed/$_total passed$(_rt_build_note "${_sk:-0}" "${_to:-0}")"
}

# #1058 Phase A: append one `tier <ms> <name>` line for a finished tier. Gated on
# ZBUILD_TEST_TIMING_FILE; no-op + zero output when unset (preserves byte-identical
# default behavior). Never affects the caller's rc (`|| true`). <t0> is the
# EPOCHREALTIME captured at run_tier entry.
_rt_emit_tier_time() {
    local _name="$1" _t0="$2" _cf="${3:-}"
    [[ -n "${ZBUILD_TEST_TIMING_FILE:-}" ]] || return 0
    local _t1="$EPOCHREALTIME"
    # [file]: a check that is no test file, timed by its file too (#2888).
    awk -v t0="$_t0" -v t1="$_t1" -v n="$_name" -v f="$_cf" \
        'BEGIN { d = (t1 - t0) * 1000; if (d < 0) d = 0; printf "tier %d %s\n", d, n; if (f != "") printf "check %d %s\n", d, f }' \
        >> "$ZBUILD_TEST_TIMING_FILE" 2>/dev/null || true
}

run_tier() {
  local name="$1"
  local dir="$TESTS_DIR/$name"
  local passed=0 failed=0 total=0 timedout=0

  # #1058 Phase A: per-tier wall-clock. Captured at entry, emitted just before
  # each return (parallel + serial paths) via _rt_emit_tier_time. Gated on
  # ZBUILD_TEST_TIMING_FILE so the unset-path is byte-identical to pre-#1058.
  local _rt_tier_t0="$EPOCHREALTIME"

  local files=()

  # Collect tests from the flat tests/<tier>/ directory (if it exists)
  if [[ -d "$dir" ]]; then
    while IFS= read -r -d '' f; do
      files+=("$f")
    done < <(find "$dir" -maxdepth 1 -name '*-test.sh' -print0 2>/dev/null | sort -z)
  fi

  # Collect co-located plugin tests from plugins/*/*/tests/
  # Convention: *-unit-test.sh => unit tier; other *-test.sh => integration tier
  if [[ "$name" == "unit" ]]; then
    while IFS= read -r -d '' f; do
      files+=("$f")
    done < <(find "$PLUGINS_DIR" -path '*/tests/*-unit-test.sh' -print0 2>/dev/null | sort -z)
  elif [[ "$name" == "integration" ]]; then
    while IFS= read -r -d '' f; do
      [[ "$f" == *-unit-test.sh ]] && continue
      files+=("$f")
    done < <(find "$PLUGINS_DIR" -path '*/tests/*-test.sh' -print0 2>/dev/null | sort -z)
  fi

  if [[ ${#files[@]} -eq 0 ]]; then
    echo "$name: 0/0 passed (empty tier)"
    _rt_emit_tier_time "$name" "$_rt_tier_t0"
    return 0
  fi

  # #1063 follow-up: per-tier skip log. Each test file's print_test_results
  # appends its basename here when it ends in a SKIP (skip_on_platform / capability
  # gate). Exported so the spawned test processes inherit it; read + cleared by
  # _rt_emit_summary at the end of this tier. Per-tier (not global) so concurrent
  # tiers in `--tier all` don't cross-count.
  export ZBUILD_TEST_SKIP_LOG; ZBUILD_TEST_SKIP_LOG="$(mktemp -t "zbuild-skip-$name.XXXXXX")"

  # #993: in coverage mode each test writes its own per-test trace into this dir;
  # they are merged into $_RT_COVERAGE_TRACE at the end of the tier. Kept separate
  # from the parallel job dir, so it works for both the parallel and serial paths.
  local _cov_dir=""
  if [[ -n "${_RT_COVERAGE_TRACE:-}" ]]; then
    _cov_dir="$(mktemp -d -t "zbuild-cov-$name.XXXXXX")"
  fi

  # Bounded parallel execution when ZBUILD_TEST_PARALLEL_JOBS is set to N > 0.
  # Each job writes its rc and output to a private slot; aggregation is serial
  # after all jobs finish so FAIL lines and the summary stay in a stable order.
  #
  # #983: parallelism is gated to a per-tier allow-list. Non-safe tiers stay
  # serial even when ZBUILD_TEST_PARALLEL_JOBS is set.
  #
  # #991: the integration tier is now parallel-safe and is in the default
  # allow-list. The #983 fork-bomb (route.sh/claude-spawning tests deadlocking
  # under concurrency) is resolved by per-test isolation: #989 gives every test
  # its own HOME/state/events dir, and #990 fixes the repo-write/tmp/worktree
  # races. A static survey found all 150 integration tests safe; the empirical
  # 10× stability proof gates the merge. The _ZBUILD_SERIAL_PIN escape hatch
  # (top of file) re-pins any file that later proves flaky.
  #
  # #984: safe tiers run parallel BY DEFAULT. Distinguish UNSET (→ computed
  # default job count) from an EXPLICIT value (honored as-is; 0 = serial escape
  # hatch) via ${VAR+x}. The default lives here (not in CI/env) so the tiers also
  # parallelize in the pipeline test stage, which scrubs ZBUILD_* before npm test.
  # e2e joined in round 8 (ADR-065 §5): its files set up their own HOME, state
  # and events dir like integration's, and in a row they held the suite open.
  local _par_safe_tiers="${ZBUILD_PARALLEL_SAFE_TIERS:-unit integration e2e}"
  local _par_jobs
  if [[ -z "${ZBUILD_TEST_PARALLEL_JOBS+x}" ]]; then
    _par_jobs="$(_zb_default_jobs)"
  else
    _par_jobs="$ZBUILD_TEST_PARALLEL_JOBS"
  fi
  case " $_par_safe_tiers " in *" $name "*) : ;; *) _par_jobs=0 ;; esac
  if [[ "$_par_jobs" =~ ^[1-9][0-9]*$ ]]; then
    # Test hook (#983): signal the parallel path was taken so tests can assert
    # activation directly rather than infer it from counts. Never set in production.
    [[ -n "${_ZBUILD_PAR_ACTIVE_FILE:-}" ]] && printf '%s\n' "$name" >> "${_ZBUILD_PAR_ACTIVE_FILE}"
    # #991: partition out serial-pinned files (basename matches an escape-hatch
    # glob). The pinned ones run serially FIRST — on an UNLOADED machine, before
    # the pool saturates all cores — because they are pinned precisely for being
    # wall-clock/timing sensitive (running them after the pool stressed a slow CI
    # runner is what flaked full-pipeline-sigint on #1047). The rest run through
    # the FIFO pool. With no pins (default) _serial_files is empty → all files run
    # parallel and output is byte-identical to the pre-#991 behaviour.
    # Every file gets a slot in file order, and results are reported in slot
    # order, so what the tier prints does not depend on what ran first.
    # Serial-pinned files (#991) run one at a time in their own lane WHILE the
    # pool runs; they used to run first and alone, which put their whole time
    # (141s for integration) in front of the pool. The pool starts its files
    # longest-first by the recorded durations (_rt_duration_order), so a long
    # file never starts last.
    local _job_dir
    _job_dir="$(mktemp -d -t "zbuild-par-$name.XXXXXX")"
    local _slot=0 _inflight=0 _i _done_pid=""
    local -a _serial_slots=() _parallel_slots=()
    for f in "${files[@]}"; do
      _slot=$((_slot + 1))
      printf '%s' "$f" > "$_job_dir/$_slot.file"
      if _rt_is_serial_pinned "$(basename "$f")"; then
        _serial_slots+=("$_slot")
      else
        _parallel_slots+=("$_slot")
      fi
    done
    local _lane_pid=""
    if (( ${#_serial_slots[@]} > 0 )); then
      (
        for _i in "${_serial_slots[@]}"; do
          [[ -n "${_ZBUILD_SERIAL_ACTIVE_FILE:-}" ]] && printf '%s\n' "$(basename "$(<"$_job_dir/$_i.file")")" >> "${_ZBUILD_SERIAL_ACTIVE_FILE}"
          _rt_slot_run "$_job_dir" "$_i" "${_cov_dir:+$_cov_dir/s$_i.trace}"
        done
      ) &
      _lane_pid=$!
    fi
    for _i in $(_rt_duration_order "$_job_dir" "${_parallel_slots[@]+"${_parallel_slots[@]}"}"); do
      _rt_slot_run "$_job_dir" "$_i" "${_cov_dir:+$_cov_dir/p$_i.trace}" &
      _inflight=$((_inflight + 1))
      while [[ "$_inflight" -ge "$_par_jobs" ]]; do
        # The lane is not a pool slot: its exit must not free one.
        _done_pid=""
        wait -n -p _done_pid 2>/dev/null || true
        [[ -n "$_done_pid" && "$_done_pid" == "$_lane_pid" ]] && { _lane_pid=""; continue; }
        _inflight=$((_inflight - 1))
      done
    done
    wait 2>/dev/null || true
    for _i in $(seq 1 $_slot); do
      total=$((total + 1))
      local _rc _file
      _rc=$(cat "$_job_dir/$_i.rc" 2>/dev/null || printf '1')
      _file=$(cat "$_job_dir/$_i.file" 2>/dev/null || printf 'unknown')
      if [[ "$_rc" -eq 0 ]]; then
        passed=$((passed + 1))
      else
        failed=$((failed + 1))
        _rt_is_timeout_rc "$_rc" && timedout=$((timedout + 1))
        _rt_report_failure "$name" "$_file" "$_rc" "$_job_dir/$_i.out"
      fi
    done
    rm -rf "$_job_dir"
    if [[ -n "$_cov_dir" ]]; then
      cat "$_cov_dir"/*.trace > "$_RT_COVERAGE_TRACE" 2>/dev/null || :
      rm -rf "$_cov_dir"
    fi
    _rt_emit_summary "$name" "$passed" "$total" "$timedout"
    _rt_emit_tier_time "$name" "$_rt_tier_t0"
    [[ $failed -eq 0 ]]
    return
  fi

  # Serial path: capture each file's output once into a tempfile (replayed on
  # failure) to avoid the double-execution side effects (state writes, event
  # emits) of the old "run silent, re-run on fail" pattern. _rt_run keeps fd 3 →
  # /dev/null so a sourced module honoring ZBUILD_STAGE_IO_FD=3 (the production
  # runner default, core/pipeline/runner.sh:869) finds it open for write —
  # otherwise stage-io.sh's load-time guard aborts sourcing under the unit
  # harness (#586) — and bounds the run with a per-file timeout + stdin guard
  # (#929). The body is shared with the #991 serial-pin bucket via the helper.
  for f in "${files[@]}"; do
    _rt_run_serial_file "$name" "$f" "$_cov_dir"
  done

  if [[ -n "$_cov_dir" ]]; then
    cat "$_cov_dir"/*.trace > "$_RT_COVERAGE_TRACE" 2>/dev/null || :
    rm -rf "$_cov_dir"
  fi
  _rt_emit_summary "$name" "$passed" "$total" "$timedout"
  _rt_emit_tier_time "$name" "$_rt_tier_t0"
  [[ $failed -eq 0 ]]
}

# run_lint_tier — fold `npm run lint` into the suite as a first-class tier (#1129
# Change C / ADR-012). simple.yaml's `lint` read-out gate is removed as a cycle
# member, so the suite now owns lint enforcement: a lint failure fails `--tier all`
# (what `npm test` runs), the same way the mutation tier already does. Reuses the
# shared framework-result helper (ADR-069, #1133) so the ZBUILD_LINT_CMD override
# (ADR-067/033) keeps working. Emits the same `name: P/T passed` summary line so
# the --tier all aggregator and external parsers treat it like any other tier.
run_lint_tier() {
  local _t0="$EPOCHREALTIME"
  local block status
  # Run from REPO_ROOT in a subshell so sourcing the helper and `npm run lint`
  # never pollute the caller and always resolve repo-relative paths.
  block="$(cd "$REPO_ROOT" && source "$SCRIPT_DIR/lib/framework-result.sh" && framework_run_lint)"
  status="$(printf '%s' "$block" | jq -r '.status' 2>/dev/null)"
  if [[ "$status" == "pass" ]]; then
    _rt_record_check lint package.json 0
    echo "lint: 1/1 passed"
    _rt_emit_tier_time "lint" "$_t0" package.json
    return 0
  fi
  # An explicit skip (ZBUILD_LINT_CMD="" — a target with no linter, ADR-067/033)
  # ran zero checks: report 0/0 so the --tier all totals don't credit a phantom
  # pass. Still rc=0 — a skip never fails the suite.
  if [[ "$status" == "skipped" ]]; then
    echo "lint: 0/0 passed"
    _rt_emit_tier_time "lint" "$_t0"
    return 0
  fi
  echo "lint: FAIL (npm run lint)" >&2
  # #2138: the findings under the marker, and as the lint check's reason in its
  # result line (ADR-078 §3).
  if [[ -n "$_RT_RESULTS" ]]; then
    jq -r '.detail // .summary // empty' <<< "$block" > "$_RT_RESULTS/_check_lint.out" 2>/dev/null || true
    cat "$_RT_RESULTS/_check_lint.out" >&2 2>/dev/null || true
    _rt_record_check lint package.json 1 "$_RT_RESULTS/_check_lint.out"
  else
    jq -r '.detail // .summary // empty' <<< "$block" >&2 2>/dev/null || true
  fi
  echo "lint: 0/1 passed"
  _rt_emit_tier_time "lint" "$_t0" package.json
  return 1
}
