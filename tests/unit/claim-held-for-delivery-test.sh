#!/usr/bin/env bash
# tests/unit/claim-held-for-delivery-test.sh — one claim and one status comment
# for the whole run: a CI run that hands its PR off keeps the claim, and the
# deliver job runs under it (#2663; ADR-005, ADR-057).
#
# Why: on #1608 run 46318159393 the pipeline job let go of zbuild:claimed when
# it ended, so the issue was unclaimed while the deliver job worked; the deliver
# job took a claim of its own in a local file with no folder set, wrote `.lock`
# into the checkout, and the engine refused the dirty checkout: no PR.
#
# HD1 [change] in CI, a holder that is this Actions run's own URL is this run's
#              claim (the deliver job takes it); another run's URL is not; a
#              local holder is judged as before
# HD2 [change] a CI run whose pr stage handed delivery off keeps the claim when
#              it ends: the coordinator's release is not called, and the hold is
#              an event naming the issue
# HD3 [guard]  a run that handed nothing off (a local run, a run whose pr stage
#              did not hand off, or one outside CI) releases its claim as before
# HD4 [change] a claim held for delivery is reported as held: post-run takes it
#              off only when the issue's comment still names this run (a run
#              that claimed after delivery released it is never touched)
# HD5 [change] the run's comment shows a held run as delivering, still naming
#              the holder; post-run's finish turns it into the result and drops
#              the holder line
# HD6 [change] the local-file claim with no folder set fails, names the setting,
#              and writes no file
# HD7 [change] the deliver job uses the GitHub label claim, not a local file
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "one claim and one comment for the whole run (#2663)"
setup_test_env "claim-held-for-delivery"
unset NO_GITHUB GITHUB_ACTIONS ZBUILD_PR_HANDOFF
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
_ZBUILD_ROOT="$REPO_ROOT"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/claim/claim.sh
source "$REPO_ROOT/core/claim/claim.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../plugins/agent/pr-delivery/plugin.sh
source "$REPO_ROOT/plugins/agent/pr-delivery/plugin.sh"
# shellcheck source=../../scripts/lib/run-status-comment.sh
source "$REPO_ROOT/scripts/lib/run-status-comment.sh"

CALLS="$TEST_TEMP_DIR/hook-calls"
export ZBUILD_RUN_ID="run-hd-1" ZBUILD_CLAIM_MACHINE_ID="box-1"
_CI=(GITHUB_ACTIONS=true GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=77)
ME="https://github.com/o/r/actions/runs/77"

# _stub <root> <claim reply> — a claim coordinator that logs each hook call.
_stub() {
    local dir="$1/claim-coordinator/stub"
    mkdir -p "$dir"
    printf '%s\n' "$2" > "$dir/reply"
    cat > "$dir/manifest.yaml" <<EOF
id: claim-coordinator-stub
name: Stub claim coordinator
kind: claim-coordinator
version: 0.1.0
hooks:
  claim: stub_claim
  release: stub_release
  heartbeat: stub_heartbeat
  list_claims: stub_list
provides:
  role: claim-coordinator
  alias: stub
EOF
    cat > "$dir/plugin.sh" <<EOF
stub_claim() { printf 'claim %s\n' "\$1" >> "$CALLS"; cat "$dir/reply"; }
stub_release() { printf 'release %s\n' "\$1" >> "$CALLS"; }
stub_heartbeat() { return 0; }
stub_list() { printf '[]\n'; }
EOF
    export ZBUILD_PLUGINS_ROOT="$1"
    : > "$CALLS"; : > "$ZBUILD_EVENTS_JSONL"
    _ZBUILD_CLAIM_ACQUIRED=""
}
_event() { jq -c --arg t "$1" 'select(.type == $t) | .data' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }

# _state <dir> <pr status|none> <handoff|none> — the run's state as its writers
# write it: the runner's stage status, and the pr stage's own result.
_state() {
    local s="$1"; mkdir -p "$s/artifacts"
    printf '{}\n' > "$s/pipeline-state.json"
    [[ "$2" != none ]] && _update_stage_status "$s/pipeline-state.json" pr "$2" >/dev/null 2>&1
    [[ "$3" != none ]] && ( ZBUILD_BRANCH=zbuild/issue-7-ci _pr_delivery_write_result "$s/artifacts" pass "handed off" "" "$3" ) >/dev/null 2>&1
    return 0
}

