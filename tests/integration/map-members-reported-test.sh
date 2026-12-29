#!/usr/bin/env bash
# Integration: what each member of a map group did is on the run's status
# comment, and a group whose members did not all finish says so (ADR-064 §3,
# ADR-054 §3).
#
# Why: on #1801 and #1944 (2026-10-28) five of six review lenses ran out of
# time. The status comment had no row for any lens — a map member's events
# carried no seq, so no row opened — and nothing anywhere said the review was
# incomplete; the run read as clean.
#
# MR1 each member has its own row, named <group>.<element> (not an iteration)
# MR2 each member's row shows its own outcome: the records' word for one that
#     finished (audit C4), its own word for one that broke
# MR3 each member's row shows what that member reported
# MR4 the group has a row saying how many members did not finish, and which
# MR5 the run's log says so too
# MR6 a group whose members all finished says that, and the log warns nothing
# SPEC-9 (was the parallel group's, ADR-021; a map's now, ADR-021 §1) the run's
#     log has one line per member, and never a member's raw result
# MR7 a map's events are map.group.* and map.member.dispatch.complete
# MR9 (audit C5 of D-2) a member that finished with something open waiting on
#     it is failed on the run's log, by the one failed rule, naming what
#     waits: never "finished"
# MR10 the group's word is failed when a member failed by the one failed
#     rule (ADR-077), incomplete when one did not finish, else pass; its row
#     shows it
# MR8 (engine-stage-reports SPEC-8's outcome, for a map: a report is not dropped
#     by the kind of group it ran in) a member's owned files reach the run's
#     stage reports, as a loop member's do
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUNNER="$REPO_ROOT/core/pipeline/runner.sh"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "map members on the status comment; an incomplete group says so"
setup_test_env "map-members-reported"

PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_CYCLES_ENABLED=0 ZBUILD_SCOPE_OVERRIDE=1
mkdir -p "$HOME/.zbuild"; printf 'bootstrap' > "$HOME/.zbuild/scope-override-token"

REPO="$(setup_git_temp_repo map-members-reported)"
mkdir -p "$REPO/.zbuild/templates"
cat > "$REPO/.zbuild/templates/map-rows.yaml" <<'EOF'
id: map-rows
extends: simple
flow:
  - lenses
lenses:
  type: map
  elements: [alpha, beta]
  max_parallel: 2
  on_member_error: continue
  aggregate: advisory
EOF
(cd "$REPO" && git add .zbuild && git commit -qm "map-rows template") >/dev/null 2>&1

# A lens stand-in: writes its result and its summary, as the review lens does.
# alpha and beta are stages that run it, each with its own outputs and output
# ids (ADR-054; ADR-077 §D: one stage claims each id).
# MOCK_BETA_OUTCOME says how beta ends.
_d="$PLUGINS_ROOT/agent/mock-lens"; mkdir -p "$_d"; fixture_link_personas "$PLUGINS_ROOT"
cat > "$_d/manifest.yaml" <<'EOF'
id: mock-lens
name: mock lens
kind: agent
version: 0.0.1
hooks:
  run: mock_lens_run
requires:
  core: [redaction]
provides:
  output: 1
outputs:
  - id: STAGE_lens_result
    path: "${artifact_dir}/mock-STAGE.json"
    type: mock-lens.json@1
    format: json
    required: true
    primary: true
  - id: STAGE_lens_summary
    path: "${artifact_dir}/mock-STAGE-summary.md"
    type: mock-lens-summary.md@1
    format: markdown
    required: true
    summary: true
  - id: STAGE_lens_records
    path: "${artifact_dir}/STAGE-output.json"
    type: stage-output.json@1
    format: json
    required: false
id_prefix: PX
records:
  RECS
EOF
# alpha makes a change beta must state its status on (MR9).
for _s in alpha beta; do
    _px=AL; _rc="creates: [change]"; [[ "$_s" == beta ]] && { _px=BE; _rc="answers: [change]"; }
    sed "s/STAGE/$_s/g; s/^id_prefix: PX/id_prefix: $_px/; s/^  RECS/  $_rc/" "$_d/manifest.yaml" > "$TEST_TEMP_DIR/$_s.manifest"
    zb_test_stage_of "$TEST_TEMP_DIR/$_s.manifest" "$_s"
