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
# D2  [change] a test file with no line passes, silently: it starts first, and
#              the order cache learns its time (#2684); every line for a
#              deleted file is named, not just the first, with the fix
# D3  [change] a line for a deleted file fails, saying it no longer exists
# D4  [guard]  a line for anything the suite does not run fails, each named: a
#              helper, a test file one folder below a tier, a folder that is
#              not a tier, legacy-DoNotUse/ (review on #2684: with a missing
#              line now passing, this is where discovery is tested)
# D5  [change] a line for a file that exists but is not a test the suite runs
#              fails, named
# D6  [change] a line that is not `<seconds>TAB<path>` fails as such, named by
#              its number; a path listed twice fails, named
# D7  [change] no durations file fails, with the rebuild command
# D8  [change] a folder the lint cannot read fails the lint, saying so
# D9  [change] every printed line starts with the lint's name and holds no
#              control character, a line with a CR or ESC too; an unlisted file
#              whose name holds one passes
# D10 [change] npm run lint and the CI lint job run it
# D11 [change] the fix writes the seed from this machine's order cache
#              (--from-cache, #2684), or from a full run that starts a new,
#              empty timing log of its own (mktemp): the log is only appended
#              to, so an old run's deleted file would come back (#2674)
# D12 [change] a line for a tier file named just `-test.sh` passes: the suite
#              runs it (review on #2674)
# D13 [change] the files are found as the suite finds them, on disk: lines for
#              an ignored test file and one inside a nested git repository
#              under plugins/ pass (review on #2674)
# D14 [change] `new` in place of the seconds fails as malformed: a missing
#              line now means the same (#2684)
# D15 [change] the fix comes first, so a reader that keeps only the first
#              lines still sees it (review on #2674)
# D16 [change] a CRLF line fails as not <seconds>TAB<path>; a find that fails
#              shows its own message on its own line; a root that does not
#              exist fails, saying so (review on #2674)
# D17 [change] test-durations.sh refuses a timing log that holds no test file
#              of this tree (empty, missing, or another checkout's) and leaves
#              the file as it was (review on #2674)
# D18 [change] seconds have at most 8 digits: the runner sorts a file with no
#              time at 999999999, and a bigger number would start
#              ahead of it (review on #2674)
# D16 also: a root that is a file fails, saying it is not a folder
# D19 [change] a durations file it cannot read fails with its own message
#              (review on #2674)
# D20 [change] a last line with no final newline fails: the runner does not
#              read it (review on #2674)
# D8 also: with nothing found before an unreadable folder, the lint still says
#              so, with find's exit code, every line prefixed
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
# files, and its durations file made as a real rebuild makes it: the runner
# (scripts/run-tests.sh, each tier) writes the timing log, and the writer
# (test-durations.sh, copied in so it writes under this tree) makes the file
# from it. Built once, then copied (the file's paths are relative).
_repo() {
    local tpl="$TEST_TEMP_DIR/_tpl" f t log="$TEST_TEMP_DIR/_tpl.timing.log"
    if [[ ! -d "$tpl" ]]; then
        mkdir -p "$tpl/scripts/lib" || return 1
        tpl="$(cd "$tpl" && pwd)"   # the runner logs normalized paths; TEST_TEMP_DIR may hold `//`
        cp "$REPO_ROOT/scripts/lib/test-durations.sh" "$tpl/scripts/lib/"
        for f in "${FILES[@]}"; do _touch "$tpl/$f"; chmod +x "$tpl/$f"; done
        : > "$log"
        for t in unit integration e2e golden; do
            env -u ZBUILD_TEST_PARALLEL_JOBS -u ZBUILD_SERIAL_TESTS -u ZBUILD_TEST_DURATIONS_FILE \
                ZBUILD_TESTS_DIR="$tpl/tests" ZBUILD_PLUGINS_DIR="$tpl/plugins" ZBUILD_TEST_TIMING_FILE="$log" \
                bash "$REPO_ROOT/scripts/run-tests.sh" --tier "$t" > /dev/null 2>&1
        done
        bash "$tpl/scripts/lib/test-durations.sh" "$log" "$tpl/$TSV"
    fi
    R="$TEST_TEMP_DIR/$1"
    cp -R "$tpl" "$R"
}
_lint() { out="$(bash "$LINT" "$R" 2>&1)"; rc=$?; }

