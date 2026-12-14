#!/usr/bin/env bash
# tests/unit/lint-contract-scope-derivation-test.sh — EPIC #1277 / issue #1279.
#
# lint-contract's check-scope is DERIVED from the manifests (ADR-047 §5), not a
# hardcoded roster: a manifest is in scope iff it is a stage — it writes a stage
# result (provides.result_contract). (Declared inputs, which the old graph was
# built from, are retired — ADR-055 §1, amended 2026-10-12.) This test guards
# two properties:
#
#   STRANGLER (SPEC-1): the derived scope is a SUPERSET-OR-EQUAL of the old curated
#     list (_LC_STAGE_IDS_TO_CHECK) — scope can never silently NARROW below what the
#     hand-maintained list validated.
#
#   FICTITIOUS-STAGE HARNESS (SPEC-2/3/4): a brand-new, fictitiously-named stage is
#     picked up by lint-contract with ZERO edits to the mechanic
#     (scripts/lib/lint-contract.sh) — proving the scope is stage-agnostic. A
#     backend service (writes no stage result) stays out of scope for free.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
LINT="$REPO_ROOT/scripts/lib/lint-contract.sh"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/manifest-graph.sh
source "$REPO_ROOT/scripts/lib/manifest-graph.sh"

print_test_header "lint-contract scope derivation + fictitious-stage harness (#1279)"
setup_test_env "lint-contract-scope-derivation"

# ─── SPEC-1: strangler — derived scope ⊇ curated list ────────────────────────
# Recompute stage membership over the REAL plugins tree the same way
# lint-contract does, then assert every curated id that has a manifest is in it.
declare -A _IS_STAGE=() _MANIFEST_ID=() _ROLE_ID=()
while IFS= read -r -d '' m; do
    id="$(manifest_graph_get_stage_id "$m")"; [[ -z "$id" ]] && continue
    _MANIFEST_ID["$id"]=1
    _role="$(awk '/^provides:/{p=1;next} p&&/^[A-Za-z_]/{p=0} p&&/^[[:space:]]+role:/{sub(/^[[:space:]]+role:[[:space:]]*/,"");gsub(/["'"'"']/,"");print;exit}' "$m")"
    [[ -n "$_role" ]] && _ROLE_ID["$_role"]="$id"
    grep -qE '^[[:space:]]+result_contract:' "$m" && _IS_STAGE["$id"]=1
done < <(find "$REPO_ROOT/plugins" -name manifest.yaml -not -path '*/tests/*' -print0 2>/dev/null)

# in-scope iff a stage (mirrors _lc_id_in_scope). Resolve curated ids that are
# role-bound stage names (e.g. acceptance-gate) via the role→id map.
_derived_in_scope() {
    local s="$1" rid
    [[ -n "${_IS_STAGE[$s]:-}" ]] && return 0
    rid="${_ROLE_ID[${s//-/_}]:-}"
    [[ -n "$rid" && -n "${_IS_STAGE[$rid]:-}" ]]
}

# #979: mirrors _LC_STAGE_IDS_TO_CHECK in scripts/lib/lint-contract.sh after the
# compound-quality lattice (test_assessment, cq-*, review) was retired.
_CURATED=(intake plan design build test acceptance-gate pr deploy validate monitor)
_strangler_ok=1
for cur in "${_CURATED[@]}"; do
    # deploy/validate/monitor have no manifest yet — skip (nothing to validate).
    [[ -z "${_MANIFEST_ID[$cur]:-}" && -z "${_ROLE_ID[${cur//-/_}]:-}" ]] && continue
    if ! _derived_in_scope "$cur"; then
        _strangler_ok=0
        printf '  strangler: curated id NOT in derived scope: %s\n' "$cur" >&2
    fi
done
assert_eq "SPEC-1: derived scope ⊇ curated _LC_STAGE_IDS_TO_CHECK (strangler)" "1" "$_strangler_ok"

