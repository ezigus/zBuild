#!/usr/bin/env bash
# tests/unit/limit-ids-test.sh — intake sorts a "do not"; a limit's id is one of
# intake's RQ ids, from the one pool, its limit mark saying it is a limit; a
# wrong id is answered with a corrected one (#2603; #2678, ADR-070 §1).
#
# #2533 run 45387034249 stopped at intake: the prompt called a limit "not a
# requirement" yet gave it the requirement prefix, and the model wrote limit
# ids LIMSCOPE-1, LIMIT-OUT1, CONC-1, SCOP-1. #2603 gave limits a prefix of
# their own (LM); #2678 (decided with the user, 2026-12-05) takes it back: a
# limit is a requirement whose limit field is true (ADR-077 §4), so intake's
# records file keeps one prefix.
#
# LI1 [change] the prompts sort a "do not": keep doing → requirement; another
#              issue's note → left out; must not build → LIMIT with an RQ id
# LI2 [change] a LIMIT: line with an RQ id is a limit, beside the requirements
# LI3 [change] a limit whose id has no RQ is asked again, with a corrected id
# LI4 [change] a limit still under an LM id is asked again: it does not start
#              with RQ
# LI5 [change] a limit from the last list under an old LM id is given an RQ
#              id when the list is read (its code, the next number) and shown
#              under it; the LM id is recorded as removed, so it stays taken;
#              a reply writing the old LM id names the renamed limit
# LI5b [change] from then on it is any limit: left out, it is asked again and
#              kept; made a requirement, it keeps its kind or takes a new id
# LI5c [change] its removal goes through the limits' checks: refused while the
#              issue still states it; answered GONE by the check, it is removed
# LI6 [change] a wrong id is answered with what is wrong and a corrected id: a
#              code of 5 letters names its length; LIMIT-OUT1 is never "no id";
#              no message speaks of old numbering or REMOVED lines
# LI7 [change] a rerun shows the last list's limit with its RQ id, and the RQ
#              numbers, so the model keeps it in one call
# LI8 [change] a limit from the last list made a requirement keeps its kind or
#              takes a new id: it is asked again (#2550)
# LI10 [change] a corrected id takes the next free number, never a taken one
# LI11 [change] a number with a leading 0 is named as the fault
# LI12 [change] a line with no id whose text starts with a hyphenated word is
#              told it has no id, not that the word is a bad id
# LI13 [change] limits and requirements are one pool: one id given to both is
#              asked again; a requirement and a limit sharing a code count on
#              (RQCLM-1, RQCLM-2), in one call
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a limit's id is one of intake's RQ ids (#2678)"
setup_test_env "limit-ids"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
set +e

ISSUE_JSON='{"title":"Claim an issue","body":"1. Add the claimed label before the first stage.\n\nDo not build:\n- a check of a CI job status through the GitHub Actions API\n- a do I still hold the claim check before each stage"}'

# _intake_list <out.json> <write reply> <check reply> [<reask reply>] — the list
# intake's own writer builds, with only the model stubbed. Each call's prompt is
# kept as $TEST_TEMP_DIR/ip-<n>.
_intake_list() {
    ( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR"
      # shellcheck source=../../plugins/agent/intake/plugin.sh
      source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      export _LW="$2" _LC="$3" _LR="${4:-}"
      : > "$TEST_TEMP_DIR/ic"
      route_to_model() {
          local n; n=$(( $(grep -c . "$TEST_TEMP_DIR/ic") + 1 )); printf 'x\n' >> "$TEST_TEMP_DIR/ic"
          printf '%s' "$2" > "$TEST_TEMP_DIR/ip-$n"
          if [[ "$2" == *"Your job: check a list of requirements"* ]]; then printf '%s\n' "$_LC"
          elif [[ -n "$_LR" && "$n" -gt 1 ]]; then printf '%s\n' "$_LR"
          else printf '%s\n' "$_LW"; fi
      }
      local _j
      _intake_requirements_json_v _j "$ISSUE_JSON" && printf '%s\n' "$_j" > "$1" ) >/dev/null 2>&1
}

_asks() { cat "$TEST_TEMP_DIR"/ip-* 2>/dev/null | tr -s '[:space:]' ' '; }

print_test_section "LI1: the prompt sorts a do-not"
REQ="$TEST_TEMP_DIR/r1.json"; rm -f "$TEST_TEMP_DIR"/ip-*
_intake_list "$REQ" 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API' 'MISSING: none'
_p1="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/ip-1" 2>/dev/null)"
assert_contains "[LI1] keep doing → a requirement" "$_p1" "REQUIREMENT: RQRULE-1 The old rules keep working"
assert_contains "[LI1] another issue's note → left out" "$_p1" "Leave it out"
assert_contains "[LI1] must not build → a limit with an RQ id" "$_p1" "LIMIT: RQSCOP-1 Do not"

