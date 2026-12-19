#!/usr/bin/env bash
# Tests: a map group's time budget in the shipped templates (ADR-021
# amendment, ADR-054 §3).
#
# Why: on #1801 and #1944 (2026-10-28) five of six review lenses were stopped
# by their 300 s per-call limit before they finished: a lens reads the change,
# the files around it and the tests, and spent its five minutes reading. Build
# and test-author get 900 s a call. And six lenses four at a time run in two
# rounds, so a longer call only helps if every round fits in the group's own
# stage limit.
#
# B0 every shipped template loads (#2782 review: a missing one was read as the
#    one loaded before it)
# B1 a review lens's model call gets at least what build's does
# B2 every map group's rounds fit in its stage limit:
#    ceil(elements / max_parallel) x per-call limit <= the stage's timeout_s
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a map group's time budget fits its members (ADR-021, ADR-054)"
setup_test_env "map-group-budget"

# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/strategies/map.sh
source "$REPO_ROOT/core/pipeline/strategies/map.sh"

for tpl_file in "$REPO_ROOT"/config/templates/*.yaml; do
    tpl="$(basename "$tpl_file" .yaml)"
    print_test_section "$tpl.yaml"
    load_template "$tpl_file" >/dev/null 2>&1; lrc=$?
    assert_eq "[B0] $tpl loads" "0" "$lrc"
    [[ "$lrc" -eq 0 ]] || continue
    # Its maps, wherever they sit: at the top or inside a loop (#2782 review:
    # only top-level maps were checked, and simple's sits in a loop).
    maps=()
    for unit in "${_TPL_DISPATCH_UNITS[@]}"; do [[ "$unit" == map:* ]] && maps+=("${unit#map:}"); done
    for c in "${_TPL_CYCLES[@]}"; do
        cv="_TPL_CYCLE_STAGES_${c//-/_}"
        for m in ${!cv//,/ }; do
            tv="_TPL_STAGE_TYPE_${m//-/_}"; [[ "${!tv:-}" == map ]] && maps+=("$m")
        done
    done
    # B1 holds for a template that runs both build and the lenses.
    if [[ " ${_TPL_STAGES[*]} " == *" build "* && " ${maps[*]} " == *" review_lenses "* ]]; then
        lens_call="$(template_stage_router_timeout review_lenses)"
        build_call="$(template_stage_router_timeout build)"
        if [[ "${lens_call:-0}" -ge "${build_call:-1}" ]]; then
            assert_pass "[B1] $tpl: a lens call ($lens_call s) gets at least build's ($build_call s)"
        else
            assert_fail "[B1] $tpl: a lens call gets at least build's" "lens ${lens_call:-unset} s < build ${build_call:-unset} s"
        fi
    fi
    for g in "${maps[@]}"; do
        gs="${g//-/_}"
        ev="_TPL_MAP_ELEMENTS_${gs}"; mv="_TPL_MAP_MAX_${gs}"
        IFS=, read -ra els <<< "${!ev:-}"
        max="$(ZBUILD_PARALLEL_JOBS=4 _strategy_map_resolve_max "${!mv:-}")"
        call="$(template_stage_router_timeout "$g")"; call="${call:-0}"
        limit="$(template_stage_time_limit "$g")"
        rounds=$(( (${#els[@]} + max - 1) / max ))
        need=$(( rounds * call ))
        if [[ "$need" -le "$limit" ]]; then
            assert_pass "[B2] $tpl: $g — $rounds round(s) x $call s fit in $limit s"
        else
            assert_fail "[B2] $tpl: $g — every round fits its stage limit" \
                "${#els[@]} members, $max at a time: $rounds round(s) x $call s = $need s > $limit s"
        fi
    done
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
