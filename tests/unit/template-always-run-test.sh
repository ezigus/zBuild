#!/usr/bin/env bash
# Tests: the `always_run:` template attribute (#1831) — parsing, isolation from
# the flow, and fail-closed validation.
#
# The RUNNER-side half (dispatch on every exit path) is
# tests/integration/always-run-exit-paths-test.sh; this file owns the template
# contract only.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"

print_test_header "always_run template attribute (#1831)"
setup_test_env "zb-always-run-tpl"

_MINIMAL_HEAD='id: t
name: T
extends: null
defaults:
  strategy: map
'

_write_tpl() {
    # $1 = path, $2 = body appended to the minimal head
    printf '%s%s' "$_MINIMAL_HEAD" "$2" > "$1"
}

# ─── [SPEC-1][change] the shipped template declares it and it parses ─────────
print_test_section "[SPEC-1][change] simple.yaml declares always_run: release"

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1
assert_eq "[SPEC-1] _TPL_ALWAYS_RUN is [release persist], in that order" \
    "release persist" "${_TPL_ALWAYS_RUN[*]}"
# ADR-054: roles are gone; the stage's file names the plugin it runs.
assert_eq "[SPEC-1] release runs the teardown plugin, by its stage file, not by directory" \
    "teardown" "$(awk '/^runs:/ { print $2; exit }' "$REPO_ROOT/config/stages/release.yaml")"
assert_eq "[SPEC-1] release carries its own timeout_s" \
    "30" "${_TPL_STAGE_ROUTER_TIMEOUT_release:-<unset>}"

# ─── [SPEC-2][guard] an always-run stage is NOT in the flow ──────────────────
# This is the load-bearing separation. _TPL_STAGES[] drives dispatch units,
# canonical-order validation, the event-sequence goldens, and every test that
# pins a stage count. An always-run stage has no place in the pipeline's data
# dependencies and must never affect convergence or the run's verdict — so if
# it leaks into the flow list, that is a defect, not a detail.
print_test_section "[SPEC-2][guard] always-run stages never enter _TPL_STAGES[]"

_in_flow=0
for _s in "${_TPL_STAGES[@]}"; do
    [[ "$_s" == "release" || "$_s" == "persist" ]] && _in_flow=1
done
assert_eq "[SPEC-2] neither release nor persist is in _TPL_STAGES[]" "0" "$_in_flow"
# The count is 17 (#1668 removed impact; #2368 removed both aggregators). The
# assertion is about the always-run stages NOT being in here: release and persist
# would make it 11 if they leaked into the flow (#2372: 10 flow stages; #2445:
# 9, plan removed; #2614: 10, issue-check added; audit E: 9, folded into intake).
assert_eq "[SPEC-2] [#1668/SPEC-9] simple.yaml flow count excludes both always-run stages" \
    "9" "${#_TPL_STAGES[@]}"

# ─── [SPEC-3][guard] state does not leak between loads ──────────────────────
# load_template is called repeatedly in one process. A template with no
# always_run must not inherit the previous template's list — that would run a
# stage the operator never declared, on every exit path.
print_test_section "[SPEC-3][guard] a template with no always_run gets an empty list"

_tpl_none="$TEST_TEMP_DIR/none.yaml"
_write_tpl "$_tpl_none" 'flow:
  - alpha

alpha:
  gate: auto
  io:
    destinations: [file]
'
load_template "$_tpl_none" >/dev/null 2>&1
assert_eq "[SPEC-3] _TPL_ALWAYS_RUN is empty after loading a template without it" \
    "0" "${#_TPL_ALWAYS_RUN[@]}"

# ─── [SPEC-4][guard] fail CLOSED on a name with no section ──────────────────
# A typo here must REFUSE the template. An always-run stage that silently does
# not exist is exactly the failure this attribute was built to remove (#1878 —
# "the snapshot was never called"), so degrading to "run nothing" would ship the
# defect under a new name.
print_test_section "[SPEC-4][guard] an undefined always_run member refuses the template"

_tpl_bad="$TEST_TEMP_DIR/bad.yaml"
_write_tpl "$_tpl_bad" 'flow:
  - alpha

always_run:
  - typo_not_a_stage

alpha:
  gate: auto
  io:
    destinations: [file]
'
_rc=0
load_template "$_tpl_bad" >/dev/null 2>&1 || _rc=$?
assert_exit_code "[SPEC-4] undefined always_run member is refused" "1" "$_rc"

# A member the run cannot run (no stage file, so no plugin) is refused before
# the run starts, as a section with no roles: was (ADR-054: roles are gone). At
# the run's end it would only be an event, after nothing was released or saved.
# shellcheck source=../../core/pipeline/dispatch.sh
source "$REPO_ROOT/core/pipeline/dispatch.sh"
# shellcheck source=../../core/pipeline/runner.sh
source "$REPO_ROOT/core/pipeline/runner.sh"
export ZBUILD_STAGES_ROOT="$TEST_TEMP_DIR/stages"; mkdir -p "$ZBUILD_STAGES_ROOT" "$TEST_TEMP_DIR/plugins/tool/alpha"
printf 'id: alpha\nname: A\nkind: tool\nversion: 0.0.1\nhooks:\n  run: alpha_run\n' > "$TEST_TEMP_DIR/plugins/tool/alpha/manifest.yaml"
printf 'id: alpha\nruns: alpha\n' > "$ZBUILD_STAGES_ROOT/alpha.yaml"
_tpl_nofile="$TEST_TEMP_DIR/nofile.yaml"
_write_tpl "$_tpl_nofile" 'flow:
  - alpha

