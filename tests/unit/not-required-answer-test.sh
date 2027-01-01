#!/usr/bin/env bash
# tests/unit/not-required-answer-test.sh — a finding that asks for what the
# issue does not ask for is answered not-required; its raiser's check decides,
# and one it accepts is left to the issue's author (ADR-068 §4).
#
# NR1 [change] every stage's answer form offers not-required and says what it means
# NR2 [change] a not-required answer to a review lens's finding is taken as an answer
# NR14 [change] ...and refused on the finding of a stage whose check does not judge
#     every not-required answer to a finding of its own: no check would ever judge the answer
# NR15 [change] the run's makers mark the stages whose check judges every open
#     finding each round, or every not-required answer to one (records: checks_every_finding):
#     the review lenses and issue-acceptance
# NR16 [change] a finding drawn for an answer says when not-required may answer it;
#     the kind's answer line offers it to none
# NR6 [change] a stage's own finding answered not-required is refused: closed by
#     its own answer, no check would judge it and its author would not be told
# NR3 [change] every check is told how to judge it: closed when nothing the issue
#     asks for needs it; confirmed, naming what asks for it, when something does
# NR4 [change] a finding closed after a not-required answer stays in the status,
#     flagged needs you; one closed after a fixed answer does not
# NR5 [change] ...and it holds no run open: the run can pass
# NR7 [change] the flag goes by the answers current when the check closed it, never
#     by the order the stages' files are drawn in
# NR9 [change] ...and still after the closed finding is said again in new words
# NR11 [change] one answered not-required, confirmed, then answered fixed and
#     closed is not flagged: the issue asks for it
# NR12 [change] the raiser is told, in its own records, that one closed after a
#     not-required answer is left to the issue's author: never raised again
# NR13 [change] one overturned after a not-required answer, then moved by its
#     raiser to closed, is still flagged: the close it got is the first
# NR17 [change] a stage's later answer replaces its own earlier one: not-required, then
#     fixed by the same stage, closed: not flagged
# NR18 [change] a stage's own finding is never drawn, nor carried, as one not-required answers
# NR19 [change] a finding said again in new words after a not-required answer is
#     drawn for its check without that answer: a change voids it (ADR-077 §5)
# NR20 [change] overturned while a not-required answer stands: its raiser is told it is
#     left to the issue's author, never that it was judged wrong
# NR10 [change] ...and it is no open item at the run's end: closed, it is counted
#     with the closed ones
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a finding the issue does not ask for is answered not-required (ADR-068 §4)"
setup_test_env "not-required-answer"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/check-hold.sh
source "$REPO_ROOT/scripts/lib/check-hold.sh"
# shellcheck source=../../scripts/lib/run-status-comment.sh
source "$REPO_ROOT/scripts/lib/run-status-comment.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/run-open-items.sh
source "$REPO_ROOT/scripts/lib/run-open-items.sh"
# shellcheck source=../../core/pipeline/loop-waits.sh
source "$REPO_ROOT/core/pipeline/loop-waits.sh"
_open_v() { local -n _ov="$1"; _ov="$( _TPL_STAGES=(build lens-scope); unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
    export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"; _o=""; zb_run_open_v _o "$ZBUILD_PLUGINS_ROOT" "$S" || echo "rc=$?"; printf '%s' "$_o" )"; }

# ── NR1 ──────────────────────────────────────────────────────────────────────
_form=""; zb_record_answer_form_v _form "change finding"
assert_contains "[NR1] the form offers not-required" "$_form" "<its id>: not-required — <why nothing the issue asks for needs it>"
assert_contains "[NR1] ...and says what it means" "$_form" "not-required — only to a finding drawn as one it may answer: it may hold, but no requirement and nothing the issue says asks for it"
_ownf=""; zb_record_answer_form_v _ownf "requirement" "" own
assert_eq "[NR1] ...never to a stage shown only its own findings: those are answered fixed or wrong" "no" "$([[ "$_ownf" == *"not-required"* ]] && echo yes || echo no)"

