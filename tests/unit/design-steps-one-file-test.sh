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
_l() {   # the first line labelled <label>, compared as text (a label may hold . or *)
    local l; while IFS= read -r l; do [[ "$l" == "$1|"* ]] && { printf '%s\n' "${l#"$1|"}"; return 0; }; done < "$TEST_TEMP_DIR/$2"
}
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

# The forms of one file's area a step may write: marks, and /./ or // inside, aside.
OF6_K=("core/a.sh" "'core/a.sh'" '"core/a.sh"' "core/./a.sh" "core//a.sh" ".//core/a.sh" ".///core/a.sh" "core///a.sh" "core/././a.sh")
OF6_X=("':^core/a.sh'" ":!core/a.sh" "''" "../x" "'/etc/passwd'" ".." "core/../../x")
print_test_section "OF6: build reads a quote's path and a step's area once, quotes and ./ aside"
( # shellcheck source=../../plugins/agent/build/plugin.sh
  source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
  export ZBUILD_RUN_ID=of6 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/of6-events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
  _route_call_claude() { printf 'x\n' >> "$TEST_TEMP_DIR/of6.calls"; printf '%s\n' "$2" >> "$TEST_TEMP_DIR/of6.prompts"; _ROUTE_RESPONSE="${OF6_REPLY:-1: does}"; return 0; }   # the model, at our innermost wrapper (ADR-012)
  _of6() {   # <label> <reply> <artifact dir>: the check's findings, failure and model calls
      : > "$TEST_TEMP_DIR/of6.calls"; : > "$TEST_TEMP_DIR/of6.prompts"; _build_steps_check "$2" "$BR" "$3" T2
      printf '%s|%s;disp=%s;calls=%s\n' "$1" "${_BUILD_STEP_FINDINGS[*]:-}" "${_BUILD_STEP_DISP:-}" "$(grep -c x "$TEST_TEMP_DIR/of6.calls")"
      printf 'S %s|%s\n' "$1" "$(grep -qx '### step 1' "$TEST_TEMP_DIR/of6.prompts" && echo asked || echo not-asked)"
  }
  BR="$TEST_TEMP_DIR/of6-repo"; mkdir -p "$BR/core" "$TEST_TEMP_DIR/of6-a" "$TEST_TEMP_DIR/of6-b"
  git -C "$BR" init -q; git -C "$BR" config user.email t@t; git -C "$BR" config user.name t
  printf 'old line\n' > "$BR/core/a.sh"; git -C "$BR" add -A; git -C "$BR" commit -qm base
  git -C "$BR" checkout -qb issue-of6   # the run's own branch: the merge base stays put
  ZBUILD_RUN_START_COMMIT="$(git -C "$BR" rev-parse HEAD)"; export ZBUILD_REPO_ROOT="$BR" ZBUILD_RUN_START_COMMIT
  printf 'old line\nadded_line_here\n' > "$BR/core/a.sh"   # the change, as build sees it: not committed
  _BUILD_STEP_DESC=("add the line"); _BUILD_STEP_AREAS=("core/a.sh")
  _of6 P "step 1: done | QUOTE: core/a.sh | added_line_here" "$TEST_TEMP_DIR/of6-a"
  _of6 Q "step 1: done | QUOTE: ./core/a.sh | added_line_here" "$TEST_TEMP_DIR/of6-b"
  git -C "$BR" commit -qam change
  for _i in "${!OF6_K[@]}"; do
      _a="${OF6_K[_i]}"; _d="$TEST_TEMP_DIR/of6-k-$_i"; mkdir -p "$_d"   # each form its own kept answers
      _BUILD_STEP_DESC=("the old line already does it"); _BUILD_STEP_AREAS=("$_a")
      _of6 "K0 $_a" "step 1: not needed — the old line does it" "$_d"
      _of6 "K1 $_a" "step 1: not needed — the old line does it" "$_d"
  done
  printf 'old line\nadded_line_here\nand_more\n' > "$BR/core/a.sh"; git -C "$BR" commit -qam more
  for _i in "${!OF6_K[@]}"; do
      _a="${OF6_K[_i]}"; _d="$TEST_TEMP_DIR/of6-k-$_i"; mkdir -p "$_d"   # each form its own kept answers
      _BUILD_STEP_AREAS=("$_a"); _of6 "K2 $_a" "step 1: not needed — the old line does it" "$_d"
  done
  # A second step's area never hides the first step's file from the one diff:
  # an exclude pattern is a path, and an area empty after its marks is no path.
  OF6_REPLY=$'1: does\n2: does'; _n=0
  for _x in "${OF6_X[@]}"; do
      _n=$((_n + 1)); mkdir -p "$TEST_TEMP_DIR/of6-x$_n"
      _BUILD_STEP_DESC=("the old line already does it" "nothing else is needed"); _BUILD_STEP_AREAS=("core/a.sh" "$_x")
      _of6 "X0 $_x" $'step 1: not needed — the old line does it\nstep 2: not needed — nothing is' "$TEST_TEMP_DIR/of6-x$_n"
      printf 'line %s\n' "$_n" >> "$BR/core/a.sh"; git -C "$BR" commit -qam "x$_n"
      _of6 "X2 $_x" $'step 1: not needed — the old line does it\nstep 2: not needed — nothing is' "$TEST_TEMP_DIR/of6-x$_n"
  done
  # A step whose one area is empty after its marks watches the whole repository,
  # as a step with no area does, beside a done step that names its own file.
  printf 'b_added\n' > "$BR/core/b.sh"; git -C "$BR" add -A; git -C "$BR" commit -qm b; mkdir -p "$TEST_TEMP_DIR/of6-y"
  OF6_REPLY=$'1: does\n2: does'
  _BUILD_STEP_DESC=("the old line already does it" "add b"); _BUILD_STEP_AREAS=("''" "core/b.sh")
  _of6 Y0 $'step 1: not needed — the old line does it\nstep 2: done | QUOTE: core/b.sh | b_added' "$TEST_TEMP_DIR/of6-y"
  printf 'line y\n' >> "$BR/core/a.sh"; git -C "$BR" commit -qam y
  _of6 Y2 $'step 1: not needed — the old line does it\nstep 2: done | QUOTE: core/b.sh | b_added' "$TEST_TEMP_DIR/of6-y"
  # ...and so does such a step when it is not the first not-needed step.
  mkdir -p "$TEST_TEMP_DIR/of6-z"
  _BUILD_STEP_DESC=("the old line already does it" "nothing else is needed"); _BUILD_STEP_AREAS=("core/a.sh" "''")
  _of6 Z0 $'step 1: not needed — the old line does it\nstep 2: not needed — nothing is' "$TEST_TEMP_DIR/of6-z"
  printf 'c\n' > "$BR/core/c.sh"; git -C "$BR" add -A; git -C "$BR" commit -qm c
  : > "$TEST_TEMP_DIR/of6.prompts"; _of6 Z2 $'step 1: not needed — the old line does it\nstep 2: not needed — nothing is' "$TEST_TEMP_DIR/of6-z"
  printf 'S2 Z2|%s\n' "$(grep -qx '### step 2' "$TEST_TEMP_DIR/of6.prompts" && echo asked || echo not-asked)" ) > "$TEST_TEMP_DIR/of6.out" 2>/dev/null
