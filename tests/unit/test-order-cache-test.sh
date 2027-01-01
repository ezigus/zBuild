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
# The timing logs the merge cases read are written by the runner's own writer,
# zb_test_order_note, with a start time it is given.
#
# Q1  [change] a run of a repository's own tests writes the repository's
#              default cache: a line per file, in seconds; nothing in the tree
#              changes; with CI's timing file set, the same times reach it
# Q2  [change] the order reads the cache before the seed; a file in neither
#              starts first
# Q3  [change] the merge: the last time wins, a file the run did not run keeps
#              its time, a gone file stays (worktrees share the cache); the
#              default cache takes only files inside the repository; two merges
#              at once both land; the cache is replaced, never written in place
# Q4  [guard]  no cache is written for another test tree unless one is named,
#              for `off`, or for a file outside the repository
# Q5  [change] the default cache is keyed by the repository's git directory:
#              two worktrees and the test stage's copy share it; different
#              repositories never share a key; a tree with no git has none
# Q6  [change] each tier says where its order came from, on stderr
# Q7  [change] --from-cache writes the seed from the default cache: files of
#              this tree the suite runs, whole seconds; with no cache it fails
#              and leaves the seed as it was; the lint passes on what it writes
# Q8  [change] CI: each job that runs a pool restores its newest cache and saves
#              a new one; only a separate job, running the default branch's
#              code, may delete caches
# Q9  [change] the prune keeps the newest entry of each OS-and-job on the ref,
#              by date, and names every older one, never another ref's
# Q10 [change] the prune deletes what Q9 names; a token that may not list or
#              delete is a warning, never a failed job
# Q11 [change] the order sorts the cache's decimal seconds the same in a locale
#              whose decimal mark is a comma
# Q12 [change] a merge that cannot write the cache says so on stderr, and
#              leaves no temporary file; a very long repository path still
#              gets a cache file (review on #2684)
# Q13 [change] a test's own runs never reach a developer's cache: every test
#              file the runner runs sees ZBUILD_TEST_ORDER_CACHE=off, so a run
#              it starts writes none unless it names one (review on #2684)
# Q14 [change] the cache lives under $HOME (which a test's setup sandboxes),
#              never XDG_CACHE_HOME, and with HOME unset there is none and the
#              run goes on; a coverage run, slowed by its tracer,
#              merges nothing; a run whose cache cannot be written still passes,
#              saying so; the per-file note starts no process (review on #2684)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUN_TESTS="$REPO_ROOT/scripts/run-tests.sh"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/test-order-cache.sh
source "$REPO_ROOT/scripts/lib/test-order-cache.sh"

print_test_header "the harness keeps the test order itself (#2684, ADR-065)"
setup_test_env "test-order-cache"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
# A developer's XDG cache, which no run here may touch (Q14); HOME is the
# test's own (setup_test_env).
export XDG_CACHE_HOME="$T/dev-xdg"; mkdir -p "$XDG_CACHE_HOME"

