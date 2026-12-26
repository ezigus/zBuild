#!/usr/bin/env bash
# tests/unit/pr-handoff-test.sh — in CI the run's pr stage hands delivery to a
# job of its own, which carries it out with a token minted for it (#2652;
# ADR-057, ADR-021 §2).
#
# Why: a GitHub App token lasts one hour, the run that builds a change lasts up
# to 345 minutes and opens its PR at the end, and a PR opened with the job's own
# token starts none of the required checks.
#
# git runs for real (a temporary repository and a bare origin); gh is an outside
# service, a stand-in on PATH that records each call.
#
# HO1 [change] ZBUILD_PR_HANDOFF=1: pr records what it would deliver by the same
#              rules as before (merge only for a clean run the policy lets
#              merge), writes no pr-url.txt (no address yet), and calls neither gh pr
#              nor push; with its requires not met it refuses, recording nothing
# HO2 [change] ZBUILD_PR_DELIVER=open: the branch is pushed and the PR opened,
#              never merged, whatever this run's own policy
# HO3 [change] ZBUILD_PR_DELIVER=merge: the PR is opened and auto-merge asked
#              for, with no loop run in this run (a delivery run has none)
# HO4 [change] ZBUILD_PR_DELIVER set to anything else: pr refuses and says why;
#              origin's branch ahead of the run's tested commit: pr refuses
#              (it would deliver commits no loop of the run passed), and so when
#              origin's newer commit is not yet in this clone; origin behind
#              the tested commit (a rerun): pr delivers it; a delivered merge
#              is pinned to the tested commit (--match-head-commit); origin it
#              cannot read: pr refuses (it cannot tell); a PR opened on another
#              head than the tested commit (origin moved mid-delivery): a failure
# HO5 [change] neither set: pr delivers as it always has
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "pr hands delivery off in CI, and a delivery run carries it out (#2652)"
setup_test_env "pr-handoff"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl" ZBUILD_RUN_ID="pr-handoff-$$"
mkdir -p "$ZBUILD_EVENTS_DIR"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../plugins/tool/pr-delivery/plugin.sh
source "$REPO_ROOT/plugins/tool/pr-delivery/plugin.sh"

BIN="$TEST_TEMP_DIR/bin"; LOG="$TEST_TEMP_DIR/gh.log"; mkdir -p "$BIN"
cat > "$BIN/gh" <<'MOCK'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$PR_HANDOFF_LOG"
# The PR's head is what origin holds for the branch, unless a race is staged.
[[ "${1:-} ${2:-}" == "pr view" && "$*" == *headRefOid* && "${PR_HEAD_SHA:-}" == unreadable ]] && exit 1
[[ "${1:-} ${2:-}" == "pr view" && "$*" == *headRefOid* ]] && { [[ -n "${PR_HEAD_SHA:-}" ]] && echo "$PR_HEAD_SHA" || git -C "$PR_HANDOFF_ORIGIN" rev-parse "$ZBUILD_RUN_BRANCH" 2>/dev/null; exit 0; }
[[ "${1:-} ${2:-}" == "pr create" && -n "${PR_CREATE_SILENT:-}" ]] && exit 0
[[ "${1:-} ${2:-}" == "pr create" || "${1:-} ${2:-}" == "pr view" ]] && { echo "https://github.com/mock/repo/pull/2652"; exit 0; }
exit 0
MOCK
chmod +x "$BIN/gh"
export PR_HANDOFF_LOG="$LOG"
R="$(zb_test_repo handoff)"; ORIGIN="$TEST_TEMP_DIR/handoff-remote.git"; export PR_HANDOFF_ORIGIN="$ORIGIN"

