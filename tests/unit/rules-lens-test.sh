#!/usr/bin/env bash
# tests/unit/rules-lens-test.sh — a rules lens: a change is reviewed against the
# repository's own rules and the specs they name (#2650; ADR-069).
#
# Why: on #2647 two hand-run reviews caught an ADR statement the change broke and
# ADRs still naming an old parser; no lens in a zbuild run would have.
#
# RL1 [change] the rules lens's job reads the rules every stage is given (the
#              repository's .zbuild/rules.md, or the default rules) and the specs
#              they name, and names what breaks one
# RL2 [change] both shipped templates run it in their lens group, as the architect
# RL3 [change] its job text is read for engine words, as every lens's is
# RL4 [change] on a fixture branch its prompt carries the repository's rules, the
#              change and its job; with no rules file, the default rules
# RL5 [change] a reply that quotes a line and names the rule it breaks is kept
#              as a finding with its quote
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a rules lens: a change is reviewed against the repository's rules (#2650)"
setup_test_env "rules-lens"
_flat() { tr -s '[:space:]' ' ' <<< "$1"; }
LENSES="$REPO_ROOT/plugins/agent/review-lens/lenses"

# ── RL1 ──────────────────────────────────────────────────────────────────────
print_test_section "RL1: the rules lens's job"
_j="$(_flat "$(cat "$LENSES/rules.md" 2>/dev/null)")"
assert_contains "[RL1] it judges the change by the rules it is given" "$_j" "the rules under Rules above"
assert_contains "[RL1] ...this repository's own, or the default rules when it has none" "$_j" "or the default rules when it has none"
assert_contains "[RL1] ...and the specs those rules name, opened" "$_j" "the specs those rules name"
assert_contains "[RL1] ...only inside this repository" "$_j" "never one outside this repository"
assert_contains "[RL1] an ADR statement added with no test in its Enforced by section" "$_j" "a statement added to an ADR with no test named in its Enforced by section"
assert_contains "[RL1] a pipe into head where the rules forbid one" "$_j" "a pipe into \`head\` where the rules forbid one"
assert_contains "[RL1] a spec the change now contradicts" "$_j" "a change that contradicts an ADR or another spec the rules make binding"
assert_contains "[RL1] each finding says which rule, in its own words" "$_j" "names the rule it breaks, in the rule's own words"

# ── RL2 ──────────────────────────────────────────────────────────────────────
print_test_section "RL2: the templates run it"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck disable=SC2043  # one shipped template or stage since #2680
for _tpl in simple; do   # #2680: the deployed template removed
    ( load_template "$REPO_ROOT/config/templates/$_tpl.yaml" >/dev/null 2>&1
      printf '%s\t%s\t%s\n' "${_TPL_MAP_ELEMENTS_review_lenses:-}" "$(awk '/^personas:/ { p = 1; next } p && /^[^[:space:]]/ { p = 0 } p && /^  main:/ { print $2; exit }' "$REPO_ROOT/config/stages/lens-rules.yaml")" "${_TPL_MAP_MAX_review_lenses:-}" ) \
        > "$TEST_TEMP_DIR/rl2-$_tpl"
    IFS=$'\t' read -r _els _pr _max < "$TEST_TEMP_DIR/rl2-$_tpl"
    assert_contains "[RL2] $_tpl: the rules lens is in the lens group" ",$_els," ",lens-rules,"
    assert_eq "[RL2] $_tpl: ...as the architect" "architect" "$_pr"
    assert_eq "[RL2] $_tpl: ...at once with every other lens (max_parallel is the number of lenses)" "$(tr ',' '\n' <<< "$_els" | grep -c .)" "$_max"
done

# ── RL3 ──────────────────────────────────────────────────────────────────────
print_test_section "RL3: its job is read for engine words"
assert_eq "[RL3] lenses/rules.md is a model-facing source" "1" \
    "$(grep -cx 'plugins/agent/review-lens/lenses/rules.md' "$REPO_ROOT/tests/model-facing-sources.txt")"

