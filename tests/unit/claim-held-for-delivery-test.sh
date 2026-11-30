#!/usr/bin/env bash
# tests/unit/claim-held-for-delivery-test.sh — one claim and one status comment
# for the whole run: a CI run that hands its PR off keeps the claim, the deliver
# job runs under it, and post-run alone releases it (#2663; ADR-005, ADR-057).
#
# Why: on #1608 run 46318159393 the pipeline job let go of zbuild:claimed when
# it ended, so the issue was unclaimed while the deliver job worked; the deliver
# job took a claim of its own in a local file with no folder set, wrote `.lock`
# into the checkout, and the engine refused the dirty checkout: no PR.
#
# HD1 [change] in CI, a holder that is this Actions run's own URL is this run's
#              claim: the deliver job, reading the comment the run's renderer
#              wrote, takes the label; another run's URL is not; a local holder
#              is judged as before
# HD2 [change] a CI run whose pr stage handed delivery off keeps the claim when
#              it ends (no release; an event naming the issue); so does the
#              deliver job — post-run alone releases it
# HD3 [guard]  a run that handed nothing off (a local run, a run whose pr stage
#              did not hand off, one outside CI even with the hand-off set)
#              releases its claim as before
# HD4 [change] a claim held for delivery is reported as held
# HD5 [change] the run's comment shows a held run as delivering, still naming
#              the holder — from the run's end on, before the hold is recorded;
#              post-run's finish turns it into the result and drops the holder
# HD6 [change] the local-file claim with no folder set fails, names the setting,
#              and writes no file
# HD7 [change] post-run takes a held claim off only while the issue's newest
#              comment naming a holder names this run, and says why when it does not
# HD8 [change] post-run finishes this run's comment, never another run's
# HD9 [change] the deliver job uses the GitHub label claim, not a local file
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/claim-gh-mock.sh
source "$REPO_ROOT/tests/lib/claim-gh-mock.sh"

print_test_header "one claim and one comment for the whole run (#2663)"
setup_test_env "claim-held-for-delivery"
unset NO_GITHUB GITHUB_ACTIONS ZBUILD_PR_HANDOFF ZBUILD_PR_DELIVER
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
# shellcheck source=../../scripts/lib/run-status-render.sh
source "$REPO_ROOT/scripts/lib/run-status-render.sh"

CALLS="$TEST_TEMP_DIR/hook-calls"
export ZBUILD_RUN_ID="run-hd-1" ZBUILD_CLAIM_MACHINE_ID="box-1"
_CI=(GITHUB_ACTIONS=true GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=77)
ME="https://github.com/o/r/actions/runs/77"
OTHER="https://github.com/o/r/actions/runs/78"
# The engine's own claim code, in a shell of its own (as each job runs it).
_ENGINE='source "$1/scripts/lib/helpers.sh"; _ZBUILD_ROOT="$1"; source "$1/core/event-bus/event-bus.sh"; source "$1/core/plugin-registry/registry.sh"; source "$1/core/claim/claim.sh"'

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
    : > "$CALLS"
}
_calls() { tr '\n' ' ' < "$CALLS" | sed 's/ $//'; }

# _state <dir> <pr status|none> <handoff|none> — the run's state as its writers
# write it: the runner's stage status, and the pr stage's own result.
_state() {
    local s="$1"; mkdir -p "$s/artifacts"
    printf '{}\n' > "$s/pipeline-state.json"
    [[ "$2" != none ]] && _update_stage_status "$s/pipeline-state.json" pr "$2" >/dev/null 2>&1
    [[ "$3" != none ]] && ( ZBUILD_BRANCH=zbuild/issue-7-ci _pr_delivery_write_result "$s/artifacts" pass "handed off" "" "$3" ) >/dev/null 2>&1
    return 0
}

