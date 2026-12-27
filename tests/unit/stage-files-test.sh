#!/usr/bin/env bash
# tests/unit/stage-files-test.sh — a stage is its stage file; a plugin is code
# (decided with the user 2026-12-13, ADR-054).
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
# SF11 [change] a template names each stage once, by a stage name: a name
#     that is not one, or a stage listed twice (in the flow, a map, a loop or
#     always_run), refuses the template, naming it
# SF12 [change] what a template sets on a map (fail_on, io, its time limit)
#     is set on each stage it lists (ADR-021 §1)
# (SF16, a plugin another stage's code calls, went with pr-open: its code is
#  pr-delivery's own lib now, and no plugin calls another.)
# SF8 [change] the lens a lens stage is comes from its stage file (config.lens),
#     never from the environment (ADR-054 §1: `as:` is gone), nor from the
#     stage's name; the files it writes are its stage's, named by the stage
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

print_test_header "a stage is its stage file; a plugin is code (ADR-054)"
setup_test_env "stage-files"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
P="$T/plugins"; ST="$T/stages"
mkdir -p "$P/agent/lens/lib" "$ST"
# One plugin, code only; two stages that run it, and one whose code is missing.
printf 'id: lens\nkind: agent\nversion: 0.1.0\nhooks:\n  run: lens_run\n' > "$P/agent/lens/manifest.yaml"
printf 'lens_run() { :; }\n' > "$P/agent/lens/plugin.sh"
printf 'id: lens-scope\nruns: lens\nid_prefix: LS\nrecords:\n  creates: [finding]\n  answers: [requirement, change]\n' > "$ST/lens-scope.yaml"
printf 'id: lens-security\nruns: lens\nid_prefix: LY\nrecords:\n  creates: [finding]\n  answers: [change]\n' > "$ST/lens-security.yaml"
printf 'id: ghost\nruns: no-such-plugin\nid_prefix: GH\n' > "$ST/ghost.yaml"
export ZBUILD_PLUGINS_ROOT="$P" ZBUILD_STAGES_ROOT="$ST"

print_test_section "SF1, SF2: the stage file, and the code it runs"
_m=""; _inputs_stage_manifest_v _m lens-scope "$P"
assert_eq "[SF1] lens-scope's file is its stage file" "$ST/lens-scope.yaml" "$_m"
assert_eq "[SF2] lens-scope runs the lens plugin" "$P/agent/lens" "$(resolve_stage_plugin lens-scope "$P" 2>/dev/null)"
assert_eq "[SF2] ...and so does lens-security" "$P/agent/lens" "$(resolve_stage_plugin lens-security "$P" 2>/dev/null)"

print_test_section "SF3: two stages, one plugin"
_seen=""; zb_records_seen_v _seen "$P" lens-scope lens-security
assert_eq "[SF3] each stage answers its own kinds, by its own id" \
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

print_test_section "SF11: each stage once, by a stage name"
_sf11() {   # <name> <template body after flow:> — load it; _rc, _err
    printf 'id: n\nname: N\ndefaults:\n  strategy: fanout\nflow:\n%s\n' "$2" > "$T/n-$1.yaml"
    _TPL_STAGES=(); _TPL_CYCLES=(); _rc=0
    ( load_template "$T/n-$1.yaml" >/dev/null 2>"$T/n-$1.err" ) || _rc=$?
    _err="$(cat "$T/n-$1.err")"
}
export SF11_DIR="$T"
_sf11 bad $'  - lenses\nlenses:\n  type: map\n  elements:\n    - lens-scope\n    - x[$(touch $SF11_DIR/ran)]'
assert_eq "[SF11] a map member that is no stage name is refused" "1" "$_rc"
assert_eq "[SF11] ...and nothing in it runs" "no" "$([[ -e "$T/ran" ]] && echo yes || echo no)"
assert_contains "[SF11] ...named" "$_err" "is not a stage name"
_sf11 twice $'  - lens-scope\n  - lenses\nlenses:\n  type: map\n  elements:\n    - lens-scope\n    - lens-sre'
assert_eq "[SF11] a stage in the flow and a map is refused" "1" "$_rc"
assert_contains "[SF11] ...named" "$_err" "stage 'lens-scope' is listed more than once"
_sf11 twomaps $'  - m1\n  - m2\nm1:\n  type: map\n  elements:\n    - lens-scope\nm2:\n  type: map\n  elements:\n    - lens-scope'
assert_eq "[SF11] a stage in two maps is refused" "1" "$_rc"
_sf11 ok $'  - lens-sre\n  - lenses\nlenses:\n  type: map\n  elements:\n    - lens-scope\n    - lens-tests'
assert_eq "[SF11] each stage once loads" "0" "$_rc"