# ── D1 ───────────────────────────────────────────────────────────────────────
_repo d1; _lint
assert_eq "[D1] the file a real rebuild makes (the runner's log, then the writer) passes" "0" "$rc"
assert_eq "[D1] a clean pass prints nothing" "" "$out"
assert_eq "[D1] the writer listed every test file" "${#FILES[@]}" "$(grep -c . "$R/$TSV")"

# ── D2 / D3 ──────────────────────────────────────────────────────────────────
_repo d2a; _touch "$R/tests/unit/new1-test.sh"; _touch "$R/plugins/tool/y/tests/new2-test.sh"; _lint
assert_eq "[D2] test files with no line pass: they start first, and the order cache learns them (#2684)" "0" "$rc"
assert_eq "[D2] silently" "" "$out"
_repo d2
mv "$R/tests/e2e/c-test.sh" "$TEST_TEMP_DIR/d2-gone-c"; mv "$R/tests/golden/d-test.sh" "$TEST_TEMP_DIR/d2-gone-d"
_lint
assert_eq "[D2] lines for deleted files fail" "1" "$rc"
assert_contains "[D3] the first line for a deleted file is named" "$out" "lists tests/e2e/c-test.sh, which no longer exists"
assert_contains "[D2] every one is named, not only the first" "$out" "lists tests/golden/d-test.sh, which no longer exists"
assert_contains "[D2] the failure names the fix" "$out" "bash scripts/lib/test-durations.sh"

# ── D4 ───────────────────────────────────────────────────────────────────────
_repo d4
for _f in tests/lib/helper.sh tests/unit/fixtures/h-test.sh tests/other/i-test.sh legacy-DoNotUse/tests/unit/j-test.sh; do
    _touch "$R/$_f"; printf '2\t%s\n' "$_f" >> "$R/$TSV"
done
_lint
assert_eq "[D4] lines for files the suite does not run fail" "1" "$rc"
for _f in tests/lib/helper.sh tests/unit/fixtures/h-test.sh tests/other/i-test.sh legacy-DoNotUse/tests/unit/j-test.sh; do
    assert_contains "[D4] $_f is named as not run" "$out" "lists $_f, which is not a test file the suite runs"
done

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
    assert_contains "[D8] it gives find's exit code" "$out" "failed (rc=1)"
    # Nothing found before the unreadable folder: the lint still says so.
    _repo d8b; mkdir -p "$TEST_TEMP_DIR/d8b-away"
    mv "$R/tests/integration" "$R/tests/e2e" "$R/tests/golden" "$R/plugins" "$TEST_TEMP_DIR/d8b-away/"
    chmod 000 "$R/tests/unit"; _lint; chmod 755 "$R/tests/unit"
    assert_eq "[D8] an unreadable first tier with nothing found fails the lint" "1" "$rc"
    assert_contains "[D8] it says finding the test files failed, with find's exit code" "$out" "finding the test files failed (rc=1)"
    assert_eq "[D8] every printed line starts with the lint's name" "0" "$(grep -vc '^lint-test-durations: ' <<< "$out")"
fi

# ── D9 ───────────────────────────────────────────────────────────────────────
_repo d9
for _n in $'evil\r::error::x' $'evil\n::error::y' $'e\e[31mz'; do _touch "$R/tests/unit/$_n-test.sh"; done
_lint
assert_eq "[D9] test files with control characters in their names, unlisted, pass" "0" "$rc"
_repo d9b; printf '1\ttests/unit/evil\r::error::x-test.sh\n1\ttests/unit/e\e[31mz-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D9] lines with control characters fail" "1" "$rc"
assert_eq "[D9] every printed line starts with the lint's name" "0" "$(grep -vc '^lint-test-durations: ' <<< "$out")"
_has_cc=no; [[ "$out" == *[$'\r\e']* ]] && _has_cc=yes
assert_eq "[D9] no CR or ESC reaches the output" "no" "$_has_cc"

# ── D10 ──────────────────────────────────────────────────────────────────────
assert_contains "[D10] npm run lint runs it" "$(cat "$REPO_ROOT/package.json")" "bash scripts/lib/lint-test-durations.sh"
assert_contains "[D10] the CI lint job runs it" "$(cat "$REPO_ROOT/.github/workflows/test.yml")" "run: bash scripts/lib/lint-test-durations.sh"

