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
#              it wrote is the reply
# LA3 [change] a re-ask whose call fails, writing nothing and answering
#              nothing, is the call's failure, never an empty reply that passes
# LA4 [done]   a re-ask that gives nothing (no file written, its answer only
#              the stop word) never costs the first reply's records: the first,
#              its line with a problem left out, is kept
# LA5 [change] a re-ask whose call fails never costs the first reply's good
#              records either: they are kept, and the failed call is noted
# LA6 [change] a re-ask that did not finish is never read as a reply: one that
#              timed out is the take's failure, timed_out, and a reply file it
#              wrote part of is never applied; a first reply kept is kept
# LA7 [change] a re-ask a signal stopped stops the take, even with a first
#              reply kept
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the reply read after a re-ask is the reply to it (ADR-067 §5)"
setup_test_env "record-loop-reask"

REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO"
git -C "$REPO" init -q && git -C "$REPO" config user.email t@t && git -C "$REPO" config user.name t
printf 'seed\n' > "$REPO/seed.txt"; git -C "$REPO" add seed.txt; git -C "$REPO" commit -q -m seed

A="$TEST_TEMP_DIR/art"; mkdir -p "$A"
RF="$TEST_TEMP_DIR/reply.txt" PROMPT="$TEST_TEMP_DIR/prompt.txt" ANSWER="$TEST_TEMP_DIR/answer.txt" WRITE="$TEST_TEMP_DIR/write.txt" CALLFAIL="$TEST_TEMP_DIR/fail.txt"
: > "$CALLFAIL"
printf 'the first prompt\n' > "$PROMPT"

# The model: the claude program the loop starts, at its outside edge (ADR-012).
# It answers with $ANSWER, and writes $WRITE to the reply file when that is set,
# as a model does with its Write tool; with $CALLFAIL set, the call ends with
# that exit code (1 a failed call, 124 a timeout, 130 a signal), after writing.
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
cat > /dev/null
[[ -s "$WRITE" ]] && cp "$WRITE" "$RF"
[[ -s "$CALLFAIL" ]] && { echo "API Error: 500" >&2; exit "$(cat "$CALLFAIL")"; }
jq -n --rawfile r "$ANSWER" '{type:"result",result:$r,usage:{input_tokens:5,output_tokens:3}}'
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"

# Run in a child shell, as the stage runs it; prints the records' words.
_take() {
    REC="$A/build-output-$1.json" RF="$RF" PROMPT="$PROMPT" ANSWER="$ANSWER" WRITE="$WRITE" CALLFAIL="$CALLFAIL" REPO="$REPO" \
    PATH="$TEST_TEMP_DIR/bin:$PATH" bash -c '
        source "$1/scripts/lib/helpers.sh"
        source "$1/core/event-bus/event-bus.sh"
        source "$1/core/router/route.sh" >/dev/null 2>&1
        source "$1/scripts/lib/record-takes.sh"
        export ZBUILD_CURRENT_STAGE=build ZBUILD_SCOPE_OVERRIDE=1
        msg="$(zb_rec_message engine build "" "" "$REC")"
        zb_rec_loop_take "$REC" "$msg" "{\"by\":\"build\",\"prefix\":\"BU\",\"creates\":[\"finding\"]}" "" \
            "$REPO" "$2" "$PROMPT" T2 "$RF" >/dev/null 2>&1
        printf "%s|%s|" "$?" "$_ZB_LOOP_TAKE_FAIL"
        printf "%s" "$_ZB_LOOP_TAKE_WHY|$_ZB_REC_TAKE_NOTES" > "$REC.why"
        jq -r "[.records[]? | .text] | join(\"|\")" "$REC" 2>/dev/null' _ "$REPO_ROOT" "$A"
}

print_test_section "LA1: answered in the model's answer"
# The first reply names a new record with a number: no record of that id is
# shown, so the line is left out and the model is asked again.
printf 'BUFIND-1: open — the first reply, numbered\n' > "$RF"
printf 'BUFIND: open — the reply to the re-ask\n' > "$ANSWER"; : > "$WRITE"
assert_eq "[LA1] the model's answer to the re-ask is the reply; the reply file from before it is not read again" \
    "0||the reply to the re-ask" "$(_take la1)"

print_test_section "LA2: answered by writing the reply file"
printf 'BUFIND-1: open — the first reply, numbered\n' > "$RF"
printf 'done\n' > "$ANSWER"; printf 'BUFIND: open — written to the reply file\n' > "$WRITE"
assert_eq "[LA2] the reply file the model wrote for the re-ask is the reply" \
    "0||written to the reply file" "$(_take la2)"

print_test_section "LA3: a re-ask whose call fails"
printf 'BUFIND-1: open — the first reply, numbered\n' > "$RF"
: > "$ANSWER"; : > "$WRITE"; printf '1\n' > "$CALLFAIL"
_la3="$(_take la3)"
_la3w="${_la3#*|}"; _la3w="${_la3w%%|*}"
assert_eq "[LA3] the take fails, with the call's word: not unusable, the word for a reply" "1|yes" \
    "${_la3%%|*}|$([[ -n "$_la3w" && "$_la3w" != unusable ]] && echo yes || echo no)"
assert_contains "[LA3] ...and says why: the call failed" "$(cat "$A/build-output-la3.json.why")" "model call failed"

print_test_section "LA4: a re-ask that gives nothing"
printf 'BUFIND: open — a good record\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
printf 'LOOP_COMPLETE\n' > "$ANSWER"; : > "$WRITE"; : > "$CALLFAIL"
assert_eq "[LA4] the first reply's good record is kept" "0||a good record" "$(_take la4)"

print_test_section "LA5: a re-ask whose call fails, after a good record"
printf 'BUFIND: open — a good record\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
: > "$ANSWER"; : > "$WRITE"; printf '1\n' > "$CALLFAIL"
assert_eq "[LA5] the first reply's good record is kept" "0||a good record" "$(_take la5)"
assert_contains "[LA5] ...and the failed call is noted" "$(cat "$A/build-output-la5.json.why")" "model call failed"

print_test_section "LA6: a re-ask that timed out"
printf 'BUFIND-1: open — the first reply, numbered\n' > "$RF"
: > "$ANSWER"; printf 'BUFIND: open — partial, cut off\n' > "$WRITE"; printf '124\n' > "$CALLFAIL"
assert_eq "[LA6] the take fails timed_out; the part it wrote is not applied" "1|timed_out|" "$(_take la6)"
printf 'BUFIND: open — a good record\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
assert_eq "[LA6] ...and a first reply kept is kept, not the part" "0||a good record" "$(_take la6b)"

print_test_section "LA7: a re-ask a signal stopped"
printf 'BUFIND: open — a good record\n\nBUFIND-1: open — the first reply, numbered\n' > "$RF"
: > "$ANSWER"; : > "$WRITE"; printf '130\n' > "$CALLFAIL"
_la7="$(_take la7)"
assert_eq "[LA7] the take stops, nothing applied" "1|" "${_la7%%|*}|${_la7##*|}"

print_test_results
