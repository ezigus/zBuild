#!/usr/bin/env bash
# tests/unit/owed-status-test.sh — every stage that sees a kind owes its status
# on each record of it shown in full (ADR-077, decided with the user
# 2026-12-14): the shared reply reader asks it again for one it left out, and a
# finding excuses only the record it is about.
#
# Why: the owed status was checked only in the lenses' and issue-acceptance's
# own rules, and any one finding excused every owed status; build, test-author,
# design, the repository check and the test stage were never asked again, so a record
# they skipped kept the loop going a whole round.
#
# OS1 [change] build is shown design's part (build sees design-part) and
#     replies with no status on it: a problem naming it, so it is asked again
# OS2 [change] its status on it: no problem
# OS3 [change] a finding about the part instead: no problem
# OS4 [change] a finding about another record: the part is still owed
# OS5 [change] a finding whose about the stage's hold fills in (a lens's, from
#     its quote) excuses the record the hold names: the take writes it, asked once
# OS6 [change] ...and a hold that names another record leaves the part owed:
#     the take asks again, naming it
# OS14 [change] a due status on a line left out (#2798) is still due
# OS16 [change] an id inside a sentence of the stage's own record is no word on
#     that record: it is still due
# OS15 [change] a record left out (#2798) pays no status, its capital field lines its own
# OS7 [change] an open finding of its own, raised before, about a part: that
#     part is not due again while the finding stands; the other still is
# OS9 [change] (red-team review on D-1) a finding that names the part excuses it
#     only when the stage's hold keeps it as a finding: one the hold leaves out,
#     or makes a note, leaves the part owed: the take asks again, naming it
# OS8 [change] (lens review on D-1) an open question or note of its own about a
#     part excuses nothing: that part is still due (a question or a note is no
#     finding about the record; ADR-077, amendment 2026-12-14)
# OS10 [change] (D-1 suite) a record of its own that names the part by id —
#     build's change for a design step (step: <id>), as its prompt asks — is
#     its word on it: nothing owed, through the stage's hold as without one
# OS11 [change] (red-team review on D-1) the id named only in a record's text
#     fields — a finding's check, a change's quote — is no word on it: only a
#     field its kind marks as holding a record's id (about, step) counts
# OS12 [change] (correctness review on D-1) build's change for the step that it
#     already has, reworded by its id as its prompt asks, is its word on the
#     step too: nothing owed
# OS13 [change] (ADR review on D-1) build's change with no step yet, given the
#     step by a field line under it: its word on the step, read from what the
#     reply sets, not what the record held before
# OS17 [done] (sre review on #2885) build's loop call, a status still owed, and
#     a re-ask the model answers in prose (a line of its own with a colon too),
#     writing nothing: no new reply, so
#     the first stands and what it read is written, as when it is unusable
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"
# shellcheck source=../lib/record-fixtures.sh
source "$REPO_ROOT/tests/lib/record-fixtures.sh"
print_test_header "every stage owes its status on what it sees (ADR-077)"
setup_test_env "owed-status"

T="$(cd "$TEST_TEMP_DIR" && pwd)"; A="$T/artifacts"; mkdir -p "$A"
export ZBUILD_RUN_ID="run-o" ZBUILD_STAGE_TRY=1 ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
unset ZBUILD_STAGE_RECORDS
# The run's who-sees-what and makers, as the engine makes them from its stages' files.
ZBUILD_RECORDS_SEEN="" ZBUILD_RECORDS_MAKERS=""
zb_records_seen_v ZBUILD_RECORDS_SEEN "$ZBUILD_PLUGINS_ROOT" "$REPO_ROOT/config/stages/design.yaml" "$REPO_ROOT/config/stages/build.yaml"
zb_records_makers_v ZBUILD_RECORDS_MAKERS "$ZBUILD_PLUGINS_ROOT" "$REPO_ROOT/config/stages/design.yaml" "$REPO_ROOT/config/stages/build.yaml"
export ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
_dp="" _rq=""
zb_rec_new_v _dp "$A/design-output.json" design design-part DSFLAG "read the flag once" '{"type": "decision"}' > /dev/null
zb_rec_new_v _rq "$A/design-output.json" design design-part DSHELP "print help on -h" '{"type": "decision"}' > /dev/null
ST='{"by":"build","prefix":"BU","creates":["finding","change"]}'
_msg="" _files=()
zb_test_index_dir "$A"
zb_stage_msg_v _msg _files build "$REPO_ROOT/config/stages/build.yaml" "$A/build-output.json"
_probs() { local _o="" _p=""; zb_rec_reply_ops_v _o _p "$A/build-output.json" "$_msg" "$ST" "$1"; printf '%s' "$_p"; }
_owed() { if grep -qF "$1 is owed your status" <<< "$2"; then echo yes; else echo no; fi; }
_fnd() { printf 'BUFLAG: open — %s\ntype: own-check\nabout: %s\nfix: design-part\ncheck: the step\nquote: core/x.sh | x' "$2" "$1"; }