# ── NR15 ─────────────────────────────────────────────────────────────────────
_mk15=""; zb_records_makers_v _mk15 "$REPO_ROOT/plugins" test-author build lens-scope lens-red-team issue-acceptance
assert_eq "[NR15] issue-acceptance's check judges every not-required answer to its findings: marked" "yes" "$([[ " $_mk15 " == *" ^issue-acceptance "* ]] && echo yes || echo no)"
assert_eq "[NR15] the lenses' check judges every open finding: marked; test-author's and build's not" "yes|yes|no|no" \
    "$([[ " $_mk15 " == *" ^lens-scope "* ]] && echo yes || echo no)|$([[ " $_mk15 " == *" ^lens-red-team "* ]] && echo yes || echo no)|$([[ " $_mk15 " == *" ^build "* ]] && echo yes || echo no)|$([[ " $_mk15 " == *" ^test-author "* ]] && echo yes || echo no)"
# The run's makers and who sees each kind, as the engine keeps them for every stage.
export ZBUILD_RECORDS_MAKERS="$_mk15"
ZBUILD_RECORDS_SEEN=""; zb_records_seen_v ZBUILD_RECORDS_SEEN "$REPO_ROOT/plugins" test-author build lens-scope lens-red-team; export ZBUILD_RECORDS_SEEN
# Build's message is made by build's own code, over the run's index.
# shellcheck source=../../plugins/agent/build/lib/reply.sh
source "$REPO_ROOT/plugins/agent/build/lib/reply.sh"
_bmsg_v() { zb_test_index_dir "$2" && ZBUILD_CURRENT_STAGE=build _build_msg_v "$1" "$2"; }

# ── NR2 ──────────────────────────────────────────────────────────────────────
S="$TEST_TEMP_DIR/state"; A="$S/artifacts"; mkdir -p "$A" "$S/saved"
export ZBUILD_RUN_ID=r1 ZBUILD_STAGE_TRY=1
LE="$A/lens-scope-output.json"; BU="$A/build-output.json"
_ch="$(zb_test_change_record "$A" core/x.sh)"
_f1="" _f2=""
zb_rec_new_v _f1 "$LE" lens-scope finding LSRETR "a failed upload is not retried" \
    "$(jq -cn --arg i "$_ch" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "a failed upload is retried"}')" > /dev/null
zb_rec_new_v _f2 "$LE" lens-scope finding LSLOCK "the lock is not released" \
    "$(jq -cn --arg i "$_ch" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "the lock is released"}')" > /dev/null
_msg=""; _bmsg_v _msg "$A"
_bu_ask() { printf '%s\n\n%s\n' "$_f1: not-required — the issue asks for one upload, never a retry" "$_f2: fixed — released in the trap"; }
_rc=0; zb_rec_reply_take "$BU" "$_msg" '{"by":"build","prefix":"BU","creates":["finding","change"]}' _bu_ask "p" > /dev/null 2> "$TEST_TEMP_DIR/nr2.err" || _rc=$?
assert_eq "[NR2] a not-required answer is taken" "0" "$_rc"
assert_eq "[NR2] ...kept as build's answer to the lens's finding" "not-required" \
    "$(jq -r --arg i "$_f1" '[.answers[]? | select(.id == $i) | .state] | last // ""' "$BU" 2>/dev/null)"
(( _rc == 0 )) || cat "$TEST_TEMP_DIR/nr2.err"
_open=""; _open_v _open
assert_contains "[NR5] (control) answered, it still holds the run open until its check judges it" "$_open" "$_f1 waits on"

# ── NR14 ─────────────────────────────────────────────────────────────────────
A14="$TEST_TEMP_DIR/s14/artifacts"; TA14="$A14/test-author-output.json"; BU14="$A14/build-output.json"; _f14=""
_ch14="$(zb_test_change_record "$A14" core/x.sh)"
zb_rec_new_v _f14 "$TA14" test-author finding TAONCE "the upload is already retried" \
    "$(jq -cn --arg i "$_ch14" '{type: "already-done", about: $i, fix: "change", quote: "core/x.sh | x"}')" > /dev/null
_msg14=""; _bmsg_v _msg14 "$A14"
assert_eq "[NR14] (fixture) build's message carries test-author's finding" "yes" "$(jq -e --arg i "$_f14" '.carries | index($i) != null' <<< "$_msg14" > /dev/null && echo yes || echo no)"
_bu14_ask() { printf '%s\n' "$_f14: not-required — nothing asks for it"; }
_rc=0; zb_rec_reply_take "$BU14" "$_msg14" '{"by":"build","prefix":"BU","creates":["finding","change"]}' _bu14_ask "p" > /dev/null 2> "$TEST_TEMP_DIR/nr14.err" || _rc=$?
assert_eq "[NR14] not-required to a finding whose raiser's check does not judge every finding: refused, said why, no answer kept" "2|yes|0" \
    "$_rc|$(grep -qF "not not-required: raise a finding to say it is wrong (not-required answers only a finding drawn as one it may answer)" "$TEST_TEMP_DIR/nr14.err" && echo yes || echo no)|$(jq -r --arg i "$_f14" '[.answers[]? | select(.id == $i)] | length' "$BU14" 2>/dev/null || echo 0)"

