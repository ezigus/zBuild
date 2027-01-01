#!/usr/bin/env bash
# tests/unit/loop-waits-test.sh — a loop ends by the records, never by a verdict
# (audit C1, ADR-077; decided with the user 2026-12-12).
#
# Why: a loop ends when nothing open waits on a stage in it — no open finding
# meant for one of its stages, and no record waiting for one of its stages to
# state its status. zb_loop_waits_v says what waits, read from the run's records
# files as the input index lists them (by declared type). Files are made by the
# library's writers, as the real stages write them.
#
# LW1 [change] no records files: nothing waits
# LW2 [change] a record no stage has stated its status on waits on the loop's
#              stages that see its kind; a loop without them has nothing waiting
# LW3 [change] once each stage that sees it has stated its status: nothing waits
# LW4 [change] an open finding waits on the stage it is meant for (the creator
#              of the kind it names) until its raiser closes it
# LW5 [change] a record that waits only on a stage outside the loop does not
#              keep the loop going
# LW6 [change] a records file that cannot be read: rc 1, naming it — never
#              read as nothing waiting
# LW7 [change] the run's stages cannot be known (no template): rc 1 — never
#              read as nothing waiting
# LW9 [change] once a stage it is meant for has answered it, an open finding
#              waits on its raiser, not on that stage: a finding a stage of an
#              outer loop raised does not keep an inner loop that answered it
#              going round
# LW12 [change] (review) the raiser is the stage that raised it, by its id's
#              prefix: a review lens's finding build answered waits on the
#              review-lens stage, not on its records file's writer name
# LW13 [change] (audit C4) the run's records counted: open means not done, so
#              a record every stage that sees it has stated is not open
# LW11 [change] the same records read again (the run's end right after its
#              last loop's check) cost no jq: the answer is the last one;
#              a file that changed is read again (ADR-065: budgets only go down);
#              bytes after a NUL, or a link, are never the same records
# LW14 [change] (decided with the user 2026-12-14) not-mine is never an answer
#              (only a current one re-points: one given before the raiser raised
#              it again no longer counts):
#              the finding re-points to the makers of the kind the answer
#              names and waits on them; once one of them answers it (fixed or
#              wrong), it waits on its raiser. Which words answer and which
#              re-point is the kind file's (config/records/finding.json).
# LW22 [change] a measured field written again voids no status (ADR-077 §5.4)
# LW21 [change] a field the kind measures again on every run is no input to
#              the next round (ADR-021 §4)
# LW20 [guard] an open finding stays its maker's word after what it is about
#              changes (ADR-077 §6)
# LW16 [change] a stage's own record naming another, no finding, counts as its
#              word only since that record's latest change (ADR-077 §6 §7)
# LW17 [change] ...nor a record of the stage's own in a gone state (removed)
# LW18 [change] ...nor one stamped by an older engine, with no time in its stamp
# LW19 [change] a round's input holds what each record waits on (ADR-021 §4)
# LW15 [change] a not-mine that names no kind another stage makes (no fix, or
#              its own kind) re-points nowhere: the finding still waits on the
#              stage it was meant for
# LW8 [change] the library loads what it reads the records with: in a shell
#              that has sourced only it, an open finding is found waiting
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../core/pipeline/loop-waits.sh
source "$REPO_ROOT/core/pipeline/loop-waits.sh"

