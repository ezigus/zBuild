#!/usr/bin/env bash
# tests/unit/intake-texts-test.sh — intake keeps the issue's texts as records,
# split into numbered parts, and each requirement names the parts it came from
# (#2678 R1, ADR-077 §2, ADR-070 §1; decided with the user 2026-12-06).
#
# Why: no requirement ever said where in the issue it came from, so an edit to
# the issue left every requirement standing or none; and the list never read
# the comments, where an issue is corrected (#1729), while every later stage
# read them through the goal. Each version of the body and each kept comment
# is now an issue-text record; the calls see the texts as numbered parts, each
# requirement names its parts, and one whose part changed is judged again.
#
# IT1 [change] a text is split into parts: a heading, a list item with the
#              lines that carry it on, a paragraph; a code block whole; blank
#              lines and carriage returns are no part
# IT2 [change] the issue's texts: the body (its title its first part) and each
#              comment the goal keeps (an owner's, member's or collaborator's,
#              not a bot's, not minimized, not empty), each with its id; whole
#              comments up to the cap, later ones left out and counted
# IT3 [change] the calls are shown the texts as numbered parts, the body's
#              first, each comment under its own heading
# IT4 [change] each text is an issue-text record (form, ref, parts); a text
#              unchanged keeps its record; a changed one is a new record, the
#              old one moved to superseded; a comment gone is superseded
# IT5 [change] a requirement's source names the records and parts it came
#              from, each "<issue-text id>:<part>" (a list a reply line can
#              write); one whose parts' words changed is moved (judged again),
#              though its own words did not; one whose part only moved place
#              is not, its source updated
# IT6 [change] intake's manifest creates requirements, issue texts and
#              findings (its questions), declares their types, and says that
#              findings about its records stop the run (a person rewrites the
#              issue)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"
setup_test_env "intake-texts"
# shellcheck source=../../plugins/agent/intake/lib/records.sh
source "$REPO_ROOT/plugins/agent/intake/lib/records.sh"
# shellcheck source=../../plugins/agent/intake/lib/texts.sh
source "$REPO_ROOT/plugins/agent/intake/lib/texts.sh"

# ── IT1 ──────────────────────────────────────────────────────────────────────
_body=$'## Goal\r\nAdd a flag.\r\nIt prints its value.\r\n\r\n- run from a stage\n  and say which\n- keep the log\n\n```\ncode line\n\nmore code\n```\nLast words.'
_p=""; _ireq_parts_v _p "$_body"
assert_eq "[IT1] parts: a heading, a paragraph, each list item with its carried-on lines, a code block whole, a paragraph" \
    '["## Goal","Add a flag.\nIt prints its value.","- run from a stage\n  and say which","- keep the log","```\ncode line\n\nmore code\n```","Last words."]' "$_p"
_p=""; _ireq_parts_v _p ""
assert_eq "[IT1] an empty text has no parts" "[]" "$_p"

# ── IT2 ──────────────────────────────────────────────────────────────────────
_issue="$(jq -nc --arg b "$_body" '{title: "Add a flag", body: $b, comments: [
    {id: "C1", author: {login: "ann"}, authorAssociation: "OWNER", body: "Also: print it in hex."},
    {id: "C2", author: {login: "zbuild[bot]"}, authorAssociation: "OWNER", body: "run failed"},
    {id: "C3", author: {login: "pat"}, authorAssociation: "NONE", body: "+1"},
    {id: "C4", author: {login: "ann"}, authorAssociation: "MEMBER", body: "retracted", isMinimized: true},
    {id: "C5", author: {login: "github-actions"}, authorAssociation: "MEMBER", body: "ci"},
    {id: "C6", author: {login: "bo"}, authorAssociation: "COLLABORATOR", body: ""},
    {id: "C7", author: {login: "bo"}, authorAssociation: "COLLABORATOR", body: "And keep the old name."}]}')"
_t=""; _ireq_texts_v _t "$_issue" 4000
assert_eq "[IT2] the body, its title the first part, then each kept comment with its id" \
    'body||Add a flag|7;comment|C1|Also: print it in hex.|1;comment|C7|And keep the old name.|1' \
    "$(jq -r '[.texts[] | "\(.form)|\(.ref)|\(.parts[0])|\(.parts | length)"] | join(";")' <<< "$_t")"
assert_eq "[IT2] none left out" "0" "$(jq -r '.left_out' <<< "$_t")"
_t2=""; _ireq_texts_v _t2 "$_issue" 30
assert_eq "[IT2] whole comments up to the cap; a later one left out and counted" "1|1" \
    "$(jq -r '"\([.texts[] | select(.form == "comment")] | length)|\(.left_out)"' <<< "$_t2")"

# ── IT3 ──────────────────────────────────────────────────────────────────────
_s=""; _ireq_texts_shown_v _s "$_t"
assert_eq "[IT3] numbered parts: the body's first, each comment under its heading" \
    $'ISSUE BODY:\n[P1] TITLE: Add a flag\n[P2] ## Goal\n[P3] Add a flag.\nIt prints its value.\n[P4] - run from a stage\n  and say which\n[P5] - keep the log\n[P6] ```\ncode line\n\nmore code\n```\n[P7] Last words.\n\nCOMMENT 1:\n[P8] Also: print it in hex.\n\nCOMMENT 2:\n[P9] And keep the old name.' "$_s"

