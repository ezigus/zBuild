#!/usr/bin/env bash
# tests/unit/design-steps-one-file-test.sh — a design step names exactly one
# file in its areas, as build reads them (#2655 part 1; ADR-073 §5, #2586).
#
# Why: design's checks never asked that a step has an area, and counted only
# commas. A step with a missing or misspelled label passed with no areas, and
# build reads no areas as any file; `a.sh b.sh` or `a.sh and b.sh` passed as one
# while build split them into several; a folder or `.` passed and build then
# allowed everything under it.
#
# OF1 [change] design refuses a step whose areas come out empty, in every form
#              (a missing, misspelled or bar-less label, an empty areas:)
# OF2 [change] design refuses areas that build splits into more than one path
# OF3 [change] design refuses an area that is the repository or a folder; a file
#              the step creates (not there yet) is allowed
# OF4 [guard]  a step written as the prompt asks passes, and the refusals are
#              said in plain words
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

# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"

CR="$TEST_TEMP_DIR/check-repo"; mkdir -p "$CR/core/sub"
( cd "$CR" && git init -q && git config user.email t@t && git config user.name t \
    && echo 'a() { :; }' > core/a.sh && echo 'b() { :; }' > core/b.sh && echo 'c() { :; }' > core/sub/c.sh \
    && git add -A && git commit -q -m seed ) >/dev/null 2>&1
_draft() {   # <file> <steps lines…>
    local f="$1"; shift
    { printf '# Design\n\n## Decision\nMinimal.\n\n```steps\n'
      printf '%s\n' "$@"
      printf '```\n\n```acceptance\nDSCLA-1[code]: only the actor'"'"'s comments are read\n  When: a holder comment by another user is listed\n  Then: it is not read\nWIRING: none\n```\n'; } > "$f"
}
_viols() {   # <step line> — the step violations design's check gives it, codes only
    _draft "$TEST_TEMP_DIR/d.md" "$1"
    _design_checks "$TEST_TEMP_DIR/d.md" "$CR" ""
    local v o=""
    for v in ${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}; do [[ "$v" == STEP_* ]] && o+="${v%% *} "; done
    printf '%s' "${o% }"
}

print_test_section "OF1: no area"
for _st in '- filter first | area: core/a.sh | serves: DSCLA-1' '- filter first | files: core/a.sh | serves: DSCLA-1' \
           '- filter first — areas: core/a.sh | serves: DSCLA-1' '- filter first (areas: core/a.sh) | serves: DSCLA-1' \
           '- filter first ｜ areas: core/a.sh | serves: DSCLA-1' '- filter first | areas: | serves: DSCLA-1'; do
    assert_contains "[OF1] '${_st:15:22}…' is refused for naming no file" "$(_viols "$_st")" "STEP_NO_AREA"
done

print_test_section "OF2: more than one path"
for _st in '- filter first | areas: core/a.sh core/b.sh | serves: DSCLA-1' '- filter first | areas: core/a.sh and core/b.sh | serves: DSCLA-1' \
           '- filter first | areas: core/a.sh,core/b.sh | serves: DSCLA-1'; do
    assert_contains "[OF2] '${_st:24:22}…' is refused for naming more than one file" "$(_viols "$_st")" "STEP_MANY_FILES"
done

print_test_section "OF3: a folder or the repository"
for _st in '- filter first | areas: . | serves: DSCLA-1' '- filter first | areas: ./ | serves: DSCLA-1' \
           '- filter first | areas: core | serves: DSCLA-1' '- filter first | areas: core/sub/ | serves: DSCLA-1'; do
    assert_contains "[OF3] '${_st:24:12}…' is refused for naming a folder" "$(_viols "$_st")" "STEP_AREA_FOLDER"
done
# Read as build's trace check reads it (quotes and ./ aside), and a trailing /
# is a folder even before it exists.
for _st in '- filter first | areas: "." | serves: DSCLA-1' "- filter first | areas: './' | serves: DSCLA-1" \
           '- filter first | areas: "core" | serves: DSCLA-1' "- filter first | areas: 'core/' | serves: DSCLA-1" \
           '- filter first | areas: newdir/ | serves: DSCLA-1'; do
    assert_contains "[OF3] '${_st:24:12}…' is refused for naming a folder" "$(_viols "$_st")" "STEP_AREA_FOLDER"
done
assert_contains "[OF1] an area of empty quotes names no file" "$(_viols '- filter first | areas: "" | serves: DSCLA-1')" "STEP_NO_AREA"
for _st in '- filter first | areas: /etc/hosts | serves: DSCLA-1' '- filter first | areas: ../x.sh | serves: DSCLA-1' \
           "- filter first | areas: $CR/core/a.sh | serves: DSCLA-1"; do
    assert_contains "[OF3] '${_st:24:12}…' is refused for naming a path outside the repository" "$(_viols "$_st")" "STEP_AREA_OUTSIDE"
done
assert_eq "[OF3] a file the step creates is allowed" "" "$(_viols '- add the reader | areas: core/new.sh | serves: DSCLA-1')"

print_test_section "OF4: the form the prompt asks for"
assert_eq "[OF4] '- <what> | areas: <file> | serves: <ids>' passes" "" "$(_viols '- filter first | areas: core/a.sh | serves: DSCLA-1')"
assert_eq "[OF4] ...bold or backticked too" "" "$(_viols '- filter first | **areas:** `core/sub/c.sh` | serves: DSCLA-1')"
_draft "$TEST_TEMP_DIR/d.md" '- filter first | area: core/a.sh | serves: DSCLA-1' '- filter more | areas: core | serves: DSCLA-1'
_design_checks "$TEST_TEMP_DIR/d.md" "$CR" ""
_plain=""; for _v in ${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}; do [[ "$_v" == STEP_NO_AREA* || "$_v" == STEP_AREA_FOLDER* ]] && _plain+="$(_dck_plain "$_v") "; done
assert_contains "[OF4] no area is said in plain words, with the form to use" "$_plain" "| areas: <one file>"
assert_contains "[OF4] ...and a folder" "$_plain" "names a folder (core)"
_draft "$TEST_TEMP_DIR/d.md" '- filter first | areas: /etc/hosts | serves: DSCLA-1'
_design_checks "$TEST_TEMP_DIR/d.md" "$CR" ""
_plain=""; for _v in ${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}; do [[ "$_v" == STEP_AREA_OUTSIDE* ]] && _plain+="$(_dck_plain "$_v") "; done
assert_contains "[OF4] ...and a path outside the repository" "$_plain" "a path outside the repository (/etc/hosts)"

print_test_section "OF5: build reads an area with no trailing / as one file"
# shellcheck source=../../plugins/agent/build/lib/steps.sh
source "$REPO_ROOT/plugins/agent/build/lib/steps.sh" 2>/dev/null
# A path design cannot tell from a new file (newdir) is that one file to build;
# only an area ending in / is a folder (#2655, ADR-073 §5).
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

cleanup_test_env
print_test_results
exit $((FAIL > 0))
