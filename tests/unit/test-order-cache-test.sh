#!/usr/bin/env bash
# tests/unit/test-order-cache-test.sh — the test harness keeps the test order up
# to date itself, in a cache outside git (#2684, ADR-065 §5).
#
# Why: scripts/run-tests.sh orders the pool by tests/test-durations.tsv, which
# only a full run rebuilds. A pipeline run cannot rebuild it (the build stage
# never runs the full suite, and delivery opens a PR only on the commit the run
# tested), so a run that added a test file failed the lint on every try. Now
# the harness merges what each run measures into a cache outside the working
# tree, every environment learning from its own runs, and the committed file is
# only the seed for a fresh machine.
#
# Q1 [change] a run merges each file it ran into the cache, in seconds, and
#             changes nothing in the tree; the runner's own log is what the
#             merge reads (the format the other cases' logs use)
# Q2 [change] the order reads the cache before the seed, and a file in neither
#             starts first
# Q3 [change] a partial run updates only the files it ran; a file that no
#             longer exists drops out of the cache
# Q4 [guard]  a run on a test tree other than the repository's writes no cache
#             unless one is named (ZBUILD_TEST_ORDER_CACHE), so a test's nested
#             run never touches a developer's cache
# Q5 [change] the default cache is keyed by the repository's git directory:
#             two worktrees and a test-stage copy (.git/commondir) share it, it
#             lives under XDG_CACHE_HOME, and a tree with no git keys by path
# Q6 [change] each tier says where its order came from, on stderr
# Q7 [change] test-durations.sh --from-cache writes the seed from the cache;
#             the lint passes on it
# Q8 [change] CI restores the cache, saves it under a new key, and deletes the
#             job's older entries
# Q9 [change] the prune keeps the newest entry of the job's key prefix on the
#             ref and names every older one, and no other job's or ref's entry
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUN_TESTS="$REPO_ROOT/scripts/run-tests.sh"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "the harness keeps the test order itself (#2684, ADR-065)"
setup_test_env "test-order-cache"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
LIB="$REPO_ROOT/scripts/lib/test-order-cache.sh"
export XDG_CACHE_HOME="$T/xdg"   # never the developer's cache

FAKE="$T/fake"; EMPTY="$T/empty"; LOG="$T/started.log"
mkdir -p "$FAKE/unit" "$EMPTY"
_mk() {   # <name>: a passing test file that logs when it starts
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s" >> "%s"\n' "$1" "$LOG" > "$FAKE/unit/$1-test.sh"
    chmod +x "$FAKE/unit/$1-test.sh"
}
_mk a; _mk b; _mk c
_run() {   # [env assignments...] [-- extra args]
    : > "$LOG"
    env -u ZBUILD_TEST_PARALLEL_JOBS -u ZBUILD_SERIAL_TESTS -u ZBUILD_TEST_DURATIONS_FILE \
        -u ZBUILD_DISCOVERY_MEMO_DIR -u ZBUILD_TEST_ORDER_CACHE -u ZBUILD_TEST_TIMING_FILE \
        ZBUILD_TESTS_DIR="$FAKE" ZBUILD_PLUGINS_DIR="$EMPTY" ZBUILD_TEST_PARALLEL_JOBS=1 \
        "$@" bash "$RUN_TESTS" --tier unit > "$T/out" 2> "$T/err" || true
}
_order() { tr '\n' ' ' < "$LOG" | sed 's/ $//'; }

# ── Q1 ───────────────────────────────────────────────────────────────────────
C="$T/q1.tsv"
_before="$(cd "$FAKE" && ls -la unit)"
_run ZBUILD_TEST_ORDER_CACHE="$C"
assert_eq "[Q1] the cache holds one line per file run" "3" "$(grep -c . "$C" 2>/dev/null || true)"
assert_eq "[Q1] each line is <seconds>TAB<path>" "3" \
    "$(grep -cE $'^[0-9]+([.][0-9]+)?\t'"$FAKE"'/unit/[abc]-test\.sh$' "$C" 2>/dev/null || true)"
