#!/usr/bin/env bash
# Tests: a lens whose reply cannot be used is asked again at once, told what was
# wrong and shown its reply (ADR-067 §5, amended). On #1760 the correctness
# lens's reply held five findings and broke on one unescaped quote; nothing
# asked it again, and its findings were lost.
#
#   L1 [change]: a reply not in the asked form (#2679: the record form) is
#                asked again once; the second prompt names the form and carries
#                the first reply; the lens's records are built from the second
#                reply
#   L2 [change]: a reply still unusable after the second ask makes the lens
#                unusable, and its result and summary say what was wrong
#   L3 [change]: a reply of prose is asked again, naming the form
#   L4 [guard] : a failed model call (time limit, turns, provider) is not asked
#                again — a lens that does not finish stops the run (ADR-069)
#   (L5 retired, #2679: the lens keeps its records, not a file of its replies —
#    the reply output is gone, decided with the user.)
#   L6 [guard] : a signal that lands after a call ends is not followed by a
#                second ask: the lens is interrupted (review on #2434)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "plugin: review-lens — a reply that cannot be used is asked again (ADR-067 §5)"
setup_test_env "plugin-review-lens-reask"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../../../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh"
# #2548: the made-up lenses below each get a job text.
zb_test_lens_jobs l1 l2 l3 l4 l5 l6

# Each call's prompt is kept as prompt-<n>.txt; the reply is the next line of
# $_RL_REPLIES (a file counter survives the plugin's subshells).
_RQ_DIR="$TEST_TEMP_DIR/calls"
_rl_reset() { rm -rf "$_RQ_DIR"; mkdir -p "$_RQ_DIR"; printf '0' > "$_RQ_DIR/n"; printf '%s\n' "$@" > "$_RQ_DIR/replies"; }
_rl_calls() { cat "$_RQ_DIR/n"; }
# shellcheck disable=SC2329  # invoked by the sourced plugin
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    local n; n=$(( $(cat "$_RQ_DIR/n") + 1 )); printf '%s' "$n" > "$_RQ_DIR/n"
    printf '%s' "$2" > "$_RQ_DIR/prompt-$n.txt"
    local r; r="$(sed -n "${n}p" "$_RQ_DIR/replies")"
    [[ "$r" == RC=* ]] && return "${r#RC=}"
    zb_test_lens_lines "$r" "$2"
}

artifact_dir="$TEST_TEMP_DIR/artifacts"
mkdir -p "$artifact_dir"
scope_manifest="$TEST_TEMP_DIR/scope-manifest.md"; printf '+ core/\n' > "$scope_manifest"
evidence="$artifact_dir/diff.patch"
zb_test_change_record "$artifact_dir" core/x.sh core/a.sh > /dev/null
printf 'diff --git a/core/x.sh b/core/x.sh\n+ new line\n' > "$evidence"

# A reply in the lens's old form, not the record form (one line: replies are a line each).
BAD='SEVERITY: high FINDING the message "until" is wrong'
GOOD='{"score":6,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"new line","file":"core/x.sh","severity":"low","message":"the message \"until\" is wrong","introduced":true}]}'

# ─── L1 ──────────────────────────────────────────────────────────────────────
_rl_reset "$BAD" "$GOOD"
out="$artifact_dir/lens-l1-output.json"
_review_lens_run_inner "l1" "$scope_manifest" "$evidence" "$out" "$artifact_dir" >/dev/null 2>&1
assert_eq "L1: the lens was asked twice" "2" "$(_rl_calls)"
_p2="$(cat "$_RQ_DIR/prompt-2.txt" 2>/dev/null)"
assert_contains "L1: the second ask says the reply is not in the asked form" "$_p2" "a field line under no record"
assert_contains "L1: the second ask names the form" "$_p2" "A record line, a field line (<field>: <value>) and a \"| \" line are the only lines"
assert_contains "L1: the second ask carries the first reply" "$_p2" "$BAD"
assert_eq "L1: the result is built from the second reply" "pass" "$(jq -r '.outcome // empty' "$out" 2>/dev/null)"
assert_eq "L1: the second reply's finding is kept" "1" "$(jq -r '[.records[] | select(.kind == "finding")] | length' "$out" 2>/dev/null)"

