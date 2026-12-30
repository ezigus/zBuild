#!/usr/bin/env bash
# tests/unit/tests-lens-and-rules-test.sh — a tests lens; the correctness lens
# keeps logic; the repository's rules in .zbuild/rules.md (#2630; ADR-069,
# ADR-067 §2).
#
# Why: on #1722 run 45872552515 no lens saw that a test replaced the project's
# own function with a fake: the correctness lens judged logic and tests at once,
# and the repository's test rules (CLAUDE.md) never reached a stage.
#
# L1 [change] the correctness lens's job is logic only: no test checks in it
# L2 [change] a tests lens's job names the five things it judges
# L3 [change] both shipped templates run the tests lens in their lens group, as
#             the test strategist; the correctness lens runs as the developer;
#             every lens runs at once
# R1 [change] the repository's rules are read from .zbuild/rules.md, beside
#             vision.md; .zbuild/prompts/rules.md is not read
# R1b [change] (review) the rules file is read only where it is: not one linked
#             or hard-linked out of the repository; a stage's guidance stays in
#             .zbuild/prompts/; zBuild's default rules name no old path
# R2 [change] every stage's From the repo part holds their full text, naming
#             the file it came from; with none, it says so
# R3 [change] zBuild's own .zbuild/rules.md holds the rules its CLAUDE.md
#             states, and CLAUDE.md includes it
# R4 [change] the docs say zbuild reads .zbuild/rules.md
# R5 [change] a run on a repository with no rules in .zbuild/rules.md (none, a link, or
#             an empty file) says so on the
#             status comment it posts, started as the runner starts it (with
#             --repo-root, no ZBUILD_REPO_ROOT); one with the file says nothing
# R6 [change] a note for maintainers in <!-- … --> in the rules file, on one
#             line or across several, is not sent; the rule beside it is,
#             whole; nor is the note in zBuild's default rules
# R7 [change] a heading in a repository file is pushed two levels down
# O1 [change] (#2694) the rules say: fix for the outcome, not the instance,
#             within the issue's scope; a second finding of the same kind
#             means restate the fix, not patch one more case into it
# O2 [change] (#2694) the correctness lens reports a fix that leaves a
#             same-kind input failing, naming that input
# O3 [change] (#2694) the scope lens: fixing the outcome inside the issue's
#             scope is not a finding
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a tests lens; the repository's rules in .zbuild/rules.md (#2630)"
setup_test_env "tests-lens-and-rules"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_flat() { tr -s '[:space:]' ' ' <<< "$1"; }
LENSES="$REPO_ROOT/plugins/agent/review-lens/lenses"

# ── L1 ───────────────────────────────────────────────────────────────────────
print_test_section "L1: the correctness lens judges logic"
_c="$(_flat "$(cat "$LENSES/correctness.md")")"
assert_contains "[L1] it still judges logic" "$_c" "an off-by-one"
_lacks "[L1] ...and names no test it judges (no \"a test that\")" "$_c" "a test that"
_lacks "[L1] ...not an Enforced by entry" "$_c" "Enforced by entry"

# ── L2 ───────────────────────────────────────────────────────────────────────
print_test_section "L2: the tests lens"
_t="$(_flat "$(cat "$LENSES/tests.md" 2>/dev/null)")"
assert_contains "[L2] an outside service is replaced only at our wrapper around it, never our own code" "$_t" \
    "a test that replaces the project's own code with a stand-in, rather than replacing an outside service at the project's own wrapper around it"
assert_contains "[L2] ...nor reaches a real service instead of a stand-in" "$_t" "a test that reaches a real service (the network, GitHub, a model) instead of a stand-in"
assert_contains "[L2] ...and reaching one is graded, as replacing our own code is" "$_t" "medium: a test that replaces the project's own code, mocks a reply that holds what the project's own code writes, reaches a real service,"
assert_contains "[L2] ...nothing waits on a clock" "$_t" "a test that waits on a clock"
assert_contains "[L2] ...each test proves the path it claims" "$_t" "a test that does not prove the path it claims"
assert_contains "[L2] ...it fails on the old code for the right reason" "$_t" "a test that would not fail on the code from before the change, or would fail there for another reason"
assert_contains "[L2] ...its example input is realistic" "$_t" "an example input no caller really passes"
assert_contains "[L2] ...and an Enforced by entry that names a test which does not check what it says" "$_t" "an Enforced by entry that names a test which does not check what it says"