assert_eq "[Q1] nothing in the tree changed" "$_before" "$(cd "$FAKE" && ls -la unit)"
# The runner's own timing log, merged by the lib, gives the same lines: the
# hand-written logs below use the format the runner writes.
_run ZBUILD_TEST_TIMING_FILE="$T/q1-timing.log"
# shellcheck source=../../scripts/lib/test-order-cache.sh
source "$LIB"
zb_test_order_merge "$T/q1-timing.log" "$T/q1-from-log.tsv" "$REPO_ROOT"
assert_eq "[Q1] the runner's timing log merges into the same paths" \
    "$(cut -f2 "$C" | sort)" "$(cut -f2 "$T/q1-from-log.tsv" 2>/dev/null | sort)"

# ── Q2 ───────────────────────────────────────────────────────────────────────
# The seed says b, then a; the cache says a, then c. c starts after a (cache),
# b has only the seed, and nothing is unknown here.
printf '30\t%s\n10\t%s\n' "$FAKE/unit/b-test.sh" "$FAKE/unit/a-test.sh" > "$T/seed.tsv"
printf 'file 50000 %s\nfile 20000 %s\n' "$FAKE/unit/a-test.sh" "$FAKE/unit/c-test.sh" > "$T/q2.log"
: > "$T/q2.tsv"; zb_test_order_merge "$T/q2.log" "$T/q2.tsv" "$REPO_ROOT"
cp "$T/q2.tsv" "$T/q2-run1.tsv"
_run ZBUILD_TEST_ORDER_CACHE="$T/q2-run1.tsv" ZBUILD_TEST_DURATIONS_FILE="$T/seed.tsv"
assert_eq "[Q2] the cache wins over the seed: a 50s, b 30s (seed), c 20s" "a b c" "$(_order)"
_mk d
cp "$T/q2.tsv" "$T/q2-run2.tsv"
_run ZBUILD_TEST_ORDER_CACHE="$T/q2-run2.tsv" ZBUILD_TEST_DURATIONS_FILE="$T/seed.tsv"
assert_eq "[Q2] a file in neither starts first" "d a b c" "$(_order)"
mv "$FAKE/unit/d-test.sh" "$T/d-gone"

# ── Q3 ───────────────────────────────────────────────────────────────────────
printf 'file 7000 %s\nfile 8000 %s\nfile 9000 %s\n' "$FAKE/unit/a-test.sh" "$FAKE/unit/b-test.sh" "$T/gone-test.sh" > "$T/q3a.log"
: > "$T/q3.tsv"; zb_test_order_merge "$T/q3a.log" "$T/q3.tsv" "$REPO_ROOT"
printf 'file 1000 %s\n' "$FAKE/unit/a-test.sh" > "$T/q3b.log"
zb_test_order_merge "$T/q3b.log" "$T/q3.tsv" "$REPO_ROOT"
assert_contains "[Q3] the file the run ran takes its new time" "$(cat "$T/q3.tsv")" $'1.000\t'"$FAKE/unit/a-test.sh"
assert_contains "[Q3] a file the run did not run keeps its time" "$(cat "$T/q3.tsv")" $'8.000\t'"$FAKE/unit/b-test.sh"
_gone=no; grep -qF "$T/gone-test.sh" "$T/q3.tsv" && _gone=yes
assert_eq "[Q3] a file that no longer exists drops out" "no" "$_gone"

# ── Q4 ───────────────────────────────────────────────────────────────────────
_run
_made=no; [[ -e "$XDG_CACHE_HOME/zbuild" ]] && _made=yes
assert_eq "[Q4] a run on another test tree, with no cache named, writes none" "no" "$_made"

# ── Q5 ───────────────────────────────────────────────────────────────────────
_p1=""; _p2=""; _p3=""; _p4=""
G="$T/repo"; mkdir -p "$G" && git -C "$G" init -q && git -C "$G" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
git -C "$G" worktree add -q "$T/wt" -b w 2>/dev/null
zb_test_order_cache_path_v _p1 "$G"; zb_test_order_cache_path_v _p2 "$T/wt"
assert_eq "[Q5] two worktrees of one repository share one cache" "$_p1" "$_p2"
case "$_p1" in "$XDG_CACHE_HOME/zbuild/"*) _under=yes ;; *) _under=no ;; esac
assert_eq "[Q5] the cache lives under XDG_CACHE_HOME/zbuild" "yes" "$_under"
mkdir -p "$T/stage/.git"; git -C "$G" rev-parse --path-format=absolute --git-common-dir > "$T/stage/.git/commondir"
git -C "$G" rev-parse HEAD > "$T/stage/.git/HEAD"
zb_test_order_cache_path_v _p3 "$T/stage"
assert_eq "[Q5] a test-stage copy (.git/commondir) shares it too" "$_p1" "$_p3"
mkdir -p "$T/nogit"; zb_test_order_cache_path_v _p4 "$T/nogit"
_differs=no; [[ -n "$_p4" && "$_p4" != "$_p1" ]] && _differs=yes
assert_eq "[Q5] a tree with no git gets its own cache, by path" "yes" "$_differs"