assert_eq "[OS1] (fixture) both parts are due build's status" "$_dp $_rq" "$(jq -r '.due | join(" ")' <<< "$_msg")"
_p1="$(_probs "LOOP_COMPLETE")"
assert_eq "[OS1] no status on a part it sees: asked again, naming it" "yes|yes" "$(_owed "$_dp" "$_p1")|$(_owed "$_rq" "$_p1")"
_p2="$(_probs "$_dp: holds — read once in main"$'\n'"$_rq: holds — -h prints it")"
assert_eq "[OS2] its status on each: nothing owed" "no|no" "$(_owed "$_dp" "$_p2")|$(_owed "$_rq" "$_p2")"
_p3="$(_probs "$(_fnd "$_dp" "the part reads it twice")"$'\n\n'"$_rq: holds — -h prints it")"
assert_eq "[OS3] a finding about the part instead: nothing owed" "no|no" "$(_owed "$_dp" "$_p3")|$(_owed "$_rq" "$_p3")"
_p4="$(_probs "$(_fnd "$_rq" "help is not asked for")")"
assert_eq "[OS4] a finding about another record: the part is still owed" "yes|no" "$(_owed "$_dp" "$_p4")|$(_owed "$_rq" "$_p4")"

# A stand-in hold as a lens's: each new finding is about the record named in
# _HOLD_ABOUT (a lens reads it off its quote).
# Each ends, as every stage's hold does, with the library's holdout.
_hout() { _zb_rec_hold_split "$(jq -r "$_ZB_REC_HOLD_JQ"'{ops: .} | holdout([])' <<< "$1")"; }
_hold() { _hout "$(jq -c --arg a "$_HOLD_ABOUT" 'map(if .op == "new" then .fields.about = $a else . end)' <<< "$1")"; }
# Decision: every quote is checked when it is given (ADR-077 §9); these replies quote nothing, so a quote of no file costs no re-ask here.
_ask() { printf x >> "$T/calls"; printf 'BUFLAG: open — the part reads it twice\ntype: own-check\nfix: design-part\ncheck: the step\n\n%s: holds — -h prints it' "$_rq"; }
# Its check call, whose finding (own-check) the hold gives its about; a handed finding names its own (ADR-067 §5).
_take() { : > "$T/calls"; ZBUILD_ROUTE_CALL=check zb_rec_reply_take "$A/build-output.json" "$_msg" "$ST" _ask "the prompt" _hold > /dev/null 2>&1; _tk="$?|$(wc -c < "$T/calls" | tr -d ' ')"; }
_HOLD_ABOUT="$_dp"; _take; _o5="$_tk"
assert_eq "[OS5] the hold names the part: written, asked once" "0|1" "$_o5"
assert_eq "[OS5] ...the finding is about the part" "$_dp" "$(jq -r '[.records[] | select(.kind == "finding")][0].fields.about' "$A/build-output.json")"
mv "$A/build-output.json" "$T/os5-output.json"
_HOLD_ABOUT="$_rq"; _take; _o6="$_tk"
assert_eq "[OS6] the hold names another record: asked again, then unusable" "2|2" "$_o6"
assert_eq "[OS6] ...naming the part" "yes" "$(_owed "$_dp" "$_ZB_REC_TAKE_WHY")"
assert_eq "[OS6] ...what read is written even so (#2798): the status given stands" "holds" \
    "$(jq -r --arg r "$_rq" '[.answers[] | select(.id == $r)][-1].state' "$A/build-output.json" 2>/dev/null)"
mv "$A/build-output.json" "$T/os6-output.json"