done
cat > "$_d/plugin.sh" <<EOF
mock_lens_run() {
    local _art="\${ZBUILD_ARTIFACT_DIR:-\$(dirname "\$2")/artifacts}" _id="\$ZBUILD_CURRENT_STAGE"
    mkdir -p "\$_art"
    source "$REPO_ROOT/scripts/lib/stage-result.sh"
    local _o=pass _r="\$_id found nothing"
    [[ "\$_id" == beta ]] && { _o="\${MOCK_BETA_OUTCOME:-pass}"; _r="beta ended \$_o"; }
    stage_result_write "\$_art/mock-\$_id.json" "\$_o" "\$_r"
    [[ "\$_id" == alpha ]] && { jq '.data.owned_files = ["src/alpha.sh"]' "\$_art/mock-alpha.json" > "\$_art/a.tmp" && mv "\$_art/a.tmp" "\$_art/mock-alpha.json"; }
    printf '## mock %s — %s\n\n- %s reported this\n' "\$_id" "\$_o" "\$_id" > "\$_art/mock-\$_id-summary.md"
    if [[ "\$_id" == alpha && -n "\${MOCK_ALPHA_CHANGE:-}" ]]; then
        source "$REPO_ROOT/scripts/lib/record-file.sh"; local _c
        zb_rec_new_v _c "\$_art/alpha-output.json" alpha change ALWORK "the change to src/alpha.sh" '{"files":["src/alpha.sh"]}' > /dev/null
    fi
    return 0
}
EOF

source "$REPO_ROOT/scripts/lib/run-status-comment.sh"
export ZBUILD_STATUS_NOW=2026-10-29T12:00:00Z

# _run <case> — one run; leaves the status comment body and the run's log.
_run() {
    local c="$1"
    export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/$c/state" ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/$c/events"
    export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
    mkdir -p "$ZBUILD_STATE_DIR" "$ZBUILD_EVENTS_DIR"
    ( cd "$REPO" && timeout 120 bash "$RUNNER" --template map-rows --goal "map members $c" ) \
        > "$TEST_TEMP_DIR/$c.log" 2>&1 || true
    rsc_render_body "$ZBUILD_EVENTS_JSONL" "$ZBUILD_STATE_DIR" > "$TEST_TEMP_DIR/$c.body" 2>/dev/null || true
}
_row() { grep -F -- "$2" "$TEST_TEMP_DIR/$1.body" || true; }

# ─── one member does not finish ──────────────────────────────────────────────
MOCK_BETA_OUTCOME=timed_out _run incomplete

print_test_section "MR1: a row per member"
alpha="$(_row incomplete '1.1 alpha**')"
beta="$(_row incomplete '1.2 beta**')"
if [[ -n "$alpha" ]]; then assert_pass "[MR1] alpha has its own row"; else assert_fail "[MR1] alpha has its own row" "$(cat "$TEST_TEMP_DIR/incomplete.body")"; fi
if [[ -n "$beta" ]]; then assert_pass "[MR1] beta has its own row"; else assert_fail "[MR1] beta has its own row" "no '1.2 beta' row"; fi
assert_eq "[MR1] a member is not a loop's iteration" "0" "$(grep -c ' · iter ' <<< "$alpha$beta" || true)"

print_test_section "MR2: each row its own outcome"
assert_contains "[MR2] alpha's row: finished (audit C4: never its own pass)" "$alpha" "· **finished**"
assert_contains "[MR2] beta's row: timed_out" "$beta" "· **timed_out**"

print_test_section "MR3: each row what that member reported"
assert_contains "[MR3] alpha's row: alpha's summary" "$alpha" "alpha reported this"
assert_contains "[MR3] beta's row: beta's summary" "$beta" "beta reported this"

print_test_section "MR4: the group's row says the review is incomplete"
group="$(_row incomplete '**1 lenses**')"
assert_contains "[MR4] the group's row says how many did not finish, and which" \
    "$group" "1 of 2 stages did not finish: beta (timed_out)"