# _ago <seconds> — a start time that many seconds before now, as EPOCHREALTIME
# writes it, for zb_test_order_note.
_ago() {
    local _n="${EPOCHREALTIME/[.,]/}"; _n=$((10#$_n - $1 * 1000000))
    printf '%d.%06d' $((_n / 1000000)) $((_n % 1000000))
}
_note() { zb_test_order_note "$1" "$(_ago "$2")" "$3"; }   # <log> <seconds> <file>
_secs() { awk -F'\t' -v p="$2" '$2 == p { print int($1) }' "$1" 2>/dev/null; }   # <cache> <key>
_clean_env=(env -u ZBUILD_TEST_PARALLEL_JOBS -u ZBUILD_SERIAL_TESTS -u ZBUILD_TEST_DURATIONS_FILE
    -u ZBUILD_DISCOVERY_MEMO_DIR -u ZBUILD_TEST_ORDER_CACHE -u ZBUILD_TEST_TIMING_FILE
    -u ZBUILD_TESTS_DIR -u ZBUILD_PLUGINS_DIR)

# A repository shaped like this one: its own scripts/, two unit tests, git.
R="$T/repo"
mkdir -p "$R/tests/unit" "$R/plugins" "$R/config" && cp -R "$REPO_ROOT/scripts" "$R/" && cp "$REPO_ROOT/config/required-software.txt" "$R/config/"
for _n in x y; do printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/$_n-test.sh"; done
git -C "$R" init -q && git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -qm base
R="$(cd "$R" && pwd)"
RC=""; zb_test_order_cache_path_v RC "$R"
# The repository's own tests, named as such: the runner's nested-run guard
# (ZBUILD_RUN_TESTS_ACTIVE, set when this file runs in the suite) lets a run
# through that names its test folders, and these are the repository's own.
_rown=(ZBUILD_TESTS_DIR="$R/tests" ZBUILD_PLUGINS_DIR="$R/plugins")
_rrun() { "${_clean_env[@]}" "${_rown[@]}" ZBUILD_TEST_PARALLEL_JOBS=1 "$@" bash "$R/scripts/run-tests.sh" --tier unit > "$T/rout" 2> "$T/rerr"; }

# A fake tier elsewhere, its files logging when they start.
FAKE="$T/fake"; EMPTY="$T/empty"; LOG="$T/started.log"
mkdir -p "$FAKE/unit" "$EMPTY"
_mk() {
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s" >> "%s"\n' "$1" "$LOG" > "$FAKE/unit/$1-test.sh"
    chmod +x "$FAKE/unit/$1-test.sh"
}
_mk a; _mk b; _mk c
_run() {
    : > "$LOG"
    "${_clean_env[@]}" ZBUILD_TESTS_DIR="$FAKE" ZBUILD_PLUGINS_DIR="$EMPTY" ZBUILD_TEST_PARALLEL_JOBS=1 \
        "$@" bash "$RUN_TESTS" --tier unit > "$T/out" 2> "$T/err" || true
}
_order() { tr '\n' ' ' < "$LOG" | sed 's/ $//'; }

# ── Q1 ───────────────────────────────────────────────────────────────────────
_rrun
assert_eq "[Q1] a run of the repository's own tests writes its default cache" "2" \
    "$(grep -cE $'^[0-9]+\\.[0-9]{3}\ttests/unit/[xy]-test\\.sh$' "$RC" 2>/dev/null || true)"
assert_eq "[Q1] nothing in the tree changed" "" "$(git -C "$R" status --porcelain)"
mv "$RC" "$T/q1-first.tsv" 2>/dev/null
# A file that takes a known while, so a wrong start time cannot pass.
printf '#!/usr/bin/env bash\nsleep 0.4\n' > "$R/tests/unit/slow-test.sh"
_rrun ZBUILD_TEST_TIMING_FILE="$T/q1-timing.log"
mv "$R/tests/unit/slow-test.sh" "$T/slow-test-away"
_tms="$(awk '$1 == "file" && $3 ~ /slow-test\.sh$/ { print $2 }' "$T/q1-timing.log" 2>/dev/null)"
_cs="$(awk -F'\t' '$2 == "tests/unit/slow-test.sh" { print $1 }' "$RC" 2>/dev/null)"
_agree=no
[[ -n "$_tms" && -n "$_cs" ]] && awk -v m="$_tms" -v s="$_cs" 'BEGIN { d = m / 1000 - s; exit !(m >= 400 && d < 0.05 && d > -0.05) }' && _agree=yes
assert_eq "[Q1] with CI's timing file set, the same time reaches the cache, in seconds (${_tms:-?} ms, ${_cs:-?} s)" "yes" "$_agree"

# ── Q2 ───────────────────────────────────────────────────────────────────────
printf '30\t%s\n10\t%s\n' "$FAKE/unit/b-test.sh" "$FAKE/unit/a-test.sh" > "$T/seed.tsv"
: > "$T/q2.log"; _note "$T/q2.log" 50 "$FAKE/unit/a-test.sh"; _note "$T/q2.log" 20 "$FAKE/unit/c-test.sh"
zb_test_order_merge "$T/q2.log" "$T/q2.tsv" "$REPO_ROOT"
cp "$T/q2.tsv" "$T/q2-run1.tsv"
_run ZBUILD_TEST_ORDER_CACHE="$T/q2-run1.tsv" ZBUILD_TEST_DURATIONS_FILE="$T/seed.tsv"
assert_eq "[Q2] the cache wins over the seed: a 50s, b 30s (seed), c 20s" "a b c" "$(_order)"
_mk d; cp "$T/q2.tsv" "$T/q2-run2.tsv"
_run ZBUILD_TEST_ORDER_CACHE="$T/q2-run2.tsv" ZBUILD_TEST_DURATIONS_FILE="$T/seed.tsv"
assert_eq "[Q2] a file in neither starts first" "d a b c" "$(_order)"

# ── Q6 ───────────────────────────────────────────────────────────────────────
# Q2's second run: a and c from the cache, b from the seed, d new.
assert_contains "[Q6] the tier says where its order came from" "$(cat "$T/err")" \
    "order (unit): 2 from cache, 1 from seed, 1 new"
mv "$FAKE/unit/d-test.sh" "$T/d-gone"

# ── Q3 ───────────────────────────────────────────────────────────────────────
: > "$T/q3a.log"; _note "$T/q3a.log" 7 "$R/tests/unit/x-test.sh"; _note "$T/q3a.log" 8 "$R/tests/unit/y-test.sh"
_note "$T/q3a.log" 9 "$R/tests/unit/gone-test.sh"; _note "$T/q3a.log" 6 "$T/outside-test.sh"
zb_test_order_merge "$T/q3a.log" "$T/q3.tsv" "$R"
: > "$T/q3b.log"; _note "$T/q3b.log" 1 "$R/tests/unit/x-test.sh"
zb_test_order_merge "$T/q3b.log" "$T/q3.tsv" "$R"
assert_eq "[Q3] the file the run ran takes its new time" "1" "$(_secs "$T/q3.tsv" tests/unit/x-test.sh)"
assert_eq "[Q3] a file the run did not run keeps its time" "8" "$(_secs "$T/q3.tsv" tests/unit/y-test.sh)"
assert_eq "[Q3] a file gone from this tree stays: another worktree may have it" "9" "$(_secs "$T/q3.tsv" tests/unit/gone-test.sh)"
assert_eq "[Q3] a named cache keeps a file outside the repository" "6" "$(_secs "$T/q3.tsv" "$T/outside-test.sh")"
zb_test_order_merge "$T/q3a.log" "$T/q3-in.tsv" "$R" inside
assert_eq "[Q3] the default cache takes only files inside the repository" "" "$(_secs "$T/q3-in.tsv" "$T/outside-test.sh")"
_ino0="$(ls -i "$T/q3.tsv" | awk '{ print $1 }')"
zb_test_order_merge "$T/q3b.log" "$T/q3.tsv" "$R"
_ino1="$(ls -i "$T/q3.tsv" | awk '{ print $1 }')"
_replaced=no; [[ "$_ino0" != "$_ino1" ]] && _replaced=yes
assert_eq "[Q3] the cache is replaced by a new file, never written in place" "yes" "$_replaced"
_left="$(find "$T" -maxdepth 1 -name 'q3.tsv.*.tmp' | wc -l | tr -d ' ')"
assert_eq "[Q3] no temporary file is left behind" "0" "$_left"
: > "$T/q3c1.log"; : > "$T/q3c2.log"
_t0="$(_ago 1)"
for _i in $(seq 1 400); do
    zb_test_order_note "$T/q3c1.log" "$_t0" "$R/c1-$_i-test.sh"
    zb_test_order_note "$T/q3c2.log" "$_t0" "$R/c2-$_i-test.sh"
done
zb_test_order_merge "$T/q3c1.log" "$T/q3c.tsv" "$R" & _w1=$!
zb_test_order_merge "$T/q3c2.log" "$T/q3c.tsv" "$R" & _w2=$!
wait "$_w1" "$_w2"
assert_eq "[Q3] two merges at once both land" "800" "$(grep -c . "$T/q3c.tsv")"

# ── Q4 ───────────────────────────────────────────────────────────────────────
mv "$RC" "$T/q4-before.tsv"
_run
_made=no; [[ -n "$(find "$HOME" "$XDG_CACHE_HOME" -name '*.tsv' 2>/dev/null)" ]] && _made=yes
assert_eq "[Q4] a run on another test tree, with no cache named, writes none" "no" "$_made"
mkdir -p "$T/offcwd"
( cd "$T/offcwd" || exit 1; _rrun ZBUILD_TEST_ORDER_CACHE=off )
_made=no; [[ -n "$(find "$HOME" "$XDG_CACHE_HOME" -name '*.tsv' 2>/dev/null)" ]] && _made=yes
assert_eq "[Q4] off writes no cache" "no" "$_made"
assert_eq "[Q4] off is not taken for a path: nothing appears where the run was started" "" "$(ls -A "$T/offcwd")"
assert_eq "[Q4] …nor in the tree" "" "$(git -C "$R" status --porcelain)"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/fixture-test.sh"
"${_clean_env[@]}" bash "$R/scripts/run-tests.sh" --files "$T/fixture-test.sh" > /dev/null 2>&1
( cd "$T" || exit 1; "${_clean_env[@]}" bash "$R/scripts/run-tests.sh" --files fixture-test.sh > /dev/null 2>&1 )
assert_eq "[Q4] a file outside the repository, run with --files, is not cached" "" "$(_secs "$RC" "$T/fixture-test.sh")"
assert_eq "[Q4] …nor when named by a path relative to where the run started" "" "$(_secs "$RC" fixture-test.sh)"
( cd "$R" || exit 1; "${_clean_env[@]}" bash "$R/scripts/run-tests.sh" --files ../fixture-test.sh ./tests/unit/x-test.sh > /dev/null 2>&1 )
assert_eq "[Q4] …nor when its relative path climbs out with .." "" "$(grep -F '..' "$RC" 2>/dev/null)"
assert_eq "[Q4] a ./ path is cached under the file's one key" "" "$(grep -F './' "$RC" 2>/dev/null)"

# ── Q5 ───────────────────────────────────────────────────────────────────────
_p1=""; _p2=""; _p3=""; _p4=""; _p5=""; _p6=""
G="$T/g"; mkdir -p "$G" && git -C "$G" init -q && git -C "$G" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
git -C "$G" worktree add -q "$T/wt" -b w 2>/dev/null
zb_test_order_cache_path_v _p1 "$G"; zb_test_order_cache_path_v _p2 "$T/wt"
assert_eq "[Q5] two worktrees of one repository share one cache" "$_p1" "$_p2"
case "$_p1" in "$HOME/.cache/zbuild/test-order/"*) _under=yes ;; *) _under=no ;; esac
assert_eq "[Q5] the cache lives under \$HOME/.cache/zbuild/test-order" "yes" "$_under"
mkdir -p "$T/stage"
( source "$REPO_ROOT/plugins/tool/test/lib/run.sh" 2>/dev/null; _test_own_git "$G" "$T/stage" )
zb_test_order_cache_path_v _p3 "$T/stage"
assert_eq "[Q5] the test stage's copy (made by _test_own_git) shares it too" "$_p1" "$_p3"
for _d in "$T/k/b_c" "$T/k/b/c" "$T/k/b c"; do mkdir -p "$_d" && git -C "$_d" init -q; done
zb_test_order_cache_path_v _p4 "$T/k/b_c"; zb_test_order_cache_path_v _p5 "$T/k/b/c"; zb_test_order_cache_path_v _p6 "$T/k/b c"
assert_eq "[Q5] different repositories never share a key" "3" "$(printf '%s\n' "$_p4" "$_p5" "$_p6" | sort -u | grep -c .)"
mkdir -p "$T/nogit"; _p5="x"; zb_test_order_cache_path_v _p5 "$T/nogit"
assert_eq "[Q5] a tree with no git has no cache (a test-stage copy without git would make a new one every run)" "" "$_p5"

