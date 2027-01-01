#!/usr/bin/env bash
# tests/unit/run-tests-timeout-report-test.sh — issue #1613
#
# run-tests.sh must report a file killed at its per-file time bound as a TIMEOUT,
# and runs each file clock-free, in a timer folder of its own (SPEC-7),
# not as an ordinary assertion FAIL. Conflating the two is what made #1609
# unsolvable: two investigations chased fabricated assertion failures that were
# only a timeout, one of them filing a bogus durability bug against
# core/state/atomic.sh.
#
# Hermetic: ZBUILD_TESTS_DIR + ZBUILD_PLUGINS_DIR + an empty
# ZBUILD_MUTATION_DIR point every discovery root at fixtures, so the real suite
# is never executed (and this file can therefore run inside the real suite).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUN_TESTS="$REPO_ROOT/scripts/run-tests.sh"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "run-tests.sh timeout reporting (#1613)"
setup_test_env "run-tests-timeout-report"

EMPTY="$TEST_TEMP_DIR/empty"
mkdir -p "$EMPTY"

# ─── Fixture: one instant pass, one genuine failure, one file that hangs ─────
# The hanging file marks when it hangs; its limit is then fired (ADR-012 §3).
HUNG="$TEST_TEMP_DIR/hung"
FIX="$TEST_TEMP_DIR/fix"
mkdir -p "$FIX/unit"
printf '#!/usr/bin/env bash\nexit 0\n'                                   > "$FIX/unit/a-ok-test.sh"
printf '#!/usr/bin/env bash\necho "genuine assertion broke" >&2\nexit 1\n' > "$FIX/unit/b-broken-test.sh"
printf '#!/usr/bin/env bash\necho "MARKER_BEFORE_HANG"\n: > "%s"\nsleep 600\n' "$HUNG"      > "$FIX/unit/c-hang-test.sh"
chmod +x "$FIX/unit"/*.sh

# _run_unit_tier <timeout_s> [fixture_dir] [grace] — run the unit tier against
# the fixture with that per-file bound, in the background; a file that hangs
# has its limit fired once it hangs (and its grace, when one is given), never
# waited out. Merged stdout+stderr into $OUT, rc into $RC.
_RUT_N=0
_run_unit_tier() {
    local bound="$1" fix="${2:-$FIX}" grace="${3:-}" p
    export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer-$(( ++_RUT_N ))"; mkdir -p "$_ZB_TEST_TIMER_DIR"
    rm -f "$HUNG" "$TEST_TEMP_DIR/rut.out" "$TEST_TEMP_DIR/rut.rc"
    local -a envs=(ZBUILD_TESTS_DIR="$fix" ZBUILD_PLUGINS_DIR="$EMPTY" ZBUILD_MUTATION_DIR="$EMPTY"
        ZBUILD_TEST_FILE_TIMEOUT="$bound" ZBUILD_TEST_PARALLEL_JOBS=0)
    [[ -z "$grace" ]] || envs+=(ZBUILD_TEST_KILL_GRACE="$grace")
    ( rc=0; env "${envs[@]}" bash "$RUN_TESTS" --tier unit > "$TEST_TEMP_DIR/rut.out" 2>&1 || rc=$?
      printf '%s' "$rc" > "$TEST_TEMP_DIR/rut.rc" ) & p=$!
    local f hangs=""
    for f in "$fix"/unit/*.sh; do grep -qs "$HUNG" "$f" && hangs="${f##*/}"; done
    if [[ -n "$hangs" ]]; then
        # The grace is fired only once the file's own limit was.
        if zb_test_timer_fire_when "$HUNG" "test-file-$hangs" && [[ -n "$grace" ]]; then zb_test_timer_fire_when "$_ZB_TEST_TIMER_DIR/grace.armed" grace; fi
    fi
    wait_for_exit "$p" 1200 >/dev/null 2>&1 || true
    OUT="$(cat "$TEST_TEMP_DIR/rut.out" 2>/dev/null)"; RC="$(cat "$TEST_TEMP_DIR/rut.rc" 2>/dev/null)"
    unset _ZB_TEST_TIMER_DIR
}

