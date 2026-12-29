#!/usr/bin/env bash
# plugins/agent/build/lib/reader.sh — build's change records, read by their fields: build's
# reader, declared in its manifest and handed by the engine to every stage
# (zb_reader_load; decided with the user 2026-12-07). Every other stage reads
# these records through it, never a copy of its own.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_BUILD_READER_LOADED:-}" ]] && return 0
_ZB_BUILD_READER_LOADED=1
# shellcheck source=../../../../scripts/lib/record-jq.sh
declare -p ZB_REC_JQ >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-jq.sh"

# Which of build's records are which, as jq definitions another stage puts in
# its own program (no process of its own), named by kind (ADR-067 §1): ch a change;
# ch_files the files it changed: those it lists, and the file its quote names
# (its work on a design step keeps the file it changed in its quote).
# shellcheck disable=SC2034  # read by other stages, after zb_reader_load
ZB_CHANGE_JQ="$ZB_REC_SAID_JQ"'def ch: .kind == "change";
def ch_files: (.fields.files // []) + [rec_quote | rec_qplain | split(" | ")[0] | strings | select(. != "")];
'

# shellcheck source=../../../../scripts/lib/earlier-output.sh
declare -F earlier_output_with_text >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/earlier-output.sh"

# Build's results, found for other stages (results: provides [change-patch]).
# The change as a patch: a unified diff.
earlier_change_patch() { earlier_output_with_text '^diff --git ' "$@"; }
