#!/usr/bin/env bash
# tests/unit/shared-readers-test.sh — every stage reads another stage's text, or
# a model's, with the shared readers, not its own stricter copy (#2649, ADR-072 §3).
#
# Why: intake read REQUIREMENT: only at a line's start, so a bulleted or bold
# list failed intake; build kept backticks in a step's areas; "not mine" was
# routed only when written bare; test-author dropped an already-done report in
# the block form; the lens never saw a part step's not-needed reason; and
# COMMIT_SUMMARY was parsed twice, bare only.
#
# R1 [change] intake reads REQUIREMENT:/LIMIT:/MISSING:/REMOVED: lines written
#             with a bullet, a number or bold
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every stage reads with the shared readers (#2649)"
setup_test_env "shared-readers"

# ── R1 ───────────────────────────────────────────────────────────────────────
print_test_section "R1: intake reads formatted labels"
# shellcheck source=../../plugins/agent/intake/lib/requirements.sh
source "$REPO_ROOT/plugins/agent/intake/lib/requirements.sh"
_ireq_parse REQUIREMENT $'- REQUIREMENT: RQX-1 the reader reads it\n**REQUIREMENT:** RQX-2 bold\n1. REQUIREMENT: RQX-3 numbered\n- LIMIT: LMX-1 Do not touch the router\n- REMOVED: RQX-5 — it moved to #2650'
assert_eq "[#2649/R1] bulleted, bold and numbered REQUIREMENT: lines and a bulleted LIMIT: are read" \
    "RQX-1 RQX-2 RQX-3 LMX-1" "${_IREQ_IDS[*]:-}"
assert_eq "[#2649/R1] ...with their words" "the reader reads it|bold|numbered|Do not touch the router" \
    "$(IFS='|'; printf '%s' "${_IREQ_TEXTS[*]:-}")"
assert_eq "[#2649/R1] ...a bulleted REMOVED: line is read" "RQX-5" "${_IREQ_RM_IDS[*]:-}"
assert_eq "[#2649/R1] ...and nothing is called malformed" "" "${_IREQ_FORM[*]:-}"
_ireq_parse MISSING $'**MISSING:** RQX-4 the gap the list left\n- NOT-A-REQUIREMENT: RQX-9 — it is how, not what'
assert_eq "[#2649/R1] a bold MISSING: line is read" "RQX-4" "${_IREQ_IDS[*]:-}"
assert_eq "[#2649/R1] ...and a bulleted NOT-A-REQUIREMENT: line" "RQX-9" "${_IREQ_NR_IDS[*]:-}"

# ── R2 ───────────────────────────────────────────────────────────────────────
print_test_section "R2: a step's areas and serves, formatting aside"
# shellcheck source=../../scripts/lib/design-steps.sh
source "$REPO_ROOT/scripts/lib/design-steps.sh"
zb_design_step_split 'Read the reply whole | areas: `scripts/lib/x.sh` | serves: `DSX-1`'
assert_eq "[#2649/R2] backticked serves are read" "DSX-1" "$_ZB_STEP_SERVES"
assert_eq "[#2649/R2] ...and the areas without their backticks" "scripts/lib/x.sh" "${_ZB_STEP_AREAS//[[:space:]]/}"
assert_eq "[#2649/R2] ...and the step's words without its labels" "Read the reply whole" "$_ZB_STEP_DESC"
zb_design_step_split 'Read the reply whole| Areas: scripts/lib/x.sh |**Serves:** DSX-1, DSX-2'
assert_eq "[#2649/R2] a label in any case, bold, with no space before its bar" "DSX-1 DSX-2" "$_ZB_STEP_SERVES"
assert_eq "[#2649/R2] ...its areas" "scripts/lib/x.sh" "${_ZB_STEP_AREAS//[[:space:]]/}"
assert_eq "[#2649/R2] ...and its words" "Read the reply whole" "$_ZB_STEP_DESC"
# shellcheck source=../../plugins/agent/build/lib/steps.sh
source "$REPO_ROOT/plugins/agent/build/lib/steps.sh" 2>/dev/null
zb_design_step_split 'Read the reply whole | areas: `scripts/lib/x.sh` | serves: `DSX-1`'
if _build_steps_in_area "scripts/lib/x.sh" "$_ZB_STEP_AREAS"; then assert_pass "[#2649/R2] build's area check takes a quote in that backticked area"
else assert_fail "[#2649/R2] build's area check takes a quote in that backticked area" "refused scripts/lib/x.sh in: $_ZB_STEP_AREAS"; fi

# ── R3 ───────────────────────────────────────────────────────────────────────
print_test_section "R3: a \"not mine\" is routed whatever its marks or case"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; mkdir -p "$ZBUILD_EVENTS_DIR"
R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/core" "$R/tests/unit"
printf 'one line\n' > "$R/core/x.sh"; printf 'guard line\n' > "$R/tests/unit/guard-test.sh"
export ZBUILD_REPO_ROOT="$R"
_l() { grep "^$1|" "$TEST_TEMP_DIR/$2" | sed -n 1p | cut -d'|' -f2-; }
(
    # shellcheck source=../../plugins/agent/build/plugin.sh
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    echo "B1|$(_build_test_wrong $'ANSWER RLRT-5: **not mine** — the scan logic lives in tests/unit/guard-test.sh; the test-author stage must fix it\n' | tr '\n' '~')"
    A="$TEST_TEMP_DIR/artb"; mkdir -p "$A"
    _build_write_handoffs "$A" $'ANSWER RLRT-2: NOT MINE — design must change SPEC-2\n'
    echo "B2|$(tr -d '\n' < "$A/build-design-result.json" 2>/dev/null)"
) > "$TEST_TEMP_DIR/r3b.out" 2>/dev/null
assert_contains "[#2649/R3] build hands a bold not mine naming a test file to test-author" "$(_l B1 r3b.out)" "RLRT-5: tests/unit/guard-test.sh:"
assert_contains "[#2649/R3] ...and a capitals NOT MINE saying design must, to design" "$(_l B2 r3b.out)" "RLRT-2"
(
    # shellcheck source=../../plugins/agent/test-author/plugin.sh
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    A="$TEST_TEMP_DIR/artt"; mkdir -p "$A"
    _ta_write_code_findings "$A" $'ANSWER RLRT-7: `not mine` — the code must change: core/x.sh: the guard reads it\n'
    echo "T1|$(tr -d '\n' < "$A/test-author-code-result.json" 2>/dev/null)"
) > "$TEST_TEMP_DIR/r3t.out" 2>/dev/null
assert_contains "[#2649/R3] test-author hands a backticked not mine to build" "$(_l T1 r3t.out)" "RLRT-7"
assert_contains "[#2649/R3] ...with its reason, the marks and dash aside" "$(_l T1 r3t.out)" "answered not mine: the code must change: core/x.sh"

# ── R4 ───────────────────────────────────────────────────────────────────────
print_test_section "R4: test-author's already-done report, in every form, never dropped"
D="$TEST_TEMP_DIR/design.md"; BASE="$TEST_TEMP_DIR/base"; mkdir -p "$BASE"
printf 'old line\n' > "$BASE/a.sh"
printf '%s\n' '# Design' '' '```acceptance' 'DSX-1[code]: the reader reads it' '  Given: a reply' '  When: it is read' '  Then: it is whole' 'WIRING: none' '```' > "$D"
(
    # shellcheck source=../../plugins/agent/test-author/plugin.sh
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _ta_already_done "$D" $'DSX-1: already_done\nwhy: the old code does it\nquote: a.sh | old line' "$BASE"
    echo "D1|$_TA_DONE_IDS|${_TA_DONE_FINDINGS[*]:-}"
    _ta_already_done "$D" $'DSX-1: already_done\nquote: a.sh | old line' "$BASE"
    echo "D2|$_TA_DONE_IDS|${_TA_DONE_FINDINGS[*]:-}"
    _ta_already_done "$D" 'DSX-1[code]: already_done | WHY: the old code does it | QUOTE: a.sh | old line' "$BASE"
    echo "D3|$_TA_DONE_IDS|${_TA_DONE_FINDINGS[*]:-}"
    _ta_already_done "$D" 'the reader for the parser is already_done in the old code' "$BASE"
    echo "D4|$_TA_DONE_IDS|${_TA_DONE_FINDINGS[*]:-}"
    _ta_already_done "$D" 'the reader for DSX-1 is already_done in the old code' "$BASE"
    echo "D5|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
) > "$TEST_TEMP_DIR/r4.out" 2>/dev/null
assert_eq "[#2649/R4] a block report with a why is read (guard)" "DSX-1|" "$(_l D1 r4.out)"
assert_eq "[#2649/R4] a block report with a quote and no why is read" "DSX-1|" "$(_l D2 r4.out)"
assert_eq "[#2649/R4] a report under a <id>[tag]: head is read" "DSX-1|" "$(_l D3 r4.out)"
assert_eq "[#2649/R4] a sentence that mentions already_done is no report and no finding" "|" "$(_l D4 r4.out)"
assert_eq "[#2649/R4] ...one naming a SPEC right before the word is a report it cannot read, said" "|1" "$(_l D5 r4.out)"

# ── R5 ───────────────────────────────────────────────────────────────────────
print_test_section "R5: the lens reads every not-needed step label build writes"
LA="$TEST_TEMP_DIR/r5/artifacts"; mkdir -p "$LA"
(
    # shellcheck source=../../plugins/agent/build/plugin.sh
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    # shellcheck disable=SC2034  # read by _build_steps_said_v, in its scope
    declare -A kind=([1]=not [2]=not) said=([1]="the reader already joins it" [2]="the router already does it") _BSL=([1]="1.2" [2]="3")
    _build_steps_said_v _s1 1; _build_steps_said_v _s2 2
    jq -n --arg a "$_s1" --arg b "$_s2" '{result_contract:"v2",verdict:"pass",data:{steps:[$a,$b]}}' > "$LA/build-summary.json"
    printf '%s\n%s\n' "$_s1" "$_s2" > "$TEST_TEMP_DIR/r5/written"
)
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" 2>/dev/null
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" 2>/dev/null
_ctx="$(ZBUILD_ARTIFACT_DIR="$LA" ZBUILD_STAGE_INPUTS="" artifact_dir="$LA" _rl_context 2>/dev/null)"
assert_eq "[#2649/R5] (setup) build's writer wrote a part's label" "step 1.2: not needed — the reader already joins it" \
    "$(sed -n 1p "$TEST_TEMP_DIR/r5/written")"
assert_contains "[#2649/R5] the lens is shown a part step's not-needed reason" "$_ctx" "step 1.2: not needed — the reader already joins it"
assert_contains "[#2649/R5] ...and a whole step's (guard)" "$_ctx" "step 3: not needed — the router already does it"

# ── R6 ───────────────────────────────────────────────────────────────────────
print_test_section "R6: COMMIT_SUMMARY read by one reader, its formatting aside"
# shellcheck source=../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh" 2>/dev/null
# shellcheck source=../../plugins/agent/build/lib/commit.sh
source "$REPO_ROOT/plugins/agent/build/lib/commit.sh" 2>/dev/null
for _form in '**COMMIT_SUMMARY:** guard the resume read' '- COMMIT_SUMMARY: guard the resume read' \
             '`COMMIT_SUMMARY`: guard the resume read' $'COMMIT_SUMMARY:\nguard the resume read'; do
    _r="$(_route_parse_commit_summary_line $'work done\n'"$_form"$'\nLOOP_COMPLETE')"
    assert_eq "[#2649/R6] the router reads '${_form%%$'\n'*}'" "guard the resume read" "$_r"
    _r="$(_build_parse_commit_summary $'work done\n'"$_form"$'\nLOOP_COMPLETE' "the plan's title")"
    assert_eq "[#2649/R6] ...and build's commit subject is it, not the plan's title" "guard the resume read" "${_r%%$'\n'*}"
done

# ── #2647 follow-up (automated review of PR #2651) ───────────────────────────
print_test_section "acceptance_units_v: the second pass starts with no part open"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
_au=(); acceptance_units_v _au $'```acceptance\n        WIRING: scripts/lib/a.sh\nDSX-1[code]: it is read\n    Then: a part\n```'
assert_contains "[#2649] an indented WIRING that opens the block is WIRING, whatever part the first pass ended on" \
    "$(printf '%s\n' "${_au[@]}")" $'W\x1fscripts/lib/a.sh'

# ── Review round 1 ───────────────────────────────────────────────────────────
print_test_section "review 1: design's step checks, globs, labels in words, intake bold, summaries, already-done prose"
SD="$TEST_TEMP_DIR/steps-design.md"
printf '%s\n' '# D' '' '```steps' '- Change the test | Areas: tests/unit/x-test.sh | serves: DSX-1' \
    '- Change three|areas: tests/unit/y-test.sh | serves: DSX-1' '```' > "$SD"
_sa=(); zb_design_step_areas_v _sa "$SD"
printf '%s\n' '# D' '' '```steps' '- Change one | areas: a.sh | serves: DSX-1' '' 'Change two |areas: tests/unit/z-test.sh | serves: DSX-1' '```' > "$SD.unmarked"
assert_contains "[#2649/R2] design's test-folder check reads a step's | Areas: as build does" "${_sa[*]:-}" "tests/unit/x-test.sh"
assert_contains "[#2649/R2] ...and |areas: with no space before the bar" "${_sa[*]:-}" "tests/unit/y-test.sh"
_su=(); zb_design_steps_unmarked_v _su "$SD.unmarked"
assert_contains "[#2649/R2] design's unmarked-step check sees an unmarked |areas: step" "${_su[*]:-}" "Change two"
zb_design_step_split 'Widen the reader | areas: `*` | serves: DSX-1'
assert_eq "[#2649/R2] a glob area stays a glob (build refuses it), never no area" "*" "${_ZB_STEP_AREAS//[[:space:]]/}"
zb_design_step_split 'Widen the reader | areas: plugins/*/lib/a.sh, **scripts/lib/b.sh** | serves: DSX-1'
assert_eq "[#2649/R2] ...a * inside a path is kept; bold around a path is not" "plugins/*/lib/a.sh,scripts/lib/b.sh" "${_ZB_STEP_AREAS//[[:space:]]/}"
zb_design_step_split 'Teach the `|areas:` reader bold | areas: tests/unit/x-test.sh | serves: DSX-1'
assert_eq "[#2649/R2] a label quoted before the step's own is a label written twice" "areas" "${_ZB_STEP_TWICE:-}"
_ireq_parse REQUIREMENT $'- REQUIREMENT: **RQX-2** — bold id\n- **LIMIT:** LMX-1 **Do not** touch it\n**REQUIREMENT: RQX-3 — all bold**\n1) `REQUIREMENT`: RQX-4 code-marked label\n> REQUIREMENT: RQX-5 quoted'
assert_eq "[#2649/R1] a bold id, a bold Do not, a bold line, 1), code marks and a quote mark are read" \
    "RQX-2 LMX-1 RQX-3 RQX-4 RQX-5" "${_IREQ_IDS[*]:-}"
assert_eq "[#2649/R1] ...with their words, bold aside" "bold id|Do not touch it|all bold|code-marked label|quoted" \
    "$(IFS='|'; printf '%s' "${_IREQ_TEXTS[*]:-}")"
assert_eq "[#2649/R1] ...and nothing is called malformed" "" "${_IREQ_FORM[*]:-}"
for _cs in 'rename foo_' 'guard `x`' 'fix glob a*'; do
    assert_eq "[#2649/R6] the summary '$_cs' keeps its own last character" "$_cs" \
        "$(_route_parse_commit_summary_line "COMMIT_SUMMARY: $_cs")"
done
assert_eq "[#2649/R6] a summary wrapped in bold is read without it" "fix the thing" "$(_route_parse_commit_summary_line 'COMMIT_SUMMARY: **fix the thing**')"
assert_eq "[#2649/R6] ...and a wholly bold line too" "fix the thing" "$(_route_parse_commit_summary_line '**COMMIT_SUMMARY: fix the thing**')"
(
    # The check is that both callers go through the one shared reader, so it is
    # the one function replaced here, in a subshell, and nothing else.
    zb_commit_summary_v() { local -n _o="$1"; _o="ONE-READER"; }   # determinism-ok: proves R6's one reader — router and build both call it
    echo "O1|$(_route_parse_commit_summary_line 'COMMIT_SUMMARY: x')"
    _r="$(_build_parse_commit_summary 'COMMIT_SUMMARY: x' "the plan's title")"; echo "O2|${_r%%$'\n'*}"
) > "$TEST_TEMP_DIR/one.out" 2>/dev/null
assert_eq "[#2649/R6] the router reads the summary through the one reader" "ONE-READER" "$(_l O1 one.out)"
assert_eq "[#2649/R6] ...and so does build" "ONE-READER" "$(_l O2 one.out)"
(
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    A="$TEST_TEMP_DIR/artw"; mkdir -p "$A"
    _build_write_handoffs "$A" $'ANSWER RLRT-2: wrong — design must change SPEC-2, the finding is mistaken\nANSWER RLRT-3: done — changed it\n'
    echo "W1|$([[ -e "$A/build-design-result.json" ]] && cat "$A/build-design-result.json" | tr -d '\n' || echo none)"
) > "$TEST_TEMP_DIR/w.out" 2>/dev/null
assert_eq "[#2649/R3] a wrong or done answer is never routed as not mine" "none" "$(_l W1 w.out)"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _ta_already_done "$D" $'- **DSX-1**: already_done | WHY: the old code does it | QUOTE: a.sh | old line' "$BASE"
    echo "E1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    _ta_already_done "$D" $'I wrote the other tests first; none is already_done.\nANSWER TAFND-1: fixed — wrote its test instead of reporting already_done\nDSX-1: already_done\nwhy: the old code does it\nquote: a.sh | old line' "$BASE"
    echo "E2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    _ta_already_done "$D" 'DSX 1: already_done | QUOTE: a.sh | old line' "$BASE"
    echo "E3|$_TA_DONE_IDS|${_TA_DONE_FINDINGS[*]:-}"
) > "$TEST_TEMP_DIR/e.out" 2>/dev/null
assert_eq "[#2649/R4] a bulleted, bold id head is read as every judge's line is" "DSX-1|0" "$(_l E1 e.out)"
assert_eq "[#2649/R4] prose that only mentions already_done is no report and no finding" "DSX-1|0" "$(_l E2 e.out)"
assert_contains "[#2649/R4] a report it cannot read is said, naming its line" "$(_l E3 e.out)" "DSX 1"

