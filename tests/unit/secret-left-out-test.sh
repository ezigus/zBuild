#!/usr/bin/env bash
# tests/unit/secret-left-out-test.sh — a run's progress is always saved: a file
# the secret scan refuses is left out of the save and named, and the rest is
# saved (ADR-004 §6, ADR-021 §7).
#
# SL1 [change] a line of code reading a value (`token = response.json_value`) is
#     neither flagged nor masked; a quoted password is both
# SL2 [change] a save with one refused file pushes every other file, and names
#     that file and why, as an event and as a line of the run's status; the
#     local state branch is then the commit origin holds, as the CI hand-off
#     needs to count the state as on origin (scripts/lib/ci-handoff.sh)
# SL3 [change] the scan names every refused file, not only the first
# SL5 [change] a local branch one commit past origin's tip, with nothing to
#     leave out, is pushed as it is: the local commit is the one saved
# SL6 [change] a push that saved but could not move the local branch to it is a
#     failed save, and says why in git's words: the CI hand-off would read the
#     state as not on origin
# SL7 [guard] a file holding a secret is left out whatever the work repo's
#     attributes say of it: the scan greps the tree, which binary attributes
#     do not touch (a grep over the work tree would skip such a file)
# SL4 [change] a refused file is never pushed, whatever its name: one whose
#     name a line list cannot hold stops the push; one in decomposed Unicode is
#     left out; and a push that fails names no file as left out
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/secret-patterns.sh
source "$REPO_ROOT/scripts/lib/secret-patterns.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../scripts/lib/run-status-render.sh
source "$REPO_ROOT/scripts/lib/run-status-render.sh"

print_test_header "a refused file is left out and named; the rest is saved"
setup_test_env "secret-left-out"

# Made at run time, so this file holds none of the shapes it tests.
# In bash, with no pipe: a reader that stops early leaves its writer reading
# for ever where SIGPIPE is ignored.
_rand() { local set="$1" out="" i; for (( i = 0; i < $2; i++ )); do out+="${set:RANDOM % ${#set}:1}"; done; printf '%s' "$out"; }
AWS="AK""IA$(_rand 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567' 16)"
PW="pass""word = \"$(_rand 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789' 20)\""
CODE='tok''en = response.json_value'

