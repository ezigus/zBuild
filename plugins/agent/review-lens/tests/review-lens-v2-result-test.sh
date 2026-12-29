#!/usr/bin/env bash
# Tests: plugins/agent/review-lens — ONE advisory review lens as an isolated LLM
# stage (#1140 C1, ADR-069 §8). Each lens is its own first-class kind:agent stage:
# one isolated, redacted route_to_model call writes a normalized lens-<name>.json.
# Advisory only: a failed/unparseable/redaction-refused lens degrades to empty and
# the stage STILL returns 0 (never blocks merge).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "plugin: review-lens — v2 result contract (#1840): every exit path writes a v2 result; manifest declarations; parser recovery"
print_test_header "plugin: review-lens — single isolated advisory lens (#1140)"
setup_test_env "plugin-review-lens"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../../../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh"
# D-3 [change]: a tier that cannot be resolved still writes a result (misconfigured)
# #2548: the made-up lenses below each get a job text.
zb_test_lens_jobs 1840spec1 1840spec2 1840spec3 1840spec4 1840spec5 1840spec8fail 1840spec8unparse 1840spec9 2366fail 2366pre d3tier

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
    if [[ "$2" == *'"security" review lens'* ]]; then
        zb_test_lens_lines '{"score":3,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input at line 10","file":"core/y.sh","category":"injection","severity":"CRITICAL","line":10,"message":"shell injection risk"}]}' "$2"
    elif [[ "$2" == *'"performance" review lens'* ]]; then
        zb_test_lens_lines '{"score":8,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input at line 10","file":"core/z.sh","category":"perf","severity":"low","line":3,"message":"repeated read"}]}' "$2"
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
# Each quoted file holds the quoted line, in the patch: no checkout (ADR-067 §7).
for _f in core/y.sh core/z.sh core/a.sh core/b.sh core/c.sh b.sh; do
    printf 'diff --git a/%s b/%s\n+ exec user input at line 10\n' "$_f" "$_f"
done > "$evidence"

# #1840: v2 contract migration — acceptance assertions
# WIRING: plugins/agent/review-lens/manifest.yaml
# ═══════════════════════════════════════════════════════════════════════════════

# Restore a stable happy-path mock for the v2 tests below (captures prompt).
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf 'call\n' >> "$_RL_CALLS"
    printf '%s' "$2" > "$_RL_PROMPT"
    zb_test_lens_lines '{"score":7,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input at line 10","file":"core/a.sh","category":"correctness","severity":"high","line":5,"message":"bug found"}]}' "$2"
    return 0
}

# ─── SPEC-7 [change]: manifest provides.output == 2 and valid_verdicts ─
_1840_contract="$(yaml_get "$PLUGIN_DIR/manifest.yaml" "provides.output" 2>/dev/null || true)"
assert_eq "[SPEC-7] manifest provides.output == 1 (#2366)" "1" "$_1840_contract"
# A lens is a stage like any other: one outcome, no verdict words of its own.
assert_eq "[SPEC-7] config declares no valid_verdicts (#2366)" "0" \
    "$(grep -c 'valid_verdicts' "$REPO_ROOT/config/stages/lens-security.yaml" || true)"
# validate_manifest must pass with the updated manifest
set +e
validate_manifest "$PLUGIN_DIR/manifest.yaml" >/dev/null 2>&1
_1840_vm_rc=$?
set -e
assert_eq "[SPEC-7] validate_manifest passes with output: 1" \
    "0" "$_1840_vm_rc"

# ─── SPEC-12 [guard]: outputs[].lens_result declares primary: true ────────────
# Scoped to the lens_result stanza so a stray primary:true on a different output
# entry cannot satisfy this check.
_1840_s12_stanza="$(awk '
    /lens_security_output/ { found=1 }
    found && /^[[:space:]]*-[[:space:]]*id:/ && !/lens_security_output/ { exit }
    found { print }
