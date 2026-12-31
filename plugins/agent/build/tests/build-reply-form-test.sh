#!/usr/bin/env bash
# build-reply-form-test.sh — build answers each design step and each finding
# for it in the one record reply form, through the one take (#2677, #2678,
# ADR-067 §5; decided with the user 2026-12-06: every rebuilt stage in the new
# shape).
#
# BR1 [change] design's steps are design's step records, drawn under Records:
#              build's own list names only a changed one
# BR2 [change] build's reply file in the record form makes a change record of
#              build's for a step (step:, quote:), and answers a finding another
#              stage raised for it (fixed, with its quote; not-mine with fix:,
#              which re-points it); no ANSWER line is read
#              a finding raised for build with no current answer is owed one: a
#              reply that leaves it unanswered is asked again, naming it
# BR3 [change] build's rules: a change record names a design step, one a step;
#              asked again once (the call run again), then unusable; a done one
#              with no quote is taken whatever its words say: no hold reads a
#              claim's words to decide about its quote (ADR-077 §9)
# BR4 [change] the step check reads the change records, and its check call is
#              shown each one it judges (a done one too): a step with none is a
#              finding of build's; a quote that is no line this branch added in
#              the step's areas is one; a done one is judged by build's check
#              call, which notes it (holds) — not judged again until it changes
#              — or raises a finding about it, which keeps the try from passing
# BR5 [change] a file no step's areas hold and no quote of build's names is a
#              finding of build's (the trace check)
# BR8 [change] (#2472, ADR-067 §6) a bad line of its check call costs only its
#              own item: the good verdicts are kept though the check ends
#              unusable, and the next check asks only for what is missing
# BR7 [change] (#2679) issue-acceptance's finding, in its records, is answered
#              by its id like any other: the answer, its carried-on line
#              joined, is in build's records, where issue-acceptance reads it
# BR6 [change] a change record carries the digest of its step's files, so a
#              kept judgement stands only while they are unchanged: a step said
#              not needed is judged again when its file changes, however its
#              area is written (marks, ./, //); an area that names no path
#              (empty, an exclude pattern, outside the repository) watches the
#              whole repository; one step's area never hides another's file;
#              and when its design step changes (#2574 P2)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# BR10 [change] (audit B) another stage's records file build cannot read
#             stops its take, naming that file, not build's own
# BR11 [change] a prompt larger than a program's environment may hold does not
#             stop build's take
# BR12 [change] (ADR-077 §9) a done step said not needed after its quoted line
#              was taken out passes the step check: the old quote went with
#              the old words
# BR9 [change] build's reply is its reply file: a file it left empty is no
#              answer (LOOP_COMPLETE) — the call's last words, prose, are never
#              read as records
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
setup_test_env "build-reply-form"
export ZBUILD_RUN_ID="build-reply-form" ZBUILD_STAGE_TRY=1 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build
set +e