print_test_section "SPEC-9: one line per member on the run's log, no raw result"
_log="$(cat "$TEST_TEMP_DIR/incomplete.log")"
assert_eq "[SPEC-9] alpha has one line: finished" "1" "$(grep -cE '^.*✓ alpha — finished' <<< "$_log" || true)"
assert_eq "[SPEC-9] beta has one line: its own word and why" "1" "$(grep -cE '^.*✗ beta — timed_out: beta ended timed_out' <<< "$_log" || true)"
if grep -qE '"result_contract"|"outcome":|"verdict":' <<< "$_log"; then
    assert_fail "[SPEC-9] no member's raw result on the log" "raw JSON found"
else
    assert_pass "[SPEC-9] no member's raw result on the log"
fi

print_test_section "MR7: a map's events are named for the map"
_ev="$TEST_TEMP_DIR/incomplete/events/events.jsonl"
assert_eq "[MR7] the group's start and end are map.group events" "map.group.complete map.group.start" \
    "$(jq -r 'select(.type | startswith("map.group.")) | .type' "$_ev" | sort -u | tr '\n' ' ' | sed 's/ $//')"
assert_eq "[MR7] each member's end is a map.member event" "2" \
    "$(jq -r 'select(.type == "map.member.dispatch.complete") | .type' "$_ev" | wc -l | tr -d ' ')"
assert_contains "[MR7] the log names the map as a map" "$(cat "$TEST_TEMP_DIR/incomplete.log")" "Entering map: lenses"
assert_eq "[MR7] no parallel.* event (the parallel group is gone)" "0" \
    "$(jq -r 'select(.type | startswith("parallel.")) | .type' "$_ev" | wc -l | tr -d ' ')"

print_test_section "MR8: a member's report is recorded, as a loop member's is"
_sr="$(find "$TEST_TEMP_DIR/incomplete/state" -name stage-reports.json 2>/dev/null | sed -n 1p)"
assert_eq "[MR8] alpha's owned files are in the run's stage reports" '["src/alpha.sh"]' \
    "$(jq -c '.owned_files.alpha // empty' "${_sr:-/dev/null}" 2>/dev/null)"

print_test_section "MR5: the run's log says so"
assert_contains "[MR5] the log names the unfinished member" \
    "$(cat "$TEST_TEMP_DIR/incomplete.log")" "1 of 2 stages did not finish: beta (timed_out)"

# ─── every member finishes ───────────────────────────────────────────────────
MOCK_BETA_OUTCOME=fail _run complete
print_test_section "MR6: a group whose members all finished"
assert_contains "[MR6] the group's row says all finished" \
    "$(_row complete '**1 lenses**')" "all 2 stages finished"
assert_eq "[MR6] the log warns nothing" "0" \
    "$(grep -c 'did not finish' "$TEST_TEMP_DIR/complete.log" || true)"

# ─── a member something waits on ─────────────────────────────────────────────
MOCK_ALPHA_CHANGE=1 MOCK_BETA_OUTCOME=pass _run waits
print_test_section "MR9: a member something waits on is failed on the log"
_log9="$(cat "$TEST_TEMP_DIR/waits.log")"
assert_eq "[MR9] beta's line: failed, naming what waits on it" "1" \
    "$(grep -cE '✗ beta — failed — still waiting on it: ALWORK-1' <<< "$_log9" || true)"
assert_eq "[MR9] ...never finished" "0" "$(grep -cE '✓ beta — finished' <<< "$_log9" || true)"
assert_eq "[MR9] alpha, nothing waiting on it, finished" "1" "$(grep -cE '✓ alpha — finished' <<< "$_log9" || true)"


print_test_section "MR10: the group's word, by the one failed rule"
_gv() { jq -r 'select(.type == "map.group.complete") | .data.verdict' "$TEST_TEMP_DIR/$1/events/events.jsonl" 2>/dev/null; }
assert_eq "[MR10] a member something waits on → the group reads failed" "failed" "$(_gv waits)"
_g9="$(_row waits '**1 lenses**')"
assert_contains "[MR10] ...and its row shows it failed" "$_g9" "· **failed**"
assert_eq "[MR10] ...never finished on its row" "0" "$(grep -c '· \*\*finished\*\*' <<< "$_g9" || true)"
assert_eq "[MR10] all finished, nothing waits (beta's own fail not read) → pass" "pass" "$(_gv complete)"
assert_eq "[MR10] a member did not finish → incomplete" "incomplete" "$(_gv incomplete)"

print_test_results
exit $((FAIL > 0))