_run() {   # <case> <policy> [VAR=value...] — one pr stage run on its own branch; prints outcome|reason|handoff
    local c="$1" policy="$2"; shift 2
    local d="$TEST_TEMP_DIR/run-$c" b="zbuild/issue-2652-$c"; mkdir -p "$d/artifacts"
    git -C "$R" checkout -q main && git -C "$R" checkout -q -B "$b" main
    printf 'work %s\n' "$c" > "$R/work-$c.txt"; git -C "$R" add -A; git -C "$R" commit -qm "work $c"
    printf '{"issue":2652,"branch":"%s"}\n' "$b" > "$d/pipeline-state.json"
    zb_test_stage_index "$d/si.json"
    : > "$LOG"
    ( cd "$R" || exit 1
      unset ZBUILD_STATE_FILE ZBUILD_PR_HANDOFF ZBUILD_PR_DELIVER ZBUILD_RUN_LOOPS_PASSED ZBUILD_STAGE_REQUIRES_MET
      local kv; for kv in "$@"; do export "${kv?}"; done
      export PATH="$BIN:$PATH" ZBUILD_STAGE_INPUTS="$d/si.json" ZBUILD_DRY_RUN=0 ZBUILD_REPO_ROOT="$R" \
          ZBUILD_RUN_BRANCH="$b" ZBUILD_BRANCH="$b"
      _TPL_MERGE_POLICY="$policy" _pr_stage_run_inner "$d/pipeline-state.json" ) >/dev/null 2> "$d/err"
    jq -r '"\(.outcome)|\(.reason)|\(.data.handoff // "")"' "$d/artifacts/pr-output.json" 2>/dev/null
}
_gh() { grep -cE "^gh pr $1" "$LOG" || true; }
_pushed() { [[ -n "$(git -C "$ORIGIN" for-each-ref "refs/heads/zbuild/issue-2652-$1")" ]] && echo yes || echo no; }
CLEAN=(ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED=yes)

print_test_section "HO1: in CI pr hands delivery off and pushes nothing"
_r="$(_run h-manual manual ZBUILD_PR_HANDOFF=1 "${CLEAN[@]}")"
assert_eq "[HO1] manual policy: the hand-off passes and says it will open" "pass|open" "$(cut -d'|' -f1,3 <<< "$_r")"
assert_contains "[HO1] ...in words" "$(cut -d'|' -f2 <<< "$_r")" "handed off"
assert_eq "[HO1] ...no gh pr call" "0" "$(_gh '(create|merge)')"
assert_eq "[HO1] ...and nothing pushed" "no" "$(_pushed h-manual)"
# No PR is open yet, so there is no address to write: pr-url.txt holds only a
# pull request's address (its standard, ADR-077 2026-12-07), and the stage's
# outputs pass the engine's check.
assert_eq "[HO1] ...and writes no pull request address, having none" "no" "$([[ -e "$TEST_TEMP_DIR/run-h-manual/artifacts/pr-url.txt" ]] && echo yes || echo no)"
source "$REPO_ROOT/core/plugin-registry/registry.sh" >/dev/null 2>&1
assert_eq "[HO1] ...and its outputs pass the engine's output check" "0" \
    "$(scan_plugin_outputs "$REPO_ROOT/plugins/tool/pr-delivery" "$TEST_TEMP_DIR/run-h-manual/pipeline-state.json" pr probe >/dev/null 2>&1; echo $?)"
_r="$(_run h-clean auto_unless_flagged ZBUILD_PR_HANDOFF=1 "${CLEAN[@]}")"
assert_eq "[HO1] a clean run under auto_unless_flagged hands off a merge" "pass|merge" "$(cut -d'|' -f1,3 <<< "$_r")"
_r="$(_run h-flagged auto_unless_flagged ZBUILD_PR_HANDOFF=1 ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED=no)"
assert_eq "[HO1] a run whose loops did not pass hands off an open, not a merge" "pass|open" "$(cut -d'|' -f1,3 <<< "$_r")"
_r="$(_run h-auto-flagged auto ZBUILD_PR_HANDOFF=1 ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED=no)"
assert_eq "[HO1] ...under policy auto too (the merge code would not merge it locally)" "pass|open" "$(cut -d'|' -f1,3 <<< "$_r")"
_r="$(_run h-unmet auto ZBUILD_PR_HANDOFF=1 ZBUILD_RUN_LOOPS_PASSED=yes)"
assert_eq "[HO1] requires not met: the hand-off refuses and records nothing" "fail|" "$(cut -d'|' -f1,3 <<< "$_r")"
assert_eq "[HO1] ...no gh pr call, nothing pushed" "0 no" "$(_gh '(create|merge)') $(_pushed h-unmet)"