# ── RL4 / RL5: one lens run on a fixture branch ─────────────────────────────
export ZBUILD_RUN_ID=rules-lens ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; mkdir -p "$ZBUILD_EVENTS_DIR"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
REPLY=""
_route_call_claude() {   # the model, at our innermost wrapper (ADR-012)
    if zb_test_lens_check_answer "$2" > "$TEST_TEMP_DIR/check-answer"; then _ROUTE_RESPONSE="$(cat "$TEST_TEMP_DIR/check-answer")"; return 0; fi
    [[ -s "$TEST_TEMP_DIR/prompt" ]] || printf '%s' "$2" > "$TEST_TEMP_DIR/prompt"; _ROUTE_RESPONSE="$(zb_test_lens_lines "$REPLY" "$2")"; return 0
}
_fixture() {   # <dir> <with rules: yes|no> — a repository and a branch that pipes into head
    local r="$1"; mkdir -p "$r/docs/adr"
    ( cd "$r" && /usr/bin/git init -q -b main && /usr/bin/git config user.email t@t && /usr/bin/git config user.name t
      printf '# a\n' > a.sh; printf '# ADR-054\n' > docs/adr/ADR-054-x.md
      if [[ "$2" == yes ]]; then mkdir -p .zbuild
          printf '%s\n' '## Rules' '- Never pipe into a bare `head` in any .sh file.' '- Every ADR statement has a test, named in the ADR'"'"'s Enforced by section (docs/adr/).' > .zbuild/rules.md; fi
      /usr/bin/git add -A && /usr/bin/git commit -qm base && /usr/bin/git checkout -q -b zbuild/issue-1
      printf 'ls | head -1\n' >> a.sh; /usr/bin/git commit -qam change ) >/dev/null 2>&1   # sigpipe-ok: the fixture plants the broken rule
}
_lens() {   # <repo> — run the rules lens once; its first prompt is in $TEST_TEMP_DIR/prompt
    local r="$1" b="$TEST_TEMP_DIR/blocks-${1##*/}" a="$TEST_TEMP_DIR/art-${1##*/}/artifacts"
    mkdir -p "$b/state" "$a"; : > "$TEST_TEMP_DIR/prompt"
    _stage_block_from_repo review_lenses "$r" > "$b/from-repo.md" 2>/dev/null
    _stage_blocks_write_pw_rules "$b" review_lenses "$b/state" "$b/no-manifest.yaml" "$b/plugins" "" "$r" 2>/dev/null
    printf 'diff --git a/a.sh b/a.sh\n+ls | head -1\n' > "$a/diff.patch"   # sigpipe-ok: the fixture's change, as text
    zb_test_change_record "$a" > /dev/null
    ZBUILD_STAGE_BLOCKS="$b" ZBUILD_REPO_ROOT="$r" ZBUILD_CURRENT_STAGE=lens-rules \
        _TPL_STAGE_FAIL_ON_lens_rules="medium high critical" \
        _review_lens_run_inner rules "" "$a/diff.patch" "$a/lens-rules-output.json" "$a" >/dev/null 2>&1
}
print_test_section "RL4: what the rules lens is given"
_fixture "$TEST_TEMP_DIR/with" yes; _fixture "$TEST_TEMP_DIR/without" no
REPLY='{"score":10,"findings":[]}'
_lens "$TEST_TEMP_DIR/with"; _p="$(_flat "$(cat "$TEST_TEMP_DIR/prompt")")"
assert_contains "[RL4] the repository's own rules" "$_p" "Never pipe into a bare \`head\` in any .sh file."
assert_contains "[RL4] ...named as its .zbuild/rules.md" "$_p" "from its .zbuild/rules.md"
assert_contains "[RL4] the change: the file it changed, to read with git diff" "$_p" "M a.sh"
for _w in "the specs those rules name" "a statement added to an ADR with no test named in its Enforced by section" \
    "a pipe into \`head\` where the rules forbid one" "a change that contradicts an ADR or another spec the rules make binding" \
    "names the rule it breaks, in the rule's own words" "never one outside this repository"; do
    assert_contains "[RL4] the rules lens's job, whole: $_w" "$_p" "$_w"
done
_lens "$TEST_TEMP_DIR/without"; _p="$(_flat "$(cat "$TEST_TEMP_DIR/prompt")")"
assert_contains "[RL4] no rules file: the default rules" "$_p" "Never write secrets, credentials or tokens into any file."
assert_contains "[RL4] ...said to be the default rules" "$_p" "has no .zbuild/rules.md"

print_test_section "RL5: a broken rule is kept as a quoted finding"
REPLY='{"score":4,"findings":[{"severity":"medium","category":"rules","file":"a.sh","quote":"ls | head -1","message":"breaks the rule: Never pipe into a bare `head` in any .sh file.","trigger":"any run of a.sh whose ls output is longer than one line","accepted_if":"a.sh reads ls without a pipe into head"}]}'   # sigpipe-ok: the model's finding quotes the planted line
_lens "$TEST_TEMP_DIR/with"
_r="$TEST_TEMP_DIR/art-with/artifacts/lens-rules-output.json"
# #2679: its findings are records; one whose quote is not in the change is never written.
assert_eq "[RL5] one finding, checked (its quote is in the change)" "1" "$(jq -r '[.records[] | select(.kind == "finding")] | length' "$_r" 2>/dev/null)"
assert_contains "[RL5] it names the rule it breaks" "$(jq -r '.records[0].text' "$_r" 2>/dev/null)" "Never pipe into a bare \`head\`"
assert_eq "[RL5] ...and keeps the line it quoted" "a.sh | ls | head -1" "$(jq -r '.records[0] | ((.history // [])[0].quote // .fields.quote)' "$_r" 2>/dev/null)"   # sigpipe-ok: the line the fixture plants, compared as text

cleanup_test_env
print_test_results
