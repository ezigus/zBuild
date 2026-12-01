#!/usr/bin/env bash
# tests/unit/lint-test-durations-test.sh — the test-durations file lists every
# test file the suite runs, and no other (#2674, ADR-065).
#
# Why: scripts/run-tests.sh starts the longest test files first, by
# tests/test-durations.tsv, and a file with no recorded time starts first. The
# file was rebuilt only by hand: it listed 15 deleted files and missed 242, so
# those all started ahead of the known slow ones and the order mostly did
# nothing. The lint fails a test file missing from it and an entry for a file
# that is not a test file the suite runs, and names the command that rebuilds it.
#
# D1  [change] the file test-durations.sh writes from a full run's timing log
#              passes, silently: tests/{unit,integration,e2e,golden}/*-test.sh
#              and any *-test.sh under a plugin's tests/ folder
# D2  [change] every problem is named, not just the first: two test files with
#              no line and a line for a deleted file, with the rebuild command
# D3  [change] a line for a deleted file fails, saying it no longer exists
# D4  [guard]  what the suite does not run is not asked for: a helper, a test
#              file one folder below a tier, a folder that is not a tier,
#              legacy-DoNotUse/
# D5  [change] a line for a file that exists but is not a test the suite runs
#              fails, named
# D6  [change] a line that is not `<seconds>TAB<path>` fails as such, named by
#              its number; a path listed twice fails, named
# D7  [change] no durations file fails, with the rebuild command
# D8  [change] a folder the lint cannot read fails the lint, saying so
# D9  [change] every printed line starts with the lint's name and holds no
#              control character, a file name with a newline, CR or ESC too
# D10 [change] npm run lint and the CI lint job run it
# D11 [change] the rebuild command starts from an empty timing log: the log is
#              only appended to, so an old run's deleted file would come back
#              (review on #2674)
# D12 [change] a tier file named just `-test.sh` is asked for: the suite runs
#              it (review on #2674)
# D13 [change] the files are found as the suite finds them, on disk: an
#              ignored test file and one inside a nested git repository under
#              plugins/ are asked for (review on #2674)
# D14 [change] a line whose time is `new` (test-author's mark for a test file
#              it added, before the test stage has timed it) passes; a `new`
#              line for a gone file still fails
# D15 [change] the rebuild command comes first, so a reader that keeps only
#              the first lines still sees it (review on #2674)
# D16 [change] a CRLF line fails as not <seconds>TAB<path>; a find that fails
#              shows its own message on its own line; a root that does not
#              exist fails, saying so (review on #2674)
# D17 [change] test-durations.sh refuses an empty or missing timing log and
#              leaves the file as it was (review on #2674)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "the test-durations file lists every test file (#2674, ADR-065)"
setup_test_env "lint-test-durations"

LINT="$REPO_ROOT/scripts/lib/lint-test-durations.sh"
TSV="tests/test-durations.tsv"
FILES=(tests/unit/a-test.sh tests/integration/b-test.sh tests/e2e/c-test.sh tests/golden/d-test.sh
       plugins/agent/x/tests/e-unit-test.sh plugins/agent/x/tests/deep/f-test.sh)

_touch() { mkdir -p "$(dirname "$1")" && printf '#!/usr/bin/env bash\n' > "$1"; }

# _repo <name> — a tree with one test file in each tier and two plugin test
# files, and the durations file its writer (test-durations.sh, copied in so it
# writes under this tree) makes from a full run's timing log.
_repo() {
    local f ms=1000 log
    # The runner logs paths under its normalized root; TEST_TEMP_DIR may hold `//`.
    R="$TEST_TEMP_DIR/$1"; log="$TEST_TEMP_DIR/$1.timing.log"
    mkdir -p "$R/scripts/lib" || return 1
    R="$(cd "$R" && pwd)"
    cp "$REPO_ROOT/scripts/lib/test-durations.sh" "$R/scripts/lib/"
    : > "$log"
    for f in "${FILES[@]}"; do
        _touch "$R/$f"
        printf 'file %d %s\n' "$ms" "$R/$f" >> "$log"
        ms=$((ms + 1000))
    done
    bash "$R/scripts/lib/test-durations.sh" "$log" "$R/$TSV"
}
_lint() { out="$(bash "$LINT" "$R" 2>&1)"; rc=$?; }

# ── D1 ───────────────────────────────────────────────────────────────────────
_repo d1; _lint
assert_eq "[D1] the file its writer makes from a full run passes" "0" "$rc"
assert_eq "[D1] a clean pass prints nothing" "" "$out"
assert_eq "[D1] the writer listed every test file" "${#FILES[@]}" "$(grep -c . "$R/$TSV")"

