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
# D1 [change] every test file the suite runs listed, and nothing else → pass:
#             tests/{unit,integration,e2e,golden}/*-test.sh and any *-test.sh
#             under a plugin's tests/ folder
# D2 [change] a test file missing from the file → fail, named, with the command
#             that rebuilds it; a new file not yet committed too
# D3 [change] an entry for a file that does not exist → fail, named
# D4 [guard]  what the suite does not run is not asked for: a helper, a test
#             file one folder below a tier, a folder that is not a tier, an
#             ignored file, legacy-DoNotUse/
# D5 [change] an entry for a file that exists but is not a test the suite runs
#             → fail, named
# D6 [change] a line that is not `<seconds>TAB<path>`, and a path listed twice,
#             → fail, named with the line's number
# D7 [change] no durations file → fail, with the rebuild command
# D8 [change] a git that fails fails the lint, saying so
# D9 [change] every printed line starts with the lint's name and holds no
#             control character
# D10 [change] npm run lint and the CI lint job run it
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

_touch() { mkdir -p "$(dirname "$1")" && printf '#!/usr/bin/env bash\n' > "$1"; }

# _repo <name> — a repository with one test file in each tier, two plugin test
# files and a durations file listing exactly those.
_repo() {
    local tpl="$TEST_TEMP_DIR/_tpl" f
    if [[ ! -d "$tpl" ]]; then
        mkdir -p "$tpl" && cd "$tpl" || return 1
        git init -q -b main . && git config user.email t@t && git config user.name t
        for f in tests/unit/a-test.sh tests/integration/b-test.sh tests/e2e/c-test.sh \
                 tests/golden/d-test.sh plugins/agent/x/tests/e-unit-test.sh \
                 plugins/agent/x/tests/deep/f-test.sh; do
            _touch "$f"
        done
        printf '%s\n' $'9\ttests/integration/b-test.sh' $'5\tplugins/agent/x/tests/deep/f-test.sh' \
            $'3\ttests/unit/a-test.sh' $'2\ttests/e2e/c-test.sh' $'1\ttests/golden/d-test.sh' \
            $'0\tplugins/agent/x/tests/e-unit-test.sh' > "$TSV"
        git add -A && git commit -qm base
        cd - >/dev/null || return 1
    fi
    R="$TEST_TEMP_DIR/$1"
    cp -R "$tpl" "$R"
}
_lint() { out="$(bash "$LINT" "$R" 2>&1)"; rc=$?; }

# ── D1 ───────────────────────────────────────────────────────────────────────
_repo d1; _lint
assert_eq "[D1] every test file listed, nothing else: passes" "0" "$rc"
assert_eq "[D1] a clean pass prints nothing" "" "$out"

# ── D2 ───────────────────────────────────────────────────────────────────────
_repo d2; _touch "$R/tests/unit/new-test.sh"; git -C "$R" add -A; git -C "$R" commit -qm new; _lint
assert_eq "[D2] a committed test file missing from the file fails" "1" "$rc"
assert_contains "[D2] the missing file is named" "$out" "tests/unit/new-test.sh"
assert_contains "[D2] the failure names the rebuild command" "$out" "bash scripts/lib/test-durations.sh"
assert_contains "[D2] the rebuild command runs the full suite with a timing log" "$out" "ZBUILD_TEST_TIMING_FILE="
_repo d2b; _touch "$R/plugins/tool/y/tests/g-test.sh"; _lint
assert_eq "[D2] an uncommitted plugin test file missing from the file fails" "1" "$rc"
assert_contains "[D2] the uncommitted file is named" "$out" "plugins/tool/y/tests/g-test.sh"

# ── D3 ───────────────────────────────────────────────────────────────────────
_repo d3; git -C "$R" rm -q tests/e2e/c-test.sh; _lint
assert_eq "[D3] an entry for a deleted test file fails" "1" "$rc"
assert_contains "[D3] the stale entry is named" "$out" "tests/e2e/c-test.sh"
_repo d3b; mv "$R/tests/golden/d-test.sh" "$TEST_TEMP_DIR/d3b-gone"; _lint
assert_eq "[D3] an entry for a file deleted but not yet committed fails" "1" "$rc"

