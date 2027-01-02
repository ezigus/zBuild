#!/usr/bin/env bash
# tests/unit/design-judged-rules-test.sh — design is told the rules its check
# judges by, and checks its whole design against them before it answers
# (#2668, ADR-069 §3).
#
# Why: on #1608 run 46307335803 design used all three tries. Each finding was
# real, but each fix broke a rule the check judges by and the writer was never
# told: a SPEC whose action another already has (duplicate), the three facts of
# a SPEC's status ("by any route, a fallback included"), that every part must be
# needed by the issue ("digits-validated, else default" was refused in try 3),
# and that the SPECs covering a requirement must demand ALL of it.
#
# JR1 [change] design's prompt has every rule its check judges a SPEC line by,
#              under HOW YOUR PLAN IS JUDGED, word for word
# JR2 [change] every line of that section is word for word in the check's
#              prompt: one text, so the two cannot drift
# JR3 [change] design's prompt tells it to check every part of the design
#              against those rules before it answers, kept parts included
# JR4 [guard]  the check's prompt still has those rules
# JR6 [guard]  a later try (a rejected working copy) gets the rules and the
#              instruction too
# JR7 [guard]  the check's unquoted heredocs expand only the rules
# JR8 [change] the plain-prompts lint reads the section's heading too
# JR9 [guard]  every line of design's section is a line of a heredoc the lint
#              reads, heading and instruction included
# JR10 [guard] the check's whole prompt, every item asked and none, is byte
#              for byte what it was before this change (a golden)
# JR11 [change] what each status carries (its parts, or none for [doc]) and the
#              form of a removal are one text, in design's section and the
#              check's prompt alike; the writer's prompt has no second copy
#              (#2802: the check asked for [doc], the parts stayed, the script
#              refused them)
# JR12 [change] a plan file holding only the numbering a fresh start kept is no
#              plan: design is told there is no plan yet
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

# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=design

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
  _design_stage_run_inner "$ST/scope-manifest.md" "$AD" ) >/dev/null 2>&1
_dp_raw="$(cat "$_DP" 2>/dev/null)"
_dp="$(_flat "$_dp_raw")"

# The check's prompt (design's validator: #2678, in the record form); it says
# its rules whatever it judges.
_cp="$(_flat "$(_dval_prompt_own; _dval_prompt_judge "RQX-1" "DSX-1" "" "" "the issue")")"
_cp_none="$(_flat "$(_dval_prompt_own; _dval_prompt_judge "" "DSX-1")")"

# Design's prompt on a later try: its records are on disk, which design refines
# (#1608's failures were on tries 2 and 3).
_DP="$TEST_TEMP_DIR/design-prompt-retry.txt"
sed -i.bak "s#design-prompt.txt#design-prompt-retry.txt#g" "$TEST_TEMP_DIR/bin/claude"
( export ZBUILD_RUN_ID=jr-run; zb_test_design "$AD" $'DSXXXX: proposed — x\ntype: spec\ntag: code\nrequirements: RQXXXX-1\nparts: When: x\nparts: Then: y' > /dev/null )
( export ZBUILD_REPO_ROOT="$D" PATH="$TEST_TEMP_DIR/bin:$PATH" ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json" \
      ZBUILD_RUN_ID=jr-run
  _design_stage_run_inner "$ST/scope-manifest.md" "$AD" ) >/dev/null 2>&1
_dpr="$(_flat "$(cat "$_DP" 2>/dev/null)")"
# #2855 (ADR-068 §4): a stage's rule holds no claim about another kind.
assert_eq "[#2855/OK2] design's prompt on a later try claims nothing about when tests can change" "no" "$([[ "$_dpr" == *"cannot be changed later"* ]] && echo yes || echo no)"

# A fresh start keeps only the plan's record numbering (hydrate).
_DP="$TEST_TEMP_DIR/design-prompt-fresh.txt"
sed -i.bak "s#design-prompt-retry.txt#design-prompt-fresh.txt#g" "$TEST_TEMP_DIR/bin/claude"
cp "$AD/design-output.json" "$TEST_TEMP_DIR/plan-before-fresh.json"
zb_rec_keep_numbering "$AD/design-output.json"
( export ZBUILD_REPO_ROOT="$D" PATH="$TEST_TEMP_DIR/bin:$PATH" ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json" \
      ZBUILD_RUN_ID=jr-fresh
  _design_stage_run_inner "$ST/scope-manifest.md" "$AD" ) >/dev/null 2>&1
_dpf="$(_flat "$(cat "$_DP" 2>/dev/null)")"
assert_eq "[JR12] after a fresh start design is told there is no plan yet, not to refine one" "yes|no" \
    "$([[ "$_dpf" == *"There is no plan yet"* ]] && echo yes || echo no)|$([[ "$_dpf" == *"Your plan so far"* ]] && echo yes || echo no)"
