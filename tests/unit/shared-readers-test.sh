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
# R1 [change] (#2678) a requirement line written with a bullet, a number, or bold
#             or code marks round its code is never lost: the one parser every
#             stage's take uses names it, with the form to write it in (in the
#             record form a line with anything before its id is a problem,
#             decided with the user 2026-12-03, ADR-077 §8; #2649 read such
#             lines as they were)
# (R2, R3: design's steps and build's answers are records now, read by the one
#  record reader — record-reply-test.sh, build-reply-form-test.sh.)
# R4 [change] (#2678) test-author's already-done report, a record of its own, is
#             never dropped either: a line it cannot read is named for the model
# R5 the lens is shown each not-needed step answer build's summary carries
# R6 COMMIT_SUMMARY is read by one reader, its formatting aside
#
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every stage reads with the shared readers (#2649)"
setup_test_env "shared-readers"
_l() { grep "^$1|" "$TEST_TEMP_DIR/$2" | sed -n 1p | cut -d'|' -f2-; }

# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
export ZBUILD_RUN_ID=shared-readers ZBUILD_STAGE_TRY=1
_rd() {   # <file> <stage-json> <reply> — what the one parser reads: each op's kind:id/code, then its problems
    local o="" p="" m; m="$(zb_rec_message engine x "" "" "$1")"
    zb_rec_reply_ops_v o p "$1" "$m" "$2" "$3"
    printf '%s|%s' "$(jq -r '[.[] | "\(.op):\(.id // .code)"] | join(" ")' <<< "$o" 2>/dev/null)" "$p"
}

# ── R1 ───────────────────────────────────────────────────────────────────────
print_test_section "R1: a marked requirement line is named, never lost"
IQ='{"by": "intake", "prefix": "RQ", "creates": ["requirement"]}'
for _m in '- RQBLT: open — the bulleted one' '**RQBLD**: open — the bold one' '2. RQNUM: open — the numbered one' '`RQCOD`: open — the code-marked one'; do
    _r1="$(_rd "$TEST_TEMP_DIR/r1.json" "$IQ" $'RQKEPT: open — the plain one\n\n'"$_m")"
    assert_contains "[#2649/R1] a requirement line in markup is named, with the form to write it in (${_m:0:12})" \
        "${_r1#*|}" "line 3: not in the form: a record line is <id or code>: <state> — <text>"
done

# ── R4 ───────────────────────────────────────────────────────────────────────
print_test_section "R4: test-author's already-done report is never dropped"
TQ='{"by": "test-author", "prefix": "TA", "creates": ["test", "finding"]}'
assert_eq "[#2649/R4] a report record in the form is read, with its fields" "new:TADONE|" \
    "$(_rd "$TEST_TEMP_DIR/r4.json" "$TQ" $'TADONE: open — DSX-1 is already met by the code\nkind: finding\nquote: scripts/a.sh | x=1')"
for _m in '- **TADONE**: open — DSX-1 is already met by the code' 'TADONE already met: the code does it'; do
    _r4="$(_rd "$TEST_TEMP_DIR/r4b.json" "$TQ" "$_m")"
    assert_contains "[#2649/R4] a report it cannot read is named for the model, never dropped (${_m:0:12})" "${_r4#*|}" "line 1:"
done

# ── R5 ───────────────────────────────────────────────────────────────────────
print_test_section "R5: the lens reads every not-needed step label build writes"
LA="$TEST_TEMP_DIR/r5/artifacts"; mkdir -p "$LA"
# Build's summary, by build's own summary writer: each step's answer, one a line.
(
    # shellcheck source=../../plugins/agent/build/lib/summary.sh
    source "$REPO_ROOT/plugins/agent/build/lib/summary.sh" >/dev/null 2>&1
    _build_steps_check() { _BUILD_STEP_LINES=("DSRDR-1: not needed: the reader already joins it" "DSRTR-1: not needed: the router already does it"); }
    _build_trace_check() { :; }
    # shellcheck disable=SC2034  # read by the summary writer, by dynamic scope
    { artifact_dir="$LA" output_summary_json="$LA/build-summary.json" terminated_reason=done_sentinel files_changed_count=1 files_changed_json='["a.sh"]' iterations=1; scope_violations=(); }
    _build_write_build_summary >/dev/null 2>&1
)
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" 2>/dev/null
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" 2>/dev/null
_ctx="$(ZBUILD_ARTIFACT_DIR="$LA" ZBUILD_STAGE_INPUTS="" artifact_dir="$LA" _rl_context 2>/dev/null)"
assert_contains "[#2649/R5] (setup) build's summary carries each step's answer" "$(jq -r '.data.steps | join("|")' "$LA/build-summary.json" 2>/dev/null)" "DSRDR-1: not needed: the reader already joins it"
assert_contains "[#2649/R5] the lens is shown each not-needed reason" "$_ctx" "DSRDR-1: not needed: the reader already joins it"
assert_contains "[#2649/R5] ...every one" "$_ctx" "DSRTR-1: not needed: the router already does it"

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

print_test_section "R6: a summary keeps its own marks; R3: the shared not-mine reader (issue-acceptance's hand-off)"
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
assert_eq "[#2649/R6] a backticked label leaves the summary's own closing backtick" 'rename `foo` to `bar`' \
    "$(_route_parse_commit_summary_line '`COMMIT_SUMMARY`: rename `foo` to `bar`')"
assert_eq "[#2649/R6] ...an underscore-marked label its last _" "keep snake_" "$(_route_parse_commit_summary_line '_COMMIT_SUMMARY_: keep snake_')"
assert_eq "[#2649/R6] ...and two bold spans are not one wrapping the text" "**a** and **b**" "$(_route_parse_commit_summary_line 'COMMIT_SUMMARY: **a** and **b**')"
_nmw=""; zb_answer_not_mine_v _nmw 'TAFND-1: **Not mine — design must fix it**'
assert_eq "[#2649/R3] a bold-wrapped not mine's reason has no stray marks" "design must fix it" "$_nmw"

_nmw=""; zb_answer_not_mine_v _nmw 'TAFND-1: **Not mine** — the fix is in **design**'
assert_eq "[#2649/R3] a self-closed not mine leaves its reason's own marks" "the fix is in **design**" "$_nmw"
_nmw=""; zb_answer_not_mine_v _nmw 'TAFND-1: `not mine` — see `foo`'
assert_eq "[#2649/R3] ...a backticked one too" 'see `foo`' "$_nmw"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
