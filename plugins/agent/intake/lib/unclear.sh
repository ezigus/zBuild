#!/usr/bin/env bash
# plugins/agent/intake/lib/unclear.sh — what intake finds unclear in the issue
# (#2571, ADR-070 §1, ADR-069 §12): a question finding in intake's records
# (#2678), which its calls write in the reply form (reply.sh) and its check
# closes. Intake's result carries the open questions (data.unclear) and those
# its check closed this try (data.unclear_dropped), read from its records.
#
# Sourced library (by requirements.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_UNCLEAR_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_UNCLEAR_LOADED=1
# The shared question rule, its quote check and the questions for a result
# (zb_question_record_rules_v, _zb_unclear_words_hold, zb_unclear_from_records_v).
# shellcheck source=../../../../scripts/lib/unclear.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"
