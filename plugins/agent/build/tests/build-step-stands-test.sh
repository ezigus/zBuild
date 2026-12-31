#!/usr/bin/env bash
# plugins/agent/build/tests/build-step-stands-test.sh — an accepted step answer
# stands, and a step's quote is read as a model writes it (#2582 R4 R5; ADR-068
# §6, ADR-067 §6 §4, amended 2026-11-21; #2678: build's answers are its change
# records).
#
# Why: on #1764 run 44910536811 try 1's step check refused only step 7. Try 2
# answered only step 7, and steps 1-6 and 8 were marked "no answer" before their
# kept verdicts were read — a try lost. Later build quoted part of the README
# line it added ("not a line this change added") — the last try lost.
#
# SA1 [R4] an answer accepted on an earlier try, not written again, stands: the
#          check is not asked again and the summary shows it kept
# SA6 [R4] build's prompt says an accepted answer stands unless it changes it,
#          and when it is judged again
# SQ4 [R5] a line that was there before is refused, giving the line
# SQ5 [R5] a quote that is no whole line the change added is refused, saying so
# SQ7 [review] a leading elision mark (... or …) is set aside like a trailing one
# SQ8 [review] a quote is tried as written and with its escapes read before it
#          is refused as part of more than one line
# SU1 [change] (ADR-068 §6, ADR-077 §9) a finding of build's check kept
#          unchecked keeps the try from passing, and the next check judges it,
#          though no step is judged again: confirmed with a quote it stands;
#          overturned with one it is dropped and the try passes
# (SA2-SA5: a changed file, step or SPEC, and a refused answer — build-step-
#  answers-test.sh BS7/BS18, build-step-specs-test.sh, build-reply-form-test.sh
#  BR4. SQ1-SQ3, SQ6: the quote field, a piece of one line and of several —
#  build-step-answers-test.sh BS12, build-reply-form-test.sh BR3.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "an accepted step answer stands; quotes as written (#2582)"
setup_test_env "plugin-build-step-stands"
export ZBUILD_RUN_ID="build-stands-$$" ZBUILD_STAGE_TRY=1 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"; ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE

R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/lib"
README_LINE='Default cross-machine claim coordinator for the zbuild daemon. Uses a single shared GitHub issue label (`zbuild:claimed`) on every machine.'
OLD_LINE='The daemon picks up issues labelled zbuild-run and works them one at a time.'
( cd "$R" && git init -q -b main && git config user.email t@t && git config user.name t
  printf '%s\n' '# zbuild' "$OLD_LINE" > README.md && printf 'claim() { :; }\n' > lib/claim.sh && git add -A && git commit -q -m base
  git checkout -q -b feature
  printf '%s\n' '# zbuild' "$OLD_LINE" "$README_LINE" > README.md
  printf 'claim() { gh issue edit "$1" --add-label zbuild:claimed; }\n' > lib/claim.sh && git commit -qam work ) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$R"
DESIGN="$(zb_test_design "$TEST_TEMP_DIR/design" 'DSCLM: proposed — a claimed issue has the zbuild:claimed label
type: spec
tag: code
requirements: RQCLM-1
parts: When: an issue is claimed
parts: Then: it has the label

DSDOCS: proposed — the README names the label
type: spec
tag: doc
requirements: RQCLM-1

DSCODE: proposed — add the label in claim()
type: step
areas: lib/claim.sh
serves: DSCLM-1
work: the change — serves DSCLM-1

DSREAD: proposed — say so in the README
type: step
areas: README.md
serves: DSDOCS-1
work: the change — serves DSDOCS-1')"

# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build
apply_scope_redaction() { cp "$1" "$2"; }
_route_loop_close_final_banner() { return 0; }
MOCK_REPLY=""
route_to_model_loop() {
    _ROUTE_LOOP_ITERATIONS=1; _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"; _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
    cp "$2" "$TEST_TEMP_DIR/build-prompt"; printf '%s\n\nDSCLM-1: holds — it is asked\n\nDSDOCS-1: holds — it is asked\n' "$MOCK_REPLY" > "$AD/build-reply.txt"; return 0
}
CALLS="$TEST_TEMP_DIR/calls"; JPROMPT="$TEST_TEMP_DIR/judge-prompt"
# The check notes holds on each change record it is shown.
JUDGE=""   # set: the check answers it, else holds on each change record shown
route_to_model() {
    printf 'x\n' >> "$CALLS"; printf '%s' "$2" > "$JPROMPT"
    if [[ -n "$JUDGE" ]]; then printf '%s\n' "$JUDGE"; else zb_test_marked_holds "$2" change; fi
}
AD=""
_run() {   # <case> <build reply> [reuse]
    AD="$TEST_TEMP_DIR/$1/state/artifacts"; [[ "${3:-}" == reuse ]] || { rm -rf "${AD%/*/*}"; mkdir -p "$AD"; cp "$DESIGN" "$AD/design-output.json"; }
    MOCK_REPLY="$2"; : > "$CALLS"; rm -f "$JPROMPT"
    ZBUILD_ARTIFACT_DIR="$AD" zb_test_dispatch build "${AD%/*}" design   # its inputs and blocks, as the engine hands them on
    _build_stage_run_inner "" "$AD/design-output.json" "$AD/diff.patch" "$AD/build-output.json" "$AD" >"$AD/log" 2>&1 || true
}
_outcome() { jq -r '.outcome // "none"' "$AD/build-output.json" 2>/dev/null || echo none; }
_findings() { jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | .text] | join("\n")' "$AD/build-output.json" 2>/dev/null; }
_ncalls() { local n=0 l; while IFS= read -r l; do [[ -n "$l" ]] && n=$((n + 1)); done < "$CALLS"; printf '%s' "$n"; }
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
DONE1=$'BUCODE: done — the label\nstep: DSCODE-1\nquote: lib/claim.sh | claim() { gh issue edit "$1" --add-label zbuild:claimed; }'
_done2() { printf 'BUREAD: done — the README\nstep: DSREAD-1\nquote: README.md | %s' "$1"; }

# ── SA1 ──────────────────────────────────────────────────────────────────────
print_test_section "SA1: an accepted answer stands"
_run sa1 "$DONE1"$'\n\n'"$(_done2 "$README_LINE")"
assert_eq "[SA1] try 1: both accepted, in one call" "pass|1" "$(_outcome)|$(_ncalls)"
_run sa1 "LOOP_COMPLETE" reuse
assert_eq "[SA1] try 2 writes nothing new: both stand, the check is not asked" "pass|0" "$(_outcome)|$(_ncalls)"
assert_contains "[SA1] the summary shows the answer, kept" "$(cat "$AD/build-summary.md" 2>/dev/null)" "DSCODE-1: done — lib/claim.sh"

# ── SA6 ──────────────────────────────────────────────────────────────────────
print_test_section "SA6: the prompt says when an accepted answer is judged again"
_bp="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/build-prompt")"
assert_contains "[SA6] an answer accepted before stands until build changes it" "$_bp" "A step accepted before stands until you change it"
assert_contains "[SA6] ...and is judged again when the code in its areas, the step, or a SPEC it serves changes" "$_bp" \
    "it is judged again when the code in the step's areas changes, its line is gone, or the step or a SPEC it serves changes"

# ── SQ4 / SQ5 ────────────────────────────────────────────────────────────────
print_test_section "SQ4 / SQ5: a quote that is not a line this change added says why"
_run sq4 "$DONE1"$'\n\n'"$(_done2 "$OLD_LINE")"
assert_contains "[SQ4] a line that was already there is refused, giving the line" "$(cat "$AD/build-prompt.txt" 2>/dev/null)" \
    "is a line that was there before this change: $OLD_LINE"
_run sq5 "$DONE1"$'\n\n'"$(_done2 "picks up issues labelled zbuild-run")"
assert_contains "[SQ5] a piece of a line, or no line of the file, is refused, saying so" "$(cat "$AD/build-prompt.txt" 2>/dev/null)" "is not a whole line this change added in README.md"
_run sq5b "$DONE1"$'\n\n'"$(_done2 "Default cross-machine claim coordinator …")"
assert_contains "[SQ5] ...a piece cut short with … too (ADR-077 §9: a quote is a whole line)" "$(cat "$AD/build-prompt.txt" 2>/dev/null)" "is not a whole line this change added in README.md"

