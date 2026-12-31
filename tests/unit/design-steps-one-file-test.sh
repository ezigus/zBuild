#!/usr/bin/env bash
# tests/unit/design-steps-one-file-test.sh — a design step names exactly one
# file in its areas, as build reads them (#2655 part 1; ADR-069 §3, #2586).
#
# Why: design's checks never asked that a step has an area, and counted only
# commas. A step with a missing or misspelled label passed with no areas, and
# build reads no areas as any file; `a.sh b.sh` or `a.sh and b.sh` passed as one
# while build split them into several; a folder or `.` passed and build then
# allowed everything under it.
#
# OF1 [change] design refuses a step with no area: a missing or misspelled
#              areas field, or an empty one, is refused when design writes it
#              (its take's rules, #2678); an area that is only marks names no file
# OF2 [change] design refuses areas that build splits into more than one path
# OF3 [change] design refuses an area that is the repository or a folder; a file
#              the step creates (not there yet) is allowed
# OF4 [guard]  a step written as the prompt asks passes, and the refusals are
#              said in plain words
# OF5 [change] build reads an area with no trailing / as one file, quotes and ./
#              aside (its kept judgement of a step watches that file: build's
#              BR6, plugins/agent/build/tests/build-reply-form-test.sh)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a design step names one file (#2655)"
setup_test_env "design-steps-one-file"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"

# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-steps-one-file" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"

CR="$TEST_TEMP_DIR/check-repo"; mkdir -p "$CR/core/sub"
( cd "$CR" && git init -q && git config user.email t@t && git config user.name t \
    && echo 'a() { :; }' > core/a.sh && echo 'b() { :; }' > core/b.sh && echo 'c() { :; }' > core/sub/c.sh \
    && git add -A && git commit -q -m seed ) >/dev/null 2>&1
_l() {   # the first line labelled <label>, compared as text (a label may hold . or *)
    local l; while IFS= read -r l; do [[ "$l" == "$1|"* ]] && { printf '%s\n' "${l#"$1|"}"; return 0; }; done < "$TEST_TEMP_DIR/$2"
}
_SPEC=$'DSCLAI: proposed — only the actor\'s comments are read\ntype: spec\ntag: code\nrequirements: RQCLAI-1\nparts: When: a holder comment by another user is listed\nparts: Then: it is not read\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
_draft() {   # <areas>… — design's records, one step per areas value; prints the file
    local a r="$_SPEC"
    for a in "$@"; do r+=$'\n\n'"DSSTEP: proposed — filter first"$'\n'"type: step"$'\n'"areas: $a"$'\n'"serves: DSCLAI-1"$'\n'"work: the change — serves DSCLAI-1"; done
    zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$r"
}
_viols() {   # <areas> — the step violations design's check gives it, codes only
    local d v o=""
    d="$(_draft "$1")" || { printf 'REFUSED'; return 0; }
    _design_checks "$d" "$CR" ""
    for v in ${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}; do [[ "$v" == STEP_* ]] && o+="${v%% *} "; done
    printf '%s' "${o% }"
}

print_test_section "OF1: no area"
_r1="$(zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$_SPEC"$'\n\nDSSTEP: proposed — filter first\ntype: step\narea: core/a.sh\nserves: DSCLAI-1\nwork: the change — serves DSCLAI-1' 2>&1)"
assert_contains "[OF1] a misspelled areas field is refused when design writes it" "$_r1" "refused"
_r1="$(zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$_SPEC"$'\n\nDSSTEP: proposed — filter first\ntype: step\nserves: DSCLAI-1\nwork: the change — serves DSCLAI-1' 2>&1)"
assert_contains "[OF1] ...and a step with no areas, saying it needs one" "$_r1" "DSSTEP is a step: areas: <the one file it changes>"
assert_contains "[OF1] an area of empty quotes names no file" "$(_viols '""')" "STEP_NO_AREA"

