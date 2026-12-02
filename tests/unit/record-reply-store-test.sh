#!/usr/bin/env bash
# tests/unit/record-reply-store-test.sh — the reply parser and a store that is
# gone, empty, broken or not the one the message came from (#2676 R1, ADR-077
# §6, §8). Moved out of record-reply-race-test.sh to keep each file under 500
# lines (ADR-076); P12–P19 are there, the form and P1–P11 in record-reply-test.sh.
#
# P20 [change] a move made after the message is made, before the take, is
#              named, never undone: the message holds what the prompt showed;
#              a new limit may state its own limit; notes are refused alike;
#              lines under a refused move are not problems (round 9); an
#              empty store file is broken, not empty (round 9, batch 2)
# P21 [change] a field set after the message is made, before the take, is
#              named; lines under every kind of refused record line are not
#              problems; an empty store with no copy kept says so (round 10);
#              a store gone beside an empty copy says to move the copy aside;
#              the parser names a store it cannot open (round 10, batch 2);
#              through a take too; both empty names both; a jq failure or a
#              rules file it cannot open is not the store's (round 11); a
#              carried record the store does not hold is rc 3 before any ask
#              (round 11, batch 2)
# P22 [change] through a take, a message carrying records without seen is
#              refused before any ask; a carried record gone during an ask is
#              the store's, rc 3, never the reply's (round 12, batch 2); so is
#              one gone between the last parse and the write (round 13); a
#              made-up id on both asks stays the reply's, rc 2 (round 14); a
#              record the message does not carry is never named (round 15)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_header "one reply form, one parser: a store that is gone, empty, broken or another (#2676 R1, ADR-077 §6, §8)"
setup_test_env "record-reply-store"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
S="$T/records.json"; _id=""; _ops=""; _probs=""
zb_rec_new_v _id "$S" FNLOCK review_lenses "the lock is not released on error"
zb_rec_new_v _id "$S" RQTIME intake "the run stops at 345 minutes"
_msg="$(zb_rec_message "$S" engine build "FNLOCK-1 RQTIME-1" "FNLOCK-1")"
# The model stand-in runs in a subshell: it counts its calls in a file.
_calls() { local _c=0; [[ -f "$1" ]] && while IFS= read -r _; do _c=$((_c + 1)); done < "$1"; printf '%s' "$_c"; }
# Every message is made by its writer, never by hand (.zbuild/rules.md).
_mm() { zb_rec_message "$1" engine "$2" "${3:-}" "${4:-}"; }

# The store P18 makes, used again here.
_mk18() { _S18="$T/$1.json"; zb_rec_new_v _id "$_S18" FNLOCK review_lenses "x"; zb_rec_new_v _id "$_S18" FNTWO review_lenses "y"
    _M18="$(zb_rec_message "$_S18" engine build "FNLOCK-1 FNTWO-1" "FNLOCK-1 FNTWO-1")"; : > "$T/asks-$1"; }

# ── P20 ──────────────────────────────────────────────────────────────────────
_R20="$T/r20.json"; zb_rec_new_v _id "$_R20" FNLOCK red-team "x"
_m20="$(zb_rec_message "$_R20" engine red-team FNLOCK-1 FNLOCK-1)"
zb_rec_move "$_R20" FNLOCK-1 answered build > /dev/null
: > "$T/asks20"; _ask20() { printf 'x\n' >> "$T/asks20"; printf '%s\n' "$1" > "$T/p20-$(_calls "$T/asks20").txt"; printf 'FNLOCK-1: open — still open\n'; }
zb_rec_reply_take "$_R20" "$_m20" red-team _ask20 "## T" > /dev/null 2>&1; _rc=$?
assert_contains "[P20] a move after the message is made, before the take, is named" "$(cat "$T/p20-2.txt" 2>/dev/null)" "FNLOCK-1 is answered now, not open"
assert_eq "[P20] …the first answer read against what the message showed: asked again, not applied unseen" "2" "$(_calls "$T/asks20")"
zb_rec_reply_ops_v _ops _probs "$T/l20.json" "$(_mm "$T/l20.json" intake)" intake $'LMTIM: open — a limit\nlimit: true'; _rc=$?
assert_eq "[P20] a new limit may state its own limit" "0|" "$_rc|$_probs"
_mk18 s20; zb_rec_reply_ops_v _ops _probs "$_S18" "$_M18" build $'FNLOCK-1: confirmed — a\n  wrapped\nwhy: because\nFNTWO-1: answered — b'
assert_eq "[P20] lines under a refused move are not problems" "line 1: no move for FNLOCK-1 from open to confirmed; moves from open: answered (any), assumed (any), closed (raiser)" "$_probs"

