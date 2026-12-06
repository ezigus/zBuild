#!/usr/bin/env bash
# tests/unit/intake-records-test.sh — intake keeps its requirement list as its
# own records (#2678 R1, ADR-077 §2 §4, ADR-070 §1).
#
# Why: requirements.json was one more form of its own that later stages read
# beside the records; #2678 moves each stage to records, each kept in the
# stage's own file. Intake keeps its id rules (decided with the user,
# 2026-12-05): each item is written with the id intake gave it.
#
# IR1 [change] each requirement is a record of kind requirement, open, under
#              intake's own id; a limit is one with its limit field true
# IR2 [change] a removed item is a record moved to removed, its why kept; one
#              never listed before is made and removed in the same write
# IR3 [change] a list written again keeps each record once: an id already held
#              is not made again, one removed now moves, one new is added
# IR4 [change] the list read back from the records is the list written: the
#              open ones in order, the limits marked, the removed with their why
# IR5 [guard]  a records file that cannot be used is refused, never started again
# IR6 [change] a requirement written again in new words keeps its id; intake
#              moves it (to rejudge, ADR-077 §7: the statuses given before stop
#              counting), and it is read back, and listed to every stage, in its
#              new words
# IR7 [change] a removed id given twice is written once; an unreadable list is
#              no write that worked
# IR8 [change] a removed requirement is read back in its latest words
# IR9 [change] a records write that fails ends intake broken, saying why in
#              the library's words (zb_rec_status_line); no list is left
#              behind for later stages as if it were this one's
# IR10 [change] an open item is a record not done (ADR-077, decided with the
#              user 2026-12-05): a requirement is one, saying which stage it
#              waits on, until every stage of the run that sees its kind has
#              stated its status on it, and again while an open finding names
#              it; a list kept on a rerun (nothing to write) is still this
#              run's; an id the drawing escapes (…GH-1) is matched as done;
#              when the stages that see a kind cannot be worked out, nothing is
#              taken as done
# IR11 [change] a try that wrote its list and then failed carries its own
#              list's fingerprint, not the last list's
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"
setup_test_env "intake-records"
# shellcheck source=../../plugins/agent/intake/lib/records.sh
source "$REPO_ROOT/plugins/agent/intake/lib/records.sh"

F="$TEST_TEMP_DIR/intake-records.json"
_list1='{"requirements":[{"id":"RQFSTG-1","text":"runs from a stage"},{"id":"RQFSTG-2","text":"says which stage"},{"id":"RQSCOP-1","text":"Do not touch the engine","limit":true}],"removed":[{"id":"RQOLDX-1","text":"an old ask","reason":"the issue dropped it"}]}'

print_test_section "IR1: requirements and limits are records under intake's ids"
_rc=0; _ireq_records_write "$F" "$_list1" || _rc=$?
assert_eq "[IR1] the write succeeds" "0" "$_rc"
assert_eq "[IR1] each requirement is an open requirement record under its id" "RQFSTG-1 open requirement|RQFSTG-2 open requirement" \
    "$(jq -r '[.records[] | select(.id | startswith("RQFSTG")) | "\(.id) \(.state) \(.kind)"] | join("|")' "$F")"
assert_eq "[IR1] its text is the requirement's words" "runs from a stage" "$(jq -r '.records[] | select(.id == "RQFSTG-1") | .text' "$F")"
assert_eq "[IR1] a limit is a requirement with its limit field true" "requirement|true" \
    "$(jq -r '.records[] | select(.id == "RQSCOP-1") | "\(.kind)|\(.fields.limit)"' "$F")"
assert_eq "[IR1] a requirement is no limit" "null" "$(jq -r '.records[] | select(.id == "RQFSTG-1") | .fields.limit' "$F")"
assert_eq "[IR1] the file is intake's" "intake" "$(jq -r '.by' "$F")"

print_test_section "IR2: removed items"
assert_eq "[IR2] a removed item never listed before is made and removed" "removed" "$(jq -r '.records[] | select(.id == "RQOLDX-1") | .state' "$F")"
assert_contains "[IR2] ...its why kept with the move" "$(jq -c '.records[] | select(.id == "RQOLDX-1") | .history' "$F")" "the issue dropped it"

