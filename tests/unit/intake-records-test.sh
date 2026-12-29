#!/usr/bin/env bash
# tests/unit/intake-records-test.sh — intake keeps its requirement list as its
# own records (#2678 R1, ADR-077 §2 §4, ADR-069 §2).
#
# Why: requirements.json was one more form of its own that later stages read
# beside the records; #2678 moves each stage to records, each kept in the
# stage's own file. Intake keeps its id rules (decided with the user,
# 2026-12-05): each item is written with the id intake gave it.
#
# IR12 [change] a check owes a status on each open requirement: a finding of its
#              that intake's rules turn into a question about the issue's text is
#              no status on the requirement, so the reply is refused naming it; a
#              misread finding about it is its status (#2800, ADR-077 §6); a
#              finding born closed, or another field naming it, is none; one
#              the hold leaves out is none; one it keeps from an earlier round
#              still stands for it
# IR9 [change] a records write that fails ends intake broken, saying why in
#              the library's words (zb_rec_status_line); no list is left
#              behind for later stages as if it were this one's
# IR14 [change] a check call that fails for any reason, its records unreadable
#              included, sends stage.call_failed (ADR-068 §6)
# IR10 [change] an open item is a record not done (ADR-077, decided with the
#              user 2026-12-05): a requirement is one, saying which stage it
#              waits on, until every stage of the run that sees its kind has
#              stated its status on it, and again while an open finding names
#              it; a list kept on a rerun (nothing to write) is still this
#              run's; an id the drawing escapes (…GH-1) is matched as done;
#              when the stages that see a kind cannot be worked out, nothing is
#              taken as done
# IR11 [change] a try whose records were written whole and then failed (a
#              later step) carries its own fingerprint, not the last run's; one
#              that failed while writing them carries none (K10)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"
setup_test_env "intake-records"
# The run's stages, so its records files are known (audit C2: never any *-output.json).
export ZBUILD_INPUTS_FLOW="hydrate intake issue-acceptance build test"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
export ZBUILD_RUN_ID="intake-records" ZBUILD_STAGE_TRY=1

print_test_section "IR9: a records write that fails"
A9="$TEST_TEMP_DIR/a9"; mkdir -p "$A9/intake-output.json"   # a folder where the file goes: the library refuses it
( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" ZBUILD_RUN_ID="intake-records-ir9" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
  export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
  source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _route_call_claude() {   # the model, at our innermost wrapper (ADR-012)
      if [[ "$2" == *"Your job: check the list"* ]]; then _ROUTE_RESPONSE='LOOP_COMPLETE'; else _ROUTE_RESPONSE=$'RQFLAG: open — Add a flag.\nsource: HYTEXT-1:2'; fi; return 0; }
  _intake_write_requirements "$A9" '{"title":"t","body":"Add a flag."}' "$(zb_test_issue_texts "$A9" '{"title":"t","body":"Add a flag."}')"
  printf '%s|%s' "$?" "${_INTAKE_REQ_OUTCOME:-}" > "$TEST_TEMP_DIR/ir9"; printf '%s' "${_INTAKE_REQ_WHY:-}" > "$TEST_TEMP_DIR/ir9-why" ) >/dev/null 2>&1
assert_eq "[IR9] intake ends broken" "1|broken" "$(cat "$TEST_TEMP_DIR/ir9" 2>/dev/null)"
assert_contains "[IR9] ...saying the records could not be kept, in the library's words" "$(cat "$TEST_TEMP_DIR/ir9-why" 2>/dev/null)" "intake-output.json"

