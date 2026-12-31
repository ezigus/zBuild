#!/usr/bin/env bash
# tests/unit/design-steps-serve-specs-test.sh — each design step names the
# SPECs it serves (#2579 R1; ADR-068, amended 2026-11-21).
#
# Why: on #1764 run 44863026881 design's step 1 said "filter by the
# authenticated actor before scanning"; the "only" was in DSCLA-23, which the
# step's check was never shown. Build added a fallback that read any
# commenter, and the check passed it. A step is a summary of part of the
# SPECs; naming which ones lets every check of the step be shown them.
#
# SV1 [change] a step that names no SPEC is refused when design writes it,
#              saying to name the SPECs it serves (#2678: its take's rules)
# SV2 [change] design's check refuses a step that names an id the design has no
#              SPEC of, naming it
# SV3 [change] a step that names the SPECs it serves passes those checks, and
#              its areas hold no SPEC
# SV5 [change] design's prompt asks for each step's SPECs (serves:)
# SV6 [change] (review) a served id keeps its id alone: a trailing [tag] is
#              taken off, words that are no id are set aside, an id named twice
#              counts once — under the caller's IFS too
# SV8 [change] (#2582 R6) design's prompt says a step names where and how,
#              points to its SPECs, and does not restate them
# #2649 R2     a field written twice is refused when design writes it
# SV9  [change] (#2828) a SPEC made in the same reply has no number yet, so a
#              step names it by its code: a code one SPEC has is read as that
#              SPEC, by design's check and by build
# SV10 [change] a code no SPEC has is named, never "names no SPEC"
# SV11 [change] a code two SPECs have is named with both, asking for the full id
# SV12 [change] design's prompt says a SPEC from the same reply is named by its code
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "each design step names the SPECs it serves (#2579 R1)"
setup_test_env "design-steps-serve-specs"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"

# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-steps-serve-specs" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=design

CR="$TEST_TEMP_DIR/check-repo"; mkdir -p "$CR/core"
( cd "$CR" && git init -q && git config user.email t@t && git config user.name t \
    && echo 'a() { :; }' > core/a.sh && git add -A && git commit -q -m seed ) >/dev/null 2>&1
