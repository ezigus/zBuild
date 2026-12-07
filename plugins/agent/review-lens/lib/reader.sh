#!/usr/bin/env bash
# plugins/agent/review-lens/lib/reader.sh — review-lens's results, found for other stages: its
# reader, declared in its manifest (results: provides, reader) and handed on by
# the engine by topic (zb_reader_load <topic>; decided with the user
# 2026-12-07). Every other stage finds these results through it.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_REVIEW_LENS_RESULTS_READER_LOADED:-}" ]] && return 0
_ZB_REVIEW_LENS_RESULTS_READER_LOADED=1
# shellcheck source=../../../../scripts/lib/earlier-output.sh
declare -F earlier_output_with_text >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/earlier-output.sh"

# Every review lens's result: its findings, each graded and saying whether the
# change introduced it (#2433).
earlier_review_findings() {
    earlier_outputs_with_json '(.name | type) == "string" and (.findings | type) == "array"
        and all(.findings[]; type == "object" and has("severity") and has("introduced"))' "$@"
}