# ── SQ7 / SQ8 ────────────────────────────────────────────────────────────────
print_test_section "SQ7: a leading elision mark is not part of the line"
_run sq7 "$DONE1"$'\n\n'"$(_done2 "...$README_LINE")"
assert_contains "[SQ7] ...the line is found, and judged" "$(cat "$JPROMPT" 2>/dev/null)" "the line: README.md | $README_LINE"
_run sq7b "$DONE1"$'\n\n'"$(_done2 "…$README_LINE")"
assert_eq "[SQ7] ...with … too" "pass" "$(_outcome)"
print_test_section "SQ8: a quote whose escaped form is in several lines but read form in one is taken"
PLAIN_LINE='The coordinator uses `zbuild:held` on every machine.'
printf '%s\n' '# zbuild' "$OLD_LINE" "$README_LINE" 'one uses \`zbuild:held\` on Monday' 'two uses \`zbuild:held\` on Tuesday' "$PLAIN_LINE" > "$R/README.md"
_run sq8 "$DONE1"$'\n\n'"$(_done2 'The coordinator uses \`zbuild:held\` on every machine.')"
_lacks "[SQ8] the quote is not refused as in more than one line" "$(_findings)" "more than one line"
assert_contains "[SQ8] ...the one line its read form is in is judged" "$(cat "$JPROMPT" 2>/dev/null)" "the line: README.md | $PLAIN_LINE"

# ── SU1 ──────────────────────────────────────────────────────────────────────
print_test_section "SU1: a finding of the check kept unchecked is judged by the next check"
_CL='lib/claim.sh | claim() { gh issue edit "$1" --add-label zbuild:claimed; }'
JUDGE=""
_run su1 "$DONE1"$'\n\n'"$(_done2 "$README_LINE")"
_bc="$(jq -r '[.records[] | select(.kind == "change" and .fields.step == "DSCODE-1")][0].id' "$AD/build-output.json")"
# Its area changes: the check judges it again, and raises a finding with a quote not in the file.
JUDGE=$'BUCHCK: open — claim() never adds the label — ACCEPTED IF: it adds zbuild:claimed\nabout: '"$_bc"$'\nquote: lib/claim.sh | a line that is not there'
printf 'claim() { gh issue edit "$1" --add-label zbuild:claimed; }\n# again\n' > "$R/lib/claim.sh"
_run su1 "LOOP_COMPLETE" reuse
_bu="$(jq -r '[.records[] | select(.kind == "finding" and (.fields.unchecked // "") != "")][0].id // ""' "$AD/build-output.json")"
assert_eq "[SU1] (fixture) the check's finding, its quote not found, is kept unchecked; the try does not pass" "yes|no" \
    "$([[ -n "$_bu" ]] && echo yes || echo no)|$([[ "$(_outcome)" == pass ]] && echo yes || echo no)"
cp "$AD/build-output.json" "$TEST_TEMP_DIR/su1.saved"
JUDGE="$_bu: confirmed — the label is added only on the next line"$'\nquote: code: lib/claim.sh | # again'
_run su1 "LOOP_COMPLETE" reuse
assert_eq "[SU1] the next try: the check is called on it, though no step is judged again; confirmed with a quote, it stands, the try fails" "1|confirmed||no" \
    "$(_ncalls)|$(jq -r ".records[] | select(.id == \"$_bu\") | \"\(.state)|\(.fields.unchecked // \"\")\"" "$AD/build-output.json")|$([[ "$(_outcome)" == pass ]] && echo yes || echo no)"
cp "$TEST_TEMP_DIR/su1.saved" "$AD/build-output.json"
JUDGE="$_bu: overturned — claim() adds the label"$'\nquote: code: '"$_CL"
_run su1 "LOOP_COMPLETE" reuse
assert_eq "[SU1] overturned with a quote, it is dropped and the try passes" "1|overturned|pass" \
    "$(_ncalls)|$(jq -r ".records[] | select(.id == \"$_bu\") | .state" "$AD/build-output.json")|$(_outcome)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