# ── NR16 ─────────────────────────────────────────────────────────────────────
_k16=""; zb_manifest_kinds_v _k16 "$REPO_ROOT/config/stages/build.yaml"
_v16=""; zb_rec_render_sections_v _v16 build "$_k16" "$ZBUILD_RECORDS_MAKERS" "" "" build "$LE" "$TA14" 2>/dev/null
_l16a="" _l16b="" _l16c=""
while IFS= read -r _l; do
    [[ "$_l" == "- $_f1"* ]] && _l16a+="$_l"; [[ "$_l" == "- $_f14"* ]] && _l16b+="$_l"; [[ "$_l" == "Answer each by its id"* ]] && _l16c+="$_l"
done <<< "$_v16"
assert_eq "[NR16] the lens's finding says not-required may answer it; test-author's does not; no answer line offers it" "yes|yes|no|no" \
    "$([[ -n "$_l16b" ]] && echo yes || echo no)|$([[ "$_l16a" == *"may also be answered not-required"* ]] && echo yes || echo no)|$([[ "$_l16b" == *"not-required"* ]] && echo yes || echo no)|$([[ "$_l16c" == *"not-required"* ]] && echo yes || echo no)"

# ── NR6 ──────────────────────────────────────────────────────────────────────
LE6="$TEST_TEMP_DIR/lens6.json"; _f6=""
zb_rec_new_v _f6 "$LE6" lens-scope finding LSWAIT "the wait has no limit" \
    "$(jq -cn --arg i "$_ch" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "the wait ends"}')" > /dev/null
_msg6="$(zb_rec_message engine lens-scope "$_f6" "$_f6" "$LE6")"
_own6_ask() { printf '%s\n' "$_f6: not-required — nothing asks for a limit"; }
_rc=0; zb_rec_reply_take "$LE6" "$_msg6" '{"by":"lens-scope","prefix":"LS","creates":["finding"]}' _own6_ask "p" > /dev/null 2> "$TEST_TEMP_DIR/nr6.err" || _rc=$?
assert_eq "[NR6] a stage's own finding answered not-required is refused, said why, and stays open" "2|yes|open" \
    "$_rc|$(grep -qF "$_f6 is a finding of yours: not-required answers another's finding" "$TEST_TEMP_DIR/nr6.err" && echo yes || echo no)|$(jq -r --arg i "$_f6" '.records[] | select(.id == $i) | .state' "$LE6")"

# ── NR3 ──────────────────────────────────────────────────────────────────────
_rules=""; zb_check_rules_text_v _rules
assert_contains "[NR3] a check closes a not-required finding nothing the issue asks for needs" "$_rules" \
    "A finding answered not-required: close it when no requirement and nothing the issue says asks for what it asks"
assert_contains "[NR3] ...and confirms it, naming what asks for it, when something does" "$_rules" \
    "confirm it when one does, naming that requirement, or quoting the issue's words that ask for it"

# ── NR4 ──────────────────────────────────────────────────────────────────────
# The lens's check judges both answers: it closes each (closes: true).
_msg2="$(zb_rec_message engine lens-scope "$_f1 $_f2" "$_f1 $_f2" "$LE" "$BU")"
_ck_ask() { printf '%s\n\n%s\n' "$_f1: closed — no requirement asks for a retry" "$_f2: closed — the trap releases it"; }
_rc=0; ZBUILD_ROUTE_CALL=check zb_rec_reply_take "$LE" "$_msg2" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' _ck_ask "p" > /dev/null 2> "$TEST_TEMP_DIR/nr4.err" || _rc=$?
assert_eq "[NR4] (fixture) the check closed both" "0|closed closed" \
    "$_rc|$(jq -r --arg a "$_f1" --arg b "$_f2" '[.records[] | select(.id == $a or .id == $b) | .state] | join(" ")' "$LE")"