R="$TEST_TEMP_DIR/repo"; A="$TEST_TEMP_DIR/art/artifacts"; mkdir -p "$R/scripts" "$A"
( cd "$R" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'main() { :; }\n' > scripts/zbuild && git add -A && git commit -q -m base
  git checkout -q -b feature && printf 'main() { :; }\nflag="$1"\n' > scripts/zbuild && printf 'x=1\n' > scripts/other.sh ) >/dev/null 2>&1
ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse main)"; export ZBUILD_REPO_ROOT="$R" ZBUILD_RUN_START_COMMIT
D="$(zb_test_design "$A" $'DSFLAG: proposed — the flag is read\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: run with --flag 7\nparts: Then: 7 is kept\n\nDSSTEP: proposed — read --flag in the argument loop\ntype: step\nareas: scripts/zbuild\nserves: DSFLAG-1\nwork: the change — serves DSFLAG-1\n\nDSWIRE: proposed — the CLI\ntype: wiring\nfiles: scripts/zbuild')"
REC="$A/build-output.json"; RF="$TEST_TEMP_DIR/build-reply.txt"; PF="$TEST_TEMP_DIR/prompt.txt"
# test-author raises a finding for build, by its own writer.
_tf=""; ( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _tf "$A/test-author-output.json" test-author finding TAFAIL "the flag test fails on the new code" '{"about": "DSSTEP-1", "fix": "change"}' >/dev/null )
_rec() { jq -r "$1" "$REC" 2>/dev/null; }
# Build states its status on the design step it is shown, as its prompt asks
# (ADR-077, owed by every stage: decided with the user 2026-12-14).
_H=$'\n\nDSSTEP-1: holds — the argument loop reads it'
_take() {   # <reply> [re-ask reply] — the call already ran and wrote <reply>; a re-ask writes the second
    printf '%s%s\n' "$1" "$_H" > "$RF"; printf 'the prompt\n' > "$PF"
    zb_test_index_dir "$A"   # the records files as the dispatch hands them on (D-3)
    export _RE="${2:-$1}$_H" RF; printf '%s\n' 'printf "%s\n" "$_RE" > "$RF"; printf "x\n" >> "$TEST_TEMP_DIR/reasks"' > "$TEST_TEMP_DIR/loop-hook.sh"
    MOCK_CLAUDE_PROMPT="$TEST_TEMP_DIR/build-prompt-2"; export MOCK_CLAUDE_PROMPT TEST_TEMP_DIR
    install_loop_mock_claude "$TEST_TEMP_DIR/loop-hook.sh"
    : > "$TEST_TEMP_DIR/reasks"
    _BUILD_REPLY_FILE="$RF" _build_take "$R" "$A" "$PF" T2; printf '%s|%s' "$?" "${_BUILD_TAKE_FAIL:-}"
}

# ── BR1 ──────────────────────────────────────────────────────────────────────
_build_steps_load "$D"
_l=""; _build_steps_list_v _l
_has() { if [[ "$2" == *"$3"* ]]; then assert_pass "$1"; else assert_fail "$1" "missing: $3"; fi; }
assert_eq "[BR1] no step is listed: its words, areas and SPECs are drawn under Records; only a changed one is named" "" "$_l"

