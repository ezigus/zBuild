#!/usr/bin/env bash
# tests/unit/design-records-test.sh — design keeps its design as its records,
# made by its calls in the one record reply form, and every reader reads them
# (#2678 R3 R5, ADR-077; decided with the user 2026-12-06: no design.md, every
# reader moves, no text turned into records or records into text).
#
# DR1 [change] the writing call is shown the issue's requirements as intake's
#              records; its reply in the record form makes design-part records
#              — a SPEC with its tag, the requirements it covers and its parts
#              (one parts: line each, in order), a step with its areas and the
#              SPECs it serves, the wiring, a decision, the title — under the
#              next number for each code of design's prefix; no design.md, no
#              design-steps.json
# DR2 [change] a reply in the old form (```acceptance) is a form problem,
#              asked again
# DR3 [change] design's rules hold on a new part: a SPEC with no tag or no
#              requirement, a step with no areas or serves, are asked again
# DR14 [change] (#2773, ADR-077 §4) the writing call is told the code each
#              part's type gives (title DSTITL, decision DSDECI, step DSSTEP,
#              wiring DSWIRE, supersedes DSSUPR), the same for each of its
#              type
# DR10 [change] (#2678) an edit is held as a creation is: a SPEC's tag edited
#              to no status, or a part's type to none of the six, is asked
#              again once, naming it, then unusable, the part as it was
# DR11 [change] (ADR-067 §7, decided with the user 2026-12-07: as on main)
#             design answers its validator's finding (wrong, saying why) with
#             the part unchanged: the validator judges the part again, shown
#             the finding and the answer; accepting it, it closes the finding
# DR12 [change] (review on #2718) an answer to the validator's finding about a
#             requirement brings the validator back though nothing changed and
#             the requirement held before: it is shown the finding and the answer
# DR13 [change] (audit A2, F19/F20) the validator's finding raised again is
#              the same claim (its type, the record it is about, the kind to
#              fix and its quoted line) only while it is live: one closed or
#              overturned is never raised again under its id, it is a new
#              record and the old one stays as it was (D-3, decided with the user 2026-12-15: a closed finding is never reopened)
# DR4 [change] design's script check reads the records: what it finds (a
#              requirement no SPEC covers) is an open finding of design's
#              (check: design-part-check), and the try is unusable; the next try is
#              shown its design and that finding, changes a SPEC's fields
#              (edits), and the finding is closed
# DR5 [change] the validator states holds on each requirement it covers and
#              raises a finding for a problem (unusable); a requirement no test
#              could observe (check: none) is a finding about the requirement,
#              left open for intake: design ends fail and stops nothing itself
#              (audit C3: the engine stops the run); a
#              finding it does not raise again is closed
# DR6 [change] a finding another stage raised about a part of design's is
#              shown to it, and its answer (fixed) is kept in design's records
# DR9 [change] (ADR-065) a run's later stage reads a design another stage of
#             the run already read with no jq, its verdict said again too
#             (#2754); a design that changed is read afresh, never served
#             from what was kept
# DR10 [change] (audit B) another stage's records file design cannot read
#             stops it before its writing call, naming that file
# DR8 [change] (#2679) a lens's finding, in its records, is answered by its id
#              like any other: the answer is in design's records, where the
#              lens's check reads it
# DR7 [change] every reader reads the records by their fields: the contract
#              (earlier_acceptance_contract finds design's records), its SPEC
#              ids, statuses, words, covers and parts, the wiring, the steps'
#              areas
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
setup_test_env "design-records"
export ZBUILD_RUN_ID="design-records" ZBUILD_STAGE_TRY=1 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
set +e