# ─── L2 ──────────────────────────────────────────────────────────────────────
_rl_reset "$BAD" "$BAD"
out="$artifact_dir/lens-l2-output.json"
_review_lens_run_inner "l2" "$scope_manifest" "$evidence" "$out" "$artifact_dir" >/dev/null 2>&1
assert_eq "L2: the lens was asked twice, no more" "2" "$(_rl_calls)"
assert_eq "L2: still unusable, the lens is unusable" "unusable" "$(jq -r '.outcome // empty' "$out" 2>/dev/null)"
assert_contains "L2: its result says what was wrong" "$(jq -r '.reason // empty' "$out" 2>/dev/null)" "a field line under no record"
assert_contains "L2: its summary says what was wrong" "$(cat "$artifact_dir/lens-l2-summary.md" 2>/dev/null)" "a field line under no record"

# ─── L3 ──────────────────────────────────────────────────────────────────────
_rl_reset 'The change looks fine to me.' "$GOOD"
out="$artifact_dir/lens-l3-output.json"
_review_lens_run_inner "l3" "$scope_manifest" "$evidence" "$out" "$artifact_dir" >/dev/null 2>&1
assert_eq "L3: a reply of prose is asked again" "2" "$(_rl_calls)"
assert_contains "L3: the second ask says a sentence of its own is left out, and where a record's words go (#2778)" "$(cat "$_RQ_DIR/prompt-2.txt" 2>/dev/null)" "a sentence of your own: leave it out. A record's words go on its line"
# Prose never reads as a clean review.
assert_eq "L3: the result is built from the second reply" "1" "$(jq -r '[.records[] | select(.kind == "finding")] | length' "$out" 2>/dev/null)"

# ─── L4 ──────────────────────────────────────────────────────────────────────
_rl_reset "RC=124" "$GOOD"
out="$artifact_dir/lens-l4-output.json"
_review_lens_run_inner "l4" "$scope_manifest" "$evidence" "$out" "$artifact_dir" >/dev/null 2>&1
assert_eq "L4: a failed call is not asked again" "1" "$(_rl_calls)"
assert_eq "L4: the lens did not finish" "timed_out" "$(jq -r '.outcome // empty' "$out" 2>/dev/null)"

# ─── L6 ──────────────────────────────────────────────────────────────────────
# A real child process: the trap must fire in the shell running the lens. The
# signal is sent while the call runs; bash runs the trap once the call returns
# (with a reply that cannot be used), before the loop decides to ask again.
_l6="$TEST_TEMP_DIR/l6.sh"; _l6n="$TEST_TEMP_DIR/l6-n"; printf '0' > "$_l6n"
cat > "$_l6" <<'L6'
set -uo pipefail
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/core/plugin-registry/registry.sh"
source "$PLUGIN_DIR/plugin.sh"
_RL_LENSES_DIR="$L6_JOBS"
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf '%s' "$(( $(cat "$L6N") + 1 ))" > "$L6N"
    kill -TERM $$
    printf '%s' 'not json at all'
}
_review_lens_run_inner l6 "$L6_SCOPE" "$L6_EVIDENCE" "$L6_ART/lens-l6-output.json" "$L6_ART" >/dev/null 2>&1
printf '%s' "$?"
L6
_l6rc="$(REPO_ROOT="$REPO_ROOT" PLUGIN_DIR="$PLUGIN_DIR" L6N="$_l6n" L6_JOBS="$_RL_LENSES_DIR" L6_SCOPE="$scope_manifest" \
    L6_EVIDENCE="$evidence" L6_ART="$artifact_dir" bash "$_l6" 2>/dev/null)"
assert_eq "L6: the lens is not asked again after a signal" "1" "$(cat "$_l6n")"
assert_eq "L6: the lens is interrupted" "interrupted" "$(jq -r '.outcome // empty' "$artifact_dir/lens-l6-output.json" 2>/dev/null)"
assert_eq "L6: the stage exits 1, its word in the result (audit C1, ADR-054; it was 130)" "1" "$_l6rc"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