print_test_section "IR12: a finding the check raises about a requirement"
_ir12() {   # <name> <the check's reply> — intake run with that check reply
    local A="$TEST_TEMP_DIR/a12$1"; mkdir -p "$A"
    ( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" ZBUILD_RUN_ID="intake-records-ir12$1" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
      export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev12$1"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
      export _IR12_CHECK="$2"
      source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      _route_call_claude() {   # the model, at our innermost wrapper (ADR-012)
          if [[ "$2" == *"Your job: check the list"* ]]; then _ROUTE_RESPONSE="$_IR12_CHECK"
          elif [[ "$2" == *"Your job: list"* && "$2" == *"RQMISR-1"* ]]; then _ROUTE_RESPONSE='RQMISR-1: wrong — the list keeps the issue'"'"'s words'
          elif [[ "$2" == *"Your job: list"* ]]; then _ROUTE_RESPONSE=$'RQFLAG: open — Add a flag.\nsource: HYTEXT-1:2\n\nRQCODE: open — Keep the exit code.\nsource: HYTEXT-1:2'
          else _ROUTE_RESPONSE='LOOP_COMPLETE'; fi; return 0; }
      _intake_write_requirements "$A" '{"title":"t","body":"Add a flag. Keep the exit code."}' "$(zb_test_issue_texts "$A" '{"title":"t","body":"Add a flag. Keep the exit code."}')"
      printf '%s|%s' "$?" "${_INTAKE_REQ_OUTCOME:-}" > "$TEST_TEMP_DIR/ir12$1"; printf '%s' "${_INTAKE_REQ_WHY:-}" > "$TEST_TEMP_DIR/ir12$1-why" ) >/dev/null 2>&1
}
_ir12 q $'RQFLAG-1: holds — the issue says so\n\nRQASK: open — the exit code reads two ways. ASSUMED: the process exit code\nkind: finding\nabout: RQCODE-1\nquote: Keep the exit code.'
assert_eq "[IR12] a finding intake's rules make a question about the issue's text is no status on the requirement: refused, naming it" "1|unusable|yes" \
    "$(cat "$TEST_TEMP_DIR/ir12q" 2>/dev/null)|$(grep -qF "RQCODE-1 is owed" "$TEST_TEMP_DIR/ir12q-why" 2>/dev/null && echo yes || echo no)"
_ir12 m $'RQFLAG-1: holds — the issue says so\n\nRQMISR: open — the list says code, the issue says exit code\nkind: finding\ntype: misread\nabout: RQCODE-1\nquote: Keep the exit code.'
assert_eq "[IR12] a misread finding about it is its status, and still is in the next round, where the check stands by it" "no" \
    "$(grep -qF "RQCODE-1 is owed" "$TEST_TEMP_DIR/ir12m-why" 2>/dev/null && echo yes || echo no)"
_ir12 l $'RQFLAG-1: holds — the issue says so\n\nRQMISR: open — the list says code, the issue says exit code\nkind: finding\ntype: misread\nabout: RQCODE-1\nquote: Keep the process status zero.'
# Decision: kept unchecked — a finding whose quote is not found is kept, unchecked, and judges nothing.
assert_eq "[IR12] a finding kept unchecked judges nothing: the try is not judged, naming it" "1|unusable|yes" \
    "$(cat "$TEST_TEMP_DIR/ir12l" 2>/dev/null)|$(grep -qF "not judged: RQMISR" "$TEST_TEMP_DIR/ir12l-why" 2>/dev/null && echo yes || echo no)"
_ir12 c $'RQFLAG-1: holds — the issue says so\n\nRQMISR: closed — the list says code, the issue says exit code\nkind: finding\ntype: misread\nabout: RQCODE-1\nquote: Keep the exit code.'
assert_eq "[IR12] a finding born closed is no status on it: refused, naming it" "1|unusable|yes" \
    "$(cat "$TEST_TEMP_DIR/ir12c" 2>/dev/null)|$(grep -qF "RQCODE-1 is owed" "$TEST_TEMP_DIR/ir12c-why" 2>/dev/null && echo yes || echo no)"

print_test_section "IR13: a finding kept unchecked is judged by the check (ADR-068 §6)"
_BADM=$'RQFLAG-1: holds — the issue says so\n\nRQMISR: open — the list says code, the issue says exit code\nkind: finding\ntype: misread\nabout: RQCODE-1\nquote: Keep the process status zero.'
_ir13() { jq -r '.records[] | select(.id == "RQMISR-1") | "\(.state)|\(.fields.unchecked // "")"' "$TEST_TEMP_DIR/a12$1/intake-output.json" 2>/dev/null; }
_ir12 u "$_BADM"; _ir12 u $'RQFLAG-1: holds — the issue says so\n\nRQMISR-1: confirmed — the issue says exit code\nquote: issue: Keep the exit code.'
assert_eq "[IR13] the next check confirms it with a quote that is found: it stands, checked" "confirmed|" "$(_ir13 u)"
_ir12 o "$_BADM"; _ir12 o $'RQFLAG-1: holds — the issue says so\n\nRQMISR-1: overturned — the list keeps the issue\'s words\nquote: issue: Add a flag.'
assert_eq "[IR13] overturned with a quote, it no longer stands; its requirement is not judged yet: unusable" "overturned|1|unusable" \
    "$(_ir13 o | cut -d'|' -f1)|$(cat "$TEST_TEMP_DIR/ir12o" 2>/dev/null)"
