#!/usr/bin/env bash
# tests/unit/record-loop-reask-test.sh — the reply read after a re-ask, for a
# stage whose call is a loop that writes its records to a reply file (build,
# test-author): it is the model's reply to that re-ask (ADR-067 §5).
#
# Why: in the #2535 run build's first reply named new records with a number;
# the re-ask was answered right in the model's answer, but the reply file was
# read again as it was, so the same lines were left out and a round was lost.
#
# LA1 [change] a re-ask the model answers in its answer, leaving the reply file
#              as it was: its answer is the reply, and the reply file from
#              before the re-ask is not read again
# LA2 [done]   a re-ask the model answers by writing the reply file: the file
#              it wrote is the reply, in every form the reader takes a record
#              line in (any dash, any spacing)
# A re-ask that gives no new reply leaves the first standing, read again, so
# it never costs what the first read:
# LA3 [done]   its call failed: the first's good record is kept
# LA4 [done]   it wrote nothing and answered only the stop word, in any form
#              the router reads as one: the same (prose, a status owed: OS17)
# LA5 [change] it timed out after writing part of a reply: the first stands,
#              and the part is never read
# LA6 [done]   it ran out of turns: the first stands, and the stage is never
#              told the model could not be reached
# LA7 [done]   a signal stopped it: the take stops, and nothing is written
# LA8 [change] what the re-ask counts as a record line is what the reader
#              counts: its zb_rec_h0 on the trimmed line, numbered or the
#              stage's own prefix — one rule, for every line below
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-takes.sh
source "$REPO_ROOT/scripts/lib/record-takes.sh"
print_test_header "the reply read after a re-ask is the reply to it (ADR-067 §5)"
setup_test_env "record-loop-reask"

REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO"
git -C "$REPO" init -q && git -C "$REPO" config user.email t@t && git -C "$REPO" config user.name t
printf 'seed\n' > "$REPO/seed.txt"; git -C "$REPO" add seed.txt; git -C "$REPO" commit -q -m seed

A="$TEST_TEMP_DIR/art"; mkdir -p "$A"
CALLS="$TEST_TEMP_DIR/calls" RF="$TEST_TEMP_DIR/reply.txt" PROMPT="$TEST_TEMP_DIR/prompt.txt" ANSWER="$TEST_TEMP_DIR/answer.txt" WRITE="$TEST_TEMP_DIR/write.txt" CALLFAIL="$TEST_TEMP_DIR/fail.txt"
: > "$CALLFAIL"
printf 'the first prompt\n' > "$PROMPT"

# The model: the claude program the loop starts, at its outside edge (ADR-012).
# It answers with $ANSWER, and writes $WRITE to the reply file when that is set,
# as a model does with its Write tool; with $CALLFAIL set, the call ends with
# that exit code (1 a failed call, 124 a timeout, 130 a signal) after writing,
# or, set to "turns", with the reply of a call that ran out of turns.
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
cat > /dev/null; printf 'call\n' >> "$CALLS"
[[ -s "$WRITE" ]] && cp "$WRITE" "$RF"
if [[ "$(cat "$CALLFAIL")" == turns ]]; then
    jq -n '{type:"result",subtype:"error_max_turns",is_error:true,result:"",usage:{input_tokens:5,output_tokens:3}}'; exit 1
fi
[[ -s "$CALLFAIL" ]] && { echo "API Error: 500" >&2; exit "$(cat "$CALLFAIL")"; }
jq -n --rawfile r "$ANSWER" '{type:"result",result:$r,usage:{input_tokens:5,output_tokens:3}}'
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"

# Run in a child shell, as the stage runs it; prints the records' words.
_take() {
    : > "$CALLS"; CALLS="$CALLS" REC="$A/build-output-$1.json" RF="$RF" PROMPT="$PROMPT" ANSWER="$ANSWER" WRITE="$WRITE" CALLFAIL="$CALLFAIL" REPO="$REPO" \
    PATH="$TEST_TEMP_DIR/bin:$PATH" bash -c '
        source "$1/scripts/lib/helpers.sh"
        source "$1/core/event-bus/event-bus.sh"
        source "$1/core/router/route.sh" >/dev/null 2>&1
        source "$1/scripts/lib/record-takes.sh"
        export ZBUILD_CURRENT_STAGE=build ZBUILD_SCOPE_OVERRIDE=1
        msg="$(zb_rec_message engine build "" "" "$REC")"
        zb_rec_loop_take "$REC" "$msg" "{\"by\":\"build\",\"prefix\":\"BU\",\"creates\":[\"change\",\"finding\"]}" "" \
            "$REPO" "$2" "$PROMPT" T2 "$RF" >/dev/null 2>&1
        printf "%s|%s|" "$?" "$_ZB_LOOP_TAKE_FAIL"
        jq -r "[.records[]? | .text] | join(\"|\")" "$REC" 2>/dev/null' _ "$REPO_ROOT" "$A"
}

print_test_section "LA1: answered in the model's answer"
# The first reply names a new record with a number: no record of that id is
# shown, so the line is left out and the model is asked again.
printf 'BUFIND-1: open — the first reply, numbered\n' > "$RF"
printf 'BUFIND: open — the reply to the re-ask\nkind: change\nstep: DSSTEP-1\n' > "$ANSWER"; : > "$WRITE"
assert_eq "[LA1] the model's answer to the re-ask is the reply; the reply file from before it is not read again" \
    "0||the reply to the re-ask" "$(_take la1)"

