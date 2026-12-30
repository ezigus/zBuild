#!/usr/bin/env bash
# Tests: plugins/agent/review-lens — ONE advisory review lens as an isolated LLM
# stage (#1140 C1, ADR-069 §8). Each lens is its own first-class kind:agent stage:
# one isolated, redacted route_to_model call writes a normalized lens-<name>.json
# (a v2 result since #2679) and its findings as records, lens-<name>-records.json.
# Advisory only: a failed/unparseable/redaction-refused lens degrades to empty and
# the stage STILL returns 0 (never blocks merge).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "plugin: review-lens — single isolated advisory lens (#1140)"
setup_test_env "plugin-review-lens"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

# ─── Plugin is discoverable + manifest validates ────────────────────────────
# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
set +e
validate_manifest "$PLUGIN_DIR/manifest.yaml" >/dev/null 2>&1
rc=$?
set -e
assert_eq "review-lens manifest validates (kind: agent + requires.core)" "0" "$rc"
discovered="$(discover_plugins "$REPO_ROOT/plugins")"
assert_contains "review-lens is discovered" "$discovered" "agent/review-lens"

# shellcheck source=../../../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh"
# #2548: the made-up lenses below each get a job text.
zb_test_lens_jobs edge-case integration

# ─── Mocks ───────────────────────────────────────────────────────────────────
# In-process route_to_model shadow: record the prompt that reaches the model and
# return canned per-lens JSON. A FILE counter survives any subshell.
export _RL_CALLS="$TEST_TEMP_DIR/route-calls.log"
export _RL_PROMPT="$TEST_TEMP_DIR/last-prompt.txt"
: > "$_RL_CALLS"
# shellcheck disable=SC2329  # invoked indirectly by the sourced plugin
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf 'call\n' >> "$_RL_CALLS"
    printf '%s' "$2" > "$_RL_PROMPT"
    if [[ "$2" == *'security weaknesses the change brings in'* ]]; then
        zb_test_lens_lines '{"score":3,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input","file":"core/y.sh","category":"injection","severity":"CRITICAL","line":10,"message":"shell injection risk"}]}' "$2"
    elif [[ "$2" == *'work the change makes slower'* ]]; then
        zb_test_lens_lines '{"score":8,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input","file":"core/z.sh","category":"perf","severity":"low","line":3,"message":"repeated read"}]}' "$2"
    else
        zb_test_lens_lines '{"score":10,"findings":[]}' "$2"
    fi
    return 0
}
# ADR-004: redaction is owned by route_to_model (fully mocked above), so the
# plugin never calls apply_scope_redaction — no redaction stub is needed here.

artifact_dir="$TEST_TEMP_DIR/artifacts"
mkdir -p "$artifact_dir"
scope_manifest="$TEST_TEMP_DIR/scope-manifest.md"; printf '+ core/\n' > "$scope_manifest"
evidence="$artifact_dir/diff.patch"
zb_test_change_record "$artifact_dir" core/x.sh core/a.sh core/b.sh core/c.sh core/y.sh core/z.sh b.sh > /dev/null
# No repository: the lens is pointed at the round's patch (#2507, ADR-067 §7),
# whatever the checkout this test runs in holds.
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/no-repo"; mkdir -p "$ZBUILD_REPO_ROOT"
cat > "$evidence" <<'EOF'
diff --git a/core/y.sh b/core/y.sh
+ exec user input at line 10
EOF

# ─── SPEC-1: ONE isolated LLM call → normalized lens-<name>.json ─────────────
out="$artifact_dir/lens-security-output.json"
: > "$_RL_CALLS"
# Given — a stage scratch, where a call may read a copy of the patch (#2660)
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch"; mkdir -p "$ZBUILD_STAGE_SCRATCH"
# When — the lens runs
set +e
_review_lens_run_inner "security" "$scope_manifest" "$evidence" "$out" "$artifact_dir"
_rc=$?
set -e
assert_eq "[#1140-1] run returns 0 (advisory never aborts)" "0" "$_rc"
assert_eq "[#1140-1] exactly ONE LLM call for the lens" "1" "$(wc -l < "$_RL_CALLS" | tr -d ' ')"
assert_file_exists "[#1140-1] writes lens-security-output.json" "$out"
# #2679: the result is a v2 result naming the lens; its findings are records.
rec="$out"
assert_eq "[#1140-1] normalized name == lens id" "security" "$(jq -r '.data.name' "$out")"
assert_eq "[#1140-1] schema_version present" "1" "$(jq -r '.output' "$out")"
assert_eq "[#1140-1] its open findings counted, an integer" "1" "$(jq -r '.data.open_findings' "$out")"
assert_eq "[#1140-1] findings normalized (1 finding)" "1" "$(jq '[.records[] | select(.kind == "finding")] | length' "$rec")"
assert_eq "[#1140-1] severity lowercased to enum" "critical" "$(jq -r '.records[0].fields.severity' "$rec")"

