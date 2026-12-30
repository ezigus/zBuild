#!/usr/bin/env bash
# tests/unit/limits-test.sh — an item the issue says not to do or build stays
# a limit, in the issue's words, from intake to issue-acceptance (#2550, ADR-069
# §1, ADR-069, ADR-067 §6).
#
# Why: on #1764 run 43735596812 the issue said "Do not build: a check of a CI
# job's status …; a 'do I still hold the claim' check before each stage".
# Intake's check found both items, but its list stored them as "a check of a CI
# job's status …" — a thing to build. Design, which does not read the issue,
# built both, and its coverage check rejected the design: a try lost on words
# the list had dropped.
#
# LM1 [change] intake keeps a "do not" item as a limit — a record, with
#              limit: true, copied as the issue writes it (#2678: the reply
#              form), made by the writing call; one the check finds missing is its finding, which
#              the writing call's second turn answers (audit E, F15)
# LM2 [change] a limit is held to the issue's words as any requirement is:
#              one copied as written ("No other lock is added.") is taken, one
#              reworded ("Never add …") is asked again
# LM3 [change] intake's writing call asks for a limit as a record with limit:
#              true; its check, for a missing one as a finding (F15)
# LM4 [change] the requirement list every stage is shown leaves limits out; the
#              limits list holds them
# LM5 [change] design's script check asks no SPEC for a limit, and refuses a
#              SPEC that covers one
# LM6 [change] design's prompt shows the limits, and says to write no SPEC or
#              step for them
# LM7 [change] design's coverage check is shown the limits, asks no line for
#              them, and is told a SPEC that does what one forbids contradicts it
# LM8 [change] issue-acceptance is shown the limits and answers each: holds, or
#              a broken-limit finding about it, for the code to fix; a limit
#              with no answer is asked again (#2679: records)
# LM9  [change] intake's check cannot remove a limit (#2678: the record form): that
#              line is refused and asked again (lens review on #2550) — the
#              check never changes the list (audit E, F15)
# LM10 [change] an id keeps its kind: a reply that sets a limit's limit field
#              again is asked again
# (LM11 retired, #2679: there are no KEPT:/BROKEN: lines; an answer must name
#  its record — record-reply-test.sh.)
# LM12 [change] intake's summary counts and lists limits apart from requirements
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "a 'do not' item stays a limit (#2550)"
setup_test_env "limits"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
set +e

ISSUE_JSON='{"title":"Claim an issue","body":"1. Add the claimed label before the first stage.\n\nDo not build:\n- a check of a CI job status through the GitHub Actions API\n- a do I still hold the claim check before each stage"}'

# _intake_list <dir> <write reply> <check reply> [<later write reply>] — intake's
# records (<dir>/intake-output.json) as intake writes them, with only the model
# stubbed; a later check answers LOOP_COMPLETE. Each call's prompt is kept as
# $TEST_TEMP_DIR/ip-<n>.
_intake_list() {
    ( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR"
      export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs (ADR-054)
      # shellcheck source=../../plugins/agent/intake/plugin.sh
      source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      export _LW="$2" _LC="$3" _LR="${4:-}"
      : > "$TEST_TEMP_DIR/ic"; rm -f "$TEST_TEMP_DIR/ic-checked"
      route_to_model() {
          [[ "$2" == *"THE REPOSITORY —"* ]] && { zb_test_repo_holds "$2"; return 0; }   # audit E: the repository check finds every requirement still needed
          local n; n=$(( $(grep -c . "$TEST_TEMP_DIR/ic") + 1 )); printf 'x\n' >> "$TEST_TEMP_DIR/ic"
          printf '%s' "$2" > "$TEST_TEMP_DIR/ip-$n"
          if [[ "$2" == *"Your job: check the list of requirements"* ]]; then
              # F15: holds on each requirement shown, beside what it finds.
              if [[ -e "$TEST_TEMP_DIR/ic-checked" ]]; then zb_test_intake_holds "$2"; else : > "$TEST_TEMP_DIR/ic-checked"; printf '%s\n\n' "$_LC"
                  zb_test_intake_holds "$2" | grep -v -F -f <(grep -o '^[A-Z0-9]*-[0-9]*' <<< "$_LC"); fi   # those it did not answer
          elif [[ -n "$_LR" && "$n" -gt 1 ]]; then printf '%s\n' "$_LR"
          else printf '%s\n' "$_LW"; fi
      }
      mkdir -p "$1"; zb_test_intake_blocks "$1" "$ISSUE_JSON"; _intake_requirements_take "$ISSUE_JSON" "$1/intake-output.json" "$1/hydrate-output.json" ) >/dev/null 2>&1
}
_lim() { jq -r --arg i "$2" '.records[] | select(.id == $i) | '"$3" "$1/intake-output.json" 2>/dev/null; }

