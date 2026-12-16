#!/usr/bin/env bash
# tests/unit/dispatched-stage-plugins-v2-test.sh — #1850 (ADR-054 §5): every
# stage a shipped template dispatches writes a stage result its engine reads.
#
# The rule is derived from the tree, not from a list of names. A stage's
# outputs are in its stage file, config/stages/<stage>.yaml, and the code it
# runs is the plugin its runs: names (ADR-078):
#
#   * A stage file that declares a `primary: true` output writes a stage
#     result, so the plugin it runs must declare a `provides.result_contract`
#     the engine reads (the loader refuses it otherwise — v1-retired-test.sh R1;
#     this checks the shipped tree).
#   * Personas (data), the orch-/memory-/cache- backends and helper executors
#     have no stage file: the engine calls them itself, and no template may
#     dispatch one as a stage — which is what G2 checks.
#
# G1 [guard] every shipped stage with a primary output runs a plugin declaring
#            a result contract the engine reads (2 or 3, #2366)
# G2 [guard] every stage a shipped template names (in a flow, always_run or a
#            map's elements) has a stage file with a primary output
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/contract/version.sh
source "$REPO_ROOT/core/contract/version.sh"

print_test_header "every dispatched stage writes result contract v2 (#1850, ADR-078)"

# The words a template's lists name, and the sections that are groups (a
# section with a type: is a loop or map, not a stage).
_dispatch_words="" _groups=" "
for _tpl in "$REPO_ROOT"/config/templates/*.yaml; do
    _in_list=0 _sec=""
    while IFS= read -r _line; do
        [[ "$_line" =~ ^([A-Za-z0-9_-]+):[[:space:]]*$ ]] && _sec="${BASH_REMATCH[1]}"
        [[ -n "$_sec" && "$_line" =~ ^[[:space:]]+type:[[:space:]]*[a-z] ]] && _groups+="$_sec "
        if [[ "$_line" =~ ^[[:space:]]*(flow|always_run|elements):[[:space:]]*$ ]]; then
            _in_list=1; continue
        fi
        if [[ "$_line" =~ ^[[:space:]]+-[[:space:]]+([A-Za-z0-9_-]+)[[:space:]]*$ ]]; then
            [[ $_in_list -eq 1 ]] && _dispatch_words+=" ${BASH_REMATCH[1]}"
            continue
        fi
        # Any other key ends the list; blank and comment lines do not.
        [[ "$_line" =~ ^[[:space:]]*(#|$) ]] || _in_list=0
    done < "$_tpl"
done

_bad_contract="" _no_result="" _n_stage=0 _n_named=0
_primary_of() {   # <stage file> — 1 when it declares a primary output
    local _l
    while IFS= read -r _l; do [[ "$_l" =~ ^[[:space:]]+primary:[[:space:]]*true ]] && { echo 1; return; }; done < "$1"
    echo 0
}
for _sf in "$REPO_ROOT"/config/stages/*.yaml; do
    [[ "$(_primary_of "$_sf")" == 1 ]] || continue
    _n_stage=$((_n_stage + 1))
    _runs="" _contract=""
    while IFS= read -r _line; do [[ "$_line" =~ ^runs:[[:space:]]*([A-Za-z0-9_-]+) ]] && _runs="${BASH_REMATCH[1]}"; done < "$_sf"
    for _m in "$REPO_ROOT"/plugins/*/"$_runs"/manifest.yaml; do
        [[ -f "$_m" ]] || continue
        while IFS= read -r _line; do
            [[ "$_line" =~ ^[[:space:]]+result_contract:[[:space:]]*([0-9]+) ]] && _contract="${BASH_REMATCH[1]}"
        done < "$_m"
    done
    contract_version_supported "${_contract:-}" \
        || _bad_contract+="${_sf##*/}(runs $_runs, result_contract=${_contract:-none}) "
done
for _w in $_dispatch_words; do
    [[ "$_groups" == *" $_w "* ]] && continue
    _n_named=$((_n_named + 1))
    _sf="$REPO_ROOT/config/stages/$_w.yaml"
    [[ -f "$_sf" && "$(_primary_of "$_sf")" == 1 ]] || _no_result+="$_w "
done

if [[ "$_n_stage" -ge 20 && "$_n_named" -ge 10 ]]; then
    assert_pass "[setup] the scan saw $_n_stage stages with a stage result and $_n_named names the templates dispatch"
else
    assert_fail "[setup] the scan saw stages and the names templates dispatch" \
        "stages=$_n_stage named=$_n_named"
fi
assert_eq "[G1] every stage with a primary output runs a plugin declaring a result contract the engine reads" "" "$_bad_contract"
assert_eq "[G2] every stage a template dispatches has a stage file with a stage result" "" "$_no_result"

print_test_results
