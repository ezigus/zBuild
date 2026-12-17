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
#     (`<name>-*-result.json`) — findings are records
# OG4 [change] no reader parses a design document's fenced blocks
#     (```acceptance, ```steps, ```supersedes): design's parts are its records
# OG5 [change] no finding is routed by a takes: topic: the topics are ask, tests
#     and change, and no stage file names a findings topic — a finding reaches
#     the stage whose kind its fix names, from the records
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

assert_eq "[OG1] no ANSWER <id>: line is asked for or read" "" "$(_code_uses 'ANSWER <its id>|stage_answer_forms|_ZB_ANSWER_FORMS')"
assert_eq "[OG2] no JSON reply envelope: contract, parser, validator or envelope lint" "" \
    "$(_code_uses '_llm_output_contract|_llm_envelope_|_llm_recover_envelope_json|_llm_emit_violation|_llm_with_json_output|lint-llm-envelope')"
assert_eq "[OG3] no code reads per-stage findings files or routed side results" "" \
    "$(_code_uses '\*-findings\.json|-\*-result\.json')"
assert_eq "[OG4] no reader parses a design document's fenced blocks" "" "$(_code_uses '```(acceptance|steps|supersedes)')"

_topics="$(grep -E '^ZBUILD_STAGE_TOPICS=' "$REPO_ROOT/core/plugin-registry/manifest-validation.sh")"
assert_eq "[OG5] the topics are ask, tests and change" "ZBUILD_STAGE_TOPICS=(ask tests change)" "$_topics"
assert_eq "[OG5] no stage file names a findings topic" "" \
    "$(cd "$REPO_ROOT" && grep -l -E 'topic:[[:space:]]*[a-z]+-findings' config/stages/*.yaml plugins/*/*/manifest.yaml 2>/dev/null || true)"

print_test_results