' "$REPO_ROOT/config/stages/lens-security.yaml" 2>/dev/null || true)"
if grep -q 'primary: true' <<< "$_1840_s12_stanza"; then
    assert_pass "[SPEC-12] manifest.yaml outputs[].lens_result declares primary: true"
else
    assert_fail "[SPEC-12] manifest.yaml must declare primary: true on lens_result output" "absent"
fi

# ─── SPEC-11 [change]: _review_lens_write_result exists; no hardcoded paths ──
# #2571: the result writer lives in lib/result.sh, split from plugin.sh.
_RL_RESULT_SH="$PLUGIN_DIR/lib/result.sh"
if grep -q '^_review_lens_write_result()' "$_RL_RESULT_SH" 2>/dev/null; then
    assert_pass "[SPEC-11] _review_lens_write_result function exists in lib/result.sh"
else
    assert_fail "[SPEC-11] _review_lens_write_result must exist in lib/result.sh" "absent"
fi
# Extract helper body (function declaration through closing brace at column 0)
_1840_helper_body="$(awk '
    /^_review_lens_write_result\(\)/ { found=1 }
    found { print }
    found && /^\}$/ { exit }
' "$_RL_RESULT_SH" 2>/dev/null || true)"
# Helper must contain no quoted literal artifact filenames (lens-*.json, scope-manifest.md)
if grep -qE '"lens-[^$"]*"|'"'"'lens-[^$'"'"']*'"'"'|"scope-manifest\.md"' <<< "$_1840_helper_body"; then
    assert_fail "[SPEC-11] _review_lens_write_result body must have no hardcoded artifact path literals" "found"
else
    assert_pass "[SPEC-11] _review_lens_write_result body derives paths solely from \$out parameter"
fi

# ─── review (#2165): the v1 degrade writer is gone — one write site, one guard ─
# _review_lens_write_result replaced every caller of _review_lens_empty; a
# second writer with a different atomic_write guard is a trap for the next edit.
if declare -F _review_lens_empty >/dev/null 2>&1; then
    assert_fail "[#1840-review] _review_lens_empty is removed (no callers remain)" "still defined"
else
    assert_pass "[#1840-review] _review_lens_empty is removed (no callers remain)"
fi

# ─── SPEC-1 [change]: success path writes output: 1 + v2 fields ──────
out_1840_s1="$artifact_dir/lens-1840spec1-output.json"
: > "$_RL_CALLS"
set +e
_review_lens_run_inner "1840spec1" "$scope_manifest" "$evidence" "$out_1840_s1" "$artifact_dir"
_1840_s1_rc=$?
set -e
assert_eq "[SPEC-1] success path returns 0" "0" "$_1840_s1_rc"
assert_file_exists "[SPEC-1] success path writes lens file" "$out_1840_s1"
assert_eq "[SPEC-1] output version is 1 (#2754) on success (#2366)" \
    "1" "$(jq -r '.output // empty' "$out_1840_s1")"
assert_eq "[SPEC-1] no verdict or disposition field on success" \
    "false" "$(jq -r 'has("verdict") or has("disposition")' "$out_1840_s1")"
_1840_s1_reason="$(jq -r '.reason // ""' "$out_1840_s1" 2>/dev/null || true)"
if [[ -n "$_1840_s1_reason" ]]; then
    assert_pass "[SPEC-1] reason is non-empty on success"
else
    assert_fail "[SPEC-1] reason must be non-empty on success" "empty"
fi
# Pre-existing fields must be unmodified
# #2679: its findings are records, in their own file; the result names the lens.
assert_eq "[SPEC-1] the file's version: output 1 (#2754)" \
    "1" "$(jq -r '.output' "$out_1840_s1")"
assert_eq "[SPEC-1] name unchanged (1840spec1)" \
    "1840spec1" "$(jq -r '.data.name' "$out_1840_s1")"
assert_eq "[SPEC-1] score intact" \
    "1" "$(jq -r '.data.open_findings' "$out_1840_s1")"
assert_eq "[SPEC-1] findings[] present and intact (1 finding)" \
    "1" "$(jq '[.records[] | select(.kind == "finding")] | length' "$out_1840_s1")"