# ── Review round 2 ───────────────────────────────────────────────────────────
print_test_section "review 2: code spans in a step, marks on areas and serves, intake's own words, summaries, reports"
printf '%s\n' '# D' '' '```steps' '- Change it | **Areas:** tests/unit/w-test.sh | serves: DSX-1' \
    '- Teach the test `zb_x` | Areas: tests/unit/v-test.sh | serves: DSX-1' '```' > "$SD"
_sa=(); zb_design_step_areas_v _sa "$SD"
assert_contains "[#2649/R2] a bold Areas: label is read by design's test-folder check" "${_sa[*]:-}" "tests/unit/w-test.sh"
assert_contains "[#2649/R2] ...and a step whose words end in a code span keeps its areas" "${_sa[*]:-}" "tests/unit/v-test.sh"
for _st in 'Teach `zb_commit_summary_v`|areas: scripts/lib/r.sh|serves: DSX-1' 'Teach `zb_x` | **areas:** scripts/lib/r.sh | **serves:** DSX-1'; do
    zb_design_step_split "$_st"
    assert_eq "[#2649/R2] '${_st:0:30}…': the areas after a code span are read" "scripts/lib/r.sh" "${_ZB_STEP_AREAS//[[:space:]]/}"
done
zb_design_step_split 'Teach the ` | areas:` reader | areas: tests/unit/x-test.sh | serves: DSX-1'
assert_eq "[#2649/R2] ...with a space before its bar too" "areas" "${_ZB_STEP_TWICE:-}"
zb_design_step_split 'Add foo | areas: ** | serves: DSX-1'
assert_eq "[#2649/R2] an area of marks alone is kept as written, never no area" "**" "${_ZB_STEP_AREAS//[[:space:]]/}"
zb_design_step_split 'Do it | areas: a.sh | serves: *DSX-1*, **DSX-2**'
assert_eq "[#2649/R2] a serves id in single or double marks is read" "DSX-1 DSX-2" "$_ZB_STEP_SERVES"
_ireq_parse REQUIREMENT $'REQUIREMENT: RQAB-1 the lint reads every `**/*.sh` file and keeps **every** line\n- LIMIT: LMX-2 Do not touch scripts/**/*.sh'
assert_eq "[#2649/R1] a requirement's own words keep their globs and inline bold" \
    'the lint reads every `**/*.sh` file and keeps **every** line|Do not touch scripts/**/*.sh' "$(IFS='|'; printf '%s' "${_IREQ_TEXTS[*]:-}")"