cp "$TEST_TEMP_DIR/plan-before-fresh.json" "$AD/design-output.json"

# Every rule the check judges a SPEC line by, whole and word for word as the
# check has always said it: the four #1608's writer was not told, the three
# facts of a status, and each problem a refused line is named by.
_RULES=(
    "Judge every part of the plan — each SPEC line, the steps and the decisions — against everything the issue gives you: its REQUIREMENTS, its LIMITS, its TERMS and its own words."
    "Every part must be needed by them and agree with them. A part carried over from an earlier plan is judged the same as a new one."
    "Find EVERY part that commits to something that the issue does not ask for, or that contradicts it — not only the first."
    "Every SPEC shown in full is such a part, line by line."
    "Check each SPEC's status against the code from before this change and the issue. Its status follows from three facts:"
    "- Is it a change to a document only? Then it is [doc]."
    "- If not, does the code from before this change already behave as the SPEC says — by any route, a fallback included? If not, it is [code]."
    "- If it does, is work still needed that changes no behaviour — a test, a config, a refactor? Then it is [no-code]; if none, it is [done]."
    "When a SPEC is a test the issue asks for, judge the behaviour that test proves: when the code already behaves so, whether a test of it exists does not make it [code]."
    "Several SPECs may cover one requirement together, one thing each: judge every SPEC that names it, together."
    "Mapping is not enough: those SPECs together must demand ALL of the requirement. A set of SPECs that demands less than the requirement — a subset of the cases, a weaker condition, some of the files, a narrower scope — leaves it uncovered. Name the requirement as uncovered and say what the SPECs leave out."
    "- not-asked — the line commits to something the issue does not ask for, or contradicts it"
    "- untestable — only for a Then, or an And under a Then: it must be something a test can observe after the When — an output, a result, a file the code writes, an event — never what a file or a test contains, and never \"it works\""
    "- how — the line says how the code is written, or how a test sets something up or checks it; a Given names the situation the code is in, never the steps a test takes to get there"
    "- contradicts — the line cannot be true together with something else, and WHY says what and where"
    "- duplicate — only for the When: another SPEC already has this action, and WHY names it"
    "- new-owner — only on Title: the SPEC makes something new for a job that something in the code from before this change already does; the QUOTE is a line of that existing owner, as <file> | <one line of it>"
    "- test — a step whose work is writing or changing a test: a test is not a design part."
    "- unhandled — a decision that relies on an outside thing it does not say how it handles."
)
# The check says every rule whatever it judges.
_RULES_ALWAYS=( "${_RULES[@]}" )
_RECHECK="Before you answer, check every part of the plan against these rules — the parts you kept as well as the parts you changed, not only the parts a finding names."

# ── JR11: what each status carries, and a removal's form (#2802) ─────────
_CARRIES=(
    "What each status carries:"
    "- Every SPEC but a [doc] one says, in its words and in its parts, what someone could see happen, never what a file contains."
    "- [code] and [done]: Given/When/Then."
    "- [no-code]: Given/When/Then only if it has them."
    "- [doc]: no Given/When/Then and no test: in its own words, what the doc must tell a reader. A SPEC that becomes [doc] drops its parts."
    "A SPEC that removes something says, in its words and in its parts, what happens when someone uses the removed thing, never that a file no longer exists. Its words: running scripts/old.sh finds no such script. Its parts: When: someone runs scripts/old.sh; Then: there is no such script to run."
)
for _r in "${_CARRIES[@]}"; do
    assert_eq "[JR11] design's prompt, its first try and a later one, and the check's: ${_r:0:50}" "yes|yes|yes" \
        "$([[ "$_dp" == *"$_r"* ]] && echo yes || echo no)|$([[ "$_dpr" == *"$_r"* ]] && echo yes || echo no)|$([[ "$_cp" == *"$_r"* ]] && echo yes || echo no)"
done
# The writer's prompt keeps no copy of its own of what a status carries.
for _r in "It has no test and no parts" "what the doc must tell a reader." "not what a file contains" \
          "code and done SPECs need them" "no-code ones may have them"; do
    _n=0; _t="$_dp"; while [[ "$_t" == *"$_r"* ]]; do _n=$((_n + 1)); _t="${_t#*"$_r"}"; done
    assert_eq "[JR11] the writer's prompt says '$_r' only in the shared rules" "$([[ "$_r" == "what the doc must tell a reader." ]] && echo 1 || echo 0)" "$_n"
done

# ── JR1: the section and the rules in design's prompt ───────────────────────
assert_contains "[JR1] design's prompt has a HOW YOUR PLAN IS JUDGED section" "$_dp_raw" "HOW YOUR PLAN IS JUDGED"
for _r in "${_RULES[@]}"; do
    assert_contains "[JR1] design's prompt: ${_r:0:60}" "$_dp" "$_r"