# ── D11 ──────────────────────────────────────────────────────────────────────
_repo d11; printf '3\ttests/unit/gone-test.sh\n' >> "$R/$TSV"; _lint
assert_contains "[D11] the fix writes the seed from this machine's order cache" "$out" \
    "bash scripts/lib/test-durations.sh --from-cache"
# shellcheck disable=SC2016  # the command is printed, not run
assert_contains "[D11] …or from a full run that starts a new, empty log of its own" "$out" \
    'L="$(mktemp)"; ZBUILD_TEST_TIMING_FILE="$L" npm test; bash scripts/lib/test-durations.sh "$L"'

# ── D12 ──────────────────────────────────────────────────────────────────────
_repo d12; _touch "$R/tests/unit/-test.sh"; printf '2\ttests/unit/-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D12] a line for a tier file named just -test.sh passes: the suite runs it" "0" "$rc"

# ── D13 ──────────────────────────────────────────────────────────────────────
_repo d13
printf 'tests/unit/scratch-*\n' > "$R/.gitignore"; _touch "$R/tests/unit/scratch-x-test.sh"
_touch "$R/plugins/agent/v/tests/v-test.sh"
git -C "$R" init -q . && git -C "$R/plugins/agent/v" init -q .
printf '2\ttests/unit/scratch-x-test.sh\n2\tplugins/agent/v/tests/v-test.sh\n' >> "$R/$TSV"
_lint
assert_eq "[D13] lines for an ignored test file and one in a nested repository pass: the suite runs them" "0" "$rc"

# ── D14 ──────────────────────────────────────────────────────────────────────
_repo d14; _touch "$R/tests/unit/added-test.sh"; printf 'new\ttests/unit/added-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D14] new in place of the seconds fails: a missing line means the same (#2684)" "1" "$rc"
assert_contains "[D14] as not <seconds>TAB<path>" "$out" "line 7 is not <seconds>TAB<path>"

# ── D15 ──────────────────────────────────────────────────────────────────────
_repo d15; printf '1\ttests/unit/z1-test.sh\n1\ttests/unit/z2-test.sh\n' >> "$R/$TSV"; _lint
assert_contains "[D15] the first line printed is the fix" "$(head -n 1 <<< "$out")" "bash scripts/lib/test-durations.sh"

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
R="$TEST_TEMP_DIR/a-file-root"; printf 'x\n' > "$R"; _lint
assert_eq "[D16] a root that is a file fails" "1" "$rc"
assert_contains "[D16] it says the root is not a folder" "$out" "a-file-root is not a folder"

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
# The template's own timing log, written by the runner, names another tree.
bash "$R/scripts/lib/test-durations.sh" "$TEST_TEMP_DIR/_tpl.timing.log" "$R/$TSV" 2>/dev/null; _wrc=$?
assert_eq "[D17] a log holding only another checkout's files is refused" "1" "$_wrc"
assert_eq "[D17] the file is left as it was then too" "$(cat "$TEST_TEMP_DIR/d17-before")" "$(cat "$R/$TSV")"

# ── D18 ──────────────────────────────────────────────────────────────────────
_repo d18; _touch "$R/tests/unit/big-test.sh"; printf '999999999\ttests/unit/big-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D18] a 9-digit time fails" "1" "$rc"
assert_contains "[D18] it is named as not <seconds>TAB<path>" "$out" "line 7 is not <seconds>TAB<path>"
_repo d18b; _touch "$R/tests/unit/big-test.sh"; printf '99999999\ttests/unit/big-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D18] an 8-digit time passes" "0" "$rc"

# ── D19 ──────────────────────────────────────────────────────────────────────
if [[ "$(id -u)" != 0 ]]; then
    _repo d19b; chmod 000 "$R/$TSV"; _lint; chmod 644 "$R/$TSV"
    assert_eq "[D19] a durations file that cannot be read fails" "1" "$rc"
    assert_contains "[D19] it says so" "$out" "cannot read tests/test-durations.tsv"
    assert_eq "[D19] every printed line starts with the lint's name" "0" "$(grep -vc '^lint-test-durations: ' <<< "$out")"
fi

# ── D20 ──────────────────────────────────────────────────────────────────────
_repo d20; _touch "$R/tests/unit/tail-test.sh"; printf '4\ttests/unit/tail-test.sh' >> "$R/$TSV"; _lint
assert_eq "[D20] a last line with no final newline fails" "1" "$rc"
assert_contains "[D20] it says the file must end with a newline" "$out" "does not end with a newline"

print_test_results