cp "$LE" "$BU" "$S/saved/"
_lines="$( export ZBUILD_INPUTS_FLOW="build lens-scope"; _TPL_STAGES=(build lens-scope); unset ZBUILD_RECORDS_SEEN
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" build lens-scope; export ZBUILD_RECORDS_MAKERS
    _l=""; rsc_records_v _l "$S" lens-scope; printf '%s' "$_l" )"
assert_contains "[NR4] the finding closed after not-required is shown, flagged" "$_lines" \
    "**$_f1** (closed): **needs you: the issue does not ask for this** — "
assert_eq "[NR4] ...one closed after fixed is not" "no" "$([[ "$_lines" == *"the lock is not released"* ]] && echo yes || echo no)"
assert_eq "[NR4] ...flagged once" "1" "$(grep -o 'needs you' <<< "$_lines" | wc -l | tr -d ' ')"

# ── NR5 ──────────────────────────────────────────────────────────────────────
_open=""; _open_v _open
assert_eq "[NR5] the accepted not-required finding holds the run open no more" "no" "$([[ "$_open" == *"$_f1"* || "$_open" == rc=* ]] && echo yes || echo no)"

# ── NR7 ──────────────────────────────────────────────────────────────────────
# Build answers fixed; the check confirms it; test-author then answers
# not-required, and the check closes it. Test-author's file is drawn first.
S7="$TEST_TEMP_DIR/state7"; A7="$S7/artifacts"; mkdir -p "$A7" "$S7/saved"
LE7="$A7/lens-scope-output.json"; BU7="$A7/build-output.json"; TA7="$A7/test-author-output.json"
_ch7="$(zb_test_change_record "$A7" core/x.sh)"; _f7=""
zb_rec_new_v _f7 "$LE7" lens-scope finding LSTRY "a failed upload is not retried" \
    "$(jq -cn --arg i "$_ch7" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "test change", quote: "core/x.sh | x", outcome: "a failed upload is retried"}')" > /dev/null
_say() { local _w="$1"; shift; eval "_s7() { printf '%s\\n' \"$_w\"; }"; zb_rec_reply_take "$@" _s7 "p" > /dev/null 2>> "$TEST_TEMP_DIR/nr7.err"; }
_rc7=0
_say "$_f7: fixed — added the retry" "$BU7" "$(zb_rec_message engine build "$_f7" "$_f7" "$LE7" "$BU7")" '{"by":"build","prefix":"BU","creates":["finding","change"]}' || _rc7=1
ZBUILD_ROUTE_CALL=check _say "$_f7: confirmed — the retry is never reached" "$LE7" "$(zb_rec_message engine lens-scope "$_f7" "$_f7" "$LE7" "$BU7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' || _rc7=1
_say "$_f7: not-required — the issue asks for one upload" "$TA7" "$(zb_rec_message engine test-author "$_f7" "$_f7" "$LE7" "$TA7")" '{"by":"test-author","prefix":"TA","creates":["finding","test"]}' || _rc7=1
ZBUILD_ROUTE_CALL=check _say "$_f7: closed — no requirement asks for a retry" "$LE7" "$(zb_rec_message engine lens-scope "$_f7" "$_f7" "$LE7" "$BU7" "$TA7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' || _rc7=1
assert_eq "[NR7] (fixture) answered, confirmed, answered again, closed" "0|closed" "$_rc7|$(jq -r '.records[] | select(.kind == "finding") | .state' "$LE7")"
(( _rc7 == 0 )) || cat "$TEST_TEMP_DIR/nr7.err"
cp "$LE7" "$BU7" "$TA7" "$S7/saved/"
_l7="$( export ZBUILD_INPUTS_FLOW="test-author build lens-scope"; _TPL_STAGES=(test-author build lens-scope); unset ZBUILD_RECORDS_SEEN
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" test-author build lens-scope; export ZBUILD_RECORDS_MAKERS
    _l=""; rsc_records_v _l "$S7" lens-scope; printf '%s' "$_l" )"
assert_contains "[NR7] closed after the not-required answer current then: flagged, whichever file is drawn last" "$_l7" "**$_f7** (closed): **needs you: the issue does not ask for this** — "

