#!/usr/bin/env bash
# tests/unit/call-tier-limits-test.sh — each model call of a stage runs at the
# tier and within the limits its stage file names for it (audit E, decided with
# the user 2026-12-15; ADR-017 §12, ADR-018).
#
# Why: intake's repository check reads the code at T2 for up to 600s and many
# turns, while its writing call and words check answer from the issue at T1 in
# 120s and one turn. A stage file named each call's tools and persona, but only
# one tier and one set of limits for the whole stage.
#
# CT1 [change] a call the stage file's tiers: names runs at that tier; every
#              other call at the stage's tier_default; the operator's env
#              override still wins
# CT2 [change] a call the stage file's limits: names gets its time and turn
#              limits; every other call the stage's
# CT3 [change] validate_manifest refuses a tiers: or limits: entry for a call
#              calls: does not list, a tier that is not T0–T4, and a limit that
#              is not a whole number
# CT4 [change] the prompt of a call with its own limits says them in its
#              budget line; the stage's own call says the stage's
# CT5 [change] (audit E, SRE review) intake's stage limit in simple.yaml holds
#              every call it may make: the writing call and words check, a
#              second turn of each, and the repository check, each asked again
#              once, at their own limits
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "each call's tier and limits from its stage file (audit E)"
setup_test_env "call-tier-limits"
unset ZBUILD_ROUTE_CALL ZBUILD_CALL_LIMITS ZBUILD_ROUTER_TIMEOUT ZBUILD_ROUTER_MAX_TURNS ZBUILD_ROUTER_MAX_TURNS_OVERRIDE ZBUILD_CTL_STAGE_TIER 2>/dev/null || true

# shellcheck source=../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh"
# shellcheck source=../../scripts/lib/tier-resolve.sh
source "$REPO_ROOT/scripts/lib/tier-resolve.sh"
# shellcheck source=../../core/plugin-registry/manifest-validation.sh
declare -F validate_manifest >/dev/null 2>&1 || source "$REPO_ROOT/core/plugin-registry/manifest-validation.sh"
set +e

SF="$TEST_TEMP_DIR/ctl-stage.yaml"
cat > "$SF" <<'EOF'
id: ctl-stage
runs: ctl-stage
calls:
  main: []
  check: []
  repo: [read-files, read-git]
tiers:
  repo: T2
limits:
  repo: {timeout_s: 600, max_turns: 0}
config:
  tier_default: T1
  router:
    timeout_s: 120
    max_turns: 1
EOF
export ZBUILD_STAGE_FILE="$SF" ZBUILD_CURRENT_STAGE=ctl-stage

_tier() { ZBUILD_ROUTE_CALL="$1" resolve_tier ctl-stage "$TEST_TEMP_DIR" 2>/dev/null; }
assert_eq "[CT1] the call tiers: names runs at its tier" "T2" "$(_tier repo)"
assert_eq "[CT1] ...the stage's own call at tier_default" "T1" "$(_tier main)"
assert_eq "[CT1] ...a call tiers: does not name at tier_default" "T1" "$(_tier check)"
assert_eq "[CT1] ...the operator's override still wins" "T3" "$(ZBUILD_CTL_STAGE_TIER=T3 _tier repo)"

_lim() { local s t; ZBUILD_ROUTE_CALL="$1" zb_call_limits_v s t; printf '%s %s' "$s" "$t"; }
assert_eq "[CT2] the call limits: names gets its time and turns" "600 0" "$(_lim repo)"
assert_eq "[CT2] ...the stage's own call the stage's" "120 1" "$(_lim main)"
assert_eq "[CT2] ...a call limits: does not name the stage's" "120 1" "$(_lim check)"

# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
_said=""; zb_call_limits_said_v _said 120 1
export ZBUILD_STAGE_BLOCKS="$TEST_TEMP_DIR/blocks"; mkdir -p "$ZBUILD_STAGE_BLOCKS"
for _b in from-repo previous-work-fresh; do printf 'the %s block\n' "$_b" > "$ZBUILD_STAGE_BLOCKS/$_b.md"; done
printf -- '- Your budget: each model call has %s. Finish well before the limit.\n' "$_said" > "$ZBUILD_STAGE_BLOCKS/rules-fresh.md"
_budget() { ZBUILD_ROUTE_CALL="$1" stage_prompt_compose_parts --fresh $'## What you own\nx\n## What you judge against\ny\n## What you must not do\nz' 2>/dev/null | grep -o 'each model call has [^.]*\.'; }
assert_eq "[CT4] the call with its own limits: its budget line says them" "each model call has 600 seconds, with no limit on turns." "$(_budget repo)"
assert_eq "[CT4] ...the stage's own call says the stage's" "each model call has $_said." "$(_budget main)"

_bad() {   # <tiers block> <limits block> — validate_manifest's rc on a copy
    local f="$TEST_TEMP_DIR/bad.yaml"
    printf 'id: bad\nname: bad\nkind: agent\nversion: 0.1.0\nhooks:\n  run: bad_run\nrequires:\n  core:\n    - router\n    - redaction\ncalls:\n  main: []\n  repo: [read-files]\n%s\n%s\n' "$1" "$2" > "$f"
    validate_manifest "$f" >/dev/null 2>&1; printf '%s' "$?"
}
assert_eq "[CT3] (fixture) a stage file with good tiers: and limits: is valid" "0" "$(_bad $'tiers:\n  repo: T2' $'limits:\n  repo: {timeout_s: 600, max_turns: 0}')"
assert_eq "[CT3] tiers: naming a call calls: does not list is refused" "yes" "$([[ "$(_bad $'tiers:\n  nope: T2' '')" != 0 ]] && echo yes || echo no)"
assert_eq "[CT3] ...a tier that is not T0–T4 is refused" "yes" "$([[ "$(_bad $'tiers:\n  repo: T9' '')" != 0 ]] && echo yes || echo no)"
assert_eq "[CT3] limits: naming a call calls: does not list is refused" "yes" "$([[ "$(_bad '' $'limits:\n  nope: {timeout_s: 600, max_turns: 0}')" != 0 ]] && echo yes || echo no)"
assert_eq "[CT3] ...a limit that is not a whole number is refused" "yes" "$([[ "$(_bad '' $'limits:\n  repo: {timeout_s: soon, max_turns: 0}')" != 0 ]] && echo yes || echo no)"

# ── CT5 ──────────────────────────────────────────────────────────────────────
_IY="$REPO_ROOT/config/stages/intake.yaml"
_call_s="$(awk '/^  router:/ { r = 1; next } r && /^    timeout_s:/ { print $2; exit } r && /^  [^ ]/ { exit }' "$_IY")"
_repo_s="$(awk '/^limits:/ { l = 1; next } l && /^  repo:/ { if (match($0, /timeout_s: *[0-9]+/)) { v = substr($0, RSTART, RLENGTH); sub(/.*: */, "", v); print v }; exit }' "$_IY")"
_stage_s="$(awk '/^intake:/ { i = 1; next } i && /^  timeout_s:/ { print $2; exit } i && /^[^ #]/ { exit }' "$REPO_ROOT/config/templates/simple.yaml")"
assert_eq "[CT5] (fixture) the limits were read" "yes" "$([[ "$_call_s" =~ ^[0-9]+$ && "$_repo_s" =~ ^[0-9]+$ && "$_stage_s" =~ ^[0-9]+$ ]] && echo yes || echo no)"
assert_eq "[CT5] intake's stage limit holds 4 calls and the repository check, each asked again once" "yes" \
    "$(_need=$(( 2 * (4 * ${_call_s:-0} + ${_repo_s:-0}) )); (( ${_stage_s:-0} >= _need )) && echo yes || echo "no: ${_stage_s:-?}s for ${_need}s")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