# ── LM1 / LM3 ────────────────────────────────────────────────────────────────
print_test_section "LM1/LM3: intake keeps a 'do not' item as a limit"
REQ="$TEST_TEMP_DIR/lim1/artifacts"
# The check finds a limit missing (a finding: it never changes the list, audit
# E, F15); the writing call's second turn adds it.
_intake_list "$REQ" $'RQCLM: open — Add the claimed label before the first stage.\nsource: HYTEXT-1:2\n\nRQNCI: open — a check of a CI job status through the GitHub Actions API\nsource: HYTEXT-1:4\nlimit: true' \
$'RQSLIM: open — the list misses a limit — ACCEPTED IF: a limit for it\nkind: finding\ntype: missing\nquote: a do I still hold the claim check before each stage' \
$'RQSTG: open — a do I still hold the claim check before each stage\nsource: HYTEXT-1:5\nlimit: true\n\nRQSLIM-1: fixed — RQSTG is the limit'
assert_eq "[LM1] the write call's limit is a record, marked a limit" "true" "$(_lim "$REQ" RQNCI-1 .fields.limit)"
assert_eq "[LM1] ...in the issue's words, as written" "a check of a CI job status through the GitHub Actions API" "$(_lim "$REQ" RQNCI-1 .text)"
assert_eq "[LM1] a limit the check finds missing is added by the write call, marked a limit" "true" "$(_lim "$REQ" RQSTG-1 .fields.limit)"
assert_eq "[LM1] a requirement is no limit" "null" "$(_lim "$REQ" RQCLM-1 .fields.limit)"
REQR="$REQ/intake-output.json"
_p1="$(tr -s "[:space:]" " " < "$TEST_TEMP_DIR/ip-1" 2>/dev/null)"; _pc="$(tr -s "[:space:]" " " < "$TEST_TEMP_DIR/ip-2" 2>/dev/null)"
assert_contains "[LM3] the write call asks for a limit as a record, marked (#2678)" "$_p1" "a requirement with the line limit: true"
assert_contains "[LM3] the check call asks for a missing limit as a finding (F15)" "$_pc" "something the issue says the change must not build (a limit"

# ── LM2 ──────────────────────────────────────────────────────────────────────
print_test_section "LM2: a limit is the issue's words"
_ij="$ISSUE_JSON"; ISSUE_JSON='{"title":"Claim the release issue","body":"Two runs never write the same issue at once: the run takes the issue claim. No other lock is added."}'
_lk=$'RQCLM: open — Two runs never write the same issue at once: the run takes the issue claim.\nsource: HYTEXT-1:2\n\nRQLCK: open — No other lock is added.\nsource: HYTEXT-1:2\nlimit: true'
REQ2="$TEST_TEMP_DIR/lim2"
_intake_list "$REQ2" "$_lk" 'LOOP_COMPLETE'
assert_eq "[LM2] a limit copied as the issue writes it is taken at once, marked a limit" "true|No other lock is added.|yes" \
    "$(_lim "$REQ2" RQLCK-1 .fields.limit)|$(_lim "$REQ2" RQLCK-1 .text)|$(grep -qF 'Your job: check the list' "$TEST_TEMP_DIR/ip-2" 2>/dev/null && echo yes || echo no)"
REQ2b="$TEST_TEMP_DIR/lim2b"
_intake_list "$REQ2b" "${_lk/No other lock is added./Never add a lock other than the issue claim.}" 'LOOP_COMPLETE' "$_lk"
assert_contains "[LM2] a reworded limit is asked again, as any requirement not in the issue's words" "$(cat "$TEST_TEMP_DIR/ip-2" 2>/dev/null)" "RQLCK is not in the issue's words"
assert_eq "[LM2] ...and the answer copied as written is kept" "No other lock is added." "$(_lim "$REQ2b" RQLCK-1 .text)"
ISSUE_JSON="$_ij"