# ── IT4 / IT5 ────────────────────────────────────────────────────────────────
F="$TEST_TEMP_DIR/intake-records.json"
_list='{"requirements":[{"id":"RQFLAG-1","text":"Add a flag","from":["P3"]},{"id":"RQHEXP-1","text":"Print it in hex","from":["P8"]},{"id":"RQKEEP-1","text":"Do not drop the log","limit":true,"from":["P5"]}],"removed":[]}'
_rc=0; _ireq_records_write "$F" "$_list" "$_t" || _rc=$?
assert_eq "[IT4] the write succeeds; the file is sound" "0|0" "$_rc|$(zb_rec_check "$F" >/dev/null 2>&1; echo $?)"
assert_eq "[IT4] each text an issue-text record: the body, each comment by its ref, its parts" \
    "RQTEXT-1 current body  7|RQNOTE-1 current comment C1 1|RQNOTE-2 current comment C7 1" \
    "$(jq -r '[.records[] | select(.kind == "issue-text") | "\(.id) \(.state) \(.fields.form) \(.fields.ref // "") \(.fields.parts | length)"] | join("|")' "$F")"
assert_eq "[IT5] a requirement's source: the record and part it came from" \
    'RQFLAG-1 RQTEXT-1:3|RQHEXP-1 RQNOTE-1:1|RQKEEP-1 RQTEXT-1:5' \
    "$(jq -r '[.records[] | select(.kind == "requirement") | "\(.id) \(.fields.source | join(","))"] | join("|")' "$F")"

# The body edited: a paragraph added before the list (every later part moves
# place), and the list's first item reworded. The comment C1 edited, C7 gone.
_body2=$'## Goal\nAdd a flag.\nIt prints its value.\n\nA new paragraph.\n\n- run from a stage, any stage\n- keep the log'
_issue2="$(jq -nc --arg b "$_body2" '{title: "Add a flag", body: $b, comments: [{id: "C1", author: {login: "ann"}, authorAssociation: "OWNER", body: "Also: print it in hex, upper case."}]}')"
_t3=""; _ireq_texts_v _t3 "$_issue2" 4000
_list2='{"requirements":[{"id":"RQFLAG-1","text":"Add a flag","from":["P3"]},{"id":"RQHEXP-1","text":"Print it in hex","from":["P7"]},{"id":"RQKEEP-1","text":"Do not drop the log","limit":true,"from":["P6"]},{"id":"RQRUNS-1","text":"Runs from any stage","from":["P5"]}],"removed":[]}'
_rc=0; _ireq_records_write "$F" "$_list2" "$_t3" || _rc=$?
assert_eq "[IT4] the changed body and comment are new records; the old ones and the comment gone superseded" \
    "RQTEXT-1 superseded|RQNOTE-1 superseded|RQNOTE-2 superseded|RQTEXT-2 current|RQNOTE-3 current" \
    "$(jq -r '[.records[] | select(.kind == "issue-text") | "\(.id) \(.state)"] | join("|")' "$F")"
assert_eq "[IT5] its part's words changed (the comment): moved, though its own words did not" "rejudge" \
    "$(jq -r '.records[] | select(.id == "RQHEXP-1") | .state' "$F")"
assert_eq "[IT5] its part only moved place: not moved, its source the new record and part" "open|RQTEXT-2:3|open|RQTEXT-2:6" \
    "$(jq -r '[.records[] | select(.id == "RQFLAG-1" or .id == "RQKEEP-1") | "\(.state)|\(.fields.source | join(","))"] | join("|")' "$F")"
_rc=0; _ireq_records_write "$F" "$_list2" "$_t3" || _rc=$?
assert_eq "[IT4] written again unchanged: no new text record, nothing moved" "0|5|rejudge" \
    "$_rc|$(jq '[.records[] | select(.kind == "issue-text")] | length' "$F")|$(jq -r '.records[] | select(.id == "RQHEXP-1") | .state' "$F")"

# ── IT6 ──────────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
_M="$REPO_ROOT/plugins/agent/intake/manifest.yaml"; _cr=""; zb_manifest_records_v _cr "$_M" creates
declare -A _dv=(); zb_manifest_records_decl_v _dv "$_M"
assert_eq "[IT6] intake creates requirements, issue texts and findings" "requirement issue-text finding" "$_cr"
assert_eq "[IT6] ...declares a body and a comment, and a question" "yes|yes|yes" \
    "$([[ -n "${_dv[type.issue-text.body.description]:-}" ]] && echo yes)|$([[ -n "${_dv[type.issue-text.comment.description]:-}" ]] && echo yes)|$([[ -n "${_dv[type.finding.question.description]:-}" ]] && echo yes)"
assert_eq "[IT6] ...and findings about its records stop the run" "yes" "$(grep -qE '^  stops_run: true$' "$_M" && echo yes)"

print_test_results
exit $((FAIL > 0))