# The holds below are the stage's hook, passed to the take as a lens passes _rl_hold.
_drop() { _hout "$(jq -c 'map(select(.op != "new"))' <<< "$1")"; }
_tonote() { _hout "$(jq -c 'map(if .op == "new" then .fields.type = "note" else . end)' <<< "$1")"; }
_ask9() { printf x >> "$T/calls"; printf '%s\n\n%s: holds — -h prints it' "$(_fnd "$_dp" "the part reads it twice")" "$_rq"; }
for _h9 in _drop _tonote; do
    : > "$T/calls"; zb_rec_reply_take "$T/os9-$_h9.json" "$_msg" "$ST" _ask9 "the prompt" "$_h9" > /dev/null 2>&1
    assert_eq "[OS9] the hold ($_h9) keeps no finding about the part: asked again, then unusable" "2|2" "$?|$(wc -c < "$T/calls" | tr -d ' ')"
    assert_eq "[OS9] ...naming the part" "yes" "$(_owed "$_dp" "$_ZB_REC_TAKE_WHY")"
done

# A due status on a line left out is still due (#2798, red-team review): the
# hold, which ends in holdout as every stage's does, is told it is due.
_hpass() { _hout "$1"; }
for _r14 in "$_dp: holdz — read once" "$_dp: holds — read once"$'\n'"nokey: x"; do
    _ask14() { printf x >> "$T/calls"; printf '%s\n\n%s: holds — -h prints it' "$_r14" "$_rq"; }
    : > "$T/calls"; zb_rec_reply_take "$T/os14-$RANDOM.json" "$_msg" "$ST" _ask14 "the prompt" _hpass > /dev/null 2>&1
    assert_eq "[OS14] a due status on a line left out (${_r14%%$'\n'*}…) is still due: unusable, naming it" "2|yes" "$?|$(_owed "$_dp" "$_ZB_REC_TAKE_WHY")"
done

_f7=""; zb_rec_new_v _f7 "$A/build-output.json" build finding BUSEEN "the part reads it twice" \
    "$(jq -cn --arg a "$_dp" '{about: $a, fix: "design-part"}')" > /dev/null
zb_test_index_dir "$A"
_m7="" _fl7=(); zb_stage_msg_v _m7 _fl7 build "$REPO_ROOT/config/stages/build.yaml" "$A/build-output.json"
assert_eq "[OS7] its own open finding about the part: only the other is due" "$_rq" "$(jq -r '.due | join(" ")' <<< "$_m7")"
# OS16: an id inside a sentence of its own record never counts (ADR-077 §6).
_f16=""; zb_rec_new_v _f16 "$A/build-output.json" build finding BUWORD "the part reads it again" \
    "$(jq -cn --arg a "$_dp" --arg r "$_rq" '{about: $a, fix: "design-part", check: ("the part beside " + $r + " reads it")}')" > /dev/null
zb_test_index_dir "$A"
_m16="" _fl16=(); zb_stage_msg_v _m16 _fl16 build "$REPO_ROOT/config/stages/build.yaml" "$A/build-output.json"
assert_eq "[OS16] its own finding naming the other part only inside a sentence: the other is still due" "$_rq" "$(jq -r '.due | join(" ")' <<< "$_m16")"
# OS8: a lens (it may raise notes and questions) is shown build's change.
L="$REPO_ROOT/config/stages/lens-correctness.yaml"
ZBUILD_RECORDS_SEEN="" ZBUILD_RECORDS_MAKERS=""
zb_records_seen_v ZBUILD_RECORDS_SEEN "$ZBUILD_PLUGINS_ROOT" "$REPO_ROOT/config/stages/build.yaml" "$L"
zb_records_makers_v ZBUILD_RECORDS_MAKERS "$ZBUILD_PLUGINS_ROOT" "$REPO_ROOT/config/stages/build.yaml" "$L"
_ch="$(zb_test_change_record "$A" core/x.sh)"
zb_test_index_dir "$A"
_m8="" _fl8=(); zb_stage_msg_v _m8 _fl8 lens-correctness "$L" "$A/lens-correctness-output.json"
assert_eq "[OS8] (fixture) build's change is due the lens's status" "$_ch" "$(jq -r '.due | join(" ")' <<< "$_m8")"
for _ty in question note; do
    _f8=""; zb_rec_new_v _f8 "$A/lens-correctness-output.json" lens-correctness finding "LC$(tr a-z A-Z <<< "${_ty:0:3}")" "x is read twice" \
        "$(jq -cn --arg a "$_ch" --arg t "$_ty" '{about: $a, fix: "change", type: $t, quote: "core/x.sh | x"} + (if $t == "note" then {severity: "low", introduced: false} else {} end)')" > /dev/null \
        || echo "OS8 fixture: the $_ty was not written" >&2
    zb_test_index_dir "$A"
    _m8="" _fl8=(); zb_stage_msg_v _m8 _fl8 lens-correctness "$L" "$A/lens-correctness-output.json"
    assert_eq "[OS8] the lens's own open $_ty about the change: the change is still due" "$_ch" "$(jq -r '.due | join(" ")' <<< "$_m8")"
    mv "$A/lens-correctness-output.json" "$T/os8-$_ty.json"
