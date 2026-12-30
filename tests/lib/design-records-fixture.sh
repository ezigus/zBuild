#!/usr/bin/env bash
# tests/lib/design-records-fixture.sh — design's records as a later stage finds
# them (#2678): made by design's own reply path — a reply in the record form,
# taken by the shared take and held to design's rules — never by hand.
#
#   zb_test_design <artifact_dir> [reply] — <artifact_dir>/design-output.json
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
#       Design runs before any test is written: the ids the repository's tests
#       tag are counted as taken (#2550) only in the repository
#       ZB_TEST_DESIGN_REPO names.
#
#   zb_test_design_specs <artifact_dir> <CODE|tag|words[|evidence]>… — the
#       same, for a design of SPECs alone: each spec one record DS<CODE> (its
#       requirement RQ<CODE>-1; a code or done SPEC with a When and a Then),
#       then a wiring record of none. A code given twice is DS<CODE>-1, -2 …
#
# Sourced by tests: no set -euo pipefail.

[[ -n "${_ZB_TEST_DESIGN_FIXTURE_LOADED:-}" ]] && return 0
_ZB_TEST_DESIGN_FIXTURE_LOADED=1

zb_test_design() {
    local dir="$1" reply root
    if [[ $# -ge 2 ]]; then reply="$2"; else reply="$(cat)"; fi
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    mkdir -p "$dir"
    ( unset ZBUILD_STAGE_FILE; export ZBUILD_CURRENT_STAGE=design ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-fixture}" ZBUILD_STAGE_TRY="${ZBUILD_STAGE_TRY:-1}" ZBUILD_REPO_ROOT="${ZB_TEST_DESIGN_REPO:-}"
      source "$root/scripts/lib/record-reply.sh" >/dev/null 2>&1 || exit 1
      source "$root/scripts/lib/unclear.sh" >/dev/null 2>&1 || exit 1
      source "$root/plugins/agent/design/lib/records.sh" >/dev/null 2>&1 || exit 1
      _DCK_ID_PREFIX=DS _DESIGN_RECF="$dir/design-output.json" _DESIGN_ISSUE="${ZB_TEST_ISSUE:-}"
      zb_quote_where issue="${ZB_TEST_ISSUE:-}"   # as design's run sets it before its take
      # What a question is about (audit D5/F22): the issue's texts, from
      # hydrate's records beside intake's (in <dir>, or beside
      # ZB_TEST_INTAKE_RECORDS), as zb_test_requirements writes them (audit D2/D3).
      _DESIGN_TEXTSF="$dir/hydrate-output.json"
      [[ -n "${ZB_TEST_INTAKE_RECORDS:-}" ]] && _DESIGN_TEXTSF="${ZB_TEST_INTAKE_RECORDS%/*}/hydrate-output.json"
      _zt_ids=""
      [[ -s "$_DESIGN_RECF" ]] && _zt_ids="$(jq -r '[.records[]? | select(.state != "removed" and .state != "closed") | .id] | join(" ")' "$_DESIGN_RECF")"
      _zt_m="$(zb_rec_message engine design "$_zt_ids" "" "$_DESIGN_RECF")" || exit 1
      _ZT_REPLY="$reply"; _zt_ask() { printf '%s\n' "$_ZT_REPLY"; }
      zb_rec_reply_take "$_DESIGN_RECF" "$_zt_m" "$(_design_stage_json)" _zt_ask p _design_hold > /dev/null \
          || { printf 'zb_test_design: design refused the reply: %s\n' "${_ZB_REC_TAKE_WHY:-}" >&2; exit 1; }
      # A record left out (#2798) is said, as design refused that part.
      [[ -z "${_ZB_REC_TAKE_NOTES:-}" ]] || printf 'zb_test_design: design refused part of the reply: %s\n' "${_ZB_REC_TAKE_NOTES//$'\n'/; }" >&2 ) || return 1
    [[ -s "$dir/design-output.json" ]] || return 1
    printf '%s\n' "$dir/design-output.json"
}

zb_test_design_specs() {
    local dir="$1" sp code tag words ev r=""; shift
    for sp in "$@"; do
        IFS='|' read -r code tag words ev <<< "$sp"
        r+="DS$code: proposed — $words"$'\n'"type: spec"$'\n'"tag: $tag"$'\n'"requirements: RQ$code-1"
        [[ -n "$ev" ]] && r+=$'\n'"evidence: $ev"
        [[ "$tag" == "code" || "$tag" == "done" ]] && r+=$'\n'"parts: When: it runs"$'\n'"parts: Then: $words"
        r+=$'\n\n'
    done
    zb_test_design "$dir" "${r}DSWIRE: proposed — none"$'\n'"type: wiring"$'\n'"files: none"
}