# _run <state dir> <events file> <end: yes|no> <env…> — a run as the engine
# runs it: start, claim, (end, release in the exit path); every event written
# by the engine's own writer.
_run() {
    local s="$1" ev="$2" end="$3"; shift 3
    : > "$ev"
    env ZBUILD_EVENTS_JSONL="$ev" "$@" bash -c "$_ENGINE"'
        eb_emit_event pipeline.start "run_id=r5" "issue=7" 2>/dev/null
        zbuild_claim_acquire 7 "$2" || exit 0
        [[ "$3" == yes ]] || exit 0
        eb_emit_event pipeline.end "status=success" "run_id=r5" "issue=7" 2>/dev/null
        zbuild_claim_release' _ "$REPO_ROOT" "$s" "$end" >/dev/null 2>&1 || true
}
_event() { jq -c --arg t "$2" 'select(.type == $t) | .data' "$1" 2>/dev/null || true; }

# ── HD1: this CI run's own holder ───────────────────────────────────────────
_own_in_ci() { env "${_CI[@]}" bash -c "$_ENGINE"'; _o=""; _zbuild_claim_own_v _o "$2"; printf "%s" "$_o"' _ "$REPO_ROOT" "$1" 2>/dev/null || true; }
assert_eq "[HD1] in CI, this run's own URL is this run's claim" "mine" "$(_own_in_ci "$ME")"
assert_eq "[HD1] another Actions run's URL is not" "" "$(_own_in_ci "$OTHER")"
_own=""; _zbuild_claim_own_v _own "$ME"
assert_eq "[HD1] outside CI a run URL is no local run's claim" "" "$_own"
_own=""; _zbuild_claim_own_v _own "run_id=run-hd-1 machine=box-1 pid=1"
assert_eq "[HD1] a local holder is judged as before (this run's id: mine)" "mine" "$_own"

# The deliver job, with the real github-labels coordinator: its local-file
# store stands in for GitHub, holding the label and the comment the pipeline
# job's renderer wrote from the pipeline job's own events.
_stub "$TEST_TEMP_DIR/p1" '{"acquired": true}'
S1="$TEST_TEMP_DIR/s1"; _state "$S1" complete merge; EV1="$TEST_TEMP_DIR/ev1.jsonl"
_run "$S1" "$EV1" yes "${_CI[@]}" ZBUILD_PR_HANDOFF=1
ST="$TEST_TEMP_DIR/store"; mkdir -p "$ST/7"
( ZBUILD_STATUS_NOW=2026-11-29T23:55:00Z rsc_render_body "$EV1" "$S1" ) > "$ST/7/run-status-comment.txt" 2>/dev/null || true
printf 'zbuild:claimed\n' > "$ST/7/labels.txt"
_deliver_acquire() {   # <GITHUB_RUN_ID> — rc of the deliver job's claim
    local rc=0
    env -u ZBUILD_PLUGINS_ROOT ZBUILD_CLAIM_BACKEND=local-fs ZBUILD_CLAIM_STORE="$ST" ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev-d.jsonl" \
        GITHUB_ACTIONS=true GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r GITHUB_RUN_ID="$1" \
        bash -c "$_ENGINE"'; zbuild_claim_acquire 7 "$2"' _ "$REPO_ROOT" "$TEST_TEMP_DIR/sd" >/dev/null 2>&1 || rc=$?
    printf '%s' "$rc"
}
assert_eq "[HD1] the deliver job takes the label its own run holds" "0" "$(_deliver_acquire 77)"
assert_eq "[HD1] a second run, while delivery runs, finds the issue claimed and does not start" "1" "$(_deliver_acquire 78)"

# ── HD2: a hand-off keeps the claim; so does the deliver job ────────────────
_stub "$TEST_TEMP_DIR/p2" '{"acquired": true}'
S2="$TEST_TEMP_DIR/s2"; _state "$S2" complete merge; EV2="$TEST_TEMP_DIR/ev2.jsonl"
_run "$S2" "$EV2" yes "${_CI[@]}" ZBUILD_PR_HANDOFF=1
assert_eq "[HD2] a CI run that handed off: the claim is taken, never released" "claim 7" "$(_calls)"
assert_eq "[HD2] ...and the hold is an event naming the issue" "7" "$(_event "$EV2" pipeline.claim.held_for_delivery | jq -r .issue)"
_stub "$TEST_TEMP_DIR/p2b" "$(jq -nc --arg h "$ME" '{acquired:false, holder:$h}')"
S2b="$TEST_TEMP_DIR/s2b"; _state "$S2b" none none; EV2b="$TEST_TEMP_DIR/ev2b.jsonl"
_run "$S2b" "$EV2b" yes "${_CI[@]}" ZBUILD_PR_DELIVER=merge
assert_eq "[HD2] the deliver job takes its run's claim and leaves it for post-run" "claim 7" "$(_calls)"