_Z="$T/z20.json"; zb_rec_new_v _id "$_Z" FNLOCK build "x"; zb_rec_new_v _id "$_Z" FNLOCK build "y"
_mZ="$(zb_rec_message "$_Z" engine build FNLOCK-1 FNLOCK-1)"; : > "$_Z"; : > "$T/asksZ"
_askZ() { printf 'x\n' >> "$T/asksZ"; printf 'FNLOCK-1: answered — ok\n'; }
zb_rec_reply_take "$_Z" "$_mZ" build _askZ "## T" > /dev/null 2> "$T/z20.err"; _rc=$?
assert_eq "[P20] an empty store file is broken, not empty: rc 3, naming zb_rec_restore, the model not asked" "3|0|yes" \
    "$_rc|$(_calls "$T/asksZ")|$(grep -q zb_rec_restore "$T/z20.err" && echo yes || echo no)"
zb_rec_reply_ops_v _ops _probs "$_Z" "$_mZ" build 'FNLOCK-1: answered — ok'; _rc=$?
assert_eq "[P20] …and the parser says so too" "2|yes" "$_rc|$([[ "$_probs" == *zb_rec_restore* ]] && echo yes || echo no)"

# ── P21 ──────────────────────────────────────────────────────────────────────
_F21="$T/f21.json"; zb_rec_new_v _id "$_F21" DSLOCK design "a part"
_m21="$(zb_rec_message "$_F21" engine build DSLOCK-1 DSLOCK-1)"
zb_rec_field "$_F21" DSLOCK-1 why '"test-author reason"' test-author > /dev/null; : > "$T/asks21"
_ask21() { printf 'x\n' >> "$T/asks21"; printf '%s\n' "$1" > "$T/p21-$(_calls "$T/asks21").txt"; printf 'DSLOCK-1: done — built\nwhy: build reason\n'; }
zb_rec_reply_take "$_F21" "$_m21" build _ask21 "## T" > /dev/null 2>&1
assert_eq "[P21] a field set after the message is made, before the take, is named and asked again" "2|yes" \
    "$(_calls "$T/asks21")|$(grep -q 'why of DSLOCK-1 was set since it was read' "$T/p21-2.txt" 2>/dev/null && echo yes || echo no)"
_mk18 k21; _skipok=yes
while IFS='|' read -r _reply; do
    zb_rec_reply_ops_v _ops _probs "$_S18" "$(_mm "$_S18" build "FNLOCK-1")" build "${_reply//\\n/$'\n'}"
    _np=0; while IFS= read -r _; do _np=$((_np + 1)); done <<< "$_probs"
    [[ "$_np" == 1 && "$_probs" == "line 1:"* || ( "$_np" == 1 && "$_probs" == "line 2:"* ) ]] || { _skipok=no; printf '    %s => %s\n' "$_reply" "${_probs//$'\n'/ | }"; }