print_test_header "a loop ends by the records (audit C1, ADR-077)"
setup_test_env "loop-waits"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1 ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
# The run's stages, as the runner's loaded template holds them.
# shellcheck disable=SC2034
_TPL_STAGES=(intake design test-author build test issue-acceptance)
SD="$T/state"; A="$SD/artifacts"; mkdir -p "$A"
_tr="" _fi="" _rq="" _ch=""
# What waits is a set: its lines sorted, so no assertion holds the order the
# records files happen to be read in (#2754).
_set() { [[ -n "$1" ]] || return 0; local _s; _s="$(LC_ALL=C sort <<< "$1")"; printf '%s' "${_s//$'\n'/;}"; }
_waits() { local _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$SD" "$@"; local _rc=$?; printf '%s|%s' "$_rc" "$(_set "$_w")"; }
_ans() { zb_rec_answer "$1" "$2" "$(zb_rec_message engine "$2" "$3" "$3" "$5")" "$3" "$4" "checked" '{}' "$5" > /dev/null; }

# ── LW1 ──────────────────────────────────────────────────────────────────────
assert_eq "[LW1] no records files: nothing waits" "0|" "$(_waits build test)"

# ── LW2 ──────────────────────────────────────────────────────────────────────
zb_rec_new_v _tr "$A/test-author-output.json" test-author test TAFLAG "the flag prints its value" > /dev/null
assert_eq "[LW2] a test no stage has stated its status on waits on the loop's stages that see it" \
    "0|$_tr build test" "$(_waits design test-author build test)"
assert_eq "[LW2] a loop without those stages has nothing waiting" "0|" "$(_waits design)"

# ── LW3 ──────────────────────────────────────────────────────────────────────
_ans "$A/build-output.json" build "$_tr" holds "$A/test-author-output.json"
assert_eq "[LW3] one stage has stated it: it waits on the other" "0|$_tr test" "$(_waits design test-author build test)"
_ans "$A/test-output.json" test "$_tr" holds "$A/test-author-output.json"
assert_eq "[LW3] every stage that sees it has stated it: nothing waits" "0|" "$(_waits design test-author build test)"
_cnt=""; zb_run_records_count_v _cnt "$ZBUILD_PLUGINS_ROOT" "$SD"
assert_eq "[LW13] a done record is not counted open" "0 of 1 records open" "$_cnt"

# ── LW4 ──────────────────────────────────────────────────────────────────────
_ch="$(zb_test_change_record "$A" core/flag.sh)"
_ans "$A/test-output.json" test "$_ch" holds "$A/build-output.json"
zb_rec_new_v _fi "$A/test-output.json" test finding TEFAIL "the flag's test fails" \
    "$(jq -cn --arg i "$_ch" '{about: $i, fix: "change"}')" > /dev/null
assert_eq "[LW4] an open finding waits on the stage it is meant for" "0|$_fi build" "$(_waits design test-author build test)"
assert_eq "[LW4] a loop without that stage: it does not wait on it" "0|" "$(_waits design test-author)"
zb_rec_move "$A/test-output.json" test "$_fi" closed
assert_eq "[LW4] closed by its raiser: nothing waits" "0|" "$(_waits design test-author build test)"

# ── LW5 ──────────────────────────────────────────────────────────────────────
zb_rec_new_v _rq "$A/intake-output.json" intake requirement RQFLAG "print the flag's value" > /dev/null
for _s in design test-author; do _ans "$A/$_s-output.json" "$_s" "$_rq" holds "$A/intake-output.json"; done
assert_eq "[LW5] a requirement waiting only on a stage outside the loop does not keep it going" \
    "0|" "$(_waits design test-author build test)"
# (issue-acceptance sees the change since #2737: LW1's change waits on it too)
assert_eq "[LW5] ...and waits on that stage in a loop that holds it" \
    "0|BUWORK-1 issue-acceptance;$_rq issue-acceptance" "$(_waits test-author build test issue-acceptance)"

# ── LW9 ──────────────────────────────────────────────────────────────────────
_fi9=""; _ch9="$(zb_test_change_record "$A" core/other.sh)"
zb_rec_new_v _fi9 "$A/test-output.json" test finding TEOTH "the other test fails" \
    "$(jq -cn --arg i "$_ch9" '{about: $i, fix: "change"}')" > /dev/null
assert_eq "[LW9] open, not answered: it waits on build" "0|$_fi9 build" "$(_waits design test-author build)"
_ans "$A/build-output.json" build "$_fi9" fixed "$A/test-output.json"
assert_eq "[LW9] build answered it: a loop without its raiser has nothing waiting" "0|" "$(_waits design test-author build)"
_w9="$(_waits design test-author build test)"
assert_contains "[LW9] ...it waits on its raiser, test" "$_w9" "$_fi9 test"
grep -qF -- "$_fi9 build" <<< "$_w9" && assert_fail "[LW9] ...and no longer on build" "$_w9" || assert_pass "[LW9] ...and no longer on build"
zb_rec_move "$A/test-output.json" test "$_fi9" closed

# ── LW12 ─────────────────────────────────────────────────────────────────────
_lr12="$A/lens-correctness-output.json"; _fi12=""
zb_rec_new_v _fi12 "$_lr12" lens-correctness finding LCWIPE "an empty name wipes the folder" \
    "$(jq -cn --arg i "$_ch9" '{type: "finding", severity: "high", category: "logic", introduced: true, trigger: "an empty name", about: $i, fix: "change", outcome: "no case of it happens", quote: "core/other.sh | x"}')" > /dev/null
# The shipped template's map group names each lens's records file.
_w12="$( unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
    source "$REPO_ROOT/core/pipeline/template.sh"; load_template "$REPO_ROOT/config/templates/simple.yaml" > /dev/null 2>&1
    _ans "$A/build-output.json" build "$_fi12" fixed "$_lr12"
    _waits build review_lenses )"
