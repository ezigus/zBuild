#!/usr/bin/env bash
# tests/unit/old-forms-gone-test.sh — the forms the records replaced are gone
# (#2681, ADR-077): no engine or plugin code defines or calls them, so no stage
# can fall back to one.
#
# OG1 [change] no answer is asked for, or read, as an `ANSWER <id>:` line: every
#     stage that answers findings answers in its record form
# OG2 [change] no JSON reply envelope: no contract block, envelope parser or
#     validator, and no lint of envelope fields — models reply in the plain-line
#     record form
# OG3 [change] no code reads findings files: neither per-stage findings files
#     (`*-findings.json`) nor a stage's findings routed into side results
#     (`<name>-*-output.json`) — findings are records
# OG4 [change] no reader parses a design document's fenced blocks
#     (```acceptance, ```steps, ```supersedes): design's parts are its records
# OG5 [change] no finding is routed by a takes: topic: the topics are ask, tests
#     and change, and no stage file names a findings topic — a finding reaches
#     the stage whose kind its fix names, from the records
# OG6 [change] no reader of the UNCLEAR reply line: a question is a record
#     (#2680), so no reply is read for `UNCLEAR …` lines — neither unclear.sh's
#     line readers and check-answer readers, nor the reply splitter's question
#     handling; the questions people read are drawn from the records alone, and
#     an old-form line (`UNCLEAR: <id> | <question> | <assumed>`) is no question
# OG7 [change] no output destination code (ADR-010 §3, amended): no
#     destinations dispatcher, no `emit_output`, no output-github-comment plugin
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the forms the records replaced are gone (#2681)"
setup_test_env "old-forms-gone"

# _code_uses <ERE> — the engine and plugin files (tests and comments aside) that
# use it, one a line; nothing when none does.
_code_uses() {
    local f out=""
    while IFS= read -r f; do
        [[ "$f" == */tests/* ]] && continue
        grep -v -E '^[[:space:]]*#' "$REPO_ROOT/$f" > "$TEST_TEMP_DIR/body" 2>/dev/null || true
        grep -q -E "$1" "$TEST_TEMP_DIR/body" && out+="$f"$'\n'
    done < <(cd "$REPO_ROOT" && git ls-files -- scripts core plugins config package.json)
    printf '%s' "$out"
}

assert_eq "[OG1] no ANSWER <id>: line is asked for" "" "$(_code_uses 'ANSWER <|stage_answer_forms|_ZB_ANSWER_FORMS')"
# The reader: a reply's `ANSWER <id>:` line is no unit of its own — it is the
# text of the line before it, as any line that starts no unit is.
# shellcheck source=../../scripts/lib/reply-units.sh
source "$REPO_ROOT/scripts/lib/reply-units.sh"
_og1=""; zb_reply_join_v _og1 $'the build is done\nANSWER LCAN-1: fixed — the guard is back\nanswer LCAN-2: wrong — it holds'
assert_eq "[OG1] no ANSWER <id>: line is read as an answer" \
    "the build is done ANSWER LCAN-1: fixed — the guard is back answer LCAN-2: wrong — it holds" "$_og1"
assert_eq "[OG2] no JSON reply envelope: contract, parser, validator or envelope lint" "" \
    "$(_code_uses '_llm_output_contract|_llm_envelope_|_llm_recover_envelope_json|_llm_emit_violation|_llm_with_json_output|lint-llm-envelope')"
assert_eq "[OG3] no code reads per-stage findings files or routed side results" "" \
    "$(_code_uses '\*-findings\.json|-\*-result\.json')"
assert_eq "[OG4] no reader parses a design document's fenced blocks" "" "$(_code_uses '```(acceptance|steps|supersedes)')"

_topics="$(grep -E '^ZBUILD_STAGE_TOPICS=' "$REPO_ROOT/core/plugin-registry/manifest-validation.sh")"
assert_eq "[OG5] the topics are ask, tests and change" "ZBUILD_STAGE_TOPICS=(ask tests change)" "$_topics"
assert_eq "[OG5] no stage file names a findings topic" "" \
    "$(cd "$REPO_ROOT" && grep -l -E 'topic:[[:space:]]*["'"'"']?[a-z]+-findings' config/stages/*.yaml plugins/*/*/manifest.yaml 2>/dev/null || true)"

# shellcheck source=../../scripts/lib/unclear.sh
source "$REPO_ROOT/scripts/lib/unclear.sh"
_og6_def=""
for _og6_f in zb_unclear_lines_text_v zb_unclear_lines_v zb_unclear_plain_v zb_unclear_check_v \
              zb_unclear_list_v zb_unclear_judge_block_v zb_unclear_answer_v zb_unclear_answers_v \
              zb_unclear_finding_v zb_unclear_cap_v; do
    declare -F "$_og6_f" >/dev/null && _og6_def+="$_og6_f "
done
assert_eq "[OG6] unclear.sh defines no reader of UNCLEAR reply lines or check answers" "" "$_og6_def"
assert_eq "[OG6] no text asks for an UNCLEAR line (ZB_UNCLEAR_RULES, ZB_UNCLEAR_FORM)" "" \
    "${ZB_UNCLEAR_RULES+rules }${ZB_UNCLEAR_FORM+form}"
_og6_p=""; _og6_rc=0; zb_unclear_parse_v _og6_p "UNCLEAR: Q1 | is it x? | ASSUMED: yes" || _og6_rc=$?
assert_eq "[OG6] an old-form UNCLEAR: line is no question" "1" "$_og6_rc"
assert_eq "[OG6] the reply splitter has no UNCLEAR handling" "" \
    "$(grep -v -E '^[[:space:]]*#' "$REPO_ROOT/scripts/lib/reply-units.sh" | grep -n 'UNCLEAR' || true)"

assert_eq "[OG7] no output destination code" "" \
    "$(_code_uses 'core/output/destinations\.sh|emit_output|_dest_(local_report|gh_check_run|step_summary|github_comment)|output-github-comment')"

print_test_results