# ── NR9 ──────────────────────────────────────────────────────────────────────
ZBUILD_ROUTE_CALL=check _say "$_f7: closed — no requirement asks for a retry, said again" "$LE7" "$(zb_rec_message engine lens-scope "$_f7" "$_f7" "$LE7" "$BU7" "$TA7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' || _rc7=1
assert_eq "[NR9] (fixture) said again, still closed, its history one longer" "0|closed|4" "$_rc7|$(jq -r '.records[] | select(.kind == "finding") | "\(.state)|\(.history | length)"' "$LE7")"
cp "$LE7" "$S7/saved/"
_l9="$( export ZBUILD_INPUTS_FLOW="test-author build lens-scope"; _TPL_STAGES=(test-author build lens-scope); unset ZBUILD_RECORDS_SEEN
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" test-author build lens-scope; export ZBUILD_RECORDS_MAKERS
    _l=""; rsc_records_v _l "$S7" lens-scope; printf '%s' "$_l" )"
assert_contains "[NR9] said again after it closed, it is still flagged" "$_l9" "**$_f7** (closed): **needs you: the issue does not ask for this** — "

# ── NR12 ─────────────────────────────────────────────────────────────────────
_mk12=""; zb_records_makers_v _mk12 "$REPO_ROOT/plugins" build lens-scope
_v12=""; _rc12=0; zb_rec_render_sections_v _v12 lens-scope "change|" "$_mk12" "" "" "" "$LE" "$BU" 2>/dev/null || _rc12=$?
assert_eq "[NR12] (fixture) the raiser's records are drawn" "0|yes" "$_rc12|$([[ -n "$_v12" ]] && echo yes || echo no)"
assert_contains "[NR12] the raiser's own records list it as left to the issue's author" "$_v12" \
    "Left to the issue's author (the issue does not ask for them), never raise again: $_f1"
assert_eq "[NR12] ...and not one closed after fixed" "no" "$([[ "$_v12" == *"never raise again: "*"$_f2"* ]] && echo yes || echo no)"

# ── NR10 ─────────────────────────────────────────────────────────────────────
_oi="$( export ZBUILD_INPUTS_FLOW="build lens-scope"; _TPL_STAGES=(build lens-scope); unset ZBUILD_RECORDS_SEEN
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" build lens-scope; export ZBUILD_RECORDS_MAKERS
    open_items_json "$S" 2>/dev/null )"
assert_eq "[NR10] the finding closed after not-required is no open item" "no" "$([[ "$_oi" == *"$_f1"* ]] && echo yes || echo no)"

# ── NR11 ─────────────────────────────────────────────────────────────────────
_f11=""
zb_rec_new_v _f11 "$LE7" lens-scope finding LSPAGE "the list is not paged" \
    "$(jq -cn --arg i "$_ch7" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "test change", quote: "core/x.sh | x", outcome: "the list is paged"}')" > /dev/null
_rc11=0
_say "$_f11: not-required — paging is not asked for" "$TA7" "$(zb_rec_message engine test-author "$_f11" "$_f11" "$LE7" "$TA7")" '{"by":"test-author","prefix":"TA","creates":["finding","test"]}' || _rc11=1
ZBUILD_ROUTE_CALL=check _say "$_f11: confirmed — RQ-1 asks for a paged list" "$LE7" "$(zb_rec_message engine lens-scope "$_f11" "$_f11" "$LE7" "$BU7" "$TA7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' || _rc11=1
_say "$_f11: fixed — the list is paged" "$BU7" "$(zb_rec_message engine build "$_f11" "$_f11" "$LE7" "$BU7")" '{"by":"build","prefix":"BU","creates":["finding","change"]}' || _rc11=1
ZBUILD_ROUTE_CALL=check _say "$_f11: closed — the list is paged now" "$LE7" "$(zb_rec_message engine lens-scope "$_f11" "$_f11" "$LE7" "$BU7" "$TA7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' || _rc11=1
assert_eq "[NR11] (fixture) answered not-required, confirmed, answered fixed, closed" "0|closed" "$_rc11|$(jq -r --arg i "$_f11" '.records[] | select(.id == $i) | .state' "$LE7")"
cp "$LE7" "$BU7" "$TA7" "$S7/saved/"
_l11="$( export ZBUILD_INPUTS_FLOW="test-author build lens-scope"; _TPL_STAGES=(test-author build lens-scope); unset ZBUILD_RECORDS_SEEN
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" test-author build lens-scope; export ZBUILD_RECORDS_MAKERS
    _l=""; rsc_records_v _l "$S7" lens-scope; printf '%s' "$_l" )"
assert_eq "[NR11] fixed when it closed: not flagged, though once answered not-required" "no|yes" \
    "$([[ "$_l11" == *"$_f11"* ]] && echo yes || echo no)|$([[ "$_l11" == *"**$_f7** (closed): **needs you"* ]] && echo yes || echo no)"

