#!/usr/bin/env bash
# tests/unit/trace-rule-test.sh — everything a stage produces traces to the work
# it was handed: one rule, in one set of words, for every stage that makes a
# model call (#2629, ADR-069).
#
# Why: on #1722 run 45872552515 build changed scripts/lib/acceptance-block.sh —
# in no design step's areas — so a test would pass. issue-acceptance said "no
# requirement asks for it" and accepted it if the file stayed under 500 lines;
# the scope lens judged it needed "for the test". Nothing asked for it.
#
# T1 [change] §1 the shared pieces: a path lies in an area (a file, a folder);
#             the rule names what was handed and the kind of record changed to
#             ask for more — never a stage (audit E, F28), says a change
#             only a test needs is asked for by nothing, and that nothing is
#             kept on a condition about how it is done; the finding says take
#             it out or answer not mine, naming who adds
# T2 [change] §2 build: a file its round changed that no step's areas hold is
#             a finding, which says to take it out or raise a finding for
#             design about it; one in a step's areas, a test file, or a design
#             with no steps is none; a fixed answer to a finding that quotes
#             the file does not trace it (decided with the user 2026-12-14:
#             build changes only files a step's areas hold); one handed to
#             design waits (#2678: build's answers are its records)
# T3 [change] §2 build's prompt: a done answer to a finding names each file it
#             changed; every change traces to a design step, in the rule
# T4 [change] §2 design: a SPEC that covers nothing, or an id intake did not
#             list, is refused; one covering a listed requirement or limit is
#             not; with no list, nothing is asked
# T5 [change] §3 intake's check names a listed item the issue does not state
# T6 [change] §3 test-author's check: the rule (#2678: its findings are its
#             records, check: unasked)
# T7 [change] §3 issue-acceptance's reverse question: the rule — a file a test
#             needs is no longer asked for by that — and each part it names
#             is taken out (amended 2026-11-27)
# T8 [change] §3 the scope lens judges by the rule
# T11 [change] §3 (amended 2026-12-11) the scope lens sets each statement the
#             change writes into a spec beside the code that carries it out
# T10 [change] (ADR-065) build's trace check reads build's records from the
#             step check's one read, when the step check ran first
# (T9 moved, #2679: issue-acceptance's findings are records — the engine's
#  ACCEPTED IF for a part nothing asks for is issue-acceptance-test UT2.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "everything a stage produces traces to the work it was handed (#2629)"
setup_test_env "trace-rule"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_flat() { tr -s '[:space:]' ' ' <<< "$1"; }

