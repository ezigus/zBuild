#!/usr/bin/env bash
# tests/unit/persist-secret-scan-cost-test.sh — what the push gate's secret
# scan starts (ADR-065 §5, round 5).
#
# _artifact_persist_find_secret runs on every push. It read each artifact
# file on its own: `grep -Iq .`, `cat`, then three pattern greps — five
# programs a file, about 300 in a mocked full run, to find nothing. It now
# reads the tree the push sends, in place: nothing is unpacked.
#
# C1 [change] a clean tree costs one grep over the whole tree, nothing per file
# C2 [change] only a file that matches a pattern is read on its own
# C3 [change] every flagged file is named, each with the kind the per-file scan
#             names, so the push can leave each out; binaries are skipped
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/secret-patterns.sh
source "$REPO_ROOT/scripts/lib/secret-patterns.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"

print_test_header "persist's secret scan: what it starts (ADR-065 §5)"
setup_test_env "persist-secret-scan-cost"

# Built from fragments so this file never carries the shape it tests.
_KEY='AKIA''ABCDEFGHIJKLMNOP'
_CRED='api_''key = "Zq8vN3kLx7PwR2mT"'

R="$(setup_git_temp_repo cost)"; ST="$TEST_TEMP_DIR/state"; ART="$ST/artifacts"; _I="$(zb_test_issue)"
mkdir -p "$ART/sub"
for n in 1 2 3 4 5; do printf '{"stage":"s%s","outcome":"pass"}\n' "$n" > "$ART/s$n-output.json"; done
printf 'plain notes\n' > "$ART/sub/notes.md"
printf '\000\001binary\n' > "$ART/blob.bin"

CALLS="$TEST_TEMP_DIR/calls"
_count_on() {
    : > "$CALLS"
    for _c in grep cat find git; do
        # Each call as "<program> <subcommand>", past a leading "-c <setting>".
        eval "$_c() { local a=\"\${1:-}\"; [[ \$a == -c ]] && a=\"\${3:-}\"; printf '%s %s\\n' $_c \"\$a\" >> \"\$CALLS\"; command $_c \"\$@\"; }"
    done
}
_count_off() { unset -f grep cat find git; }
# The push's own order: snapshot the artifacts, then scan the branch's tree.
_snap() { ( cd "$R" && _artifact_persist_snapshot "$ST" "$_I" ) >/dev/null 2>&1; }
_T="refs/heads/zbuild/state/issue-$_I^{tree}"

print_test_section "C1: a clean tree"
_snap; _count_on
_f="$(_artifact_persist_find_secret "$R/.git" "$_T" "$R")"; _rc=$?
_count_off
assert_eq "[C1] nothing is found" "1|" "$_rc|$_f"
assert_eq "[C1] one grep over the whole tree, nothing per file" "git grep" \
    "$(sort "$CALLS" | tr '\n' ' ' | sed 's/ $//')"

print_test_section "C2: only a matching file is read"
printf '%s\n' "$_KEY" > "$ART/sub/leak.txt"
_snap; _count_on
_f="$(_artifact_persist_find_secret "$R/.git" "$_T" "$R")"; _rc=$?
_count_off
assert_eq "[C2] the key is found" "0|artifacts/sub/leak.txt:aws_access_key_id" "$_rc|$_f"
assert_eq "[C2] one file read on its own" "1" "$(/usr/bin/grep -cx 'git cat-file' "$CALLS")"

print_test_section "C3: every flagged file, with the per-file scan's kind"
rm -f "$ART/sub/leak.txt"
printf '%s\n' "$_CRED" > "$ART/b-cred.txt"
printf '%s\n' "$_KEY" > "$ART/a-key.txt"
_snap; _f="$(_artifact_persist_find_secret "$R/.git" "$_T" "$R")"; _rc=$?
assert_eq "[C3] each flagged file once, with its kind" "0|artifacts/a-key.txt:aws_access_key_id artifacts/b-cred.txt:credential_assignment" \
    "$_rc|$(sort <<< "$_f" | tr '\n' ' ' | sed 's/ $//')"
rm -f "$ART/a-key.txt" "$ART/b-cred.txt"
printf '\000%s\n' "$_KEY" > "$ART/key.bin"
_snap; _f="$(_artifact_persist_find_secret "$R/.git" "$_T" "$R")"; _rc=$?
assert_eq "[C3] a binary file is not scanned" "1|" "$_rc|$_f"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