# ── LM4 ──────────────────────────────────────────────────────────────────────
print_test_section "LM4: the lists"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
_rl="$(acceptance_requirements_list "$REQR")"; _ll="$(acceptance_limits_list "$REQR" 2>/dev/null)"
assert_contains "[LM4] the requirement list holds the requirement" "$_rl" "- RQCLM-1: Add the claimed label"
if [[ "$_rl" == *RQNCI-1* || "$_rl" == *RQSTG-1* ]]; then assert_fail "[LM4] ...and no limit" "$_rl"
else assert_pass "[LM4] ...and no limit"; fi
assert_eq "[LM4] the limits list names each limit by id: its words are its record's, under Records" "RQNCI-1 RQSTG-1" "$_ll"

# ── LM5 ──────────────────────────────────────────────────────────────────────
print_test_section "LM5: design's script check"
( export ZBUILD_CURRENT_STAGE=design; source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
  D="$TEST_TEMP_DIR/d5"; mkdir -p "$D"; export ZBUILD_RUN_ID=lm5 ZBUILD_STAGE_TRY=1
  _design_checks "$(zb_test_design "$D/ok" $'DSCLM: proposed — the label is added before the first stage\ntype: spec\ntag: doc\nrequirements: RQCLM-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')" "$TEST_TEMP_DIR" "$REQR" >/dev/null 2>&1
  printf '%s\n' "${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}" > "$D/ok.v"
  _design_checks "$(zb_test_design "$D/bad" $'DSCLM: proposed — the label is added before the first stage\ntype: spec\ntag: doc\nrequirements: RQCLM-1\n\nDSNCI: proposed — the CI status is read\ntype: spec\ntag: doc\nrequirements: RQNCI-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')" "$TEST_TEMP_DIR" "$REQR" >/dev/null 2>&1
  printf '%s\n' "${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}" > "$D/bad.v" )
_v5="$(cat "$TEST_TEMP_DIR/d5/ok.v" 2>/dev/null)"
if [[ "$_v5" == *"REQUIREMENT_NOT_COVERED RQNCI-1"* || "$_v5" == *"REQUIREMENT_NOT_COVERED RQSTG-1"* ]]; then
    assert_fail "[LM5] no SPEC is asked for a limit" "$_v5"
else assert_pass "[LM5] no SPEC is asked for a limit"; fi
assert_contains "[LM5] a SPEC that covers a limit is refused" "$(cat "$TEST_TEMP_DIR/d5/bad.v" 2>/dev/null)" "LIMIT_COVERED DSNCI-1 RQNCI-1"

# ── LM6 ──────────────────────────────────────────────────────────────────────
print_test_section "LM6: design's prompt"
FIX="$TEST_TEMP_DIR/fix"; mkdir -p "$FIX/state/artifacts"
git -C "$FIX" init -q >/dev/null 2>&1
zb_test_stage_index "$FIX/state/stage-inputs.json" "intake_records=$REQR"
printf 'scope: all\n' > "$FIX/state/scope-manifest.md"
( export ZBUILD_CURRENT_STAGE=design; source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
  route_to_model() { printf '%s' "$2" > "$TEST_TEMP_DIR/design-prompt"; return 1; }
  export ZBUILD_REPO_ROOT="$FIX" ZBUILD_STAGE_INPUTS="$FIX/state/stage-inputs.json" ZBUILD_RUN_ID=lm6 ZBUILD_STAGE_TRY=1
  _design_stage_run_inner "$FIX/state/scope-manifest.md" "$FIX/state/artifacts" ) >/dev/null 2>&1
_dp="$(cat "$TEST_TEMP_DIR/design-prompt" 2>/dev/null)"
assert_eq "[LM6] design's prompt says where its limits are, naming none: Records draws them (records-drawn-once DO6)" "1|0" \
    "$(grep -cx 'They are the requirement records marked limit, under Records.' <<< "$_dp")|$(awk '/^## Records$/{exit} 1' <<< "$_dp" | grep -c 'RQNCI-1')"
assert_contains "[LM6] ...and says to write no SPEC or step for one" "$_dp" "Write no SPEC for a limit"