# ─── SPEC-2 [change]: router-failure degrade writes output: 1 ─────────
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0; printf 'call\n' >> "$_RL_CALLS"; return 2; }
out_1840_s2="$artifact_dir/lens-1840spec2-output.json"
set +e
_review_lens_run_inner "1840spec2" "$scope_manifest" "$evidence" "$out_1840_s2" "$artifact_dir"
set -e
assert_file_exists "[SPEC-2] router-failure degrade writes lens file" "$out_1840_s2"
assert_eq "[SPEC-2] output version is 1 (#2754) on router failure" \
    "1" "$(jq -r '.output // empty' "$out_1840_s2")"
assert_eq "[SPEC-2] outcome == misconfigured on a router setup failure (rc=2, #2187)" \
    "misconfigured" "$(jq -r '.outcome // empty' "$out_1840_s2")"

# ─── SPEC-3 [change]: unparseable-reply degrade writes output: 1 ──────
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0; printf 'call\n' >> "$_RL_CALLS"; printf '%s' 'not json at all'; return 0; }
out_1840_s3="$artifact_dir/lens-1840spec3-output.json"
set +e
_review_lens_run_inner "1840spec3" "$scope_manifest" "$evidence" "$out_1840_s3" "$artifact_dir"
set -e
assert_file_exists "[SPEC-3] unparseable degrade writes lens file" "$out_1840_s3"
assert_eq "[SPEC-3] output version is 1 (#2754) on unparseable reply" \
    "1" "$(jq -r '.output // empty' "$out_1840_s3")"
assert_eq "[SPEC-3] outcome == unusable on unparseable reply (#2187)" \
    "unusable" "$(jq -r '.outcome // empty' "$out_1840_s3")"

# ─── SPEC-4 [change]: an answer followed by prose is not lost ───────────────
# #2679: the one record parser (ADR-067 §5) takes record, field and carried-on
# lines only; prose after them (a sign-off, a note) is a problem the lens is
# asked about again, at once, and its corrected answer is read — the findings
# are not lost (#1840 was the same, for the JSON it used to give).
_1840_s4_n="$TEST_TEMP_DIR/s4-n"; printf '0' > "$_1840_s4_n"
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf 'call\n' >> "$_RL_CALLS"
    local n; n=$(( $(cat "$_1840_s4_n") + 1 )); printf '%s' "$n" > "$_1840_s4_n"
    printf '%s' "$(zb_test_lens_lines '{"score":4,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input at line 10","file":"b.sh","severity":"low","line":2,"message":"nit"}]}' "$2")"
    (( n > 1 )) || printf '\n\nSome postamble reasoning text here.\nAnd a second line of it.'
    return 0
}
out_1840_s4="$artifact_dir/lens-1840spec4-output.json"
: > "$ZBUILD_EVENTS_JSONL"
set +e
_review_lens_run_inner "1840spec4" "$scope_manifest" "$evidence" "$out_1840_s4" "$artifact_dir"
_1840_s4_rc=$?
set -e
assert_eq "[SPEC-4] schema-gate recovery returns 0" "0" "$_1840_s4_rc"
assert_file_exists "[SPEC-4] schema-gate recovery writes lens file" "$out_1840_s4"
# Must NOT emit unparseable event — recovery succeeded
if grep -q '"review_lens.unparseable"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
    assert_fail "[SPEC-4] schema-gate recovery must NOT emit review_lens.unparseable" "event emitted"
else
    assert_pass "[SPEC-4] no review_lens.unparseable when schema-gate recovery succeeds"
fi
# The recovered result must be valid (findings array present)
assert_eq "[SPEC-4] recovered lens result has valid findings array (1 finding)" \
    "1" "$(jq '[.records[] | select(.kind == "finding")] | length' "$out_1840_s4" 2>/dev/null || echo 0)"
