#!/usr/bin/env bash
# tests/unit/run-outcome-by-records-test.sh — the run succeeds when every
# record is done, and otherwise fails listing what is open and which stage
# each waits on (audit C1, ADR-077; decided with the user 2026-12-12).
#
# Why: the engine decides by the records, never by a verdict: a loop that ran
# out of rounds is no failure by itself if a later round closed what it left,
# and a run whose loops all ended can still leave something open. Files are
# made by the library's writers, as the real stages write them.
#
# RO1 [change] nothing open: complete
# RO2 [change] something open: failed (there is no complete_unconverged)
# RO3 [change] what is open in the run: each record waiting on a stage of the
#              run, and each open finding no stage of the run can take (one
#              whose kind and record no stage of the run creates)
# RO4 [change] a records file that cannot be read: rc 1 — never nothing open
# RO5 [change] the mid-run line for a loop out of rounds with on_max: continue
#              says the run's outcome is what is still open at its end
# RO6 [change] an open question (the issue's words read two ways) or note (a
#              lens finding not held against the change) waits on no one: the
#              run is complete; they are for a person (decided with the user
#              2026-12-12), and the kind's rules name those types (reported)
# RO7 [change] audit C3: when what is open waits on a stage whose manifest
#              says stops_run, the run's end says the issue's words must
#              change (person_needed:<stage>); otherwise no reason of its own
# RO8 [change] (D-3) a lens finding that the issue itself is wrong (fix:
#              issue-text) waits on hydrate, which says stops_run: person_needed
# RO9 [change] (D-3, audit D7) an unchecked lens finding waits on its lens only
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/runner-final-status.sh
source "$REPO_ROOT/scripts/lib/runner-final-status.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../core/pipeline/loop-waits.sh
source "$REPO_ROOT/core/pipeline/loop-waits.sh"

print_test_header "the run's outcome by the records (audit C1, ADR-077)"
setup_test_env "run-outcome-by-records"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1 ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
# shellcheck disable=SC2034  # the run's stages, as the runner's loaded template holds them
_TPL_STAGES=(intake design test-author build test)
SD="$T/state"; A="$SD/artifacts"; mkdir -p "$A"
_ch="" _fi="" _fn=""

# ── RO1 / RO2 ────────────────────────────────────────────────────────────────
_st=""; _runner_compute_final_status "" _st
assert_eq "[RO1] nothing open: complete" "complete" "$_st"
_st=""; _runner_compute_final_status "TEFAIL-1 waits on build" _st
assert_eq "[RO2] something open: failed" "failed" "$_st"

# ── RO3 ──────────────────────────────────────────────────────────────────────
_open() { local _o=""; zb_run_open_v _o "$ZBUILD_PLUGINS_ROOT" "$SD"; local _rc=$?; printf '%s|%s' "$_rc" "${_o//$'\n'/;}"; }
assert_eq "[RO3] no records files: nothing open" "0|" "$(_open)"
_ch="$(zb_test_change_record "$A" core/flag.sh)"
zb_rec_answer "$A/test-output.json" test "$(zb_rec_message engine test "$_ch" "$_ch" "$A/build-output.json")" \
    "$_ch" holds "checked" '{}' "$A/build-output.json" > /dev/null
assert_eq "[RO3] every record done: nothing open" "0|" "$(_open)"
zb_rec_new_v _fi "$A/test-output.json" test finding TEFAIL "the flag's test fails" \
    "$(jq -cn --arg i "$_ch" '{about: $i, fix: "change"}')" > /dev/null
assert_eq "[RO3] an open finding waits on the stage it is meant for" "0|$_fi waits on build" "$(_open)"
zb_rec_move "$A/test-output.json" test "$_fi" closed
zb_rec_new_v _fn "$A/test-output.json" test finding TENONE "a design part is wrong, and no stage here writes one" \
    '{"about": "DSSTEP-1", "fix": "design-part"}' > /dev/null
_TPL_STAGES=(intake test-author build test); unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
assert_eq "[RO3] an open finding no stage of the run can take, with what it needs" \
    "0|$_fn needs design-part, and no stage in this run will change it" "$(_open)"

# ── RO6 ──────────────────────────────────────────────────────────────────────
zb_rec_move "$A/test-output.json" test "$_fn" closed
_TPL_STAGES=(intake design test-author build test review-lens); unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
_q=""; zb_rec_new_v _q "$A/design-output.json" design finding DSASKS "the flag: printed or logged? ASSUMED: printed" \
    "$(jq -cn --arg i "$_ch" '{type: "question", about: $i, fix: "issue-text", quote: "print the flag"}')" > /dev/null