# ── LM7 ──────────────────────────────────────────────────────────────────────
print_test_section "LM7: design's coverage check"
( export ZBUILD_CURRENT_STAGE=design; source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
  export ZBUILD_RUN_ID=lm7 ZBUILD_STAGE_TRY=1 ZBUILD_REPO_ROOT="$TEST_TEMP_DIR"
  route_to_model() { printf '%s' "$2" > "$TEST_TEMP_DIR/cov-prompt"; printf 'RQCLM-1: holds — covered by DSCLM-1\n\nDSCLM-1: holds — it holds\n'; }
  _d7="$(zb_test_design "$TEST_TEMP_DIR/d7" $'DSCLM: proposed — the label is added before the first stage\ntype: spec\ntag: doc\nrequirements: RQCLM-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"
  _design_validate "$_d7" "$REQR" "" "$(acceptance_limits_list "$REQR")" "" T2
  printf '%s|%s' "$_DESIGN_VAL_OUTCOME" "$(jq '[.records[] | select(.kind == "finding" and .state == "open")] | length' "$_d7")" > "$TEST_TEMP_DIR/cov-out" ) >/dev/null 2>&1
_cp="$(cat "$TEST_TEMP_DIR/cov-prompt" 2>/dev/null)"
assert_contains "[LM7] the check says where the limits are" "$_cp" "contradicts it. They are the requirement records marked limit, under Records."
assert_contains "[LM7] ...and told a SPEC that does what one forbids contradicts it" "$_cp" "does what a limit forbids"
assert_eq "[LM7] an answer with no line for a limit is complete" "|0" "$(cat "$TEST_TEMP_DIR/cov-out" 2>/dev/null)"

# ── LM8 ──────────────────────────────────────────────────────────────────────
print_test_section "LM8: issue-acceptance"
G="$TEST_TEMP_DIR/repo"; mkdir -p "$G/core"
( cd "$G" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'keep\n' > core/a.sh && git add -A && git commit -q -m base
  git checkout -q -b feature && printf 'keep\nci_job_status_check() { :; }\n' > core/a.sh && git commit -qam change ) >/dev/null 2>&1
S="$TEST_TEMP_DIR/ia"; A="$S/artifacts"; IN="$S/inputs/artifacts"; mkdir -p "$A" "$IN"
printf '{}' > "$S/pipeline-state.json"
zb_test_issue_output "$IN" "Add the claimed label. Do not build a check of a CI job status." >/dev/null
ZBUILD_RUN_ID=lm8 ZBUILD_STAGE_TRY=1 zb_test_design "$IN" $'DSCLM: proposed — the label is added before the first stage\ntype: spec\ntag: doc\nrequirements: RQCLM-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' >/dev/null
zb_test_test_run_output "$IN" pass 1 0 >/dev/null
cp "$REQR" "$IN/intake-output.json"   # the run keeps every stage's outputs in one folder
zb_test_stage_index "$S/stage-inputs.json" "hydrate_records=$IN/hydrate-output.json" "intake_records=$IN/intake-output.json" "design_records=$IN/design-output.json" "test_results=$IN/test-output.json"
_ia() {
    ( export ZBUILD_STAGE_INPUTS="$S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$A" ZBUILD_REPO_ROOT="$G" _IA_REPLY="$1" ZBUILD_RUN_ID=limits ZBUILD_STAGE_TRY=1
      export ZBUILD_CURRENT_STAGE=issue-acceptance; unset ZBUILD_STAGE_FILE   # as issue-acceptance runs (ADR-054)
      # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
      source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" >/dev/null 2>&1
      # The first call's prompt: the judging call; a later one sees its holds.
      : > "$TEST_TEMP_DIR/ia-prompt"
      _route_call_claude() { [[ -s "$TEST_TEMP_DIR/ia-prompt" ]] || printf '%s' "${_ROUTE_PROMPT:-$*}" > "$TEST_TEMP_DIR/ia-prompt"; _ROUTE_RESPONSE="$_IA_REPLY"; return 0; }
      rm -f "$A/issue-acceptance-output.json"
      zb_test_dispatch_blocks issue-acceptance "$S" hydrate intake design build test
      cd "$G" && issue_acceptance_run issue-acceptance "$S/pipeline-state.json" ) >/dev/null 2>&1
}
_ia $'RQCLM-1: holds — the label is added\n\nRQNCI-1: holds — no CI check is built\n\nRQSTG-1: holds — kept'
_ip="$(cat "$TEST_TEMP_DIR/ia-prompt" 2>/dev/null)"
_l="$(grep -E '^- RQNCI-1( \([^)]*\))?: ' <<< "$_ip" || true)"
assert_eq "[LM8] issue-acceptance is shown each limit, as one, in Records" "yes|yes" \
    "$([[ "$_l" == "- RQNCI-1 (answer this): a check of a CI job status through the GitHub Actions API;"* ]] && echo yes || echo no)|$([[ "$_l" == *"; limit: true"* ]] && echo yes || echo no)"
