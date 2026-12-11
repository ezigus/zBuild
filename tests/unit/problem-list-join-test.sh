#!/usr/bin/env bash
# tests/unit/problem-list-join-test.sh — a check's list of problems reaches the
# model as written (#2598 R4, ADR-072 §3).
#
# #2532 run 45231040380: the red-team lens quoted `… macos ;;\n' > …`. Its
# check joined the problems with `;` and then put a space after every `;` —
# inside the quote too — so the re-ask showed it `; ;`. Eight checks did this.
#
# J1 [change] the shared join puts "; " between problems and leaves each one
#             exactly as written (`;;`, `a;b`)
# J2 [change] no check joins its problems by rewriting every `;`
# J3 [change] a lens's re-ask shows a quote's `;;` as the lens wrote it
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a check's problems reach the model as written (#2598)"
setup_test_env "problem-list-join"
# shellcheck source=../../scripts/lib/judge-quotes.sh
source "$REPO_ROOT/scripts/lib/judge-quotes.sh"

print_test_section "J1: the shared join"
_items=("finding 3's quote is not in a.sh: macos ;;" "a;b holds" "plain")
_out=""; judge_problems_join_v _out _items
assert_eq "[J1] each problem as written, \"; \" between" "finding 3's quote is not in a.sh: macos ;;; a;b holds; plain" "$_out"
_one=("only ;; one"); judge_problems_join_v _out _one
assert_eq "[J1] one problem is itself" "only ;; one" "$_out"
_none=(); judge_problems_join_v _out _none
assert_eq "[J1] no problems is empty" "" "$_out"

print_test_section "J2: no check rewrites every ;"
_hits="$(/usr/bin/grep -rnF '//;/; }' "$REPO_ROOT/core" "$REPO_ROOT/scripts" "$REPO_ROOT/plugins" --include='*.sh' 2>/dev/null || true)"
assert_eq "[J2] no '\${x//;/; }' anywhere in the engine" "" "$_hits"

print_test_section "J3: a lens's problem keeps a quote's ;;"
# #2679: the lens answers in the record form; the re-ask is its next prompt.
(
    # shellcheck source=../../core/plugin-registry/registry.sh
    source "$REPO_ROOT/core/plugin-registry/registry.sh"
    # shellcheck source=../../plugins/agent/review-lens/plugin.sh
    source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" 2>/dev/null
    R="$TEST_TEMP_DIR/repo"; mkdir -p "$R"; printf 'case x in a) : ;; esac\n' > "$R/a.sh"
    export ZBUILD_REPO_ROOT="$R"; ART="$TEST_TEMP_DIR/j3"; mkdir -p "$ART"
    printf '%s\n' 'diff --git a/a.sh b/a.sh' '+case x in a) : ;; esac' > "$ART/diff.patch"
    zb_test_change_record "$ART" > /dev/null
    printf 'scope: all\n' > "$TEST_TEMP_DIR/j3-scope.md"
    _N="$TEST_TEMP_DIR/j3-n"; printf 0 > "$_N"
    export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/j3-events" ZBUILD_RUN_ID=j3 ZBUILD_STAGE_TRY=1
    mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    _j3_reply() { zb_test_lens_check_answer "$1" && return 0
        local n; n=$(( $(cat "$_N") + 1 )); printf '%s' "$n" > "$_N"; printf '%s' "$1" > "$TEST_TEMP_DIR/j3-p.$n"
        zb_test_lens_lines '{"findings":[{"accepted_if":"a","trigger":"t","file":"a.sh","severity":"low","message":"m","introduced":true,"quote":"case y in b) : ;; esac"}]}' "$1"; }
    # The model, at the router's own wrapper (ADR-012).
    _route_call_claude() { _ROUTE_RESPONSE="$(_j3_reply "$2")"; }
    ZBUILD_CURRENT_STAGE=review_lenses ZBUILD_REVIEW_LENS_ID=red-team \
        _review_lens_run_inner red-team "$TEST_TEMP_DIR/j3-scope.md" "$ART/diff.patch" "$ART/lens-red-team.json" "$ART" >/dev/null 2>&1 || true
) >/dev/null 2>&1
_q="$(cat "$TEST_TEMP_DIR/j3-p.2" 2>/dev/null)"
assert_contains "[J3] the re-ask shows the quote's ;; as written" "$_q" "b) : ;; esac"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