assert_eq "[#2649/R6] a backticked label leaves the summary's own closing backtick" 'rename `foo` to `bar`' \
    "$(_route_parse_commit_summary_line '`COMMIT_SUMMARY`: rename `foo` to `bar`')"
assert_eq "[#2649/R6] ...an underscore-marked label its last _" "keep snake_" "$(_route_parse_commit_summary_line '_COMMIT_SUMMARY_: keep snake_')"
assert_eq "[#2649/R6] ...and two bold spans are not one wrapping the text" "**a** and **b**" "$(_route_parse_commit_summary_line 'COMMIT_SUMMARY: **a** and **b**')"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _ta_already_done "$D" $'DSX-1[code]: already_done\nwhy: the old code does it\nquote: a.sh | old line' "$BASE"
    echo "F1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    for _r in $'DSX-1 — already_done\nwhy: x\nquote: a.sh | old line' $'**DSX-1** already_done\nquote: a.sh | old line' 'DSX-1 = already_done | QUOTE: a.sh | old line' 'DSX 1: **already_done**'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "F2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
) > "$TEST_TEMP_DIR/f.out" 2>/dev/null
assert_eq "[#2649/R4] a block report under a <id>[tag]: head is read" "DSX-1|0" "$(_l F1 f.out)"
assert_eq "[#2649/R4] a report with a dash, no colon, = or bold already_done is read or said, never dropped" \
    "4" "$(grep -cE '^F2\|(DSX-1\|0|\|[1-9])' "$TEST_TEMP_DIR/f.out")"