assert_eq "[OF6] setup: a done quote written core/a.sh is judged and passes" ";disp=;calls=1" "$(_l P of6.out)"
assert_eq "[OF6] a done quote written ./core/a.sh is judged and passes: it is the line the change added there" ";disp=;calls=1" "$(_l Q of6.out)"
for _a in "${OF6_K[@]}"; do
    assert_eq "[OF6] setup: a not-needed step on $_a is judged" ";disp=;calls=1" "$(_l "K0 $_a" of6.out)"
    assert_eq "[OF6] ...and kept, with no call, while its file is unchanged" ";disp=;calls=0" "$(_l "K1 $_a" of6.out)"
    assert_eq "[OF6] a kept not-needed step on $_a is judged again when its file changes" ";disp=;calls=1" "$(_l "K2 $_a" of6.out)"
done
for _x in "${OF6_X[@]}"; do
    assert_eq "[OF6] setup: two not-needed steps, the second on $_x, are judged" ";disp=;calls=1" "$(_l "X0 $_x" of6.out)"
    _r="$(_l "X2 $_x" of6.out)"   # judged again: one call, or two when the fake's reply names a step it was not asked
    assert_eq "[OF6] a second step on $_x does not keep the first step's answer when core/a.sh changes" "judged" "$([[ "$_r" == ";disp=;calls="[12] ]] && echo judged || printf '%s' "$_r")"
    assert_eq "[OF6] ...step 1 is the one asked again" "asked" "$(_l "S X2 $_x" of6.out)"
done
assert_eq "[OF6] setup: a not-needed step on '' beside a done step is judged" "asked" "$(_l "S Y0" of6.out)"
assert_eq "[OF6] a not-needed step whose one area is '' is judged again when any file changes" "asked" "$(_l "S Y2" of6.out)"
assert_eq "[OF6] ...also as the second not-needed step, when a file outside every area changes" "asked" "$(_l "S2 Z2" of6.out)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
