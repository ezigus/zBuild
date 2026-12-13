#!/usr/bin/env bash
# tests/unit/stage-files-test.sh — a stage is its stage file; a plugin is code
# (decided with the user 2026-12-13, ADR-078).
#
# Why: the eight review lenses shared one manifest, so the engine took them for
# one stage: one lens's status counted for all, and a lens could see nothing of
# its own. A stage's information now lives in config/stages/<stage>.yaml, one
# form for every stage, apart from code; it names the code it runs with runs:.
# A template names stages: roles are gone.
#
# SF1 [change] a stage's file is <stages root>/<stage>.yaml
# SF2 [change] the plugin a stage runs is the one its runs: names
# SF3 [change] two stages running one plugin are two stages: each its own id,
#     prefix and kinds
# SF4 [change] a stage with no stage file is not found, and dispatch says so
# SF5 [change] a runs: that names no plugin is not found, and dispatch says so
# SF6 [change] a template that gives a stage roles: is refused, saying roles are gone
# SF9 [change] a map member is a stage, so nothing names a map element: no
#              engine or plugin code reads ZBUILD_MAP_ELEMENT, ZBUILD_MAP_DIMENSION
#              or ZBUILD_REVIEW_LENS_ID, and nothing looks up a map element's persona
# SF10 [change] a map that maps a value (over:, as:) or gives an element its
#              own settings (persona:) is refused, saying a map lists stages
# SF8 [change] the lens a lens stage is comes from its stage file (config.lens),
#     never from the environment (ADR-078 §4: `as:` is gone)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../core/pipeline/dispatch.sh
source "$REPO_ROOT/core/pipeline/dispatch.sh"
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"

print_test_header "a stage is its stage file; a plugin is code (ADR-078)"
setup_test_env "stage-files"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
P="$T/plugins"; ST="$T/stages"
mkdir -p "$P/agent/lens/lib" "$ST"
# One plugin, code only; two stages that run it, and one whose code is missing.
printf 'id: lens\nkind: agent\nversion: 0.1.0\nhooks:\n  run: lens_run\n' > "$P/agent/lens/manifest.yaml"
printf 'lens_run() { :; }\n' > "$P/agent/lens/plugin.sh"
printf 'id: lens-scope\nruns: lens\nid_prefix: LS\nrecords:\n  creates: [finding]\n  sees: [requirement, change]\n' > "$ST/lens-scope.yaml"
printf 'id: lens-security\nruns: lens\nid_prefix: LY\nrecords:\n  creates: [finding]\n  sees: [change]\n' > "$ST/lens-security.yaml"
printf 'id: ghost\nruns: no-such-plugin\nid_prefix: GH\n' > "$ST/ghost.yaml"
export ZBUILD_PLUGINS_ROOT="$P" ZBUILD_STAGES_ROOT="$ST"

print_test_section "SF1, SF2: the stage file, and the code it runs"
_m=""; _inputs_stage_manifest_v _m lens-scope "$P"
assert_eq "[SF1] lens-scope's file is its stage file" "$ST/lens-scope.yaml" "$_m"
assert_eq "[SF2] lens-scope runs the lens plugin" "$P/agent/lens" "$(resolve_stage_plugin lens-scope "$P" 2>/dev/null)"
assert_eq "[SF2] ...and so does lens-security" "$P/agent/lens" "$(resolve_stage_plugin lens-security "$P" 2>/dev/null)"

print_test_section "SF3: two stages, one plugin"
_seen=""; zb_records_seen_v _seen "$P" lens-scope lens-security
assert_eq "[SF3] each stage sees its own kinds, by its own id" \
    "change:lens-scope,lens-security requirement:lens-scope" "$_seen"
_mk=""; zb_records_makers_v _mk "$P" lens-scope lens-security
assert_contains "[SF3] each has its own prefix" "$_mk" "@LS:lens-scope @LY:lens-security"

print_test_section "SF4, SF5: what is not there"
_m=""; _inputs_stage_manifest_v _m nobody "$P"; _rc=$?
assert_eq "[SF4] a stage with no stage file is not found" "1|" "$_rc|$_m"
_err="$(resolve_stage_plugin nobody "$P" 2>&1 >/dev/null)"; _rc=$?
assert_eq "[SF4] ...nor its plugin" "1" "$_rc"
assert_contains "[SF4] ...and dispatch says so" "$_err" "stage nobody has no stage file"
_err="$(resolve_stage_plugin ghost "$P" 2>&1 >/dev/null)"; _rc=$?
assert_eq "[SF5] a runs: naming no plugin is not found" "1" "$_rc"
assert_contains "[SF5] ...and dispatch says so" "$_err" "stage ghost runs no-such-plugin, which is not a plugin"

print_test_section "SF6: roles are gone"
cat > "$T/roles.yaml" <<'EOF'
id: with-roles
name: A template that gives a stage roles
defaults:
  strategy: fanout
flow:
  - lens-scope
lens-scope:
  roles: [review_lens]
EOF
_TPL_STAGES=(); _TPL_CYCLES=()
if load_template "$T/roles.yaml" >/dev/null 2>"$T/roles.err"; then
    assert_fail "[SF6] a template with roles: is refused" "it loaded"