_SPECS=$'DSCLAI: proposed — only the actor\'s comments are read\ntype: spec\ntag: code\nrequirements: RQCLAI-1\nparts: When: a holder comment by another user is listed\nparts: Then: it is not read\n\nDSCLAI: proposed — the helper is shared\ntype: spec\ntag: no-code\nrequirements: RQCLAI-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
_step() { printf '\n\nDSSTEP: proposed — %s\ntype: step\nareas: %s%s' "$1" "$2" "${3:+$'\n'serves: $3}${3:+$'\n'work: the change — serves $3}"; }
_draft() { zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$_SPECS$*"; }
_viol() {   # <prefix> — the first violation starting with it
    local v
    for v in ${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}; do [[ "$v" == "$1"* ]] && { printf '%s' "$v"; return 0; }; done
    return 0
}

# ── SV1 ──────────────────────────────────────────────────────────────────────
assert_contains "[SV1] a step naming no SPEC is refused when design writes it, saying to name them" \
    "$(_draft "$(_step "filter by the actor before scanning" core/a.sh)" 2>&1)" "serves: <the SPECs it does part of>"

# ── SV2 ──────────────────────────────────────────────────────────────────────
_design_checks "$(_draft "$(_step "filter by the actor" core/a.sh "DSCLAI-1, DSNOPE-4")")" "$CR" ""
assert_contains "[SV2] a step naming an id with no SPEC fails design's check, naming it" "$(_viol STEP_UNKNOWN_SPEC)" "STEP_UNKNOWN_SPEC DSNOPE-4"
assert_eq "[SV2] ...and not the id that is a SPEC" "" "$(_viol 'STEP_UNKNOWN_SPEC DSCLAI-1')"

# ── SV3 ──────────────────────────────────────────────────────────────────────
OK="$(_draft "$(_step "filter by the actor" core/a.sh DSCLAI-1)$(_step "share the helper" core/a.sh DSCLAI-2)")"
_design_checks "$OK" "$CR" ""
assert_eq "[SV3] steps naming their SPECs pass the step checks" "" "$(_viol STEP_)"
_areas=(); zb_design_step_areas_v _areas "$OK"
assert_eq "[SV3] ...and their areas hold no SPEC" "core/a.sh|core/a.sh" "$(IFS='|'; printf '%s' "${_areas[*]}")"

# ── SV6 ──────────────────────────────────────────────────────────────────────
S6="$(_draft "$(_step "filter" core/a.sh "DSCLAI-2[no-code], DSCLAI-1 (the filter), DSCLAI-1")")"
zb_design_load "$S6"
assert_eq "[SV6] a tag taken off, prose set aside, a repeat counted once" "DSCLAI-2 DSCLAI-1" "${_ZBD_STEP_SERVES[0]:-}"
_ifs_check() { local IFS=$'\n\t'; _design_checks "$S6" "$CR" ""; }
_ifs_check
assert_eq "[SV6] design's check under a caller IFS of newline and tab: no step violation" "" "$(_viol STEP_)"

# ── SV9–SV12 (#2828) ────────────────────────────────────────────────────────────────────
_ONLY=$'\n\nDSONLY: proposed — the filter runs once\ntype: spec\ntag: code\nrequirements: RQCLAI-1\nparts: When: the comments are listed\nparts: Then: the filter runs once'
C1="$(_draft "$_ONLY$(_step "run the filter once" core/a.sh DSONLY)")"
zb_design_load "$C1"
assert_eq "[SV9] a step naming a SPEC by its code is read as the one SPEC with that code" "DSONLY-1" "${_ZBD_STEP_SERVES[0]:-}"
_design_checks "$C1" "$CR" ""
assert_eq "[SV9] ...and passes design's step checks" "" "$(_viol STEP_)"
# shellcheck source=../../plugins/agent/build/lib/steps-specs.sh
source "$REPO_ROOT/plugins/agent/build/lib/steps-specs.sh"
_build_steps_load "$C1"
assert_eq "[SV9] ...and build's step names that SPEC, which its check judges against" "DSONLY-1" "${_BUILD_STEP_SERVES[0]:-}"

C2="$(_draft "$_ONLY$(_step "run the filter once" core/a.sh "DSONLY DSCLAI-1")$(_step "and the helper" core/a.sh "DSONLY DSNOPE")")"
zb_design_load "$C2"
assert_eq "[SV9] ...each of several served names apart by spaces is read" "DSONLY-1 DSCLAI-1" "${_ZBD_STEP_SERVES[0]:-}"
C3="$(_draft "$_ONLY$(_step "run the filter once" core/a.sh "[DSONLY] and DSCLAI-1")")"
zb_design_load "$C3"
assert_eq "[SV9] ...a code inside marks or after words is read too" "DSONLY-1 DSCLAI-1" "${_ZBD_STEP_SERVES[0]:-}"
C4="$(_draft "$_ONLY$(_step "run the filter once" core/a.sh "DSONLY (ADDED), the NEEDS of DSCLAI-1")$(_step "and again" core/a.sh "DSONLY-9x, DSCLAI-2")")"
zb_design_load "$C4"
assert_eq "[SV9] ...a word in capitals beside them is set aside, never read as a code" "DSONLY-1 DSCLAI-1" "${_ZBD_STEP_SERVES[0]:-}"
assert_eq "[SV9] ...and a malformed id is never read as its code's SPEC" "DSCLAI-2" "${_ZBD_STEP_SERVES[1]:-}"
_design_checks "$C2" "$CR" ""
assert_contains "[SV10] ...and a code no SPEC has among them is named, not dropped" "$(_viol STEP_UNKNOWN_SPEC)" "STEP_UNKNOWN_SPEC DSNOPE"

_design_checks "$(_draft "$_ONLY$(_step "run the filter once" core/a.sh DSNOPE)")" "$CR" ""
assert_contains "[SV10] a code no SPEC has fails design's check, naming it" "$(_viol STEP_UNKNOWN_SPEC)" "STEP_UNKNOWN_SPEC DSNOPE"
assert_eq "[SV10] ...and the step is not said to name no SPEC" "" "$(_viol STEP_NO_SPEC)"
assert_contains "[SV10] ...in words that say it is not a SPEC of this design" "$(_dck_plain "$(_viol STEP_UNKNOWN_SPEC)")" "DSNOPE is not a SPEC in this plan"

_design_checks "$(_draft "$(_step "filter by the actor" core/a.sh DSCLAI)")" "$CR" ""
assert_contains "[SV11] a code two SPECs have fails design's check, naming both" "$(_viol STEP_AMBIGUOUS_SPEC)" "DSCLAI-1 DSCLAI-2"
assert_eq "[SV11] ...and the step is not said to name no SPEC" "" "$(_viol STEP_NO_SPEC)"
assert_contains "[SV11] ...three are named in a list" "$(_dck_plain "STEP_AMBIGUOUS_SPEC DSCLAI (step DSSTEP-1; matches: DSCLAI-1 DSCLAI-2 DSCLAI-3)")" "DSCLAI matches DSCLAI-1, DSCLAI-2 and DSCLAI-3: name the one you mean by its full id"
assert_contains "[SV11] ...in words that ask for the full id of the one meant" "$(_dck_plain "$(_viol STEP_AMBIGUOUS_SPEC)")" "DSCLAI matches both DSCLAI-1 and DSCLAI-2: name the one you mean by its full id"

# ── SV5 / SV8 ────────────────────────────────────────────────────────────────
route_to_model() { printf '%s' "$2" > "$TEST_TEMP_DIR/design-prompt.txt"; return 0; }
D="$TEST_TEMP_DIR/run"; ST="$D/state"; AD="$ST/artifacts"
mkdir -p "$AD"; git -C "$D" init -q >/dev/null 2>&1
printf 'scope: all\n' > "$ST/scope-manifest.md"
export ZBUILD_REPO_ROOT="$D" ZBUILD_EVENTS_JSONL="$ST/events.jsonl" ZBUILD_EVENTS_DIR="$ST"
: > "$ZBUILD_EVENTS_JSONL"
_design_stage_run_inner "$ST/scope-manifest.md" "$AD" >/dev/null 2>&1
_dp="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/design-prompt.txt" 2>/dev/null)"
assert_contains "[SV5] design's prompt asks for each step's SPECs" "$_dp" "serves: <the SPECs it does part of"
assert_contains "[#2918] [SV5] ...and each piece of its work, one a line, naming the SPECs that piece serves" "$_dp" "work: <one piece of code it adds or changes> — serves <the SPECs that piece serves>"
assert_contains "[#2918] [SV5] ...saying a piece none of them needs does not belong" "$_dp" "A piece that no SPEC it names needs does not belong in the plan"
assert_contains "[SV12] design's prompt says a SPEC made in the same reply is named by its code" "$_dp" "one you make in this reply by its code (DSLOOP), since its number is added after"
# SV8 (#2582 R6, ADR-068 §4): #1764 run 44910536811's step 7 rewrote DSADR-7's
# four entries in its own words and lost one; build followed the step.
assert_contains "[SV8] a step says where and how" "$_dp" "A step says where and how"
assert_contains "[SV8] ...points to its SPECs" "$_dp" "it points to the SPECs it serves"
assert_contains "[SV8] ...and does not restate what they require" "$_dp" "does not restate what they require"

# ── #2649 R2 ─────────────────────────────────────────────────────────────────
assert_contains "[#2649/R2] a field written twice is refused when design writes it" \
    "$(_draft "$(_step "filter by the actor" core/a.sh DSCLAI-1)"$'\nareas: core/a.sh' 2>&1)" "areas of DSSTEP is given twice"
cleanup_test_env
print_test_results
exit $((FAIL > 0))
