#!/usr/bin/env bash
# tests/unit/intake-texts-test.sh — the issue's texts are records, split into
# numbered parts, and each requirement names the parts it came from (#2678 R1,
# ADR-077 §2, ADR-069 §2; decided with the user 2026-12-06). Hydrate keeps the
# texts; intake writes the requirements (audit D2/D3, decided 2026-12-14).
#
# Why: no requirement ever said where in the issue it came from, so an edit to
# the issue left every requirement standing or none. Each version of the body
# is now an issue-text record; the calls see it as numbered parts, each
# requirement names its parts, and one whose part changed is judged again. No
# stage reads the issue's comments (decided with the user 2026-12-06).
#
# IT1 [change] a text is split into parts: a heading, a list item with the
#              lines that carry it on, a paragraph; a code block whole; blank
#              lines and carriage returns are no part
# IT2 [change] the issue's text is its body, its title the first part; never
#              a comment (no stage reads them)
# IT3 [change] the calls are shown the body in parts, each labelled by the
#              record and part that hold it
# IT4 [change] each version of the body is an issue-text record (form,
#              parts); unchanged, it keeps its record; changed, it is a new
#              record, the old one moved to superseded
# IT5 [change] a requirement's source names the records and parts it came
#              from, each "<issue-text id>:<part>", as its reply wrote it; after
#              an edit, one whose parts' words changed is moved to rejudge,
#              though its own words did not, its source the parts in the same
#              places of the new text; one whose part only moved place is
#              untouched (its statuses still count)
# IT8 [change] one in rejudge moved to open with its new words takes the
#              source given with them (the issue's words changed, so may its
#              parts); one not in rejudge keeps its set source (#2660)
# IT7 [guard]  a body past the operating system's limit for one argument is
#              still written (it reaches jq on a descriptor, never as one)
# IT6 [change] hydrate's stage file creates issue texts and declares the
#              body; intake's creates requirements and findings (its
#              questions), answers issue texts, declares the question type, and
#              says that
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
# shellcheck source=../../plugins/tool/hydrate/lib/texts.sh
source "$REPO_ROOT/plugins/tool/hydrate/lib/texts.sh"
# shellcheck source=../../plugins/agent/intake/lib/reply.sh
source "$REPO_ROOT/plugins/agent/intake/lib/reply.sh"
# shellcheck source=../../plugins/agent/intake/lib/prompts.sh
source "$REPO_ROOT/plugins/agent/intake/lib/prompts.sh"
# shellcheck source=../lib/record-fixtures.sh
source "$SCRIPT_DIR/../lib/record-fixtures.sh"
export ZBUILD_RUN_ID="intake-texts" ZBUILD_STAGE_TRY=1
# _reply_to <file> <reply> — a reply of intake's taken into its records by the
# shared take (the model stubbed at the take's ask).
_reply_to() {
    local m v o _IREQ_TEXTS="$H"; _ireq_view_v m v "$1" o
    _RT_REPLY="$2"; _rt_ask() { printf '%s\n' "$_RT_REPLY"; }
    zb_rec_reply_take "$1" "$m" '{"by":"intake","prefix":"RQ","creates":["requirement","finding"]}' _rt_ask p > /dev/null
}

# ── IT1 ──────────────────────────────────────────────────────────────────────
_body=$'## Goal\r\nAdd a flag.\r\nIt prints its value.\r\n\r\n- run from a stage\n  and say which\n- keep the log\n\n```\ncode line\n\nmore code\n```\nLast words.'
_p=""; _hydrate_parts_v _p "$_body"
assert_eq "[IT1] parts: a heading, a paragraph, each list item with its carried-on lines, a code block whole, a paragraph" \
    '["## Goal","Add a flag.\nIt prints its value.","- run from a stage\n  and say which","- keep the log","```\ncode line\n\nmore code\n```","Last words."]' "$_p"
_p=""; _hydrate_parts_v _p ""
assert_eq "[IT1] an empty text has no parts" "[]" "$_p"