# ── NR13 ─────────────────────────────────────────────────────────────────────
_f13=""
zb_rec_new_v _f13 "$LE7" lens-scope finding LSSORT "the list is not sorted" \
    "$(jq -cn --arg i "$_ch7" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "test change", quote: "core/x.sh | x", outcome: "the list is sorted"}')" > /dev/null
_rc13=0
_say "$_f13: not-required — sorting is not asked for" "$BU7" "$(zb_rec_message engine build "$_f13" "$_f13" "$LE7" "$BU7")" '{"by":"build","prefix":"BU","creates":["finding","change"]}' || _rc13=1
# The check's quote names a line of the code: a repository that holds it.
R13="$TEST_TEMP_DIR/repo13"; mkdir -p "$R13/core"; printf 'y = 1\n' > "$R13/core/x.sh"
git -C "$R13" init -q && git -C "$R13" add -A && git -C "$R13" -c user.name=t -c user.email=t@t commit -qm init || _rc13=1
ZB_QUOTE_REPO="$R13" ZBUILD_ROUTE_CALL=check _say "$_f13: overturned — no requirement asks for a sorted list
quote: core/x.sh | y = 1" "$LE7" "$(zb_rec_message engine lens-scope "$_f13" "$_f13" "$LE7" "$BU7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' || _rc13=1
_say "$_f13: closed — no longer found" "$LE7" "$(zb_rec_message engine lens-scope "$_f13" "$_f13" "$LE7" "$BU7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"]}' || _rc13=1
assert_eq "[NR13] (fixture) answered not-required, overturned, then closed by its raiser" "0|open overturned closed" \
    "$_rc13|$(jq -r --arg i "$_f13" '.records[] | select(.id == $i) | [.history[].state] | join(" ")' "$LE7")"
cp "$LE7" "$BU7" "$TA7" "$S7/saved/"
_l13="$( export ZBUILD_INPUTS_FLOW="test-author build lens-scope"; _TPL_STAGES=(test-author build lens-scope); unset ZBUILD_RECORDS_SEEN
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" test-author build lens-scope; export ZBUILD_RECORDS_MAKERS
    _l=""; rsc_records_v _l "$S7" lens-scope; printf '%s' "$_l" )"
assert_contains "[NR13] moved from overturned to closed, it is still flagged" "$_l13" "**$_f13** (closed): **needs you"

# ── NR20 ─────────────────────────────────────────────────────────────────────
_f20=""
zb_rec_new_v _f20 "$LE7" lens-scope finding LSDUPE "the list keeps duplicates" \
    "$(jq -cn --arg i "$_ch7" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "the list has no duplicates"}')" > /dev/null
_rc20=0
_say "$_f20: not-required — nothing asks for unique entries" "$BU7" "$(zb_rec_message engine build "$_f20" "$_f20" "$LE7" "$BU7")" '{"by":"build","prefix":"BU","creates":["finding","change"]}' || _rc20=1
ZB_QUOTE_REPO="$R13" ZBUILD_ROUTE_CALL=check _say "$_f20: overturned — no requirement asks for unique entries
quote: core/x.sh | y = 1" "$LE7" "$(zb_rec_message engine lens-scope "$_f20" "$_f20" "$LE7" "$BU7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' || _rc20=1
_v20=""; zb_rec_render_sections_v _v20 lens-scope "" "$ZBUILD_RECORDS_MAKERS" "" "" lens-scope "$LE7" "$BU7" 2>/dev/null
_a20="" _w20="" _in=""
while IFS= read -r _l; do
    case "$_l" in "Left to the issue's author"*) _in=a ;; "Judged wrong"*) _in=w ;; "  · "*) ;; *) _in="" ;; esac
    [[ "$_in" == a ]] && _a20+="$_l"; [[ "$_in" == w ]] && _w20+="$_l"
done <<< "$_v20"
assert_eq "[NR20] overturned while answered not-required: the raiser's list leaves it to the author, not judged wrong" "0|overturned|yes|no" \
    "$_rc20|$(jq -r --arg i "$_f20" '.records[] | select(.id == $i) | .state' "$LE7")|$([[ "$_a20" == *"$_f20"* ]] && echo yes || echo no)|$([[ "$_w20" == *"$_f20"* ]] && echo yes || echo no)"