print_test_section "IR3: written again"
_list2='{"requirements":[{"id":"RQFSTG-1","text":"runs from a stage"},{"id":"RQSCOP-1","text":"Do not touch the engine","limit":true},{"id":"RQFSTG-3","text":"a new one"}],"removed":[{"id":"RQOLDX-1","text":"an old ask","reason":"the issue dropped it"},{"id":"RQFSTG-2","text":"says which stage","reason":"merged into RQFSTG-1"}]}'
_rc=0; _ireq_records_write "$F" "$_list2" || _rc=$?
assert_eq "[IR3] the second write succeeds" "0" "$_rc"
assert_eq "[IR3] each id is held once" "5" "$(jq '[.records[].id] | unique | length' "$F")"
assert_eq "[IR3] ...and no record twice" "5" "$(jq '.records | length' "$F")"
assert_eq "[IR3] one removed now moves to removed" "removed" "$(jq -r '.records[] | select(.id == "RQFSTG-2") | .state' "$F")"
assert_eq "[IR3] one new is added, open" "open" "$(jq -r '.records[] | select(.id == "RQFSTG-3") | .state' "$F")"
assert_eq "[IR3] one kept stays open" "open" "$(jq -r '.records[] | select(.id == "RQFSTG-1") | .state' "$F")"
_h="$(jq -c '.records[] | select(.id == "RQOLDX-1") | .history | length' "$F")"
_ireq_records_write "$F" "$_list2" >/dev/null 2>&1
assert_eq "[IR3] the same list again changes nothing" "$_h|5" "$(jq -c '.records[] | select(.id == "RQOLDX-1") | .history | length' "$F")|$(jq '.records | length' "$F")"

print_test_section "IR4: the list read back"
_back=""; _ireq_records_list_v _back "$F"
assert_eq "[IR4] the open ones, in the order written, limits marked" \
    '[{"id":"RQFSTG-1","text":"runs from a stage"},{"id":"RQSCOP-1","text":"Do not touch the engine","limit":true},{"id":"RQFSTG-3","text":"a new one"}]' \
    "$(jq -c '.requirements' <<< "$_back")"
assert_eq "[IR4] the removed, each with its words and why" \
    '[{"id":"RQFSTG-2","text":"says which stage","reason":"merged into RQFSTG-1"},{"id":"RQOLDX-1","text":"an old ask","reason":"the issue dropped it"}]' \
    "$(jq -c '.removed | sort_by(.id)' <<< "$_back")"
_none=""; _ireq_records_list_v _none "$TEST_TEMP_DIR/absent.json"
assert_eq "[IR4] no records file is no list" "" "$_none"

print_test_section "IR5: a file that cannot be used"
B="$TEST_TEMP_DIR/broken.json"; printf 'not json' > "$B"
_rc=0; _ireq_records_write "$B" "$_list1" 2>/dev/null || _rc=$?
assert_eq "[IR5] a write to a file that cannot be used is refused (rc 2)" "2" "$_rc"
assert_eq "[IR5] ...and the file is left as it was" "not json" "$(cat "$B")"

print_test_section "IR6: new words"
W="$TEST_TEMP_DIR/reword.json"
_ireq_records_write "$W" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag."}]}'
_ireq_records_write "$W" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag, and print its value."}]}'
assert_eq "[IR6] one record, its id kept" "1|RQFLAG-1" "$(jq -r '"\(.records | length)|\(.records[0].id)"' "$W")"
assert_eq "[IR6] ...moved by intake to rejudge" "rejudge" "$(jq -r '.records[0].state' "$W")"
_rw=""; _ireq_records_list_v _rw "$W"
assert_eq "[IR6] read back in its new words" "Add a flag, and print its value." "$(jq -r '.requirements[0].text' <<< "$_rw")"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
assert_eq "[IR6] ...and listed to every stage in them" "- RQFLAG-1: Add a flag, and print its value." "$(acceptance_requirements_list "$W")"
_ireq_records_write "$W" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag."}]}'
assert_eq "[IR6] new words again: moved again (back to open), in those words" "open|- RQFLAG-1: Add a flag." "$(jq -r '.records[0].state' "$W")|$(acceptance_requirements_list "$W")"

print_test_section "IR7: removed ids, and a list that cannot be read"
L7b="$TEST_TEMP_DIR/rm-twice.json"
_rc=0; _ireq_records_write "$L7b" '{"requirements":[],"removed":[{"id":"RQXAB-1","text":"x","reason":"a"},{"id":"RQXAB-1","text":"x","reason":"b"},{"id":"RQXAB-2","text":"","reason":"c"}]}' 2>/dev/null || _rc=$?
assert_eq "[IR7] a removed id given twice, or with no words, is written once, removed" "0|RQXAB-1 RQXAB-2|removed removed" \
    "$_rc|$(jq -r '[.records[].id] | join(" ")' "$L7b" 2>/dev/null)|$(jq -r '[.records[].state] | join(" ")' "$L7b" 2>/dev/null)"