_nmw=""; zb_answer_not_mine_v _nmw 'TAFND-1: **Not mine — design must fix it**'
assert_eq "[#2649/R3] a bold-wrapped not mine's reason has no stray marks" "design must fix it" "$_nmw"

# ── Review round 3 ───────────────────────────────────────────────────────────
print_test_section "review 3: the last label of each kind is the step's; already-done ids; a bold none"
for _st in 'handle the ` char | areas: lib/a.sh` | serves: DSX-1' 'x | serves: `DSX-1 | areas: lib/a.sh' \
           'strip the trailing ` mark | serves: DSX-1 | areas: lib/a.sh' 'Add the reader | areas:`lib/a.sh` | serves: DSX-1' \
           'Add the reader|areas:`lib/a.sh`|serves:`DSX-1`'; do
    zb_design_step_split "$_st"
    assert_eq "[#2649/R2] '${_st:0:34}…': a stray or touching backtick never hides a label" "lib/a.sh|DSX-1" \
        "${_ZB_STEP_AREAS//[[:space:]]/}|$_ZB_STEP_SERVES"
done
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in 'None is already_done.' 'Not already_done: DSX-2 needs a new guard' 'Nothing already_done.' '**Not already_done** — each SPEC has a test.'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "G1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
    _ta_already_done "$D" $'1. DSX-1[code]: already_done\nwhy: the old code does it\nquote: a.sh | old line' "$BASE"
    echo "G2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    _ta_already_done "$D" $'SPEC DSX-1 is already_done\nwhy: x\nquote: a.sh | old line' "$BASE"
    echo "G3|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
) > "$TEST_TEMP_DIR/g.out" 2>/dev/null
assert_eq "[#2649/R4] short prose with no id that mentions already_done is no report" "4" "$(grep -c '^G1||0$' "$TEST_TEMP_DIR/g.out")"
assert_eq "[#2649/R4] a numbered <id>[tag]: block report is read" "DSX-1|0" "$(_l G2 g.out)"
assert_eq "[#2649/R4] a report with why: and quote: lines under a long head is said, never dropped" "|1" "$(_l G3 g.out)"
_ireq_parse MISSING $'**MISSING:** **none**\n- MISSING: None.'
assert_eq "[#2649/R1] a bold or full-stopped MISSING: none is none" "|" "${_IREQ_IDS[*]:-}|${_IREQ_FORM[*]:-}"