# ── L3 ───────────────────────────────────────────────────────────────────────
print_test_section "L3: the templates run it"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck disable=SC2043  # one shipped template or stage since #2680
for _tpl in simple; do   # #2680: the deployed template removed
    ( load_template "$REPO_ROOT/config/templates/$_tpl.yaml" >/dev/null 2>&1
      printf '%s\t%s\t%s\t%s\n' "${_TPL_MAP_ELEMENTS_review_lenses:-}" "${_TPL_MAP_MAX_review_lenses:-}" \
          "$(awk '/^personas:/ { p = 1; next } p && /^[^[:space:]]/ { p = 0 } p && /^  main:/ { print $2; exit }' "$REPO_ROOT/config/stages/lens-tests.yaml")" "$(awk '/^personas:/ { p = 1; next } p && /^[^[:space:]]/ { p = 0 } p && /^  main:/ { print $2; exit }' "$REPO_ROOT/config/stages/lens-correctness.yaml")" ) \
        > "$TEST_TEMP_DIR/l3-$_tpl"
    IFS=$'\t' read -r _els _max _pt _pc < "$TEST_TEMP_DIR/l3-$_tpl"
    assert_contains "[L3] $_tpl: the tests lens is in the lens group" ",$_els," ",lens-tests,"
    assert_eq "[L3] $_tpl: ...as the test strategist" "test-strategist" "$_pt"
    assert_eq "[L3] $_tpl: the correctness lens runs as the developer" "developer" "$_pc"
    _n="$(tr ',' '\n' <<< "$_els" | grep -c .)"
    assert_eq "[L3] $_tpl: every lens runs at once" "$_n" "$_max"
done

# ── R1 / R2 ──────────────────────────────────────────────────────────────────
print_test_section "R1 R2: the repository's rules"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh" 2>/dev/null || true
RR="$TEST_TEMP_DIR/repo"; mkdir -p "$RR/.zbuild/prompts"
printf -- '- RULE-NEW: a rule beside vision.md\n' > "$RR/.zbuild/rules.md"
printf -- '- RULE-OLD: a rule in the old place\n' > "$RR/.zbuild/prompts/rules.md"
assert_contains "[R1] the rules are read from .zbuild/rules.md" "$(load_repo_rules "$RR" 2>/dev/null)" "RULE-NEW"
_lacks "[R1] ...not from .zbuild/prompts/rules.md" "$(load_repo_rules "$RR" 2>/dev/null)" "RULE-OLD"
_p="$(_flat "$(_sp_repo_intent_and_rules "$RR" 2>/dev/null)")"
assert_contains "[R2] the prompt holds the file's text" "$_p" "RULE-NEW: a rule beside vision.md"
assert_contains "[R2] ...naming the file it came from" "$_p" "These are this repository's rules, from its .zbuild/rules.md."
# Every line of a real, many-line rules file reaches the prompt — zBuild's own.
cp "$REPO_ROOT/.zbuild/rules.md" "$RR/.zbuild/rules.md"
_pz="$(_flat "$(_sp_repo_intent_and_rules "$RR" 2>/dev/null)")"; _miss=""
while IFS= read -r _rl; do
    [[ "$_rl" == "- "* ]] || continue
    grep -qF -- "$(_flat "$_rl")" <<< "$_pz" || _miss+="$_rl"$'\n'
done < "$REPO_ROOT/.zbuild/rules.md"
assert_eq "[R2] every rule of zBuild's own file is in the prompt" "" "$_miss"
printf -- '## A HEADING-OF-RULES\n- RULE-UNDER: a rule\n' > "$RR/.zbuild/rules.md"
_ph="$(_sp_repo_intent_and_rules "$RR" 2>/dev/null)"
assert_contains "[R7] a heading in the rules file is pushed two levels down" "$_ph" "#### A HEADING-OF-RULES"
assert_eq "[R7] ...so it never reads as a section of the prompt" "no" "$(grep -qx '## A HEADING-OF-RULES' <<< "$_ph" && echo yes || echo no)"
rm -f "${RR:?}/.zbuild/rules.md"
_p0="$(_flat "$(_sp_repo_intent_and_rules "$RR" 2>/dev/null)")"
assert_contains "[R2] with none, it says so" "$_p0" "This repository has no .zbuild/rules.md, so these are zBuild's default rules."
_lacks "[R2] ...and the old place is not read" "$_p0" "RULE-OLD"
_lacks "[R6] the default rules' own note is not sent" "$_p0" "target-agnostic"
printf -- '<!--\nNOTE-MULTI: for maintainers\n-->\n- RULE-KEPT: a rule <!-- NOTE-INLINE --> that stays\n' > "$RR/.zbuild/rules.md"
_pn="$(_flat "$(_sp_repo_intent_and_rules "$RR" 2>/dev/null)")"
assert_contains "[R6] the rule beside a note is sent, whole" "$_pn" "RULE-KEPT: a rule that stays"
_lacks "[R6] ...a note on one line is not" "$_pn" "NOTE-INLINE"
_lacks "[R6] ...nor one across several lines" "$_pn" "NOTE-MULTI"
rm -f "${RR:?}/.zbuild/rules.md"

