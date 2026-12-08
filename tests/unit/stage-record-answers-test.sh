#!/usr/bin/env bash
# tests/unit/stage-record-answers-test.sh — the findings other stages raise that
# are a stage's to answer (zb_stage_routed_v; #2677, ADR-077, ADR-068 §6).
#
# (SA1–SA6 retired, #2678: a stage answers records through its take, a not mine
#  naming its kinds — test-author-reply-form-test.sh, build-reply-form-test.sh,
#  design-records-test.sh DR6; zb_stage_answer_ops_v, which read the old answer
#  lines, is gone.)
# (J1–J5 and J7 retired, #2679: the answers bridge they checked is gone —
#  issue-acceptance and the lenses keep their findings as records, routed like
#  every other stage's; record-call-take-test.sh C5.)
# J6 [change] one records file that cannot be read hides no other stage's
#             finding, and is named on stderr
# J8 [change] (ADR-065) records files that hold no finding are read with no jq
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage's answers to findings of stages that keep no records yet (#2678)"
setup_test_env "stage-record-answers"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1

# ── J6 ──────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
K="$TEST_TEMP_DIR/k"; mkdir -p "$K"; _kf=""
zb_rec_new_v _kf "$K/review-records.json" review finding RVSRE "no event on failure" '{"kinds":["change"],"about":["BU0001-1"]}'
printf '{"schema":2,' > "$K/zbroken-records.json"
_ki="" _ko=""; _kfs=()
zb_stage_routed_v _ki _kfs "$K" build "change" BU _ko 2> "$TEST_TEMP_DIR/k.err"
assert_eq "[J6] one records file that cannot be read hides no other stage's finding" "$_kf|$_kf" "$_ki|$_ko"
assert_contains "[J6] ...and it is named" "$(cat "$TEST_TEMP_DIR/k.err")" "zbroken-records.json"

# ── J8 ───────────────────────────────────────────────────────────────────────
L8="$TEST_TEMP_DIR/l8"; mkdir -p "$L8"; _l8=""
zb_rec_new_v _l8 "$L8/design-records.json" design design-part DSPART "a part" '{"type":"decision"}'
: > "$TEST_TEMP_DIR/jqn"
_r8="$( jq() { printf x >> "$TEST_TEMP_DIR/jqn"; command jq "$@"; }
    _i8="" _o8=""; _f8=(); zb_stage_routed_v _i8 _f8 "$L8" build "change" BU _o8; printf '%s|%s' "$_i8" "$_o8" )"
assert_eq "[J8] records files that hold no finding: none routed, no jq" "||0" "$_r8|$(wc -c < "$TEST_TEMP_DIR/jqn" | tr -d ' ')"

print_test_results
exit $((FAIL > 0))
