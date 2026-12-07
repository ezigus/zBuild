#!/usr/bin/env bash
# tests/lib/design-records-fixture.sh — design's records as a later stage finds
# them (#2678): made by design's own reply path — a reply in the record form,
# taken by the shared take and held to design's rules — never by hand.
#
#   zb_test_design <artifact_dir> [reply] — <artifact_dir>/design-records.json
#       from the reply (or stdin), added to what the file holds; prints its
#       path. rc 1, saying why on stderr, when design's take refuses it.
#
# A reply is design's record form, one block a record:
#   DSFLAG: proposed — the --flag option is read and kept
#   type: spec
#   tag: code
#   requirements: RQFLAG-1
#   parts: When: the CLI is run with --flag 7
#   parts: Then: the value 7 is kept
#
# Sourced by tests: no set -euo pipefail.

[[ -n "${_ZB_TEST_DESIGN_FIXTURE_LOADED:-}" ]] && return 0
_ZB_TEST_DESIGN_FIXTURE_LOADED=1

zb_test_design() {
    local dir="$1" reply root
    if [[ $# -ge 2 ]]; then reply="$2"; else reply="$(cat)"; fi
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    mkdir -p "$dir"
    ( export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-fixture}" ZBUILD_STAGE_TRY="${ZBUILD_STAGE_TRY:-1}"
      source "$root/scripts/lib/record-reply.sh" >/dev/null 2>&1 || exit 1
      source "$root/scripts/lib/unclear.sh" >/dev/null 2>&1 || exit 1
      source "$root/plugins/agent/design/lib/records.sh" >/dev/null 2>&1 || exit 1
      _DCK_ID_PREFIX=DS _DESIGN_RECF="$dir/design-records.json" _DESIGN_ISSUE="${ZB_TEST_ISSUE:-}"
      _zt_ids=""
      [[ -s "$_DESIGN_RECF" ]] && _zt_ids="$(jq -r '[.records[] | select(.state != "removed" and .state != "closed") | .id] | join(" ")' "$_DESIGN_RECF")"
      _zt_m="$(zb_rec_message engine design "$_zt_ids" "" "$_DESIGN_RECF")" || exit 1
      _ZT_REPLY="$reply"; _zt_ask() { printf '%s\n' "$_ZT_REPLY"; }
      zb_rec_reply_take "$_DESIGN_RECF" "$_zt_m" "$(_design_stage_json)" _zt_ask p _design_hold > /dev/null \
          || { printf 'zb_test_design: design refused the reply: %s\n' "${_ZB_REC_TAKE_WHY:-}" >&2; exit 1; } ) || return 1
    [[ -s "$dir/design-records.json" ]] || return 1
    printf '%s\n' "$dir/design-records.json"
}