# ── R1b: what the rules reader will read ────────────────────────────────────
print_test_section "R1b: the rules file stays in the repository"
OUTSIDE="$TEST_TEMP_DIR/outside-secret.txt"; printf 'SECRET-OUTSIDE\n' > "$OUTSIDE"
ln -s "$OUTSIDE" "$RR/.zbuild/rules.md"
assert_eq "[R1b] a rules.md that links out of the repository is not read" "" "$(load_repo_rules "$RR" 2>/dev/null)"
rm -f "${RR:?}/.zbuild/rules.md"; ln "$OUTSIDE" "$RR/.zbuild/rules.md"
assert_eq "[R1b] ...nor one hard-linked to a file elsewhere" "" "$(load_repo_rules "$RR" 2>/dev/null)"
rm -f "${RR:?}/.zbuild/rules.md"
printf 'VISION-TEXT\n' > "$RR/.zbuild/vision.md"; ln -s ../vision.md "$RR/.zbuild/prompts/design-overrides.md"
assert_eq "[R1b] a stage's guidance links only within .zbuild/prompts/: one to vision.md is refused" "" \
    "$(load_prompt_override design "$RR" 2>/dev/null)"
rm -f "${RR:?}/.zbuild/prompts/design-overrides.md"
_lacks "[R1b] zBuild's default rules name no old path" "$(cat "$REPO_ROOT/config/prompts/default-rules.md")" ".zbuild/prompts/rules.md"

# ── R3 ───────────────────────────────────────────────────────────────────────
print_test_section "R3: zBuild's own rules file"
_zr="$(_flat "$(cat "$REPO_ROOT/.zbuild/rules.md" 2>/dev/null)")"
for _w in "A remote service is replaced at the project's own wrapper around it, never the project's own code" \
          "Never wait on a clock in a test" \
          "A test that stops a run it started waits for it with \`wait_for_exit\`, which waits for the whole process group the run leads" \
          "Write the test first" \
          "If the code drifts from the spec, the spec wins" \
          "Every issue cites the ADR and section it implements" \
          "Every ADR statement has a test, named in the ADR's Enforced by section" \
          "Keep files under 500 lines" \
          "Process and exec budgets only go down" \
          "Never pipe anything into \`grep -q\`" \
          "Never name a model" \
          "Never edit anything under \`legacy-DoNotUse/\`"; do
    assert_contains "[R3] .zbuild/rules.md: $_w" "$_zr" "$_w"
done
assert_eq "[R3] CLAUDE.md includes it on a line of its own" "1" "$(grep -cx '@.zbuild/rules.md' "$REPO_ROOT/CLAUDE.md")"
_dup=""
while IFS= read -r _rl; do
    [[ "$_rl" == "- "* ]] || continue
    # Each rule's first sentence, its stop left off: a copy reworded after it still repeats it.
    _first="${_rl#- }"; _first="${_first%%. *}"; _first="${_first%.}"
    grep -qF -- "$_first" "$REPO_ROOT/CLAUDE.md" && _dup+="$_first"$'\n'
done < "$REPO_ROOT/.zbuild/rules.md"
assert_eq "[R3] ...and repeats none of its rules: one source" "" "$_dup"
if [[ -e "$REPO_ROOT/.zbuild/prompts/rules.md" ]]; then assert_fail "[R3] the old file is gone" "$REPO_ROOT/.zbuild/prompts/rules.md"
else assert_pass "[R3] the old file is gone"; fi