# ─── SPEC-2: redaction reaches the model; raw text never sent without it ─────
# Then — it is pointed at a copy of the patch in its stage scratch
_p="$(cat "$_RL_PROMPT")"
_named="$(grep -oE "$ZBUILD_STAGE_SCRATCH/[A-Za-z0-9_./-]+" <<< "$_p" || true)"
_named="${_named%%$'\n'*}"; _named="${_named%.}"
assert_contains "[#1140-2] the change reached the prompt: the patch it is pointed at" "$_named" "$ZBUILD_STAGE_SCRATCH/"
assert_eq "[#1140-2] ...which holds the round's patch" "$(cat "$evidence")" "$(cat "$_named" 2>/dev/null)"
assert_contains "[#1140-2] ...and the file in it" "$_p" "core/y.sh"
assert_contains "[#1140-2] prompt is the single-lens advisory contract" "$_p" 'A report, as this lens judges:'
assert_contains "[#1140-2] ...with the security lens's own job" "$_p" 'security weaknesses the change brings in'
# Cleanup
unset ZBUILD_STAGE_SCRATCH

# ─── SPEC-3: parametrized — SAME plugin serves a different lens ──────────────
out_perf="$artifact_dir/lens-performance-output.json"
: > "$_RL_CALLS"
set +e
_review_lens_run_inner "performance" "$scope_manifest" "$evidence" "$out_perf" "$artifact_dir"
set -e
assert_eq "[#1140-3] performance lens name" "performance" "$(jq -r '.data.name' "$out_perf")"
assert_eq "[#1140-3] performance finding under its own prefix" "LP" "$(jq -r '.records[0].id[0:2]' "$out_perf")"
_pp="$(cat "$_RL_PROMPT")"
assert_contains "[#1140-3] the prompt is the performance lens's own job" "$_pp" 'work the change makes slower'

# ─── SPEC-4: empty evidence STILL routes (ADR-004 / #952) ────────────────────
# The former empty-evidence guard skipped redaction on an empty change bundle,
# which left redaction.applied off the event stream and tripped the router C6
# precondition — refusing every lens (the observed #952 failure). ADR-004 moves
# redaction into route_to_model (owned by the router, not the plugin), so the
# guard is gone: an empty bundle must STILL route and produce a lens result.
out_empty="$artifact_dir/lens-correctness-output.json"
empty_evidence="$artifact_dir/empty-diff.patch"
: > "$empty_evidence"
: > "$_RL_CALLS"
set +e
_review_lens_run_inner "correctness" "$scope_manifest" "$empty_evidence" "$out_empty" "$artifact_dir"
_rc_empty=$?
set -e
assert_eq "[#1140-4] empty evidence still returns 0" "0" "$_rc_empty"
assert_eq "[#1140-4] empty evidence STILL routes — one LLM call (#952)" "1" "$(wc -l < "$_RL_CALLS" | tr -d ' ')"
assert_file_exists "[#1140-4] lens result written for empty evidence" "$out_empty"

# ─── SPEC-5: unparseable model output degrades to empty + event + rc 0 ───────
# shellcheck disable=SC2329  # re-defined mock invoked indirectly by the plugin
route_to_model() { zb_test_lens_check_answer "$2" && return 0; printf 'call\n' >> "$_RL_CALLS"; printf '%s' 'not json at all'; return 0; }
out_bad="$artifact_dir/lens-edge-case-output.json"
: > "$_RL_CALLS"
set +e
_review_lens_run_inner "edge-case" "$scope_manifest" "$evidence" "$out_bad" "$artifact_dir"
_rc_bad=$?
set -e
assert_eq "[#1140-5] unparseable output returns 0 (fail-open)" "0" "$_rc_bad"
assert_eq "[#1140-5] unparseable yields empty findings" "0" "$(jq '[.records[]?] | length' "$out_bad" 2>/dev/null || echo 0)"
if grep -q '"review_lens.unparseable"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
    assert_pass "[#1140-5] review_lens.unparseable event emitted"
else
    assert_fail "[#1140-5] review_lens.unparseable event should be emitted" "absent"
fi