# (each lens sees the change and the tests since #2737: those wait on every lens,
# but the change its own finding is about waits on no lens that raised one: that
# finding is its word on it, ADR-077 §6)
_l12="lens-security lens-performance lens-red-team lens-correctness lens-tests lens-scope lens-sre lens-rules"
assert_eq "[LW12] build answered a lens's finding: it waits on the lens stage, not on build" \
    "0|$(_set "BUWORK-1 $_l12"$'\n'"$_ch9 ${_l12/ lens-correctness/}"$'\n'"TAFLAG-1 $_l12"$'\n'"RQFLAG-1 lens-scope"$'\n'"$_fi12 lens-correctness")" "$_w12"
zb_rec_move "$_lr12" lens-correctness "$_fi12" closed

# ── LW11 ─────────────────────────────────────────────────────────────────────
_jqn11() { : > "$T/jqn"; ( jq() { printf 'x\n' >> "$T/jqn"; command jq "$@"; }; _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$SD" "$@"; printf '%s' "$_w" > "$T/w11" ); grep -c x "$T/jqn" || true; }
_fi11=""; zb_rec_new_v _fi11 "$A/test-output.json" test finding TEELEV "the eleventh test fails" \
    "$(jq -cn --arg i "$_ch9" '{about: $i, fix: "change"}')" > /dev/null
_n1="$(_jqn11 design test-author build)"
zb_loop_waits_v _w11 "$ZBUILD_PLUGINS_ROOT" "$SD" design test-author build > /dev/null
_n2="$(_jqn11 design test-author build)"
assert_eq "[LW11] the same records again: no jq" "0" "$_n2"
assert_contains "[LW11] ...the same answer" "$(cat "$T/w11")" "$_fi11 build"
zb_rec_move "$A/test-output.json" test "$_fi11" closed
_n3="$(_jqn11 design test-author build)"
assert_eq "[LW11] a file changed: read again" "yes" "$([[ "$_n3" -gt 0 ]] && echo yes || echo no)"
assert_eq "[LW11] ...and the answer is the new one" "no" "$(grep -q "$_fi11" "$T/w11" && echo yes || echo no)"
# (C1 review) bytes after a NUL, or a link in the file's place, are never the
# same records: the file is read again, and cannot be used.
zb_loop_waits_v _w11 "$ZBUILD_PLUGINS_ROOT" "$SD" design test-author build > /dev/null
cp "$A/test-output.json" "$T/tr11"; printf '\0{"garbage":' >> "$A/test-output.json"
_rc11=0; zb_loop_waits_v _w11 "$ZBUILD_PLUGINS_ROOT" "$SD" design test-author build > /dev/null 2>&1 || _rc11=$?
assert_eq "[LW11] a NUL and more after the last check: not the same records, cannot be used" "1" "$_rc11"
cp "$T/tr11" "$A/test-output.json"
zb_loop_waits_v _w11 "$ZBUILD_PLUGINS_ROOT" "$SD" design test-author build > /dev/null
mv "$A/test-output.json" "$T/tr11b"; ln -s "$T/tr11b" "$A/test-output.json"
_rc11=0; zb_loop_waits_v _w11 "$ZBUILD_PLUGINS_ROOT" "$SD" design test-author build > /dev/null 2>&1 || _rc11=$?
assert_eq "[LW11] a link in the file's place: cannot be used" "1" "$_rc11"
rm -f "$A/test-output.json"; mv "$T/tr11b" "$A/test-output.json"

# ── LW6 ──────────────────────────────────────────────────────────────────────
printf '{not json' > "$A/test-output.json"
_w6=""; zb_loop_waits_v _w6 "$ZBUILD_PLUGINS_ROOT" "$SD" design test-author build test; _rc6=$?
assert_eq "[LW6] a records file that cannot be read: rc 1, nothing taken as waiting on no one" "1|" "$_rc6|$_w6"
assert_contains "[LW6] ...naming it" "${_ZB_LOOP_WAITS_WHY:-}" "test-output.json"
# Audit C2: the why reaches stop reasons and the status comment — the file's
# name, never the folder it is in (a local run's home folder).
if [[ "${_ZB_LOOP_WAITS_WHY:-}" == *"$A"* ]]; then assert_fail "[LW6] ...by its name, without its folder" "$_ZB_LOOP_WAITS_WHY"
else assert_pass "[LW6] ...by its name, without its folder"; fi

# ── LW7 ──────────────────────────────────────────────────────────────────────
zb_rec_new_v _fi "$A/build-output.json" build finding BUOPEN "an open finding for test" \
    "$(jq -cn --arg i "$_tr" '{about: $i, fix: "test"}')" > /dev/null
# LW6 left test's file unreadable: gone, so only sound records (made by the
# writer) remain, and the template alone decides.
rm -f "$A/test-output.json"
_w7=""; ( zb_loop_waits_v _w7 "$ZBUILD_PLUGINS_ROOT" "$SD" test-author build test; printf '%s|%s' "$?" "$_w7" ) > "$T/lw7c.out"
assert_eq "[LW7] control: with the template known, the same records read (rc 0)" "0" "$(_c="$(cat "$T/lw7c.out")"; printf '%s' "${_c%%|*}")"
_w7=""; ( unset _TPL_STAGES ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS; _TPL_SOURCE_FILE="$T/no-template.yaml"
    zb_loop_waits_v _w7 "$ZBUILD_PLUGINS_ROOT" "$SD" test-author build test; printf '%s|%s' "$?" "$_w7" ) > "$T/lw7.out"
assert_eq "[LW7] the run's stages cannot be known: rc 1, never nothing waiting" "1|" "$(cat "$T/lw7.out")"

# ── LW8 ──────────────────────────────────────────────────────────────────────
mkdir -p "$T/lw8/artifacts"
zb_rec_new_v _fi "$T/lw8/artifacts/test-output.json" test finding TEOPEN "an open finding for build" \
    '{"fix": "change"}' > /dev/null
_lw8="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" PATH="$PATH" HOME="$HOME" ZBUILD_PLUGINS_ROOT="$ZBUILD_PLUGINS_ROOT" bash -c '
    source "$1/core/pipeline/loop-waits.sh"; _TPL_STAGES=(build test)
    _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$2" build test; printf "%s|%s" "$?" "$_w"' _ "$REPO_ROOT" "$T/lw8" 2>&1)"
assert_eq "[LW8] loop-waits.sh alone reads the records: the open finding waits on build" "0|TEOPEN-1 build" "$_lw8"


# ── LW14 ─────────────────────────────────────────────────────────────────────
mkdir -p "$T/lw14/artifacts"; _a14="$T/lw14/artifacts"; _f14="" _c14=""
_c14="$(zb_test_change_record "$_a14" core/x.sh)"
zb_rec_new_v _f14 "$_a14/test-output.json" test finding TENOTM "the change breaks the flag" \
    "$(jq -cn --arg i "$_c14" '{about: $i, fix: "change"}')" > /dev/null
# The change waits on no stage for test: its own finding about it is its word on it (ADR-077 §6).
_w14() { local _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$T/lw14" design build test; local _rc=$?; printf '%s|%s' "$_rc" "$(_set "$_w")"; }
assert_eq "[LW14] meant for build (the change's maker): it waits on build" "0|$_f14 build" "$(_w14)"
zb_rec_answer "$_a14/build-output.json" build "$(zb_rec_message engine build "$_f14" "$_f14" "$_a14/test-output.json")" \
    "$_f14" not-mine "the design part must change" '{"fix": "design-part"}' "$_a14/test-output.json" > /dev/null
assert_eq "[LW14] build answered not-mine, fix: design-part: it waits on design, not on its raiser" "0|$_f14 design" "$(_w14)"
zb_rec_answer "$_a14/design-output.json" design "$(zb_rec_message engine design "$_f14" "$_f14" "$_a14/test-output.json")" \
    "$_f14" fixed "the part now says it" '{}' "$_a14/test-output.json" > /dev/null
assert_eq "[LW14] design answered fixed: it waits on its raiser" "0|$_f14 test" "$(_w14)"
# The raiser judges it still stands (its test still fails): every answer
# before that move is no longer current, not-mine too (lens review on D-1). A
# closed finding is never reopened (D-3), so standing is the raiser's move.
zb_rec_move "$_a14/test-output.json" test "$_f14" confirmed > /dev/null
assert_eq "[LW14] still stands: an earlier not-mine no longer counts, it waits on build" "0|$_f14 build" "$(_w14)"

# ── LW15 ─────────────────────────────────────────────────────────────────────
# A not-mine that names no kind another stage makes re-points nowhere: the
# finding still waits on the stage it was meant for (red-team review on D-1).
for _nf in "" change; do
    mkdir -p "$T/lw15$_nf/artifacts"; _a15="$T/lw15$_nf/artifacts"; _f15="" _c15=""
    _c15="$(zb_test_change_record "$_a15" core/x.sh)"
    zb_rec_new_v _f15 "$_a15/test-output.json" test finding TENOTM "the change breaks the flag" \
        "$(jq -cn --arg i "$_c15" '{about: $i, fix: "change"}')" > /dev/null
    zb_rec_answer "$_a15/build-output.json" build "$(zb_rec_message engine build "$_f15" "$_f15" "$_a15/test-output.json")" \
        "$_f15" not-mine "not mine" "$(jq -cn --arg f "$_nf" 'if $f == "" then {} else {fix: $f} end')" "$_a15/test-output.json" > /dev/null
    _w15=""; zb_loop_waits_v _w15 "$ZBUILD_PLUGINS_ROOT" "$T/lw15$_nf" design build test
    assert_eq "[LW15] not-mine naming ${_nf:-no kind}: it still waits on build" "$(_set "$_f15 build")" "$(_set "$_w15")"
done

# ── LW16 ─────────────────────────────────────────────────────────────────────
# A stage's own record naming another (no finding) is its word on it only since
# that record's latest change, as an answer is (ADR-077 §6 §7): design
# rewording a step after build's change names it waits on build again.
mkdir -p "$T/lw16/artifacts"; _a16="$T/lw16/artifacts"; _s16="" _c16=""
zb_rec_new_v _s16 "$_a16/design-output.json" design design-part DSSTEP "read the flag once" '{"type": "step", "areas": ["core"], "serves": ["DSSPEC-1"], "work": ["the change — serves DSSPEC-1"]}' > /dev/null
zb_rec_new_v _c16 "$_a16/build-output.json" build change BUWORK "the change to core/x.sh" \
    "$(jq -cn --arg s "$_s16" '{files: ["core/x.sh"], step: $s}')" > /dev/null
_w16() { local _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$T/lw16" build; printf '%s' "$(_set "$_w")"; }
assert_eq "[LW16] build's change naming the step is its word on it" "" "$(_w16)"
zb_rec_apply "$_a16/design-output.json" design "$(jq -cn --arg i "$_s16" '[{op: "reword", id: $i, at: "proposed", note: {text: "read the flag once, at start"}}]')" > /dev/null
assert_eq "[LW16] ...until design rewords the step: it waits on build again" "$_s16 build" "$(_w16)"

# ── LW20 ─────────────────────────────────────────────────────────────────────
# An open finding is its maker's word on what it is about while it stands, even
# once that record changed after it: its maker judges it again when it is
# answered (ADR-077 §5.4 §6).
mkdir -p "$T/lw20/artifacts"; _a20="$T/lw20/artifacts"; _c20="" _f20=""
zb_rec_new_v _c20 "$_a20/build-output.json" build change BUWORK "the change to core/x.sh" '{"files": ["core/x.sh"]}' > /dev/null
zb_rec_new_v _f20 "$_a20/test-output.json" test finding TENOTM "the flag test fails" \
    "$(jq -cn --arg i "$_c20" '{about: $i, fix: "change"}')" > /dev/null
zb_rec_apply "$_a20/build-output.json" build "$(jq -cn --arg i "$_c20" '[{op: "reword", id: $i, at: "open", note: {text: "the change to core/x.sh, read once"}}]')" > /dev/null
assert_eq "[LW20] (setup) build reworded the change after the finding" "2" "$(jq '.records[0].history | length' "$_a20/build-output.json")"
_w20=""; zb_loop_waits_v _w20 "$ZBUILD_PLUGINS_ROOT" "$T/lw20" build test
assert_eq "[LW20] the change reworded after test's open finding about it: test is not waited on for it" "$_f20 build" "$(_set "$_w20")"

# ── LW17 ─────────────────────────────────────────────────────────────────────
# A record the stage removed is no word on what it named (its kind's gone states).
mkdir -p "$T/lw17/artifacts"; _a17="$T/lw17/artifacts"; _r17="" _t17=""
zb_rec_new_v _r17 "$_a17/intake-output.json" intake requirement RQFLAG "print the flag's value" > /dev/null
zb_rec_new_v _t17 "$_a17/test-author-output.json" test-author test TAFLAG "the flag prints" \
    "$(jq -cn --arg r "$_r17" '{requirements: [$r], file: "tests/flag-test.sh"}')" > /dev/null
_w17() { local _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$T/lw17" test-author; printf '%s' "$(_set "$_w")"; }
assert_eq "[LW17] test-author's test naming the requirement is its word on it" "" "$(_w17)"
zb_rec_move "$_a17/test-author-output.json" test-author "$_t17" removed > /dev/null
assert_eq "[LW17] ...not once it removed that test: the requirement waits on it again" "$_r17 test-author" "$(_w17)"

# ── LW18 ─────────────────────────────────────────────────────────────────────
# A stamp an older engine wrote starts with no time (its process id): it is no
# later than anything. The stamps are put as that engine wrote them.
mkdir -p "$T/lw18/artifacts"; _a18="$T/lw18/artifacts"; _r18="" _t18=""
zb_rec_new_v _r18 "$_a18/intake-output.json" intake requirement RQFLAG "print the flag's value" > /dev/null
zb_rec_new_v _t18 "$_a18/test-author-output.json" test-author test TAFLAG "the flag prints" \
    "$(jq -cn --arg r "$_r18" '{requirements: [$r], file: "tests/flag-test.sh"}')" > /dev/null
for _f18 in intake:100 test-author:99999; do
    _p18="$_a18/${_f18%%:*}-output.json"
    jq --arg p "${_f18#*:}" '(.records[] | .born, .history[].stamp) |= ($p + "." + (split(".")[1:] | join(".")))' "$_p18" > "$_p18.new" && mv "$_p18.new" "$_p18"
done
_w18() { local _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$T/lw18" test-author; printf '%s' "$(_set "$_w")"; }
assert_eq "[LW18] a naming stamped by an older engine counts for nothing, whatever its process id" "$_r18 test-author" "$(_w18)"

# ── LW19 ─────────────────────────────────────────────────────────────────────
# The next round's input (ADR-021 §4) is what every record waits on too: a
# not-mine answer re-pointing a finding to another kind is a new input.
# shellcheck source=../../core/pipeline/cycle-progress.sh
source "$REPO_ROOT/core/pipeline/cycle-progress.sh"
mkdir -p "$T/lw19/artifacts"; _a19="$T/lw19/artifacts"; _f19=""
_c19="$(zb_test_change_record "$_a19" core/x.sh)"
zb_rec_new_v _f19 "$_a19/test-output.json" test finding TENOTM "the change breaks the flag" \
    "$(jq -cn --arg i "$_c19" '{about: $i, fix: "change"}')" > /dev/null
_nm19() { zb_rec_answer "$_a19/build-output.json" build "$(zb_rec_message engine build "$_f19" "$_f19" "$_a19/test-output.json")" \
    "$_f19" not-mine "another kind must change" "{\"fix\": \"$1\"}" "$_a19/test-output.json" > /dev/null; }
_round19() { local _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$T/lw19" design build test test-author > /dev/null; _cycle_same_input lw19 "$1" 9 && echo same || echo moved; }
_nm19 design-part; _round19 1 > /dev/null; _o19="$(_round19 2)"
_nm19 test; _o19+="|$(_round19 3)"
assert_eq "[LW19] the same records twice: the same input; re-pointed to another kind: a new one" "same|moved" "$_o19"

# ── LW21 ─────────────────────────────────────────────────────────────────────
# A field the kind measures again on every run (a finding's failure) is no
# input: the same finding failing with other words (a temp folder, a time) is
# the same input; its claim worded otherwise is not (ADR-021 §4, ADR-077 §1).
mkdir -p "$T/lw21/artifacts"; _a21="$T/lw21/artifacts"; _f21=""
_c21="$(zb_test_change_record "$_a21" core/x.sh)"
zb_rec_new_v _f21 "$_a21/test-output.json" test finding TEFAIL "the flag test fails" \
    "$(jq -cn --arg i "$_c21" '{about: $i, fix: "change", failure: "expected 0 got 1 (/tmp/tmp.Ab12Cd)"}')" > /dev/null
_round21() { local _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$T/lw21" build test > /dev/null; _cycle_same_input lw21 "$1" 9 && echo same || echo moved; }
_round21 1 > /dev/null
zb_rec_apply "$_a21/test-output.json" test "$(jq -cn --arg i "$_f21" '[{op: "field", id: $i, field: "failure", value: "expected 0 got 1 (/tmp/tmp.Zz98Yy)"}]')" > /dev/null
_o21="$(_round21 2)"
zb_rec_apply "$_a21/test-output.json" test "$(jq -cn --arg i "$_f21" '[{op: "reword", id: $i, at: "open", note: {text: "the flag test fails twice"}}]')" > /dev/null
_o21+="|$(_round21 3)"
assert_eq "[LW21] only the measured failure differs: the same input; the finding reworded: a new one" "same|moved" "$_o21"

# ── LW22 ─────────────────────────────────────────────────────────────────────
# A measured field written again changes nothing a status counts on: an answer
# given before it stands, so the finding still waits on whom it did (ADR-077 §5.4).
mkdir -p "$T/lw22/artifacts"; _a22="$T/lw22/artifacts"; _f22=""
_c22="$(zb_test_change_record "$_a22" core/x.sh)"
zb_rec_new_v _f22 "$_a22/test-output.json" test finding TEFAIL "the slow test is slow" \
    "$(jq -cn --arg i "$_c22" '{about: $i, fix: "change", failure: "took 90 s"}')" > /dev/null
zb_rec_answer "$_a22/build-output.json" build "$(zb_rec_message engine build "$_f22" "$_f22" "$_a22/test-output.json")" \
    "$_f22" fixed "made it faster" "{}" "$_a22/test-output.json" > /dev/null
_round22() { local _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$T/lw22" build test > /dev/null; _W22="$_w"; _cycle_same_input lw22 "$1" 9 && echo same || echo moved; }
_round22 1 > /dev/null
zb_rec_apply "$_a22/test-output.json" test "$(jq -cn --arg i "$_f22" '[{op: "field", id: $i, field: "failure", value: "took 93 s"}]')" > /dev/null
_o22="$(_round22 2)"; _round22 3 > /dev/null
assert_eq "[LW22] the failure measured again after build's answer: the same input, still waiting on test" "same|$_f22 test" "$_o22|$_W22"
assert_eq "[LW22] ...and the record shows the latest measure" "took 93 s" "$(jq -r '.records[0].fields.failure' "$_a22/test-output.json")"

print_test_results