done

# OS10: build answers the step with its change, as its prompt asks (build's
# take: a new record of its is a change unless it says otherwise).
_ask10() { printf x >> "$T/calls"; printf 'BUSTEP: done — reads the flag once in main\nstep: %s\n\n%s: holds — -h prints it' "$_dp" "$_rq"; }
for _h10 in _hout ""; do
    : > "$T/calls"; zb_rec_reply_take "$T/os10-${_h10:-none}.json" "$_msg" '{"by":"build","prefix":"BU","creates":["change","finding"],"edits":true}' _ask10 "the prompt" $_h10 > /dev/null 2>&1
    assert_eq "[OS10] a change naming the step is its status on it (hold: ${_h10:-none}): written, asked once" "0|1" "$?|$(wc -c < "$T/calls" | tr -d ' ')"
done

# OS11: the id only in free text: a finding about the other part whose check
# names it; a change for no step whose quote holds it.
_p11="$(_probs "$(printf 'BUFLAG: open — help is not asked for\ntype: own-check\nabout: %s\nfix: design-part\ncheck: unrelated to %s\nquote: core/x.sh | x' "$_rq" "$_dp")")"
assert_eq "[OS11] a finding whose check names the part: the part is still owed" "yes" "$(_owed "$_dp" "$_p11")"
_ask11() { printf x >> "$T/calls"; printf 'BUSTEP: done — tidied spacing\nquote: core/x.sh | # %s\n\n%s: holds — -h prints it' "$_dp" "$_rq"; }
for _h11 in _hout ""; do
    : > "$T/calls"; zb_rec_reply_take "$T/os11-${_h11:-none}.json" "$_msg" '{"by":"build","prefix":"BU","creates":["change","finding"],"edits":true}' _ask11 "the prompt" $_h11 > /dev/null 2>&1
    assert_eq "[OS11] a change whose quote holds the part's id, for no step (hold: ${_h11:-none}): asked again, then unusable" "2|2" "$?|$(wc -c < "$T/calls" | tr -d ' ')"
    assert_eq "[OS11] ...naming the part" "yes" "$(_owed "$_dp" "$_ZB_REC_TAKE_WHY")"
done

# OS12: build already has its change for the step (OS7's finding moved away).
mv "$A/build-output.json" "$T/os7-output.json"
_c12=""; zb_rec_new_v _c12 "$A/build-output.json" build change BUSTEP "reads the flag once" \
    "$(jq -cn --arg s "$_dp" '{step: $s, quote: "core/x.sh | x"}')" > /dev/null || echo "OS12 fixture: build's change not written" >&2
zb_test_index_dir "$A"
_m12="" _fl12=(); zb_stage_msg_v _m12 _fl12 build "$REPO_ROOT/config/stages/build.yaml" "$A/build-output.json"
_ask12() { printf x >> "$T/calls"; printf '%s: open — reads the flag once, now in main\n\n%s: holds — -h prints it' "$_c12" "$_rq"; }
for _h12 in _hout ""; do
    cp "$A/build-output.json" "$T/os12-${_h12:-none}.json"
    : > "$T/calls"; zb_rec_reply_take "$T/os12-${_h12:-none}.json" "$_m12" '{"by":"build","prefix":"BU","creates":["change","finding"],"edits":true}' _ask12 "the prompt" $_h12 > /dev/null 2>&1
    assert_eq "[OS12] its own change for the step, reworded (hold: ${_h12:-none}): written, asked once" "0|1" "$?|$(wc -c < "$T/calls" | tr -d ' ')"
done