# ── HD1: this CI run's own holder ───────────────────────────────────────────
_own=""; env "${_CI[@]}" bash -c 'source "$1/scripts/lib/helpers.sh"; _ZBUILD_ROOT="$1"; source "$1/core/claim/claim.sh"; _o=""; _zbuild_claim_own_v _o "$2"; printf "%s" "$_o"' _ "$REPO_ROOT" "$ME" > "$TEST_TEMP_DIR/own" 2>/dev/null || true
assert_eq "[HD1] in CI, this run's own URL is this run's claim" "mine" "$(cat "$TEST_TEMP_DIR/own")"
env "${_CI[@]}" bash -c 'source "$1/scripts/lib/helpers.sh"; _ZBUILD_ROOT="$1"; source "$1/core/claim/claim.sh"; _o=""; _zbuild_claim_own_v _o "$2"; printf "%s" "$_o"' _ "$REPO_ROOT" "https://github.com/o/r/actions/runs/78" > "$TEST_TEMP_DIR/own" 2>/dev/null || true
assert_eq "[HD1] another Actions run's URL is not" "" "$(cat "$TEST_TEMP_DIR/own")"
_own=""; _zbuild_claim_own_v _own "$ME"
assert_eq "[HD1] outside CI a run URL is no local run's claim" "" "$_own"
_own=""; _zbuild_claim_own_v _own "run_id=run-hd-1 machine=box-1 pid=1"
assert_eq "[HD1] a local holder is judged as before (this run's id: mine)" "mine" "$_own"
_stub "$TEST_TEMP_DIR/p1" "$(jq -nc --arg h "$ME" '{acquired:false, holder:$h}')"
_rc=0; env "${_CI[@]}" bash -c 'source "$1/scripts/lib/helpers.sh"; _ZBUILD_ROOT="$1"; source "$1/core/event-bus/event-bus.sh"; source "$1/core/plugin-registry/registry.sh"; source "$1/core/claim/claim.sh"; zbuild_claim_acquire 7 "$2"' _ "$REPO_ROOT" "$TEST_TEMP_DIR/s1" 2>/dev/null || _rc=$?
assert_eq "[HD1] the deliver job takes the label its own run holds" "0" "$_rc"
_stub "$TEST_TEMP_DIR/p1b" "$(jq -nc '{acquired:false, holder:"https://github.com/o/r/actions/runs/78"}')"
_rc=0; env "${_CI[@]}" bash -c 'source "$1/scripts/lib/helpers.sh"; _ZBUILD_ROOT="$1"; source "$1/core/event-bus/event-bus.sh"; source "$1/core/plugin-registry/registry.sh"; source "$1/core/claim/claim.sh"; _zbuild_claim_takeover() { return 1; }; zbuild_claim_acquire 7 "$2"' _ "$REPO_ROOT" "$TEST_TEMP_DIR/s1" 2>/dev/null || _rc=$?
assert_eq "[HD1] a second run, while delivery runs, finds the issue claimed and does not start" "1" "$_rc"

# ── HD2: a hand-off keeps the claim ─────────────────────────────────────────
_release_with() {   # <state dir> <env…> — acquire, then release as the runner does at exit
    local s="$1"; shift
    _stub "$TEST_TEMP_DIR/p-$RANDOM" '{"acquired": true}'
    env "$@" bash -c 'source "$1/scripts/lib/helpers.sh"; _ZBUILD_ROOT="$1"; source "$1/core/event-bus/event-bus.sh"; source "$1/core/plugin-registry/registry.sh"; source "$1/core/claim/claim.sh"; zbuild_claim_acquire 7 "$2" && zbuild_claim_release' _ "$REPO_ROOT" "$s" >/dev/null 2>&1 || true
}
S2="$TEST_TEMP_DIR/s2"; _state "$S2" complete merge
_release_with "$S2" "${_CI[@]}" ZBUILD_PR_HANDOFF=1
assert_eq "[HD2] a CI run that handed off: the claim is taken, never released" "claim 7" "$(cat "$CALLS")"
assert_eq "[HD2] ...and the hold is an event naming the issue" "7" "$(_event pipeline.claim.held_for_delivery | jq -r .issue)"

# ── HD3: no hand-off, no hold ───────────────────────────────────────────────
S3="$TEST_TEMP_DIR/s3"; _state "$S3" complete none
_release_with "$S3" "${_CI[@]}" ZBUILD_PR_HANDOFF=1
assert_eq "[HD3] the pr stage did not hand off: released" "claim 7 release 7" "$(tr '\n' ' ' < "$CALLS" | sed 's/ $//')"
S3b="$TEST_TEMP_DIR/s3b"; _state "$S3b" failed merge
_release_with "$S3b" "${_CI[@]}" ZBUILD_PR_HANDOFF=1
assert_eq "[HD3] the pr stage did not complete: released" "claim 7 release 7" "$(tr '\n' ' ' < "$CALLS" | sed 's/ $//')"
_release_with "$S2" ZBUILD_CLAIM_MACHINE_ID=box-1
assert_eq "[HD3] a local run (no hand-off): released after its PR, as before" "claim 7 release 7" "$(tr '\n' ' ' < "$CALLS" | sed 's/ $//')"
assert_eq "[HD3] ...and no hold is recorded" "" "$(_event pipeline.claim.held_for_delivery)"