_run_unit_tier 600

# ─── SPEC-1: the bound-exceeded file is labelled TIMEOUT, naming the bound ───
assert_eq "[SPEC-1] hung file reports TIMEOUT naming the bound, not FAIL" "1" \
    "$(printf '%s\n' "$OUT" | grep -cE '^unit: TIMEOUT .*c-hang-test\.sh \(exceeded 600s, rc=[0-9]+\)$')"

assert_eq "[SPEC-1] hung file does NOT report as an ordinary FAIL" "0" \
    "$(printf '%s\n' "$OUT" | grep -cE '^unit: FAIL .*c-hang-test\.sh$')"

# ─── SPEC-2: its output is still replayed, fenced as untrustworthy ───────────
# The output must survive (it is often the only clue about where the file hung),
# but a reader must not mistake it for findings.
assert_eq "[SPEC-2] timed-out file's captured output is still shown" "1" \
    "$(printf '%s\n' "$OUT" | grep -c 'MARKER_BEFORE_HANG')"

assert_eq "[SPEC-2] that output is marked UNTRUSTWORTHY" "1" \
    "$(printf '%s\n' "$OUT" | grep -c 'UNTRUSTWORTHY')"

# ─── SPEC-3: the tier summary counts timeouts separately ────────────────────
assert_eq "[SPEC-3] tier summary counts timeouts distinctly from failures" "1" \
    "$(printf '%s\n' "$OUT" | grep -cE '^unit: 1/3 passed \(1 timed out\)$')"

# ─── SPEC-4 (guard): a genuine failure is still a FAIL, unchanged ────────────
assert_eq "[SPEC-4] genuinely failing file still reports FAIL" "1" \
    "$(printf '%s\n' "$OUT" | grep -cE '^unit: FAIL .*b-broken-test\.sh$')"

assert_eq "[SPEC-4] genuine failure is not relabelled TIMEOUT" "0" \
    "$(printf '%s\n' "$OUT" | grep -cE '^unit: TIMEOUT .*b-broken-test\.sh')"

assert_eq "[SPEC-4] tier still exits non-zero when files fail" "1" "$RC"

# ─── SPEC-4b (guard): with no timeouts, the summary is byte-identical to before ─
# The bound is disabled, so the hung file is the only casualty removed; re-run
# with just the pass + genuine-failure files to prove the note is absent when
# nothing timed out (no stray "(0 timed out)").
rm -f "$FIX/unit/c-hang-test.sh"
_run_unit_tier 0
assert_eq "[SPEC-4b] no timeouts → summary carries no timeout note" "1" \
    "$(printf '%s\n' "$OUT" | grep -cE '^unit: 1/2 passed$')"

# ─── SPEC-6: skipped AND timed out in the same tier render as one readable note ─
# The combination was untested when the note was first written, and the original
# `IFS=', '` + "${arr[*]}" join silently produced "(1 skipped,1 timed out)" —
# ${arr[*]} joins on the FIRST character of IFS only. Neither single-note path
# could expose it. Restore the hanging file and add a file that reports a skip.
printf '#!/usr/bin/env bash\necho "MARKER_BEFORE_HANG"\n: > "%s"\nsleep 600\n' "$HUNG" > "$FIX/unit/c-hang-test.sh"
cat > "$FIX/unit/d-skip-test.sh" <<'SKIPFIX'
#!/usr/bin/env bash
# Records a skip the way skip_on_platform does: one line in ZBUILD_TEST_SKIP_LOG.
[[ -n "${ZBUILD_TEST_SKIP_LOG:-}" ]] && echo "d-skip-test.sh: skipped" >> "$ZBUILD_TEST_SKIP_LOG"
exit 0
SKIPFIX
chmod +x "$FIX/unit/c-hang-test.sh" "$FIX/unit/d-skip-test.sh"
_run_unit_tier 600
assert_eq "[SPEC-6] both notes render with a comma AND a space" "1" \
    "$(printf '%s\n' "$OUT" | grep -cE '^unit: [0-9]+/[0-9]+ passed \(1 skipped, 1 timed out\)$')"