# ── BR2 / BR3 ────────────────────────────────────────────────────────────────
_r="$(_take 'ANSWER TAFAIL-1: done — fixed it' $'BUSTEP: done — read the flag\nstep: DSSTEP-1\nquote: scripts/zbuild | flag="$1"\n\nTAFAIL-1: fixed — the flag is kept now\nquote: scripts/zbuild | flag="$1"')"
assert_eq "[BR2] an ANSWER line is a form problem: the call is run again once; the record-form reply is written" "0||1" "$_r|$(grep -c x "$TEST_TEMP_DIR/reasks")"
assert_eq "[BR2] a change record of build's for the step, its quote" 'BUSTEP-1|done|DSSTEP-1|scripts/zbuild | flag="$1"' \
    "$(_rec '.records[] | select(.kind == "change") | "\(.id)|\(.state)|\(.fields.step)|\(((.history // [])[0].quote // .fields.quote))"')"
assert_eq "[BR2] its answer to the finding raised for it, with its quote" 'fixed|scripts/zbuild | flag="$1"' "$(_rec '[.answers[] | select(.id == "TAFAIL-1")][0] | "\(.state)|\(.quote)"')"
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _tf "$A/test-author-output.json" test-author finding TAOWED "the flag test reads the wrong file" '{"about": "DSSTEP-1", "fix": "change"}' >/dev/null )
_take 'BUSTEP-1: done — read the flag' 'TAOWED-1: fixed — it reads scripts/zbuild now' > /dev/null
assert_contains "[BR2] a finding raised for build and left unanswered is asked for, naming it" "$(cat "$TEST_TEMP_DIR/build-prompt-2" 2>/dev/null)" "TAOWED-1 is owed an answer and has none"
_r="$(_take $'BUSTEP: done — again\nstep: DSSTEP-1\nquote: scripts/zbuild | flag="$1"' $'BUNOPE: done — nothing\nstep: DSNONE-1')"
assert_eq "[BR3] a second record for a step, then one naming no step: unusable" "1|unusable" "$_r"
mv "$REC" "$REC.kept"
_NQ=$'BUNOQT: done — read the flag\nstep: DSSTEP-1\n\nTAFAIL-1: fixed — the flag is kept now\nquote: scripts/zbuild | flag="$1"\n\nTAOWED-1: fixed — it reads scripts/zbuild now\nquote: scripts/zbuild | flag="$1"'
_take "$_NQ" "$_NQ" > "$TEST_TEMP_DIR/br3"
# No hold reads a claim's words to decide about its quote (ADR-077 §9): a
# done change with no quote is taken whatever its words say; the step check
# judges it.
assert_eq "[BR3] a done change with no quote, its words saying nothing of why: taken, not asked again" "0||0|1|fixed" \
    "$(cat "$TEST_TEMP_DIR/br3")|$(grep -c x "$TEST_TEMP_DIR/reasks")|$(_rec '[.records[] | select(.kind == "change")] | length')|$(_rec '[.answers[] | select(.id == "TAFAIL-1")][0].state')"
_lacks3="${_BUILD_TAKE_NOTES:-}"
if [[ "$_lacks3" != *"BUNOQT is done: quote"* ]]; then assert_pass "[BR3] ...with no note asking for a quote"; else assert_fail "[BR3] ...with no note asking for a quote" "$_lacks3"; fi
mv "$REC.kept" "$REC"
_take $'BUSTEP-1: done — read the flag, kept in flag\nquote: scripts/zbuild | flag="$1"' > /dev/null

# ── BR4 ──────────────────────────────────────────────────────────────────────
: > "$TEST_TEMP_DIR/judged"
_route_call_claude() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; printf '%s' "$2" > "$TEST_TEMP_DIR/judge-prompt"; _ROUTE_RESPONSE="$_JUDGE"; return 0; }
_JUDGE='BUSTEP-1: holds — it holds'
# Shown its records as dispatch draws them, in Records (ADR-067 §2).
# In a subshell, so the template it loads stays out of the calls after it.
( zb_test_dispatch_blocks build "${A%/*}" design; _build_steps_check "$R" "$A" T2
  printf '%s|%s' "${#_BUILD_STEP_FINDINGS[@]}" "$_BUILD_STEP_VAL" > "$TEST_TEMP_DIR/br4" )
assert_contains "[BR4] the check call is shown build's change record it judges, in full" "$(cat "$TEST_TEMP_DIR/judge-prompt")" '- BUSTEP-1 (done; answer this): read the flag, kept in flag'
assert_contains "[BR4] ...with its quote" "$(cat "$TEST_TEMP_DIR/judge-prompt")" 'kept in flag — scripts/zbuild | flag="$1"'
assert_eq "[BR4] a done step whose quote is a line this branch added: judged once, noted holds; no finding" "1|0|0" \
    "$(grep -c x "$TEST_TEMP_DIR/judged")|$(cat "$TEST_TEMP_DIR/br4")"
_build_steps_check "$R" "$A" T2
assert_eq "[BR4] ...not judged again until it changes" "1" "$(grep -c x "$TEST_TEMP_DIR/judged")"
_take $'BUSTEP-1: done — read it again\nquote: scripts/zbuild | main() { :; }' > /dev/null
assert_contains "[BR4] a quote that is no line this branch added is refused, build told why (ADR-077 §9)" "$(cat "$TEST_TEMP_DIR/build-prompt-2" 2>/dev/null)" "BUSTEP-1's quote is a line that was there before this change: main() { :; }"
_take $'BUSTEP-1: done — read it once more\nquote: scripts/zbuild | flag="$1"' > /dev/null
_JUDGE=$'BUCHCK: open — the line keeps the flag but the step reads it in the argument loop — ACCEPTED IF: the flag is read in the argument loop\nabout: BUSTEP-1\nfix: change'
_build_steps_check "$R" "$A" T2
assert_eq "[BR4] the check call's finding about it keeps the try from passing" "1|open|validator:step|BUSTEP-1" \
    "$_BUILD_STEP_VAL|$(_rec '[.records[] | select(.kind == "finding" and .fields.check == "validator:step")][0] | "\(.state)|\(.fields.check)|\(.fields.about)"')"
D2="$(zb_test_design "$A" $'DSSEC: proposed — print it\ntype: step\nareas: scripts/zbuild\nserves: DSFLAG-1\nwork: the change — serves DSFLAG-1')"
_build_steps_load "$D2"; _build_steps_check "$R" "$A" T2
assert_contains "[BR4] a step with no change record of build's is a finding" "${_BUILD_STEP_FINDINGS[*]:-}" "step DSSEC-1 has no change record of yours"

# ── BR5 ──────────────────────────────────────────────────────────────────────
_BUILD_STEP_FINDINGS=(); _BUILD_STEP_ABOUT=()
artifact_dir="$A" _build_trace_check $'scripts/zbuild\nscripts/other.sh' "$R"
assert_eq "[BR5] a file no step holds and no quote names is a finding; one a step holds is not" "1|yes" \
    "${#_BUILD_STEP_FINDINGS[@]}|$([[ "${_BUILD_STEP_FINDINGS[0]:-}" == *scripts/other.sh* ]] && echo yes || echo no)"

# ── BR7 ──────────────────────────────────────────────────────────────────────
# issue-acceptance's finding, in its records (its own writer's code).
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _tf "$A/issue-acceptance-output.json" issue-acceptance finding IAFND "the flag is never read" '{"type":"unmet","quote":"scripts/zbuild | flag","about": "DSSTEP-1", "fix": "change"}' >/dev/null )
_r="$(_take $'IAFND-1: fixed — main() reads the flag\n| it is read in the argument loop\nquote: scripts/zbuild | flag="$1"\n\nBUSTEP-1: done — read the flag\nquote: scripts/zbuild | flag="$1"')"
assert_eq "[BR7] an answer to issue-acceptance's finding does not stop the take" "0|" "$_r"
assert_eq "[BR7] ...it is in build's records, its carried-on line joined" "fixed|main() reads the flag it is read in the argument loop" \
    "$(_rec '[.answers[] | select(.id == "IAFND-1")][-1] | "\(.state)|\(.text)"')"

