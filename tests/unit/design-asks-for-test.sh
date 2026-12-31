#!/usr/bin/env bash
# tests/unit/design-asks-for-test.sh — whether a design names a changed file
# (#2575, ADR-069). "Named" is generous: a file the design names anywhere is
# asked for. Only a file it names nowhere is taken out, so a wrong "not asked"
# never deletes real work.
#
# Second review on #2575 (probes d1.md, cov.sh): a partial path, a path in a
# step's description, a markdown link and a shared basename were each read as
# "nothing asks for this", which would tell build to revert asked-for work.
#
# D1 [code]  named in a step's areas: the step's id is given — as a full
#            path, a path suffix on `/` boundaries (build/lib/prompt.sh), in
#            backticks, as file:func, in a markdown link target (#2678: design's
#            step records, each by its id)
# D2 [code]  named in a step's words (not its areas): still the step's
# D3 [code]  a bare basename names every changed file of that name
# D4 [code]  named only outside the steps — a SPEC's words (also a [no-code]
#            SPEC), the wiring, a decision — is named, with no step
# D5 [code]  named nowhere, or by a function name alone, is not named
# D6 [code]  *, ** and *.sh name nothing; config/*.txt names config/a.txt
# D7 [code]  a design with no step records has no steps (the caller keeps the
#            old rule)
# D8 [code]  the named set must be an associative array; anything else is
#            refused and left as it was
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../plugins/agent/design/lib/reader.sh
source "$REPO_ROOT/plugins/agent/design/lib/reader.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "whether a design names a file (#2575)"
setup_test_env "design-asks-for"

_S=""; _step() { _S+="DSSTEP: proposed — $1"$'\n'"type: step"$'\n'"areas: $2"$'\n'"serves: DSXXXX-1"$'\n'"work: the change — serves DSXXXX-1"$'\n\n'; }
_step "Add the record reader" "scripts/lib/stage-notes-version.sh, scripts/lib/wrapped.sh"
_step "Wire it into the block" "the Previous-work block (stage-previous-work.sh:_stage_block_previous_work)"
_step "Teach build" "build/lib/prompt.sh"
_step "Register events" '`plugins/tool/test/manifest.yaml`, acceptance_gate_run()'
_step "Update core/router/route.sh and the docs" "engine"
_step "Change [the guard](core/pipeline/guard.sh)" "[the guard](core/pipeline/guard.sh)"
_step "Lists" "config/*.txt"
_step "Tidy" "e.sh"
_step "Everything" "*, **, *.sh"
D="$(zb_test_design "$TEST_TEMP_DIR/d" "DSXXXX: proposed — When a stage is prompted, Then its notes are marked
type: spec
tag: code
requirements: RQXXXX-1

DSXXXX: proposed — refactor of scripts/lib/digest.sh, no behaviour change
type: spec
tag: no-code
requirements: RQXXXX-1

${_S}DSWIRE: proposed — the wired file
type: wiring
files: scripts/lib/wired.sh

DSDECI: proposed — We also touch docs/notes.txt along the way.
type: decision")"
declare -a STEPS=(); declare -A WORDS=()
zb_design_named_v STEPS WORDS "$D"
_n() { local v; zb_design_names_v v "$1" STEPS WORDS; printf '%s' "$v"; }

print_test_section "D1/D2: named by a step"
assert_eq "[D1] a full path in the areas" "step:DSSTEP-1" "$(_n scripts/lib/stage-notes-version.sh)"
assert_eq "[D1] ...on a wrapped line" "step:DSSTEP-1" "$(_n scripts/lib/wrapped.sh)"
assert_eq "[D1] a path suffix, as file:func" "step:DSSTEP-2" "$(_n scripts/lib/stage-previous-work.sh)"
assert_eq "[D1] a path suffix on / boundaries" "step:DSSTEP-3" "$(_n plugins/agent/build/lib/prompt.sh)"
assert_eq "[D1] ...and not a longer name that only ends the same" "" "$(_n plugins/agent/build/lib/myprompt.sh)"
assert_eq "[D1] in backticks" "step:DSSTEP-4" "$(_n plugins/tool/test/manifest.yaml)"
assert_eq "[D1] a markdown link target" "step:DSSTEP-6" "$(_n core/pipeline/guard.sh)"
assert_eq "[D2] a path in a step's description" "step:DSSTEP-5" "$(_n core/router/route.sh)"

print_test_section "D3: a bare basename"
assert_eq "[D3] names one changed file of that name" "step:DSSTEP-8" "$(_n scripts/lib/e.sh)"
assert_eq "[D3] ...and another of the same name" "step:DSSTEP-8" "$(_n other/e.sh)"

print_test_section "D4: named outside the steps"
assert_eq "[D4] a [no-code] SPEC's words" "named" "$(_n scripts/lib/digest.sh)"
assert_eq "[D4] the wiring" "named" "$(_n scripts/lib/wired.sh)"
assert_eq "[D4] a decision's words" "named" "$(_n docs/notes.txt)"

print_test_section "D5: named nowhere"
assert_eq "[D5] a file the design does not name" "" "$(_n plugins/tool/test/lib/acceptance-check.sh)"
assert_eq "[D5] ...even when one of its functions is named (acceptance_gate_run())" "" \
    "$(_n plugins/tool/test/lib/acceptance-gate.sh)"

print_test_section "D6: patterns"
assert_eq "[D6] *, ** and *.sh name nothing" "" "$(_n other/x.sh)"
assert_eq "[D6] config/*.txt names config/a.txt" "step:DSSTEP-7" "$(_n config/a.txt)"

print_test_section "D7: no step records"
D7="$(zb_test_design "$TEST_TEMP_DIR/d7" $'DSXXXX: proposed — x\ntype: spec\ntag: code\nrequirements: RQXXXX-1')"
declare -a S7=(); declare -A W7=()
zb_design_named_v S7 W7 "$D7"
assert_eq "[D7] no steps are read" "0" "$_ZB_DESIGN_STEP_COUNT"

print_test_section "D8: the named set's type"
declare -a NOTASSOC=(keep)
rc=0; zb_design_named_v STEPS NOTASSOC "$D" || rc=$?
assert_eq "[D8] an indexed array is refused" "2" "$rc"
assert_eq "[D8] ...and left as it was" "keep" "${NOTASSOC[0]}"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