assert_eq "[RO6] a question waits on no one: nothing open" "0|" "$(_open)"
_n=""; zb_rec_new_v _n "$A/lens-correctness-output.json" lens-correctness finding LCNOTE "the file already lacked a check" \
    "$(jq -cn --arg i "$_ch" '{type: "note", severity: "low", introduced: false, about: $i, fix: "change", outcome: "no case of it happens", quote: "core/flag.sh | x"}')" > /dev/null
assert_eq "[RO6] ...nor does a note" "0|" "$(_open)"
assert_eq "[RO6] ...both were written" "yes" "$([[ -n "$_q" && -n "$_n" ]] && echo yes || echo no)"
assert_eq "[RO6] the finding kind's rules name the types for a person" '["note","question"]' \
    "$(jq -c '.reported | sort' "$REPO_ROOT/config/records/finding.json")"

# ── RO7 (audit C3) ───────────────────────────────────────────────────────────
_r7=""; _runner_end_open_reason_v _r7 "TEFAIL-1 waits on build"
assert_eq "[RO7] open work for a stage that can take it: no reason of its own" "" "$_r7"
_f7=""; zb_rec_new_v _f7 "$A/design-output.json" design finding DSNONE "no test could observe the flag's speed" \
    "$(jq -cn --arg i "$_ch" '{about: $i, fix: "requirement"}')" > /dev/null
_o7=""; zb_run_open_v _o7 "$ZBUILD_PLUGINS_ROOT" "$SD"
_r7=""; _runner_end_open_reason_v _r7 "$_o7"
assert_eq "[RO7] a finding waiting on a stage whose manifest says stops_run (intake): only the issue's author can fix it" \
    "$_f7 waits on intake|person_needed:intake" "$_o7|$_r7"
zb_rec_move "$A/design-output.json" design "$_f7" closed
# RO8 (D-3): a lens finding that the issue itself is wrong waits on hydrate, the
# maker of the issue's texts, which cannot change them: only the issue's author can.
_o8="$( _TPL_STAGES=(hydrate intake design test-author build test lens-correctness); unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
    _f8=""; zb_rec_new_v _f8 "$A/lens-correctness-output.json" lens-correctness finding LCISSU "the issue asks for a flag the ADR forbids" \
        "$(jq -cn --arg i "$_ch" '{type: "finding", severity: "high", introduced: true, about: $i, fix: "issue-text", outcome: "no case of it happens", quote: "core/flag.sh | x"}')"
    _o=""; zb_run_open_v _o "$ZBUILD_PLUGINS_ROOT" "$SD"; _r=""; _runner_end_open_reason_v _r "$(grep "^$_f8 " <<< "$_o")"
    printf '%s|%s' "$(grep "^$_f8 " <<< "$_o")" "$_r"; mv "$A/lens-correctness-output.json" "$T/ro8-output.json" )"
assert_eq "[RO8] a lens finding that the issue is wrong: only the issue's author can fix it" \
    "LCISSU-1 waits on hydrate|person_needed:hydrate" "$_o8"
# RO9 (D-3, audit D7): an unchecked lens finding goes to no other stage: it
# waits on its lens, whose check judges it.
_o9="$( _TPL_STAGES=(intake design test-author build test lens-correctness); unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
    _f9=""; zb_rec_new_v _f9 "$A/lens-correctness-output.json" lens-correctness finding LCUNCH "the flag is read before it is set" \
        "$(jq -cn --arg i "$_ch" '{type: "finding", severity: "high", introduced: true, about: $i, fix: "change", outcome: "no case of it happens", quote: "core/flag.sh | y", unchecked: "its quote is not in core/flag.sh"}')"
    _o=""; zb_run_open_v _o "$ZBUILD_PLUGINS_ROOT" "$SD"; grep "^$_f9 " <<< "$_o"; mv "$A/lens-correctness-output.json" "$T/ro9-output.json" )"
assert_eq "[RO9] an unchecked lens finding waits on its lens, not on build" "LCUNCH-1 waits on lens-correctness" "$_o9"

# ── RO4 ──────────────────────────────────────────────────────────────────────
printf '{not json' > "$A/test-output.json"
_o4=""; zb_run_open_v _o4 "$ZBUILD_PLUGINS_ROOT" "$SD"; _rc4=$?
assert_eq "[RO4] a records file that cannot be read: rc 1, nothing taken as done" "1|" "$_rc4|$_o4"

# ── RO5 ──────────────────────────────────────────────────────────────────────
_m5="$(_runner_unconverged_msg build_test_cycle 1 max_iterations continue)"
assert_contains "[RO5] the run's outcome is what is still open at its end" "$_m5" "what is still open at the run's end"
assert_eq "[RO5] ...no verdict channel" "no" "$([[ "$_m5" == *verdict* ]] && echo yes || echo no)"

print_test_results
