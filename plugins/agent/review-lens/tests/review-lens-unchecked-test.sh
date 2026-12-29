#!/usr/bin/env bash
# Tests: a lens finding that cannot be checked costs only itself (#2598 R2,
# ADR-069, ADR-067 §6). #2532 run 45231040380: red-team's 8 findings were all
# dropped, and the run stopped, for one finding whose quote was not in its file.
#
#   U1 [change]: a finding whose quote is not found is asked about again (#2679:
#                the whole reply, naming that quote); still not found, the other
#                findings are kept, the lens fails, and its record says why it
#                could not be checked
#   U2 [change]: a finding the re-ask corrects joins the others: none unchecked
#   U3 [change]: an unchecked finding the check could not judge never passes
#                the lens, even when it is low and the others would pass it
#   U4 [guard] : an answer with no usable finding at all, twice, is unusable
#   (U5 retired, #2679: the record take asks for the whole reply again, so a
#    re-ask answered with one block is the whole answer; there is no merge.)
#   U6 [change]: an unchecked fix: issue finding is judged by its check like
#                any other, never misconfigured
#   U7 [guard] : a lens whose template lists no fail_on never fails, unchecked
#                or not
#   U8 [change]: (audit D7, rewritten) the knock-down check is shown an
#                unchecked finding, to judge it
#   U9 [change]: (audit D7, rewritten in D-3) an unchecked finding the check
#                confirms with no quote is overturned: a claim with no evidence
#                does not stand
#   U11 [change]: (ADR-068 §6) a check whose reply cannot be used, asked
#                again, makes the lens unusable, as every stage's check call
#                maps it, with a stage.call_failed event
#   U10 [change]: (D-3, audit D7) an unchecked finding is never a note before
#                the check judges it: low, with the check's reply unusable, it
#                stays a finding and the lens is unusable; confirmed with a whole line it is
#                checked and, low, becomes a note below the bar
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a lens finding that cannot be checked costs only itself (#2598)"
setup_test_env "review-lens-unchecked"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../../../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh"
zb_test_lens_jobs u1 u2 u3 u4 u5 u6 u7 u8 u10 u11

_RQ="$TEST_TEMP_DIR/calls"
export ZB_TEST_LENS_CHECK_REPLY="$TEST_TEMP_DIR/check"   # the check's answer
# The check confirms each finding it is shown unless a section writes its answer
# (the shared stub): one kept unchecked, confirmed with no quote, is overturned.
: > "$ZB_TEST_LENS_CHECK_REPLY"
_reset() { rm -rf "$_RQ"; mkdir -p "$_RQ"; printf '0' > "$_RQ/n"; local i=0 r; for r in "$@"; do i=$((i + 1)); printf '%s' "$r" > "$_RQ/r$i"; done; }
_calls() { cat "$_RQ/n"; }
# shellcheck disable=SC2329  # invoked by the sourced plugin
route_to_model() { if [[ "$2" == *"Your job: for each finding marked answer this under Records, try to show that it cannot happen"* ]]; then printf '%s' "$2" >> "$_RQ/check-prompts"; fi
    zb_test_lens_check_answer "$2" && return 0
    local n; n=$(( $(cat "$_RQ/n") + 1 )); printf '%s' "$n" > "$_RQ/n"; printf '%s' "$2" > "$_RQ/prompt-$n.txt"
    cat "$_RQ/r$n" 2>/dev/null
}
R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/core"; printf 'one line\ntwo line\nthree line\n' > "$R/core/x.sh"
export ZBUILD_REPO_ROOT="$R"
artifact_dir="$TEST_TEMP_DIR/artifacts"; mkdir -p "$artifact_dir"
scope="$TEST_TEMP_DIR/scope.md"; printf '+ core/\n' > "$scope"
evidence="$artifact_dir/diff.patch"; printf 'diff --git a/core/x.sh b/core/x.sh\n+one line\n' > "$evidence"
CH="$(zb_test_change_record "$artifact_dir" core/x.sh)"
_f() {  # <severity> <quote> <message> — a finding record under the lens's prefix ($P)
    local c="${3^^}"; c="${c//[^A-Z]/}"; c="${c:0:4}"; while (( ${#c} < 3 )); do c+=X; done
    # A blank line before each block: $( ) keeps no trailing one.
    printf '\n\n%s%s: open — %s — ACCEPTED IF: it is fixed\ntype: finding\nseverity: %s\ncategory: logic\nintroduced: true\ntrigger: a normal run\nfix: change\noutcome: no run is harmed by it\nquote: core/x.sh | %s' "$P" "$c" "$3" "$1" "$2"
}
P=""
_px() { _rl_prefix_v P "$1"; }
FAIL_ON="medium high critical"
_run() { : > "$ZBUILD_EVENTS_JSONL"
    ( cd "$R" && export ZBUILD_CURRENT_STAGE="lens-$1" "_TPL_STAGE_FAIL_ON_lens_${1//-/_}=$FAIL_ON" &&
        zb_test_index_dir "$artifact_dir"
        ZBUILD_ARTIFACT_DIR="$artifact_dir" zb_test_dispatch_blocks "lens-$1" "${artifact_dir%/artifacts}" intake build
        _review_lens_run_inner "$1" "$scope" "$evidence" "$artifact_dir/lens-$1-output.json" "$artifact_dir" ) >/dev/null 2>&1; }
_msgs() { jq -r '[.records[] | select(.kind == "finding") | .text | split(" — ")[0]] | join(",")' "$artifact_dir/lens-$1-output.json" 2>/dev/null; }
_unc() { jq -r "$2" "$artifact_dir/lens-$1-output.json" 2>/dev/null; }

print_test_section "U1: one finding still not found"
_px u1
_reset "$(_f medium 'one line' first)$(_f medium 'not in the file' second)$(_f medium 'three line' third)" \
       "$(_f medium 'one line' first)$(_f medium 'still not in it' second)$(_f medium 'three line' third)"
_run u1
assert_eq "[U1] the lens was asked twice" "2" "$(_calls)"
assert_contains "[U1] the re-ask names the finding whose quote is not there" "$(cat "$_RQ/prompt-2.txt" 2>/dev/null)" "${P}SECO's quote"
assert_eq "[U1] the lens fails" "fail" "$(jq -r '.outcome' "$artifact_dir/lens-u1-output.json" 2>/dev/null)"
assert_eq "[U1] the other findings are kept, with the one that could not be checked" "first,second,third" "$(_msgs u1)"
assert_eq "[U1] ...which is marked unchecked" "1" "$(_unc u1 '[.records[] | select(.fields.unchecked)] | length')"
assert_contains "[U1] ...saying why" "$(_unc u1 '[.records[] | select(.text | startswith("second"))][0].fields.unchecked // ""')" "not"

print_test_section "U2: the re-ask corrects it"
_px u2
_reset "$(_f low 'one line' first)$(_f low 'not in the file' second)" \
       "$(_f low 'one line' first)$(_f low 'two line' second)"
_run u2
assert_eq "[U2] both findings" "first,second" "$(_msgs u2)"
assert_eq "[U2] none unchecked" "0" "$(_unc u2 '[.records[] | select(.fields.unchecked)] | length')"
assert_eq "[U2] low findings: the lens passes" "pass" "$(jq -r '.outcome' "$artifact_dir/lens-u2-output.json" 2>/dev/null)"

print_test_section "U3: a low unchecked finding fails the lens"
_px u3
_reset "$(_f low 'one line' first)$(_f low 'nowhere' second)" \
       "$(_f low 'one line' first)$(_f low 'nowhere either' second)"
printf 'not an answer\n' > "$ZB_TEST_LENS_CHECK_REPLY"; ZBUILD_STAGE_TRY=1 _run u3; : > "$ZB_TEST_LENS_CHECK_REPLY"
# Decision: a failed check call maps the same way — a low unchecked finding the check could not judge never passes the lens: it is unusable.
assert_eq "[U3] a low unchecked finding the check could not judge: the lens does not pass (unusable)" "unusable" "$(jq -r '.outcome' "$artifact_dir/lens-u3-output.json" 2>/dev/null)"
# Finding nothing, it states its status on the change it sees (#2737: owed).
_u9="$(_unc u3 '[.records[] | select(.fields.unchecked)][0].id')"
_u9o="$(_unc u3 '[.records[] | select(.kind == "finding" and (.fields.unchecked | not))][0].id')"
_reset "$CH: holds — nothing found against it"
printf '%s: confirmed — it can happen\n\n%s: confirmed — it can happen\n' "$_u9o" "$_u9" > "$ZB_TEST_LENS_CHECK_REPLY"
ZBUILD_STAGE_TRY=2 _run u3; : > "$ZB_TEST_LENS_CHECK_REPLY"
assert_eq "[U9] confirmed with no quote: overturned, and the lens passes" "pass|overturned" \
    "$(jq -r '.outcome' "$artifact_dir/lens-u3-output.json" 2>/dev/null)|$(_unc u3 "[.records[] | select(.id == \"$_u9\")][0].state")"

print_test_section "U10: not a note before the check judges it"
_px u10
_reset "$(_f low 'one line' first)$(_f low 'nowhere' lowone)" "$(_f low 'one line' first)$(_f low 'nowhere either' lowone)"
printf 'not an answer\n' > "$ZB_TEST_LENS_CHECK_REPLY"; ZBUILD_STAGE_TRY=1 _run u10; : > "$ZB_TEST_LENS_CHECK_REPLY"
# Decision: a failed check call maps the same way — the check's reply unusable, the lens is unusable.
assert_eq "[U10] low and unchecked, the check's reply unusable: a finding, and the lens is unusable" "unusable|finding" \
    "$(jq -r '.outcome' "$artifact_dir/lens-u10-output.json" 2>/dev/null)|$(_unc u10 '[.records[] | select(.fields.unchecked)][0].fields.type')"
_u10="$(_unc u10 '[.records[] | select(.fields.unchecked)][0].id')"
_u10o="$(_unc u10 '[.records[] | select(.kind == "finding" and (.fields.unchecked | not))][0].id')"
_reset "$CH: holds — nothing found against it"
printf '%s: confirmed — it can happen\n\n%s: confirmed — it can happen\nquote: core/x.sh | two line\n' "$_u10o" "$_u10" > "$ZB_TEST_LENS_CHECK_REPLY"
ZBUILD_STAGE_TRY=2 _run u10; : > "$ZB_TEST_LENS_CHECK_REPLY"
assert_eq "[U10] confirmed with a whole line: checked, a note below the bar, the lens passes" "pass|note|below the bar|" \
    "$(jq -r '.outcome' "$artifact_dir/lens-u10-output.json" 2>/dev/null)|$(_unc u10 "[.records[] | select(.id == \"$_u10\")][0] | \"\(.fields.type)|\(.fields.reason)|\(.fields.unchecked // \"\")\"")"

print_test_section "U4: nothing usable"
_reset "not an answer" "still not one"
_run u4
assert_eq "[U4] unusable" "unusable" "$(jq -r '.outcome' "$artifact_dir/lens-u4-output.json" 2>/dev/null)"

print_test_section "U11: a check whose reply cannot be used (ADR-068 §6)"
_px u11
_reset "$(_f medium 'one line' first)"
printf 'not an answer\n' > "$ZB_TEST_LENS_CHECK_REPLY"; _run u11; : > "$ZB_TEST_LENS_CHECK_REPLY"
assert_eq "[U11] the check's reply unusable, asked again: the lens is unusable, as every stage's check maps it" "unusable|unusable" \
    "$(jq -r '.outcome' "$artifact_dir/lens-u11-output.json" 2>/dev/null)|$(jq -r 'select(.type == "stage.call_failed") | .data.disposition' "$ZBUILD_EVENTS_JSONL" 2>/dev/null)"

print_test_section "U6: an unchecked fix: issue finding"
_fi() { _f low "$1" "$2" | sed 's/^fix: change$/fix: issue-text/; s/^introduced: true$/introduced: false/'; }
_px u6
_reset "$(_f low 'one line' first)$(_fi 'nowhere' second)" "$(_f low 'one line' first)$(_fi 'nowhere again' second)"
_run u6
# Decision: a failed check call maps the same way — its check judges it like any other: confirmed with no quote, overturned.
assert_eq "[U6] judged by its check like any other, never misconfigured" "pass" "$(jq -r '.outcome' "$artifact_dir/lens-u6-output.json" 2>/dev/null)"

print_test_section "U7: no fail_on"
FAIL_ON=""
_px u7
_reset "$(_f low 'one line' first)$(_f low 'nowhere' second)" "$(_f low 'one line' first)$(_f low 'nowhere again' second)"
_run u7
assert_eq "[U7] the lens never fails" "pass" "$(jq -r '.outcome' "$artifact_dir/lens-u7-output.json" 2>/dev/null)"
FAIL_ON="medium high critical"

print_test_section "U8: the check"
rm -f "$_RQ/check-prompts"
_px u8
_reset "$(_f medium 'one line' first)$(_f medium 'nowhere' UNCHECKED-ONE)" "$(_f medium 'one line' first)$(_f medium 'nowhere again' UNCHECKED-ONE)"
_run u8
assert_contains "[U8] setup: the check ran" "$(cat "$_RQ/check-prompts" 2>/dev/null)" "first"
_cp="$(cat "$_RQ/check-prompts" 2>/dev/null)"
assert_contains "[U8] ...and was shown the unchecked finding (audit D7)" "$_cp" "UNCHECKED-ONE"
assert_contains "[U8] the unchecked finding is still in the result" "$(_msgs u8)" "UNCHECKED-ONE"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
