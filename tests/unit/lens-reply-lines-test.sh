#!/usr/bin/env bash
# tests/unit/lens-reply-lines-test.sh — a lens answers in plain lines, like every
# other judge; nothing in its answer is escaped (#2598 R1, ADR-038, ADR-072 §3).
#
# #2532 run 45231040380: a lens's JSON quote of `printf '… macos ;;\n' > …` had
# to be written `\\n`; the lens wrote `\n`, JSON read it as a line break, the
# quote was not in the file twice, and the run stopped.
#
# Since #2679 a lens answers in the record form every stage answers in, read
# by the one parser (scripts/lib/record-reply.sh): what each field holds is
# read as written, nothing escaped.
#
# L1 [change] a quote holding `\n` is read as written and found in its file:
#             the finding is checked, not marked unchecked
# (L2–L10 retired, #2679: the lens's own line reader is gone; the record
#  parser's fields, marks and wrapped lines are record-reply's and record-
#  rules' tests, and the lens's charter is review-lens-records LR1.)
# [#2640/SPEC-3] an answer to a carried question, in the block form the lens is
#                asked for (its record line, its quote: under it), is read as
#                the other checks read it; a stray field says which line it is
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a lens answers in the record form, read as written (#2598, #2679)"
setup_test_env "lens-reply-lines"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" 2>/dev/null
set +e
zb_test_lens_jobs rl

R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/tests"
cat > "$R/tests/guard.sh" <<'EOF'
printf '    Darwin)  ZBUILD_PLATFORM=macos ;;\n' > "$_zbp_inject"
echo "second line"
EOF
export ZBUILD_REPO_ROOT="$R"
A="$TEST_TEMP_DIR/art"; mkdir -p "$A"
printf 'diff --git a/tests/guard.sh b/tests/guard.sh\n+echo "second line"\n' > "$A/diff.patch"
zb_test_issue_output "$A" "Guard the platform line. The host is the target." >/dev/null
out="$A/lens-rl.json"; rec="$A/lens-rl-records.json"
PX=""; _rl_prefix_v PX rl
_RQ="$TEST_TEMP_DIR/calls"
_reset() { rm -rf "$_RQ"; mkdir -p "$_RQ"; printf '0' > "$_RQ/n"; local r; for r in "$@"; do printf '%s\n' "$r"; done > "$_RQ/replies"; }
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_RUN_ID=rl ZBUILD_STAGE_TRY=1
mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
_rq_reply() { zb_test_lens_check_answer "$1" && return 0
    local n; n=$(( $(cat "$_RQ/n") + 1 )); printf '%s' "$n" > "$_RQ/n"; printf '%s' "$1" > "$_RQ/prompt-$n.txt"
    printf '%b' "$(sed -n "${n}p" "$_RQ/replies")"; }
# The model, at the router's own wrapper (ADR-012).
# shellcheck disable=SC2329  # invoked by the router
_route_call_claude() { _ROUTE_RESPONSE="$(_rq_reply "$2")"; }
_lens() { ZBUILD_CURRENT_STAGE=review_lenses _TPL_STAGE_FAIL_ON_review_lenses="medium high critical" \
    _review_lens_run_inner rl "" "$A/diff.patch" "$out" "$A" >/dev/null 2>&1; }
_calls() { cat "$_RQ/n"; }

print_test_section "L1: a quote holding \\n"
_reset "${PX}GRD: open — the guard misses a two-line form — ACCEPTED IF: a guard catches the two-line form\\ntype: finding\\nseverity: medium\\ncategory: coverage\\nintroduced: true\\ntrigger: a later change writes the value on one line\\nkinds: test\\nquote: tests/guard.sh | printf '    Darwin)  ZBUILD_PLATFORM=macos ;;\\\\n' > \"\$_zbp_inject\""
_lens
assert_eq "[L1] the quote is kept as written, its \\n two characters" \
    "tests/guard.sh | printf '    Darwin)  ZBUILD_PLATFORM=macos ;;\\n' > \"\$_zbp_inject\"" "$(jq -r '.records[0].fields.quote' "$rec" 2>/dev/null)"
assert_eq "[L1] ...and found in its file: the finding is checked" "" "$(jq -r '.records[0].fields.unchecked // ""' "$rec" 2>/dev/null)"
assert_eq "[L1] ...on the first answer" "1" "$(_calls)"

print_test_section "#2640: a carried question answered in the block form"
rm -f "$A"/lens-rl*.json
_reset "${PX}HOST: open — the machine or the target; ASSUMED: the target — ACCEPTED IF: the issue says which\\ntype: question\\nquote: Guard the platform line"
_lens
_reset "${PX}HOST-1: open — answered: the issue names the target\\nquote: The host is the target"
_lens
assert_eq "[#2640/SPEC-3] a block-form answer to a carried question is read as the other checks read it: closed" "closed|1" \
    "$(jq -r '[.records[] | select(.fields.type == "question")][0].state' "$rec" 2>/dev/null)|$(_calls)"
_reset "severity: medium\\n\\n${PX}LATE: open — a finding after a stray field — ACCEPTED IF: x" "LOOP_COMPLETE"
_lens
assert_contains "[#2640/SPEC-3] a stray field is no answer, and the problem names its line" "$(cat "$_RQ/prompt-2.txt" 2>/dev/null)" "line 1: a field line under no record"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
