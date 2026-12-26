#!/usr/bin/env bash
# tests/unit/change-secrets-test.sh — the engine's secret scan of a change
# (scripts/lib/change-secrets.sh, ADR-069 §4 §5). One scan, run by each stage
# on the files it may change: the test folders' files, or every other file.
# Whatever a file is (a .env, binary, a name git quotes, not yet committed),
# every file of the change is scanned once, by one of the two.
#
# CS1 [change] the two halves: every secret of the change in exactly one,
#              by whether its file is in the test folders
# CS2 [change] no default branch: the scan starts at the run's start commit
# CS3 [change] the repository's own test folders decide the halves
# CS4 [change] a scan that could not run says so (broken), never clean
# CS5 [change] a file already untracked when the run started is not the change
# CS6 [change] a name git quotes, and an added line that looks like a header
# CS7 [change] the base is where the branch left the trunk (the remote's
#              first), never the trunk's tip
# CS10 [change] a run's own file left in the test folders is scanned after a resume
# CS13 [change] scan code that did not load makes the scan broken, never clean
# CS11 [change] history with two merge-bases is still scanned
# CS12 [change] a file not yet added that cannot be read makes the scan broken
# CS9 [change] a change that edits the list of test folders: each file is in
#              exactly one half, the one whose stage commits it under the list
#              as it stands
# CS8 [change] a byte that is not text, before a secret on its line, hides nothing
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/change-secrets.sh
source "$REPO_ROOT/scripts/lib/change-secrets.sh"
# shellcheck source=../../scripts/lib/run-branch-setup.sh
source "$REPO_ROOT/scripts/lib/run-branch-setup.sh"

print_test_header "the engine's secret scan of a change, in two halves"
setup_test_env "change-secrets"
GIT="$(command -v git)"
# A fake credential, made from pieces so this file holds none.
CRED="api_key = \"aabbcc""ddeeff112233\""

# _halves <repo> → "tests: <loc>,…|code: <loc>,…", each location file:line:rule.
_half() {
    local loc out=""
    ZBUILD_RUN_START_COMMIT="${START:-}" zb_change_secrets "$1" "$2" >/dev/null 2>&1 || true
    for loc in ${_ZB_CHANGE_SECRETS[@]+"${_ZB_CHANGE_SECRETS[@]}"}; do out+="${loc//$'\t'/:},"; done
    printf '%s%s' "$out" "${_ZB_CHANGE_SECRETS_OUTCOME:+[$_ZB_CHANGE_SECRETS_OUTCOME]}"
}
_halves() { printf 'tests: %s|code: %s' "$(_half "$1" tests)" "$(_half "$1" code)"; }

# ── CS1 ──────────────────────────────────────────────────────────────────────
R1="$(setup_git_temp_repo cs1)"
(
    cd "$R1" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p tests/fixtures "tests/my fixtures" src
    printf '%s\n' "$CRED" > tests/a-test.sh
    printf 'MODE=dev\n' > tests/fixtures/.env
    printf 'x\0y\n%s\n' "$CRED" > tests/fixtures/blob.dat
    printf '%s\n' "$CRED" > "tests/my fixtures/conf.sh"
    printf '%s\n' "$CRED" > "tests/caf$(printf '\303\251')-test.sh"
    printf '%s\n' "$CRED" > src/app.sh
    printf 'MODE=dev\n' > src/.env
    printf 'clean=1\n' > src/edit.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: the change"
    # Not yet committed: a new test file, and an edit to a tracked file.
    printf '%s\n' "$CRED" > tests/new-test.sh
    printf 'clean=1\n%s\n' "$CRED" > src/edit.sh
)
_want="tests: tests/a-test.sh:1:credential_assignment,tests/caf$(printf '\303\251')-test.sh:1:credential_assignment,tests/fixtures/.env:0:env_file,tests/fixtures/blob.dat:2:credential_assignment,tests/my fixtures/conf.sh:1:credential_assignment,tests/new-test.sh:1:credential_assignment,"
_want+="|code: src/.env:0:env_file,src/app.sh:1:credential_assignment,src/edit.sh:2:credential_assignment,"
assert_eq "[#2875/CS1] every secret of the change is in one half: the test folders' or the rest" "$_want" "$(_halves "$R1")"

# ── CS2 ──────────────────────────────────────────────────────────────────────
R2="$(setup_git_temp_repo cs2)"
(
    cd "$R2" || exit 1
    "$GIT" branch -q -m dev
    mkdir -p tests src; printf '%s\n' "$CRED" > tests/b-test.sh; printf 'clean=1\n' > src/b.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: on the trunk itself"
    printf 'clean=1\n%s\n' "$CRED" > src/b.sh   # not yet committed
)
START="$("$GIT" -C "$R2" rev-parse HEAD~1)"
assert_eq "[#2875/CS2] no default branch: the change since the run's start is scanned, not yet committed included" \
    "tests: tests/b-test.sh:1:credential_assignment,|code: src/b.sh:2:credential_assignment," "$(_halves "$R2")"