# ── T1 ───────────────────────────────────────────────────────────────────────
print_test_section "T1: the shared rule and finding"
# shellcheck source=../../scripts/lib/trace.sh
source "$REPO_ROOT/scripts/lib/trace.sh" 2>/dev/null
_cov() { if zb_trace_covered "$1" "$2" 2>/dev/null; then echo yes; else echo no; fi; }
assert_eq "[T1] a file that is an area lies in it" "yes" "$(_cov scripts/lib/a.sh "scripts/lib/a.sh docs/x.md")"
assert_eq "[T1] a file under a folder area lies in it" "yes" "$(_cov plugins/p/lib/b.sh "plugins/p/")"
assert_eq "[T1] a file elsewhere does not" "no" "$(_cov scripts/lib/acceptance-block.sh "plugins/tool/test/lib/acceptance-check.sh")"
assert_eq "[T1] a path that climbs out lies in no area" "no" "$(_cov plugins/p/../../etc/x "plugins/p/")"
_rule=""; zb_trace_rule_v _rule "a requirement" "the issue's text" 2>/dev/null
assert_contains "[T1] the rule names what was handed" "$_rule" "Everything here must trace to a requirement."
assert_contains "[T1] ...a change only a test would pass with is asked for by nothing" "$_rule" "never by a test that would pass with it: such a test asks for more than it was given: the test must change (fix: test), and the change to the code is asked for by nothing"
assert_contains "[T1] ...what nothing asks for is taken out, or the kind that asks is changed to ask for it" "$_rule" "What nothing asks for is taken out, or the issue's text is changed to ask for it"
_lr=""; zb_trace_list_rule_v _lr "a sentence of the issue" "the issue's text" 2>/dev/null
assert_contains "[T1] ...the list rule too" "$_lr" "What nothing asks for is taken out, or the issue's text is changed to ask for it"
# F28: no stage's prompt names a stage in the rule: each passes a kind of record.
_cl="$(grep -rhoE 'zb_trace(_list)?_rule_v [_a-z]+ "[^"]*" "[^"]*"' "$REPO_ROOT/plugins" | sed -E 's/.*" "([^"]*)"$/\1/' | sort -u | tr '\n' '|')"
assert_eq "[T1] every caller names a kind of record, never a stage (F28)" "a design part|the issue's text|" "$_cl"
assert_contains "[T1] ...never kept on a condition about how it is done" "$_rule" "never kept on a condition about how it is done"
_f=""; zb_trace_finding_v _f "your change to x.sh" "design step" "design-part" 2>/dev/null
assert_contains "[T1] the finding: take it out, or keep it" "$_f" "your change to x.sh traces to no design step — take it out, or, when it must stay, answer "
# The answer it tells a stage to give is the finding kind's word for not
# mine, naming a kind, as the definitions have them (audit B: a not-mine
# re-points by kind, never names a stage).
_fw="$(jq -r '.answers[] | select(test("not"))' "$REPO_ROOT/config/records/finding.json")"
assert_contains "[T1] ...answer the definitions' not-mine word, naming the kind that must add what asks for it" "$_f" "answer $_fw with fix: design-part"