# ── D2 / D3 ──────────────────────────────────────────────────────────────────
_repo d2
_touch "$R/tests/unit/new1-test.sh"; _touch "$R/plugins/tool/y/tests/new2-test.sh"
mv "$R/tests/e2e/c-test.sh" "$TEST_TEMP_DIR/d2-gone"
_lint
assert_eq "[D2] test files with no line and a line for a deleted file fail" "1" "$rc"
assert_contains "[D2] the first missing file is named" "$out" "tests/unit/new1-test.sh is a test file with no line"
assert_contains "[D2] the second missing file is named" "$out" "plugins/tool/y/tests/new2-test.sh is a test file with no line"
assert_contains "[D3] the line for the deleted file is named" "$out" "lists tests/e2e/c-test.sh, which no longer exists"
assert_contains "[D2] the failure names the rebuild command" "$out" "bash scripts/lib/test-durations.sh"
assert_contains "[D2] the rebuild command runs the full suite with a timing log" "$out" "ZBUILD_TEST_TIMING_FILE="

# ── D4 ───────────────────────────────────────────────────────────────────────
_repo d4
_touch "$R/tests/lib/helper.sh"
_touch "$R/tests/unit/fixtures/h-test.sh"
_touch "$R/tests/other/i-test.sh"
_touch "$R/legacy-DoNotUse/tests/unit/j-test.sh"
_lint
assert_eq "[D4] files the suite does not run are not asked for" "0" "$rc"

# ── D5 ───────────────────────────────────────────────────────────────────────
_repo d5; _touch "$R/tests/unit/fixtures/h-test.sh"
printf '4\ttests/unit/fixtures/h-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D5] a line for a file the suite does not run fails" "1" "$rc"
assert_contains "[D5] that line is named" "$out" "lists tests/unit/fixtures/h-test.sh, which is not a test file the suite runs"

# ── D6 ───────────────────────────────────────────────────────────────────────
# Each malformed line names a path listed nowhere else, so only the format
# check can catch it.
_repo d6; _touch "$R/tests/unit/m1-test.sh"; _touch "$R/tests/unit/m2-test.sh"
printf 'x\ttests/unit/m1-test.sh\n3 tests/unit/m2-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D6] lines that are not <seconds>TAB<path> fail" "1" "$rc"
assert_contains "[D6] a line whose seconds are not a number is named by its number" "$out" "line 7 is not <seconds>TAB<path>"
assert_contains "[D6] a line with no tab is named by its number" "$out" "line 8 is not <seconds>TAB<path>"
_repo d6c; printf '7\ttests/unit/a-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D6] a path listed twice fails" "1" "$rc"
assert_contains "[D6] the repeat is named, with its path" "$out" "line 7 lists tests/unit/a-test.sh again"

# ── D7 ───────────────────────────────────────────────────────────────────────
_repo d7; mv "$R/$TSV" "$TEST_TEMP_DIR/d7-gone"; _lint
assert_eq "[D7] no durations file fails" "1" "$rc"
assert_contains "[D7] it names the rebuild command" "$out" "bash scripts/lib/test-durations.sh"

# ── D8 ───────────────────────────────────────────────────────────────────────
if [[ "$(id -u)" != 0 ]]; then
    _repo d8; chmod 000 "$R/tests/integration"; _lint; chmod 755 "$R/tests/integration"
    assert_eq "[D8] a folder the lint cannot read fails the lint" "1" "$rc"
    assert_contains "[D8] it says finding the test files failed" "$out" "finding the test files failed"
fi

# ── D9 ───────────────────────────────────────────────────────────────────────
_repo d9
for _n in $'evil\r::error::x' $'evil\n::error::y' $'e\e[31mz'; do _touch "$R/tests/unit/$_n-test.sh"; done
_lint
assert_eq "[D9] test files with control characters in their names, unlisted, fail" "1" "$rc"
assert_eq "[D9] every printed line starts with the lint's name" "0" "$(grep -vc '^lint-test-durations: ' <<< "$out")"
_has_cc=no; [[ "$out" == *[$'\r\e']* ]] && _has_cc=yes
assert_eq "[D9] no CR or ESC reaches the output" "no" "$_has_cc"

# ── D10 ──────────────────────────────────────────────────────────────────────
assert_contains "[D10] npm run lint runs it" "$(cat "$REPO_ROOT/package.json")" "bash scripts/lib/lint-test-durations.sh"
assert_contains "[D10] the CI lint job runs it" "$(cat "$REPO_ROOT/.github/workflows/test.yml")" "run: bash scripts/lib/lint-test-durations.sh"