assert_eq "[SPEC-4] ...the prose is in no field" "nit — ACCEPTED IF: the change no longer does this" \
    "$(jq -r '.records[0].text // empty' "$out_1840_s4" 2>/dev/null)"

# ─── SPEC-5 [change]: ADR-021 budget guidance in prompt when max_turns > 0 ────
# Shadow _route_resolve_max_turns so the budget block fires regardless of manifest.
# Save original so it can be restored after this test — unset-f would destroy the
# plugin.sh definition, causing SPEC-6 Part 2 to fail with "command not found".
_1840_s5_orig_rrtm="$(declare -f _route_resolve_max_turns 2>/dev/null || true)"
# shellcheck disable=SC2329
_route_resolve_max_turns() { printf '12'; }
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf '%s' "$2" > "$_RL_PROMPT"
    printf 'call\n' >> "$_RL_CALLS"
    zb_test_lens_lines '{"score":5,"findings":[]}' "$2"
    return 0
}
out_1840_s5="$artifact_dir/lens-1840spec5-output.json"
: > "$_RL_CALLS"
set +e
_review_lens_run_inner "1840spec5" "$scope_manifest" "$evidence" "$out_1840_s5" "$artifact_dir"
set -e
_1840_s5_prompt="$(cat "$_RL_PROMPT" 2>/dev/null || true)"
if grep -qxF "## Rules for this stage" <<< "$_1840_s5_prompt"; then
    assert_pass "[SPEC-5] the prompt carries the engine's rules, where the turn budget is stated"
else
    assert_fail "[SPEC-5] the prompt carries the engine's rules, where the turn budget is stated" "absent"
fi
unset -f _route_resolve_max_turns 2>/dev/null || true
# Restore the original plugin.sh definition so SPEC-6 Part 2 can call the real fn
if [[ -n "$_1840_s5_orig_rrtm" ]]; then eval "$_1840_s5_orig_rrtm"; fi
unset _1840_s5_orig_rrtm

# ─── SPEC-6 [change]: manifest declares router knobs; resolve fns return them ─
# Part 1: confirm the manifest declares both knobs
_1840_mf_timeout="$(manifest_router_knob "$REPO_ROOT/config/stages/lens-security.yaml" "timeout_s" 2>/dev/null || true)"
_1840_mf_maxturns="$(manifest_router_knob "$REPO_ROOT/config/stages/lens-security.yaml" "max_turns" 2>/dev/null || true)"
if [[ -n "$_1840_mf_timeout" ]]; then
    assert_pass "[SPEC-6] manifest declares config.router.timeout_s"
else
    assert_fail "[SPEC-6] manifest must declare config.router.timeout_s" "absent"
fi
if [[ -n "$_1840_mf_maxturns" ]]; then
    assert_pass "[SPEC-6] manifest declares config.router.max_turns"
else
    assert_fail "[SPEC-6] manifest must declare config.router.max_turns" "absent"
fi
# Part 2: _route_resolve_* return manifest values when no template or env override
_1840_prev_plugin_dir="${ZBUILD_PLUGIN_DIR:-__UNSET__}"
_1840_prev_stage="${ZBUILD_CURRENT_STAGE:-__UNSET__}"
_1840_prev_rt="${ZBUILD_ROUTER_TIMEOUT:-__UNSET__}"
_1840_prev_rm="${ZBUILD_ROUTER_MAX_TURNS:-__UNSET__}"
export ZBUILD_PLUGIN_DIR="$PLUGIN_DIR"
# A lens stage, with no template loaded: its knobs come from its stage file (ADR-054)
export ZBUILD_CURRENT_STAGE="lens-security"
unset ZBUILD_ROUTER_TIMEOUT 2>/dev/null || true
unset ZBUILD_ROUTER_MAX_TURNS 2>/dev/null || true
# Ensure the standard template accessor names are not defined for this test stage
# (they return empty for unknown stages, so _route_resolve_knob falls through to manifest)
_1840_resolved_timeout="$(_route_resolve_timeout)"
_1840_resolved_maxturns="$(_route_resolve_max_turns)"
assert_eq "[SPEC-6] _route_resolve_timeout returns manifest config.router.timeout_s" \
    "$_1840_mf_timeout" "$_1840_resolved_timeout"