# ── #2639 SPEC-4 ─────────────────────────────────────────────────────────────
# Mock and fake mean different things (#2639). On #2534 every race test handed
# back the other run's claim note as a hand-written reply, which hid that a
# finished run's note still wins a later run's claim: data our own code writes
# to an outside service is written, in a test, by that code, into a fake.
print_test_section "#2639 SPEC-4: mock and fake, and data our own code writes"
for _src in "$REPO_ROOT/.zbuild/rules.md" "$LENSES/tests.md"; do
    _x="$(_flat "$(cat "$_src" 2>/dev/null)")"
    assert_contains "[#2639/SPEC-4] ${_src#"$REPO_ROOT"/}: a mock is replies written by hand" "$_x" \
        "a *mock* answers with replies written by hand"
    assert_contains "[#2639/SPEC-4] ${_src#"$REPO_ROOT"/}: a fake keeps what is written to it" "$_x" \
        "a *fake* is a working stand-in that keeps what is written to it"
    # "fake" is a noun now, the defined stand-in: no text uses it as the verb for
    # any replacement ("faked", "faking", "fakes"), as the old text did.
    _verbs="$(grep -oiwE 'fak(ed|ing|es)' <<< "$_x" | tr '\n' ' ' || true)"
    assert_eq "[#2639/SPEC-4] ${_src#"$REPO_ROOT"/}: \"fake\" is never the verb for any stand-in" "" "$_verbs"
done
assert_contains "[#2639/SPEC-4] the rules: what our own code writes is written by it, into a fake" "$_zr" \
    "When code reads back, from any outside service (GitHub, the network, a model, any external program), something our own code wrote there, the test uses a fake and lets our code write it, never a mock reply that holds what the test's author assumed our code writes."
_a12="$(_flat "$(cat "$REPO_ROOT/docs/adr/ADR-012-tests.md")")"
assert_contains "[#2639/SPEC-4] ADR-012 defines both words" "$_a12" \
    "a *mock*, which answers with replies written by hand, or a *fake*, a working stand-in that keeps what is written to it"
assert_contains "[#2639/SPEC-4] ADR-012 states the rule" "$_a12" \
    "Data our own code writes to an outside service is written, in a test, by that code, into a fake."
assert_contains "[#2639/SPEC-4] the tests lens looks for such a mock" "$_t" \
    "a mock of an outside service (the network, GitHub, a model, any external program) whose reply, written by hand, holds something the project's own code writes there"
assert_contains "[#2639/SPEC-4] ...and our own wrapper's stand-in is no finding, except that mock" "$_t" \
    "a mock or a fake of the project's own wrapper around an outside service (the model call, GitHub): that is where an outside service is replaced, unless the mock's reply holds what the project's own code writes there"

# ── R4 ───────────────────────────────────────────────────────────────────────
print_test_section "R4: the docs"
assert_contains "[R4] the configuration page says zbuild reads .zbuild/rules.md" \
    "$(cat "$REPO_ROOT/docs/wiki/Configuration.md")" "### Repository rules (\`.zbuild/rules.md\`)"
_lacks "[R4] ...and names no old path" "$(cat "$REPO_ROOT/docs/wiki/Configuration.md" "$REPO_ROOT/docs/wiki/Writing-Plugins.md")" ".zbuild/prompts/rules.md"