# ─── Fictitious-stage fixture plugins tree ───────────────────────────────────
FIXROOT="$TEST_TEMP_DIR/plugins"
mkdir -p "$FIXROOT/agent/producer" "$FIXROOT/agent/frobnicate" "$FIXROOT/tool/backend-svc"

cat > "$FIXROOT/agent/producer/manifest.yaml" <<'EOF'
id: producer
name: Producer
kind: agent
version: 0.0.1
provides:
  result_contract: 3
outputs:
  - id: real_out
    path: "${artifact_dir}/producer.json"
    type: producer.json@1
    format: json
    required: true
    primary: true
  - id: producer_summary
    path: "${artifact_dir}/producer-summary.md"
    type: producer-summary.md@1
    format: markdown
    required: true
    summary: true
EOF
zb_test_stage_of "$FIXROOT/agent/producer/manifest.yaml"

# frobnicate — a fictitiously-named STAGE (writes a stage result) that declares
# no summary output. If the derivation onboards it, lint MUST flag the missing
# summary (ADR-055 §9).
cat > "$FIXROOT/agent/frobnicate/manifest.yaml" <<'EOF'
id: frobnicate
name: Frobnicate
kind: agent
version: 0.0.1
provides:
  result_contract: 3
outputs:
  - id: frob_out
    path: "${artifact_dir}/frob.json"
    type: frob.json@1
    format: json
    required: true
    primary: true
EOF
zb_test_stage_of "$FIXROOT/agent/frobnicate/manifest.yaml"

# backend-svc — a service that writes no stage result. It deliberately declares
# no summary; if it were in scope, lint would flag it.
cat > "$FIXROOT/tool/backend-svc/manifest.yaml" <<'EOF'
id: backend-svc
name: Backend service
kind: tool
version: 0.0.1
outputs:
  - id: svc_out
    path: "${artifact_dir}/svc.json"
    type: svc.json
    required: true
    primary: true
EOF
zb_test_stage_of "$FIXROOT/tool/backend-svc/manifest.yaml"

# SPEC-4a baseline: snapshot the mechanic BEFORE any lint run, so a mutation
# during the run below would be caught.
_sha_before="$(shasum "$LINT" | awk '{print $1}')"

set +e
_out="$(ZBUILD_PLUGINS_ROOT="$FIXROOT" bash "$LINT" 2>&1)"; _rc=$?
set -e

# SPEC-2: the fictitiously-named stage entered scope via derivation → its contract
# violation is caught (rc!=0, message names it).
assert_eq "SPEC-2: fictitious stage is linted (rc=1)" "1" "$_rc"
assert_contains "SPEC-2: violation names the fictitious stage 'frobnicate'" "$_out" "frobnicate"
assert_contains "SPEC-2: violation is the missing summary" "$_out" "SUMMARY_MISSING"

# SPEC-3: the backend service (writes no stage result) is NOT in scope — its
# missing summary is NOT flagged (would-be complaint absent).
if [[ "$_out" == *"backend-svc"* ]]; then
    assert_fail "SPEC-3: backend-svc (no stage result) stays OUT of scope" "lint flagged backend-svc: $_out"
else
    assert_pass "SPEC-3: backend-svc (no stage result) stays OUT of scope"
fi

# SPEC-4: onboarding the fictitious stage required ZERO stage-specific code in the
# mechanic. Proven two ways: (a) the mechanic is byte-identical before/after the lint
# runs (it never self-modifies / hardcodes the new stage; _sha_before snapshotted
# above the first run), and (b) the mechanic source contains no fixture stage-name
# literal — the scope is derived, not enumerated.
_sha_after="$(shasum "$LINT" | awk '{print $1}')"
assert_eq "SPEC-4a: lint-contract.sh is byte-identical after onboarding a new stage" "$_sha_before" "$_sha_after"
if grep -q "frobnicate" "$LINT"; then
    assert_fail "SPEC-4b: mechanic names no fixture stage" "lint-contract.sh contains 'frobnicate'"
else
    assert_pass "SPEC-4b: mechanic names no fixture stage (scope is derived, not enumerated)"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
