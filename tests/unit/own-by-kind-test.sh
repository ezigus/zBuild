#!/usr/bin/env bash
# tests/unit/own-by-kind-test.sh — a finding belongs to the stage that makes the
# kind it names; no stage's rule holds another kind's standard (#2855, ADR-068 §4).
#
# OK1 the answer rule every stage is shown says a finding of your kind is
#     yours, and never writes in the issue's requirements
# (OK2: design's prompt makes no claim that tests cannot change later —
#  design-judged-rules-test.sh; OK3: the trace rule, and so build's prompt,
#  says a test that asks for more than it was given is a change to the test —
#  trace-rule-test.sh)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"

print_test_header "a finding belongs to the stage that makes its kind (#2855)"
setup_test_env "own-by-kind"

_a=""; zb_record_answer_form_v _a "change finding"
assert_contains "[#2855/OK1] a finding whose change is of your kind is yours" "$_a" "A finding whose change is of your kind is yours"
assert_eq "[#2855/OK1] ...and the rule never writes in the issue's requirements" "no" "$([[ "$_a" == *"this issue's requirements"* ]] && echo yes || echo no)"

print_test_results