_ireq_parse REQUIREMENT $'`LIMIT:` LMX-3 Do not touch `core/router.sh`\nREQUIREMENT: RQX-6 keeps **every** line'
assert_eq "[#2649/R1] a self-closed label leaves the words' last mark; inline bold after the id stays" \
    'Do not touch `core/router.sh`|keeps **every** line' "$(IFS='|'; printf '%s' "${_IREQ_TEXTS[*]:-}")"
_nmw=""; zb_answer_not_mine_v _nmw 'TAFND-1: **Not mine** — the fix is in **design**'
assert_eq "[#2649/R3] a self-closed not mine leaves its reason's own marks" "the fix is in **design**" "$_nmw"
_nmw=""; zb_answer_not_mine_v _nmw 'TAFND-1: `not mine` — see `foo`'
assert_eq "[#2649/R3] ...a backticked one too" 'see `foo`' "$_nmw"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _ta_already_done "$D" 'The reader for spec DSX-1 is already_done | WHY: x | QUOTE: a.sh | old line' "$BASE"
    echo "H1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
) > "$TEST_TEMP_DIR/h.out" 2>/dev/null
assert_eq "[#2649/R4] a long head with WHY and QUOTE fields is said, never dropped" "|1" "$(_l H1 h.out)"

# ── Review round 4 ───────────────────────────────────────────────────────────
print_test_section "review 4: the first label is the step's, a second is refused; marks on ids; reports under prose"
zb_design_step_split 'Edit the reader | areas: scripts/lib/a.sh | serves: DSX-1 — the label is **| areas:**'
assert_eq "[#2649/R2] a label mentioned after the step's own leaves the areas as written" "scripts/lib/a.sh|DSX-1|areas" \
    "${_ZB_STEP_AREAS//[[:space:]]/}|$_ZB_STEP_SERVES|${_ZB_STEP_TWICE:-}"
