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
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/change-secrets.sh
source "$REPO_ROOT/scripts/lib/change-secrets.sh"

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
    mkdir -p tests; printf '%s\n' "$CRED" > tests/b-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: on the trunk itself"
)
START="$("$GIT" -C "$R2" rev-parse HEAD~1)"
assert_eq "[#2875/CS2] no default branch: the change since the run's start is scanned" \
    "tests: tests/b-test.sh:1:credential_assignment,|code: " "$(_halves "$R2")"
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

cleanup_test_env
print_test_results