FIX="$TEST_TEMP_DIR/fix"; ART="$FIX/state/artifacts"; mkdir -p "$ART" "$FIX/scripts"
git -C "$FIX" init -q -b main >/dev/null 2>&1
printf 'main() { :; }\n' > "$FIX/scripts/zbuild"
REQF="$(zb_test_requirements "$ART" '{"requirements":[{"id":"RQFLAG-1","text":"Add a --flag option."},{"id":"RQPRNT-1","text":"Print its value when set."}]}')"
IRF="$(zb_test_intake_result "$ART" "Add a --flag option. Print its value when set.")"
_IX=("intake_records=$REQF" "intake_result=$IRF"); zb_test_stage_index "$FIX/state/stage-inputs.json" "${_IX[@]}"
printf 'scope: all\n' > "$FIX/state/scope-manifest.md"
REC="$ART/design-output.json"; P="$TEST_TEMP_DIR/prompts"

W=() V=()
# _design — one try: the writing call answers W[n] on its n-th ask, the
# validator V[n] (the last again when asked more). Prints the outcome.
_design() {
    : > "$P"
    ( export ZBUILD_CURRENT_STAGE=design; source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
      _route_call_claude() {
          local n
          printf '%s\n\x1e\n' "$2" >> "$P"
          if [[ "$2" == *"You are checking whether a PLAN"* ]]; then
              n="$(grep -c 'You are checking whether a PLAN' "$P")"; (( n > ${#V[@]} )) && n=${#V[@]}
              _ROUTE_RESPONSE="${V[n-1]}"; return 0
          fi
          n="$(grep -c 'Your job: write the plan' "$P")"; (( n > ${#W[@]} )) && n=${#W[@]}
          _ROUTE_RESPONSE="${W[n-1]}"; return 0
      }
      export ZBUILD_REPO_ROOT="$FIX" ZBUILD_STAGE_INPUTS="$FIX/state/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$ART"
      zb_test_dispatch_blocks design "$FIX/state" hydrate intake
      _design_stage_run_inner "$FIX/state/scope-manifest.md" "$ART" ) >/dev/null 2>&1
    jq -r '.outcome' "$ART/design-output.json" 2>/dev/null
}
_prompt() { awk -v n="$1" 'BEGIN{RS="\x1e\n"} NR==n' "$P"; }
_rec() { jq -r "$1" "$REC" 2>/dev/null; }

SPECS=$'DSFLAG: proposed — the --flag option is read and kept\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: Given: the CLI, in a shell\nparts: When: the CLI is run with --flag 7\nparts: Then: the value 7 is kept'
STEPS=$'DSSTEP: proposed — read --flag in the argument loop\ntype: step\nareas: scripts/zbuild\nserves: DSFLAG-1\nwork: read --flag into FLAG — serves DSFLAG-1\n\nDSWIRE: proposed — the CLI reads it\ntype: wiring\nfiles: scripts/zbuild\n\nDSTITL: proposed — Add a flag that prints its value\ntype: title\n\nDSDECI: proposed — the flag is read once, in the argument loop\ntype: decision'
PRNT=$'DSPRNT: proposed — the kept value is printed\ntype: spec\ntag: code\nrequirements: RQPRNT-1\nparts: When: the run starts with --flag 7\nparts: Then: flag: 7 is printed'

# ── DR1 / DR4 ────────────────────────────────────────────────────────────────
# The requirements are shown in full: the writing call owes each its status (ADR-067 §4).
HOLDS=$'\n\nRQFLAG-1: holds — the plan covers it\n\nRQPRNT-1: holds — the plan covers it'
W=("$SPECS"$'\n\n'"$STEPS$HOLDS")
V=('RQFLAG-1: holds — covered by DSFLAG-1')
_o="$(_design)"
_p1="$(_prompt 1)"
assert_contains "[DR1] the writing call is shown the issue's requirements as intake's records" "$_p1" "- RQPRNT-1 (answer this): Print its value when set."
assert_eq "[DR1] a SPEC: its tag, the requirements it covers, its parts in order (a comma kept)" \
    'DSFLAG-1|code|RQFLAG-1|["Given: the CLI, in a shell","When: the CLI is run with --flag 7","Then: the value 7 is kept"]' \
    "$(_rec '.records[] | select(.id == "DSFLAG-1") | "\(.id)|\(.fields.tag)|\(.fields.requirements | join(","))|\(.fields.parts | tojson)"')"
assert_eq "[DR1] a step, the wiring, the title and a decision, each a record of its type" "DSSTEP-1 step scripts/zbuild DSFLAG-1|DSWIRE-1 wiring|DSTITL-1 title|DSDECI-1 decision" \
    "$(_rec '[.records[] | select(.kind == "design-part" and .fields.type != "spec") | "\(.id) \(.fields.type)\(if .fields.type == "step" then " \(.fields.areas | join(",")) \(.fields.serves | join(","))" else "" end)"] | join("|")')"
assert_eq "[DR1] no design.md and no design-steps.json" "no|no" "$([[ -e "$ART/design.md" ]] && echo yes || echo no)|$([[ -e "$ART/design-steps.json" ]] && echo yes || echo no)"
assert_eq "[DR4] a requirement no SPEC covers: an open finding of design's script check; the try unusable" "unusable|open|design-part-check" \
    "$_o|$(_rec '[.records[] | select(.kind == "finding" and .fields.check == "design-part-check")][0] | "\(.state)|\(.fields.check)"')"
assert_contains "[DR4] ...naming the requirement" "$(_rec '[.records[] | select(.kind == "finding")][0].text')" "requirement RQPRNT-1 from the issue is not covered by any SPEC"

export ZBUILD_STAGE_TRY=2
W=("$PRNT"$'\n\nDSFLAG-1: proposed — the --flag option is read and kept\nparts: When: the CLI is run with --flag 7\nparts: Then: the value 7 is kept'"$HOLDS")
V=($'RQFLAG-1: holds — covered by DSFLAG-1\n\nRQPRNT-1: holds — covered by DSPRNT-1\n\nDSFLAG-1: holds — it holds\n\nDSPRNT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSDECI-1: holds — it holds')
_o="$(_design)"
_p1="$(_prompt 1)"
assert_contains "[DR4] the next try is shown its design, in the record form" "$_p1" "- DSFLAG-1: the --flag option is read and kept"
assert_contains "[DR4] ...and the finding of its check" "$_p1" "requirement RQPRNT-1 from the issue is not covered by any SPEC"
assert_eq "[DR4] a SPEC's fields changed by its reply (design edits its own); the finding closed; the design passes" \
    'pass|["When: the CLI is run with --flag 7","Then: the value 7 is kept"]|closed' \
    "$_o|$(_rec '.records[] | select(.id == "DSFLAG-1") | .fields.parts | tojson')|$(_rec '[.records[] | select(.kind == "finding" and .fields.check == "design-part-check")][0].state')"
assert_eq "[DR5] the validator's holds on each requirement, kept in design's records" "RQFLAG-1 RQPRNT-1" "$(_rec '[.answers[] | select(.state == "holds" and (.id | startswith("RQ"))) | .id] | unique | join(" ")')"
assert_eq "[DR5] ...and on each part it finds right, its status on design's own record (audit A2: no notes)" "DSDECI-1 DSFLAG-1 DSPRNT-1 DSSTEP-1" \
    "$(_rec '[.answers[] | select(.state == "holds" and .by == "design" and (.id | startswith("DS"))) | .id] | unique | join(" ")')"

# ── DR2 / DR3 ────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=3
W=($'```acceptance\nDSNEW-1[code]: a thing\n```')
_o="$(_design)"
assert_contains "[DR2] a reply in the old form is a form problem, asked again" "$(_prompt 2)" "line 1: not in the form"
W=($'DSNEWS: proposed — a thing\ntype: spec\n\nDSNSTP: proposed — a step\ntype: step')
_o="$(_design)"
assert_contains "[DR3] a SPEC with no status is asked again, naming it" "$(_prompt 2)" "DSNEWS is a SPEC with no status"
assert_contains "[DR3] ...a step with no areas or serves too" "$(_prompt 2)" "DSNSTP is a step: areas:"
assert_eq "[DR3] ...still wrong after the one re-ask: unusable, nothing of it written" "unusable|0" "$_o|$(_rec '[.records[] | select(.id | startswith("DSNEWS"))] | length')"

W=($'DSNWRK: proposed — a step\ntype: step\nareas: scripts/zbuild\nserves: DSFLAG-1')
_o="$(_design)"
assert_contains "[#2918] [DR3] ...a step naming no piece of work too" "$(_prompt 2)" "DSNWRK is a step: work: <each piece of code it adds or changes> — serves <the SPECs it serves>"
W=($'DSFLAG-1: proposed — the code already does it\ntag: [done]\nevidence: a.sh | x' $'DSFLAG-1: proposed — the code already does it\ntype: nonsense')
_o="$(_design)"
assert_contains "[DR10] a SPEC's tag edited to no status is asked again, naming it" "$(_prompt 2)" "DSFLAG-1 is a SPEC with no status"
assert_eq "[DR10] ...a part's type edited to none of the six, still wrong: unusable, the part as it was" "unusable|spec|" \
    "$_o|$(_rec '.records[] | select(.id == "DSFLAG-1") | "\(.fields.type)|\(if .fields.tag == "[done]" then "[done]" else "" end)"')"

# ── DR5 ──────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=4
W=($'DSPRNT-1: proposed — the kept value is printed\nparts: When: the run starts with --flag 7\nparts: Then: flag: 7 is printed, try 4')
V=($'RQFLAG-1: holds — covered by DSFLAG-1\n\nDSVCOV: open — RQPRNT-1 asks for the value printed; no SPEC says when — ACCEPTED IF: a SPEC says the value is printed after the banner\ncheck: uncovered\nabout: RQPRNT-1\nquote: Print its value when set.\n\nDSFLAG-1: holds — it holds\n\nDSPRNT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSDECI-1: holds — it holds')
_o="$(_design)"
assert_eq "[DR5] a finding of the validator: open, of design's, about the requirement; the try unusable" "unusable|open|validator:uncovered|RQPRNT-1" \
    "$_o|$(_rec '[.records[] | select(.kind == "finding" and .fields.check == "validator:uncovered")][0] | "\(.state)|\(.fields.check)|\(.fields.about)"')"
export ZBUILD_STAGE_TRY=5
W=($'DSPRNT-1: proposed — the kept value is printed\nparts: When: the run starts with --flag 7\nparts: Then: flag: 7 is printed, try 5')
V=($'RQFLAG-1: holds — covered by DSFLAG-1\n\nRQPRNT-1: holds — covered by DSPRNT-1\n\nDSFLAG-1: holds — it holds\n\nDSPRNT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSDECI-1: holds — it holds')
_o="$(_design)"
assert_eq "[DR5] a finding it does not raise again is closed (the validator closes its own)" "pass|closed" \
    "$_o|$(_rec '[.records[] | select(.kind == "finding" and .fields.check == "validator:uncovered")][0].state')"
export ZBUILD_STAGE_TRY=6
W=($'DSPRNT-1: proposed — the kept value is printed\nparts: When: the run starts with --flag 7\nparts: Then: flag: 7 is printed, try 6')
V=($'RQFLAG-1: holds — covered by DSFLAG-1\n\nDSVNON: open — nothing a test could observe shows it — ACCEPTED IF: it says what is printed\ncheck: none\nabout: RQPRNT-1\nquote: Print its value when set.\n\nDSFLAG-1: holds — it holds\n\nDSPRNT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSDECI-1: holds — it holds')
_o="$(_design)"
assert_eq "[DR5] a requirement no test could observe: a finding left open, about it; design stops nothing itself (audit C3)" "fail|open|RQPRNT-1" \
    "$_o|$(_rec '[.records[] | select(.kind == "finding" and .fields.check == "validator:none")][0] | "\(.state)|\(.fields.about)"')"
export ZBUILD_STAGE_TRY=7
W=($'DSPRNT-1: proposed — the kept value is printed\nparts: When: the run starts with --flag 7\nparts: Then: flag: 7 is printed, try 7')
V=($'RQFLAG-1: holds — covered by DSFLAG-1\n\nDSVCOV: open — no SPEC — ACCEPTED IF: one does\ncheck: uncovered\nabout: RQPRNT-1\nquote: words the requirement never wrote\n\nDSFLAG-1: holds — it holds\n\nDSPRNT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSDECI-1: holds — it holds')
_o="$(_design)"
# Decision: kept unchecked — the finding is kept, marked unchecked; the plan fails its check until it is judged again.
assert_eq "[DR5] a quote that is not in what it is about: asked again, then kept unchecked (unusable)" "unusable|1" \
    "$_o|$(_rec '[.records[] | select(.kind == "finding" and (.fields.unchecked // "") != "" and .state == "open")] | length')"

# ── DR6 ──────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=8
# test-author raises a finding about DSFLAG-1, by its own writer.
_tf=""; ( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _tf "$ART/test-author-output.json" test-author finding TAFLAG "DSFLAG-1 cannot be tested as written" '{ "about": "DSFLAG-1", "fix": "design-part"}' > /dev/null )
# Records reach a stage only through the input index (audit B: F29).
_IX+=("test_author_records=$ART/test-author-output.json"); zb_test_stage_index "$FIX/state/stage-inputs.json" "${_IX[@]}"
# The check could not judge RQPRNT-1 at try 7: its finding stands until design
# answers it and the check judges it again (#2775).
W=($'TAFLAG-1: fixed — DSFLAG-1 now says what a test sees\n\nDSVNON-1: wrong — DSPRNT-1 says what is printed: flag: 7 is printed')
V=($'RQFLAG-1: holds — covered by DSFLAG-1\n\nRQPRNT-1: holds — covered by DSPRNT-1\n\nDSFLAG-1: holds — it holds\n\nDSPRNT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSDECI-1: holds — it holds\n\nDSVCOV-2: closed — a SPEC covers it\nquote: record: DSPRNT-1 | the kept value is printed')
_o="$(_design)"
assert_contains "[DR6] the finding another stage raised about design's part is shown to it" "$(_prompt 1)" "- TAFLAG-1 (answer this): DSFLAG-1 cannot be tested as written; about DSFLAG-1"
assert_eq "[DR6] ...and its answer is kept in design's records" "fixed" "$(_rec '[.answers[] | select(.id == "TAFLAG-1")][0].state')"
# ADR-068 §6: the finding kept unchecked at try 7 is judged by the check, by the rules every check holds, though nothing else is judged.
assert_contains "[DR5] the next try's check is shown the finding kept unchecked, to answer" "$(_prompt 2)" "- DSVCOV-2 (answer this)"
assert_eq "[DR5] ...closed with a quote that shows it cannot happen, it no longer stands" "no" \
    "$(_rec '[.records[] | select(.id == "DSVCOV-2")][0] | if .state | IN("open", "confirmed") then "yes" else "no" end')"

# ── DR8 ──────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=9
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _tf "$ART/lens-scope-output.json" lens-scope finding LSSCOP "DSPRNT-1 prints more than asked" '{"type":"finding","severity":"medium","introduced":true,"about": "DSSTEP-1", "fix": "design-part", "outcome": "no case of it happens"}' >/dev/null )
# Records reach a stage only through the input index (audit B: F29).
_IX+=("lens_scope_records=$ART/lens-scope-output.json"); zb_test_stage_index "$FIX/state/stage-inputs.json" "${_IX[@]}"
W=('LSSCOP-1: wrong — the issue asks for the value printed')
_o="$(_design)"
assert_eq "[DR8] an answer to a lens's finding does not stop design's take" "pass" "$_o"
assert_eq "[DR8] ...it is in design's records, where the lens's check reads it" "wrong|the issue asks for the value printed" \
    "$(_rec '[.answers[]? | select(.id == "LSSCOP-1")][-1] | "\(.state)|\(.text)"')"

# ── DR10 ─────────────────────────────────────────────────────────────────────
cp "$ART/lens-scope-output.json" "$TEST_TEMP_DIR/ls.keep"
printf '%s' '{"output":1,"by":"lens-scope","records":[' > "$ART/lens-scope-output.json"
_o="$(_design)"
assert_eq "[DR10] a records file of a lens's design cannot read: broken, no writing call" "broken|0" "$_o|$(grep -c 'Your job: write the plan' "$P")"
assert_contains "[DR10] ...naming that file" "$(jq -r '.reason // ""' "$ART/design-output.json" 2>/dev/null)" "$ART/lens-scope-output.json"
cp "$TEST_TEMP_DIR/ls.keep" "$ART/lens-scope-output.json"

# ── DR7 ──────────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
# shellcheck source=../../scripts/lib/earlier-output.sh
source "$REPO_ROOT/scripts/lib/earlier-output.sh"
# shellcheck source=../../plugins/agent/design/lib/reader.sh
source "$REPO_ROOT/plugins/agent/design/lib/reader.sh"
export ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/idx.json"
zb_test_stage_index "$ZBUILD_STAGE_INPUTS" "design_records=$REC" "intake_records=$REQF"
assert_eq "[DR7] the contract is design's records, found by what they hold" "$REC" "$(earlier_acceptance_contract "$ART")"
assert_eq "[DR7] the SPEC ids, in order" "DSFLAG-1 DSPRNT-1" "$(acceptance_list_spec_ids "$REC" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "[DR7] a SPEC's status, words and covers" "code|the --flag option is read and kept|RQFLAG-1" \
    "$(acceptance_spec_status "$REC" DSFLAG-1)|$(acceptance_spec_text "$REC" DSFLAG-1)|$(acceptance_spec_covers "$REC" DSFLAG-1)"
_pp=(); acceptance_spec_parts_v _pp "$REC" DSPRNT-1
assert_eq "[DR7] its parts, as the shared reader labels them" $'When\tthe run starts with --flag 7|Then 1\tflag: 7 is printed, try 7' "$(IFS='|'; printf '%s' "${_pp[*]}")"
assert_eq "[DR7] the wiring, and the steps' areas" "scripts/zbuild|scripts/zbuild" \
    "$(acceptance_list_wiring "$REC")|$(_sa=(); zb_design_step_areas_v _sa "$REC"; printf '%s' "${_sa[*]}")"

# ── DR11 ─────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=20
_hold11=$'RQFLAG-1: holds — covered by DSFLAG-1\n\nRQPRNT-1: holds — covered by DSPRNT-1\n\nDSPRNT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSDECI-1: holds — it holds'
W=('DSFLAG-1: proposed — the --flag option is read and kept for the run')
V=("$_hold11"$'\n\nDSVNAK: open — DR11: nothing in the issue asks for the value to be kept — ACCEPTED IF: a requirement asks for it\ncheck: not-asked\nabout: DSFLAG-1\nquote: option is read and kept')
_o="$(_design)"
_f11="$(_rec '[.records[] | select(.kind == "finding" and .state == "open" and (.text | contains("DR11")))][0].id')"
assert_eq "[DR11] (setup) the validator's finding about DSFLAG-1 is open" "yes" "$([[ -n "$_f11" && "$_f11" != null ]] && echo yes || echo no)"
export ZBUILD_STAGE_TRY=21
W=("$_f11: wrong — RQFLAG-1 asks for the flag to be read and kept, in its own words")
V=("$_hold11"$'\n\nDSFLAG-1: holds — it holds')
_o="$(_design)"
_v11="$(tr -s '[:space:]' ' ' < "$P" | awk 'BEGIN{RS="\x1e"} /You are checking whether a PLAN/' )"
assert_contains "[DR11] the part unchanged, the answer unseen: the validator is shown its finding" "$_v11" "DR11: nothing in the issue asks for the value to be kept"
assert_contains "[DR11] ...and design's answer" "$_v11" "RQFLAG-1 asks for the flag to be read and kept, in its own words"
assert_eq "[DR11] accepting it, the validator closes the finding; design passes" "pass|closed" \
    "$_o|$(_rec '.records[] | select(.id == "'"$_f11"'") | .state')"

# ── DR12 ─────────────────────────────────────────────────────────────────────
# The validator's finding about RQPRNT-1, by its own writer, while RQPRNT-1 holds.
( source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
  zb_stage_findings_set "$REC" design DSVUNC "validator:uncovered" "requirement" $'RQPRNT-1\x1fDR12: no SPEC says when the value is printed' keep ) > /dev/null 2>&1
_f12="$(_rec '[.records[] | select(.kind == "finding" and .state == "open" and (.text | contains("DR12")))][0].id')"
assert_eq "[DR12] (setup) the validator's finding about RQPRNT-1 is open" "yes" "$([[ -n "$_f12" && "$_f12" != null ]] && echo yes || echo no)"
export ZBUILD_STAGE_TRY=22
W=("$_f12: wrong — DSPRNT-1 says the value is printed when the run starts")
V=("$_hold11"$'\n\nDSFLAG-1: holds — it holds')
_o="$(_design)"
_v12="$(tr -s '[:space:]' ' ' < "$P" | awk 'BEGIN{RS="\x1e"} /You are checking whether a PLAN/')"
assert_contains "[DR12] nothing changed, the answer unseen: the validator is shown its finding" "$_v12" "DR12: no SPEC says when the value is printed"
assert_contains "[DR12] ...and design's answer" "$_v12" "DSPRNT-1 says the value is printed when the run starts"
assert_eq "[DR12] accepting it, the validator closes the finding" "closed" "$(_rec '.records[] | select(.id == "'"$_f12"'") | .state')"

# ── DR9 ──────────────────────────────────────────────────────────────────────
# Each read in a process of its own, as a run's stages are; jq counted there.
_D9="$TEST_TEMP_DIR/dr9"; mkdir -p "$_D9/state/runtime"
_r9() {   # <records> — "<jq calls>|<the SPECs read>" in a fresh process
    : > "$_D9/calls"
    ZBUILD_STATE_DIR="$_D9/state" C9="$_D9/calls" bash -c 'source "$1/plugins/agent/design/lib/reader.sh"
        jq() { printf "x\n" >> "$C9"; command jq "$@"; }
        zb_design_load "$2"; printf "%s|%s" "$(grep -c . "$C9")" "${_ZBD_SPECS[*]}"' _ "$REPO_ROOT" "$1"
}
_REC9="$(ZBUILD_RUN_ID=dr9 ZBUILD_STAGE_TRY=1 zb_test_design "$_D9" $'DSONE: proposed — one\ntype: spec\ntag: doc\nrequirements: RQONE-1')"
assert_eq "[DR9] the first stage to read the design runs its one jq" "1|DSONE-1" "$(_r9 "$_REC9")"
assert_eq "[DR9] ...a later stage reads the same design with none" "0|DSONE-1" "$(_r9 "$_REC9")"
# #2754: its verdict, written again over the same records, is not its design.
( source "$REPO_ROOT/scripts/lib/stage-result.sh"; stage_result_write "$_REC9" fail "said again" '{"n":2}' > /dev/null )
assert_eq "[DR9] (setup) the verdict changed" "fail" "$(jq -r .outcome "$_REC9" 2>/dev/null)"
assert_eq "[DR9] ...and after a new verdict over the same records, with none (#2754)" "0|DSONE-1" "$(_r9 "$_REC9")"
ZBUILD_RUN_ID=dr9 ZBUILD_STAGE_TRY=2 zb_test_design "$_D9" $'DSTWO: proposed — two\ntype: spec\ntag: doc\nrequirements: RQONE-1' > /dev/null
assert_eq "[DR9] a design that changed is read afresh" "1|DSONE-1 DSTWO-1" "$(_r9 "$_REC9")"
# A large design (its file over 16 KB): a later stage still reads it with no
# program at all — no jq, and no cksum for the cache's key.
_big=""; for _i in $(seq 1 60); do _big+=$'\n\n'"DSBG$(printf '%02d' "$_i" | tr 0-9 A-J): proposed — $(printf 'a long requirement text %.0s' {1..12})"$'\ntype: spec\ntag: doc\nrequirements: RQONE-1'; done
_REC9B="$(ZBUILD_RUN_ID=dr9b ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/dr9b" "${_big:2}")"
_r9b() { : > "$_D9/calls"
    ZBUILD_STATE_DIR="$_D9/state" C9="$_D9/calls" bash -c 'source "$1/plugins/agent/design/lib/reader.sh"
        jq() { printf "x\n" >> "$C9"; command jq "$@"; }; cksum() { printf "x\n" >> "$C9"; command cksum "$@"; }
        zb_design_load "$2"; printf "%s|%s" "$(grep -c . "$C9")" "${#_ZBD_SPECS[@]}"' _ "$REPO_ROOT" "$1"; }
_r9b "$_REC9B" > /dev/null
assert_eq "[DR9] ...a large design too: no program at all (no cksum for its key)" "$(( $(wc -c < "$_REC9B") > 16384 ))|0|60" "1|$(_r9b "$_REC9B")"

# ── DR10 (review on #2725) ───────────────────────────────────────────────────
# A records file design reads that cannot be read stops design's take, named:
# never blamed on design's own records. Since audit D2/D3 that is hydrate's
# file of the issue's texts.
_D10="$TEST_TEMP_DIR/dr10"; mkdir -p "$_D10"; printf '{"records": [' > "$_D10/hydrate-output.json"
_e10="$(ZB_TEST_INTAKE_RECORDS="$_D10/intake-output.json" ZBUILD_RUN_ID=dr10 ZBUILD_STAGE_TRY=1 \
    zb_test_design "$_D10" $'DSONE: proposed — one\ntype: spec\ntag: doc\nrequirements: RQONE-1' 2>&1 >/dev/null)"
assert_contains "[DR10] a records file design reads that cannot be read is named" "$_e10" "hydrate-output.json cannot be read"

# ── DR13 ─────────────────────────────────────────────────────────────────────
_v13=$'RQFLAG-1: holds — covered by DSFLAG-1\n\nDSVCOV: open — RQPRNT-1 is not covered — ACCEPTED IF: a SPEC says the value is printed\ncheck: uncovered\nabout: RQPRNT-1\nquote: Print its value when set.\n\nDSFLAG-1: holds — it holds\n\nDSPRNT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSDECI-1: holds — it holds'
_q13='select(.kind == "finding" and .fields.check == "validator:uncovered" and ((.history // [])[0].quote // .fields.quote) == "Print its value when set.")'
_unc() { _rec "[.records[] | $_q13 | \"\\(.id)=\\(.state)\"] | join(\" \")"; }
_u0="$(_rec "[.records[] | $_q13][0].id")"
export ZBUILD_STAGE_TRY=30
W=($'DSPRNT-1: proposed — the kept value is printed\nparts: When: the run starts with --flag 7\nparts: Then: flag: 7 is printed, try 30'); V=("$_v13")
_design > /dev/null
assert_eq "[DR13] the closed finding raised again (the same claim, in other words): a new record, the closed one as it was" "2|closed|open" \
    "$(_rec "[.records[] | $_q13] | length")|$(_rec '.records[] | select(.id == "'"$_u0"'") | .state')|$(_rec "[.records[] | $_q13 | select(.id != \"$_u0\")][0].state")"
_u0="$(_rec "[.records[] | $_q13 | select(.state == \"open\")][0].id")"
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_move "$REC" design "$_u0" overturned '{"text": "overturned"}' > /dev/null ) || echo "fixture: the move to overturned was refused" >&2
export ZBUILD_STAGE_TRY=31
W=($'DSPRNT-1: proposed — the kept value is printed\nparts: When: the run starts with --flag 7\nparts: Then: flag: 7 is printed, try 31'); V=("$_v13")
_design > /dev/null
assert_eq "[DR13] raised again after it was overturned: a new record, the overturned one as it was" "3|overturned|open" \
    "$(_rec "[.records[] | $_q13] | length")|$(_rec '.records[] | select(.id == "'"$_u0"'") | .state')|$(_rec "[.records[] | $_q13 | select(.state == \"open\")][0].state")"

# ── DR14 ─────────────────────────────────────────────────────────────────────
assert_contains "[DR14] the writing call is told the code each type gives" "$(_prompt 1)" "The title's code is DSTITL, every decision's DSDECI, every step's DSSTEP, the wiring's DSWIRE and every check it supersedes DSSUPR"

print_test_results
exit $((FAIL > 0))
