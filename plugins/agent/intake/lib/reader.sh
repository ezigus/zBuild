#!/usr/bin/env bash
# plugins/agent/intake/lib/reader.sh — intake's requirements, limits and issue texts, read by their fields: intake's
# reader, declared in its manifest and handed by the engine to every stage
# (zb_reader_load; decided with the user 2026-12-07). Every other stage reads
# these records through it, never a copy of its own.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_INTAKE_READER_LOADED:-}" ]] && return 0
_ZB_INTAKE_READER_LOADED=1
# shellcheck source=../../../../scripts/lib/record-jq.sh
declare -p ZB_REC_JQ >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-jq.sh"

# Which records of each kind are which, as jq definitions another stage puts in
# its own program (no process of its own), named by kind (a stage names no
# other stage, ADR-055 §1): rq a requirement (a limit too), rq_open one still
# to be met (open, or to be judged again), rq_listed one of those that is not a
# limit; it_current the issue text in force; it_about($q), of a list of
# records, the id of the current issue text whose latest words or parts hold
# $q (spaces aside), else the first current one: what a question quoting $q is about
# (audit A2: a finding is about one record).
# shellcheck disable=SC2034  # read by other stages, after zb_reader_load
ZB_REQUIREMENT_JQ='def rq: .kind == "requirement";
def rq_open: rq and (.state == "open" or .state == "rejudge");
def rq_listed: rq_open and .fields.limit != true;
'
# shellcheck disable=SC2034  # read by other stages, after zb_reader_load
ZB_ISSUE_TEXT_JQ='def it_current: .kind == "issue-text" and .state == "current";
def it_about($q): ($q | tostring | gsub("\\s+"; " ")) as $w | [.[]? | objects | select(it_current)] as $c
  | (([$c[] | select(((([.history[]? | .text // empty] | last) // .text | tostring) + " " + ((.fields.parts // []) | map(tostring) | join(" ")))
        | gsub("\\s+"; " ") | contains($w))][0]) // $c[0]) | .id;
'

# acceptance_requirements_list <intake-records.json>  (#2306, ADR-070 §4; #2678)
# The issue's requirements as every stage is shown them: one `- <id>: <text>`
# line each, in order — intake's requirement records not removed, each in its
# latest words (a move may carry new ones). Empty when
# the file is absent or unreadable (a goal run).
acceptance_requirements_list() {
    local f="${1:-}"
    [[ -n "$f" && -s "$f" ]] || return 0
    # #2550 (ADR-070 §1): a limit is not a requirement — acceptance_limits_list.
    jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'.records[]? | select(.kind == "requirement" and .state != "removed" and .fields.limit != true) | "- \(.id): \(rec_words)"' "$f" 2>/dev/null || true
}

# acceptance_limits_list <intake-records.json>  (#2550, ADR-070 §1; #2678)
# What the change must not do, as intake listed it: one `- <id>: <Do not …>`
# line each. Empty when there is none.
acceptance_limits_list() {
    local f="${1:-}"
    [[ -n "$f" && -s "$f" ]] || return 0
    jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'.records[]? | select(.kind == "requirement" and .state != "removed" and .fields.limit == true) | "- \(.id): \(rec_words)"' "$f" 2>/dev/null || true
}

# acceptance_terms_v <var> <intake result> — the issue's ## Terms, word for word (#2555, ADR-070; #2678: in intake's result, data.terms); no fork without them.
acceptance_terms_v() {
    local -n _atv="$1"; local _atc=""; _atv=""; [[ -n "${2:-}" && -s "$2" ]] || return 0
    IFS= read -r -d '' _atc < "$2" || true; [[ "$_atc" == *'"terms"'* ]] && _atv="$(jq -r '.data.terms // empty' "$2" 2>/dev/null)"; return 0; }

# shellcheck source=../../../../scripts/lib/earlier-output.sh
declare -F earlier_outputs_with_json >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/earlier-output.sh"
# earlier_requirements_pair_v <records-var> <issue-var> [dir...] — in one look,
# the requirement records and the result carrying the issue text (#2678). A
# result that says its pass wrote no list (data.no_requirements, a goal run)
# leaves no list, though an earlier run's records stay (ADR-077 §5).
earlier_requirements_pair_v() {
    local -n _erp_r="$1" _erp_i="$2"; shift 2; local _f _c _rf="" _none=""
    _erp_r=""; _erp_i=""
    while IFS= read -r _f; do
        [[ -n "$_f" ]] || continue; _c=""; IFS= read -r -d '' _c < "$_f" || true
        if [[ "$_c" == *'"records":'* ]]; then [[ -n "$_rf" ]] || _rf="$_f"
        elif [[ -z "$_erp_i" ]]; then _erp_i="$_f"; [[ "$_c" == *'"no_requirements":true'* ]] && _none=1; fi
    done <<< "$(earlier_outputs_with_json '((.schema == 2) and ((.records // []) | any(.kind == "requirement"))) or ((.data.issue_text | type) == "string" and (.data.issue_text | length) > 0)' "$@")"
    [[ -n "$_none" ]] || _erp_r="$_rf"
    return 0
}
# The issue's requirements: the records file (intake's), unless this run's pass wrote none.
earlier_requirements() { local _r="" _i=""; earlier_requirements_pair_v _r _i "$@"; [[ -n "$_r" ]] || return 1; printf '%s\n' "$_r"; }

# Intake's results, found for other stages (results: provides [scope-manifest,
# issue]; decided with the user 2026-12-07).
# The scope manifest: lines of "+ <dir>/".
earlier_scope_manifest() { earlier_output_with_text '^\+ .*/$' "$@"; }
# The issue text, as written: the result that carries it (data.issue_text). An
# empty one is no issue text.
earlier_issue_text() {
    local f; f="$(earlier_issue_file "$@")" || return 1
    earlier_issue_text_in "$f"
}
# The issue text in a file earlier_issue_file found.
earlier_issue_text_in() { [[ -n "${1:-}" && -r "$1" ]] || return 1; jq -r '.data.issue_text' "$1" 2>/dev/null; }
# The file that holds the issue text (.data.issue_text): a lens is pointed at it
# when the issue is too long to show whole (#2584).
earlier_issue_file() { earlier_output_with_json '(.data.issue_text | type) == "string" and (.data.issue_text | length) > 0' "$@"; }