print_test_section "SF13: stages at once are a map; type: parallel is gone"
_sf11 par $'  - grp\ngrp:\n  type: parallel\n  flow:\n    - lens-scope\n    - lens-sre\nlens-scope:\nlens-sre:'
assert_eq "[SF13] a group of type: parallel is refused" "1" "$_rc"
assert_contains "[SF13] ...saying a map runs stages at once" "$_err" \
    "group 'grp' gives type: parallel, which is gone: a map runs stages at once (type: map, elements:)"
_sf11 cyc $'  - lp\nlp:\n  type: cycle\n  max_iterations: 2\n  flow:\n    - lens-sre\n    - grp\ngrp:\n  type: parallel\n  flow:\n    - lens-scope\nlens-scope:\nlens-sre:'
assert_eq "[SF13] ...inside a loop too" "1" "$_rc"
assert_contains "[SF13] ...named" "$_err" "group 'grp' gives type: parallel, which is gone"

# SF15 (ADR-021 §1): nothing in the engine reads or runs a parallel group —
# no branch on the type, no dispatch, no group settings, no member hook or event.
print_test_section "SF15: no engine code has a parallel-group path"
_sf15="$(cd "$REPO_ROOT" && grep -rnE '_TPL_PARALLEL|parallel_dispatch|parallel-orchestrator|parallel_member|[|(]parallel[)|]|parallel\.(group|member)' core scripts plugins config 2>/dev/null || true)"
assert_eq "[SF15] no engine line names a parallel group's type, dispatch, settings or events" "" "$_sf15"

print_test_section "SF12: a map's settings are its stages'"
printf 'id: s12\nname: S12\ndefaults:\n  strategy: fanout\nflow:\n  - lenses\nlenses:\n  type: map\n  timeout_s: 777\n  fail_on: [high, critical]\n  io:\n    tail_lines: 33\n  elements:\n    - lens-scope\n    - lens-sre\n' > "$T/s12.yaml"
_sf12="$( _TPL_STAGES=(); _TPL_CYCLES=(); load_template "$T/s12.yaml" >/dev/null 2>&1 || exit 1
          printf '%s|%s|%s' "$_TPL_STAGE_FAIL_ON_lens_sre" "$_TPL_STAGE_IO_TAIL_lens_sre" "$_TPL_MAP_OF_lens_scope" )"
assert_eq "[SF12] the map's fail_on and io reach its stage, which names its map (its time limit)" "high critical|33|lenses" "$_sf12"
# shellcheck source=../../scripts/lib/stage-time-limit.sh
source "$REPO_ROOT/scripts/lib/stage-time-limit.sh"
_sf12t="$( _TPL_STAGES=(); _TPL_CYCLES=(); load_template "$T/s12.yaml" >/dev/null 2>&1 || exit 1
           template_stage_time_limits_reload 2>/dev/null; template_stage_time_limit lens-sre )"
assert_eq "[SF12] …and its time limit (timeout_s) is each stage's" "777" "$_sf12t"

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
b:
d:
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
printf 'id: %s\nname: %s\nkind: tool\nversion: 0.0.1\n' p1 p1 > "$L/plugins/agent/p1/manifest.yaml"
printf 'id: %s\nname: %s\nkind: tool\nversion: 0.0.1\n' p2 p2 > "$L/plugins/agent/p2/manifest.yaml"
for _s in b c d; do printf 'id: %s\nruns: p2\n' "$_s" > "$L/config/stages/$_s.yaml"; done
_out="$(bash "$REPO_ROOT/scripts/lib/lint-stage-files.sh" "$L" 2>&1)"; _rc=$?
assert_eq "[SF7] the same repository put right passes" "0" "$_rc"
for _s in c d; do   # a map's stage, an always-run stage
    mv "$L/config/stages/$_s.yaml" "$T/$_s.yaml.out"
    _out="$(bash "$REPO_ROOT/scripts/lib/lint-stage-files.sh" "$L" 2>&1)"
    assert_contains "[SF7] ...$([[ $_s == c ]] && echo "a map's stage" || echo "an always-run stage") with no stage file is named" "$_out" "config/templates/t.yaml: stage $_s has no stage file (config/stages/$_s.yaml)"
    mv "$T/$_s.yaml.out" "$L/config/stages/$_s.yaml"
