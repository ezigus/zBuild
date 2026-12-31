#!/usr/bin/env bash
# Tests: the persist stage (#1071) — the run-end snapshot, the push that never
# existed, and the secret gate that stands in front of it.
set -euo pipefail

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

print_test_header "persist stage (#1071)"
setup_test_env "zb-persist"

# #1921 follow-up: reserved test identity (see zb_test_issue). The literals
# here were real issue numbers; a run keyed to one writes fabricated prior
# work onto that issue's state branch.
_ZB_ID1="$(zb_test_issue)"
_ZB_ID2="$(zb_test_issue)"
_ZB_ID3="$(zb_test_issue)"
_ZB_ID4="$(zb_test_issue)"
_ZB_ID5="$(zb_test_issue)"
_ZB_ID6="$(zb_test_issue)"

# #1921: persist_run snapshots into whatever repo is CWD. A call made outside a
# throwaway repo writes refs/heads/zbuild/state/* into the developer's OWN
# checkout — and pushes it, which is how the origin residue branch was created.
# Captured here, asserted unchanged at the end.
_REPO_STATE_REFS_BEFORE="$(git -C "$REPO_ROOT" for-each-ref \
    --format='%(refname)' 'refs/heads/zbuild/state/*' 2>/dev/null | sort || true)"

# A real repo with a real bare remote. The subject is a `git push`, so a mocked
# git would prove nothing about whether anything actually leaves the machine.
_mk_repo() {
    local name="$1"
    local remote="$TEST_TEMP_DIR/$name-remote.git"
    local repo="$TEST_TEMP_DIR/$name"
    git init -q --bare "$remote" 2>/dev/null
    mkdir -p "$repo"
    (
        cd "$repo" || exit 1
        git init -q -b main .
        git config user.email t@e.st; git config user.name t
        git remote add origin "$remote"
        : > f; git add f; git commit -q -m init
        git push -q -u origin main
    ) >/dev/null 2>&1
    printf '%s' "$repo"
}

_remote_has() {
    ( cd "$1" && git ls-remote --heads origin "refs/heads/$2" 2>/dev/null | /usr/bin/grep -c . ) || true
}

_seed_artifacts() {
    local state_dir="$1" content="${2:-plan content}"
    mkdir -p "$state_dir/artifacts"
    printf '%s\n' "$content" > "$state_dir/artifacts/plan.json"
}

# ─── [SPEC-1][change] the push that never existed ───────────────────────────
# artifact-persist.sh has never contained a `git push`. It writes a LOCAL ref;
# the only push in the repository is a workflow `run:` block no local run
# executes. #1921 measured hundreds of local commits and nothing on origin.
print_test_section "[SPEC-1][change] _artifact_persist_push puts the branch on origin"

_P1="$(_mk_repo p1)"
_P1_STATE="$TEST_TEMP_DIR/p1-state"
_seed_artifacts "$_P1_STATE"

( cd "$_P1" && _artifact_persist_snapshot "$_P1_STATE" $_ZB_ID1 ) >/dev/null 2>&1
assert_eq "[SPEC-1] premise: the snapshot wrote a LOCAL branch" "1" \
    "$( cd "$_P1" && git rev-parse -q --verify refs/heads/zbuild/state/issue-$_ZB_ID1 >/dev/null 2>&1 && echo 1 || echo 0 )"
# And that local branch is, on its own, invisible to origin — which is the whole
# defect. Asserted rather than assumed, so SPEC-1 cannot pass vacuously.
assert_eq "[SPEC-1] premise: a snapshot alone reaches origin NOT AT ALL" "0" \
    "$(_remote_has "$_P1" zbuild/state/issue-$_ZB_ID1)"

_rc=0
( cd "$_P1" && _artifact_persist_push $_ZB_ID1 ) >/dev/null 2>&1 || _rc=$?
assert_exit_code "[SPEC-1] the push succeeds" "0" "$_rc"
assert_eq "[SPEC-1] the state branch is now ON ORIGIN" "1" \
    "$(_remote_has "$_P1" zbuild/state/issue-$_ZB_ID1)"