# ── Q7 ───────────────────────────────────────────────────────────────────────
printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/z-test.sh"
printf '7\ttests/unit/z-test.sh\n5\ttests/unit/old-test.sh\n1\ttests/unit/x-test.sh\n' > "$R/tests/test-durations.tsv"
: > "$T/q7.log"; _note "$T/q7.log" 9 "$R/tests/unit/y-test.sh"; _note "$T/q7.log" 4 "$R/tests/unit/x-test.sh"
_note "$T/q7.log" 5 "$R/tests/unit/gone-test.sh"; _note "$T/q7.log" 3 "$R/scripts/lib/helpers.sh"
_note "$T/q7.log" 2 "$T/elsewhere-test.sh"
rm -f "$RC"
zb_test_order_merge "$T/q7.log" "$RC" "$R"
"${_clean_env[@]}" bash "$R/scripts/lib/test-durations.sh" --from-cache 2> "$T/q7.err"; _frc=$?
assert_eq "[Q7] --from-cache reads the default cache and succeeds" "0" "$_frc"
assert_eq "[Q7] the seed: the cache's times over the seed's, this tree's test files only, whole seconds, longest first" \
    "$(printf '9\ttests/unit/y-test.sh\n7\ttests/unit/z-test.sh\n4\ttests/unit/x-test.sh')" "$(cat "$R/tests/test-durations.tsv" 2>/dev/null)"