START=""

# ── CS3 ──────────────────────────────────────────────────────────────────────
R3="$(setup_git_temp_repo cs3)"
(
    cd "$R3" || exit 1
    mkdir -p .zbuild; printf 'spec/*\n' > .zbuild/test-paths.txt
    "$GIT" add -A; "$GIT" commit -q -m "its own test folders"
    "$GIT" checkout -q -b feature
    mkdir -p spec tests; printf '%s\n' "$CRED" > spec/c_spec.sh; printf '%s\n' "$CRED" > tests/d-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: a spec"
)
assert_eq "[#2875/CS3] the repository's own test folders decide the halves" \
    "tests: spec/c_spec.sh:1:credential_assignment,|code: tests/d-test.sh:1:credential_assignment," "$(_halves "$R3")"

# ── CS4 ──────────────────────────────────────────────────────────────────────
R4="$(setup_git_temp_repo cs4)"
( cd "$R4" || exit 1; "$GIT" checkout -q --orphan unrelated; printf '%s\n' "$CRED" > leak.sh; "$GIT" add -A; "$GIT" commit -q -m "no history in common" )
assert_eq "[#2875/CS4] no base commit: each half is broken, never clean" "tests: [broken]|code: [broken]" "$(_halves "$R4")"
ZBUILD_RUN_START_COMMIT="" zb_change_secrets "$R4" tests >/dev/null 2>&1 || true
assert_contains "[#2875/CS4] ...saying why" "${_ZB_CHANGE_SECRETS_WHY:-}" "no base commit"

# ── CS5 ──────────────────────────────────────────────────────────────────────
R5="$(setup_git_temp_repo cs5)"
mkdir -p "$TEST_TEMP_DIR/cs5-state"
(
    cd "$R5" || exit 1
    # Left there before the run: the engine lists them when the run starts.
    mkdir -p tests/fixtures; printf '%s\n' "$CRED" > notes.sh; printf 'MODE=dev\n' > tests/fixtures/.env
    ZBUILD_ALLOW_DIRTY=1 zbuild_run_branch_setup "$TEST_TEMP_DIR/cs5-state" 5 "" "" >/dev/null 2>&1 || exit 1
    mkdir -p src; printf '%s\n' "$CRED" > src/new.sh   # the run's own, not yet added
    printf 'tests: %s|code: %s' "$(_half "$R5" tests)" "$(_half "$R5" code)" > "$TEST_TEMP_DIR/cs5-out"
)
assert_eq "[#2875/CS5] each half scans what its stage commits: the code half leaves out a file untracked when the run started, the test folders' half does not" \
    "tests: tests/fixtures/.env:0:env_file,|code: src/new.sh:1:credential_assignment," "$(cat "$TEST_TEMP_DIR/cs5-out" 2>/dev/null)"

# ── CS6 ──────────────────────────────────────────────────────────────────────
R6="$(setup_git_temp_repo cs6)"
(
    cd "$R6" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p tests src
    printf '%s\n' "$CRED" > 'tests/q"uote-test.sh'
    printf '%s\n' "$CRED" > 'tests/back\slash-test.sh'
    printf '++ b/tests/other.sh\n%s\n' "$CRED" > src/app.sh
    printf '%s\n' "$CRED" > "tests/sp ace$(printf '\t')tab-test.sh"
    "$GIT" add -A; "$GIT" commit -q -m "feat: odd names"
    # Not yet added: a name holding a line that looks like a header, and a link out.
    printf '%s\n' "$CRED" > "tests/x"$'\n'"diff --git y"
    : > "tests/fixtures-empty.env"
    ln -s ../src/app.sh tests/link.env
    printf '%s\n' "$CRED" > "$TEST_TEMP_DIR/outside.txt"; ln -s "$TEST_TEMP_DIR/outside.txt" tests/link.txt
)
assert_eq "[#2875/CS6] a quoted name is read as it is, a space in it too, a tab or a line break shown as ?; a line like a header is a line; a name not yet added is never read as a header; an empty environment file is one; a link is checked by its name, never read" \
    "tests: tests/back\\slash-test.sh:1:credential_assignment,tests/q\"uote-test.sh:1:credential_assignment,tests/sp ace?tab-test.sh:1:credential_assignment,tests/fixtures-empty.env:0:env_file,tests/link.env:0:env_file,tests/x?diff --git y:1:credential_assignment,|code: src/app.sh:2:credential_assignment," \
    "$(_halves "$R6")"

