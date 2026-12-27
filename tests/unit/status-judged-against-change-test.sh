#!/usr/bin/env bash
# tests/unit/status-judged-against-change-test.sh — a status given by a stage
# that sees the change stands only while the branch has no new commit
# (ADR-077 §5).
#
# Why: a requirement's holds counted until the requirement itself changed, so
# after build committed new code the requirement no longer needed judging, by
# the record rules, while the code it was judged against had changed.
#
# JC1 [change] the branch's commit is read from the repository with no process:
#     the commit git names, in a checkout and in a linked worktree; a new commit
#     changes it, a file the run writes outside the branch does not
# JC9 [change] no repository root named (worktrees off), the commit is read from
#     the checkout the run is in, so a commit still voids a status (ADR-077 §5)
# JC10 [change] refs stored as a reftable: the commit is still read
# JC2 [change] a status given at one commit still stands at that commit
# JC3 [change] a stage that sees the change (issue-acceptance): a new commit
#     voids its status on a requirement; it is owed again
# JC4 [change] a stage that does not see the change (design) keeps its status
#     across a commit
# JC7 [change] a stage that sees the change (lens-scope) has its status on any
#     kind voided by a commit; with no commit known, a status stands
# JC8 [change] the test stage's own holds, written by its own writer, are
#     voided by a commit too
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/branch-commit.sh
source "$REPO_ROOT/scripts/lib/branch-commit.sh" 2>/dev/null || true
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
print_test_header "a status judged against the change stands only at its commit (ADR-077 §5)"
setup_test_env "status-judged-against-change"
load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1
unset ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_KINDS 2>/dev/null || true
export ZBUILD_RUN_ID="run-jc" ZBUILD_STAGE_TRY=1
MKS="$REPO_ROOT/config/stages"
T="$(cd "$TEST_TEMP_DIR" && pwd)"

# ── JC1 ──────────────────────────────────────────────────────────────────────
R="$(setup_git_temp_repo jc1)"
_c=""; zb_branch_commit_v _c "$R" 2>/dev/null
assert_eq "[JC1] the branch's commit, read from the repository" "$(git -C "$R" rev-parse HEAD)" "$_c"
git -C "$R" worktree add -q -b wt "$T/jc1-wt" >/dev/null 2>&1
printf 'x\n' > "$T/jc1-wt/x.txt"; git -C "$T/jc1-wt" add x.txt; git -C "$T/jc1-wt" commit -q -m x
_w=""; zb_branch_commit_v _w "$T/jc1-wt" 2>/dev/null
assert_eq "[JC1] ...in a linked worktree, its own branch's" "$(git -C "$T/jc1-wt" rev-parse HEAD)" "$_w"
git -C "$T/jc1-wt" pack-refs --all >/dev/null 2>&1
_p=""; zb_branch_commit_v _p "$T/jc1-wt" 2>/dev/null
assert_eq "[JC1] ...its ref packed" "$(git -C "$T/jc1-wt" rev-parse HEAD)" "$_p"
mkdir -p "$T/jc1-wt/.claude-artifacts"; printf '{}\n' > "$T/jc1-wt/.claude-artifacts/out.json"
_a=""; zb_branch_commit_v _a "$T/jc1-wt" 2>/dev/null
assert_eq "[JC1] a file the run writes, not committed, leaves it as it was" "$_p" "$_a"
if [[ -n "$_w" && "$_w" != "$_c" ]]; then assert_pass "[JC1] a new commit changes it"
else assert_fail "[JC1] a new commit changes it" "$_c → $_w"; fi
# Worktrees off, no repository root named: the run's own checkout, where it runs.
mkdir -p "$T/jc1-wt/sub"
_e="$(cd "$T/jc1-wt/sub" && unset ZBUILD_REPO_ROOT && zb_branch_commit_export && printf '%s' "$ZBUILD_BRANCH_COMMIT")"
assert_eq "[JC9] no repository root named: the commit of the checkout it runs in" "$_p" "$_e"
# Refs stored as a reftable: no ref file, no packed-refs; the commit still read.
if git init -q --ref-format=reftable "$T/jc10" >/dev/null 2>&1; then
    git -C "$T/jc10" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one >/dev/null 2>&1
    _q=""; zb_branch_commit_v _q "$T/jc10" 2>/dev/null
    assert_eq "[JC10] refs stored as a reftable: the commit is still read" "$(git -C "$T/jc10" rev-parse HEAD)" "$_q"
else assert_pass "[JC10] refs stored as a reftable (this git keeps none)"; fi