# ── D4 ───────────────────────────────────────────────────────────────────────
_repo d4
_touch "$R/tests/lib/helper.sh"
_touch "$R/tests/unit/fixtures/h-test.sh"
_touch "$R/tests/other/i-test.sh"
_touch "$R/legacy-DoNotUse/tests/unit/j-test.sh"
printf 'tests/unit/ignored-test.sh\n' > "$R/.gitignore"; _touch "$R/tests/unit/ignored-test.sh"
_lint
assert_eq "[D4] files the suite does not run are not asked for" "0" "$rc"

# ── D5 ───────────────────────────────────────────────────────────────────────
_repo d5; _touch "$R/tests/unit/fixtures/h-test.sh"
printf '4\ttests/unit/fixtures/h-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D5] an entry for a file the suite does not run fails" "1" "$rc"
assert_contains "[D5] that entry is named" "$out" "tests/unit/fixtures/h-test.sh"

# ── D6 ───────────────────────────────────────────────────────────────────────
_repo d6; printf 'x\ttests/unit/a-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D6] a line whose seconds are not a number fails" "1" "$rc"
assert_contains "[D6] it is named by its line number" "$out" "line 7"
_repo d6b; printf '3 tests/unit/a-test.sh\n' > "$R/$TSV.new"; cat "$R/$TSV" >> "$R/$TSV.new"; mv "$R/$TSV.new" "$R/$TSV"; _lint
assert_eq "[D6] a line with no tab fails" "1" "$rc"
assert_contains "[D6] it is named by its line number" "$out" "line 1"
_repo d6c; printf '7\ttests/unit/a-test.sh\n' >> "$R/$TSV"; _lint
assert_eq "[D6] a path listed twice fails" "1" "$rc"
assert_contains "[D6] the repeat is named" "$out" "line 7"
assert_contains "[D6] the repeated path is named" "$out" "tests/unit/a-test.sh"

# ── D7 ───────────────────────────────────────────────────────────────────────
_repo d7; mv "$R/$TSV" "$TEST_TEMP_DIR/d7-gone"; _lint
assert_eq "[D7] no durations file fails" "1" "$rc"
assert_contains "[D7] it names the rebuild command" "$out" "bash scripts/lib/test-durations.sh"

# ── D8 ───────────────────────────────────────────────────────────────────────
mkdir -p "$TEST_TEMP_DIR/notrepo/tests/unit"; R="$TEST_TEMP_DIR/notrepo"
_touch "$R/tests/unit/a-test.sh"; printf '1\ttests/unit/a-test.sh\n' > "$R/$TSV"; _lint
assert_eq "[D8] a git that fails fails the lint" "1" "$rc"
assert_contains "[D8] it says git failed" "$out" "git ls-files failed"

# ── D9 ───────────────────────────────────────────────────────────────────────
_repo d9; _touch "$R/tests/unit/"$'evil\r::error::x'"-test.sh"; _lint
assert_eq "[D9] a test file with a control character in its name, unlisted, fails" "1" "$rc"
_bad_lines="$(grep -vc '^lint-test-durations: ' <<< "$out")"
assert_eq "[D9] every printed line starts with the lint's name" "0" "$_bad_lines"
_has_cr=no; [[ "$out" == *$'\r'* ]] && _has_cr=yes
assert_eq "[D9] no control character reaches the output" "no" "$_has_cr"

# ── D10 ──────────────────────────────────────────────────────────────────────
assert_contains "[D10] npm run lint runs it" "$(cat "$REPO_ROOT/package.json")" "bash scripts/lib/lint-test-durations.sh"
assert_contains "[D10] the CI lint job runs it" "$(cat "$REPO_ROOT/.github/workflows/test.yml")" "run: bash scripts/lib/lint-test-durations.sh"

print_test_results