# ─── [push-guard] a push that cannot work fails LOUDLY, never fatally ────────
# A silent push failure is how #1921 went unnoticed for the life of the feature.
print_test_section "[push-guard] an unreachable remote sets a reportable status"

_P2="$(_mk_repo p2)"
_P2_STATE="$TEST_TEMP_DIR/p2-state"
_seed_artifacts "$_P2_STATE"
( cd "$_P2" && _artifact_persist_snapshot "$_P2_STATE" $_ZB_ID2 ) >/dev/null 2>&1
( cd "$_P2" && git remote set-url origin "$TEST_TEMP_DIR/does-not-exist.git" ) >/dev/null 2>&1

_rc=0
( cd "$_P2" && _artifact_persist_push $_ZB_ID2 ) >/dev/null 2>&1 || _rc=$?
assert_exit_code "[push-guard] an unreachable remote returns non-zero" "1" "$_rc"
_p2_reason="$( cd "$_P2" && _artifact_persist_push $_ZB_ID2 >/dev/null 2>&1; printf '%s' "${_ARTIFACT_PERSIST_LAST_REASON:-}" )"
assert_contains "[push-guard] and names the failing operation" "$_p2_reason" "git push"

# No branch, no remote: both are 'nothing to do', NOT failures — a run that
# snapshotted nothing has not failed to publish anything.
_P3="$(_mk_repo p3)"
_rc=0
( cd "$_P3" && _artifact_persist_push $_ZB_ID3 ) >/dev/null 2>&1 || _rc=$?
assert_exit_code "[push-guard] no local branch to push is not a failure" "0" "$_rc"
# A snapshot in a repository with no origin: nowhere to push, not a failure.
_P4_STATE="$TEST_TEMP_DIR/p4-state"; _seed_artifacts "$_P4_STATE"; _ZB_ID4="$(zb_test_issue)"
( cd "$_P3" && _artifact_persist_snapshot "$_P4_STATE" "$_ZB_ID4" && git remote remove origin ) >/dev/null 2>&1
_p4="$( cd "$_P3" && _artifact_persist_push "$_ZB_ID4" >/dev/null 2>&1; printf '%s|%s|%s' "$?" "${_ARTIFACT_PERSIST_LAST_STATUS:-}" "${_ARTIFACT_PERSIST_LAST_REASON:-}" )"
assert_eq "[push-guard] a snapshot with no origin to push to is not a failure" "0|empty|no origin remote configured" "$_p4"

# ─── [gate-guard] the secret scan stands in front of the push ────────────────
# The snapshot is a LOCAL branch; the push is what makes it leave the machine,
# so the push scans what it sends (_artifact_persist_find_secret).
print_test_section "[gate-guard] an artifact carrying a credential is caught before the push"

# shellcheck source=../../plugins/tool/persist/plugin.sh
source "$REPO_ROOT/plugins/tool/persist/plugin.sh"
# shellcheck source=../../scripts/lib/run-status-render.sh
source "$REPO_ROOT/scripts/lib/run-status-render.sh"

_S_DIR="$TEST_TEMP_DIR/scan/artifacts"
mkdir -p "$_S_DIR"
printf 'just a plan\n' > "$_S_DIR/plan.json"
if zb_test_persist_scan "$_S_DIR" >/dev/null; then
    assert_fail "[gate-guard] a clean artifact area must scan clean" "reported a finding"
else
    assert_pass "[gate-guard] a clean artifact area scans clean"
fi

# AKIA + 16 chars — the shared pattern, not a locally invented one.
printf 'aws: AKIA%s\n' "ABCDEFGHIJKLMNOP" > "$_S_DIR/leak.txt"
_finding="$(zb_test_persist_scan "$_S_DIR" || true)"
assert_contains "[gate-guard] a credential-shaped artifact is found" "$_finding" "aws_access_key_id"
assert_contains "[gate-guard] and the finding names the FILE" "$_finding" "leak.txt"