# ── NR17 ─────────────────────────────────────────────────────────────────────
_f17=""
zb_rec_new_v _f17 "$LE7" lens-scope finding LSCOPY "the copy is not checked" \
    "$(jq -cn --arg i "$_ch7" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "the copy is checked"}')" > /dev/null
_rc17=0
_say "$_f17: not-required — nothing asks for a check" "$BU7" "$(zb_rec_message engine build "$_f17" "$_f17" "$LE7" "$BU7")" '{"by":"build","prefix":"BU","creates":["finding","change"]}' || _rc17=1
ZBUILD_STAGE_TRY=2 _say "$_f17: fixed — the copy is checked now" "$BU7" "$(zb_rec_message engine build "$_f17" "$_f17" "$LE7" "$BU7")" '{"by":"build","prefix":"BU","creates":["finding","change"]}' || _rc17=1
ZBUILD_ROUTE_CALL=check _say "$_f17: closed — the copy is checked" "$LE7" "$(zb_rec_message engine lens-scope "$_f17" "$_f17" "$LE7" "$BU7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"],"closes":true}' || _rc17=1
assert_eq "[NR17] (fixture) build answered not-required, then fixed; the check closed it" "0|not-required fixed|closed" \
    "$_rc17|$(jq -r --arg i "$_f17" '[.answers[] | select(.id == $i) | .state] | join(" ")' "$BU7")|$(jq -r --arg i "$_f17" '.records[] | select(.id == $i) | .state' "$LE7")"
cp "$LE7" "$BU7" "$TA7" "$S7/saved/"
_l17="$( export ZBUILD_INPUTS_FLOW="test-author build lens-scope"; _TPL_STAGES=(test-author build lens-scope); unset ZBUILD_RECORDS_SEEN
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" test-author build lens-scope; export ZBUILD_RECORDS_MAKERS
    _l=""; rsc_records_v _l "$S7" lens-scope; printf '%s' "$_l" )"
assert_eq "[NR17] build's own later fixed replaced its not-required: not flagged" "no" "$([[ "$_l17" == *"$_f17"* ]] && echo yes || echo no)"

# ── NR18 ─────────────────────────────────────────────────────────────────────
_v18=""; ZBUILD_CALL_ANSWERS="$_f6" zb_rec_render_sections_v _v18 lens-scope "change|" "$ZBUILD_RECORDS_MAKERS" "" "" lens-scope "$LE6" 2>/dev/null
_m18="$(zb_rec_message engine lens-scope "$_f6" "$_f6" "$LE6")"
assert_eq "[NR18] the lens's own open finding: drawn, never as one not-required answers, nor carried so" "yes|no|no" \
    "$([[ "$_v18" == *"$_f6"* ]] && echo yes || echo no)|$([[ "$_v18" == *"may also be answered"* ]] && echo yes || echo no)|$(jq -e --arg i "$_f6" '.nr[$i] == true' <<< "$_m18" > /dev/null && echo yes || echo no)"

# ── NR19 ─────────────────────────────────────────────────────────────────────
_f19=""
zb_rec_new_v _f19 "$LE7" lens-scope finding LSNAME "the name is not checked" \
    "$(jq -cn --arg i "$_ch7" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "the name is checked"}')" > /dev/null
_rc19=0
_say "$_f19: not-required — nothing asks for a name check" "$BU7" "$(zb_rec_message engine build "$_f19" "$_f19" "$LE7" "$BU7")" '{"by":"build","prefix":"BU","creates":["finding","change"]}' || _rc19=1
_say "$_f19: open — the name is never checked, in new words" "$LE7" "$(zb_rec_message engine lens-scope "$_f19" "$_f19" "$LE7" "$BU7")" '{"by":"lens-scope","prefix":"LS","creates":["finding"]}' || _rc19=1
_v19=""; ZBUILD_CALL_ANSWERS="$_f19" zb_rec_render_sections_v _v19 lens-scope "change|" "$ZBUILD_RECORDS_MAKERS" "" "" lens-scope "$LE7" "$BU7" 2>/dev/null
_l19=""; while IFS= read -r _l; do [[ "$_l" == "- $_f19"* ]] && _l19+="$_l"; done <<< "$_v19"
assert_eq "[NR19] said again after build's not-required: drawn for its check without that answer" "0|yes|no" \
    "$_rc19|$([[ "$_l19" == *"in new words"* ]] && echo yes || echo no)|$([[ "$_l19" == *"answered not-required"* ]] && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