done
# What the engine checked in a manifest it checks in a stage file, read with
# the code it runs (validate_manifest): a router limit out of range.
printf 'id: b\nruns: p2\nconfig:\n  router:\n    max_turns: 9999\n' > "$L/config/stages/b.yaml"
_out="$(bash "$REPO_ROOT/scripts/lib/lint-stage-files.sh" "$L" 2>&1)"; _rc=$?
assert_eq "[SF7] a stage file a manifest's checks refuse fails" "1" "$_rc"
assert_contains "[SF7] ...named, with the check's words" "$_out" "config/stages/b.yaml: config.router.max_turns must be an integer in 0..200"
printf 'id: b\nruns: p2\n' > "$L/config/stages/b.yaml"
# A role is gone for a stage (ADR-054, ADR-027 §2): a manifest a stage runs giving one fails.
printf 'id: p2\nname: p2\nkind: tool\nversion: 0.0.1\nprovides:\n  role: builder\n' > "$L/plugins/agent/p2/manifest.yaml"
_out="$(bash "$REPO_ROOT/scripts/lib/lint-stage-files.sh" "$L" 2>&1)"
assert_contains "[SF7] a manifest a stage runs giving a role is named" "$_out" "plugins/agent/p2/manifest.yaml: gives provides.role, which is gone for a stage"
printf 'id: %s\nname: %s\nkind: tool\nversion: 0.0.1\n' p2 p2 > "$L/plugins/agent/p2/manifest.yaml"
# runs: read as the engine reads it: a value it would not take fails here too.
printf "id: b\nruns: 'p2'\n" > "$L/config/stages/b.yaml"
_out="$(bash "$REPO_ROOT/scripts/lib/lint-stage-files.sh" "$L" 2>&1)"
assert_contains "[SF7] a runs: the engine cannot read is named" "$_out" "config/stages/b.yaml: names no plugin it runs (runs:)"
printf 'id: b\nruns: p2\n' > "$L/config/stages/b.yaml"
assert_contains "[SF7] npm run lint runs it over the tree (#2615: never a test)" \
    "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "bash scripts/lib/lint-stage-files.sh"

print_test_section "SF8: a lens is its stage file's"
_sf8="$( unset ZBUILD_STAGE_FILE ZBUILD_STAGES_ROOT; export ZBUILD_CURRENT_STAGE=lens-security ZBUILD_REVIEW_LENS_ID=tests
         source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" >/dev/null 2>&1; _review_lens_id )"