# ── JC2 / JC3 / JC4 / JC7 ───────────────────────────────────────────────────
# Each status is given through the stage's own message (zb_stage_msg_v), as its
# take makes it, at a commit; what the stage owes is read at another.
L="$T/l/artifacts"; mkdir -p "$L"
_r=""; zb_rec_new_v _r "$L/intake-output.json" intake requirement RQFLAG "a flag --keep keeps the scratch folder" '{}' >/dev/null
_d=""; zb_rec_new_v _d "$L/design-output.json" design design-part DSSTEP "add the flag" >/dev/null
zb_test_index_dir "$L"
_hold() {   # <stage> <id> <commit> — the stage's holds on every record it owes, given at the commit
    local _m="" _f=() _ops="" _pr="" _px="" _l _rep=""
    while IFS= read -r _l; do [[ "$_l" =~ ^id_prefix:[[:space:]]*\"?([A-Z]{2}) ]] && _px="${BASH_REMATCH[1]}"; done < "$MKS/$1.yaml"
    ZBUILD_BRANCH_COMMIT="$3" zb_stage_msg_v _m _f "$1" "$MKS/$1.yaml" "$L/$1-output.json" "$2" || return 1
    _rep="$(jq -r '((.owes // []) + (.due // [])) | unique[] | "\(.): holds — as it stands"' <<< "$_m")"
    ZBUILD_BRANCH_COMMIT="$3" zb_rec_reply_ops_v _ops _pr "$L/$1-output.json" "$_m" "{\"by\":\"$1\",\"prefix\":\"$_px\",\"creates\":[\"finding\"]}" "$_rep" || { echo "REPLY: $_pr" >&2; return 1; }
    ZBUILD_BRANCH_COMMIT="$3" zb_rec_apply "$L/$1-output.json" "$1" "$_ops" >/dev/null
}
_due() {    # <stage> <id> <commit> — "owed" when the stage owes its status on the record at the commit
    local _m="" _f=()
    ZBUILD_BRANCH_COMMIT="$3" zb_stage_msg_v _m _f "$1" "$MKS/$1.yaml" "$L/$1-output.json" "$2" || { printf 'msg failed'; return; }
    jq -r --arg id "$2" 'if ((.due // []) | index($id)) != null then "owed" else "" end' <<< "$_m"
}
C1=c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1 C2=c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2
assert_eq "[JC2] [setup] issue-acceptance owes its status on the requirement" "owed" "$(_due issue-acceptance "$_r" "$C1")"
_hold issue-acceptance "$_r" "$C1" || assert_fail "[setup] issue-acceptance holds" "${_ZB_ABOUT_WHY:-}"; zb_test_index_dir "$L"
assert_eq "[JC2] a status given at a commit still stands at it: not owed" "" "$(_due issue-acceptance "$_r" "$C1")"
assert_eq "[JC3] a stage that sees the change: a new commit voids its status" "owed" "$(_due issue-acceptance "$_r" "$C2")"
assert_eq "[JC4] [setup] design owes its status on the requirement" "owed" "$(_due design "$_r" "$C1")"
_hold design "$_r" "$C1" || assert_fail "[setup] design holds" "${_ZB_ABOUT_WHY:-}"; zb_test_index_dir "$L"
assert_eq "[JC4] a stage that does not see the change keeps its status across a commit" "" "$(_due design "$_r" "$C2")"
assert_eq "[JC7] [setup] lens-scope owes its status on the design part" "owed" "$(_due lens-scope "$_d" "$C1")"
_hold lens-scope "$_d" "$C1" || assert_fail "[setup] lens-scope holds" "${_ZB_ABOUT_WHY:-}"; zb_test_index_dir "$L"
assert_eq "[JC7] [setup] its status stands at its commit" "" "$(_due lens-scope "$_d" "$C1")"
assert_eq "[JC7] a stage that sees the change: its status on any kind is voided by a commit" "owed" "$(_due lens-scope "$_d" "$C2")"
assert_eq "[JC7] no commit known: a status stands" "" "$(_due lens-scope "$_d" "")"

# ── JC8 ──────────────────────────────────────────────────────────────────────
# The test stage writes its own holds on each change once the suite ran whole
# and passed, by its own writer, at C1: a commit voids them.
(
    # shellcheck source=../../plugins/tool/test/plugin.sh
    source "$REPO_ROOT/plugins/tool/test/plugin.sh"
    # shellcheck source=../lib/record-fixtures.sh
    source "$REPO_ROOT/tests/lib/record-fixtures.sh"
    _TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
    _c="$(zb_test_change_record "$L" core/flag.sh)"; zb_test_index_dir "$L"
    export ZBUILD_BRANCH_COMMIT="$C1"
    _test_write_result "$L/test-output.json" pass exited 0 1 0 "out" true "cmd" "" full >/dev/null 2>&1
    _test_records_write test "$L" "$L/test-output.json" >/dev/null 2>&1; zb_test_index_dir "$L"
    printf '%s|%s|%s\n' "$(jq -r --arg c "$_c" '[.answers[]? | select(.id == $c) | .state] | last // ""' "$L/test-output.json")" \
        "$(_due test "$_c" "$C1")" "$(_due test "$_c" "$C2")"
) > "$T/jc8.out" 2>/dev/null
IFS='|' read -r _h8 _a8 _b8 < "$T/jc8.out"
assert_eq "[JC8] [setup] the test stage holds the change, by its own writer" "holds" "$_h8"
assert_eq "[JC8] [setup] its holds stands at its commit" "" "$_a8"
assert_eq "[JC8] the test stage's own holds is voided by a commit" "owed" "$_b8"

cleanup_test_env
print_test_results