always_run:
  - ar-ghost

alpha:
  gate: auto

ar-ghost:
  gate: auto
'
load_template "$_tpl_nofile" >/dev/null 2>&1 || true
_flow=(alpha); _rc=0
_out="$(_runner_validate_leaf_resolvability _flow "$TEST_TEMP_DIR/plugins" 2>&1)" || _rc=$?
assert_exit_code "[SPEC-4] an always_run member with no stage file refuses the run before it starts" "1" "$_rc"
assert_contains "[SPEC-4] ...naming it" "$_out" "stage ar-ghost has no stage file"

# ─── [SPEC-5][change] order is preserved, and both list forms parse ─────────
# Order matters: ADR-059 §3 puts `persist` after `release` deliberately, so that
# a slow network push can never delay an abort. A list that reorders itself
# would silently invert that.
print_test_section "[SPEC-5][change] the list is ordered, in both YAML forms"

_mk_two() {
    _write_tpl "$1" "flow:
  - alpha

$2

alpha:
  gate: auto
  io:
    destinations: [file]

first:
  gate: auto
  io:
    destinations: [file]

second:
  gate: auto
  io:
    destinations: [file]
"
}

_tpl_block="$TEST_TEMP_DIR/block.yaml"
_mk_two "$_tpl_block" 'always_run:
  - first
  - second'
load_template "$_tpl_block" >/dev/null 2>&1
assert_eq "[SPEC-5] block form preserves declared order" \
    "first second" "${_TPL_ALWAYS_RUN[*]}"

_tpl_inline="$TEST_TEMP_DIR/inline.yaml"
_mk_two "$_tpl_inline" 'always_run: [first, second]'
load_template "$_tpl_inline" >/dev/null 2>&1
assert_eq "[SPEC-5] inline form preserves declared order" \
    "first second" "${_TPL_ALWAYS_RUN[*]}"

# ─── [SPEC-6][guard] the OLD template shape gets always_run too ─────────────
# `always_run:` is a top-level key in both shapes, and its members are top-level
# sections in both. The first cut of this parsed it inside the NEW-shape
# translator only, so every old-shape template silently lost its always-run
# stages — the parity fixture (old shape, `extends: simple`) stopped running
# teardown at all, and only the event-sequence golden noticed.
#
# The old shape is deprecated, not dead. Silently dropping resource cleanup for
# it is worse than refusing to load it.
print_test_section "[SPEC-6][guard] an old-shape template inherits always_run from its base"

# shellcheck source=../../core/pipeline/template-resolver.sh
source "$REPO_ROOT/core/pipeline/template-resolver.sh"

_ovl_repo="$TEST_TEMP_DIR/oldshape-repo"
mkdir -p "$_ovl_repo/.zbuild/templates"
cat > "$_ovl_repo/.zbuild/templates/oldar.yaml" <<'EOF'
id: oldar
name: Old Shape With Inherited always_run
extends: simple
stages:
  - id: intake
    gate: auto
EOF
_ovl_file="$(resolve_template_file oldar "$_ovl_repo")"
load_template "$_ovl_file" >/dev/null 2>&1
assert_eq "[SPEC-6] old-shape overlay still gets always_run from its base" \
    "release persist" "${_TPL_ALWAYS_RUN[*]}"
assert_eq "[SPEC-6] and its own single stage, not the base's flow" \
    "1" "${#_TPL_STAGES[@]}"

# ─── [SPEC-7][change] roles: is refused on an always-run section too ─────────
# ADR-054: roles are gone; a template that gives a stage roles: is refused,
# in block form and inline, on an always-run section as on a flow stage.
print_test_section "[SPEC-7][change] roles: on an always-run section is refused, in both forms"

for _form in block inline; do
    _tpl_roles="$TEST_TEMP_DIR/roles-$_form.yaml"
    if [[ "$_form" == block ]]; then _rl=$'  roles:\n    - teardown'; else _rl='  roles: [teardown]'; fi
    _write_tpl "$_tpl_roles" "flow:
  - alpha

always_run:
  - withroles

alpha:
  gate: auto
  io:
    destinations: [file]

withroles:
  gate: auto
$_rl
  io:
    destinations: [file]
"
    _rc=0; _out="$(load_template "$_tpl_roles" 2>&1)" || _rc=$?
    assert_exit_code "[SPEC-7] a $_form-form roles: on an always-run section is refused" "1" "$_rc"
    assert_contains "[SPEC-7] ...saying roles are gone" "$_out" "roles"
done

print_test_results