_ir12 n "$_BADM"; _ir12 n $'RQFLAG-1: holds — the issue says so\n\nRQMISR-1: confirmed — it reads two ways'
assert_eq "[IR13] confirmed with no quote, it does not stand: a claim with no evidence does not stand" "no" \
    "$(_s="$(_ir13 n)"; [[ "${_s%%|*}" == open || "${_s%%|*}" == confirmed ]] && echo yes || echo no)"

print_test_section "IR14: a check call whose records cannot be read sends the failed-call event"
A14="$TEST_TEMP_DIR/a14"; mkdir -p "$A14"
( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" ZBUILD_RUN_ID="intake-records-ir14" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
  export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev14"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
  source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _route_call_claude() {   # the model, at our innermost wrapper (ADR-012); the check's turn leaves a folder where the records file was
      if [[ "$2" == *"Your job: check the list"* ]]; then mv "$A14/intake-output.json" "$A14/aside.json"; mkdir "$A14/intake-output.json"; _ROUTE_RESPONSE='RQFLAG-1: holds — the issue says so'
      else _ROUTE_RESPONSE=$'RQFLAG: open — Add a flag.\nsource: HYTEXT-1:2'; fi; return 0; }
  _intake_write_requirements "$A14" '{"title":"t","body":"Add a flag."}' "$(zb_test_issue_texts "$A14" '{"title":"t","body":"Add a flag."}')"
  printf '%s|%s' "$?" "${_INTAKE_REQ_OUTCOME:-}" > "$TEST_TEMP_DIR/ir14" ) >/dev/null 2>&1
assert_eq "[IR14] the check's records cannot be read: broken, with the one event every stage's failed check sends" "1|broken|broken" \
    "$(cat "$TEST_TEMP_DIR/ir14" 2>/dev/null)|$(jq -r 'select(.type == "stage.call_failed") | .data.disposition' "$TEST_TEMP_DIR/ev14/e.jsonl" 2>/dev/null | tail -n 1)"

print_test_section "IR10: open items"
SD="$TEST_TEMP_DIR/sd"; mkdir -p "$SD/artifacts" "$SD/saved"
zb_test_requirements "$SD/artifacts" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag."},{"id":"RQCODE-1","text":"Keep the exit code."}]}' > /dev/null
cp "$SD/artifacts/intake-output.json" "$SD/saved/" "$SD/artifacts/hydrate-output.json" "$SD/saved/"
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
        printf 'id: %s\nkind: agent\nrecords:\n  answers: [%s]\n' "${_s%%:*}" "${_s#*:}" > "$_d/agent/${_s%%:*}/manifest.yaml"; done
}
_seen_plg "$TEST_TEMP_DIR/plg10" issue-acceptance:requirement build:finding
printf 'id_prefix: BU\nrecords:\n  answers: [finding]\n  creates: [finding, change]\n' > "$TEST_TEMP_DIR/plg10/agent/build/manifest.yaml.tail"
{ printf 'id: build\nkind: agent\n'; cat "$TEST_TEMP_DIR/plg10/agent/build/manifest.yaml.tail"; } > "$TEST_TEMP_DIR/plg10/agent/build/manifest.yaml"
ZBUILD_RECORDS_SEEN=""; zb_records_seen_v ZBUILD_RECORDS_SEEN "$TEST_TEMP_DIR/plg10" issue-acceptance build; export ZBUILD_RECORDS_SEEN
ZBUILD_RECORDS_MAKERS=""; zb_records_makers_v ZBUILD_RECORDS_MAKERS "$TEST_TEMP_DIR/plg10" issue-acceptance build; export ZBUILD_RECORDS_MAKERS
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] a requirement no stage that sees its kind has stated its status on is an open item" "RQCODE-1 RQFLAG-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"
assert_eq "[IR10] ...saying which stage it waits on" "yes" "$(jq -r 'if all(.[]; .text | contains("waits on issue-acceptance")) then "yes" else "no" end' <<< "$_oi")"
# The stage that sees it (in its own records file) states RQFLAG-1 holds.
zb_rec_answer "$SD/artifacts/issue-acceptance-output.json" issue-acceptance \
    "$(zb_rec_message engine issue-acceptance RQFLAG-1 RQFLAG-1 "$SD/artifacts/intake-output.json")" RQFLAG-1 holds "the flag is added" > /dev/null