# ── BR6 ──────────────────────────────────────────────────────────────────────
( cd "$R" && git add -A && git commit -qm change ) >/dev/null 2>&1
# The check call states holds on each change record it names.
_route_call_claude() {
    printf 'x\n' >> "$TEST_TEMP_DIR/judged"; _ROUTE_RESPONSE="$(zb_test_marked_holds "$2" change)"
    return 0
}
_br6() {   # <label> <area>… — design with one step per area; build says each not needed
    local a i=0 _L=ABCDEFGH r=$'DSFLAG: proposed — the flag is read\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: run with --flag 7\nparts: Then: 7 is kept'
    local d; d="$(mktemp -d "$TEST_TEMP_DIR/br6.XXXXXX")/state/artifacts"; mkdir -p "$d"; B6="$d"; shift
    for a in "$@"; do i=$((i + 1)); r+=$'\n\n'"DSSTP${_L:i-1:1}: proposed — step $i"$'\n'"type: step"$'\n'"areas: $a"$'\n'"serves: DSFLAG-1"$'\n'"work: the change — serves DSFLAG-1"; done
    _build_steps_load "$(zb_test_design "$d" "$r")"
    local reply="" n
    for (( n = 1; n <= $#; n++ )); do reply+="BUSTP${n}: done — not needed: the old code does it"$'\n'"step: ${_BSL[$n]}"$'\n\n'; done
    printf '%s' "$reply" > "$RF"; printf 'p\n' > "$PF"
    _BUILD_REPLY_FILE="$RF" _build_take "$R" "$d" "$PF" T2 > /dev/null || echo "BR6 take: $_BUILD_TAKE_FAIL $_BUILD_TAKE_WHY" >&2
}
_judged() { : > "$TEST_TEMP_DIR/judged"; ( ZBUILD_ARTIFACT_DIR="$B6" zb_test_dispatch build "${B6%/*}" design; _build_steps_check "$R" "$B6" T2 ); grep -c x "$TEST_TEMP_DIR/judged"; }
for _a in "scripts/zbuild" "'scripts/zbuild'" '"scripts/zbuild"' "scripts/./zbuild" "scripts//zbuild" ".//scripts/zbuild"; do
    _br6 k "$_a"
    _j1="$(_judged)"; _j2="$(_judged)"
    printf 'more="$2"\n' >> "$R/scripts/zbuild"; ( cd "$R" && git commit -qam more ) >/dev/null 2>&1
    _j3="$(_judged)"
    assert_eq "[BR6] a not-needed step on $_a: judged, kept while its file is the same, judged again when it changes" "1|0|1" "$_j1|$_j2|$_j3"
done
_br6 s "scripts/zbuild"; _judged > /dev/null
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_apply "$B6/design-output.json" design '[{"op":"field","id":"'"${_BSL[1]}"'","field":"serves","value":["DSFLAG-1","DSFLAG-1"]}]' > /dev/null )
_build_steps_load "$B6/design-output.json"
assert_eq "[BR6] its design step changed: judged again" "1" "$(_judged)"
for _x in "':^scripts/zbuild'" "../x" "/etc/passwd" "''"; do
    _br6 x "scripts/zbuild" "$_x"
    _judged > /dev/null
    printf 'other="$3"\n' >> "$R/scripts/other.sh"; ( cd "$R" && git add -A && git commit -qm other ) >/dev/null 2>&1
    _got6="$(_judged > /dev/null; jq -r '. as $d | [.records[] | select(.kind == "change") | . as $r | select(([$d.answers[] | select(.id == $r.id and .by == "build" and .state == "holds")] | length) == 2) | .fields.step] | join(" ")' "$B6/build-output.json")"
    assert_eq "[BR6] a step whose area $_x names no path watches the whole repository; the file step is not asked again" "${_BSL[2]}" "$_got6"
done

# ── BR8 ──────────────────────────────────────────────────────────────────────
_br6 p "scripts/zbuild" "scripts/other.sh"
_route_call_claude() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; printf '%s' "$2" > "$TEST_TEMP_DIR/jp"; _ROUTE_RESPONSE="$_JUDGE"; return 0; }
_JUDGE=$'BUSTP1-1: holds — it holds\n\nBUCHCK: open — it does not read the flag\nabout: BUSTP2-1\nfix: change'
# Its inputs and blocks, in a subshell: the calls after it keep their own.
_check8() { : > "$TEST_TEMP_DIR/judged"; ( ZBUILD_ARTIFACT_DIR="$B6" zb_test_dispatch build "${B6%/*}" design; _build_steps_check "$R" "$B6" T2; printf '%s' "$_BUILD_STEP_DISP" > "$TEST_TEMP_DIR/disp" ); _BUILD_STEP_DISP="$(cat "$TEST_TEMP_DIR/disp")"; }
_check8
assert_eq "[BR8] one bad finding (no ACCEPTED IF): the check ends unusable" "unusable" "$_BUILD_STEP_DISP"
_JUDGE='BUSTP2-1: holds — it holds'
_check8
assert_eq "[BR8] the next check asks only for what is missing; the good verdict was kept" "|1|yes" \
    "$_BUILD_STEP_DISP|$(grep -c x "$TEST_TEMP_DIR/judged")|$([[ "$(zb_test_marked "$(cat "$TEST_TEMP_DIR/jp")")" == "BUSTP2-1" ]] && echo yes || echo no)"

