#!/usr/bin/env bash
# plugins/agent/review-lens/lib/reader.sh — review-lens's results, found for other stages: its
# reader, declared in its manifest (results: provides, reader) and handed on by
# the engine by name (zb_reader_load <name>; decided with the user
# 2026-12-07). Every other stage finds these results through it.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_REVIEW_LENS_RESULTS_READER_LOADED:-}" ]] && return 0
_ZB_REVIEW_LENS_RESULTS_READER_LOADED=1
# shellcheck source=../../../../scripts/lib/earlier-output.sh
declare -F earlier_output_with_text >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/earlier-output.sh"

# Every review lens's records: the records files its lenses write, each under
# the lens's own name (by: review-lens-<lens>, #2679 R2), one path a line.
earlier_review_findings() {
    earlier_outputs_with_json '(.schema == 2) and ((.by // "") | startswith("review-lens-")) and ((.records // []) | type == "array")' "$@"
}