_rc=0; _ireq_records_write "$L7b" 'not a list' 2>/dev/null || _rc=$?
assert_eq "[IR7] a list that cannot be read is no write that worked (rc 3), on a sound file" "3" "$_rc"

print_test_section "IR8: a removed one in its latest words"
L8="$TEST_TEMP_DIR/rm-words.json"
_ireq_records_write "$L8" '{"requirements":[{"id":"RQAUTH-1","text":"two"}]}'
_ireq_records_write "$L8" '{"requirements":[{"id":"RQAUTH-1","text":"two reworded"}]}'
_ireq_records_write "$L8" '{"requirements":[],"removed":[{"id":"RQAUTH-1","text":"two reworded","reason":"gone"}]}'
_r8=""; _ireq_records_list_v _r8 "$L8"
assert_eq "[IR8] read back in its latest words" "two reworded|gone" "$(jq -r '.removed[0] | "\(.text)|\(.reason)"' <<< "$_r8")"
assert_eq "[IR8] a removed one is shown to no stage, as a requirement or a limit" "|" "$(acceptance_requirements_list "$L8")|$(acceptance_limits_list "$L8")"

print_test_section "IR9: a records write that fails"
A9="$TEST_TEMP_DIR/a9"; mkdir -p "$A9/intake-records.json"   # a folder where the file goes: the library refuses it
( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" ZBUILD_RUN_ID="intake-records-ir9" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
  export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
  source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _route_call_claude() {   # the model, at our innermost wrapper (ADR-012)
      if [[ "$2" == *"Your job: check the list"* ]]; then _ROUTE_RESPONSE='LOOP_COMPLETE'; else _ROUTE_RESPONSE='REQUIREMENT: RQFLAG-1 Add a flag. (from P1)'; fi; return 0; }
  _intake_write_requirements "$A9" '{"title":"t","body":"Add a flag."}'
  printf '%s|%s' "$?" "${_INTAKE_REQ_OUTCOME:-}" > "$TEST_TEMP_DIR/ir9"; printf '%s' "${_INTAKE_REQ_WHY:-}" > "$TEST_TEMP_DIR/ir9-why" ) >/dev/null 2>&1
assert_eq "[IR9] intake ends broken" "1|broken" "$(cat "$TEST_TEMP_DIR/ir9" 2>/dev/null)"
assert_contains "[IR9] ...saying the records could not be kept, in the library's words" "$(cat "$TEST_TEMP_DIR/ir9-why" 2>/dev/null)" "intake-records.json"

print_test_section "IR10: open items"
SD="$TEST_TEMP_DIR/sd"; mkdir -p "$SD/artifacts" "$SD/saved"
_ireq_records_write "$SD/artifacts/intake-records.json" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag."},{"id":"RQCODE-1","text":"Keep the exit code."}]}'
cp "$SD/artifacts/intake-records.json" "$SD/saved/"
# shellcheck source=../../scripts/lib/run-status-records.sh
source "$REPO_ROOT/scripts/lib/run-status-records.sh"
# The stages of the run that see each kind, made by their writer from the stages' manifests.
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
_seen_plg() {   # <dir> <id:kinds>… — a fixture plugins folder: each stage's manifest, seeing those kinds
    local _d="$1" _s; shift
    for _s in "$@"; do mkdir -p "$_d/agent/${_s%%:*}"
        printf 'id: %s\nkind: agent\nrecords:\n  sees: [%s]\n' "${_s%%:*}" "${_s#*:}" > "$_d/agent/${_s%%:*}/manifest.yaml"; done
}
_seen_plg "$TEST_TEMP_DIR/plg10" issue-acceptance:requirement build:finding
printf 'id_prefix: BU\nrecords:\n  sees: [finding]\n  creates: [finding, change]\n' > "$TEST_TEMP_DIR/plg10/agent/build/manifest.yaml.tail"
{ printf 'id: build\nkind: agent\n'; cat "$TEST_TEMP_DIR/plg10/agent/build/manifest.yaml.tail"; } > "$TEST_TEMP_DIR/plg10/agent/build/manifest.yaml"
ZBUILD_RECORDS_SEEN=""; zb_records_seen_v ZBUILD_RECORDS_SEEN "$TEST_TEMP_DIR/plg10" issue-acceptance build; export ZBUILD_RECORDS_SEEN
ZBUILD_RECORDS_MAKERS=""; zb_records_makers_v ZBUILD_RECORDS_MAKERS "$TEST_TEMP_DIR/plg10" issue-acceptance build; export ZBUILD_RECORDS_MAKERS
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] a requirement no stage that sees its kind has stated its status on is an open item" "RQCODE-1 RQFLAG-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"
assert_eq "[IR10] ...saying which stage it waits on" "yes" "$(jq -r 'if all(.[]; .text | contains("waits on issue-acceptance")) then "yes" else "no" end' <<< "$_oi")"
# The stage that sees it (in its own records file) states RQFLAG-1 holds.
zb_rec_answer "$SD/artifacts/judge-records.json" issue-acceptance \
    "$(zb_rec_message engine issue-acceptance RQFLAG-1 RQFLAG-1 "$SD/artifacts/intake-records.json")" RQFLAG-1 holds "the flag is added" > /dev/null
