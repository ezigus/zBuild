#!/usr/bin/env bash
# tests/unit/design-judged-rules-test.sh — design is told the rules its check
# judges by, and checks its whole design against them before it answers
# (#2668, ADR-073 §5).
#
# Why: on #1608 run 46307335803 design used all three tries. Each finding was
# real, but each fix broke a rule the check judges by and the writer was never
# told: a SPEC whose action another already has (duplicate), the three facts of
# a SPEC's status ("by any route, a fallback included"), that every part must be
# needed by the issue ("digits-validated, else default" was refused in try 3),
# and that the SPECs covering a requirement must demand ALL of it.
#
# JR1 [change] design's prompt has the rules its check judges by, under
#              HOW YOUR DESIGN IS JUDGED: the four the writer was not told
# JR2 [change] every line of that section is word for word in the check's
#              prompt: one text, so the two cannot drift
# JR3 [change] design's prompt tells it to check every part of the design
#              against those rules before it answers, kept parts included
# JR4 [guard]  the check's prompt still has those rules
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design is told the rules its check judges by (#2668)"
setup_test_env "design-judged-rules"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
_flat() { tr -s '[:space:]' ' ' <<< "$1"; }

# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"

# Design's own prompt, as the stage sends it (the model is the boundary).
_DP="$TEST_TEMP_DIR/design-prompt.txt"
route_to_model() { [[ -s "$_DP" ]] || printf '%s' "$2" > "$_DP"; return 0; }
apply_scope_redaction() { cp "$1" "$2"; return 0; }
D="$TEST_TEMP_DIR/run"; ST="$D/state"; AD="$ST/artifacts"; mkdir -p "$AD"
git -C "$D" init -q >/dev/null 2>&1
printf 'scope: all\n' > "$ST/scope-manifest.md"
( export ZBUILD_REPO_ROOT="$D"
  _design_stage_run_inner "$ST/scope-manifest.md" "$AD/design.md" "$AD" ) >/dev/null 2>&1
_dp_raw="$(cat "$_DP" 2>/dev/null)"
_dp="$(_flat "$_dp_raw")"

# The check's prompt with every item asked: requirements, steps, decisions.
_cp="$(_flat "$(_dcov_prompt_own reqs steps decision; _dcov_prompt_judge "$TEST_TEMP_DIR/d.md" "DSX-1[code]: x" "RQX-1: x")")"

# The rules the writer was not told on #1608, in the check's words.
_RULES=(
    "Every part must be needed by them and agree with them."
    "Find EVERY part that commits to something that the issue does not ask for, or that contradicts it — not only the first."
    "does the code from before this change already behave as the SPEC says — by any route, a fallback included?"
    "duplicate — only for the When: another SPEC already has this action"
    "Mapping is not enough: those SPECs together must demand ALL of the requirement."
)

# ── JR1: the section and the rules in design's prompt ───────────────────────
assert_contains "[JR1] design's prompt has a HOW YOUR DESIGN IS JUDGED section" "$_dp_raw" "HOW YOUR DESIGN IS JUDGED"
for _r in "${_RULES[@]}"; do
    assert_contains "[JR1] design's prompt: ${_r:0:60}" "$_dp" "$_r"
done

# ── JR2: every line of the section is in the check's prompt ─────────────────
# The section runs from its heading to the line that starts "Before you answer".
_sec="" _in=0 _missing="" _n=0
while IFS= read -r _l; do
    if [[ "$_l" == *"HOW YOUR DESIGN IS JUDGED"* ]]; then _in=1; continue; fi
    (( _in )) || continue
    [[ "$_l" == "Before you answer"* ]] && break
    _t="$(_flat "$_l")"; _t="${_t# }"; _t="${_t% }"
    [[ -z "$_t" ]] && continue
    _n=$(( _n + 1 ))
    [[ "$_cp" == *"$_t"* ]] || _missing+="$_t"$'\n'
done <<< "$_dp_raw"
_sec="$_n"
assert_eq "[JR2] the section holds the rules (more than 10 lines)" "yes" "$( (( _sec > 10 )) && echo yes || echo "no ($_sec)")"
assert_eq "[JR2] every line of the section is word for word in the check's prompt" "" "$_missing"

# ── JR3: check the whole design before answering ────────────────────────────
assert_contains "[JR3] design's prompt: check every part against the rules before answering" "$_dp" \
    "Before you answer, check every part of the design against these rules — the parts you kept as well as the parts you changed, not only the parts a finding names."

# ── JR4: the check keeps its rules ──────────────────────────────────────────
for _r in "${_RULES[@]}"; do
    assert_contains "[JR4] the check's prompt: ${_r:0:60}" "$_cp" "$_r"
done

print_test_results