else
    assert_pass "[SF6] a template with roles: is refused"
fi
assert_contains "[SF6] ...saying roles are gone" "$(cat "$T/roles.err")" \
    "stage 'lens-scope' gives roles:, which are gone: a template names stages, and a stage's file names the code it runs (runs:)"

print_test_section "SF10: a map lists stages, nothing else"
for _sf10 in over as persona; do
    case "$_sf10" in
        over)    _g=$'  over: lenses\n  elements:\n    - lens-scope' ;;
        as)      _g=$'  as: ZBUILD_X\n  elements:\n    - lens-scope' ;;
        persona) _g=$'  elements:\n    - id: lens-scope\n      persona: architect' ;;
    esac
    printf 'id: m\nname: M\ndefaults:\n  strategy: map\nflow:\n  - lenses\nlenses:\n  type: map\n%s\n' "$_g" > "$T/map-$_sf10.yaml"
    _TPL_STAGES=(); _TPL_CYCLES=(); _rc=0
    load_template "$T/map-$_sf10.yaml" >/dev/null 2>"$T/map-$_sf10.err" || _rc=$?
    assert_eq "[SF10] a map giving $_sf10 is refused" "1" "$_rc"
    assert_contains "[SF10] ...saying a map lists the stages it runs" "$(cat "$T/map-$_sf10.err")" \
        "a map lists the stages it runs (elements:), each a stage with its own stage file"
done

print_test_section "SF7: the lint holds stage files to the templates and the plugins"
L="$T/lint-repo"; mkdir -p "$L/config/templates" "$L/config/stages" "$L/plugins/agent/p1" "$L/plugins/agent/p2"
cat > "$L/config/templates/t.yaml" <<'EOF'
id: t
name: A template whose stages the lint checks
defaults:
  strategy: fanout
flow:
  - a
  - b
  - m
m:
  type: map
  elements: [c]
always_run:
  - d
a:
  gate: auto
b:
  gate: auto
d:
  gate: auto
EOF
printf 'id: p1\nkind: agent\ntakes: [requirement]\n' > "$L/plugins/agent/p1/manifest.yaml"
printf 'id: p2\nkind: agent\n' > "$L/plugins/agent/p2/manifest.yaml"
printf 'id: a\nruns: p1\n' > "$L/config/stages/a.yaml"
printf 'id: c\nruns: ghost\n' > "$L/config/stages/c.yaml"
printf 'id: e\nruns: p2\n' > "$L/config/stages/d.yaml"
_out="$(bash "$REPO_ROOT/scripts/lib/lint-stage-files.sh" "$L" 2>&1)"; _rc=$?
assert_eq "[SF7] a repository whose stage files do not hold fails the lint" "1" "$_rc"
assert_contains "[SF7] ...a template stage with no stage file named" "$_out" "config/templates/t.yaml: stage b has no stage file (config/stages/b.yaml)"
assert_contains "[SF7] ...a map's stage too" "$_out" "config/stages/c.yaml: runs ghost, which is no plugin"
assert_contains "[SF7] ...a manifest holding a stage's key" "$_out" "plugins/agent/p1/manifest.yaml: holds takes:, a stage's key; it goes in the stage's file"
assert_contains "[SF7] ...a stage file whose id is not its name" "$_out" "config/stages/d.yaml: its id is e, not d"
printf 'id: b\nruns: p2\n' > "$L/config/stages/b.yaml"; printf 'id: c\nruns: p2\n' > "$L/config/stages/c.yaml"
printf 'id: d\nruns: p2\n' > "$L/config/stages/d.yaml"; printf 'id: p1\nkind: agent\n' > "$L/plugins/agent/p1/manifest.yaml"
_out="$(bash "$REPO_ROOT/scripts/lib/lint-stage-files.sh" "$L" 2>&1)"; _rc=$?
assert_eq "[SF7] the same repository put right passes" "0" "$_rc"
assert_contains "[SF7] npm run lint runs it over the tree (#2615: never a test)" \
    "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "bash scripts/lib/lint-stage-files.sh"

print_test_section "SF8: a lens is its stage file's"
_sf8="$( unset ZBUILD_STAGE_FILE ZBUILD_STAGES_ROOT; export ZBUILD_CURRENT_STAGE=lens-security ZBUILD_REVIEW_LENS_ID=tests
         source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" >/dev/null 2>&1; _review_lens_id )"
assert_eq "[SF8] lens-security is the security lens, whatever ZBUILD_REVIEW_LENS_ID says" "security" "$_sf8"

print_test_section "SF9: nothing names a map element"
_sf9=""
while IFS= read -r _f; do
    grep -qE 'ZBUILD_MAP_ELEMENT|ZBUILD_MAP_DIMENSION|ZBUILD_REVIEW_LENS_ID|template_map_element_persona' "$_f" && _sf9+="${_f#"$REPO_ROOT"/} "
done < <(find "$REPO_ROOT/core" "$REPO_ROOT/scripts" "$REPO_ROOT/plugins" -name '*.sh' -not -path '*/tests/*' | sort)
assert_eq "[SF9] no engine or plugin code reads a map element" "" "$_sf9"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