print_test_section "LI2: an RQ limit is a limit"
assert_eq "[LI2] the list holds the RQ limit, marked a limit" "true" "$(jq -r '.requirements[] | select(.id == "RQNCI-1") | .limit' "$REQ" 2>/dev/null)"
assert_eq "[LI2] ...and the RQ requirement" "RQCLM-1" "$(jq -r '[.requirements[] | select(.limit != true) | .id] | join(",")' "$REQ" 2>/dev/null)"

print_test_section "LI3-LI4: a wrong prefix is asked again"
REQ="$TEST_TEMP_DIR/r3.json"; rm -f "$TEST_TEMP_DIR"/ip-*
_intake_list "$REQ" 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: CONC-1 Do not build a check of a CI job status through the GitHub Actions API' 'MISSING: none' 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API'
assert_contains "[LI3] a limit's id with no RQ is asked again, with the corrected id" "$(_asks)" "CONC-1 does not start with RQ — write it as RQCONC-1"
REQ="$TEST_TEMP_DIR/r4.json"; rm -f "$TEST_TEMP_DIR"/ip-*
_intake_list "$REQ" 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: LMNCI-1 Do not build a check of a CI job status through the GitHub Actions API' 'MISSING: none' 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API'
assert_contains "[LI4] a limit's id under LM is asked again" "$(_asks)" "LMNCI-1 does not start with RQ"
assert_eq "[LI4] ...and the answer under RQ is the list" "RQNCI-1" "$(jq -r '[.requirements[] | select(.limit == true) | .id] | join(",")' "$REQ" 2>/dev/null)"

print_test_section "LI6: the messages"
REQ="$TEST_TEMP_DIR/r6.json"; rm -f "$TEST_TEMP_DIR"/ip-*
_intake_list "$REQ" 'REQUIREMENT: RQCLAIM-1 Add the claimed label before the first stage.
LIMIT: LIMIT-OUT1 Do not build a check of a CI job status through the GitHub Actions API' 'MISSING: none' 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API'
_a6="$(_asks)"
assert_contains "[LI6] a 5-letter code is named, with a corrected id" "$_a6" "RQCLAIM-1's code CLAIM has 5 letters; it needs 3 or 4"
assert_contains "[LI6] ...the corrected id has one prefix (review on PR #2604)" "$_a6" "for example RQCLM-1"
assert_contains "[LI6] LIMIT-OUT1 is not in the id form, with an example" "$_a6" "LIMIT-OUT1 is not in the id form"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it says: $3"; else assert_pass "$1"; fi; }
_lacks "[LI6] ...never 'has no id'" "$_a6" "has no id"
REQ="$TEST_TEMP_DIR/r6b.json"; rm -f "$TEST_TEMP_DIR"/ip-*
_intake_list "$REQ" 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: CONC-1 Do not build a check of a CI job status through the GitHub Actions API' 'MISSING: none' 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API'
_lacks "[LI6] ...nothing about REMOVED lines or old numbering" "$(_asks)" "REMOVED line"