# What pr requires not shown to pass: no hand-off; the reason names no stage,
# and the log names the setting to look at (ADR-067 §3).
_r="$(_run h-unmet-log manual ZBUILD_PR_HANDOFF=1)"
assert_eq "[#2873/RQ1] no hand-off when what pr requires was not shown to pass" "fail" "${_r%%|*}"
assert_contains "[#2873/RQ1] ...and the log names the template's requires: setting" "$(cat "$TEST_TEMP_DIR/run-h-unmet-log/err")" "requires:"

print_test_section "HO2–HO4: the delivery run carries out the hand-off"
_r="$(_run d-open auto ZBUILD_PR_DELIVER=open ZBUILD_STAGE_REQUIRES_MET=yes)"
assert_eq "[HO2] a handed-off open, under policy auto: the PR is opened" "pass" "${_r%%|*}"
assert_eq "[HO2] ...the branch pushed" "yes" "$(_pushed d-open)"
assert_eq "[HO2] ...by gh pr create, never merged" "1 0" "$(_gh create) $(_gh merge)"
_r="$(_run d-open-loops auto ZBUILD_PR_DELIVER=open ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED=yes)"
assert_eq "[HO2] ...the run's open decides, even where this run's loops say pass" "0" "$(_gh merge)"
_r="$(_run d-merge manual ZBUILD_PR_DELIVER=merge ZBUILD_STAGE_REQUIRES_MET=yes)"
assert_eq "[HO3] a handed-off merge, no loop run here: the branch pushed" "yes" "$(_pushed d-merge)"
assert_eq "[HO3] ...and auto-merge asked for" "1" "$(grep -cE '^gh pr merge .*--auto' "$LOG" || true)"
assert_eq "[HO3] ...pinned to the tested commit" "1" \
    "$(grep -cE "^gh pr merge .*--match-head-commit $(git -C "$R" rev-parse zbuild/issue-2652-d-merge)" "$LOG" || true)"
_r="$(_run d-bad manual ZBUILD_PR_DELIVER=1 ZBUILD_STAGE_REQUIRES_MET=yes)"
assert_eq "[HO4] an unknown hand-off: the delivery run refuses" "fail" "${_r%%|*}"
assert_contains "[HO4] ...and says why" "$(cut -d'|' -f2 <<< "$_r")" "no hand-off"
assert_eq "[HO4] ...no gh pr call, nothing pushed" "0 no" "$(_gh '(create|merge)') $(_pushed d-bad)"

# Origin already holds a commit after the run's tested one.
git -C "$R" checkout -q -B zbuild/issue-2652-d-ahead main
printf 'tested\n' > "$R/t.txt"; git -C "$R" add -A; git -C "$R" commit -qm tested
_tested="$(git -C "$R" rev-parse HEAD)"; printf 'untested\n' > "$R/u.txt"; git -C "$R" add -A; git -C "$R" commit -qm untested
git -C "$R" push -q origin zbuild/issue-2652-d-ahead; git -C "$R" reset -q --hard "$_tested"
_d="$TEST_TEMP_DIR/run-d-ahead"; mkdir -p "$_d/artifacts"; printf '{"issue":2652,"branch":"zbuild/issue-2652-d-ahead"}\n' > "$_d/pipeline-state.json"; zb_test_stage_index "$_d/si.json"; : > "$LOG"
( cd "$R" || exit 1; unset ZBUILD_STATE_FILE ZBUILD_RUN_LOOPS_PASSED
  export PATH="$BIN:$PATH" ZBUILD_STAGE_INPUTS="$_d/si.json" ZBUILD_DRY_RUN=0 ZBUILD_REPO_ROOT="$R" ZBUILD_PR_DELIVER=merge \
      ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_BRANCH=zbuild/issue-2652-d-ahead ZBUILD_BRANCH=zbuild/issue-2652-d-ahead
  _TPL_MERGE_POLICY=manual _pr_stage_run_inner "$_d/pipeline-state.json" ) >/dev/null 2>&1
_r="$(jq -r '"\(.outcome)|\(.reason)"' "$_d/artifacts/pr-output.json" 2>/dev/null)"
assert_eq "[HO4] origin's branch ahead of the tested commit: the delivery run refuses" "fail" "${_r%%|*}"
assert_contains "[HO4] ...and says why" "${_r#*|}" "not tested"
assert_eq "[HO4] ...with no gh pr call" "0" "$(_gh '(create|merge)')"