bash "$REPO_ROOT/scripts/lib/lint-test-durations.sh" "$R" > "$T/q7.lint" 2>&1; _lrc=$?
assert_eq "[Q7] the lint passes on the seed --from-cache writes" "0" "$_lrc"
cp "$R/tests/test-durations.tsv" "$T/q7-seed-before"; mv "$RC" "$T/q7-cache-away"
"${_clean_env[@]}" bash "$R/scripts/lib/test-durations.sh" --from-cache 2> "$T/q7b.err"; _frc=$?
assert_eq "[Q7] with no cache it fails" "1" "$_frc"
assert_contains "[Q7] saying so" "$(cat "$T/q7b.err")" "no order cache"
assert_eq "[Q7] and leaves the seed as it was" "$(cat "$T/q7-seed-before")" "$(cat "$R/tests/test-durations.tsv")"
: > "$T/q7c.log"; _note "$T/q7c.log" 2 "$T/elsewhere-test.sh"
zb_test_order_merge "$T/q7c.log" "$RC" "$R"
"${_clean_env[@]}" bash "$R/scripts/lib/test-durations.sh" --from-cache 2> "$T/q7c.err"; _frc=$?
assert_eq "[Q7] with none of this tree's files in the cache it fails" "1" "$_frc"
assert_contains "[Q7] saying so" "$(cat "$T/q7c.err")" "holds no test file of this repository"
assert_eq "[Q7] and leaves the seed as it was" "$(cat "$T/q7-seed-before")" "$(cat "$R/tests/test-durations.tsv")"
rm -f "$RC" "$R/tests/unit/z-test.sh"; git -C "$R" checkout -q -- . 2>/dev/null; git -C "$R" clean -qfd tests 2>/dev/null