# ── CS7 ──────────────────────────────────────────────────────────────────────
R7="$(setup_git_temp_repo cs7)"; O7="$TEST_TEMP_DIR/cs7-origin.git"
(
    cd "$R7" || exit 1
    "$GIT" init -q --bare "$O7"; "$GIT" remote add origin "$O7"
    printf 'one\n' > one.sh; "$GIT" add -A; "$GIT" commit -q -m c1; "$GIT" push -q origin main
    # The remote's trunk moves on; the local trunk stays behind it.
    printf '%s\n' "$CRED" > upstream.sh; printf '%s\n' "$CRED" > old.sh
    "$GIT" add -A; "$GIT" commit -q -m c2; "$GIT" push -q origin main
    "$GIT" checkout -q -b feature; "$GIT" branch -q -f main HEAD~1
    printf 'clean=1\n' > f.sh; "$GIT" add -A; "$GIT" commit -q -m "feat: the change"
    # After the branch left it, the remote's trunk drops a file.
    "$GIT" checkout -q -b mover origin/main; "$GIT" rm -q old.sh; "$GIT" commit -q -m c3
    "$GIT" push -q origin mover:main; "$GIT" fetch -q origin; "$GIT" checkout -q feature
)
assert_eq "[#2875/CS7] the base is where the branch left the remote's trunk: nothing of the trunk's is the change" \
    "tests: |code: " "$(_halves "$R7")"

# ── CS8 ──────────────────────────────────────────────────────────────────────
R8="$(setup_git_temp_repo cs8)"
AWS="AKIA""IOSFODNN7EXAMPLE"
(
    cd "$R8" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p src; printf 'head\n\376\377 key %s\n' "$AWS" > src/blob.bin
    "$GIT" add -A; "$GIT" commit -q -m "feat: a binary file"
)
assert_eq "[#2875/CS8] a byte that is not text before a secret on its line hides nothing, whatever the locale" \
    "code: src/blob.bin:2:aws_access_key_id," "code: $(LC_ALL=en_US.UTF-8 _half "$R8" code)"

# ── CS9 ──────────────────────────────────────────────────────────────────────
# The change itself edits the list of test folders. The halves and both
# stages' commits read the list as it stands, so each file is in exactly one
# half, the one whose stage commits it: none in both, none in neither.
R9="$(setup_git_temp_repo cs9)"
(
    cd "$R9" || exit 1
    mkdir -p .zbuild; printf 'tests/*\n' > .zbuild/test-paths.txt; "$GIT" add -A; "$GIT" commit -q -m "chore: test folders"
    "$GIT" checkout -q -b feature
    mkdir -p config src; printf '%s\n' "$CRED" > config/creds.sh; printf '%s\n' "$CRED" > src/app.sh
    printf 'tests/*\nconfig/*\n' > .zbuild/test-paths.txt
    "$GIT" add -A; "$GIT" commit -q -m "feat: config is test data now"
)
assert_eq "[#2875/CS9] a change that edits the list of test folders: each file in exactly one half, by the list as it stands" \
    "tests: config/creds.sh:1:credential_assignment,|code: src/app.sh:1:credential_assignment," "$(_halves "$R9")"
# ...but a file outside the test folders already untracked when the run started
# is in no stage's commit: neither half scans it.
(
    cd "$R9" || exit 1
    printf '%s\n' "$CRED" > notes.txt
    ZBUILD_ALLOW_DIRTY=1 zbuild_run_branch_setup "$TEST_TEMP_DIR/cs9-state" 9 "" "" >/dev/null 2>&1 || exit 1
    printf '%s' "$(_halves "$R9")" > "$TEST_TEMP_DIR/cs9-out"
)
assert_eq "[#2875/CS9] ...a file outside the test folders untracked when the run started is in no stage's commit: no half scans it" \
    "tests: config/creds.sh:1:credential_assignment,|code: src/app.sh:1:credential_assignment," "$(cat "$TEST_TEMP_DIR/cs9-out" 2>/dev/null)"

