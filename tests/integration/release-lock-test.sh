#!/usr/bin/env bash
# tests/integration/release-lock-test.sh — #1602: two releases never run at once,
# and release.sh never reads a failed issue lookup as zero. The lock is never
# written by hand: a second release is started while a real first one is inside a
# GitHub call.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./release-flow-test.sh
source "$SCRIPT_DIR/release-flow-test.sh"

print_test_header "release lock, release queue and issue lookup (#1602)"
# The sandbox path reaches what the steps print, so it must not read as the
# name the refusals are searched for.
setup_test_env "rel-mutex"
# The offline GitHub stands in for an Ubuntu runner: its Python YAML, Bash 5,
# flock and timeout in /usr/bin.
skip_unless_platform linux

hook_out() { cat "$SIM_DIR/hook.out" 2>/dev/null || true; }
hook_rc() { cat "$SIM_DIR/hook.rc" 2>/dev/null || echo "never-ran"; }
names_lock() { grep -qiE 'release[ -]lock' <<<"$(hook_out)"; }
lock_check() {
    local label="$1"
    shift
    if "$@"; then
        assert_pass "$label"
    else
        assert_fail "$label" "hook: $(hook_out) / $(sim_why)"
    fi
}

# ── DSHRUN-1 ──
# Given: a weekly release job, caught while it opens its PR
sim_new
sim_set '.hooks.pr_create=["hand","--ship","--yes"]'
# When: someone runs release.sh --ship meanwhile
sim_run dispatch
# Then
lock_check "[#1602/DSHRUN-1] the hand-run --ship exits nonzero" test "$(hook_rc)" != "0" -a "$(hook_rc)" != "never-ran"
lock_check "[#1602/DSHRUN-1] its error names the release lock" names_lock
assert_eq "[#1602/DSHRUN-1] only the weekly job pushed a branch and opened a PR" "1 1" \
    "$(sim_branch_pushes) $(sim_gh_count pr create)"

# ── DSHFRC-1 ──
# Given: another release running
sim_new
sim_set '.hooks.pr_create=["hand","--force"]'
# When
sim_run dispatch
# Then
lock_check "[#1602/DSHFRC-1] the hand-run --force exits nonzero" test "$(hook_rc)" != "0" -a "$(hook_rc)" != "never-ran"
lock_check "[#1602/DSHFRC-1] its error names the release lock" names_lock
assert_eq "[#1602/DSHFRC-1] no tag is pushed and no release created" "0 0" \
    "$(sim_new_tags) $(sim_gh_count release create)"

# ── DSWHLD-1 ──
# Given: a hand-run release, caught while it creates its GitHub release
sim_new
sim_set '.hooks.release_create=["run","dispatch"]'
# When: the Open Release PR job runs meanwhile
sim_hand --force
# Then
lock_check "[#1602/DSWHLD-1] the job fails" grep -q '^conclusion=failure' <<<"$(hook_out)"
lock_check "[#1602/DSWHLD-1] with an error naming the release lock" \
    grep -qiE 'release[ -]lock' <<<"$(sim_refusal)"
assert_eq "[#1602/DSWHLD-1] it pushes no branch and opens no PR" "0 0" \
    "$(sim_branch_pushes) $(sim_gh_count pr create)"
assert_eq "[#1602/DSWHLD-1] the hand-run release's lock is still in place" "1" \
    "$(cat "$SIM_DIR/hook.locks" 2>/dev/null || echo 0)"

# ── DSPHLD-1 ──
# Given: a merged Release PR, and a hand-run release caught mid-publish
sim_new
sim_run dispatch
sim_person_merges 100 || true
sim_set '.hooks.release_create=["run","merged","100"]'
: >"$SIM_DIR/calls.jsonl"
# When: the Publish job is reached meanwhile
sim_hand --force
# Then
lock_check "[#1602/DSPHLD-1] the Publish job fails" grep -q '^conclusion=failure' <<<"$(hook_out)"
lock_check "[#1602/DSPHLD-1] with an error naming the release lock" \
    grep -qiE 'release[ -]lock' <<<"$(sim_refusal)"
assert_eq "[#1602/DSPHLD-1] the Publish job pushes no tag and creates no release" "0 0" \
    "$(sim_count '.kind=="push" and .job=="publish"') $(sim_count '.kind=="gh" and .job=="publish" and .args[0]=="release" and .args[1]=="create"')"

# ── DSGIVE-1 ──
# Given: no release running
sim_new
sim_set '.fail_release_create=true'
# When: a hand-run publish fails at creating the GitHub release
sim_hand --force
# Then
assert_eq "[#1602/DSGIVE-1] the lock was held while the publish ran" "1" \
    "$(jq -r 'select(.kind=="gh" and .args[0]=="release" and .args[1]=="create") | .locks' "$SIM_DIR/calls.jsonl")"
assert_eq "[#1602/DSGIVE-1] the lock was held while the tag was pushed" "1" \
    "$(jq -rs '[.[] | select(.kind=="push" and ([.args[] | select(test("^(refs/tags/)?v[0-9]"))] | length > 0)) | .locks] | unique | join(" ")' "$SIM_DIR/calls.jsonl")"
assert_eq "[#1602/DSGIVE-1] the publish failed and the lock is gone after it" "failed 0" \
    "$([[ $SIM_RC -ne 0 ]] && echo failed || echo passed) $(sim_get '.refs | length')"

# ── DSWGIV-1 ──
# Given: a job that will fail while preparing
sim_new
echo 2 >"$SIM_DIR/lint_fail"
# When
sim_run dispatch
# Then
assert_eq "[#1602/DSWGIV-1] the lock was held while the job prepared" "1" \
    "$(sed -n 2p "$SIM_DIR/lint.locks" 2>/dev/null)"
