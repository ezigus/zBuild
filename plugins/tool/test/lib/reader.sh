#!/usr/bin/env bash
# plugins/tool/test/lib/reader.sh — test's results, found for other stages: its
# reader, declared in its manifest (results: provides, reader) and handed on by
# the engine by name (zb_reader_load <name>; decided with the user
# 2026-12-07). Every other stage finds these results through it.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_TEST_RESULTS_READER_LOADED:-}" ]] && return 0
_ZB_TEST_RESULTS_READER_LOADED=1
# shellcheck source=../../../../scripts/lib/earlier-output.sh
declare -F earlier_output_with_text >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/earlier-output.sh"

# A test run's per-file timing: lines of "file <ms> <path>".
earlier_test_timing() { earlier_output_with_text '^file [0-9]+ ' "$@"; }
# A test run's result: JSON with the run's exit code.
earlier_test_run() { earlier_output_with_json '(.data // {}) | has("exit_code") and has("passed")' "$@"; }
# A test run's report: the markdown a test run writes about itself.
earlier_test_report() { earlier_output_with_text '^# Test stage summary$' "$@"; }
# A test run's lint, coverage and mutation results: its result JSON with each.
earlier_test_lint() { earlier_output_with_json '(.data.lint // .lint) != null' "$@"; }
earlier_test_coverage() { earlier_output_with_json '(.data.coverage // .coverage) != null' "$@"; }
earlier_test_mutation() { earlier_output_with_json '(.data.mutation // .mutation) != null' "$@"; }