# ─── [SPEC-4][guard] the extraction did not change what counts as a secret ──
# The patterns were calibrated against this repository in #1755 — the issue's
# premise was false until they were MEASURED. Moving them must not drift them.
print_test_section "[SPEC-4][guard] the extracted patterns behave identically"

assert_eq "[SPEC-4] AWS key id" "aws_access_key_id" \
    "$(zbuild_scan_secret_content "AKIAABCDEFGHIJKLMNOP" || true)"
assert_eq "[SPEC-4] credential assignment" "credential_assignment" \
    "$(zbuild_scan_secret_content 'api_key = "hunter2hunter2"' || true)"
# The #1755 calibration case: a workflow variable reference is NOT a secret.
# Without the whitespace exclusion this flagged every env block in the repo.
if zbuild_scan_secret_content 'token: ${{ secrets.GITHUB_TOKEN }}' >/dev/null; then
    assert_fail "[SPEC-4] a \${{ secrets.X }} reference must NOT be a finding" "flagged"
else
    assert_pass "[SPEC-4] a \${{ secrets.X }} reference is not a finding (#1755)"
fi
if zbuild_scan_secret_content 'nothing to see here' >/dev/null; then
    assert_fail "[SPEC-4] ordinary prose must not be a finding" "flagged"
else
    assert_pass "[SPEC-4] ordinary prose is not a finding"
fi

# ─── [SPEC-5][guard] persist never changes the run's fate ───────────────────
# Persistence is advisory. A run that produced good work and could not reach the
# network still produced good work.
print_test_section "[SPEC-5][guard] persist_run always returns 0"

export ZBUILD_ARTIFACT_DIR="$TEST_TEMP_DIR/r5/artifacts"
mkdir -p "$ZBUILD_ARTIFACT_DIR"
printf 'clean\n' > "$ZBUILD_ARTIFACT_DIR/plan.json"

# No issue number — a --goal run. Nothing to persist, and not a failure.
_rc=0
( ZBUILD_ISSUE_NUMBER=0 ZBUILD_STATE_DIR="$TEST_TEMP_DIR/r5" persist_run persist "" ) >/dev/null 2>&1 || _rc=$?
assert_exit_code "[SPEC-5] a --goal run (no issue) returns 0" "0" "$_rc"
assert_file_exists "[SPEC-5] and still writes its result file" \
    "$ZBUILD_ARTIFACT_DIR/persist-output.json"

# A push refused (origin unreachable): still 0, and the result says fail.
_rc=0
# In a throwaway repo: persist_run snapshots into CWD, so an identity run made
# from the source checkout writes a state ref there (guarded by SPEC-6).
_R5="$(_mk_repo r5repo)"
git -C "$_R5" remote set-url origin "$TEST_TEMP_DIR/no-such-remote.git"
( cd "$_R5" && ZBUILD_ISSUE_NUMBER=$_ZB_ID4 ZBUILD_STATE_DIR="$TEST_TEMP_DIR/r5" persist_run persist "" ) >/dev/null 2>&1 || _rc=$?
assert_exit_code "[SPEC-5] a refused push still returns 0" "0" "$_rc"
assert_eq "[SPEC-5] and records fail, not pass (#2366)" "fail" \
    "$(jq -r '.outcome' "$ZBUILD_ARTIFACT_DIR/persist-output.json" 2>/dev/null)"
assert_eq "[SPEC-5] and records that nothing was pushed" "false" \
    "$(jq -r '.data.pushed' "$ZBUILD_ARTIFACT_DIR/persist-output.json" 2>/dev/null)"

# A credential in one artifact: that file is left out, the rest is pushed, and
# the result names it.
printf 'aws: AKIA%s\n' "ABCDEFGHIJKLMNOP" > "$ZBUILD_ARTIFACT_DIR/leak.txt"
_R6="$(_mk_repo r6repo)"; _rc=0; _EV6="$TEST_TEMP_DIR/ev6"; mkdir -p "$_EV6"
_persist6() { ( cd "$_R6" && ZBUILD_EVENTS_DIR="$_EV6" ZBUILD_EVENTS_JSONL="$_EV6/events.jsonl" \
    ZBUILD_ISSUE_NUMBER=$_ZB_ID4 ZBUILD_STATE_DIR="$TEST_TEMP_DIR/r5" persist_run persist "" ) >/dev/null 2>&1; }
