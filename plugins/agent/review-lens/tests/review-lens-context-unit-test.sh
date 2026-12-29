#!/usr/bin/env bash
# plugins/agent/review-lens/tests/review-lens-context-unit-test.sh — a lens is
# given what it needs to judge, and says whether a problem is NEW.
#
# Why: #1845's PR #2213 — six lenses, 22 findings, 0 critical/high; they missed
# the two real defects (a path the plugin built itself, against the issue; 26
# assertion tags stripped from a shared test) and raised false ones: engine-set
# ZBUILD_* values read as "attacker-controlled", a test's hand-wiring read as the
# production path, old behaviour (ZBUILD_DRY_RUN trust) blamed on the change, and
# a list of every planned file the change did not touch. Each lens saw only the
# diff: no issue, no SPECs, no scope, no leave to read the code around it
# (#1654), and no way to say "this was already there".
#
# C1 [change] the prompt carries the ISSUE (what was asked)
# C2 [change] ...the SPECs (the acceptance contract), to the lens that reads the plan (scope)
# C3 [change] ...and no planned scope (#2508: design names no files; was the
#             planned SCOPE, #1654) — not even an old design's scope block
# C4 [change] it tells the lens to read the surrounding code, and no longer
#             confines it to the diff (#1654)
# C5 [change] each finding says whether the change INTRODUCED it
# C6 [change] a lens is not shown its own previous review (no self-echo, as for
#             every other judging stage since #2212)
# C7 [change] the aggregator counts only introduced findings; pre-existing ones
#             are listed separately; a finding that does not say is counted
# C8 [change] the repository's rules come with every stage's From the repo, not by declaration
# C9 [change] the scope lens does not report planned-but-untouched files
# C11 [change] ...and the design's decisions (#1654 item 3): what was DECIDED,
#              so a lens tells "odd" from "chosen"
# C10 [change] end to end: a lens that says introduced:false produces a result
#              file that still says so (review on #2215: the lens's own
#              normalization dropped the field)
# C12 [change] no planned-scope section is shown, from an old design's ```scope
#              block or from the redaction allow-list the engine passes as
#              scope_manifest (#2508; #2302 had made it the scope block); a
#              design with no scope block shows none either
# C13 [change] every lens in the default template is told to name any part of
#              the issue the change does not deliver, in its own terms (#2307:
#              no lens flagged that PR #2298 skipped parts of its issue)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "plugin: review-lens — context to judge with, and new vs pre-existing"
setup_test_env "plugin-review-lens-context"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../../../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-lens-context}" ZBUILD_STAGE_TRY=1

PROMPT_F="$TEST_TEMP_DIR/prompt.txt"
zb_test_model _t_model; _t_model() { zb_test_lens_check_answer "$2" && return 0; printf '%s' "$2" > "$PROMPT_F"; zb_test_lens_lines '{"score":9,"findings":[]}' "$2"; return 0; }

ART="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ART" "$TEST_TEMP_DIR/stage-inputs"
printf 'ISSUE-BODY-MARKER migrate the validate plugin to contract v2\n' > "$TEST_TEMP_DIR/intake.md"
DESIGN="$(zb_test_design "$ART" $'DSVALI: proposed — SPEC-TEXT-MARKER validate writes a v2 result\ntype: spec\ntag: code\nrequirements: RQVALI-1\nparts: When: validate runs\nparts: Then: it writes a v2 result\n\nDSDECI: proposed — DECISION-MARKER: validate reads its input from the engine\'s index, never a path.\ntype: decision')"
# The engine's scope_manifest is the redaction allow-list (#2302), as on #2035.
printf '+ ./\n' > "$TEST_TEMP_DIR/scope-manifest.md"
for _f in plugins/agent/validate/plugin.sh a.sh b.sh; do printf 'diff --git a/%s b/%s\n+ changed\n' "$_f" "$_f"; done > "$ART/diff.patch"
zb_test_change_record "$ART" plugins/agent/validate/plugin.sh a.sh b.sh > /dev/null
# #2364: the issue as intake hands it on — found by what it is, not its name.
_ISSUE_RECORDS="$(zb_test_issue_output "$ART" "$(cat "$TEST_TEMP_DIR/intake.md")")"
zb_test_stage_index "$TEST_TEMP_DIR/stage-inputs/review-lens.json" "hydrate_records=$_ISSUE_RECORDS" "design_records=$DESIGN" \
    "scope_manifest=$TEST_TEMP_DIR/scope-manifest.md" "diff_patch=$ART/diff.patch" "build_records=$ART/build-output.json"
export ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/stage-inputs/review-lens.json"

# A restored previous review of this lens, which must NOT be shown to it (C6).
RESTORED="$TEST_TEMP_DIR/restored"; mkdir -p "$RESTORED"
printf '{"score":2,"findings":[{"message":"PRIOR-REVIEW-MARKER"}]}\n' > "$RESTORED/lens-correctness-output.json"
export ZBUILD_RESTORED_ARTIFACTS_DIR="$RESTORED"

( ZBUILD_ARTIFACT_DIR="$ART" zb_test_dispatch_blocks lens-correctness "${ART%/*}" hydrate intake design build   # its blocks, Records among them
  _review_lens_run_inner correctness "$TEST_TEMP_DIR/scope-manifest.md" "$ART/diff.patch" "$ART/lens-correctness-output.json" "$ART" >/dev/null 2>&1 || true )
P="$(cat "$PROMPT_F" 2>/dev/null || true)"

print_test_section "C1–C4: what the lens is given"
assert_contains "[C1] the issue text" "$P" "ISSUE-BODY-MARKER"
if grep -qF 'SCOPE-MARKER' <<< "$P"; then
    assert_fail "[C3] no scope is shown (#2508)" "found SCOPE-MARKER"
else
    assert_pass "[C3] no scope is shown (#2508)"
fi
# Line breaks flattened: the prompt wraps this sentence across two lines.
if grep -qF "Report only issues you can point to in the change below" <<< "$(tr '\n' ' ' <<< "$P" | tr -s ' ')"; then
    assert_fail "[C4] no longer confined to the diff" "the confining sentence is still there"
else
    assert_pass "[C4] no longer confined to the diff"
fi
assert_contains "[C4] told to read the code around the change" "$P" "read the surrounding code"

print_test_section "C5/C6"
assert_contains "[C5] each finding says whether the change introduced it" "$P" 'introduced: <true if this change introduced or worsened it'
if grep -qF "PRIOR-REVIEW-MARKER" <<< "$P"; then
    assert_fail "[C6] the lens is not shown its own previous review" "prior review injected"
else
    assert_pass "[C6] the lens is not shown its own previous review"
fi

# C7 retired with review-aggregator (#2368).

print_test_section "C8/C9: rules and the scope lens"
# C8: the repository's rules reach every stage under From the repo
# (ADR-067 §2), so a lens no longer declares them.
assert_eq "[C8] review-lens no longer declares prompt.repo_rules" "" \
    "$(yaml_get "$PLUGIN_DIR/manifest.yaml" "prompt.repo_rules" 2>/dev/null || true)"
# #2548: the scope lens's job is its own text, no longer its persona's.
_scope="$(cat "$PLUGIN_DIR/lenses/scope.md")"
if grep -qiE "untouched|did not touch" <<< "$_scope"; then
    assert_fail "[C9] the scope lens does not report planned-but-untouched files" "$_scope"
else
    assert_contains "[C9] it still reports edits nothing asked for" "$_scope" "nothing asked it to touch"
fi

print_test_section "C12: no planned-scope section (#2508)"
# _rl_planned_section <prompt> — the planned-scope section, up to the next heading.
_rl_planned_section() {
    awk '/^## THE PLANNED SCOPE/{on=1; print; next} on && /^## /{exit} on{print}' <<< "$1"
}
: > "$PROMPT_F"
( ZBUILD_ARTIFACT_DIR="$ART" zb_test_dispatch_blocks lens-scope "${ART%/*}" hydrate intake design build
  _review_lens_run_inner scope "$TEST_TEMP_DIR/scope-manifest.md" "$ART/diff.patch" "$ART/lens-scope-output.json" "$ART" >/dev/null 2>&1 || true )