done <<'CASES'
FNTWO-1: answered — a\nwhy: w\n  wrap
FNLOCK-1: answered — a\nFNLOCK-1: answered — b\nwhy: w
FNLOCK-1: answered —\nwhy: w
ZZNEW: open — a\nwhy: w
FNNEW: closed — a\nseverity: high
FNNEW: open —\nseverity: high
FNLOCK-1: Answered — a\nwhy: w\n  wrap
CASES
assert_eq "[P21] lines under every kind of refused record line are not problems: one problem each" "yes" "$_skipok"
_E21="$T/e21.json"; : > "$_E21"
zb_rec_reply_ops_v _ops _probs "$_E21" "$(_mm "$T/none.json" build)" build 'FNNEW: open — x'; _rc=$?
assert_eq "[P21] an empty store with no copy kept says no earlier store is kept, and to move it aside" "2|yes|yes|no" \
    "$_rc|$([[ "$_probs" == *"no earlier store is kept"* ]] && echo yes || echo no)|$([[ "$_probs" == *"move $_E21 aside"* ]] && echo yes || echo no)|$([[ "$_probs" == *zb_rec_restore* ]] && echo yes || echo no)"
_G21="$T/g21.json"; : > "$_G21.bak"
zb_rec_reply_ops_v _ops _probs "$_G21" "$(_mm "$T/none.json" build)" build 'FNNEW: open — x'; _rc=$?
assert_eq "[P21] a store gone beside an empty copy says to move the copy aside, not to restore it" "2|yes|no" \
    "$_rc|$([[ "$_probs" == *"move $_G21.bak aside"* ]] && echo yes || echo no)|$([[ "$_probs" == *zb_rec_restore* ]] && echo yes || echo no)"
_O21="$T/o21.json"; zb_rec_new_v _id "$_O21" FNLOCK build "x"; chmod 000 "$_O21"
zb_rec_reply_ops_v _ops _probs "$_O21" "$(_mm "$T/none.json" build)" build 'FNNEW: open — x'; _rc=$?
chmod 644 "$_O21"
assert_eq "[P21] the parser names a store it cannot open as the store, not jq" "2|yes" "$_rc|$([[ "$_probs" == "the record store $_O21 cannot be read"* ]] && echo yes || echo no)"

_askT21() { printf 'FNNEW: open — x\n'; }
_E22="$T/e22.json"; : > "$_E22"
zb_rec_reply_take "$_E22" "$(_mm "$T/none.json" build)" build _askT21 "## T" > /dev/null 2> "$T/e22.err"; _rc=$?
assert_eq "[P21] through a take, an empty store with no copy says to move it aside, not to restore" "3|yes|no" \
    "$_rc|$(grep -q "move $_E22 aside" "$T/e22.err" && echo yes || echo no)|$(grep -q zb_rec_restore "$T/e22.err" && echo yes || echo no)"
_G22="$T/g22.json"; : > "$_G22.bak"
zb_rec_reply_take "$_G22" "$(_mm "$T/none.json" build)" build _askT21 "## T" > /dev/null 2> "$T/g22.err"; _rc=$?
assert_eq "[P21] through a take, a store gone beside an empty copy says to move the copy aside" "3|yes|no" \
    "$_rc|$(grep -q "move $_G22.bak aside" "$T/g22.err" && echo yes || echo no)|$(grep -q zb_rec_restore "$T/g22.err" && echo yes || echo no)"
_B22="$T/b22.json"; : > "$_B22"; : > "$_B22.bak"
zb_rec_reply_ops_v _ops _probs "$_B22" "$(_mm "$T/none.json" build)" build 'FNNEW: open — x'
assert_eq "[P21] a store and its copy both empty names both to move aside" "yes" "$([[ "$_probs" == *"move $_B22 and $_B22.bak aside"* ]] && echo yes || echo no)"
_R22="$T/r22.json"; zb_rec_new_v _id "$_R22" FNLOCK build "x"
_ZB_REC_RULES="$T/no-rules.json" zb_rec_reply_ops_v _ops _probs "$_R22" "$(_mm "$_R22" build)" build 'FNNEW: open — x'; _rc=$?
assert_eq "[P21] a rules file it cannot open is not the store's" "2|no" "$_rc|$([[ "$_probs" == *"cannot be read"* ]] && echo yes || echo no)"