_persist6 || _rc=$?
assert_eq "[left-out] a file holding a secret: 0, the rest pushed, the file named" "0|true|yes" \
    "$_rc|$(jq -r '.data.pushed' "$ZBUILD_ARTIFACT_DIR/persist-output.json" 2>/dev/null)|$([[ "$(jq -r '.reason' "$ZBUILD_ARTIFACT_DIR/persist-output.json" 2>/dev/null)" == *'artifacts/leak.txt (aws_access_key_id)'* ]] && echo yes || echo no)"
assert_eq "[left-out] origin's state branch does not hold the file" "no" \
    "$(git --git-dir="$TEST_TEMP_DIR/r6repo-remote.git" cat-file -e "refs/heads/zbuild/state/issue-$_ZB_ID4:artifacts/leak.txt" 2>/dev/null && echo yes || echo no)"
assert_contains "[left-out] the run's status names the file" \
    "$(rsc_render_body "$_EV6/events.jsonl" "$TEST_TEMP_DIR/r5" 2>/dev/null)" "artifacts/leak.txt (aws_access_key_id)"
# The next persist saves the file clean: the status names only what its push left out.
printf 'clean now\n' > "$ZBUILD_ARTIFACT_DIR/leak.txt"
_persist6
assert_eq "[left-out] a later persist that saves the file clears it from the status" "0" \
    "$(rsc_render_body "$_EV6/events.jsonl" "$TEST_TEMP_DIR/r5" 2>/dev/null | grep -c 'leak.txt' || true)"

# ─── [SPEC-2][change] data.identity_present=false for the no-identity path ────
# persist_run writes identity_present:false when there is no issue/goal identity
# and short-circuits before taking a snapshot. This field is new — at baseline
# _persist_write_result did not write it, so any assertion on it fails there.
print_test_section "[SPEC-2][change] data.identity_present=false when no identity"

_s2dir="$TEST_TEMP_DIR/s2"
mkdir -p "$_s2dir/artifacts"
printf 'clean\n' > "$_s2dir/artifacts/plan.json"
( ZBUILD_ISSUE_NUMBER=0 ZBUILD_ARTIFACT_DIR="$_s2dir/artifacts" \
  ZBUILD_STATE_DIR="$_s2dir" persist_run persist "" ) >/dev/null 2>&1 || true
# Guard: snapshot still shows skipped (existing invariant, no [SPEC-N] tag).
assert_eq "[data-snapshot-guard] no-identity run writes data.snapshot=skipped" \
    "skipped" \
    "$(jq -r '.data.snapshot // empty' "$_s2dir/artifacts/persist-output.json" 2>/dev/null)"
# Change: identity_present is a NEW field — absent at baseline (jq returns "null").
assert_eq "[SPEC-2] no-identity run writes data.identity_present=false in persist-output.json" \
    "false" \
    "$(jq -r '.data.identity_present | tostring' "$_s2dir/artifacts/persist-output.json" 2>/dev/null)"

# ─── [SPEC-3][change] data.identity_present=true for a run holding a credential
# The snapshot runs at step 1 of persist_run for identity runs, before the push
# leaves the credential's file out. Such a run is still an identity run, so
# identity_present must be true. This field is new — absent at baseline.
print_test_section "[SPEC-3][change] data.identity_present=true for identity run"