# ── HD3: no hand-off, no hold ───────────────────────────────────────────────
_released() {   # <pr status> <handoff> <env…> — the hook calls
    local s="$TEST_TEMP_DIR/s3-$RANDOM"; _state "$s" "$1" "$2"; shift 2
    _stub "$TEST_TEMP_DIR/p3-$RANDOM" '{"acquired": true}'
    _run "$s" "$TEST_TEMP_DIR/ev3.jsonl" yes "$@"; _calls
}
assert_eq "[HD3] the pr stage did not hand off: released" "claim 7 release 7" "$(_released complete none "${_CI[@]}" ZBUILD_PR_HANDOFF=1)"
assert_eq "[HD3] the pr stage did not complete: released" "claim 7 release 7" "$(_released failed merge "${_CI[@]}" ZBUILD_PR_HANDOFF=1)"
assert_eq "[HD3] a local run (no hand-off): released after its PR, as before" "claim 7 release 7" "$(_released complete merge ZBUILD_CLAIM_MACHINE_ID=box-1)"
assert_eq "[HD3] outside CI, even with the hand-off set and handed off: released" "claim 7 release 7" "$(_released complete merge ZBUILD_PR_HANDOFF=1)"
assert_eq "[HD3] ...and no hold is recorded" "" "$(_event "$TEST_TEMP_DIR/ev3.jsonl" pipeline.claim.held_for_delivery)"

# ── HD4: held ───────────────────────────────────────────────────────────────
assert_eq "[HD4] a claim held for delivery is reported as held" "held" "$(rsc_claim_left "$EV2")"
assert_eq "[HD4] a released claim is not left (as before)" "no" "$(rsc_claim_left "$TEST_TEMP_DIR/ev3.jsonl")"

# ── HD5: the comment says delivering, then the result ───────────────────────
_body="$(cat "$ST/7/run-status-comment.txt")"
assert_contains "[HD5] a held run's comment says it is delivering" "$_body" "**delivering**"
assert_contains "[HD5] ...and still names the holder" "$_body" "<!-- zbuild-holder: $ME -->"
# The run's end is written before the exit path holds the claim: the comment
# drawn between them already says delivering and names the holder.
_stub "$TEST_TEMP_DIR/p5" '{"acquired": true}'
S5="$TEST_TEMP_DIR/s5"; _state "$S5" complete merge; EV5="$TEST_TEMP_DIR/ev5.jsonl"
_run "$S5" "$EV5" no "${_CI[@]}" ZBUILD_PR_HANDOFF=1
ZBUILD_EVENTS_JSONL="$EV5" eb_emit_event pipeline.end "status=success" "run_id=r5" "issue=7" 2>/dev/null || true
_gap="$(env "${_CI[@]}" ZBUILD_PR_HANDOFF=1 ZBUILD_STATUS_NOW=2026-11-29T23:55:00Z bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/scripts/lib/run-status-comment.sh"; source "$1/scripts/lib/run-status-render.sh"; rsc_render_body "$2" "$3"' _ "$REPO_ROOT" "$EV5" "$S5" 2>/dev/null || true)"
assert_contains "[HD5] between the run's end and the hold, the comment says delivering" "$_gap" "**delivering**"
assert_contains "[HD5] ...and names the holder" "$_gap" "<!-- zbuild-holder: $ME -->"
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