_A23="$T/a23.json"; _B23="$T/b23.json"; zb_rec_new_v _id "$_A23" FNLOCK build "x"; zb_rec_new_v _id "$_A23" FNLOCK build "y"; zb_rec_new_v _id "$_B23" FNOTHR build "z"
_m23="$(_mm "$_A23" build "FNLOCK-1 FNLOCK-2" FNLOCK-1)"; : > "$T/asks23"
_ask23() { printf 'x\n' >> "$T/asks23"; printf 'FNLOCK-1: answered — ok\n'; }
zb_rec_reply_take "$_B23" "$_m23" build _ask23 "## T" > /dev/null 2> "$T/a23.err"; _rc=$?
assert_eq "[P21] a carried record the store does not hold is rc 3 before any ask, named" "3|0|yes" "$_rc|$(_calls "$T/asks23")|$(grep -q 'does not hold: FNLOCK-1 FNLOCK-2' "$T/a23.err" && echo yes || echo no)"
: > "$T/asks23"; _ask23b() { printf 'x\n' >> "$T/asks23"; cp "$_B23" "$_A23"; printf 'junk\n'; }
zb_rec_reply_take "$_A23" "$_m23" build _ask23b "## T" > /dev/null 2> "$T/a23b.err"; _rc=$?
assert_eq "[P21] …and so is one gone before the second ask: rc 3, not asked again" "3|1|yes" "$_rc|$(_calls "$T/asks23")|$(grep -q 'not asked again' "$T/a23b.err" && echo yes || echo no)"
# By hand on purpose: the one message shape the writer never makes.
zb_rec_reply_ops_v _ops _probs "$_B23" '{"from":"engine","to":"build","carries":["FNOTHR-1"],"owes":[]}' build 'FNOTHR-1: answered — x'; _rc=$?
assert_eq "[P21] a message carrying records with no seen (not made by zb_rec_message) is refused" "2|yes" "$_rc|$([[ "$_probs" == *zb_rec_message* ]] && echo yes || echo no)"
mkdir -p "$T/cfg"; zb_rec_new_v _id "$T/cfg/rec" FNLOCK build "x"
_ZB_REC_RULES="$T/cfg/rec-rules.json" zb_rec_reply_ops_v _ops _probs "$T/cfg/rec" "$(_mm "$T/cfg/rec" build)" build 'FNNEW: open — x'
assert_eq "[P21] a rules file whose path starts with the store's is still not the store's" "no" "$([[ "$_probs" == *"cannot be read"* ]] && echo yes || echo no)"

# ── P22 ──────────────────────────────────────────────────────────────────────
_N22="$T/n22.json"; zb_rec_new_v _id "$_N22" FNLOCK build "x"; : > "$T/asks22"
_ask22() { printf 'x\n' >> "$T/asks22"; printf 'FNLOCK-1: answered — ok\n'; }
_m22="$(_mm "$_N22" build FNLOCK-1 FNLOCK-1 | jq -c 'del(.seen, .seenset)')"
zb_rec_reply_take "$_N22" "$_m22" build _ask22 "## T" > /dev/null 2> "$T/n22.err"; _rc=$?
assert_eq "[P22] through a take, a message carrying records without seen is refused before any ask" "3|0|yes" \
    "$_rc|$(_calls "$T/asks22")|$(grep -q zb_rec_message "$T/n22.err" && echo yes || echo no)"