_P12="$(cat "$PROMPT_F" 2>/dev/null || true)"
# The lens whose manifest lists design-part (config/stages/lens-scope.yaml) reads the plan.
assert_contains "[C2] the SPECs, under Records" "$_P12" "SPEC-TEXT-MARKER"
assert_contains "[C11] the design's decisions, under Records" "$_P12" "DECISION-MARKER"
if [[ -z "$_P12" ]]; then
    assert_fail "[C12] the scope lens ran" "no prompt captured"
elif grep -qF 'THE PLANNED SCOPE' <<< "$_P12"; then
    assert_fail "[C12] no planned-scope section" "$(_rl_planned_section "$_P12")"
else
    assert_pass "[C12] no planned-scope section"
fi
if grep -qF -- '+ ./' <<< "$_P12"; then
    assert_fail "[C12] nor is the redaction allow-list shown" "found '+ ./'"
else
    assert_pass "[C12] nor is the redaction allow-list shown"
fi

print_test_section "C13: every default lens compares the change with the issue (#2307)"
# The lens list is the default template's, read from the file the engine runs.
# ADR-054: the map lists lens stages; each stage file says which lens it is.
_c13_lenses=""
while IFS= read -r _c13s; do
    _c13_lenses+="$(awk '/^config:/ { c = 1; next } c && /^[^[:space:]]/ { c = 0 } c && /^  lens:/ { print $2; exit }' "$REPO_ROOT/config/stages/$_c13s.yaml")"$'\n'
done < <(yq -r '.review_lenses.elements[]' "$REPO_ROOT/config/templates/simple.yaml" 2>/dev/null || true)
if [[ -z "${_c13_lenses//[[:space:]]/}" ]]; then
    assert_fail "[C13] the default template lists its review lenses" "no elements read from simple.yaml"
fi
while IFS= read -r _c13; do
    [[ -n "$_c13" ]] || continue
    : > "$PROMPT_F"
    # Its own folder: a kept report of another case is not this lens's prompt.
    _a13="$TEST_TEMP_DIR/c13-$_c13"; mkdir -p "$_a13"; cp "$ART/diff.patch" "$_a13/" 2>/dev/null || true
    ZBUILD_CURRENT_STAGE="lens-$_c13" _review_lens_run_inner "$_c13" "$TEST_TEMP_DIR/scope-manifest.md" "$_a13/diff.patch" "$_a13/lens-$_c13.json" "$_a13" >/dev/null 2>&1 || true
    _P13="$(tr '\n' ' ' < "$PROMPT_F" 2>/dev/null | tr -s ' ')"
    [[ -n "${_P13// /}" ]] || { assert_fail "[C13] the $_c13 lens ran and sent a prompt" "no prompt captured"; continue; }
    assert_contains "[C13] the $_c13 lens is told to name any part of the issue the change does not deliver" \
        "$_P13" "name any part of the issue that the change does not deliver"
    _j13="$(head -c 60 "$REPO_ROOT/plugins/agent/review-lens/lenses/$_c13.md" | tr '\n' ' ' | tr -s ' ')"
    assert_eq "[C13] ...judged in the $_c13 lens's own terms: its own job text, as this lens judges, its name nowhere" "yes|yes|no" \
        "$([[ "$_P13" == *"$_j13"* ]] && echo yes || echo no)|$([[ "$_P13" == *"as this lens judges"* ]] && echo yes || echo no)|$([[ "$_P13" == *"\"$_c13\""* ]] && echo yes || echo no)"
done <<< "$_c13_lenses"

print_test_section "C10: introduced survives the lens's own result file"
zb_test_model _t_model; _t_model() { zb_test_lens_check_answer "$2" && return 0; zb_test_lens_lines '{"score":7,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"changed","file":"a.sh","category":"x","severity":"medium","line":3,"message":"OLD-BEHAVIOUR","introduced":false},{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"changed","file":"b.sh","category":"y","severity":"low","line":5,"message":"NEW-THING","introduced":true}]}' "$2"; return 0; }
_review_lens_run_inner red-team "$TEST_TEMP_DIR/scope-manifest.md" "$ART/diff.patch" "$ART/lens-red-team-output.json" "$ART" >/dev/null 2>&1 || true
assert_eq "[C10] the lens's result keeps introduced:false" "false" \
    "$(jq -r '[.records[] | select(.text | startswith("OLD-BEHAVIOUR")) | .fields.introduced][0] | tostring' "$ART/lens-red-team-output.json" 2>/dev/null || true)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