# ── BR9 ──────────────────────────────────────────────────────────────────────
: > "$RF"; printf 'the prompt\n' > "$PF"
_ROUTE_LOOP_LAST_RESPONSE=$'All the steps are done and the tests pass.\nLOOP_COMPLETE'
printf '%s\n' 'printf "x\n" >> "$TEST_TEMP_DIR/reasks"' > "$TEST_TEMP_DIR/loop-hook.sh"; install_loop_mock_claude "$TEST_TEMP_DIR/loop-hook.sh"; : > "$TEST_TEMP_DIR/reasks"
_BUILD_REPLY_FILE="$RF" _build_take "$R" "$A" "$PF" T2 > /dev/null; _r="$?|${_BUILD_TAKE_FAIL:-}"
assert_eq "[BR9] an empty reply file with prose last words: taken as no answer, not asked again" "0||0" "$_r|$(grep -c x "$TEST_TEMP_DIR/reasks")"
unset _ROUTE_LOOP_LAST_RESPONSE

# ── BR10 ─────────────────────────────────────────────────────────────────────
cp "$A/test-author-output.json" "$TEST_TEMP_DIR/ta.keep"
printf '%s' '{"output":1,"by":"test-author","records":[' > "$A/test-author-output.json"
printf 'BUSTEP-1: done — read the flag\n' > "$RF"
_BUILD_TAKE_WHY=""; _BUILD_REPLY_FILE="$RF" _build_take "$R" "$A" "$PF" T2 > /dev/null 2>&1; _r="$?|${_BUILD_TAKE_FAIL:-}"
assert_eq "[BR10] a records file of test-author's build cannot read: its take is broken" "1|broken" "$_r"
assert_contains "[BR10] ...naming that file" "${_BUILD_TAKE_WHY:-}" "$A/test-author-output.json"
cp "$TEST_TEMP_DIR/ta.keep" "$A/test-author-output.json"