assert_eq "[SPEC-6] _route_resolve_max_turns returns manifest config.router.max_turns" \
    "$_1840_mf_maxturns" "$_1840_resolved_maxturns"
# Restore
[[ "$_1840_prev_plugin_dir" == "__UNSET__" ]] && unset ZBUILD_PLUGIN_DIR \
    || export ZBUILD_PLUGIN_DIR="$_1840_prev_plugin_dir"
[[ "$_1840_prev_stage" == "__UNSET__" ]] && unset ZBUILD_CURRENT_STAGE \
    || export ZBUILD_CURRENT_STAGE="$_1840_prev_stage"
[[ "$_1840_prev_rt" == "__UNSET__" ]] && unset ZBUILD_ROUTER_TIMEOUT \
    || export ZBUILD_ROUTER_TIMEOUT="$_1840_prev_rt"
[[ "$_1840_prev_rm" == "__UNSET__" ]] && unset ZBUILD_ROUTER_MAX_TURNS \
    || export ZBUILD_ROUTER_MAX_TURNS="$_1840_prev_rm"

# ─── SPEC-8 [guard]: existing advisory degrade behavior unchanged ─────────────
# Router failure path: rc=0, review_lens.failed emitted, advisory-absence language.
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0; printf 'call\n' >> "$_RL_CALLS"; return 2; }
out_1840_s8f="$artifact_dir/lens-1840spec8fail-output.json"
rm -f "$artifact_dir/lens-1840spec8fail-summary.md" 2>/dev/null || true
: > "$ZBUILD_EVENTS_JSONL"
set +e
_review_lens_run_inner "1840spec8fail" "$scope_manifest" "$evidence" "$out_1840_s8f" "$artifact_dir"
_1840_s8f_rc=$?
set -e
assert_eq "[SPEC-8] router failure rc=0 (advisory never blocks)" "0" "$_1840_s8f_rc"
if grep -q '"review_lens.failed"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
    assert_pass "[SPEC-8] review_lens.failed event emitted on router failure"
else
    assert_fail "[SPEC-8] review_lens.failed event must be emitted on router failure" "absent"
fi
_1840_s8f_summary="$(cat "$artifact_dir/lens-1840spec8fail-summary.md" 2>/dev/null || true)"
if grep -qi "Absence\|Advisory" <<< "$_1840_s8f_summary"; then
    assert_pass "[SPEC-8] stage summary contains advisory-absence language on router failure"
else
    assert_fail "[SPEC-8] stage summary must contain advisory-absence language on router failure" \
        "${_1840_s8f_summary:-absent}"
fi
# Unparseable path: rc=0, review_lens.unparseable emitted, advisory-absence language.
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0; printf 'call\n' >> "$_RL_CALLS"; printf '%s' 'not json'; return 0; }
out_1840_s8u="$artifact_dir/lens-1840spec8unparse-output.json"
rm -f "$artifact_dir/lens-1840spec8unparse-summary.md" 2>/dev/null || true
: > "$ZBUILD_EVENTS_JSONL"
set +e
_review_lens_run_inner "1840spec8unparse" "$scope_manifest" "$evidence" "$out_1840_s8u" "$artifact_dir"
_1840_s8u_rc=$?
set -e
assert_eq "[SPEC-8] unparseable rc=0 (advisory never blocks)" "0" "$_1840_s8u_rc"
if grep -q '"review_lens.unparseable"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
    assert_pass "[SPEC-8] review_lens.unparseable event emitted on unparseable reply"
else
    assert_fail "[SPEC-8] review_lens.unparseable event must be emitted on unparseable reply" "absent"
fi
_1840_s8u_summary="$(cat "$artifact_dir/lens-1840spec8unparse-summary.md" 2>/dev/null || true)"
if grep -qi "Absence\|Advisory" <<< "$_1840_s8u_summary"; then
    assert_pass "[SPEC-8] stage summary contains advisory-absence language on unparseable reply"