# ── Q8 ───────────────────────────────────────────────────────────────────────
# _job <name> — one job's block of the workflow.
_job() { awk -v j="  $1:" '$0 == j { on = 1; print; next } on && /^  [a-z][a-z0-9-]*:$/ { exit } on' "$REPO_ROOT/.github/workflows/test.yml"; }
for _j in unit integration e2e-mocked; do
    _b="$(_job "$_j")"
    assert_contains "[Q8] $_j restores its newest order cache" "$_b" 'restore-keys: test-order-${{ runner.os }}-${{ github.job }}-'
    assert_contains "[Q8] $_j saves a new one" "$_b" 'key: test-order-${{ runner.os }}-${{ github.job }}-${{ github.run_id }}-${{ github.run_attempt }}'
    _w=no; grep -q 'actions: write' <<< "$_b" && _w=yes
    assert_eq "[Q8] $_j, which runs the change's code, may not write Actions" "no" "$_w"
    _cdir=""; zb_test_order_cache_path_v _cdir "$R"; _cdir="~${_cdir%/*}"; _cdir="${_cdir/#"~$HOME"/\~}"
    _restore="$(awk '/name: Restore the test order cache/ { on = 1 } on && /^      - / && !/Restore the test order cache/ { exit } on' <<< "$_b")"
    _save="$(awk '/name: Save the test order cache/ { on = 1 } on && /^      - / && !/Save the test order cache/ { exit } on' <<< "$_b")"
    assert_contains "[Q8] $_j restores the folder the harness writes" "$_restore" "path: $_cdir"
    assert_contains "[Q8] $_j saves the folder the harness writes" "$_save" "path: $_cdir"
    assert_contains "[Q8] $_j saves even when a test failed" "$_save" "if: always()"