# ── R5 ───────────────────────────────────────────────────────────────────────
print_test_section "R5: the status comment, as the runner starts it"
LIB="$REPO_ROOT/scripts/lib/run-status-comment.sh"; GH_BODIES="$TEST_TEMP_DIR/bodies"; mkdir -p "$GH_BODIES" "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/gh" <<MOCK
#!/usr/bin/env bash
args="\$*"
case "\$args" in *body=@*) f="\${args##*body=@}"; f="\${f%% *}"; cp "\$f" "$GH_BODIES/body.txt" ;; esac
case "\$args" in
  "auth status"*) exit 0 ;;
  *--paginate*) echo '[]'; exit 0 ;;
  *"-X PATCH"*) echo '{}'; exit 0 ;;
  *issues/*/comments*) echo 4242; exit 0 ;;
esac
exit 1
MOCK
chmod +x "$TEST_TEMP_DIR/bin/gh"; export PATH="$TEST_TEMP_DIR/bin:$PATH"; unset NO_GITHUB
_r5() {   # <repo> — the body the runner's --once posts for <repo>
    local sd="$TEST_TEMP_DIR/r5-state"; rm -rf "${sd:?}" "${GH_BODIES:?}/body.txt"; mkdir -p "$sd"
    # The run's first event, as the engine writes it.
    ( export ZBUILD_EVENTS_DIR="$sd" ZBUILD_EVENTS_JSONL="$sd/events.jsonl" ZBUILD_RUN_ID=r-2630 ZBUILD_ISSUE=90000042 \
          ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
      : > "$ZBUILD_EVENTS_JSONL"
      # shellcheck source=../../core/event-bus/event-bus.sh
      source "$REPO_ROOT/core/event-bus/event-bus.sh"
      emit_event pipeline.start ) >/dev/null 2>&1
    env -u ZBUILD_REPO_ROOT bash "$LIB" --events "$sd/events.jsonl" --state-dir "$sd" --parent-pid $$ \
        --slug testuser/testrepo --issue 90000042 --run-id r-2630 --repo-root "$1" --once >/dev/null 2>&1
    cat "$GH_BODIES/body.txt" 2>/dev/null
}
_b_none="$(_r5 "$RR")"
assert_contains "[R5] (fixture) a body was posted" "$_b_none" "zbuild run"
assert_contains "[R5] no .zbuild/rules.md: the posted comment says so" "$_b_none" \
    "This repository has no rules in \`.zbuild/rules.md\`: every stage was given zBuild's default rules."
: > "$RR/.zbuild/rules.md"
assert_contains "[R5] an empty one: said in the same words, never that the file is missing" "$(_r5 "$RR")" \
    "This repository has no rules in \`.zbuild/rules.md\`: every stage was given zBuild's default rules."
printf -- '- a rule\n' > "$RR/.zbuild/rules.md"
_lacks "[R5] ...with the file, nothing is said" "$(_r5 "$RR")" "rules.md"
# A link is not followed (load_repo_rules: the file must be .zbuild/rules.md
# itself), so the stages got no rules: said so, never silence.
mkdir -p "$RR/docs"; printf -- '- a shared rule\n' > "$RR/docs/rules.md"; rm -f "${RR:?}/.zbuild/rules.md"
ln -s ../docs/rules.md "$RR/.zbuild/rules.md"
# shellcheck source=../../scripts/lib/prompt-overrides.sh
assert_eq "[R5] (fixture) the stages are given no rules from a linked rules.md" "" "$(source "$REPO_ROOT/scripts/lib/prompt-overrides.sh"; load_repo_rules "$RR")"
assert_contains "[R5] a linked rules.md: the posted comment says it was not read" "$(_r5 "$RR")" \
    "This repository's \`.zbuild/rules.md\` is a link, which zBuild does not follow: every stage was given zBuild's default rules."
rm -f "${RR:?}/.zbuild/rules.md"; printf -- '- a rule\n' > "$RR/.zbuild/rules.md"
# The same for a .zbuild that is a link: with a rules.md there, it is not read
# (the file must be .zbuild/rules.md itself); with none, it has no rules.
RR2="$TEST_TEMP_DIR/r5-linked"; mkdir -p "$RR2" "$TEST_TEMP_DIR/shared-zb"; git -C "$RR2" init -q
printf -- '- a shared rule\n' > "$TEST_TEMP_DIR/shared-zb/rules.md"; ln -s "$TEST_TEMP_DIR/shared-zb" "$RR2/.zbuild"
assert_eq "[R5] (fixture) the stages are given no rules from a linked .zbuild" "" "$(source "$REPO_ROOT/scripts/lib/prompt-overrides.sh"; load_repo_rules "$RR2")"
assert_contains "[R5] a linked .zbuild with a rules.md: the comment says it was not read" "$(_r5 "$RR2")" \
    "This repository's \`.zbuild/rules.md\` is a link, which zBuild does not follow: every stage was given zBuild's default rules."
rm -f "${TEST_TEMP_DIR:?}/shared-zb/rules.md"
assert_contains "[R5] a linked .zbuild with none: the comment says it has no rules" "$(_r5 "$RR2")" \
    "This repository has no rules in \`.zbuild/rules.md\`: every stage was given zBuild's default rules."
_lacks "[R5] ...never that it is a link" "$(_r5 "$RR2")" "is a link"

# ── O1–O3 ───────────────────────────────────────────────────────────────────
print_test_section "O1–O3: fix for the outcome, not the instance (#2694)"
assert_contains "[O1] the rules: fix for the outcome, not the instance" "$_zr" \
    "Fix for the outcome, not the instance. Before fixing a finding or a bug, name the outcome it threatens and fix for that, in the simplest form that guarantees it, within the issue's scope."
assert_contains "[O1] ...a second finding of the same kind restates the fix" "$_zr" \
    "A second finding of the same kind means the fix was shaped like the case, not the outcome: restate it, don't patch one more case into the fix."
assert_contains "[O2] the correctness lens reports a fix that leaves the outcome open, naming the input" "$_c" \
    "a fix that closes the case it was made for but leaves the outcome open; the finding names an input of the same kind, within the issue's scope, it still gets wrong"
assert_contains "[O3] the scope lens: fixing the outcome inside the issue's scope is no finding" "$(_flat "$(cat "$LENSES/scope.md")")" \
    "a fix that covers every case of a finding or bug, rather than one: breadth alone is not scope growth; judge it by the issue's scope as any other edit;"

print_test_results
exit $((FAIL > 0))