assert_eq "[#1602/DSWGIV-1] the job failed and the lock is gone after it" "failure 0" \
    "$(sim_conclusion) $(sim_get '.refs | length')"

# ── DSSHPL-1 ──
# Given: no release running
sim_new
sim_set '.fail_merge=true'
# When: release.sh --ship fails at merging its PR
sim_hand --ship --yes
# Then
assert_eq "[#1602/DSSHPL-1] the lock was held while the branch was pushed" "1" \
    "$(jq -r 'select(.kind=="push" and ([.args[] | select(contains("release/"))] | length > 0)) | .locks' "$SIM_DIR/calls.jsonl")"
assert_eq "[#1602/DSSHPL-1] the lock was held while the PR was opened" "1" \
    "$(jq -r 'select(.kind=="gh" and .args[0]=="pr" and .args[1]=="create") | .locks' "$SIM_DIR/calls.jsonl")"
assert_eq "[#1602/DSSHPL-1] the lock was still held at the merge that fails" "1" \
    "$(jq -rs '[.[] | select(.kind=="gh" and .args[0]=="pr" and .args[1]=="merge") | .locks] | unique | join(" ")' "$SIM_DIR/calls.jsonl")"
assert_eq "[#1602/DSSHPL-1] it failed and the lock is gone after it" "failed 0" \
    "$([[ $SIM_RC -ne 0 ]] && echo failed || echo passed) $(sim_get '.refs | length')"

# ── DSCNT-1 ──
# Given
sim_new
sim_set '.issues_fail=true'
# When
sim_hand --dry-run --skip-if-no-issues
# Then
lock_check "[#1602/DSCNT-1] a failed lookup exits nonzero" test "$SIM_RC" -ne 0
lock_check "[#1602/DSCNT-1] and reports an indeterminate issue count" grep -qi 'indeterminate issue count' <<<"$SIM_OUT"

# ── DSPCNT-1 ──
# Given
sim_new
sim_set '.issues_fail=true'
# When: release.sh publishes a merged release
sim_hand --force
# Then
lock_check "[#1602/DSPCNT-1] the publish exits nonzero" test "$SIM_RC" -ne 0
lock_check "[#1602/DSPCNT-1] and reports an indeterminate issue count" grep -qi 'indeterminate issue count' <<<"$SIM_OUT"
assert_eq "[#1602/DSPCNT-1] no tag is pushed and no release created" "0 0" \
    "$(sim_new_tags) $(sim_gh_count release create)"

# ── DSVERS-1 ──
# Given: the last release is 1.0.0.0 and no issue has closed since
sim_new
sim_set '.issues=[]'
# When
sim_hand --dry-run --patch
# Then
assert_eq "[#1602/DSVERS-1] the next patch release is 1.0.1.0" "1.0.1.0" \
    "$(sed -n 's/^planned version: *//p' <<<"$SIM_OUT")"

# ── DSQOPN-1 / DSQPUB-1 ──
# GitHub orders jobs itself, so what is checked is the queue the workflows declare.
# Given
_queues="$(python3 -I - "$REPO_ROOT/.github/workflows" <<'EOF'
import sys, yaml
rel, sched = (yaml.safe_load(open(sys.argv[1] + "/" + n)) for n in ("release.yml", "zbuild-release-scheduled.yml"))
def queue(job):
    c = job.get("concurrency", rel.get("concurrency"))
    if not isinstance(c, dict):
        c = {"group": c} if c else {}
    return c
o, p = queue(rel["jobs"]["open-release-pr"]), queue(rel["jobs"]["publish"])
held = [x.get("concurrency") for x in [sched, *sched["jobs"].values()]]
held = [h.get("group") if isinstance(h, dict) else h for h in held if h]
fixed = bool(o.get("group")) and "${{" not in o["group"]
print("open_queued=%s" % fixed)
print("open_cancels=%s" % bool(o.get("cancel-in-progress", False)))
print("caller_holds=%s" % (o.get("group") in held))
print("publish_same=%s" % (fixed and p.get("group") == o.get("group")))
print("publish_cancels=%s" % bool(p.get("cancel-in-progress", False)))
print("waiting_kept=%s" % (p.get("queue") == "max" and o.get("queue") == "max"))
EOF
)"
# When
q() { sed -n "s/^$1=//p" <<<"$_queues"; }
# Then
assert_eq "[#1602/DSQOPN-1] Open Release PR waits in one fixed group, however started" "True" "$(q open_queued)"
assert_eq "[#1602/DSQOPN-1] the running job is not cancelled" "False" "$(q open_cancels)"
assert_eq "[#1602/DSQOPN-1] the weekly caller does not hold the group its called job waits for" "False" "$(q caller_holds)"
assert_eq "[#1602/DSQPUB-1] Publish waits in the same group as the other release jobs" "True" "$(q publish_same)"
assert_eq "[#1602/DSQPUB-1] Publish cancels no running job" "False" "$(q publish_cancels)"
assert_eq "[#1602/DSQPUB-1] a waiting Publish is not dropped by a later release" "True" "$(q waiting_kept)"

# ── DSGIVE-1: giving the lock back ──
# Given: GitHub refuses to delete the release lock
sim_new
sim_set '.fail_ref_delete=true'
: >"$SIM_DIR/calls.jsonl"
# When
sim_run dispatch
# Then
assert_eq "[#1602/DSGIVE-1] a lock that could not be given back fails the run" "failure" "$(sim_conclusion)"
lock_check "[#1602/DSGIVE-1] its error names the release lock" grep -qiE 'release[ -]lock' <<<"$(sim_refusal)"

# Cleanup
unset SIM_DIR
cleanup_test_env
print_test_results
exit $((FAIL > 0))
