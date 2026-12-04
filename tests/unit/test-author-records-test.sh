#!/usr/bin/env bash
# tests/unit/test-author-records-test.sh — test-author keeps what it raises and
# its answers to other stages' records in its own records file (#2677, ADR-077;
# decided with the user 2026-12-04).
#
# Why: test-author's findings were a list in its result and two routed files
# (design, code). A list cannot say a finding was fixed, and "not mine" needed
# a file per receiver. Now each finding is a record test-author alone closes,
# and "done" and "not mine" alike are answers on the record they answer.
#
# TR1 [change] each finding of its own is a record naming who fixes it (fix:
#              test, or design for a SPEC no test can prove)
# TR2 [change] a try whose checks ran to the end closes each of its records it
#              did not find again, keeps the id of one it found again, and
#              reopens a closed one found again
# TR3 [change] a try that ended before its checks ran (a report that ended the
#              round, a cut-off call) closes none
# TR4 [change] its answer to another stage's record is kept in its own file:
#              done (or wrong) answered, not mine not-mine naming who fixes it
#              when it says (code, design); the answer's text is whole
# TR5 [change] an answer to an id no records file holds (a stage not moved
#              yet), or to one of its own records, is not written there
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "test-author keeps its findings and answers as records (#2677)"
setup_test_env "test-author-records"
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"

ART="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ART"
R="$ART/test-author-records.json"
export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
_rec() { jq -r --arg t "$1" '[.records[] | select(.text == $t)][0] | "\(.id)|\(.state)|\(.fields.fix | join(","))"' "$R"; }

# ── TR1 ──────────────────────────────────────────────────────────────────────
_TA_REC_LINES=("test"$'\x1f'"SPEC-1: the assertion checks the exit code, not the message" \
               "design"$'\x1f'"SPEC-2 cannot be proven by any test: no output names the lock")
_ta_records_write "$ART" all
assert_eq "[TR1] its finding about a test is a record it fixes itself" "TAFND-1|open|test" "$(_rec "SPEC-1: the assertion checks the exit code, not the message")"
assert_eq "[TR1] ...one only design can fix names design" "TAFND-2|open|design" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"

# ── TR2 ──────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=2
_TA_REC_LINES=("test"$'\x1f'"SPEC-1: the assertion checks the exit code, not the message")
_ta_records_write "$ART" all
assert_eq "[TR2] one found again keeps its id" "TAFND-1|open|test" "$(_rec "SPEC-1: the assertion checks the exit code, not the message")"
assert_eq "[TR2] one not found again on a try whose checks ran is closed" "TAFND-2|closed|design" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"
export ZBUILD_STAGE_TRY=3
_TA_REC_LINES=("design"$'\x1f'"SPEC-2 cannot be proven by any test: no output names the lock")
_ta_records_write "$ART" all
assert_eq "[TR2] a closed one found again is reopened under its id" "TAFND-2|open|design" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"
assert_eq "[TR2] ...and the one fixed is closed" "TAFND-1|closed|test" "$(_rec "SPEC-1: the assertion checks the exit code, not the message")"

# ── TR3 ──────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=4
_TA_REC_LINES=("design"$'\x1f'"SPEC-3 already met by the code from before this change")
_ta_records_write "$ART" add
assert_eq "[TR3] a try that ended before its checks ran adds what it found" "TAFND-3|open|design" "$(_rec "SPEC-3 already met by the code from before this change")"
assert_eq "[TR3] ...and closes none" "TAFND-2|open|design" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"
_TA_REC_LINES=()
_ta_records_write "$ART" none
assert_eq "[TR3] a cut-off try changes none of its records" "TAFND-3|open|design" "$(_rec "SPEC-3 already met by the code from before this change")"

# ── TR4 ──────────────────────────────────────────────────────────────────────
# test's records, by test's own writer: one failing check.
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
_test_write_result "$ART/test-results.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/lock-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"LOCK-1","detail":"held"},{"check":"LOCK-2","detail":"held"},{"check":"LOCK-3","detail":"held"}]}]' >/dev/null 2>&1
_test_records_write test "$ART" "$ART/test-results.json"
_id1="$(jq -r '.records[] | select(.fields.check == "LOCK-1") | .id' "$ART/test-records.json")"
_id2="$(jq -r '.records[] | select(.fields.check == "LOCK-2") | .id' "$ART/test-records.json")"
_id3="$(jq -r '.records[] | select(.fields.check == "LOCK-3") | .id' "$ART/test-records.json")"
_TA_ANSWERS=("$_id1: done — the assertion now waits for the release" \
             "$_id2: not mine — the code must change: lib/lock.sh: the lock is never released" \
             "$_id3: not mine — the design must change: SPEC-4 names no release" \
             "RLREDTEAM-4: not mine — the code must change: lib/x.sh: no guard" \
             "TAFND-3: wrong — the requirement is met only by new code")
_TA_REC_LINES=()
_ta_records_write "$ART" none
_ans() { jq -r --arg i "$1" '[.answers[] | select(.id == $i)][-1] | "\(.state)|\(.fix // "")|\(.text)"' "$R"; }
assert_eq "[TR4] done is kept as an answer on test's record, its text whole" "answered||done — the assertion now waits for the release" "$(_ans "$_id1")"
assert_eq "[TR4] not mine naming the code is not-mine for the code" "not-mine|code|not mine — the code must change: lib/lock.sh: the lock is never released" "$(_ans "$_id2")"
assert_eq "[TR4] not mine naming the design is not-mine for the design" "not-mine|design|not mine — the design must change: SPEC-4 names no release" "$(_ans "$_id3")"

# ── TR5 ──────────────────────────────────────────────────────────────────────
assert_eq "[TR5] an answer to a finding no records file holds is not written there" "0" "$(jq '[.answers[] | select(.id == "RLREDTEAM-4")] | length' "$R")"
assert_eq "[TR5] ...nor one to its own record" "0" "$(jq '[.answers[] | select(.id == "TAFND-3")] | length' "$R")"

print_test_results
exit $((FAIL > 0))