# ─── SPEC-6: router failure (rc!=0) degrades to empty + review_lens.failed ───
# shellcheck disable=SC2329  # re-defined mock invoked indirectly by the plugin
route_to_model() { zb_test_lens_check_answer "$2" && return 0; printf 'call\n' >> "$_RL_CALLS"; return 2; }
out_fail="$artifact_dir/lens-integration-output.json"
set +e
_review_lens_run_inner "integration" "$scope_manifest" "$evidence" "$out_fail" "$artifact_dir"
_rc_fail=$?
set -e
assert_eq "[#1140-6] router failure returns 0 (advisory never blocks)" "0" "$_rc_fail"
assert_eq "[#1140-6] router failure yields empty findings" "0" "$(jq '[.records[]?] | length' "$out_fail" 2>/dev/null || echo 0)"
if grep -q '"review_lens.failed"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
    assert_pass "[#1140-6] review_lens.failed event emitted"
else
    assert_fail "[#1140-6] review_lens.failed event should be emitted" "absent"
fi
# restore happy mock
# shellcheck disable=SC2329  # re-defined mock invoked indirectly by the plugin
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf 'call\n' >> "$_RL_CALLS"; printf '%s' "$2" > "$_RL_PROMPT"
    zb_test_lens_lines '{"score":10,"findings":[]}' "$2"; return 0
}

# ─── SPEC-7: lens id resolution + hook contract (ZBUILD_REVIEW_LENS_ID) ──────
STATE_DIR="$TEST_TEMP_DIR/state"
mkdir -p "$STATE_DIR/artifacts"
STATE_FILE="$STATE_DIR/pipeline-state.json"
echo '{"schema_version":1,"run_id":"rl-hook-001","issue":"0","stage_statuses":{}}' > "$STATE_FILE"
printf '+ core/\n' > "$STATE_DIR/scope-manifest.md"
printf 'diff --git a/core/a.sh b/core/a.sh\n+ change\n' > "$STATE_DIR/artifacts/diff.patch"
set +e
ZBUILD_CURRENT_STAGE=lens-red-team review_lens_run "lens-red-team" "$STATE_FILE" >/dev/null 2>&1
_rc_hook=$?
set -e
assert_eq "[#1140-7] review_lens_run(stage, state_file) returns 0" "0" "$_rc_hook"
assert_file_exists "[#1140-7] hook derives lens-<id>.json from its stage file (ADR-054)" \
    "$STATE_DIR/artifacts/lens-red-team-output.json"
# ADR-054: the lens is never read from the stage's name; a stage with no stage file runs no lens.
set +e
ZBUILD_CURRENT_STAGE="lens_maintainability" review_lens_run "lens_maintainability" "$STATE_FILE" >/dev/null 2>&1
set -e
assert_file_not_exists "[#1140-7] a lens is not read from a stage's name (ADR-054)" \
    "$STATE_DIR/artifacts/lens-maintainability-output.json"
# Audit C9 (ADR-054): a lens with no stage file has no stage name either —
# none is made up from the lens's name.
assert_eq "[#1140-7] a lens with no stage file is by no stage (no lens-<lens> made up)" "" \
    "$( unset ZBUILD_STAGE_FILE; _by=""; _rl_by_v _by nosuchlens; printf '%s' "$_by" )"

# ─── SPEC-9: no merge-decision vocabulary in plugin source (advisory, ADR-069) ─
# [#1840/SPEC-10] 'verdict' is removed from this check: after the v2 migration
# _review_lens_write_result uses 'verdict' as a jq field, not a coercion token.
if grep -qiE '\b(approve|request_changes)\b|"block"' \
    "$PLUGIN_DIR/plugin.sh" "$PLUGIN_DIR"/lib/*.sh; then
    assert_fail "[#1140-9] no coercion vocabulary in review-lens source" "found coercion token"
else
    assert_pass "[#1140-9] no coercion vocabulary in review-lens source"
fi

# ─── SPEC-11/12: each lens's job is its own text (#2548, ADR-069) ───────────
# No longer its persona's: the persona is who does the job.
_job() { cat "$PLUGIN_DIR/lenses/$1.md" 2>/dev/null; }
assert_contains "[#1140-11] the correctness lens asks about logic" "$(_job correctness)" "logic the change gets wrong"
# #2433: a scope finding sends the run back like any other lens's — it is no longer warn-only.
assert_contains "[#1140-12] the scope lens compares the change with the scope the issue names" "$(_job scope)" "the files or areas the issue's scope names"

# ═══════════════════════════════════════════════════════════════════════════════

cleanup_test_env
print_test_results
exit $((FAIL > 0))