zb_design_step_split 'Edit the reader | serves: DSX-1 | areas: scripts/lib/a.sh | serves: DSX-2'
assert_eq "[#2649/R2] ...a second serves: leaves the first one's ids" "DSX-1|serves" "$_ZB_STEP_SERVES|${_ZB_STEP_TWICE:-}"
zb_design_step_split 'Edit the reader | areas: scripts/lib/a.sh | serves: DSX-1'
assert_eq "[#2649/R2] a step with each label once is not flagged" "" "${_ZB_STEP_TWICE:-}"
zb_design_step_split 'Do it | areas: a.sh | serves: _DSX-1_, __DSX-2__'
assert_eq "[#2649/R2] an id never keeps a mark, an underscore one too" "DSX-1 DSX-2" "$_ZB_STEP_SERVES"
zb_design_step_split 'Add it | areas:__init__.py | serves: DSX-1'
assert_eq "[#2649/R2] a path's own leading underscores are kept" "__init__.py" "${_ZB_STEP_AREAS//[[:space:]]/}"
zb_design_step_split 'Add it | __areas:__ lib/a.sh | serves: DSX-1'
assert_eq "[#2649/R2] ...an underscore-marked label's own marks are not" "lib/a.sh" "${_ZB_STEP_AREAS//[[:space:]]/}"
_ireq_parse MISSING $'MISSING: _none_\nMISSING: `none`'
assert_eq "[#2649/R1] an underscore- or code-marked MISSING: none is none" "|" "${_IREQ_IDS[*]:-}|${_IREQ_FORM[*]:-}"
_ireq_parse REQUIREMENT 'REQUIREMENT: none'
assert_contains "[#2649/R1] ...only a MISSING: none; a REQUIREMENT: none has no id" "${_IREQ_FORM[*]:-}" "no id"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in $'SPEC DSX-1 is already_done\nWHY: x\nQUOTE: a.sh | old line' $'SPEC DSX-1 is already_done\nwhy: x' \
              $'SPEC DSX-1 is already_done\nquote: a.sh | old line' 'DSX-1[code] — already_done'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "I1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
    for _r in 'Note: no SPEC here is already_done, I wrote a test anyway.' 'Nothing is already_done; see the quote: below'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "I2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
    for _h in '> DSX-1[code]:' 'DSX-1 [code]:' '1. **DSX-1[code]**:' '**DSX-1**[code]:'; do
        _ta_already_done "$D" "$_h already_done"$'\nwhy: the old code does it\nquote: a.sh | old line' "$BASE"
        echo "I3|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
) > "$TEST_TEMP_DIR/i.out" 2>/dev/null
assert_eq "[#2649/R4] an id right before the word, with WHY or QUOTE lines or a tagged head, is said" \
    "4" "$(grep -cE '^I1\|\|1$' "$TEST_TEMP_DIR/i.out")"
assert_eq "[#2649/R4] prose with no id, or a word quote: with no quoted line, is no report" \
    "2" "$(grep -cE '^I2\|\|0$' "$TEST_TEMP_DIR/i.out")"
assert_eq "[#2649/R4] a quoted, spaced, numbered bold, or bold-id tagged head is read" \
    "4" "$(grep -cE '^I3\|DSX-1\|0$' "$TEST_TEMP_DIR/i.out")"

# ── Review round 5 ───────────────────────────────────────────────────────────
print_test_section "review 5: a mark after the colon stays the area's; a not is no report; fields in marks"
for _st in 'Edit the reader | areas:* | serves: DSX-1|*' 'Edit the reader | areas:*scripts/lib/a.sh* | serves: DSX-1|*scripts/lib/a.sh*' \
           'Edit the reader | areas:_ | serves: DSX-1|_' 'Edit the reader | **areas:**scripts/lib/a.sh | serves: DSX-1|scripts/lib/a.sh' \
           'Edit the reader | *areas:* scripts/lib/a.sh | serves: DSX-1|scripts/lib/a.sh'; do
    zb_design_step_split "${_st%|*}"
    assert_eq "[#2649/R2] '${_st:16:24}…': a mark after the colon is the label's only if it opened the label" "${_st##*|}" "${_ZB_STEP_AREAS//[[:space:]]/}"
done
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in $'None of these SPECs is already_done.\nWHY: each needs code this change adds.' \
              $'None of these SPECs is already_done.\nWhy: each needs code this change adds.' \
              $'DSX-2 is not already_done, so I wrote its test.\nWhy: the old code has no guard.'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "J1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
    for _r in $'SPEC DSX-1 is already_done\n  - why: x\n  - quote: a.sh | old line' $'SPEC DSX-1 is already_done\n**why:** x\n**quote:** a.sh | old line'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "J2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
    for _r in $'SPEC DSX-1 is already_done\nQUOTE: a.sh | old line' $'SPEC DSX-1 is already_done\nWHY: x'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "J3|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
    _ta_already_done "$D" $'The reader is already_done-ish.\n\nSome other line.\n\nQUOTE: a.sh | old line' "$BASE"; echo "J4|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
) > "$TEST_TEMP_DIR/j.out" 2>/dev/null
assert_eq "[#2649/R4] a line saying a SPEC is not already_done, with a Why: under it, is no report" "3" "$(grep -cE '^J1\|\|0$' "$TEST_TEMP_DIR/j.out")"
assert_eq "[#2649/R4] a report under prose with bulleted or bold fields is said, never dropped" "2" "$(grep -cE '^J2\|\|1$' "$TEST_TEMP_DIR/j.out")"
assert_eq "[#2649/R4] an id right before the word, with a lone uppercase QUOTE: or WHY: line, is said" "2" "$(grep -cE '^J3\|\|1$' "$TEST_TEMP_DIR/j.out")"
assert_eq "[#2649/R4] ...but not one under another line" "|0" "$(_l J4 j.out)"