done
_top="$(awk '/^jobs:/ { exit } { print }' "$REPO_ROOT/.github/workflows/test.yml")"
_w=no; grep -q 'actions: write' <<< "$_top" && _w=yes
assert_eq "[Q8] no workflow-wide permission hands every job Actions write" "no" "$_w"
assert_contains "[Q8] the workflow holds every job to read, whatever the repository's default" "$_top" $'permissions:\n  contents: read'

_b="$(_job prune-test-order-cache)"
assert_contains "[Q8] a separate job prunes" "$_b" "bash scripts/lib/test-order-cache-prune.sh"
assert_contains "[Q8] it may delete caches" "$_b" "actions: write"
assert_contains "[Q8] it runs the default branch's code, not the change's" "$_b" 'ref: ${{ github.event.repository.default_branch }}'
_tests=no; grep -qE 'run-tests\.sh|npm (run )?test' <<< "$_b" && _tests=yes
assert_eq "[Q8] it runs no tests" "no" "$_tests"
assert_contains "[Q8] it runs even when a test job failed" "$_b" "if: always()"
assert_contains "[Q8] it is bounded: a stalled GitHub call cannot hold the run for hours" "$_b" "timeout-minutes: 5"
assert_contains "[Q8] the ref reaches it through the environment" "$_b" 'PRUNE_REF: ${{ github.ref }}'
assert_contains "[Q8] …and is never written into the script" "$_b" 'bash scripts/lib/test-order-cache-prune.sh "$PRUNE_REF"'
# The key CI writes, for Q9 and Q10: the workflow's own template, filled in.
_tpl="$(grep -m1 -E '^ +key: test-order-' <<< "$(_job unit)")"; _tpl="${_tpl#*key: }"
_key() {   # <os> <job> <run_id> <attempt>
    local k="$_tpl"
    k="${k//'${{ runner.os }}'/$1}"; k="${k//'${{ github.job }}'/$2}"
    k="${k//'${{ github.run_id }}'/$3}"; k="${k//'${{ github.run_attempt }}'/$4}"
    printf '%s' "$k"
}

# ── Q9 ───────────────────────────────────────────────────────────────────────
# The JSON shape `gh cache list --json id,key,ref,createdAt` gives; ids do not
# follow dates.
_e() { printf '{"id":%s,"key":"%s","ref":"%s","createdAt":"%s"}' "$1" "$2" "$3" "$4"; }   # <id> <key> <ref> <date>
_PR=refs/pull/5/merge
_list="[$(_e 31 "$(_key Linux unit 100 1)" $_PR 2026-12-01T12:00:00Z),
$(_e 12 "$(_key Linux unit 101 1)" $_PR 2026-12-01T11:00:00Z),
$(_e 40 "$(_key Linux unit 99 2)" $_PR 2026-12-01T10:00:00Z),
$(_e 14 "$(_key Linux integration 100 1)" $_PR 2026-12-01T09:00:00Z),
$(_e 15 "$(_key macOS unit 100 1)" $_PR 2026-12-01T09:30:00Z),
$(_e 16 "$(_key Linux unit 90 1)" refs/heads/main 2026-11-30T09:00:00Z),
$(_e 17 other-cache-1 $_PR 2026-11-30T08:00:00Z)]"
_ids="$(zb_test_order_prune_ids "refs/pull/5/merge" <<< "$_list" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "[Q9] each OS-and-job keeps its newest by date; the older are named; other refs and caches are not" "12 40" "$_ids"

# ── Q10 ──────────────────────────────────────────────────────────────────────
_GHLOG="$T/gh.log"; _GH_LIST="$_list"   # a name the prune does not declare local
_zto_gh() {   # the fake at the prune's gh wrapper (config/test-fake-wrappers.txt)
    printf '%s\n' "$*" >> "$_GHLOG"
    case "$1 $2" in
        "cache list") [[ -n "${_FAIL_LIST:-}" ]] && { echo "HTTP 403" >&2; return 1; }; printf '%s' "$_GH_LIST" ;;
        "cache delete") [[ "$3" == "${_FAIL_DELETE:-}" ]] && { echo "HTTP 403" >&2; return 1; }; return 0 ;;
    esac
}
: > "$_GHLOG"; _o="$(zb_test_order_prune "refs/pull/5/merge" 2>&1)"; _rc=$?
assert_eq "[Q10] the prune succeeds" "0" "$_rc"
assert_eq "[Q10] it deletes exactly what Q9 names" "cache delete 12|cache delete 40" \
    "$(grep '^cache delete' "$_GHLOG" | tr '\n' '|' | sed 's/|$//')"