print_test_section "LA2: answered by writing the reply file"
printf 'BUFIND-1: open — the first reply, numbered\n' > "$RF"
printf 'done\n' > "$ANSWER"; printf 'BUFIND: open — written to the reply file\nkind: change\nstep: DSSTEP-1\n' > "$WRITE"
assert_eq "[LA2] the reply file the model wrote for the re-ask is the reply" \
    "0||written to the reply file" "$(_take la2)"
_j=0
for _l in 'BUFIND: open - hyphen' 'BUFIND: open – en dash' 'BUFIND: open -- two hyphens' 'BUFIND:open — no space' '  BUFIND: open  —  wide'; do
    _j=$((_j + 1)); printf 'BUFIND-1: open — the first reply, numbered\n' > "$RF"; printf '%s\nkind: change\nstep: DSSTEP-1\n' "$_l" > "$WRITE"
    _t="${_l##*[—–-]}"; _t="${_t#"${_t%%[! ]*}"}"
    assert_eq "[LA2] ...written as \"$_l\"" "0||$_t" "$(_take "la2f$_j")"
done
: > "$WRITE"

# The first reply below has a good record and a line left out (a new record
# with a number): the line is asked about again (#2887: a new record left out is).
print_test_section "LA3: a re-ask whose call failed"
printf 'BUFIND: open — a good record\nkind: change\nstep: DSSTEP-1\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
: > "$ANSWER"; : > "$WRITE"; printf '1\n' > "$CALLFAIL"
assert_eq "[LA3] the first stands: its good record is kept" "0||a good record" "$(_take la3)"
_calls() { wc -l < "$CALLS" | tr -d ' '; }
assert_eq "[LA3] ...after the one re-ask, the model called once more" "1" "$(_calls)"

print_test_section "LA4: a re-ask that gave only the stop word"
printf 'BUFIND: open — a good record\nkind: change\nstep: DSSTEP-1\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
printf 'LOOP_COMPLETE\n' > "$ANSWER"; : > "$WRITE"; : > "$CALLFAIL"
assert_eq "[LA4] the first stands: its good record is kept" "0||a good record" "$(_take la4)"
assert_eq "[LA4] ...after the one re-ask" "1" "$(_calls)"
_i=0
for _w in 'LOOP_COMPLETE.' '**LOOP_COMPLETE**'; do
    printf 'BUFIND: open — a good record\nkind: change\nstep: DSSTEP-1\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
    printf '%s\n' "$_w" > "$ANSWER"; _i=$((_i + 1))
    assert_eq "[LA4] ...answered \"$_w\": the first stands" "0||a good record" "$(_take "la4w$_i")"
done

print_test_section "LA5: a re-ask that timed out after writing part"
printf 'BUFIND: open — a good record\nkind: change\nstep: DSSTEP-1\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
: > "$ANSWER"; printf 'BUFIND: open — partial, cut off\nkind: change\nstep: DSSTEP-1\n' > "$WRITE"; printf '124\n' > "$CALLFAIL"
assert_eq "[LA5] the first stands; the part it wrote is never read" "0||a good record" "$(_take la5)"
assert_eq "[LA5] ...after the one re-ask" "1" "$(_calls)"

print_test_section "LA6: a re-ask that ran out of turns"
printf 'BUFIND: open — a good record\nkind: change\nstep: DSSTEP-1\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
: > "$ANSWER"; : > "$WRITE"; printf 'turns\n' > "$CALLFAIL"
assert_eq "[LA6] the first stands; never unavailable" "0||a good record" "$(_take la6)"
assert_eq "[LA6] ...after the one re-ask" "1" "$(_calls)"

print_test_section "LA7: a re-ask a signal stopped"
printf 'BUFIND: open — a good record\nkind: change\nstep: DSSTEP-1\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
: > "$ANSWER"; : > "$WRITE"; printf '130\n' > "$CALLFAIL"
_la7="$(_take la7)"
assert_eq "[LA7] the take stops, nothing written" "1|" "${_la7%%|*}|${_la7##*|}"

print_test_section "LA8: the re-ask's record line is the reader's"
_bad8=""
while IFS= read -r _l; do
    _rd="$(jq -rn --arg l "$_l" "$_ZB_REC_OWED_JQ"'($l | ws | zb_rec_h0) as $h | if $h != null and ($h.n != null or $h.code[0:2] == "BU") then "yes" else "no" end')"
    _ak="$(_ZBL_PX=BU; if _zb_rec_has_record_line "$_l"; then echo yes; else echo no; fi)"
    [[ "$_rd" == "$_ak" ]] || _bad8+="[$_l] reader $_rd, ask $_ak; "
done <<'LINES'
BUFIND: open — a record
BUFIND-1: holds
BUFIND: open - hyphen
BUFIND: open – en dash
BUFIND:open—tight
   BUFIND: open  --  wide
DSFLAG-1: holds — another stage's, numbered
DSFLAG: open — another stage's code
STATUS: done
NOTE: I added it
COMMIT_SUMMARY: done
LOOP_COMPLETE.
**LOOP_COMPLETE**
I added it to the reply file.
BUF: open — too short a code
BUFINDXY: open — too long a code
BUFIND: Open — a capital state
LINES
assert_eq "[LA8] the reader and the re-ask agree on every line" "" "$_bad8"

print_test_results