print_test_section "LI5: a limit with an old LM id"
PREV5='{"requirements":[{"id":"RQCLM-1","text":"Add the claimed label before the first stage."},{"id":"LMNCI-1","text":"Do not build a check of a CI job status through the GitHub Actions API","limit":true}]}'
# _lm5 <label> <issue json> <write reply> <reask reply> [check reply] — intake with
# PREV5 as its last list; prompts in ip<label>-<n>, the list in r<label>.json.
_lm5() {
    ( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" ZBUILD_RUN_ID="limit-ids-$1"
      source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      export _INTAKE_PREV_REQ_JSON="$PREV5" _W="$3" _R="$4" _C="${5:-MISSING: none}" _L="$1"
      : > "$TEST_TEMP_DIR/ic$1"
      _route_call_claude() {   # the model, at our innermost wrapper (ADR-012)
          local n; n=$(( $(grep -c . "$TEST_TEMP_DIR/ic$_L") + 1 )); printf 'x\n' >> "$TEST_TEMP_DIR/ic$_L"
          printf '%s' "$2" > "$TEST_TEMP_DIR/ip$_L-$n"
          if [[ "$2" == *"Your job: check a list"* ]]; then _ROUTE_RESPONSE="$_C"
          elif [[ "$n" -gt 1 ]]; then _ROUTE_RESPONSE="$_R"; else _ROUTE_RESPONSE="$_W"; fi
          return 0
      }
      _j=""; _intake_requirements_json_v _j "$2" && printf '%s\n' "$_j" > "$TEST_TEMP_DIR/r$1.json"
      printf '%s' "${_INTAKE_REQ_CHANGES:-}" > "$TEST_TEMP_DIR/chg$1.json" ) >/dev/null 2>&1
}
_KEPT=$'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.\nLIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API'
_ISSUE_LIMIT='{"title":"Claim an issue","body":"1. Add the claimed label before the first stage.\n\nDo not build a check of a CI job status through the GitHub Actions API."}'
_lm5 5 "$_ISSUE_LIMIT" "$_KEPT" "$_KEPT"
assert_contains "[LI5] the last list shows the LM limit under an RQ id" "$(cat "$TEST_TEMP_DIR/ip5-1" 2>/dev/null)" "LIMIT: RQNCI-1 Do not build a check"
assert_eq "[LI5] kept under it, a limit, in one call" "true|2" "$(jq -r '.requirements[] | select(.id == "RQNCI-1") | .limit' "$TEST_TEMP_DIR/r5.json" 2>/dev/null)|$(grep -c . "$TEST_TEMP_DIR/ic5" 2>/dev/null)"
assert_eq "[LI5] ...and the LM id is recorded as removed, so it stays taken" "LMNCI-1" "$(jq -r '[.removed[]?.id] | join(",")' "$TEST_TEMP_DIR/r5.json" 2>/dev/null)"
assert_eq "[LI5] the rename is no change to the list: nothing added, nothing removed" '{"added":[],"removed":[]}' "$(jq -c '{added: [.added[]?.id], removed: [.removed[]?.id]}' "$TEST_TEMP_DIR/chg5.json" 2>/dev/null)"

( source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _ireq_prev_load '{"requirements":[{"id":"RQNCI-1","text":"Report the CI status."},{"id":"LMNCI-1","text":"Do not build a check of a CI job status","limit":true}],"removed":[{"id":"RQNCI-2","text":"old","reason":"gone"}]}'
  printf '%s|%s' "$_IREQ_PREV_IDS" "$_IREQ_PREV_LIMS" ) > "$TEST_TEMP_DIR/li5n" 2>/dev/null
assert_eq "[LI5] the new id is its code's next number, past live and removed ids" "RQNCI-1 RQNCI-3 | RQNCI-3 " "$(cat "$TEST_TEMP_DIR/li5n")"

print_test_section "LI5b-LI5c: from then on, any limit"
_lm5 5b "$_ISSUE_LIMIT" 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.' "$_KEPT"
assert_eq "[LI5b] left out, it is asked again (write, re-ask, check) and kept" "3|RQNCI-1" \
    "$(grep -c . "$TEST_TEMP_DIR/ic5b" 2>/dev/null)|$(jq -r '[.requirements[] | select(.limit == true) | .id] | join(",")' "$TEST_TEMP_DIR/r5b.json" 2>/dev/null)"