assert_contains "[LM8] ...and asked whether the change breaks it" "$_ip" "with type: broken-limit and the limit's id on its about: line"
assert_eq "[LM8] every limit kept: it passes" "pass" "$(jq -r '.outcome' "$A/issue-acceptance-output.json" 2>/dev/null)"
_ia $'RQCLM-1: holds — the label is added\n\nRQSTG-1: holds — kept\n\nIACICK: open — the change adds a CI status check — ACCEPTED IF: no check of a CI job status is built\ntype: broken-limit\nabout: RQNCI-1\nfix: change\nquote: core/a.sh | ci_job_status_check() { :; }'
assert_eq "[LM8] a broken limit fails it" "fail" "$(jq -r '.outcome' "$A/issue-acceptance-output.json" 2>/dev/null)"
assert_eq "[LM8] ...as a finding about the limit, for the code to fix" "RQNCI-1 change" \
    "$(jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | "\(.fields.about) \(.fields.fix)"] | join(";")' "$A/issue-acceptance-output.json" 2>/dev/null)"
_ia $'RQCLM-1: holds — the label is added\n\nRQNCI-1: holds — no CI check is built'
assert_eq "[LM8] a limit with no line: the answer cannot be used" "unusable" "$(jq -r '.outcome' "$A/issue-acceptance-output.json" 2>/dev/null)"

# ── LM9 ──────────────────────────────────────────────────────────────────────
print_test_section "LM9: the check cannot drop a limit"
REQ9="$TEST_TEMP_DIR/lim9"
_intake_list "$REQ9" $'RQCLM: open — Add the claimed label before the first stage.\nsource: HYTEXT-1:2\n\nRQNCI: open — a check of a CI job status through the GitHub Actions API\nsource: HYTEXT-1:4\nlimit: true' \
'RQNCI-1: removed — it is a limit'
assert_contains "[LM9] the check is asked again: it never changes the list, a limit included" "$(grep -l 'check the list' "$TEST_TEMP_DIR"/ip-* | xargs cat 2>/dev/null)" "RQNCI-1: the check never changes the list"
assert_eq "[LM9] ...and the limit stays" "open" "$(_lim "$REQ9" RQNCI-1 .state)"

# ── LM10 ─────────────────────────────────────────────────────────────────────
print_test_section "LM10: an id keeps its kind"
# A record's limit field, once set, is never set again: a reply that tries is asked again.
( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR"
  export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs (ADR-054)
  source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  : > "$TEST_TEMP_DIR/ic10"
  route_to_model() {
      local n; n=$(( $(grep -c . "$TEST_TEMP_DIR/ic10") + 1 )); printf 'x\n' >> "$TEST_TEMP_DIR/ic10"
      printf '%s' "$2" > "$TEST_TEMP_DIR/ip10-$n"
      if [[ "$2" == *"Your job: check the list"* ]]; then printf 'LOOP_COMPLETE\n'
      else printf 'RQNCI-1: open — a check of a CI job status through the GitHub Actions API\nlimit: false\n'; fi
  }
  # A changed issue: an unchanged one keeps the records and asks no model.
  zb_test_intake_blocks "$REQ" "${ISSUE_JSON/first stage./first stage, every run.}"; _intake_requirements_take "${ISSUE_JSON/first stage./first stage, every run.}" "$REQ/intake-output.json" "$REQ/hydrate-output.json" ) >/dev/null 2>&1
assert_contains "[LM10] a limit made a requirement is asked again" "$(cat "$TEST_TEMP_DIR/ip10-2" 2>/dev/null)" "limit of RQNCI-1 is set already"

# ── LM12 ─────────────────────────────────────────────────────────────────────
print_test_section "LM12: intake's summary"
( export ZBUILD_CURRENT_STAGE=intake; source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
  _intake_pass_summary_write "$TEST_TEMP_DIR/intake-summary.md" 1764 "$REQR" "" "t" ) >/dev/null 2>&1
_sm="$(cat "$TEST_TEMP_DIR/intake-summary.md" 2>/dev/null)"
assert_contains "[LM12] the summary counts only the requirements" "$_sm" "1 requirement(s): RQCLM-1"
assert_contains "[LM12] ...and the limits apart" "$_sm" "2 limit(s): RQNCI-1, RQSTG-1"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
