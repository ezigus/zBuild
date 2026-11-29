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
# JR1 [change] design's prompt has every rule its check judges a SPEC line by,
#              under HOW YOUR DESIGN IS JUDGED, word for word
# JR2 [change] every line of that section is word for word in the check's
#              prompt: one text, so the two cannot drift
# JR3 [change] design's prompt tells it to check every part of the design
#              against those rules before it answers, kept parts included
# JR4 [guard]  the check's prompt still has those rules
# JR5 [change] every problem the check can name a refused line by is in
#              design's section too, so a rule added to the check alone is caught
#              (status aside: design has its three facts, the check its form)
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

# Design's own prompt, as the stage sends it: through the real router and
# redaction, with only the claude binary faked; it keeps the first prompt.
_DP="$TEST_TEMP_DIR/design-prompt.txt"
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<MOCK
#!/usr/bin/env bash
p="\$(cat)"
[[ -s "$_DP" ]] || printf '%s' "\$p" > "$_DP"
jq -n '{type:"result",subtype:"success",result:"ok",usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"
D="$TEST_TEMP_DIR/run"; ST="$D/state"; AD="$ST/artifacts"; mkdir -p "$AD"
git -C "$D" init -q >/dev/null 2>&1
printf 'scope: all\n' > "$ST/scope-manifest.md"
( export ZBUILD_REPO_ROOT="$D" PATH="$TEST_TEMP_DIR/bin:$PATH" ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json" \
      ZBUILD_RUN_ID=jr-run
  _design_stage_run_inner "$ST/scope-manifest.md" "$AD/design.md" "$AD" ) >/dev/null 2>&1
_dp_raw="$(cat "$_DP" 2>/dev/null)"
_dp="$(_flat "$_dp_raw")"

# The check's prompt with every item asked: requirements, steps, decisions.
_cp="$(_flat "$(_dcov_prompt_own reqs steps decision; _dcov_prompt_judge "$TEST_TEMP_DIR/d.md" "DSX-1[code]: x" "RQX-1: x")")"

# Every rule the check judges a SPEC line by, word for word as the check has
# always said it (one sentence of each): the four #1608's writer was not told,
# the three facts of a status, and each problem a refused line is named by.
_RULES=(
    "Every part must be needed by them and agree with them."
    "Find EVERY part that commits to something that the issue does not ask for, or that contradicts it — not only the first."
    "- Is it a change to a document only? Then it is [doc]."
    "does the code from before this change already behave as the SPEC says — by any route, a fallback included? If not, it is [code]."
    "is work still needed that changes no behaviour — a test, a config, a refactor? Then it is [no-code]; if none, it is [done]."
    "Several SPECs may cover one requirement together, one thing each: judge every SPEC that names it, together."
    "Mapping is not enough: those SPECs together must demand ALL of the requirement."
    "a subset of the cases, a weaker condition, some of the files, a narrower scope — leaves it uncovered."
    "- not-asked — the line commits to something the issue does not ask for, or contradicts it"
    "- untestable — only for a Then, or an And under a Then: it must be something a test can observe after the When"
    "- how — the line says how the code is built, or how a test sets something up or checks it; a Given names the situation the code is in, never the steps a test takes to get there"
    "- contradicts — the line cannot be true together with something else"
    "- duplicate — only for the When: another SPEC already has this action"
    "- new-owner — only on Title: the SPEC builds something new for a job that something in the code from before this change already does"
)
_RECHECK="Before you answer, check every part of the design against these rules — the parts you kept as well as the parts you changed, not only the parts a finding names."

# ── JR1: the section and the rules in design's prompt ───────────────────────
assert_contains "[JR1] design's prompt has a HOW YOUR DESIGN IS JUDGED section" "$_dp_raw" "HOW YOUR DESIGN IS JUDGED"
for _r in "${_RULES[@]}"; do
    assert_contains "[JR1] design's prompt: ${_r:0:60}" "$_dp" "$_r"
done

# ── JR2: one text — every line of the section is in the check's prompt ─────
# The section runs from its heading to the instruction to check the whole design.
_missing="" _in=0 _n=0
while IFS= read -r _l; do
    if [[ "$_l" == *"HOW YOUR DESIGN IS JUDGED"* ]]; then _in=1; continue; fi
    (( _in )) || continue
    [[ "$_l" == "Before you answer"* ]] && break
    _t="$(_flat "$_l")"; _t="${_t# }"; _t="${_t% }"
    [[ -z "$_t" ]] && continue
    _n=$(( _n + 1 ))
    [[ "$_cp" == *"$_t"* ]] || _missing+="$_t"$'\n'
done <<< "$_dp_raw"
assert_eq "[JR2] every line of the section is word for word in the check's prompt" "" "$_missing"
# ...and every rule above is inside the section, not only somewhere in the prompt.
_sec="${_dp_raw#*HOW YOUR DESIGN IS JUDGED}"; [[ "$_sec" == "$_dp_raw" ]] && _sec=""
_sec="$(_flat "${_sec%%Before you answer*}")"
for _r in "${_RULES[@]}"; do
    assert_contains "[JR2] the section, before the instruction: ${_r:0:50}" "$_sec" "$_r"
done

# ── JR3: check the whole design before answering, after the rules ───────────
assert_contains "[JR3] design's prompt: check every part against the rules before answering" "$_dp" "$_RECHECK"

# ── JR4: the check keeps its rules ──────────────────────────────────────────
for _r in "${_RULES[@]}"; do
    assert_contains "[JR4] the check's prompt: ${_r:0:60}" "$_cp" "$_r"
done

# ── JR5: every problem the check names a line by, design is told ────────────
_cp_raw="$(_dcov_prompt_own reqs steps decision)" _names=""
while IFS= read -r _l; do
    [[ "$_l" =~ ^-\ ([a-z][a-z-]*)\ — ]] || continue
    _p="${BASH_REMATCH[1]}"; [[ "$_p" == status ]] && continue
    _names+=" $_p"
    [[ "$_sec" == *"- $_p — "* ]] || _missing5+="$_p "
done <<< "$_cp_raw"
assert_eq "[JR5] the check names lines by its problems (fixture)" "yes" "$([[ "$_names" == *" how"*" duplicate"* ]] && echo yes || echo "no:$_names")"
assert_eq "[JR5] every problem the check can name is in design's section" "" "${_missing5:-}"

print_test_results