# ── SL1 ──────────────────────────────────────────────────────────────────────
_m=""
assert_eq "[SL1] a line of code reading a value is not flagged" "" "$(zbuild_scan_secret_content "$CODE" || true)"
zbuild_mask_secrets_v _m "$CODE"
assert_eq "[SL1] ...nor masked" "$CODE" "$_m"
assert_eq "[SL1] a quoted password is flagged" "credential_assignment" "$(zbuild_scan_secret_content "$PW" || true)"
zbuild_mask_secrets_v _m "$PW"
assert_eq "[SL1] ...and masked" "no" "$([[ "$_m" == *"${PW#*\"}"* ]] && echo yes || echo no)"

# ── SL2 ──────────────────────────────────────────────────────────────────────
P="$TEST_TEMP_DIR/persist"
(
    git init -q --bare "$TEST_TEMP_DIR/remote.git"
    mkdir -p "$P/repo" && cd "$P/repo" || exit 1
    git init -q -b main .; git config user.email t@e.st; git config user.name t
    git remote add origin "$TEST_TEMP_DIR/remote.git"
    printf 'r\n' > README; git add -A; git commit -q -m base; git push -q -u origin main
) > /dev/null 2>&1
SD="$P/state"; mkdir -p "$SD/artifacts"; _I="$(zb_test_issue)"
printf 'all good\n' > "$SD/artifacts/ok.txt"
printf 'note\n%s\n' "$PW" > "$SD/artifacts/leak.txt"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
EVF="$ZBUILD_EVENTS_JSONL"
( cd "$P/repo" && _artifact_persist_snapshot "$SD" "$_I" "$P/repo" ) > /dev/null 2>&1
( cd "$P/repo" && _artifact_persist_push "$_I" "$P/repo"; printf '%s|%s\n' "$?" "$_ARTIFACT_PERSIST_LAST_STATUS" > "$TEST_TEMP_DIR/save-rc" ) > /dev/null 2>&1
BR="zbuild/state/issue-$_I"
assert_eq "[SL2] the save went ahead" "0|saved" "$(cat "$TEST_TEMP_DIR/save-rc" 2>/dev/null)"
assert_eq "[SL2] origin has every other file, and not the refused one" "artifacts/ok.txt" \
    "$(git --git-dir="$TEST_TEMP_DIR/remote.git" ls-tree -r --name-only "$BR" 2>/dev/null | grep '^artifacts/' | tr '\n' ' ' | sed 's/ $//')"
assert_eq "[SL2] an event names the file and why" "artifacts/leak.txt|credential_assignment" \
    "$(jq -r 'select(.type == "artifact.save.left_out") | "\(.data.file)|\(.data.reason)"' "$EVF" 2>/dev/null)"
_st="$(rsc_render_body "$EVF" "$SD" 2>/dev/null)"
assert_contains "[SL2] the run's status names the file left out and why" "$_st" "artifacts/leak.txt (credential_assignment)"
assert_eq "[SL2] no commit origin holds has the refused file" "" \
    "$(git --git-dir="$TEST_TEMP_DIR/remote.git" log --format=%h "$BR" -- artifacts/leak.txt 2>/dev/null)"
assert_eq "[SL2] the local state branch is the commit origin holds" \
    "$(git --git-dir="$TEST_TEMP_DIR/remote.git" rev-parse "refs/heads/$BR" 2>/dev/null)" "$(git -C "$P/repo" rev-parse -q --verify "refs/heads/$BR" 2>/dev/null)"

# ── SL3 ──────────────────────────────────────────────────────────────────────
D="$TEST_TEMP_DIR/two"; mkdir -p "$D"
printf '%s\n' "$PW" > "$D/a.txt"; printf 'aws %s\n' "$AWS" > "$D/b.txt"; printf 'fine\n' > "$D/c.txt"
_f="$(zb_test_persist_scan "$D")"; _rc=$?
assert_eq "[SL3] both refused files are named, each with its kind" "0|artifacts/a.txt:credential_assignment artifacts/b.txt:aws_access_key_id" \
    "$_rc|$(sort <<< "$_f" | tr '\n' ' ' | sed 's/ $//')"

# ── SL4 ──────────────────────────────────────────────────────────────────────
# _sl4 <name> <file> <origin>: a state dir holding ok.txt and <file> (an AWS
# key), snapshotted and pushed under a new issue; prints rc|status|origin's files.
_sl4() {
    local sd="$TEST_TEMP_DIR/sl4-$1" i; i="$(zb_test_issue)"; mkdir -p "$sd/artifacts"
    printf 'all good\n' > "$sd/artifacts/ok.txt"; printf 'aws %s\n' "$AWS" > "$sd/artifacts/$2"
    ( cd "$P/repo" && git remote set-url origin "$3" && _artifact_persist_snapshot "$sd" "$i" "$P/repo" \
        && _artifact_persist_push "$i" "$P/repo"; printf '%s|%s|' "$?" "$_ARTIFACT_PERSIST_LAST_STATUS" > "$sd.rc"
        printf '%s' "$_ARTIFACT_PERSIST_LEFT_OUT" > "$sd.lo" ) > /dev/null 2>&1
    printf '%s%s|%s' "$(cat "$sd.rc")" "$(git -c core.quotepath=false --git-dir="$TEST_TEMP_DIR/remote.git" ls-tree -r --name-only "zbuild/state/issue-$i" 2>/dev/null \
        | grep -c '^artifacts/' || true)" "$(jq -r --arg i "$i" 'select(.type == "artifact.save.left_out" and .data.issue == $i) | .data.file' "$EVF" 2>/dev/null | wc -l | tr -d ' ')"
}
assert_eq "[SL4] a refused file whose name holds a newline stops the push" "1|failed|0|0" "$(_sl4 nl $'n\nl.txt' "$TEST_TEMP_DIR/remote.git")"
assert_eq "[SL4] a refused file named in decomposed Unicode is left out; the rest is saved" "0|saved|1|1" \
    "$(_sl4 nfd $'re\xcc\x81sume\xcc\x81.txt' "$TEST_TEMP_DIR/remote.git")"
assert_eq "[SL4] a push that fails names no file as left out" "1|failed|0|0" "$(_sl4 fail leak.txt "$TEST_TEMP_DIR/no-such-remote.git")"
assert_eq "[SL4] ...nor holds one as left out, which a saved push does" "|y" \
    "$(cat "$TEST_TEMP_DIR/sl4-fail.lo" 2>/dev/null)|$([[ -s "$TEST_TEMP_DIR/sl4-nfd.lo" ]] && echo y)"
git -C "$P/repo" remote set-url origin "$TEST_TEMP_DIR/remote.git"

# ── SL5 ──────────────────────────────────────────────────────────────────────
# The SL2 issue again, the file now clean: one new snapshot on what origin holds.
# Dated in the past, so a commit rebuilt at the push could never be the same one.
printf 'note\n' > "$SD/artifacts/leak.txt"
( cd "$P/repo" && GIT_AUTHOR_DATE="2001-01-01T00:00:00Z" GIT_COMMITTER_DATE="2001-01-01T00:00:00Z" \
    _artifact_persist_snapshot "$SD" "$_I" "$P/repo" ) > /dev/null 2>&1
_tip="$(git -C "$P/repo" rev-parse -q --verify "refs/heads/$BR" 2>/dev/null)"
( cd "$P/repo" && _artifact_persist_push "$_I" "$P/repo" ) > /dev/null 2>&1
assert_eq "[SL5] origin holds the local commit itself, and the local branch did not move" "$_tip|$_tip" \
    "$(git --git-dir="$TEST_TEMP_DIR/remote.git" rev-parse "refs/heads/$BR" 2>/dev/null)|$(git -C "$P/repo" rev-parse -q --verify "refs/heads/$BR" 2>/dev/null)"

# ── SL6 ──────────────────────────────────────────────────────────────────────
_I6="$(zb_test_issue)"; SD6="$TEST_TEMP_DIR/sl6"; mkdir -p "$SD6/artifacts"
printf 'all good\n' > "$SD6/artifacts/ok.txt"; printf 'aws %s\n' "$AWS" > "$SD6/artifacts/leak.txt"
( cd "$P/repo" && _artifact_persist_snapshot "$SD6" "$_I6" "$P/repo" ) > /dev/null 2>&1
# What a git that crashed mid-write leaves: the local ref cannot be moved.
_LK="$P/repo/.git/refs/heads/zbuild/state/issue-$_I6.lock"; : > "$_LK"
( cd "$P/repo" && _artifact_persist_push "$_I6" "$P/repo"; printf '%s|%s|%s' "$?" "$_ARTIFACT_PERSIST_LAST_STATUS" "$_ARTIFACT_PERSIST_LAST_REASON" > "$SD6.rc" ) > /dev/null 2>&1
rm -f "$_LK"
_r6="$(cat "$SD6.rc")"
assert_eq "[SL6] a push that could not move the local branch is a failed save" "1|failed" "${_r6%|*}"
assert_contains "[SL6] ...whose reason says so, in git's words" "${_r6##*|}" "could not be moved to it: "

# ── SL7 ──────────────────────────────────────────────────────────────────────
_I7="$(zb_test_issue)"; SD7="$TEST_TEMP_DIR/sl7"; mkdir -p "$SD7/artifacts"
printf 'all good\n' > "$SD7/artifacts/ok.txt"; printf 'aws %s\n' "$AWS" > "$SD7/artifacts/leak.log"
printf '*.log binary\n' > "$P/repo/.gitattributes"
( cd "$P/repo" && _artifact_persist_snapshot "$SD7" "$_I7" "$P/repo" && _artifact_persist_push "$_I7" "$P/repo" ) > /dev/null 2>&1
rm -f "$P/repo/.gitattributes"
assert_eq "[SL7] a file the work repo marks binary is scanned: its secret is not pushed, the rest is" "no|yes" \
    "$(git --git-dir="$TEST_TEMP_DIR/remote.git" cat-file -e "zbuild/state/issue-$_I7:artifacts/leak.log" 2>/dev/null && echo yes || echo no)|$(git --git-dir="$TEST_TEMP_DIR/remote.git" cat-file -e "zbuild/state/issue-$_I7:artifacts/ok.txt" 2>/dev/null && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