_lm5 5e "$_ISSUE_LIMIT" $'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.\nREQUIREMENT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API' "$_KEPT"
assert_contains "[LI5b] made a requirement, it is asked again: a limit keeps its kind" "$(cat "$TEST_TEMP_DIR"/ip5e-2 2>/dev/null | tr -s '[:space:]' ' ')" "RQNCI-1 was a limit in the last list"
_lm5 5c "$_ISSUE_LIMIT" $'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.\nREMOVED: RQNCI-1 — not needed' "$_KEPT"
assert_contains "[LI5c] removing it while the issue still states it is refused" "$(cat "$TEST_TEMP_DIR"/ip5c-2 2>/dev/null | tr -s '[:space:]' ' ')" "RQNCI-1 is still in the issue"
_lm5 5f "$_ISSUE_LIMIT" $'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.\nLIMIT: LMNCI-1 Do not build a check of a CI job status through the GitHub Actions API' "$_KEPT"
assert_eq "[LI5] its old LM id in a reply names the renamed limit: kept once, under RQNCI-1, in one call" "RQNCI-1|2" \
    "$(jq -r '[.requirements[] | select(.limit == true) | .id] | join(",")' "$TEST_TEMP_DIR/r5f.json" 2>/dev/null)|$(grep -c . "$TEST_TEMP_DIR/ic5f" 2>/dev/null)"
_ISSUE_NO_LIMIT='{"title":"Claim an issue","body":"1. Add the claimed label before the first stage."}'
_lm5 5d "$_ISSUE_NO_LIMIT" $'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.\nREMOVED: RQNCI-1 — the issue dropped it' "$_KEPT" $'MISSING: none\nGONE: RQNCI-1 — the issue no longer says it'
assert_contains "[LI5c] the check is asked GONE or STILL for it" "$(cat "$TEST_TEMP_DIR"/ip5d-2 2>/dev/null)" "REMOVED LIMITS"
assert_eq "[LI5c] ...and answered GONE it is removed with its why, in one call" "RQNCI-1|the issue dropped it|2" \
    "$(jq -r '[.removed[]? | select(.id == "RQNCI-1") | "\(.id)|\(.reason)"] | first // empty' "$TEST_TEMP_DIR/r5d.json" 2>/dev/null)|$(grep -c . "$TEST_TEMP_DIR/ic5d" 2>/dev/null)"

# _rerun <label> <prev json> <write reply> — intake on a changed issue with a
# last list; each prompt kept as ip<label>-<n>, the result as r<label>.json.
_rerun() {
    ( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR"
      source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      export _INTAKE_PREV_REQ_JSON="$2" _RW="$3" _RL="$1"
      : > "$TEST_TEMP_DIR/ic$1"
      route_to_model() {
          local n; n=$(( $(grep -c . "$TEST_TEMP_DIR/ic$_RL") + 1 )); printf 'x\n' >> "$TEST_TEMP_DIR/ic$_RL"
          printf '%s' "$2" > "$TEST_TEMP_DIR/ip$_RL-$n"
          if [[ "$2" == *"Your job: check a list"* ]]; then printf 'MISSING: none\n'; else printf '%s\n' "$_RW"; fi
      }
      _j=""; _intake_requirements_json_v _j "${ISSUE_JSON/first stage./first stage, every run.}" && printf '%s\n' "$_j" > "$TEST_TEMP_DIR/r$1.json" ) >/dev/null 2>&1
}
_calls() { grep -c . "$TEST_TEMP_DIR/ic$1" 2>/dev/null; }

print_test_section "LI7: a rerun shows the RQ limit"
_rerun 7 '{"requirements":[{"id":"RQCLM-1","text":"Add the claimed label before the first stage."},{"id":"RQNCI-1","text":"Do not build a check of a CI job status through the GitHub Actions API","limit":true}]}' \
'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage, every run.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API'
assert_contains "[LI7] the last list shows the limit with its RQ id" "$(cat "$TEST_TEMP_DIR/ip7-1" 2>/dev/null)" "LIMIT: RQNCI-1 Do not build"
assert_contains "[LI7] ...and the RQ numbers" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/ip7-1" 2>/dev/null)" "RQNCI 1"
assert_eq "[LI7] kept in one call" "2" "$(_calls 7)"
_lacks "[LI7] ...and limits have no numbers of their own (one pool)" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/ip7-1" 2>/dev/null)" "For limits:"