# ── BR11 ─────────────────────────────────────────────────────────────────────
# Over Linux's one-value limit (128 KiB) and macOS's whole-environment limit (1 MiB).
_big="$(printf '%01200000d' 0)"; printf '%s\n' "$_big" > "$PF"; unset _big
printf 'BUSTEP-1: done — read the flag\n' > "$RF"
_BUILD_TAKE_WHY=""; _BUILD_REPLY_FILE="$RF" _build_take "$R" "$A" "$PF" T2 > /dev/null 2>&1; _r="$?|${_BUILD_TAKE_FAIL:-}"
assert_eq "[BR11] a prompt over the environment limit: build's reply is taken" "0|" "$_r"

# ── BR12 ─────────────────────────────────────────────────────────────────────
# Done with a line, then the line taken out and the step said not needed: the
# old quote went with the old words (ADR-077 §9), so nothing checks it.
_build_steps_load "$D"
printf 'main() { :; }\nflag="$1"\nkeep_flag=1\n' > "$R/scripts/zbuild"
_take $'BUSTEP-1: done — keeps the flag\nquote: scripts/zbuild | keep_flag=1' > /dev/null
printf 'main() { :; }\nflag="$1"\n' > "$R/scripts/zbuild"
_r="$(_take 'BUSTEP-1: done — not needed: the flag line already keeps it')"
assert_eq "[BR12] a done step said not needed with no quote is taken" "0|" "$_r"
assert_eq "[BR12] ...and has no quote" "" "$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'.records[] | select(.id == "BUSTEP-1") | rec_quote' "$REC" 2>&1)"
_JUDGE='BUSTEP-1: holds — it holds'; _BUILD_STEP_FINDINGS=()
( _build_steps_check "$R" "$A" T2; printf '%s' "${_BUILD_STEP_FINDINGS[*]:-}" > "$TEST_TEMP_DIR/br12" )
_r="$(cat "$TEST_TEMP_DIR/br12")"
if [[ "$_r" != *"BUSTEP-1's quote"* ]]; then assert_pass "[BR12] the step check raises nothing about the quote it no longer has"
else assert_fail "[BR12] the step check raises nothing about the quote it no longer has" "$_r"; fi

print_test_results
exit $((FAIL > 0))
