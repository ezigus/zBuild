#!/usr/bin/env bash
# plugins/agent/test-author/lib/reader.sh — test-author's test records, read by their fields: test-author's
# reader, declared in its manifest and handed by the engine to every stage
# (zb_reader_load; decided with the user 2026-12-07). Every other stage reads
# these records through it, never a copy of its own.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_TEST_AUTHOR_READER_LOADED:-}" ]] && return 0
_ZB_TEST_AUTHOR_READER_LOADED=1
# shellcheck source=../../../../scripts/lib/record-jq.sh
declare -p ZB_REC_JQ >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-jq.sh"

# Which of test-author's records are which, as jq definitions another stage
# puts in its own program (no process of its own), named by kind (ADR-055 §1): ts a test;
# ts_file the test file it is.
# shellcheck disable=SC2034  # read by other stages, after zb_reader_load
ZB_TEST_JQ='def ts: .kind == "test";
def ts_file: .fields.file // "";
'