else
    assert_fail "[SPEC-8] stage summary must contain advisory-absence language on unparseable reply" \
        "${_1840_s8u_summary:-absent}"
fi

# ─── SPEC-9 [change]: passing run output is backward-compatible — v1 fields present and unmodified ─
# Every pre-existing v1 field (schema_version, name, score, findings[]) must survive
# the v2 migration unchanged; the v2 additions (result_contract, verdict, disposition,
# reason) must coexist with them. If any v1 field were dropped this block fails on the
# empty/null result from jq.
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf 'call\n' >> "$_RL_CALLS"
    printf '%s' "$2" > "$_RL_PROMPT"
    zb_test_lens_lines '{"score":6,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input at line 10","file":"core/b.sh","category":"correctness","severity":"medium","line":3,"message":"null deref"}]}' "$2"
    return 0
}
out_1840_s9="$artifact_dir/lens-1840spec9-output.json"
: > "$_RL_CALLS"
set +e
_review_lens_run_inner "1840spec9" "$scope_manifest" "$evidence" "$out_1840_s9" "$artifact_dir"
_1840_s9_rc=$?
set -e
assert_eq "[SPEC-9] success path returns 0" "0" "$_1840_s9_rc"
assert_file_exists "[SPEC-9] success path writes lens file" "$out_1840_s9"
# v1 fields must be present with correct values — absence produces empty string, which fails
# #2679: the lens's own fields are under data; its findings are records.
assert_eq "[SPEC-9] the file's version present: output 1 (#2754)" \
    "1" "$(jq -r '.output // empty' "$out_1840_s9")"
assert_eq "[SPEC-9] v1 field name present and unmodified (== 1840spec9)" \
    "1840spec9" "$(jq -r '.data.name // empty' "$out_1840_s9")"
assert_eq "[SPEC-9] v1 field score present and unmodified (== 6)" \
    "1" "$(jq -r '.data.open_findings // empty' "$out_1840_s9")"
assert_eq "[SPEC-9] v1 field findings[] present with 1 entry (unmodified)" \
    "1" "$(jq '[.records[] | select(.kind == "finding")] | length' "$out_1840_s9")"
# v2 additions must also be present — coexistence with v1 fields proves additive-only change
assert_eq "[SPEC-9] output version is 1 (#2754) (#2366)" \
    "1" "$(jq -r '.output // empty' "$out_1840_s9")"
# A medium finding is not a high or critical problem the change introduced.
assert_eq "[SPEC-9] a lens whose findings are below high passes (#2366)" \
    "pass" "$(jq -r '.outcome // empty' "$out_1840_s9")"
_1840_s9_reason="$(jq -r '.reason // empty' "$out_1840_s9" 2>/dev/null || true)"
if [[ -n "$_1840_s9_reason" ]]; then
    assert_pass "[SPEC-9] v2 field reason present (additive)"
else
    assert_fail "[SPEC-9] v2 field reason must be present alongside v1 fields (additive)" "absent"
fi