# ── HD7 / HD8: post-run, against a fake GitHub that keeps our comments ──────
G="$TEST_TEMP_DIR/gh"; claim_gh_mock_install "$G"; export PATH="$TEST_TEMP_DIR/bin:$PATH"
printf 'zbuild:claimed\n' > "$G/labels"
SP="$TEST_TEMP_DIR/sp"; mkdir -p "$SP"
_post() {   # <holder> <status> — a run-status comment our code posts
    local b="$TEST_TEMP_DIR/body-$RANDOM"
    printf '%s %s -->\n<!-- zbuild-holder: %s -->\n### zbuild run `x` · issue #7 · **%s**\n' "$_RSC_MARKER_PREFIX" "$1" "$1" "$2" > "$b"
    rsc_comment_create "$SP" o/r 7 "$b" >/dev/null
}
_post "$ME" delivering; _post "$OTHER" running
: > "$G/log"
_err7="$(rsc_claim_cleanup "$SP" o/r 7 "$ME" 2>&1 >/dev/null)"
assert_eq "[HD7] a newer run's comment names the holder: this run's post-run removes no label" "0" "$(grep -c 'DELETE.*labels/zbuild:claimed' "$G/log" || true)"
assert_contains "[HD7] ...and says why it left the label" "$_err7" "$OTHER"
# HD8 on the same issue: post-run finishes its own comment, not the newer one.
rsc_finalize_issue "$SP" o/r 7 success "" "$ME" >/dev/null 2>&1 || true
_ours="$(jq -r '.[0].body' "$G/comments.json" 2>/dev/null)"
assert_contains "[HD8] post-run finishes this run's comment, though a newer one is there" "$_ours" "**success**"
assert_eq "[HD8] ...and it no longer names a holder" "0" "$(grep -c 'zbuild-holder' <<< "$_ours" || true)"
assert_contains "[HD8] ...and never another run's" "$(jq -r '.[1].body' "$G/comments.json" 2>/dev/null)" "**running**"
# A run that made no claim names no holder: its comment is still finished.
G8="$TEST_TEMP_DIR/gh8"; claim_gh_mock_install "$G8"
_b8="$TEST_TEMP_DIR/body8"; printf '%s r8 -->\n### zbuild run `r8` · issue #7 · **running**\n' "$_RSC_MARKER_PREFIX" > "$_b8"
rsc_comment_create "$SP" o/r 7 "$_b8" >/dev/null
rsc_finalize_issue "$SP" o/r 7 cancelled "" "$ME" >/dev/null 2>&1 || true
assert_contains "[HD8] a comment that names no holder (a run with no claim) is still finished" "$(jq -r '.[0].body' "$G8/comments.json" 2>/dev/null)" "cancelled"
_d="$TEST_TEMP_DIR/gh2"; claim_gh_mock_install "$_d"; printf 'zbuild:claimed\n' > "$_d/labels"
_post "$ME" delivering; : > "$_d/log"
rsc_claim_cleanup "$SP" o/r 7 "$ME" >/dev/null 2>&1
assert_eq "[HD7] this run's comment is the newest naming a holder: the label comes off" "1" "$(grep -c 'DELETE.*labels/zbuild:claimed' "$_d/log" || true)"
: > "$_d/fail-get"
_err7b="$(rsc_claim_cleanup "$SP" o/r 7 "$ME" 2>&1 >/dev/null)"
assert_contains "[HD7] the comments cannot be read: it says the label was left, and why" "$_err7b" "zbuild:claimed"

# ── HD9: the workflow ───────────────────────────────────────────────────────
_wf="$REPO_ROOT/.github/workflows/zbuild-daemon.yml"
_dj="$(sed -n '/^  deliver:/,/^  post-run:/p' "$_wf")"
assert_eq "[HD9] the deliver job does not switch to the local-file claim" "0" "$(grep -c 'ZBUILD_CLAIM_BACKEND' <<< "$_dj" || true)"
_pr="$(sed -n '/^  post-run:/,$p' "$_wf")"
assert_contains "[HD9] post-run removes the label outright only for a claim left, never a held one" "$_pr" 'if [[ "${CLAIM_LEFT:-}" == "yes" ]]; then'
assert_contains "[HD9] ...a held claim goes through the holder check" "$_pr" '"${CLAIM_LEFT:-}" == "held" ]]; then'
assert_contains "[HD9] post-run finishes only this run's comment" "$_pr" 'rsc_finalize_issue "$RUNNER_TEMP" "${{ github.repository }}" "${ISSUE_NUMBER}" "${RUN_RESULT:-$PIPELINE_RESULT}" "${STARTED}" "${RUN_URL}"'

print_test_results
