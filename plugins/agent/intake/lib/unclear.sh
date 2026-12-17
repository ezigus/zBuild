#!/usr/bin/env bash
# plugins/agent/intake/lib/unclear.sh — what intake finds unclear in the issue
# (#2571, ADR-070 §1, ADR-069 §12): a question finding in intake's records
# (#2678), which its calls write in the reply form (reply.sh) and its check
# closes. They stay in its records: every report reads them there (#2680: no
# copy in its result).
#
# Sourced library (by requirements.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_UNCLEAR_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_UNCLEAR_LOADED=1
# The shared question rule, its quote check and its questions from its records
# (zb_question_record_rules_v, _zb_unclear_words_hold, zb_unclear_from_records_v).
# shellcheck source=../../../../scripts/lib/unclear.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"