print_test_section "OF2: more than one file"
for _a in 'core/a.sh core/b.sh' 'core/a.sh and core/b.sh' 'core/a.sh, core/b.sh'; do
    assert_contains "[OF2] '$_a' is refused for naming more than one file" "$(_viols "$_a")" "STEP_MANY_FILES"
done

print_test_section "OF3: a folder, or outside the repository"
for _a in . ./ core core/sub/ '"."' "'./'" '"core"' "'core/'" newdir/; do
    assert_contains "[OF3] '$_a' is refused for naming a folder" "$(_viols "$_a")" "STEP_AREA_FOLDER"
done
for _a in /etc/hosts ../x.sh "$CR/core/a.sh"; do
    assert_contains "[OF3] '$_a' is refused for naming a path outside the repository" "$(_viols "$_a")" "STEP_AREA_OUTSIDE"
done
assert_eq "[OF3] a file the step creates is allowed" "" "$(_viols core/new.sh)"

print_test_section "OF4: as the prompt asks, and in plain words"
assert_eq "[OF4] 'areas: <file>' passes" "" "$(_viols core/a.sh)"
assert_eq "[OF4] ...backticked too" "" "$(_viols '`core/sub/c.sh`')"
_design_checks "$(_draft '""' core)" "$CR" ""
_plain=""; for _v in ${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}; do [[ "$_v" == STEP_* ]] && _plain+="$(_dck_plain "$_v") "; done
assert_contains "[OF4] no area is said in plain words, with the form to use" "$_plain" "give it areas: <the one file of the repository it changes>"
assert_contains "[OF4] ...and a folder" "$_plain" "names a folder (core)"
_design_checks "$(_draft /etc/hosts)" "$CR" ""
_plain=""; for _v in ${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}; do [[ "$_v" == STEP_AREA_OUTSIDE* ]] && _plain+="$(_dck_plain "$_v") "; done
assert_contains "[OF4] ...and a path outside the repository" "$_plain" "a path outside the repository (/etc/hosts)"

print_test_section "OF5: build reads an area with no trailing / as one file"
# shellcheck source=../../plugins/agent/build/lib/steps.sh
source "$REPO_ROOT/plugins/agent/build/lib/steps.sh" 2>/dev/null
# A path design cannot tell from a new file (newdir) is that one file to build;
# only an area ending in / is a folder (#2655, ADR-069 §3).
_in=0; _build_steps_in_area newdir/a.sh newdir && _in=1
assert_eq "[OF5] build's quote check: newdir covers no newdir/a.sh" "0" "$_in"
_in=0; zb_trace_covered newdir/a.sh newdir && _in=1
assert_eq "[OF5] build's trace check: newdir covers no newdir/a.sh" "0" "$_in"
_in=0; zb_trace_covered newdir/a.sh '"newdir"' && _in=1
assert_eq "[OF5] ...nor a quoted \"newdir\"" "0" "$_in"
_in=0; zb_trace_covered newdir newdir && _build_steps_in_area newdir newdir && _in=1
assert_eq "[OF5] ...and newdir is still its own file" "1" "$_in"
_in=0; zb_trace_covered core/x.sh core/ && _build_steps_in_area core/x.sh core/ && _in=1
assert_eq "[OF5] an area ending in / is still a folder" "1" "$_in"
# Build's quote check reads an area as design and the trace check do: quotes
# and a leading ./ aside, so a step design passes is answered (#2655).
_n=0; for _ar in ./core/a.sh '"./core/a.sh"' "'core/a.sh'"; do _build_steps_in_area core/a.sh "$_ar" && _n=$((_n + 1)); done
assert_eq "[OF5] build's quote check reads ./core/a.sh, \"./core/a.sh\" and 'core/a.sh' as core/a.sh" "3" "$_n"
_in=0; _build_steps_in_area core/x.sh "'core/'" && _build_steps_in_area core/x.sh ./core/ && _in=1
assert_eq "[OF5] ...and a quoted or ./ folder as that folder" "1" "$_in"

print_test_results
exit $((FAIL > 0))