cp "$SD/artifacts/judge-records.json" "$SD/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] every stage that sees it has stated its status since its latest change: done, no open item" "RQCODE-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"
# A finding another stage raises about RQFLAG-1 keeps it open until its raiser closes it.
_tf=""; zb_rec_new_v _tf "$SD/artifacts/test-records.json" test finding TEFLAG "the flag's test fails" '{"about": ["RQFLAG-1"]}'
cp "$SD/artifacts/test-records.json" "$SD/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] an open finding that names it makes it an open item again, beside the finding" "RQCODE-1 RQFLAG-1 TEFLAG-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"
_tn=""; zb_rec_new_v _tn "$SD/artifacts/test-records.json" test finding TEDSGN "no design part covers it" '{"kinds": ["design-part"]}'
cp "$SD/artifacts/test-records.json" "$SD/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] a finding no stage of the run can take says so: no stage creates its kind (#2677 step 4)" "yes" \
    "$(jq -r --arg i "$_tn" '[.[] | select(.ref == $i)][0].text | if contains("no stage in this run creates design-part") then "yes" else . end' <<< "$_oi")"
zb_rec_move "$SD/artifacts/test-records.json" test "$_tn" closed
zb_rec_move "$SD/artifacts/test-records.json" test "$_tf" closed; cp "$SD/artifacts/test-records.json" "$SD/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] its raiser closes the finding: neither is an open item" "RQCODE-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"

# A rerun: the runner marks the run's start; intake keeps the list unchanged.
mkdir -p "$SD/runtime"; touch "$SD/runtime/run-start"; touch -t 202001010000 "$SD/artifacts/intake-records.json"
_ireq_records_write "$SD/artifacts/intake-records.json" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag."},{"id":"RQCODE-1","text":"Keep the exit code."}]}'
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] a list kept on a rerun is still this run's open items" "RQCODE-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"
SH="$TEST_TEMP_DIR/sdh"; mkdir -p "$SH/artifacts" "$SH/saved"
_ireq_records_write "$SH/artifacts/intake-records.json" '{"requirements":[{"id":"RQHIGH-1","text":"Run at high speed."}]}'
zb_rec_answer "$SH/artifacts/judge-records.json" issue-acceptance \
    "$(zb_rec_message engine issue-acceptance RQHIGH-1 RQHIGH-1 "$SH/artifacts/intake-records.json")" RQHIGH-1 holds "fast" > /dev/null
cp "$SH"/artifacts/*.json "$SH/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SH"
assert_eq "[IR10] a done id the drawing escapes is no open item" "[]" "$_oi"
unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
# The stages that see each kind cannot be worked out (no template): nothing is taken as done.
_oi=""; _ost=""; ( unset _TPL_SOURCE_FILE; rsc_records_items_v _oi _ost "$SH"; printf '%s' "$_oi" > "$TEST_TEMP_DIR/ir10u" )
assert_eq "[IR10] when the stages that see a kind cannot be worked out, every record stays an open item" "RQHIGH-1" "$(jq -r '[.[].ref | gsub("\u200b"; "")] | join(" ")' "$TEST_TEMP_DIR/ir10u" 2>/dev/null)"

print_test_section "IR11: a failed try after its list was written"
A11="$TEST_TEMP_DIR/a11"; mkdir -p "$A11"
( source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _INTAKE_PREV_REQ_JSON='{"requirements":[],"input_fp":"old-fp"}'; _INTAKE_REQ_META='{"input_fp":"new-fp"}'
  _intake_write_result "$A11" interrupted "signal" ) >/dev/null 2>&1
assert_eq "[IR11] it carries its own list's fingerprint" "new-fp" "$(jq -r '.data.input_fp' "$A11/intake-result.json" 2>/dev/null)"

cleanup_test_env
print_test_results