# ── IT2 ──────────────────────────────────────────────────────────────────────
_issue="$(jq -nc --arg b "$_body" '{title: "Add a flag", body: $b, comments: [
    {id: "C1", author: {login: "ann"}, authorAssociation: "OWNER", body: "Also: print it in hex."}]}')"
F="$TEST_TEMP_DIR/intake-output.json" H="$TEST_TEMP_DIR/hydrate-output.json"
_hw() { ( export ZBUILD_CURRENT_STAGE=hydrate; _hydrate_texts_write "$H" "$1" ) && _ireq_rejudge_write "$F" "$H"; }
_rc=0; _hw "$_issue" || _rc=$?
assert_eq "[IT2] the issue's text: its body, its title the first part; never a comment (no stage reads them)" \
    'body|Add a flag|7' "$(jq -r '[.records[] | select(.kind == "issue-text") | "\(.fields.form)|\(.fields.parts[0])|\(.fields.parts | length)"] | join(";")' "$H")"

# ── IT3 ──────────────────────────────────────────────────────────────────────
# Intake is shown the issue in its Records, each part numbered (the part a
# source names), the title first; its text says which part is the title.
_s="$(zb_test_records_of intake "$H")"
assert_contains "[IT3] each part numbered in the record that holds it, the title first" \
    "$_s" '- HYTEXT-1: the issue body: Add a flag; form: body; parts: [1] Add a flag [2] ## Goal [3] Add a flag. It prints its value. [4] - run from a stage'
assert_contains "[IT3] its writing call says part [1] of a body is the title" "$(_IREQ_PX=HY _ireq_write_own 2>/dev/null)" "a body's part
[1] is the issue's title"

# ── IT4 / IT5 ────────────────────────────────────────────────────────────────
assert_eq "[IT4] the write succeeds; the files are sound" "0|0|0" "$_rc|$(zb_rec_check "$H" >/dev/null 2>&1; echo $?)|$(zb_rec_check "$F" >/dev/null 2>&1; echo $?)"
assert_eq "[IT4] the body an issue-text record, its parts" "HYTEXT-1 current body 7" \
    "$(jq -r '[.records[] | select(.kind == "issue-text") | "\(.id) \(.state) \(.fields.form) \(.fields.parts | length)"] | join("|")' "$H")"
_reply_to "$F" $'RQFLAG: open — Add a flag.\nsource: HYTEXT-1:3\n\nRQLAST: open — Last words.\nsource: HYTEXT-1:7\n\nRQKEEP: open — Do not drop the log\nsource: HYTEXT-1:5\nlimit: true'
assert_eq "[IT5] a requirement's source: the record and part it came from, as its reply wrote it" \
    'RQFLAG-1 HYTEXT-1:3|RQLAST-1 HYTEXT-1:7|RQKEEP-1 HYTEXT-1:5' \
    "$(jq -r '[.records[] | select(.kind == "requirement") | "\(.id) \(.fields.source | join(","))"] | join("|")' "$F")"

# The body edited: a paragraph added before the list (every later part moves
# place), and its last words changed.
_body2=$'## Goal\nAdd a flag.\nIt prints its value.\n\nA new paragraph.\n\n- run from a stage, any stage\n- keep the log\n\n```\ncode line\n\nmore code\n```\nOther last words.'
_issue2="$(jq -nc --arg b "$_body2" '{title: "Add a flag", body: $b}')"
_rc=0; _hw "$_issue2" || _rc=$?
assert_eq "[IT4] the changed body is a new record; the old one superseded" "HYTEXT-1 superseded|HYTEXT-2 current" \
    "$(jq -r '[.records[] | select(.kind == "issue-text") | "\(.id) \(.state)"] | join("|")' "$H")"
assert_eq "[IT5] its part's words changed: moved to rejudge, though its own words did not" "rejudge" \
    "$(jq -r '.records[] | select(.id == "RQLAST-1") | .state' "$F")"
assert_eq "[IT5] its part only moved place: untouched — its state, its source (the same words) and its history, so the statuses given to it still count" \
    "open|HYTEXT-1:3|1|open|HYTEXT-1:5|1" \
    "$(jq -r '[.records[] | select(.id == "RQFLAG-1" or .id == "RQKEEP-1") | "\(.state)|\(.fields.source | join(","))|\(.history | length)"] | join("|")' "$F")"