# ── HD4: held counts as left ────────────────────────────────────────────────
EV="$TEST_TEMP_DIR/ev4.jsonl"
printf '%s\n' '{"type":"pipeline.claim.acquired","data":{"issue":"7"}}' \
    '{"type":"plugin.release.complete","data":{}}' \
    '{"type":"pipeline.claim.held_for_delivery","data":{"issue":"7"}}' > "$EV"
assert_eq "[HD4] a claim held for delivery is reported as held" "held" "$(rsc_claim_left "$EV")"
printf '%s\n' '{"type":"pipeline.claim.acquired","data":{"issue":"7"}}' '{"type":"plugin.release.complete","data":{}}' > "$EV"
assert_eq "[HD4] a released claim is not left (as before)" "no" "$(rsc_claim_left "$EV")"

# ── HD5: the comment says delivering, then the result ───────────────────────
# shellcheck source=../../scripts/lib/run-status-render.sh
source "$REPO_ROOT/scripts/lib/run-status-render.sh"
S5="$TEST_TEMP_DIR/s5"; mkdir -p "$S5"
EV5="$TEST_TEMP_DIR/ev5.jsonl"
printf '%s\n' \
    '{"type":"pipeline.start","ts":"2026-11-29T22:30:00Z","data":{"run_id":"r5","issue":"7"}}' \
    "$(jq -nc --arg h "$ME" '{type:"pipeline.claim.acquired",ts:"2026-11-29T22:30:01Z",data:{issue:"7",holder:$h}}')" \
    '{"type":"pipeline.end","ts":"2026-11-29T23:54:41Z","data":{"status":"complete","reason":"success"}}' \
    '{"type":"pipeline.claim.held_for_delivery","ts":"2026-11-29T23:54:42Z","data":{"issue":"7"}}' > "$EV5"
_body="$(ZBUILD_STATUS_NOW=2026-11-29T23:55:00Z rsc_render_body "$EV5" "$S5" 2>/dev/null || true)"
assert_contains "[HD5] a held run's comment says it is delivering" "$_body" "**delivering**"
assert_contains "[HD5] ...and still names the holder" "$_body" "<!-- zbuild-holder: $ME -->"
_fin="$(rsc_finalize_body "$_body" success 2>/dev/null)"
assert_contains "[HD5] post-run's finish turns delivering into the result" "$_fin" "**success**"
assert_eq "[HD5] ...and the comment no longer names a holder" "0" "$(grep -c 'zbuild-holder' <<< "$_fin" || true)"

# ── HD6: the local-file claim with no folder ────────────────────────────────
W6="$TEST_TEMP_DIR/w6"; mkdir -p "$W6"
_rc6=0; _out6="$( cd "$W6" && unset ZBUILD_CLAIM_STORE && ZBUILD_CLAIM_BACKEND=local-fs bash -c 'source "$1/scripts/lib/helpers.sh"; _ZBUILD_ROOT="$1"; source "$1/plugins/claim-coordinator/github-labels/plugin.sh"; claim_coordinator_claim 7' _ "$REPO_ROOT" 2>&1 )" || _rc6=$?
assert_eq "[HD6] with no folder set, the local-file claim is not acquired" "no" \
    "$(grep -q '"acquired": *true' <<< "$_out6" && echo yes || echo no)"
assert_contains "[HD6] ...and says which setting is missing" "$_out6" "ZBUILD_CLAIM_STORE"
assert_eq "[HD6] ...and writes no file where it runs" "" "$(ls -A "$W6")"
assert_eq "[HD6] ...and the claim hook fails" "yes" "$([[ "$_rc6" -ne 0 ]] && echo yes || echo no)"

# ── HD7: the deliver job's claim ────────────────────────────────────────────
_dj="$(sed -n '/^  deliver:/,/^  post-run:/p' "$REPO_ROOT/.github/workflows/zbuild-daemon.yml")"
assert_eq "[HD7] the deliver job does not switch to the local-file claim" "0" "$(grep -c 'ZBUILD_CLAIM_BACKEND' <<< "$_dj" || true)"
_pr="$(sed -n '/^  post-run:/,$p' "$REPO_ROOT/.github/workflows/zbuild-daemon.yml")"
assert_contains "[HD7] post-run takes a held claim off only through the holder check" "$_pr" '"${CLAIM_LEFT:-}" == "held"' 

print_test_results