# ── Review round 6 ───────────────────────────────────────────────────────────
print_test_section "review 6: a no or not elsewhere in a report never drops it"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _f=$'\nwhy: the old code does it\nquote: a.sh | old line' _F=$'\nWHY: the old code does it\nQUOTE: a.sh | old line'
    for _r in "no change needed: DSX-1 is already_done$_f" "DSX-1 needs no new code; it is already_done$_f" \
              'DSX-1 is not new: already_done | why: x | quote: a.sh | old line' \
              'DSX-1 (no new code needed) is already_done | WHY: x | QUOTE: a.sh | old line' \
              'No new test — DSX-1 is already_done | WHY: the old code does it | QUOTE: a.sh | old line' \
              "I did not write a test for DSX-1 because it is already_done.$_F" \
              "Nothing to add — DSX-1 is already_done$_F" "DSX-1 is already_done, and DSX-2 is not already_done$_f" \
              'SPEC DSX-1 needs no new code: it is already_done | WHY: the old code does it | QUOTE: a.sh | old line' \
              $'No test: SPEC DSX-1 is already_done\nWHY: x' $'SPEC DSX-1 is already_done\n**Why**: x\n**Quote**: a.sh | old line' \
              $'SPEC DSX-1 is already_done\n- **Why**: x'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "K1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r:0:24}"
    done
) > "$TEST_TEMP_DIR/k.out" 2>/dev/null
assert_eq "[#2649/R4] a report with a no, not or nothing elsewhere in it is said, never dropped" "12" "$(grep -cE '^K1\|\|1\|' "$TEST_TEMP_DIR/k.out")"

# ── Review round 7 ───────────────────────────────────────────────────────────
print_test_section "review 7: a report is an id right before the word, or quoted code; any other mention is prose"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in $'No SPEC is already_done.\nWhy: each needs new code.' $'No SPEC here is already_done; every one needs a test.\nWhy: the reader is new.' \
              $'Not one SPEC is already_done.\nWhy: all are new.' $'There is no already_done SPEC.\nWhy: all are new.' \
              $'DSX-1 isn\'t already_done.\nWhy: the reader is new.' $'Neither SPEC is already_done.\nWhy: both need new code.' \
              $'DSX-1 is not `already_done`.\nWHY: x' $'None is `already_done`.\nWHY: x' $'None were already_done.\nWHY: x' \
              'DSX-1 is not `already_done` | why: it needs new code' $'DSX-1 is not **already_done**\nWHY: new' \
              $'I first thought it was already_done, but it is not; I wrote its test.\nWhy: it is new.'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "L1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r:0:24}"
    done
    for _r in 'Nothing more needed — DSX-1 is already_done | WHY: it does it' 'None needed, DSX-1 is already_done | WHY: x' \
              'None of them need a test — DSX-1 is already_done | WHY: the old code does it' \
              $'Nothing to add — DSX-1 is already_done\nwhy: the old code does it' \
              'None needed new code, DSX-1 is already_done | WHY: the old code does it' \
              'Nothing to add. DSX-1 already_done' 'Done. DSX-1 already_done' 'Checked: DSX-1 already_done' 'I think DSX-1 is already_done'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "L2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r:0:24}"
    done
) > "$TEST_TEMP_DIR/l.out" 2>/dev/null
assert_eq "[#2649/R4] a denial in any words, with a Why: and no quoted code, is no report" "12" "$(grep -cE '^L1\|\|0\|' "$TEST_TEMP_DIR/l.out")"
assert_eq "[#2649/R4] a line with an id right before the word is said, whatever comes before it" "9" "$(grep -cE '^L2\|\|1\|' "$TEST_TEMP_DIR/l.out")"

# ── Review round 8 ───────────────────────────────────────────────────────────
print_test_section "review 8: a QUOTE: label after a blank or a fence, more joining words, ids that are not words"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in $'The reader is already_done.\n\nQUOTE: a.sh | old line' $'The reader is already_done.\nWhy: it reads it\n\nQuote: a.sh | old line' \
              $'The reader is already_done.\n```\nQUOTE: a.sh | old line\n```' 'DSX-1 was already_done | WHY: x' \
              'DSX-1 and DSX-2 are already_done' 'DSX-1, already_done' 'DSX-1 (code) already_done' 'DSX-1 → already_done' \
              $'Report: already_done for DSX-1\nwhy: x\nquote: a.sh | old line' $'The reader is already_done.\nQUOTE: a.sh | old line' \
              '**DSX-1** is already_done' '`DSX-1` is already_done | WHY: x' 'DSX-1 IS already_done'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "M1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _r in $'No SPEC is already_done.\n- **Why:** there is no old line to quote' $'No SPEC is already_done.\n- WHY: nothing to quote' \
              'I wrote tests for all of them; found 0 already_done.' 'Step 1 is already_done.'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "M2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
) > "$TEST_TEMP_DIR/m.out" 2>/dev/null
assert_eq "[#2649/R4] a QUOTE: under prose (after a blank or a fence too), an id marked or joined by was, are, IS, a comma, an arrow or (…), a quoted non-SPEC head: said" \
    "13" "$(grep -cE '^M1\|\|1\|' "$TEST_TEMP_DIR/m.out")"
assert_eq "[#2649/R4] the word quote in a WHY:, a count or a Step 1 is no id and no quote: prose" "4" "$(grep -cE '^M2\|\|0\|' "$TEST_TEMP_DIR/m.out")"