assert_eq "[IT5] ...one judged again takes the parts in the same places of the new text" "HYTEXT-2:7" "$(jq -r '.records[] | select(.id == "RQLAST-1") | .fields.source | join(",")' "$F")"
# IT8 (#2660): the issue's words for one changed, so the parts it came from may
# too: one in rejudge moved to open with its new words takes the source given
# with them. Elsewhere a set source is not changed (ADR-077 §8).
_reply_to "$F" $'RQLAST-1: open — Other last words.\nsource: HYTEXT-2:6, HYTEXT-2:7'
assert_eq "[IT8] one in rejudge moved to open with its new words: the source given with them is its source" \
    "open|Other last words.|HYTEXT-2:6,HYTEXT-2:7" \
    "$(jq -r '.records[] | select(.id == "RQLAST-1") | "\(.state)|\(([.history[]? | .text // empty] | last) // .text)|\(.fields.source | join(","))"' "$F")"
_reply_to "$F" $'RQFLAG-1: open — Add a flag.\nsource: HYTEXT-2:2'
assert_eq "[IT8] ...one not in rejudge keeps its source: a set source is not changed" "HYTEXT-1:3" \
    "$(jq -r '.records[] | select(.id == "RQFLAG-1") | .fields.source | join(",")' "$F")"
_before="$(cat "$F" "$H")"
_rc=0; _hw "$_issue2" || _rc=$?
assert_eq "[IT4] written again unchanged: nothing changes" "0|same" "$_rc|$([[ "$(cat "$F" "$H")" == "$_before" ]] && echo same || echo changed)"

# ── IT6 ──────────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
_M="$REPO_ROOT/config/stages/intake.yaml"; _cr=""; zb_manifest_records_v _cr "$_M" creates
_HM="$REPO_ROOT/config/stages/hydrate.yaml"; _hcr=""; zb_manifest_records_v _hcr "$_HM" creates
_sv=""; zb_manifest_records_v _sv "$_M" answers
declare -A _dv=() _hdv=(); zb_manifest_records_decl_v _dv "$_M"; zb_manifest_records_decl_v _hdv "$_HM"
assert_eq "[IT6] hydrate creates issue texts; intake creates requirements and findings, and answers issue texts" \
    "issue-text|requirement finding|issue-text" "$_hcr|$_cr|$_sv"
assert_eq "[IT6] ...hydrate declares a body and no comment type; intake a question" "yes|no|yes" \
    "$([[ -n "${_hdv[type.issue-text.body.description]:-}" ]] && echo yes)|$([[ -n "${_hdv[type.issue-text.comment.description]:-}" ]] && echo yes || echo no)|$([[ -n "${_dv[type.finding.question.description]:-}" ]] && echo yes)"
assert_eq "[IT6] ...and findings about its records stop the run" "yes" "$(grep -qE '^  stops_run: true$' "$_M" && echo yes)"

# ── IT7 ──────────────────────────────────────────────────────────────────────
# A body past the operating system's limit for one argument (Linux: 128 KiB;
# this one past macOS's 1 MiB for them all) still reaches jq: never as one.
_big="$(printf 'A line of the issue, long enough to count. %.0s' $(seq 1 26000))"
_tbp=""; _hydrate_parts_v _tbp "$_big"
F7="$TEST_TEMP_DIR/big-output.json"; _rc=0
( export ZBUILD_CURRENT_STAGE=hydrate; _hydrate_texts_write "$F7" "$(jq -Rsc '{title: "Big", body: .}' <<< "$_big")" ) || _rc=$?
assert_eq "[IT7] a body of $(( ${#_big} / 1024 )) KiB is written: rc 0, its text kept whole" "0|1|$(( $(jq 'length' <<< "$_tbp") + 1 ))" \
    "$_rc|$(jq '[.records[] | select(.kind == "issue-text")] | length' "$F7" 2>/dev/null)|$(jq '[.records[] | select(.kind == "issue-text")][0].fields.parts | length' "$F7" 2>/dev/null)"

print_test_results
exit $((FAIL > 0))