assert_eq "[SF8] lens-security is the security lens, whatever ZBUILD_REVIEW_LENS_ID says" "security" "$_sf8"
# A stage named for no lens: lens-x is the security lens; with no id prefix
# it reviews nothing, and says so in its own files, not lens-security's.
_sr8="$TEST_TEMP_DIR/sf8-stages"; mkdir -p "$_sr8" "$TEST_TEMP_DIR/sf8/artifacts"
sed -e 's/^id: lens-security$/id: lens-x/' -e '/^id_prefix:/d' -e 's/lens-security/lens-x/g' "$REPO_ROOT/config/stages/lens-security.yaml" > "$_sr8/lens-x.yaml"
sed -e 's/^id: lens-security$/id: lens-y/' -e '/^  lens: /d' -e 's/lens-security/lens-y/g' "$REPO_ROOT/config/stages/lens-security.yaml" > "$_sr8/lens-y.yaml"
sed -e 's/^id: lens-security$/id: lens-z/' -e 's/^  lens: .*/  lens: nosuch/' -e 's/lens-security/lens-z/g' "$REPO_ROOT/config/stages/lens-security.yaml" > "$_sr8/lens-z.yaml"
: > "$TEST_TEMP_DIR/sf8/pipeline-state.json"
_sf8x() {   # <stage> — the stage run as the engine runs it
    ( unset ZBUILD_STAGE_FILE ZBUILD_ARTIFACT_DIR; export ZBUILD_STAGES_ROOT="$_sr8" ZBUILD_CURRENT_STAGE="$1"
      source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" >/dev/null 2>&1
      [[ "$2" == id ]] && { _review_lens_id; exit 0; }
      review_lens_run "$1" "$TEST_TEMP_DIR/sf8/pipeline-state.json" >/dev/null 2>"$TEST_TEMP_DIR/sf8/$1.err" )
}
assert_eq "[SF8] a stage whose name is no lens's is the lens its stage file names" "security" "$(_sf8x lens-x id)"
_sf8x lens-x run; _sf8x lens-y run
assert_eq "[SF8] ...and writes its own result, not the lens's" "yes|no" "$([[ -s "$TEST_TEMP_DIR/sf8/artifacts/lens-x-output.json" ]] && echo yes || echo no)|$([[ -e "$TEST_TEMP_DIR/sf8/artifacts/lens-security-output.json" ]] && echo yes || echo no)"
assert_eq "[SF8] ...and its own summary" "yes" "$([[ -s "$TEST_TEMP_DIR/sf8/artifacts/lens-x-summary.md" ]] && echo yes || echo no)"
assert_eq "[SF8] a stage that names no lens says so in its own result" "misconfigured" "$(jq -r '.outcome // empty' "$TEST_TEMP_DIR/sf8/artifacts/lens-y-output.json" 2>/dev/null)"
_sf8x lens-z run
assert_eq "[SF8] a stage whose lens has no job text reviews nothing" "misconfigured" "$(jq -r '.outcome // empty' "$TEST_TEMP_DIR/sf8/artifacts/lens-z-output.json" 2>/dev/null)"
assert_contains "[SF8] ...and its log names the job file it looked for (its reason names none)" "$(cat "$TEST_TEMP_DIR/sf8/lens-z.err" 2>/dev/null)" "lenses/nosuch.md"
assert_contains "[SF8] ...and its log names the key it read (config.lens in its stage file)" "$(cat "$TEST_TEMP_DIR/sf8/lens-y.err" 2>/dev/null)" "config.lens"

print_test_section "SF9: nothing names a map element"
_sf9=""
while IFS= read -r _f; do
    grep -qE 'ZBUILD_MAP_ELEMENT|ZBUILD_MAP_DIMENSION|ZBUILD_REVIEW_LENS_ID|template_map_element_persona' "$_f" && _sf9+="${_f#"$REPO_ROOT"/} "
done < <(find "$REPO_ROOT/core" "$REPO_ROOT/scripts" "$REPO_ROOT/plugins" -name '*.sh' -not -path '*/tests/*' | sort)
assert_eq "[SF9] no engine or plugin code reads a map element" "" "$_sf9"

print_test_section "SF14: what each stage answers (ADR-077 amended, #2737)"
# Answering a kind is owing a status on each of its records. A finding is never
# answered or seen by kind: it reaches the stages it is meant for, and its raiser (targets).
_s14="$T/sees-repo"; mkdir -p "$_s14/config/stages"; zb_test_record_rules "$_s14/config/records"
printf 'id: s\nrecords:\n  answers: [finding, change]\n' > "$_s14/config/stages/s.yaml"
_out="$(bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$_s14" 2>&1)"; _rc=$?
assert_eq "[SF14] a stage file that sees findings fails the lint" "1" "$_rc"
assert_contains "[SF14] ...named, and why" "$_out" "config/stages/s.yaml: records: lists finding, whose records are about another record: they reach the stages they are meant for, never by kind"
printf 'id: s\nrecords:\n  answers: [change]\n' > "$_s14/config/stages/s.yaml"
bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$_s14" >/dev/null 2>&1; _rc=$?
assert_eq "[SF14] ...and passes seeing change alone" "0" "$_rc"
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
for _p in intake:issue-text design:requirement \
          test-author:design-part,requirement build:design-part,test test:test,change \
          issue-acceptance:requirement,change lens-scope:requirement,design-part,test,change \
          lens-correctness:change,test lens-performance:change,test lens-red-team:change,test \
          lens-rules:change,test lens-security:change,test lens-sre:change,test lens-tests:change,test; do
    _se=""; zb_manifest_records_v _se "$REPO_ROOT/config/stages/${_p%%:*}.yaml" answers
    assert_eq "[SF14] ${_p%%:*}'s answers list is as decided" "${_p#*:}" "${_se// /,}"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