# ── Review round 9 ───────────────────────────────────────────────────────────
print_test_section "review 9: a head denying the word is never verified; a quote is a file and a line; two joiners; any locale"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _q=$'\nQUOTE: a.sh | old line'
    for _r in "DSX-1: already_done? No, it needs new code; I wrote its test.$_q" "DSX-1: already_done-ish, not really$_q" \
              "DSX-1: already_done (no — see the test I wrote)$_q"; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "N1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _r in $'No SPEC is already_done.\n- **Quote:** none — every SPEC needs new code' $'No SPEC is already_done.\n\nWhy: none needs it\n\nQUOTE: none' \
              'Nothing is already_done | why: all new | quote: none' 'Report: already_done for none' 'Summary: already_done items are listed below'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "N2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _r in 'DSX-1: is already_done' 'DSX-1 (code) is already_done' 'DSX-1 => already_done' "DSX-1's already_done" 'DSX-1 -> already_done' \
              'DSX-1 and DSX-2 were already_done' 'DSX1 is already_done' $'The reader is already_done.\n  ```\n  QUOTE: a.sh | old line\n  ```' \
              $'The reader is already_done.\n1. QUOTE: a.sh | old line' $'Report: already_done for DSX-1\nWHY: x\nQUOTE: a.sh | old line' \
              $'I first thought DSX-1 was already_done, but it is not; I wrote its test.\nWhy: it is new.'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "N3|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    _ta_already_done "$D" 'DSX-9: already_done | WHY: x | QUOTE: a.sh | old line' "$BASE"; echo "N4|${_TA_DONE_FINDINGS[*]:-}"
    for _r in 'DSX-1 → already_done' 'DSX-1 — already_done' 'DSX-1 – already_done'; do
        LC_ALL=C _ta_already_done "$D" "$_r" "$BASE"; echo "N5|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|$_r"
    done
) > "$TEST_TEMP_DIR/n.out" 2>/dev/null
assert_eq "[#2649/R4] a head that denies the word after it, quoting old code, is never verified: it is said" "3" "$(grep -cE '^N1\|\|1\|' "$TEST_TEMP_DIR/n.out")"
assert_eq "[#2649/R4] a Quote: of no file and line, or a head that is no SPEC and quotes nothing: prose" "5" "$(grep -cE '^N2\|\|0\|' "$TEST_TEMP_DIR/n.out")"
assert_eq "[#2649/R4] two joiners, => and 's, ->, were, no hyphen, an indented fence, a numbered QUOTE:, uppercase fields under a non-SPEC head, an id right before a denied word: said" \
    "11" "$(grep -cE '^N3\|\|1\|' "$TEST_TEMP_DIR/n.out")"
assert_contains "[#2649/R4] a report for an id that is no SPEC says so" "$(_l N4 n.out)" "DSX-9 is no SPEC"
assert_eq "[#2649/R4] a dash or an arrow joins an id to the word in any locale" "3" "$(grep -cE '^N5\|\|1\|' "$TEST_TEMP_DIR/n.out")"

# ── Review round 10 ──────────────────────────────────────────────────────────
print_test_section "review 10: a tag is a status word; is: joins; a table row; a quote's bar has words after it"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _f=$'\nwhy: x\nquote: a.sh | old line'
    for _r in "DSX-1[not done — I wrote its test]: already_done$_f" "**DSX-1** [withdrawn]: already_done$_f" \
              'DSX-1 is: already_done' 'DSX-1 (code) is: already_done' 'DSX-1 was: already_done' 'DSX-1 is, already_done' \
              '| DSX-1 | already_done |'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "O1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    _ta_already_done "$D" '| No SPEC is already_done | quote: none |' "$BASE"; echo "O2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    _ta_already_done "$D" "DSX-1 [done]: already_done$_f" "$BASE"; echo "O3|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    for _r in $'Report: already_done\nQUOTE: a.sh | old line' 'Report: already_done | WHY: x | QUOTE: a.sh | old line' \
              'DSX-1 - already_done' 'DSX-1 = already_done' $'The reader is already_done.\n1. WHY: x\n2. QUOTE: a.sh | old line'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "O4|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _r in 'Summary: already_done' 'DSX-1 (a) (b) (c) (d) already_done'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "O5|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|$_r"
    done
    for _r in "DSX-1: already_done.$_f" "DSX-1: already_done!$_f"; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "O6|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
) > "$TEST_TEMP_DIR/o.out" 2>/dev/null
assert_eq "[#2649/R4] a tag that is no status word, is:, was:, is, and a table row: said, never verified" "7" "$(grep -cE '^O1\|\|1\|' "$TEST_TEMP_DIR/o.out")"
assert_eq "[#2649/R4] a table cell's closing bar is no quoted line" "|0" "$(_l O2 o.out)"
assert_eq "[#2649/R4] ...and a status-word tag is still read" "DSX-1|0" "$(_l O3 o.out)"
assert_eq "[#2649/R4] a word head that is no SPEC with its QUOTE:, a hyphen or = joiner, a numbered WHY: then QUOTE: under prose: said" \
    "5" "$(grep -cE '^O4\|\|1\|' "$TEST_TEMP_DIR/o.out")"
assert_eq "[#2649/R4] a word head with no quote, and four joiners: prose" "2" "$(grep -cE '^O5\|\|0\|' "$TEST_TEMP_DIR/o.out")"
assert_eq "[#2649/R4] a full stop or ! after the word is still a report: verified" "2" "$(grep -cE '^O6\|DSX-1\|0$' "$TEST_TEMP_DIR/o.out")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