_deliver() {   # <branch> [route] — a delivery run (merge by default) on <branch> as it stands; prints outcome|reason
    local b="$1" route="${2:-merge}" d="$TEST_TEMP_DIR/run-${1##*/}-${2:-merge}"; mkdir -p "$d/artifacts"
    printf '{"issue":2652,"branch":"%s"}\n' "$b" > "$d/pipeline-state.json"; zb_test_stage_index "$d/si.json"; : > "$LOG"
    ( cd "$R" || exit 1; unset ZBUILD_STATE_FILE ZBUILD_RUN_LOOPS_PASSED
      export PATH="$BIN:$PATH" ZBUILD_STAGE_INPUTS="$d/si.json" ZBUILD_DRY_RUN=0 ZBUILD_REPO_ROOT="$R" ZBUILD_PR_DELIVER="$route" \
          ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_BRANCH="$b" ZBUILD_BRANCH="$b"
      _TPL_MERGE_POLICY=manual _pr_stage_run_inner "$d/pipeline-state.json" ) >/dev/null 2>&1
    jq -r '"\(.outcome)|\(.reason)"' "$d/artifacts/pr-output.json" 2>/dev/null
}
# Origin's newer commit pushed from another clone: this clone has never seen it.
C2="$TEST_TEMP_DIR/handoff-clone2"; git clone -q "$ORIGIN" "$C2" 2>/dev/null
git -C "$R" checkout -q -B zbuild/issue-2652-d-unseen main; printf 't\n' > "$R/t2.txt"; git -C "$R" add -A; git -C "$R" commit -qm tested
git -C "$R" push -q origin zbuild/issue-2652-d-unseen
( cd "$C2" && git config user.email t@t && git config user.name t && git fetch -q origin \
  && git checkout -q -b zbuild/issue-2652-d-unseen origin/zbuild/issue-2652-d-unseen && echo u > u && git add u && git commit -qm untested \
  && git push -q origin zbuild/issue-2652-d-unseen ) >/dev/null 2>&1
_r="$(_deliver zbuild/issue-2652-d-unseen)"
assert_eq "[HO4] origin ahead with a commit this clone has not seen: the delivery run refuses" "fail" "${_r%%|*}"
assert_eq "[HO4] ...with no gh pr call" "0" "$(_gh '(create|merge)')"
# Origin ahead, with a decoy ref whose name ends in the branch's, at the tested
# commit: ls-remote matches by the end of a name. One decoy sorts before the
# branch's ref and one after, so neither the first line nor the last is right.
git -C "$R" checkout -q -B zbuild/issue-2652-d-decoy main; printf 'd\n' > "$R/d.txt"; git -C "$R" add -A; git -C "$R" commit -qm tested
_dt="$(git -C "$R" rev-parse HEAD)"; printf 'u\n' > "$R/du.txt"; git -C "$R" add -A; git -C "$R" commit -qm untested
git -C "$R" push -q origin zbuild/issue-2652-d-decoy; git -C "$R" reset -q --hard "$_dt"
git -C "$R" push -q origin "$_dt:refs/heads/a/refs/heads/zbuild/issue-2652-d-decoy" "$_dt:refs/heads/zz/refs/heads/zbuild/issue-2652-d-decoy"
_r="$(_deliver zbuild/issue-2652-d-decoy)"
assert_eq "[HO4] origin ahead behind a decoy ref named like the branch: the delivery run refuses" "fail" "${_r%%|*}"
assert_contains "[HO4] ...as ahead (it read the branch's own ref)" "${_r#*|}" "is ahead of the commit the run tested"
assert_eq "[HO4] ...with no gh pr call" "0" "$(_gh '(create|merge)')"
# A rerun: origin holds an older delivery of the branch; the tested commit is newer.
git -C "$R" checkout -q -B zbuild/issue-2652-d-behind main; printf 'o\n' > "$R/o.txt"; git -C "$R" add -A; git -C "$R" commit -qm old
git -C "$R" push -q origin zbuild/issue-2652-d-behind; printf 'n\n' > "$R/n.txt"; git -C "$R" add -A; git -C "$R" commit -qm new
_r="$(_deliver zbuild/issue-2652-d-behind)"
assert_eq "[HO4] origin behind the tested commit (a rerun): the delivery run delivers it" "pass" "${_r%%|*}"
assert_eq "[HO4] ...origin now holds the tested commit" "$(git -C "$R" rev-parse zbuild/issue-2652-d-behind)" "$(git -C "$ORIGIN" rev-parse zbuild/issue-2652-d-behind 2>/dev/null)"

