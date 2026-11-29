#!/usr/bin/env bash
# tests/unit/deliver-template-test.sh — the deliver template: only the stages a
# delivery run needs (#2652; ADR-057, ADR-068 §3).
#
# DT1 [change] its flow is hydrate, then pr
# DT2 [change] pr requires hydrate by name: `all` would hold no stage, since
#              hydrate is not blocking, and pr would refuse
# DT3 [change] it frees what it held (release); it has no persist stage (the
#              runner pushes the state after each stage, as every run does)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the deliver template runs only hydrate and pr (#2652)"
setup_test_env "deliver-template"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"

T="$REPO_ROOT/config/templates/deliver.yaml"
( load_template "$T" >/dev/null 2>&1; echo "rc=$?"
  printf 'stages=%s\n' "${_TPL_STAGES[*]:-}"
  printf 'requires=%s\n' "${_TPL_STAGE_REQUIRES_pr:-}"
  printf 'always=%s\n' "${_TPL_ALWAYS_RUN[*]:-}" ) > "$TEST_TEMP_DIR/dt" 2>&1
_v() { sed -n "s/^$1=//p" "$TEST_TEMP_DIR/dt"; }

print_test_section "DT1–DT3"
assert_eq "[DT1] the template loads" "0" "$(_v rc)"
assert_eq "[DT1] its flow is hydrate, then pr" "hydrate pr" "$(_v stages)"
assert_eq "[DT2] pr requires hydrate by name" "hydrate" "$(_v requires)"
assert_contains "[DT3] release frees what the run held" " $(_v always) " " release "
if [[ " $(_v always) " == *" persist "* ]]; then assert_fail "[DT3] ...and has no persist stage" "always_run has persist"; else assert_pass "[DT3] ...and has no persist stage"; fi

cleanup_test_env
print_test_results