: > "$_GHLOG"; _o="$(_FAIL_LIST=1 zb_test_order_prune "refs/pull/5/merge" 2>&1)"; _rc=$?
assert_eq "[Q10] a token that may not list is not a failed job" "0" "$_rc"
assert_contains "[Q10] it is a warning on the run" "$_o" "::warning::test-order-cache-prune: could not list"
assert_contains "[Q10] with GitHub's own reason" "$_o" "HTTP 403"
: > "$_GHLOG"; _o="$(_FAIL_DELETE=40 zb_test_order_prune "refs/pull/5/merge" 2>&1)"; _rc=$?
assert_eq "[Q10] a token that may not delete is not a failed job" "0" "$_rc"
assert_contains "[Q10] it is a warning naming the cache" "$_o" "::warning::test-order-cache-prune: could not delete cache 40"
assert_contains "[Q10] with GitHub's own reason" "$_o" "HTTP 403"

# The script CI runs: it loads the library (already loaded, so the fake above
# stays) and prunes the ref it is given.
: > "$_GHLOG"
_o="$( source "$REPO_ROOT/scripts/lib/test-order-cache-prune.sh" refs/pull/7/merge 2>&1 )"; _rc=$?
assert_eq "[Q10] the prune script CI runs succeeds" "0" "$_rc"
assert_contains "[Q10] …and lists the ref it is given" "$(cat "$_GHLOG")" "--ref refs/pull/7/merge"

# ── Q11 ──────────────────────────────────────────────────────────────────────
_comma=""
for _l in de_DE.UTF-8 de_DE.utf8 fr_FR.UTF-8 fr_FR.utf8; do
    [[ "$(LC_ALL="$_l" locale -k decimal_point 2>/dev/null)" == *','* ]] && { _comma="$_l"; break; }
done
if [[ -n "$_comma" ]]; then
    : > "$T/q11.log"; _note "$T/q11.log" 2 "$FAKE/unit/a-test.sh"
    zb_test_order_merge "$T/q11.log" "$T/q11.tsv" "$REPO_ROOT"
    _run LC_ALL="$_comma" ZBUILD_TEST_ORDER_CACHE="$T/q11.tsv" ZBUILD_TEST_DURATIONS_FILE="$T/seed.tsv"
    assert_eq "[Q11] in $_comma, b (30s, seed) still starts before a (2.xxx s, cache)" "c b a" "$(_order)"
fi

# ── Q12 ──────────────────────────────────────────────────────────────────────
: > "$T/q12.log"; _note "$T/q12.log" 3 "$R/tests/unit/x-test.sh"
mkdir -p "$T/ro"; chmod 555 "$T/ro"
if [[ "$(id -u)" != 0 ]]; then
    zb_test_order_merge "$T/q12.log" "$T/ro/sub/c.tsv" "$R" 2> "$T/q12.err"; _mrc=$?
    assert_eq "[Q12] a cache folder that cannot be made fails the merge" "1" "$_mrc"
    assert_contains "[Q12] saying so" "$(cat "$T/q12.err")" "test-order-cache: could not"
    mkdir -p "$T/ro2"; chmod 555 "$T/ro2"
    zb_test_order_merge "$T/q12.log" "$T/ro2/c.tsv" "$R" 2> "$T/q12b.err"; _mrc=$?
    assert_eq "[Q12] a cache it cannot write fails the merge" "1" "$_mrc"
    assert_contains "[Q12] saying so" "$(cat "$T/q12b.err")" "test-order-cache: could not"
    assert_eq "[Q12] no temporary file is left" "" "$(find "$T/ro2" -name '*.tmp' 2>/dev/null)"
    chmod 755 "$T/ro" "$T/ro2"