assert_eq "[SPEC-6] the two notes are not run together without a space" "0" \
    "$(printf '%s\n' "$OUT" | grep -c 'skipped,1 timed out')"

# ─── RT-K-STRUCT: unconditional structural wiring check ──────────────────────
# run-tests.sh must build _rt_tout through the shared helper WITH its kill grace,
# so a SIGTERM-ignoring child is escalated to SIGKILL; RT-K below proves the
# same wiring behaviourally.
assert_eq "RT-K-STRUCT: run-tests.sh _rt_tout wires the grace for SIGKILL escalation" "1" \
    "$(grep -cF '_acceptance_timeout_prefix "$_RT_FILE_TIMEOUT" "$_RT_KILL_GRACE"' "$RUN_TESTS")"

# ─── RT-K: SIGTERM-ignoring file is escalated to SIGKILL by the grace ────────
# Proves the grace in _rt_tout is load-bearing: a file that ignores TERM is
# killed once its grace is reached → rc=137 → run-tests reports TIMEOUT with
# rc=137. Without the grace, the TERM alone leaves it running and the bounded
# wait below gives up with no rc=137 line.
FIX_TRAP="$TEST_TEMP_DIR/fix-trap"
mkdir -p "$FIX_TRAP/unit"
printf '#!/usr/bin/env bash\ntrap "" SIGTERM\n: > "%s"\nwhile :; do sleep 600 || true; done\n' "$HUNG" > "$FIX_TRAP/unit/trap-sigterm-test.sh"
chmod +x "$FIX_TRAP/unit/trap-sigterm-test.sh"
_run_unit_tier 600 "$FIX_TRAP" 600
assert_eq "RT-K: SIGTERM-ignoring file escalated to SIGKILL by the grace (rc=137 in TIMEOUT)" "1" \
    "$(printf '%s\n' "$OUT" | grep -cE 'TIMEOUT .*trap-sigterm-test\.sh \(exceeded 600s, rc=137\)$')"