_V22="$T/v22.json"; zb_rec_new_v _id "$_V22" RQTIME intake "y"; cp "$_V22" "$T/v22.old"; zb_rec_new_v _id "$_V22" FNLOCK build "x"; zb_rec_new_v _id "$_V22" FNLOCK build "z"
_mV="$(_mm "$_V22" build "FNLOCK-1 FNLOCK-2" FNLOCK-1)"; : > "$T/asksV22"
_askV22() { printf 'x\n' >> "$T/asksV22"
    case "$(_calls "$T/asksV22")" in 1) printf 'garbage line\n' ;; *) cp "$T/v22.old" "$_V22"; printf 'FNLOCK-1: answered — done\n' ;; esac; }
zb_rec_reply_take "$_V22" "$_mV" build _askV22 "## T" > /dev/null 2> "$T/v22.err"; _rc=$?
assert_eq "[P22] a carried record gone during an ask is the store's: rc 3, named, not unusable" "3|yes|no" \
    "$_rc|$(grep -q 'does not hold: FNLOCK-1 FNLOCK-2' "$T/v22.err" && echo yes || echo no)|$(grep -q unusable "$T/v22.err" && echo yes || echo no)"
# A rival writer between the last parse and the write: the real apply runs after it.
_W22="$T/w22.json"; zb_rec_new_v _id "$_W22" RQTIME intake "y"; cp "$_W22" "$T/w22.old"; zb_rec_new_v _id "$_W22" FNLOCK build "x"
_mW="$(_mm "$_W22" build FNLOCK-1 FNLOCK-1)"; : > "$T/asksW22"
_askW22() { printf 'x\n' >> "$T/asksW22"; case "$(_calls "$T/asksW22")" in 1) printf 'junk\n' ;; *) printf 'FNLOCK-1: answered — ok\n' ;; esac; }
eval "_zb_real_apply() $(declare -f zb_rec_apply | tail -n +2)"
zb_rec_apply() { [[ "$(_calls "$T/asksW22")" == 2 ]] && cp "$T/w22.old" "$_W22"; _zb_real_apply "$@"; }
zb_rec_reply_take "$_W22" "$_mW" build _askW22 "## T" > /dev/null 2> "$T/w22.err"; _rc=$?
eval "zb_rec_apply() $(declare -f _zb_real_apply | tail -n +2)"
assert_eq "[P22] a carried record gone between the last parse and the write is the store's: rc 3" "3|no" "$_rc|$(grep -q unusable "$T/w22.err" && echo yes || echo no)"

_U22="$T/u22.json"; zb_rec_new_v _id "$_U22" FNLOCK build "x"; zb_rec_new_v _id "$_U22" FNLOCK build "y"
_askU22() { printf 'FNNOPE-9: answered — made up\n'; }
zb_rec_reply_take "$_U22" "$(_mm "$_U22" build FNLOCK-2)" build _askU22 "## T" > /dev/null 2> "$T/u22.err"; _rc=$?
assert_eq "[P22] a made-up id on both asks stays the reply's: rc 2, unusable" "2|yes" "$_rc|$(grep -q 'unusable: line 1: no record FNNOPE-9' "$T/u22.err" && echo yes || echo no)"

_X22="$T/x22.json"; zb_rec_new_v _id "$_X22" DSLOCK design "a"; zb_rec_new_v _id "$_X22" DSTWO design "b"
zb_rec_field "$_X22" DSTWO-1 why '"theirs"' test-author > /dev/null; : > "$T/asksX22"
_askX22() { printf 'x\n' >> "$T/asksX22"; printf '%s\n' "$1" > "$T/pX22-$(_calls "$T/asksX22").txt"; case "$(_calls "$T/asksX22")" in 1) printf 'junk\n' ;; *) printf 'DSLOCK-1: done — built\n' ;; esac; }
zb_rec_reply_take "$_X22" "$(_mm "$_X22" build DSLOCK-1 DSLOCK-1)" build _askX22 "## T" > /dev/null 2>&1
assert_eq "[P22] a record the message does not carry is never named in the re-ask" "no" "$(grep -q DSTWO-1 "$T/pX22-2.txt" && echo yes || echo no)"

print_test_results