# Origin it cannot read: the delivery run cannot tell whether origin is ahead.
git -C "$R" checkout -q -B zbuild/issue-2652-d-blind main; printf 'b\n' > "$R/b.txt"; git -C "$R" add -A; git -C "$R" commit -qm blind
git -C "$R" push -q origin zbuild/issue-2652-d-blind; git -C "$R" remote set-url origin "$TEST_TEMP_DIR/nowhere.git"
_r="$(_deliver zbuild/issue-2652-d-blind)"; git -C "$R" remote set-url origin "$ORIGIN"
assert_eq "[HO4] origin cannot be read: the delivery run refuses" "fail" "${_r%%|*}"
assert_contains "[HO4] ...saying it could not tell" "${_r#*|}" "could not tell"
assert_contains "[HO4] ...and its summary says origin could not be read, not that it holds untested commits" "$(cat "$TEST_TEMP_DIR/run-issue-2652-d-blind-merge/artifacts/pr-delivery-summary.md" 2>/dev/null)" "could not read origin"
assert_eq "[HO4] ...with no gh pr call" "0" "$(_gh '(create|merge)')"
# The PR opened, but on a head origin moved to during delivery.
git -C "$R" checkout -q -B zbuild/issue-2652-d-moved main; printf 'm\n' > "$R/m.txt"; git -C "$R" add -A; git -C "$R" commit -qm moved
_r="$(PR_HEAD_SHA=0123456789abcdef0123456789abcdef01234567 _deliver zbuild/issue-2652-d-moved open)"
assert_eq "[HO4] an opened PR's head is not the tested commit: a failure" "fail" "${_r%%|*}"
assert_contains "[HO4] ...saying so" "${_r#*|}" "not the commit the run tested"
_r="$(PR_HEAD_SHA=unreadable _deliver zbuild/issue-2652-d-moved open)"
assert_eq "[HO4] the opened PR's head cannot be read: a failure" "fail" "${_r%%|*}"
assert_contains "[HO4] ...saying it could not read it, not that origin moved" "${_r#*|}" "could not read the PR's head"
# The branch to deliver is not here (origin has it): there is no tested commit to deliver.
git -C "$R" push -q origin main:refs/heads/zbuild/issue-2652-d-absent
for _rt in open merge; do
    _r="$(_deliver zbuild/issue-2652-d-absent "$_rt")"
    assert_eq "[HO4] no such branch here ($_rt): the delivery run refuses" "fail" "${_r%%|*}"
    assert_contains "[HO4] ...saying the branch is not here ($_rt)" "${_r#*|}" "is not here"
    assert_eq "[HO4] ...with no gh pr call ($_rt)" "0" "$(_gh '(create|merge)')"
done
_r="$(PR_CREATE_SILENT=1 _deliver zbuild/issue-2652-d-moved open)"
assert_eq "[HO4] the opened PR reported no URL: a failure" "fail" "${_r%%|*}"
assert_contains "[HO4] ...saying it could not read its head" "${_r#*|}" "could not read the PR's head"
_r="$(PR_HEAD_SHA=0123456789abcdef0123456789abcdef01234567 _deliver zbuild/issue-2652-d-moved merge)"
assert_eq "[HO4] a merge's head is GitHub's to check (the pinned commit): no second check" "0" "$(grep -c '^gh pr view .*headRefOid' "$LOG" || true)"

print_test_section "HO5: a local run delivers as before"
_r="$(_run local manual "${CLEAN[@]}")"
assert_eq "[HO5] no flag: pr opens the PR itself" "pass" "${_r%%|*}"
assert_eq "[HO5] ...pushed, by gh pr create" "yes 1" "$(_pushed local) $(_gh create)"
assert_eq "[HO5] ...and records no hand-off" "" "$(cut -d'|' -f3 <<< "$_r")"

cleanup_test_env
print_test_results