# ─── SPEC-7: each file runs clock-free, in a timer folder of its own ─────────
# A limit a file never fires waits until the file's own limit ends the file:
# it is reported TIMEOUT, never passed slowly (ADR-012 §3). Its folder is gone
# once the run ends, so no wait it left outlives it.
FIX_NC="$TEST_TEMP_DIR/fix-noclock"; NCF="$TEST_TEMP_DIR/nc-f" NCG="$TEST_TEMP_DIR/nc-g"
mkdir -p "$FIX_NC/unit"
cat > "$FIX_NC/unit/f-limit-test.sh" <<FLIM
#!/usr/bin/env bash
source "$REPO_ROOT/scripts/lib/timeout-cmd.sh"
d="\${_ZB_TEST_NO_CLOCK:-}"; [[ -d "\$d" ]] && h=yes || h=no
zb_timer_wait 1 never & w=\$!
a=unarmed; for (( i = 0; i < 100; i++ )); do [[ -n "\$d" && -e "\$d/never.armed" ]] && { a=armed; break; }; sleep 0.05; done
printf '%s|%s|%s' "\$d" "\$h" "\$a" > "$NCF"
: > "$HUNG"
wait "\$w"
FLIM
cat > "$FIX_NC/unit/g-ok-test.sh" <<GOK
#!/usr/bin/env bash
d="\${_ZB_TEST_NO_CLOCK:-}"; [[ -d "\$d" ]] && h=yes || h=no
printf '%s|%s' "\$d" "\$h" > "$NCG"
GOK
chmod +x "$FIX_NC/unit"/*.sh
_run_unit_tier 600 "$FIX_NC"
_f7="$(cat "$NCF" 2>/dev/null)"; _g7="$(cat "$NCG" 2>/dev/null)"
_fd="${_f7%%|*}" _gd="${_g7%%|*}"
assert_eq "[SPEC-7] each file is given a timer folder of its own, there while it runs" "yes|yes|yes" \
    "$([[ -n "$_fd" && -n "$_gd" && "$_fd" != "$_gd" ]] && echo yes || echo no)|$(cut -d'|' -f2 <<< "$_f7")|${_g7##*|}"
assert_eq "[SPEC-7] a limit the file never fires is armed in it and waits: the file is reported TIMEOUT" "armed|1" \
    "${_f7##*|}|$(printf '%s\n' "$OUT" | grep -cE '^unit: TIMEOUT .*f-limit-test\.sh \(exceeded 600s, rc=[0-9]+\)$')"
assert_eq "[SPEC-7] ...and the folders are gone once the run ends" "gone|gone" \
    "$([[ -n "$_fd" && ! -e "$_fd" ]] && echo gone || echo there)|$([[ -n "$_gd" && ! -e "$_gd" ]] && echo gone || echo there)"

# A run stopped while a file runs leaves no folder behind either.
FIX_NC2="$TEST_TEMP_DIR/fix-noclock2"; mkdir -p "$FIX_NC2/unit"
cp "$FIX_NC/unit/f-limit-test.sh" "$FIX_NC2/unit/"
export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer-nc2"; mkdir -p "$_ZB_TEST_TIMER_DIR"
rm -f "$HUNG" "$NCF"
env ZBUILD_TESTS_DIR="$FIX_NC2" ZBUILD_PLUGINS_DIR="$EMPTY" ZBUILD_MUTATION_DIR="$EMPTY" ZBUILD_TEST_FILE_TIMEOUT=600 \
    ZBUILD_TEST_PARALLEL_JOBS=0 bash "$RUN_TESTS" --tier unit > "$TEST_TEMP_DIR/nc2.out" 2>&1 & _p72=$!
wait_for_file "$HUNG" && kill -TERM "$_p72" 2>/dev/null
wait_for_exit "$_p72" 1200 >/dev/null 2>&1 || true
_f72="$(cat "$NCF" 2>/dev/null)"; _fd2="${_f72%%|*}"
assert_eq "[SPEC-7] a run stopped while a file runs: that file's folder is gone too" "gone" \
    "$([[ -n "$_fd2" && ! -e "$_fd2" ]] && echo gone || echo "there (${_fd2:-none recorded})")"

# With no folder to be had, the file runs on the clock, as the line says: a mode
# the runner itself was run in (a nested run) is not handed on.
NCH="$TEST_TEMP_DIR/nc-h"; FIX_NC3="$TEST_TEMP_DIR/fix-noclock3"; mkdir -p "$FIX_NC3/unit"
printf '#!/usr/bin/env bash\nprintf "%%s" "${_ZB_TEST_NO_CLOCK:-none}" > "%s"\n' "$NCH" > "$FIX_NC3/unit/h-test.sh"
# A mktemp that cannot make a file's timer folder (and makes everything else)
# stands in for a temp folder that has run out of room.
_nomk="$TEST_TEMP_DIR/no-mktemp"; mkdir -p "$_nomk"; _rmk="$(command -v mktemp)"
printf '#!/bin/sh\ncase "$*" in *zbuild-noclock*|*/f.XXXXXX*) exit 1 ;; esac\nexec "%s" "$@"\n' "$_rmk" > "$_nomk/mktemp"; chmod +x "$_nomk/mktemp"
_o73="$(env PATH="$_nomk:$PATH" _ZB_TEST_NO_CLOCK="$TEST_TEMP_DIR/outer-nc" ZBUILD_TESTS_DIR="$FIX_NC3" ZBUILD_PLUGINS_DIR="$EMPTY" \
    ZBUILD_MUTATION_DIR="$EMPTY" ZBUILD_TEST_PARALLEL_JOBS=0 bash "$RUN_TESTS" --tier unit 2>&1)" || true
assert_eq "[SPEC-7] no folder to be had: the file runs on the clock, and a line says so" "none|yes" \
    "$(cat "$NCH" 2>/dev/null)|$(grep -q 'its limits run on the clock' <<< "$_o73" && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