_s3dir="$TEST_TEMP_DIR/s3"
mkdir -p "$_s3dir/artifacts"
printf 'clean\n' > "$_s3dir/artifacts/plan.json"
printf 'aws: AKIA%s\n' "ABCDEFGHIJKLMNOP" > "$_s3dir/artifacts/leak.txt"
_S3REPO="$(_mk_repo s3repo)"
( cd "$_S3REPO" && ZBUILD_ISSUE_NUMBER=$_ZB_ID4 ZBUILD_ARTIFACT_DIR="$_s3dir/artifacts" \
  ZBUILD_STATE_DIR="$_s3dir" persist_run persist "" ) >/dev/null 2>&1 || true
# Guard: snapshot field still carries the outcome (existing invariant).
_snap3="$(jq -r '.data.snapshot // empty' "$_s3dir/artifacts/persist-output.json" 2>/dev/null)"
if [[ -n "$_snap3" && "$_snap3" != "skipped" && "$_snap3" != "null" ]]; then
    assert_pass "[data-snapshot-guard] persist with a credential writes non-null/non-skipped snapshot (got: $_snap3)"
else
    assert_fail "[data-snapshot-guard] persist with a credential must write data.snapshot from its snapshot" \
        "got: [${_snap3:-<empty>}]"
fi
# Change: identity_present is a NEW field — absent at baseline (jq returns "null").
assert_eq "[SPEC-3] persist with a credential writes data.identity_present=true in persist-output.json" \
    "true" \
    "$(jq -r '.data.identity_present | tostring' "$_s3dir/artifacts/persist-output.json" 2>/dev/null)"

# ─── [SPEC-7][change] the state branch carries persist's own result ─────────
# Every other stage's result file is in the state branch — hydrate, the gates,
# pr, teardown. persist's was in NEITHER branch: it was written AFTER the
# snapshot, so the snapshot could never contain it, and the work branch carries
# code only. The stage whose whole job is durability was the one stage with no
# durable record (measured on zbuild/state/issue-1836: 90 commits, 8 result
# files, no persist-output.json in any of them).
#
# A push cannot record its own outcome, so the branch copy carries
# data.pushed = null. The authoritative pushed value stays in the LOCAL file
# and the CI log. ADR-021 §7 amendment.
print_test_section "[SPEC-7][change] persist-output.json reaches the state branch"

_P7="$(_mk_repo p7)"
_P7_STATE="$TEST_TEMP_DIR/p7-state"
_seed_artifacts "$_P7_STATE"
( cd "$_P7" && ZBUILD_ISSUE_NUMBER=$_ZB_ID5 ZBUILD_ARTIFACT_DIR="$_P7_STATE/artifacts" \
    ZBUILD_STATE_DIR="$_P7_STATE" persist_run persist "" ) >/dev/null 2>&1 || true

_p7_branch="zbuild/state/issue-$_ZB_ID5"

# ONE commit, not two. The result file cannot be in the snapshot that describes
# it, so persist snapshots twice — but the second AMENDS the first rather than
# stacking on it. A second commit whose only delta is a status file is exactly
# the commit spam ADR-021 §7 rules out ("identical snapshots are no-ops").
_p7_commits="$( cd "$_P7" && git rev-list --count "$_p7_branch" 2>/dev/null || printf '0' )"
assert_eq "[SPEC-7] a persist run adds exactly ONE commit to the state branch" \
    "1" "$_p7_commits"
# grep -q inside an if: `grep -c` exits 1 on zero matches, which under
# `set -euo pipefail` aborts the whole file — and lint-grep-c bans the idiom.
if ( cd "$_P7" && git ls-tree -r --name-only "$_p7_branch" 2>/dev/null ) \
        | /usr/bin/grep -q 'artifacts/persist-output.json'; then
    assert_pass "[SPEC-7] the snapshot on the state branch contains persist-output.json"
else
    assert_fail "[SPEC-7] the state branch must carry persist-output.json" \
        "absent from $_p7_branch"
fi

# The branch copy is honest about what it cannot know.
_p7_pushed="$( cd "$_P7" && git show "${_p7_branch}:artifacts/persist-output.json" 2>/dev/null \
    | jq -r '.data.pushed | tostring' 2>/dev/null )"
assert_eq "[SPEC-7] and records pushed=null there — a push cannot describe itself" \
    "null" "$_p7_pushed"