fi
_long="$T/$(printf 'd%.0s' $(seq 1 120))/$(printf 'e%.0s' $(seq 1 120))"
mkdir -p "$_long" && git -C "$_long" init -q; _pl=""; zb_test_order_cache_path_v _pl "$_long"
_base="${_pl##*/}"; _readable="${_base%-*}"
assert_eq "[Q12] the readable part of the name is at most 80 characters" "yes" "$( (( ${#_readable} <= 80 )) && echo yes || echo "no (${#_readable})")"
assert_eq "[Q12] a very long repository path gets a cache file name a file system takes" "yes" \
    "$( (( ${#_base} + 5 <= 255 )) && echo yes || echo "no (${#_base})")"
: > "$T/q12c.log"; _note "$T/q12c.log" 2 "$_long/tests/unit/z-test.sh"
zb_test_order_merge "$T/q12c.log" "$_pl" "$_long" 2> "$T/q12c.err"; _mrc=$?
assert_eq "[Q12] and the merge writes it" "0" "$_mrc"

# ── Q13 ──────────────────────────────────────────────────────────────────────
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${ZBUILD_TEST_ORDER_CACHE:-unset}" > "%s"\n' "$T/q13.seen" > "$R/tests/unit/env-test.sh"
rm -f "$RC"
_rrun
assert_eq "[Q13] a test file the runner runs sees the order cache off" "off" "$(cat "$T/q13.seen" 2>/dev/null)"
assert_eq "[Q13] while the run itself still writes its own cache" "yes" "$([[ -s "$RC" ]] && echo yes || echo no)"
assert_eq "[Q14] the default cache is under \$HOME" "yes" "$([[ -s "$RC" && "$RC" == "$HOME/.cache/zbuild/test-order/"* ]] && echo yes || echo no)"
assert_eq "[Q14] nothing lands in XDG_CACHE_HOME" "" "$(find "$XDG_CACHE_HOME" -type f 2>/dev/null)"
mv "$R/tests/unit/env-test.sh" "$T/env-test-away"

# ── Q14 ──────────────────────────────────────────────────────────────────────
# Times no run of these files could measure, so a merge would show.
: > "$T/q14c.log"; _note "$T/q14c.log" 77 "$R/tests/unit/x-test.sh"; _note "$T/q14c.log" 77 "$R/tests/unit/y-test.sh"
zb_test_order_merge "$T/q14c.log" "$RC" "$R"
cp "$RC" "$T/q14-before.tsv"
"${_clean_env[@]}" "${_rown[@]}" ZBUILD_TEST_PARALLEL_JOBS=1 bash "$R/scripts/run-tests.sh" --tier unit --coverage-trace "$T/q14.trace" > "$T/q14cov.out" 2>&1
assert_contains "[Q14] the coverage run ran its tests" "$(cat "$T/q14cov.out")" "unit: 2/2 passed"
assert_eq "[Q14] a coverage run merges nothing" "$(cat "$T/q14-before.tsv")" "$(cat "$RC")"
if [[ "$(id -u)" != 0 ]]; then
    chmod 555 "${RC%/*}"
    _rrun; _rrc=$?
    chmod 755 "${RC%/*}"
    assert_eq "[Q14] a run whose cache cannot be written still passes" "0" "$_rrc"
    assert_contains "[Q14] saying so" "$(cat "$T/rerr")" "test-order-cache: could not"
fi
mkdir -p "$T/nobin"
# shellcheck disable=SC2123  # an empty PATH on purpose: no program can start
( PATH="$T/nobin"; zb_test_order_note "$T/q14np.log" "$(_ago 1)" "$R/tests/unit/x-test.sh" )
assert_eq "[Q14] the per-file note starts no process: it works with no program on PATH" "1" "$(grep -c '^file [0-9]' "$T/q14np.log" 2>/dev/null || true)"

# HOME unset (env -i, a service account): the run goes on with no cache.
env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" PATH="$PATH" TMPDIR="$T" bash "$R/scripts/run-tests.sh" --tier unit > "$T/q14h.out" 2> "$T/q14h.err"; _hrc=$?
assert_eq "[Q14] with HOME unset the run still passes" "0" "$_hrc"
assert_contains "[Q14] …and runs its tests" "$(cat "$T/q14h.out")" "unit: 2/2 passed"
env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" PATH="$PATH" TMPDIR="$T" bash "$R/scripts/lib/test-durations.sh" --from-cache 2> "$T/q14h2.err"; _hrc=$?
assert_eq "[Q14] with HOME unset --from-cache fails" "1" "$_hrc"
assert_contains "[Q14] …saying there is no cache" "$(cat "$T/q14h2.err")" "no order cache"

print_test_results