print_test_section "LI8: a limit made a requirement"
_rerun 8 '{"requirements":[{"id":"RQCLM-1","text":"Add the claimed label before the first stage."},{"id":"RQRULE-1","text":"Do not change the old rules","limit":true}]}' \
'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage, every run.
REQUIREMENT: RQRULE-1 The old rules keep working'
assert_contains "[LI8] asked again: a limit keeps its kind or takes a new id" "$(cat "$TEST_TEMP_DIR"/ip8-* 2>/dev/null | tr -s '[:space:]' ' ')" "RQRULE-1 was a limit in the last list"

print_test_section "LI10-LI11: suggestions"
( source "$REPO_ROOT/scripts/lib/item-ids.sh"
  _v=(); zb_ids_check_v _v "RQLOOP-1 RQLOOP-2" "" "RQLOOP-1 RQLOOP-2 LOOP-2" "" "" RQ 0
  for v in "${_v[@]}"; do printf 'LI10|%s\n' "$(zb_id_plain "$v" requirement)"; done
  _v=(); zb_ids_check_v _v "" "" "RQLOOP-01" "" "" RQ 0
  for v in "${_v[@]}"; do printf 'LI11|%s\n' "$(zb_id_plain "$v" requirement)"; done ) > "$TEST_TEMP_DIR/li10.out" 2>/dev/null
_l10() { grep "^$1|" "$TEST_TEMP_DIR/li10.out" | cut -d'|' -f2- | tr '\n' ' '; }
assert_contains "[LI10] the next free number" "$(_l10 LI10)" "write it as RQLOOP-3"
assert_contains "[LI11] a leading 0 is named" "$(_l10 LI11)" "RQLOOP-01's number starts at 1, with no leading 0"

print_test_section "LI12: a hyphenated first word is no id"
REQ="$TEST_TEMP_DIR/r12.json"; rm -f "$TEST_TEMP_DIR"/ip-*
_intake_list "$REQ" 'REQUIREMENT: Read-only files are never written.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API' 'MISSING: none' 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API'
assert_contains "[LI12] told it has no id" "$(_asks)" "Read-only files are never written.\" has no id"
_lacks "[LI12] ...not that Read-only is a bad id" "$(_asks)" "Read-only is not in the id form"

print_test_section "LI13: one pool"
REQ="$TEST_TEMP_DIR/r13.json"; rm -f "$TEST_TEMP_DIR"/ip-*
_intake_list "$REQ" 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQCLM-1 Do not build a check of a CI job status through the GitHub Actions API' 'MISSING: none' 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQNCI-1 Do not build a check of a CI job status through the GitHub Actions API'
assert_eq "[LI13] one id given to a requirement and a limit is asked again (write, re-ask, check)" "3" "$(grep -c . "$TEST_TEMP_DIR/ic")"
assert_eq "[LI13] ...and the answer keeps them apart" "RQCLM-1|RQNCI-1" "$(jq -r '[.requirements[] | select(.limit != true) | .id] | join(",")' "$REQ" 2>/dev/null)|$(jq -r '[.requirements[] | select(.limit == true) | .id] | join(",")' "$REQ" 2>/dev/null)"
REQ="$TEST_TEMP_DIR/r13b.json"; rm -f "$TEST_TEMP_DIR"/ip-*
_intake_list "$REQ" 'REQUIREMENT: RQCLM-1 Add the claimed label before the first stage.
LIMIT: RQCLM-2 Do not build a check of a CI job status through the GitHub Actions API' 'MISSING: none'
assert_eq "[LI13] a requirement and a limit sharing a code count on in one pool, in one call" "RQCLM-1|RQCLM-2|2" \
    "$(jq -r '[.requirements[] | select(.limit != true) | .id] | join(",")' "$REQ" 2>/dev/null)|$(jq -r '[.requirements[] | select(.limit == true) | .id] | join(",")' "$REQ" 2>/dev/null)|$(grep -c . "$TEST_TEMP_DIR/ic")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