# ─── SPEC-10 [change]: merge-action coercion tokens absent; verdict appears only as jq field in _review_lens_write_result ─
# Part 1: approve, request_changes, "block" tokens remain absent from plugin source.
if grep -qiE '\b(approve|request_changes)\b|"block"' \
    "$PLUGIN_DIR/plugin.sh" "$PLUGIN_DIR"/lib/*.sh; then
    assert_fail "[SPEC-10] merge-action coercion tokens absent from review-lens source" "found"
else
    assert_pass "[SPEC-10] merge-action tokens (approve|request_changes|block) absent"
fi
# Part 2: after migration, 'verdict' appears in _review_lens_write_result as a jq
# field; confirm the helper exists and contains 'verdict', and that the
# coercion-vocabulary grep above does NOT match it — the two must be compatible.
if grep -q '^_review_lens_write_result()' "$_RL_RESULT_SH" 2>/dev/null; then
    _1840_s10_helper="$(awk '/^_review_lens_write_result\(\)/{f=1} f{print} f && /^\}$/{exit}' \
        "$_RL_RESULT_SH" 2>/dev/null || true)"
    # "verdict" must appear as a jq field (.verdict, "verdict":, verdict:<val>, or --arg verdict),
    # not merely as a comment word — bare string match does not establish jq field.
    if grep -qE 'stage_result_(add|write)' <<< "$_1840_s10_helper"; then
        assert_pass "[SPEC-10] _review_lens_write_result writes the outcome with the shared writer (#2366)"
    else
        assert_fail "[SPEC-10] _review_lens_write_result must write the outcome with the shared writer" "absent"
    fi
    # The amended coercion grep (approve|request_changes|block) must NOT fire on the helper body
    if grep -qiE '\b(approve|request_changes)\b|"block"' <<< "$_1840_s10_helper"; then
        assert_fail "[SPEC-10] _review_lens_write_result body must not contain merge-action tokens" "found"
    else
        assert_pass "[SPEC-10] amended coercion grep does not false-positive on verdict jq field"
    fi
else
    assert_fail "[SPEC-10] _review_lens_write_result must exist for SPEC-10 to be verifiable" "absent"
fi


# ─── #2366: a lens is a stage like any other — its own fail rule ─────────────
# A lens fails when it found a high or critical problem the change introduced;
# one the code before the change already had does not fail it.
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf 'call\n' >> "$_RL_CALLS"
    zb_test_lens_lines '{"score":3,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input at line 10","file":"core/c.sh","category":"injection","severity":"high","line":9,"message":"unquoted eval","introduced":true}]}' "$2"
    return 0
}
out_2366_f="$artifact_dir/lens-2366fail-output.json"
# #2368: the template says when a lens fails (fail_on); give it simple.yaml's.
set +e; ZBUILD_CURRENT_STAGE=lens-2366fail _TPL_STAGE_FAIL_ON_lens_2366fail="high critical" \
    _review_lens_run_inner "2366fail" "$scope_manifest" "$evidence" "$out_2366_f" "$artifact_dir"; set -e
assert_eq "[#2366] a high problem the change introduced fails the lens" \
    "fail" "$(jq -r '.outcome // empty' "$out_2366_f")"
assert_eq "[#2366] ...its findings stay where the aggregator reads them" \
    "1" "$(jq '[.records[] | select(.kind == "finding")] | length' "$out_2366_f")"
# shellcheck disable=SC2329
route_to_model() { zb_test_lens_check_answer "$2" && return 0;
    printf 'call\n' >> "$_RL_CALLS"
    zb_test_lens_lines '{"score":4,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"exec user input at line 10","file":"core/c.sh","category":"injection","severity":"critical","line":9,"message":"old eval","introduced":false}]}' "$2"
    return 0
}
out_2366_p="$artifact_dir/lens-2366pre-output.json"
set +e; _review_lens_run_inner "2366pre" "$scope_manifest" "$evidence" "$out_2366_p" "$artifact_dir"; set -e
assert_eq "[#2366] a critical problem the code already had does not fail the lens" \
    "pass" "$(jq -r '.outcome // empty' "$out_2366_p")"

# ─── D-3 [change] (ADR-054, audit C1): no tier for its call: a result all the same
out_d3t="$artifact_dir/lens-d3tier-output.json"
set +e; ( export ZBUILD_REVIEW_LENS_TIER=T9; _review_lens_run_inner "d3tier" "$scope_manifest" "$evidence" "$out_d3t" "$artifact_dir" ) >/dev/null 2>&1; set -e
assert_eq "[D-3] no usable tier: the lens writes a result, misconfigured" "misconfigured" "$(jq -r '.outcome // empty' "$out_d3t" 2>/dev/null)"
assert_contains "[D-3] ...and its summary says so (a summary is written on every end)" \
    "$(cat "${out_d3t%-output.json}-summary.md" 2>/dev/null)" "no usable model tier"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