# ── CS10 ─────────────────────────────────────────────────────────────────────
# A resumed run is the same run: the files it left are its own, not strays.
R10="$(setup_git_temp_repo cs10)"
(
    cd "$R10" || exit 1
    export ZBUILD_RUN_ID="cs10-run"
    ZBUILD_ALLOW_DIRTY=1 zbuild_run_branch_setup "$TEST_TEMP_DIR/cs10-state" 10 "" "" >/dev/null 2>&1 || exit 1
    mkdir -p tests; printf '%s\n' "$CRED" > tests/own-test.sh   # written, then the run was stopped
    ZBUILD_ALLOW_DIRTY=1 zbuild_run_branch_setup "$TEST_TEMP_DIR/cs10-state" 10 "" "" >/dev/null 2>&1 || exit 1
    printf 'tests: %s' "$(_half "$R10" tests)" > "$TEST_TEMP_DIR/cs10-out"
)
assert_eq "[#2875/CS10] a run's own file left in the test folders, on the list after a resume, is scanned: test-author commits it" \
    "tests: tests/own-test.sh:1:credential_assignment," "$(cat "$TEST_TEMP_DIR/cs10-out" 2>/dev/null)"

# ── CS11 ─────────────────────────────────────────────────────────────────────
# The trunk and the branch each merged the other: two merge-bases.
R11="$(setup_git_temp_repo cs11)"
(
    cd "$R11" || exit 1
    "$GIT" checkout -q -b feature; printf 'f1\n' > f1.txt; "$GIT" add -A; "$GIT" commit -q -m f1
    "$GIT" checkout -q main; printf 'm1\n' > m1.txt; "$GIT" add -A; "$GIT" commit -q -m m1
    "$GIT" checkout -q feature; "$GIT" merge -q --no-edit main >/dev/null 2>&1
    "$GIT" checkout -q main; "$GIT" merge -q --no-edit feature~1 >/dev/null 2>&1
    printf 'm2\n' > m2.txt; "$GIT" add -A; "$GIT" commit -q -m m2
    "$GIT" checkout -q feature; printf 'f2\n' > f2.txt; "$GIT" add -A; "$GIT" commit -q -m f2
    "$GIT" merge -q --no-edit main >/dev/null 2>&1
    "$GIT" checkout -q main; "$GIT" merge -q --no-edit feature~1 >/dev/null 2>&1
    "$GIT" checkout -q feature
    mkdir -p src; printf '%s\n' "$CRED" > src/leak.sh; "$GIT" add -A; "$GIT" commit -q -m leak
)
assert_eq "[#2875/CS11] [setup] two merge-bases" "2" "$("$GIT" -C "$R11" merge-base --all main feature | wc -l | tr -d ' ')"
assert_eq "[#2875/CS11] history with two merge-bases is still scanned" "code: src/leak.sh:1:credential_assignment," "code: $(_half "$R11" code)"

# ── CS12 ─────────────────────────────────────────────────────────────────────
R12="$(setup_git_temp_repo cs12)"
( cd "$R12" || exit 1; "$GIT" checkout -q -b feature; mkdir -p src; printf '%s\n' "$CRED" > src/locked.sh; chmod 000 src/locked.sh )
assert_contains "[#2875/CS12] a file not yet added that cannot be read: the scan is broken, not clean" "$(_half "$R12" code)" "[broken]"
chmod 644 "$R12/src/locked.sh" 2>/dev/null
R12b="$(setup_git_temp_repo cs12b)"
( cd "$R12b" || exit 1; "$GIT" checkout -q -b feature; mkdir -p src; printf 'x\n' > "src/bad"$'\n'"name.sh"; chmod 000 "src/bad"$'\n'"name.sh" )
zb_change_secrets "$R12b" code >/dev/null 2>&1 || true
assert_eq "[#2875/CS12] ...its name in the reason, a line break shown as ?" "the file src/bad?name.sh, not yet added, cannot be read" "${_ZB_CHANGE_SECRETS_WHY:-}"
chmod 644 "$R12b/src/bad"$'\n'"name.sh" 2>/dev/null

# CS9: the list added, not yet committed, is the list as it stands all the same.
R9b="$(setup_git_temp_repo cs9b)"
( cd "$R9b" || exit 1; "$GIT" checkout -q -b feature; mkdir -p .zbuild config
  mkdir -p src; printf '%s\n' "$CRED" > config/creds.sh; printf '%s\n' "$CRED" > src/app.sh; printf 'tests/*\nconfig/*\n' > .zbuild/test-paths.txt )
assert_eq "[#2875/CS9] ...a list added and not yet committed too" \
    "tests: config/creds.sh:1:credential_assignment,|code: src/app.sh:1:credential_assignment," "$(_halves "$R9b")"

# ── CS13 ─────────────────────────────────────────────────────────────────────
R13="$(setup_git_temp_repo cs13)"
( cd "$R13" || exit 1; "$GIT" checkout -q -b feature; mkdir -p tests; printf '%s\n' "$CRED" > tests/a-test.sh )
assert_eq "[#2875/CS13] the scan's code not loaded (which folders are tests unknown): broken, never clean" "[broken]" \
    "$(unset -f zb_test_path_globs_v; _half "$R13" tests)"

cleanup_test_env
print_test_results