# ── T2 ───────────────────────────────────────────────────────────────────────
print_test_section "T2: build's round traces to its steps and its answers"
# shellcheck source=../../scripts/lib/test-paths.sh
source "$REPO_ROOT/scripts/lib/test-paths.sh"
# shellcheck source=../../plugins/agent/build/lib/steps-specs.sh
source "$REPO_ROOT/plugins/agent/build/lib/steps-specs.sh"
# shellcheck source=../../plugins/agent/build/lib/steps-trace.sh
source "$REPO_ROOT/plugins/agent/build/lib/steps-trace.sh" 2>/dev/null
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="trace-rule" ZBUILD_STAGE_TRY=1
TR="$TEST_TEMP_DIR/t2-repo"; mkdir -p "$TR"
_t2_steps() {   # <step records> — design's steps, by design's own reply path, loaded as build loads them
    _build_steps_load "$(zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/t2d.XXXXXX")" $'DSEVNT: proposed — the event is emitted\ntype: spec\ntag: code\nrequirements: RQEVNT-1\nparts: When: it runs\nparts: Then: it is emitted'"$1")"
}
# test's finding for build, by its own writer; build's answer to it, by the records library.
_tf=""; zb_rec_new_v _tf "$TEST_TEMP_DIR/t2-art/test-output.json" test finding TEFAIL "tests/unit/design-checks-test.sh fails" '{"about": "DSSTEP-1", "fix": "change"}' >/dev/null
_t2() {   # <files> [state] [quote] [text] — build's answer, then its trace check's findings, one a line
    local art; art="$(mktemp -d "$TEST_TEMP_DIR/t2a.XXXXXX")"; cp "$TEST_TEMP_DIR/t2-art/test-output.json" "$art/"
    [[ -n "${2:-}" ]] && zb_rec_answer "$art/build-output.json" build "$(zb_rec_message engine build "$_tf" "$_tf" "$art/test-output.json")" \
        "$_tf" "$2" "${4:-fixed it}" "$(jq -nc --arg q "${3:-}" 'if $q == "" then {} else {quote: $q} end')" "$art/test-output.json" >/dev/null
    _BUILD_STEP_FINDINGS=() _BUILD_STEP_ABOUT=() _BUILD_STEP_LINES=()
    artifact_dir="$art" _build_trace_check "$1" "$TR" 2>/dev/null
    printf '%s\n' "${_BUILD_STEP_FINDINGS[@]+"${_BUILD_STEP_FINDINGS[@]}"}"
}
_t2_steps $'\n\nDSEMIT: proposed — emit outcome and reason\ntype: step\nareas: plugins/tool/test/lib/acceptance-check.sh\nserves: DSEVNT-1\nwork: the change — serves DSEVNT-1\n\nDSADRA: proposed — amend the ADR\ntype: step\nareas: docs/adr/\nserves: DSEVNT-1\nwork: the change — serves DSEVNT-1'
F=scripts/lib/acceptance-block.sh
_r="$(_t2 $'plugins/tool/test/lib/acceptance-check.sh\nscripts/lib/acceptance-block.sh\ndocs/adr/ADR-069.md')"
assert_contains "[T2] a file in no step's areas is a finding naming it" "$_r" "$F traces to no step of the plan"
assert_contains "[T2] ...saying take it out, or raise a finding about it" "$_r" "take it out, or, when it must stay, raise a finding about this one"
assert_eq "[T2] ...one finding: the files in a step's areas are none" "1" "$(grep -c 'traces to no' <<< "$_r")"
assert_contains "[T2] a fixed answer to a finding build was given, quoting the file, does not trace it" "$(_t2 "$F" fixed "$F | [[ \$in_block -eq 1 ]] && return 1")" "$F traces to no step of the plan"
assert_contains "[T2] ...nor one in backticks" "$(_t2 "$F" fixed "\`$F | [[ \$in_block -eq 1 ]] && return 1\`")" "$F traces to no step of the plan"
assert_contains "[T2] ...nor a wrong answer" "$(_t2 "$F" wrong "$F | x" "fine")" "$F traces to no step of the plan"
assert_eq "[T2] ...the finding names only the design step: no answer to a finding traces a file" "0" "$(grep -c 'answered fixed' <<< "$(_t2 "$F" fixed "$F | x")")"
assert_eq "[T2] a file in the test folders is none (build may not change them)" "" "$(_t2 'tests/unit/x-test.sh')"
_t2_steps $'\n\nDSDIRA: proposed — a\ntype: step\nareas: ./scripts/lib/\nserves: DSEVNT-1\nwork: the change — serves DSEVNT-1\n\nDSCONF: proposed — b\ntype: step\nareas: `config/x.json`\nserves: DSEVNT-1\nwork: the change — serves DSEVNT-1'
assert_eq "[T2] an area written ./dir/ holds the files under it" "" "$(_t2 "$F")"
assert_eq "[T2] ...one in backticks holds its file" "" "$(_t2 "config/x.json")"
_t2_steps $'\n\nDSWHOL: proposed — a\ntype: step\nareas: .\nserves: DSEVNT-1\nwork: the change — serves DSEVNT-1'
assert_eq "[T2] the area . is the whole repository" "" "$(_t2 "scripts/lib/x.sh")"
_BUILD_STEP_DESC=(); _BUILD_STEP_AREAS=()
assert_eq "[T2] a design with no steps is not checked" "" "$(_t2 "$F")"

# ── T10 ──────────────────────────────────────────────────────────────────────
print_test_section "T10: the trace check reads what the step check read"
# shellcheck source=../../plugins/agent/build/lib/steps.sh
source "$REPO_ROOT/plugins/agent/build/lib/steps.sh" 2>/dev/null
_t2_steps $'\n\nDSEMIT: proposed — emit outcome and reason\ntype: step\nareas: plugins/tool/test/lib/acceptance-check.sh\nserves: DSEVNT-1\nwork: the change — serves DSEVNT-1'
A10="$(mktemp -d "$TEST_TEMP_DIR/t10.XXXXXX")"; cp "$TEST_TEMP_DIR/t2-art/test-output.json" "$A10/"
# Build's finding that $F traces to no step, and its finding handing it to design.
_u10="" _h10=""
zb_rec_new_v _u10 "$A10/build-output.json" build finding BUTRCE "$F traces to no step of the plan — take it out" '{"type": "own-check", "check": "change-check", "about": "DSEMIT-1", "fix": "change"}' >/dev/null
zb_rec_new_v _h10 "$A10/build-output.json" build finding BUHAND "design must add a step whose areas hold $F" \
    "$(jq -nc --arg a "$_u10" '{type: "handed", about: $a, fix: "design-part"}')" >/dev/null
_BUILD_STEP_FINDINGS=() _BUILD_STEP_ABOUT=() _BUILD_STEP_LINES=()
_build_steps_check "$TR" "$A10" T2 >/dev/null 2>&1
: > "$TEST_TEMP_DIR/jqn10"; _BUILD_STEP_FINDINGS=()
( jq() { printf x >> "$TEST_TEMP_DIR/jqn10"; command jq "$@"; }
  artifact_dir="$A10" _build_trace_check "$F"$'\nscripts/lib/other.sh' "$TR" 2>/dev/null
  printf '%s\n' "${_BUILD_STEP_FINDINGS[@]+"${_BUILD_STEP_FINDINGS[@]}"}" > "$TEST_TEMP_DIR/t10.out" )
assert_eq "[T10] (fixture) build handed its finding on $F to design" "2" "$(jq '[.records[] | select(.kind == "finding")] | length' "$A10/build-output.json" 2>/dev/null)"
assert_eq "[T10] after the step check, the trace check runs no jq; a file handed to design waits, another is a finding" "0|0|1" \
    "$(wc -c < "$TEST_TEMP_DIR/jqn10" | tr -d ' ')|$(grep -c "^$F traces" "$TEST_TEMP_DIR/t10.out")|$(grep -c '^scripts/lib/other.sh traces' "$TEST_TEMP_DIR/t10.out")"

# The same finding filed under the check's old name, by a run before it was
# renamed (#2863), in the words it had then (#2868): the file handed to design still waits.
A10o="$(mktemp -d "$TEST_TEMP_DIR/t10o.XXXXXX")"; cp "$TEST_TEMP_DIR/t2-art/test-output.json" "$A10o/"
_u10="" _h10=""
zb_rec_new_v _u10 "$A10o/build-output.json" build finding BUTRCE "$F traces to no design step — take it out" '{"type": "own-check", "check": "build-check", "about": "DSEMIT-1", "fix": "change"}' >/dev/null
zb_rec_new_v _h10 "$A10o/build-output.json" build finding BUHAND "design must add a step whose areas hold $F" \
    "$(jq -nc --arg a "$_u10" '{type: "handed", about: $a, fix: "design-part"}')" >/dev/null
_BUILD_STEP_FINDINGS=() _BUILD_STEP_ABOUT=() _BUILD_STEP_LINES=()
_build_steps_check "$TR" "$A10o" T2 >/dev/null 2>&1
_BUILD_STEP_FINDINGS=()
( artifact_dir="$A10o" _build_trace_check "$F" "$TR" 2>/dev/null
  printf '%s\n' "${_BUILD_STEP_FINDINGS[@]+"${_BUILD_STEP_FINDINGS[@]}"}" > "$TEST_TEMP_DIR/t10o.out" )
assert_eq "[T10] a file handed to design waits when its finding has the check's old name (#2863)" "0" "$(grep -c "^$F traces" "$TEST_TEMP_DIR/t10o.out")"
# ...and build may hand it, about that finding.
( source "$REPO_ROOT/plugins/agent/build/lib/reply.sh" 2>/dev/null
  _ops="$(jq -nc --arg a "$_u10" '[{op: "new", kind: "finding", code: "BUFIND", text: "x must stay", fields: {type: "handed", about: $a, fix: "design-part"}, line: 1}]')"
  _BUILD_RECF="$A10o/build-output.json" _BUILD_STEP_IDS=" DSEMIT-1 "; _ZB_REC_HOLD_HARD=""
  _build_hold "$_ops" > /dev/null 2>&1; printf '%s' "${_ZB_REC_HOLD_HARD:-}" > "$TEST_TEMP_DIR/t10h.out" )
assert_eq "[T10] build may hand a finding with the check's old name, about it (#2863)" "" "$(<"$TEST_TEMP_DIR/t10h.out")"

# ── T2b ──────────────────────────────────────────────────────────────────────
print_test_section "T2b: the files build's round changed"
G="$TEST_TEMP_DIR/t2b"; mkdir -p "$G"
( cd "$G" && git init -q -b main && git config user.email t@t && git config user.name t
  mkdir -p lib && printf 'a\n' > lib/old.sh && printf 'b\n' > lib/gone.sh && printf 'c\n' > keep.sh
  git add -A && git commit -qm base ) >/dev/null 2>&1
_base="$(git -C "$G" rev-parse HEAD)"
( cd "$G" && printf 'x\n' >> keep.sh && git commit -qam "Build earlier pass" -m "Zbuild-Stage: build"
  git mv lib/old.sh lib/new.sh && git rm -q lib/gone.sh && printf 'n\n' > "lib/with space.sh" && git add -N "lib/with space.sh" ) >/dev/null 2>&1
_fl=""; _build_trace_files_v _fl "$G" "$_base" 2>/dev/null
assert_contains "[T2b] an earlier pass's commit is in the round" "$_fl" "keep.sh"
assert_contains "[T2b] a moved file is its new path" "$_fl" "lib/new.sh"
_lacks "[T2b] ...not its old one" "$_fl" "lib/old.sh"
assert_contains "[T2b] a removed file is in it" "$_fl" "lib/gone.sh"
assert_contains "[T2b] a name with a space is read whole" "$_fl" "lib/with space.sh"

# ── T3 ───────────────────────────────────────────────────────────────────────
print_test_section "T3: build's prompt"
# shellcheck source=../../plugins/agent/build/lib/prompt.sh
source "$REPO_ROOT/plugins/agent/build/lib/prompt.sh"
_bp="$(_flat "$(_build_compose_instructions)")"
_br=""; ( source "$REPO_ROOT/plugins/agent/build/lib/reply.sh" >/dev/null 2>&1; _build_records_instructions_v _br "$TEST_TEMP_DIR/r.txt"; printf '%s' "$_br" ) > "$TEST_TEMP_DIR/t3-rec" 2>/dev/null
# Decision: a quote names its place first, in the words its check names (ADR-077 §9): build's answer quotes code.added.
assert_contains "[T3] a fixed answer to a finding quotes a line it added" "$(_flat "$(cat "$TEST_TEMP_DIR/t3-rec")")" \
    "<its id>: fixed — <what you changed> quote: code: <file> | <a line this change added>"
assert_contains "[T3] ...every change traces to a step of the plan, in the rule" "$_bp" \
    "Everything here must trace to a step of the plan."
assert_contains "[#2855/OK3] ...a test that asks for more than it was given is a change to the test" "$_bp" \
    "such a test asks for more than it was given: the test must change (fix: test)"
assert_eq "[T3] ...no fixed answer names a file into the change" "0" "$(grep -c 'no fixed answer names' <<< "$_bp")"

# ── T4 ───────────────────────────────────────────────────────────────────────
print_test_section "T4: every SPEC covers a requirement intake listed"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
_ROOT="$TEST_TEMP_DIR/repo"; mkdir -p "$_ROOT/scripts"; printf 'one\n' > "$_ROOT/scripts/x.sh"
export ZBUILD_REPO_ROOT="$_ROOT"
_t4() {   # <name> <requirements of DSWORK-2> [no-req] — design's records, then its checks
    local _a="$TEST_TEMP_DIR/t4-$1"; mkdir -p "$_a"
    zb_test_design "$_a" $'DSWORK: proposed — the gate fails on a missing file\ntype: spec\ntag: code\nrequirements: RQGATE-1\nparts: When: it runs\nparts: Then: it fails\n\nDSWORK: proposed — the gate names the file\ntype: spec\ntag: code\nrequirements: '"$2"$'\nparts: When: it runs\nparts: Then: it names it\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null
    [[ "${3:-}" == no-req ]] || zb_test_requirements "$_a" "$(cat "$T4_REQ")" >/dev/null
    _design_checks "$_a/design-output.json" "$_ROOT" "$([[ "${3:-}" == no-req ]] || printf '%s' "$_a/intake-output.json")"
    _VIOL="$(printf '%s\n' "${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}")"
    local _v; _FB="$(for _v in "${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}"; do _dck_plain "$_v"; printf '\n'; done)"
}
# The list intake's own writer makes, through the real router, with only the
# claude binary faked: the check's call is answered "none missing", the
# writer's with the requirement and the limit.
T4_REQ="$TEST_TEMP_DIR/t4-requirements.json"
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
p="$(cat)"
if [[ "$p" == *"Your job: check the list of requirements"* ]]; then r='LOOP_COMPLETE'
else r=$'RQGATE: open — Fail on a missing file.\nsource: HYTEXT-1:2\n\nRQSHAP: open — Do not emit shape events.\nsource: HYTEXT-1:3\nlimit: true'; fi
jq -n --arg r "$r" '{type:"result",subtype:"success",result:$r,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"
( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" PATH="$TEST_TEMP_DIR/bin:$PATH" ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json" \
      ZBUILD_RUN_ID=t4-run ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" \
      ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/t4-events" ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/t4-events/events.jsonl"
  mkdir -p "$ZBUILD_EVENTS_DIR"; : > "$ZBUILD_EVENTS_JSONL"
  # shellcheck source=../../plugins/agent/intake/plugin.sh
  source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _intake_requirements_take '{"title":"Gate","body":"Fail on a missing file.\n\nDo not emit shape events."}' "$TEST_TEMP_DIR/t4-output.json" "$(zb_test_issue_texts "$TEST_TEMP_DIR/t4" '{"title":"Gate","body":"Fail on a missing file.\n\nDo not emit shape events."}')" ) >/dev/null 2>&1
assert_eq "[T4] (fixture) intake's writer listed the requirement and the limit" "RQGATE-1 RQSHAP-1|true" \
    "$(jq -r '[.records[] | select(.kind == "requirement") | .id] | join(" ")' "$TEST_TEMP_DIR/t4-output.json" 2>/dev/null)|$(jq -r '.records[] | select(.id == "RQSHAP-1") | .fields.limit' "$TEST_TEMP_DIR/t4-output.json" 2>/dev/null)"
printf '%s\n' '{"requirements":[{"id":"RQGATE-1","text":"Fail on a missing file."},{"id":"RQSHAP-1","text":"Do not emit shape events.","limit":true}]}' > "$T4_REQ"
_none="$(zb_test_design "$TEST_TEMP_DIR/t4-none" $'DSWORK: proposed — the gate names the file\ntype: spec\ntag: code\nparts: When: it runs\nparts: Then: it names it' 2>&1)"
assert_contains "[T4] a SPEC that covers nothing is refused when design writes it" "$_none" "DSWORK is a SPEC that covers no requirement"
_t4 unknown RQNAME-1
assert_contains "[T4] a SPEC covering an id intake did not list is refused" "$_VIOL" "SPEC_COVERS_UNKNOWN DSWORK-2 RQNAME-1"
# Design's words for a SPEC that covers nothing: not-mine names the kind that
# must change, the definitions' word, never a stage (audit B; ADR-069 §3).
assert_contains "[T4] a SPEC that covers nothing: not-mine with fix: requirement" "$(_dck_plain "SPEC_COVERS_NOTHING DSWORK-2")" \
    "answer $_fw with fix: requirement"
assert_contains "[T4] ...saying so" "$_FB" "DSWORK-2 covers RQNAME-1, which is not a listed requirement or limit"
_t4 listed RQGATE-1
_lacks "[T4] SPECs covering a listed requirement are not refused" "$_VIOL" "SPEC_COVERS_"
_t4 limit RQSHAP-1
_lacks "[T4] a SPEC covering a limit is not refused as untraced" "$_VIOL" "SPEC_COVERS_"
assert_contains "[T4] ...it is refused as covering a limit (ADR-069, LIMIT_COVERED)" "$_VIOL" "LIMIT_COVERED DSWORK-2 RQSHAP-1"
_t4 prefix GATE-1
assert_contains "[T4] an id without intake's prefix is not one intake listed" "$_VIOL" "SPEC_COVERS_UNKNOWN DSWORK-2 GATE-1"
# A file whose name the pattern would match, where the check runs.
: > "$TEST_TEMP_DIR/RQGATE-1x"; cd "$TEST_TEMP_DIR" || exit 1
_t4 glob 'RQGATE-*'
cd - >/dev/null || exit 1
assert_contains "[T4] a covers id is read as written, never a file pattern" "$_VIOL" "SPEC_COVERS_UNKNOWN DSWORK-2 RQGATE-*"
_t4 nolist RQGATE-1 no-req
_lacks "[T4] with no requirements list nothing is asked" "$_VIOL" "SPEC_COVERS_"
# #1608 run 46149344347: the files a SPEC is wired through are never read as
# what it covers (#2678: the wiring is a record of its own).
_a="$TEST_TEMP_DIR/t4-wiring"; mkdir -p "$_a"; zb_test_requirements "$_a" "$(cat "$T4_REQ")" >/dev/null
zb_test_design "$_a" $'DSWORK: proposed — the gate is named in the ADR\ntype: spec\ntag: doc\nrequirements: RQGATE-1\n\nDSWIRE: proposed — the script\ntype: wiring\nfiles: scripts/x.sh' > /dev/null
_design_checks "$_a/design-output.json" "$_ROOT" "$_a/intake-output.json"
_VIOL="$(printf '%s\n' "${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}")"
_lacks "[#2647/SPEC-1] a SPEC beside a WIRING list covers only what it names (the #1608 refusal)" "$_VIOL" "SPEC_COVERS_UNKNOWN"
_lacks "[#2647/SPEC-1] ...and its WIRING is read" "$_VIOL" "WIRING_MISSING"

# ── T5 ───────────────────────────────────────────────────────────────────────
print_test_section "T5: intake's check names an item the issue does not state"
# shellcheck source=../../plugins/agent/intake/lib/requirements.sh
source "$REPO_ROOT/plugins/agent/intake/lib/requirements.sh"
_IREQ_PX=RQ
_ip="$(_flat "$(_ireq_check_own)")"
assert_contains "[T5] a listed item the issue does not state is a not-asked finding (audit E, F15: the check never changes the list)" "$_ip" \
    "or an item no sentence of the issue asks for. It needs no quote"
assert_contains "[T5] ...in the rule's words" "$_ip" "Everything here must trace to a sentence of the issue."

# ── T6 ───────────────────────────────────────────────────────────────────────
print_test_section "T6: test-author's unasked check"
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
_tp="$(_flat "$(_ta_check_own)")"
assert_contains "[T6] the check is given the rule" "$_tp" "Everything here must trace to a SPEC or a step's change."

# ── T7 ───────────────────────────────────────────────────────────────────────
print_test_section "T7: issue-acceptance's reverse question"
# shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" >/dev/null 2>&1
_t7p="$(_flat "$(_ia_prompt "ISSUE-TEXT" "" "" "DIFF-TEXT" "pass" "")")"
assert_contains "[T7] the reverse question gives the rule" "$_t7p" "Everything here must trace to one of the issue's requirements."
_rev="${_t7p#*Then answer the reverse question}"; _rev="${_rev%%type: unasked*}"
# A sentence that says what a test needs is asked for — not the rule's own,
# which says it is asked for only when a requirement asks for it.
# Meaning, not one word: no sentence lets what a test needs, requires or uses
# count as asked for.
_t7s="$(tr '.' '\n' <<< "$_rev" | grep -iE "test" | grep -iE "\b(needs?|needed|requires?|required|uses?|used)\b" | grep -iE "asked for|in scope" || true)"
if [[ -n "$_t7s" ]]; then
    assert_fail "[T7] ...no sentence says what a test needs is asked for" "$_t7s"
else assert_pass "[T7] ...no sentence says what a test needs is asked for"; fi
assert_contains "[T7] each part it names is taken out: its one outcome" "$_t7p" \
    "it is taken out of the change: IACODE: open — <what the change does, and why no requirement asks for it> — ACCEPTED IF: the change without it"

# ── T8 ───────────────────────────────────────────────────────────────────────
print_test_section "T8: the scope lens"
# shellcheck source=../../plugins/agent/review-lens/lib/charters.sh
source "$REPO_ROOT/plugins/agent/review-lens/lib/charters.sh" >/dev/null 2>&1
_sc="$(_flat "$(cat "$REPO_ROOT/plugins/agent/review-lens/lenses/scope.md")")"
_nf="$(awk '/^Not a finding:/{f=1;next} f&&/^$/{exit} f' "$REPO_ROOT/plugins/agent/review-lens/lenses/scope.md")"
_t8s="$(grep -iE "test" <<< "$_nf" | grep -iE "\b(needs?|needed|requires?|required|uses?|used)\b" || true)"
if [[ -n "$_t8s" ]]; then assert_fail "[T8] nothing under Not a finding exempts what a test needs" "$_nf"
else assert_pass "[T8] nothing under Not a finding exempts what a test needs"; fi
_ch="$(_flat "$(_rl_build_lens_prompt scope "DIFF-TEXT" 2>/dev/null)")"
assert_contains "[T8] scope's own sentence on it reaches the built prompt" "$_ch" \
    "A file the change edits because a test needs it is not in scope for that reason"
assert_contains "[T8] the scope lens judges by the rule" "$_ch" "Everything here must trace to a requirement of the issue."
_lacks "[T8] ...its job names no placeholder" "$_ch" "@TRACE_RULE@"

# ── T11 ──────────────────────────────────────────────────────────────────────
print_test_section "T11: what the change says it does, it does"
assert_contains "[T11] the scope lens sets each statement the change writes into a spec beside the code that carries it out" "$_ch" \
    "a statement the change adds to a spec (an ADR, an architecture document) that no code carries out, neither the change nor code already there, or that code the change touches does otherwise"
assert_contains "[T11] ...and the code it touches against the statements the change writes" "$_ch" \
    "Set each statement the change writes into a spec beside the code that carries it out"
assert_contains "[T11] ...a statement the spec itself marks as not yet built is not a finding" "$_ch" \
    "a statement the spec itself marks as not yet built (a proposed ADR, a part it says a later change builds)"
assert_contains "[T11] ...and such a finding is of medium severity" "$_ch" \
    "- medium: it changes a file nothing asked it to touch in a way that alters behaviour, leaves out part of what the issue asked for, or writes into a spec a statement no code carries out, or one the code it touches does otherwise;"

print_test_results
exit $((FAIL > 0))