# The LOCAL copy carries the authoritative outcome.
assert_eq "[SPEC-7] while the local copy records the real push outcome" "true" \
    "$(jq -r '.data.pushed | tostring' "$_P7_STATE/artifacts/persist-output.json" 2>/dev/null)"
assert_eq "[SPEC-7] and the local copy still reports its snapshot status" "saved" \
    "$(jq -r '.data.snapshot' "$_P7_STATE/artifacts/persist-output.json" 2>/dev/null)"

# ─── [amend-guard] amend must never discard an earlier boundary snapshot ────
# persist amends ONLY when its own snapshot created the tip. If that snapshot
# reports `unchanged` it created nothing, so the tip belongs to an earlier stage
# boundary — amending there would silently delete a legitimate commit. This is
# the failure mode that makes amend dangerous, so it is pinned directly.
print_test_section "[amend-guard] an earlier boundary commit survives persist"

_P8="$(_mk_repo p8)"
# No origin to reach: a push that saves moves the local branch to what origin
# holds, so the amend is judged on the local branch alone.
git -C "$_P8" remote set-url origin "$TEST_TEMP_DIR/no-such-remote.git"
_P8_STATE="$TEST_TEMP_DIR/p8-state"
_seed_artifacts "$_P8_STATE"
# A stage-boundary snapshot, taken by someone other than persist.
( cd "$_P8" && _artifact_persist_snapshot "$_P8_STATE" $_ZB_ID6 ) >/dev/null 2>&1
_p8_boundary="$( cd "$_P8" && git rev-parse refs/heads/zbuild/state/issue-$_ZB_ID6 )"

# persist now runs over the SAME artifacts, so its own snapshot is `unchanged`.
( cd "$_P8" && ZBUILD_ISSUE_NUMBER=$_ZB_ID6 ZBUILD_ARTIFACT_DIR="$_P8_STATE/artifacts" \
    ZBUILD_STATE_DIR="$_P8_STATE" persist_run persist "" ) >/dev/null 2>&1 || true

if ( cd "$_P8" && git merge-base --is-ancestor "$_p8_boundary" \
        refs/heads/zbuild/state/issue-$_ZB_ID6 ) 2>/dev/null; then
    assert_pass "[amend-guard] the earlier boundary commit is still an ancestor"
else
    assert_fail "[amend-guard] persist must not amend a commit it did not create" \
        "boundary $_p8_boundary was discarded"
fi
assert_eq "[amend-guard] and the result file still reached the branch" "1" \
    "$( cd "$_P8" && git ls-tree -r --name-only refs/heads/zbuild/state/issue-$_ZB_ID6 2>/dev/null \
        | /usr/bin/grep -q 'artifacts/persist-output.json' && echo 1 || echo 0 )"

# ─── [SPEC-6][guard] the suite leaves no state refs in the real checkout ─────
# Every persist_run above must run inside a throwaway repo. If one does not, the
# snapshot lands in this repository and a later push publishes it to origin.
print_test_section "[SPEC-6][guard] the suite writes no state refs into REPO_ROOT"

_REPO_STATE_REFS_AFTER="$(git -C "$REPO_ROOT" for-each-ref \
    --format='%(refname)' 'refs/heads/zbuild/state/*' 2>/dev/null | sort || true)"
_LEAKED="$(comm -13 <(printf '%s\n' "$_REPO_STATE_REFS_BEFORE") \
                    <(printf '%s\n' "$_REPO_STATE_REFS_AFTER") | tr '\n' ' ')"
_LEAKED="${_LEAKED#"${_LEAKED%%[![:space:]]*}"}"
_LEAKED="${_LEAKED%"${_LEAKED##*[![:space:]]}"}"
if [[ -z "$_LEAKED" ]]; then
    assert_pass "[SPEC-6] no zbuild/state ref was created in the real checkout"
else
    assert_fail "[SPEC-6] the suite leaked state refs into the real checkout" "$_LEAKED"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