cp "$SD/artifacts/issue-acceptance-output.json" "$SD/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] every stage that sees it has stated its status since its latest change: done, no open item" "RQCODE-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"
# A finding another stage raises about RQFLAG-1 keeps it open until its raiser closes it.
_tf=""; zb_rec_new_v _tf "$SD/artifacts/test-output.json" test finding TEFLAG "the flag's test fails" '{"about": "RQFLAG-1", "fix": "requirement"}'
cp "$SD/artifacts/test-output.json" "$SD/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] an open finding that names it makes it an open item again, beside the finding" "RQCODE-1 RQFLAG-1 TEFLAG-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"
_tn=""; zb_rec_new_v _tn "$SD/artifacts/test-output.json" test finding TEDSGN "no design part covers it" '{"about": "DSSTEP-1", "fix": "design-part"}'
cp "$SD/artifacts/test-output.json" "$SD/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] a finding no stage of the run can take says so: no stage creates its kind (#2677 step 4)" "yes" \
    "$(jq -r --arg i "$_tn" '[.[] | select(.ref == $i)][0].text | if contains("no stage in this run creates design-part") then "yes" else . end' <<< "$_oi")"
zb_rec_move "$SD/artifacts/test-output.json" test "$_tn" closed
zb_rec_move "$SD/artifacts/test-output.json" test "$_tf" closed; cp "$SD/artifacts/test-output.json" "$SD/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] its raiser closes the finding: neither is an open item" "RQCODE-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"

# A rerun: the runner marks the run's start; intake keeps the list unchanged.
mkdir -p "$SD/runtime"; touch "$SD/runtime/run-start"; touch -t 202001010000 "$SD/artifacts/intake-output.json"
( source "$REPO_ROOT/plugins/agent/intake/lib/records.sh"; _ireq_rejudge_write "$SD/artifacts/intake-output.json" "$SD/artifacts/hydrate-output.json" )
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SD"
assert_eq "[IR10] a list kept on a rerun is still this run's open items" "RQCODE-1" "$(jq -r '[.[].ref] | sort | join(" ")' <<< "$_oi")"
SH="$TEST_TEMP_DIR/sdh"; mkdir -p "$SH/artifacts" "$SH/saved"
zb_test_requirements "$SH/artifacts" '{"requirements":[{"id":"RQHIGH-1","text":"Run at high speed."}]}' > /dev/null
zb_rec_answer "$SH/artifacts/issue-acceptance-output.json" issue-acceptance \
    "$(zb_rec_message engine issue-acceptance RQHIGH-1 RQHIGH-1 "$SH/artifacts/intake-output.json")" RQHIGH-1 holds "fast" > /dev/null
cp "$SH"/artifacts/*.json "$SH/saved/"
_oi=""; _ost=""; rsc_records_items_v _oi _ost "$SH"
assert_eq "[IR10] a done id the drawing escapes is no open item" "[]" "$_oi"
unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
# The stages that see each kind cannot be worked out (no template): nothing is taken as done.
_oi=""; _ost=""; ( unset _TPL_SOURCE_FILE; rsc_records_items_v _oi _ost "$SH"; printf '%s' "$_oi" > "$TEST_TEMP_DIR/ir10u" )
assert_eq "[IR10] when the stages that see a kind cannot be worked out, every record stays an open item, the issue text too" "HYTEXT-1 RQHIGH-1" "$(jq -r '[.[].ref | gsub("\u200b"; "")] | sort | join(" ")' "$TEST_TEMP_DIR/ir10u" 2>/dev/null)"

print_test_section "IR11: a failed try after its records were written"
A11="$TEST_TEMP_DIR/a11"; mkdir -p "$A11"
( source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _INTAKE_PREV_META='{"input_fp":"old-fp"}'; _INTAKE_REQ_META='{"input_fp":"new-fp"}'; _INTAKE_REQ_WROTE=1
  _intake_write_result "$A11" interrupted "signal" ) >/dev/null 2>&1
assert_eq "[IR11] it carries its own fingerprint" "new-fp" "$(jq -r '.data.input_fp' "$A11/intake-output.json" 2>/dev/null)"
( source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _INTAKE_PREV_META='{"input_fp":"old-fp"}'; _INTAKE_REQ_META='{}'; _INTAKE_REQ_WROTE=1
  _intake_write_result "$A11" interrupted "signal" ) >/dev/null 2>&1
assert_eq "[IR11] one that failed while writing them carries none" "null" "$(jq -r '.data.input_fp' "$A11/intake-output.json" 2>/dev/null)"

cleanup_test_env
print_test_results