# ── Q6 ───────────────────────────────────────────────────────────────────────
_mk d
cp "$T/q2.tsv" "$T/q6.tsv"
_run ZBUILD_TEST_ORDER_CACHE="$T/q6.tsv" ZBUILD_TEST_DURATIONS_FILE="$T/seed.tsv"
assert_contains "[Q6] the tier says where its order came from" "$(cat "$T/err")" \
    "order (unit): 2 from cache, 1 from seed, 1 new"
mv "$FAKE/unit/d-test.sh" "$T/d-gone-2"

# ── Q7 ───────────────────────────────────────────────────────────────────────
R="$T/seedrepo"; mkdir -p "$R/scripts/lib" "$R/tests/unit"
cp "$REPO_ROOT/scripts/lib/test-durations.sh" "$REPO_ROOT/scripts/lib/test-order-cache.sh" "$R/scripts/lib/"
for _n in x y; do printf '#!/usr/bin/env bash\n' > "$R/tests/unit/$_n-test.sh"; done
R="$(cd "$R" && pwd)"
printf 'file 4000 %s\nfile 9000 %s\n' "$R/tests/unit/x-test.sh" "$R/tests/unit/y-test.sh" > "$T/q7.log"
: > "$T/q7.tsv"; zb_test_order_merge "$T/q7.log" "$T/q7.tsv" "$R"
ZBUILD_TEST_ORDER_CACHE="$T/q7.tsv" bash "$R/scripts/lib/test-durations.sh" --from-cache 2> "$T/q7.err"; _frc=$?
assert_eq "[Q7] --from-cache succeeds" "0" "$_frc"
assert_eq "[Q7] the seed is the cache, repo-relative, longest first" \
    "$(printf '9\ttests/unit/y-test.sh\n4\ttests/unit/x-test.sh')" "$(cat "$R/tests/test-durations.tsv" 2>/dev/null)"
bash "$REPO_ROOT/scripts/lib/lint-test-durations.sh" "$R" > "$T/q7.lint" 2>&1; _lrc=$?
assert_eq "[Q7] the lint passes on the seed --from-cache writes" "0" "$_lrc"

# ── Q8 ───────────────────────────────────────────────────────────────────────
_wf="$(cat "$REPO_ROOT/.github/workflows/test.yml")"
assert_contains "[Q8] CI restores the order cache" "$_wf" "uses: actions/cache/restore@"
assert_contains "[Q8] CI saves it under a new key each run" "$_wf" 'test-order-${{ runner.os }}-${{ github.job }}-${{ github.run_id }}-${{ github.run_attempt }}'
assert_contains "[Q8] CI saves it" "$_wf" "uses: actions/cache/save@"
assert_contains "[Q8] CI deletes the job's older entries" "$_wf" "bash scripts/lib/test-order-cache-prune.sh"

# ── Q9 ───────────────────────────────────────────────────────────────────────
# The JSON shape `gh cache list --json id,key,ref,createdAt` gives.
_list='[{"id":11,"key":"test-order-Linux-unit-100-1","ref":"refs/pull/5/merge","createdAt":"2026-12-01T10:00:00Z"},
{"id":12,"key":"test-order-Linux-unit-101-1","ref":"refs/pull/5/merge","createdAt":"2026-12-01T11:00:00Z"},
{"id":13,"key":"test-order-Linux-unit-102-1","ref":"refs/pull/5/merge","createdAt":"2026-12-01T12:00:00Z"},
{"id":14,"key":"test-order-Linux-integration-100-1","ref":"refs/pull/5/merge","createdAt":"2026-12-01T09:00:00Z"},
{"id":15,"key":"test-order-Linux-unit-90-1","ref":"refs/heads/main","createdAt":"2026-11-30T09:00:00Z"}]'
_ids="$(zb_test_order_prune_ids "test-order-Linux-unit-" "refs/pull/5/merge" <<< "$_list" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "[Q9] the job's older entries on this ref are named, the newest kept" "11 12" "$_ids"

print_test_results