done

# ── JR2: one text — every line of the section is in the check's prompt ─────
# The section runs from its heading to the instruction to check the whole design.
_missing="" _in=0 _n=0
while IFS= read -r _l; do
    if [[ "$_l" == *"HOW YOUR PLAN IS JUDGED"* ]]; then _in=1; continue; fi
    (( _in )) || continue
    [[ "$_l" == "Before you answer"* ]] && break
    _t="$(_flat "$_l")"; _t="${_t# }"; _t="${_t% }"
    [[ -z "$_t" ]] && continue
    _n=$(( _n + 1 ))
    [[ "$_cp" == *"$_t"* ]] || _missing+="$_t"$'\n'
done <<< "$_dp_raw"
assert_eq "[JR2] every line of the section is word for word in the check's prompt" "" "$_missing"
# ...and every rule above is inside the section, not only somewhere in the prompt.
_sec="${_dp_raw#*HOW YOUR PLAN IS JUDGED}"; [[ "$_sec" == "$_dp_raw" ]] && _sec=""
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

for _r in "${_RULES_ALWAYS[@]}"; do
    assert_contains "[JR4] the check's prompt, nothing asked: ${_r:0:50}" "$_cp_none" "$_r"
done

# The rules come in their order, the same in the check and in design's section.
_in_order() {   # _in_order <text> <rule index>... — rc 0 when each comes after the last
    local _txt="$1" _at=0 _rest _i; shift
    for _i in "$@"; do
        _rest="${_txt:_at}"
        [[ "$_rest" == *"${_RULES[_i]}"* ]] || return 1
        _rest="${_rest%%"${_RULES[_i]}"*}"; _at=$(( _at + ${#_rest} + ${#_RULES[_i]} ))
    done
}
_CHECK_ORDER=(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18)
_DESIGN_ORDER=(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18)
assert_eq "[JR4] the check's prompt says the rules in their order" "yes" \
    "$(_in_order "$_cp" "${_CHECK_ORDER[@]}" && echo yes || echo no)"
assert_eq "[JR2] design's section says the rules in their order" "yes" \
    "$(_in_order "$_sec" "${_DESIGN_ORDER[@]}" && echo yes || echo no)"

# ── JR5: every problem the check names a line by, design is told ────────────
_cp_raw="$(_dval_prompt_own)" _names=""
while IFS= read -r _l; do
    [[ "$_l" =~ ^-\ ([a-z][a-z-]*)\ — ]] || continue
    _p="${BASH_REMATCH[1]}"; [[ "$_p" == status ]] && continue
    _names+=" $_p"
    [[ "$_sec" == *"- $_p — "* ]] || _missing5+="$_p "
done <<< "$_cp_raw"
assert_eq "[JR5] the check names lines by its problems (fixture)" "yes" "$([[ "$_names" == *" how"*" duplicate"* ]] && echo yes || echo "no:$_names")"
assert_eq "[JR5] every problem the check can name is in design's section" "" "${_missing5:-}"

# ── JR6: a later try is told the rules and to check the whole design ─────────
assert_contains "[JR6] (fixture) the later try refines its design so far" "$_dpr" "Your plan so far is shown under YOUR PLAN"
for _r in "${_RULES[@]}"; do
    assert_contains "[JR6] design's prompt on a later try: ${_r:0:50}" "$_dpr" "$_r"
done
assert_contains "[JR6] a later try is told to check the whole design" "$_dpr" "$_RECHECK"

# ── JR7: the check's heredocs that hold the rules expand only the rules ─────
# They are unquoted so the rules go in with no extra cat; any other $, a
# backtick or a backslash in their text would be run or dropped. Every
# unquoted heredoc in the function that prints them is read, whatever its
# delimiter (the judge part's heredoc expands its arguments on purpose).
_bad="" _end="" _dash="" _cl="" _fn=0 _ln=0 _held=0 _has=0
while IFS= read -r _l; do
    _ln=$(( _ln + 1 ))
    if [[ -z "$_end" ]]; then
        [[ "$_l" == "_dval_prompt_own() {" ]] && { _fn=1; continue; }
        (( _fn )) || continue
        [[ "$_l" == "}" ]] && break
        _dash=""
        if [[ "$_l" =~ \<\<(-?)[[:space:]]*([A-Za-z_][A-Za-z0-9_]*) ]]; then _dash="${BASH_REMATCH[1]}"; _end="${BASH_REMATCH[2]}"; _has=0
        elif [[ "$_l" =~ \<\<(-?)[[:space:]]*[\'\"]([A-Za-z_][A-Za-z0-9_]*) ]]; then _dash="${BASH_REMATCH[1]}"; _end="'${BASH_REMATCH[2]}"; _has=0; fi
        continue
    fi
    # Bash ends a heredoc only on its delimiter alone on a line (<<- strips tabs).
    _cl="$_l"; [[ -n "$_dash" ]] && _cl="${_cl#"${_cl%%[!$'\t']*}"}"
    if [[ "$_cl" == "${_end#\'}" ]]; then (( _has )) && _held=$(( _held + 1 )); _end=""; continue; fi
    [[ "$_end" == \'* ]] && continue
    _t="$_l"
    while [[ "$_t" =~ \$\{_DJR_[A-Z_]+\} ]]; do _t="${_t/"${BASH_REMATCH[0]}"/}"; _has=1; done
    _t="${_t//\$\{_px\}/}"
    [[ "$_t" == *[\$\`\\]* ]] && _bad+="validate.sh:$_ln "
done < "$REPO_ROOT/plugins/agent/design/lib/validate.sh"
assert_eq "[JR7] (fixture) the function was read" "1" "$_fn"
assert_eq "[JR7] (fixture) the heredoc that holds the rules was read" "1" "$_held"
assert_eq "[JR7] the rules' unquoted heredocs hold no other \$, backtick or backslash" "" "${_bad% }"

# ── JR8: the plain-prompts lint reads every word of design's section ────────
# A forbidden word put into the section's heading line is reported.
_LR="$TEST_TEMP_DIR/lintroot"; mkdir -p "$_LR/tests" "$_LR/plugins/agent/design/lib"
printf 'plugins/agent/design/lib/judged-rules.sh\n' > "$_LR/tests/model-facing-sources.txt"
sed 's/HOW YOUR PLAN IS JUDGED — a check reads/HOW YOUR PLAN IS JUDGED — NEGCTL reads/' \
    "$REPO_ROOT/plugins/agent/design/lib/judged-rules.sh" > "$_LR/plugins/agent/design/lib/judged-rules.sh"
assert_eq "[JR8] (fixture) the word is in the heading line" "1" "$(grep -c 'JUDGED — NEGCTL reads' "$_LR/plugins/agent/design/lib/judged-rules.sh")"
_lrc=0; bash "$REPO_ROOT/scripts/lib/lint-plain-prompts.sh" "$_LR" >/dev/null 2>&1 || _lrc=$?
assert_eq "[JR8] the lint reports a forbidden word in the section's heading" "1" "$_lrc"
assert_eq "[JR8] npm run lint's own list has the file" "1" \
    "$(grep -cx 'plugins/agent/design/lib/judged-rules.sh' "$REPO_ROOT/tests/model-facing-sources.txt")"

# ── JR9: every line of design's section is a line the lint reads ────────────
# Each non-blank line, heading and instruction included, is a whole line of a
# heredoc in judged-rules.sh: no word reaches the section from anywhere else.
_hd="" _in=0
while IFS= read -r _l; do
    if (( _in )); then [[ "$_l" == EOF ]] && { _in=0; continue; }; _hd+="$_l"$'\n'; continue; fi
    [[ "$_l" == *"<<'EOF'"* && "$_l" != *"# not-model-facing"* ]] && _in=1
done < "$REPO_ROOT/plugins/agent/design/lib/judged-rules.sh"
_stray="" _in=0
while IFS= read -r _l; do
    [[ "$_l" == *"HOW YOUR PLAN IS JUDGED"* ]] && _in=1
    (( _in )) || continue
    [[ -n "${_l//[[:space:]]/}" ]] && { [[ $'\n'"$_hd" == *$'\n'"$_l"$'\n'* ]] || _stray+="$_l | "; }
    [[ "$_l" == "Before you answer"* ]] && break
done <<< "$_dp_raw"
assert_eq "[JR9] every line of the section is a line of a heredoc in judged-rules.sh" "" "$_stray"

# ── JR10: the check's whole prompt says what it said before ────────────────
# The golden is the check's prompt (design's validator; the records it judges
# named by id, drawn under Records), with every section and with the
# fewest: byte for byte.
_jr10="$TEST_TEMP_DIR/check-prompt.txt"
{
    printf '=== every section ===\n'
    _dval_prompt_own
    _DVAL_PARTS="DSX-1" _DVAL_REQS="RQX-1" _dval_prompt_judge "RQX-1" "DSX-1" "LMX-1" /base "the issue"
    printf '=== the fewest ===\n'
    _DVAL_PARTS="" _DVAL_REQS="" _dval_prompt_judge "" ""
} > "$_jr10" 2>/dev/null
assert_eq "[JR10] the check's whole prompt is byte for byte what it was" "same" \
    "$(cmp -s "$_jr10" "$REPO_ROOT/tests/golden/design-check-prompt.golden" && echo same || diff "$REPO_ROOT/tests/golden/design-check-prompt.golden" "$_jr10" | sed -n '1,6p')"

cleanup_test_env
print_test_results