# OS15 (#2798, red-team review): a record left out pays no status (the message
# from before build had a change for the step, so the step is owed): its own
# change reworded with a bad field under it no longer says the step; a field
# line in capitals is the record's own, so the bad line under it costs the whole finding.
_ask15a() { printf x >> "$T/calls"; printf '%s: open — reads the flag once, now in main\nnokey: x\n\n%s: holds — -h prints it' "$_c12" "$_rq"; }
_ask15b() { printf x >> "$T/calls"; printf 'BUFLAG: open — the part reads it twice\ntype: own-check\nABOUT: %s\nfix: design-part\ncheck: the step\nquote: core/x.sh | x\nnokey: x\n\n%s: holds — -h prints it' "$_dp" "$_rq"; }
for _a15 in _ask15a _ask15b; do
    cp "$A/build-output.json" "$T/os15-$_a15.json"; : > "$T/calls"
    zb_rec_reply_take "$T/os15-$_a15.json" "$_msg" '{"by":"build","prefix":"BU","creates":["change","finding"],"edits":true}' "$_a15" "the prompt" _hout > /dev/null 2>&1
    assert_eq "[OS15] a record left out ($_a15) pays no status: unusable, the step still owed" "2|yes" "$?|$(_owed "$_dp" "$_ZB_REC_TAKE_WHY")"
done

# OS13: build's change with no step; the reply fills its step.
mv "$A/build-output.json" "$T/os12-output.json"
_c13=""; zb_rec_new_v _c13 "$A/build-output.json" build change BUSTEP "reads the flag once" '{"quote": "core/x.sh | x"}' > /dev/null || echo "OS13 fixture: build's change not written" >&2
zb_test_index_dir "$A"
_m13="" _fl13=(); zb_stage_msg_v _m13 _fl13 build "$REPO_ROOT/config/stages/build.yaml" "$A/build-output.json"
cp "$A/build-output.json" "$T/os13-output.json"
_ask13() { printf x >> "$T/calls"; printf '%s: open — reads the flag once, now in main\nstep: %s\n\n%s: holds — -h prints it' "$_c13" "$_dp" "$_rq"; }
: > "$T/calls"; zb_rec_reply_take "$T/os13-output.json" "$_m13" '{"by":"build","prefix":"BU","creates":["change","finding"],"edits":true}' _ask13 "the prompt" > /dev/null 2>&1
assert_eq "[OS13] its own change given the step by a field line: written, asked once, the step its" "0|1|$_dp" \
    "$?|$(wc -c < "$T/calls" | tr -d ' ')|$(jq -r --arg c "$_c13" '.records[] | select(.id == $c) | .fields.step' "$T/os13-output.json")"

# OS17: the loop take; the model is the claude program it starts (ADR-012),
# answering $T/a17 and writing nothing.
mkdir -p "$T/bin" "$T/repo17"; git -C "$T/repo17" init -q
printf '#!/usr/bin/env bash\ncat > /dev/null\njq -n --rawfile r "%s" %s\n' "$T/a17" \
    "'{type:\"result\",result:\$r,usage:{input_tokens:5,output_tokens:3}}'" > "$T/bin/claude"
chmod +x "$T/bin/claude"; printf 'the prompt\n' > "$T/p17"; _n17=0
for _a17 in 'I added it to the reply file.' 'NOTE: I added it to the reply file.'; do
    _n17=$((_n17 + 1)); printf '%s\n\nLOOP_COMPLETE\n' "$_a17" > "$T/a17"
    cp "$A/build-output.json" "$T/os17-$_n17.json"; printf '%s: holds — read once in main\n' "$_dp" > "$T/r17"
    _o17="$(PATH="$T/bin:$PATH" bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/core/event-bus/event-bus.sh"
        source "$1/core/router/route.sh" >/dev/null 2>&1; source "$1/scripts/lib/record-takes.sh"
        export ZBUILD_CURRENT_STAGE=build ZBUILD_SCOPE_OVERRIDE=1
        zb_rec_loop_take "$2" "$3" "{\"by\":\"build\",\"prefix\":\"BU\",\"creates\":[\"change\",\"finding\"],\"edits\":true}" "" \
            "$4" "$5" "$6" T2 "$7" >/dev/null 2>&1; printf "%s|%s" "$?" "$_ZB_LOOP_TAKE_FAIL"' \
        _ "$REPO_ROOT" "$T/os17-$_n17.json" "$_m13" "$T/repo17" "$A" "$T/p17" "$T/r17")"
    assert_eq "[OS17] answered \"$_a17\": unusable, and the status it gave is written" "1|unusable|holds" \
        "$_o17|$(jq -r --arg r "$_dp" '[.answers[]? | select(.id == $r)][-1].state // "none"' "$T/os17-$_n17.json")"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