# ── D11 ──────────────────────────────────────────────────────────────────────
_repo d11; _touch "$R/tests/unit/new-test.sh"; _lint
assert_contains "[D11] the rebuild command empties the timing log before the run" "$out" \
    ": > /tmp/zbuild-timing.log; ZBUILD_TEST_TIMING_FILE=/tmp/zbuild-timing.log npm test"

# ── D12 ──────────────────────────────────────────────────────────────────────
_repo d12; _touch "$R/tests/unit/-test.sh"; _lint
assert_eq "[D12] a tier file named just -test.sh is asked for" "1" "$rc"
assert_contains "[D12] it is named" "$out" "tests/unit/-test.sh is a test file with no line"

# ── D13 ──────────────────────────────────────────────────────────────────────
_repo d13
printf 'tests/unit/scratch-*\n' > "$R/.gitignore"; _touch "$R/tests/unit/scratch-x-test.sh"
_touch "$R/plugins/agent/v/tests/v-test.sh"
git -C "$R" init -q . && git -C "$R/plugins/agent/v" init -q .
_lint
assert_eq "[D13] test files git would not list fail when unlisted" "1" "$rc"
assert_contains "[D13] an ignored test file is asked for" "$out" "tests/unit/scratch-x-test.sh is a test file with no line"
assert_contains "[D13] a test file in a nested repository is asked for" "$out" "plugins/agent/v/tests/v-test.sh is a test file with no line"

# ── D14 ──────────────────────────────────────────────────────────────────────
_repo d14; _touch "$R/tests/unit/added-test.sh"; printf 'new\ttests/unit/added-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D14] a new line for a test file passes" "0" "$rc"
_repo d14b; printf 'new\ttests/unit/never-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D14] a new line for a file that does not exist fails" "1" "$rc"
assert_contains "[D14] it is named as gone" "$out" "lists tests/unit/never-test.sh, which no longer exists"

# ── D15 ──────────────────────────────────────────────────────────────────────
_repo d15; _touch "$R/tests/unit/z1-test.sh"; _touch "$R/tests/unit/z2-test.sh"; _lint
assert_contains "[D15] the first line printed is the rebuild command" "$(head -n 1 <<< "$out")" "bash scripts/lib/test-durations.sh"

# ── D16 ──────────────────────────────────────────────────────────────────────
_repo d16; _touch "$R/tests/unit/cr-test.sh"; printf '3\ttests/unit/cr-test.sh\r\n' >> "$R/$TSV"; _lint
assert_contains "[D16] a CRLF line fails as not <seconds>TAB<path>" "$out" "line 7 is not <seconds>TAB<path>"
if [[ "$(id -u)" != 0 ]]; then
    _repo d16b; chmod 000 "$R/tests/integration"; _lint; chmod 755 "$R/tests/integration"
    assert_contains "[D16] find's own message is shown" "$out" "Permission denied"
    _glued=no; [[ "$out" == *'rc=find'* || "$out" == *'?rc='* ]] && _glued=yes
    assert_eq "[D16] find's message is not glued to the exit code" "no" "$_glued"
fi
R="$TEST_TEMP_DIR/no-such-root"; _lint
assert_eq "[D16] a root that does not exist fails" "1" "$rc"
assert_contains "[D16] it says the root does not exist" "$out" "no-such-root is not a folder"

# ── D17 ──────────────────────────────────────────────────────────────────────
_repo d17; cp "$R/$TSV" "$TEST_TEMP_DIR/d17-before"
: > "$TEST_TEMP_DIR/d17-empty.log"
bash "$R/scripts/lib/test-durations.sh" "$TEST_TEMP_DIR/d17-empty.log" "$R/$TSV" 2> "$TEST_TEMP_DIR/d17-err"; _wrc=$?
assert_eq "[D17] an empty timing log is refused" "1" "$_wrc"
assert_contains "[D17] it says the log holds no test file" "$(cat "$TEST_TEMP_DIR/d17-err")" "no test file"
assert_eq "[D17] the file is left as it was" "$(cat "$TEST_TEMP_DIR/d17-before")" "$(cat "$R/$TSV")"
bash "$R/scripts/lib/test-durations.sh" "$TEST_TEMP_DIR/d17-absent.log" "$R/$TSV" 2>/dev/null; _wrc=$?
assert_eq "[D17] a missing timing log is refused" "1" "$_wrc"
assert_eq "[D17] the file is still as it was" "$(cat "$TEST_TEMP_DIR/d17-before")" "$(cat "$R/$TSV")"

print_test_results
