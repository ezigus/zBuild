#!/usr/bin/env bash
# tests/unit/template-resolvability-preflight-test.sh — EPIC #1277 / issue #1282.
#
# ADR-047 §5: the engine-owned _ZBUILD_CANONICAL_STAGES closed-vocabulary fence is
# retired (fully deleted in #1299); its membership role is the FAIL-CLOSED, manifest-
# derived resolvability preflight (_runner_validate_leaf_resolvability, core/pipeline/
# runner.sh), and its canonical-order role the upstream-input data-dependency DAG
# (core/pipeline/contract-validator.sh). This test guards:
#
#   FICTITIOUS-STAGE HARNESS (SPEC-1/2/3): a brand-new, fictitiously-named stage
#     (`frobnicate`) with a valid plugin + fixture template LOADS and its leaf
#     RESOLVES via resolve_stage_plugin — with ZERO edits to core/pipeline/template.sh
#     (byte-identical shasum, contains no `frobnicate` literal). The mechanics name no
#     stage.
#
#   FAIL-CLOSED PREFLIGHT (SPEC-4/5): an unresolvable leaf ERRORS (not warns) at load
#     with the pinned ADR-047 §5 message naming the id.
#
#   SOLE-ENFORCEMENT (SPEC-6/6b): the preflight ACCEPTS the shipped production template
#     corpus (config/templates — every leaf resolves; test fixtures under
#     tests/fixtures/templates are EXCLUDED, they deliberately carry synthetic stages
#     with no backing plugin) and REJECTS templates with a genuinely-unresolvable leaf.
#     The preflight stands on its own — the old canonical fence +
#     ZBUILD_LEGACY_STAGE_VALIDATION baseline are deleted (#1299).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TEMPLATE_SH="$REPO_ROOT/core/pipeline/template.sh"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/engine-parts.sh
source "$REPO_ROOT/tests/lib/engine-parts.sh"

print_test_header "template resolvability preflight + fictitious-stage harness (#1282)"
setup_test_env "template-resolvability-preflight"

# Source the mechanics: template.sh (load_template) + dispatch.sh (resolve_stage_plugin)
# + runner.sh (_runner_validate_leaf_resolvability). runner.sh guards its main behind
# an execution check, so sourcing only defines functions.
# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/dispatch.sh"
# shellcheck disable=SC1090
source "$TEMPLATE_SH"
# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/runner.sh"

# ─── SPEC-4a baseline: snapshot template.sh BEFORE any load, so a mutation during
# the harness below would be caught (the mechanic must never self-modify).
_tpl_sha_before="$(shasum "$TEMPLATE_SH" | awk '{print $1}')"

# ─── Fictitious-stage fixture plugins tree ───────────────────────────────────
# `frobnicate` — a fictitiously-named stage. kind: tool keeps the manifest minimal
# (agent kind would require requires.core: [redaction]). It declares provides.role
# so resolve_stage_plugin resolves it role-first (ADR-042); the fixture template's
# stage carries the same role.
FIXROOT="$TEST_TEMP_DIR/plugins"
mkdir -p "$FIXROOT/tool/frobnicate"
cat > "$FIXROOT/tool/frobnicate/manifest.yaml" <<'EOF'
id: frobnicate
name: Frobnicate Stage
kind: tool
version: 0.0.1
hooks:
  run: frobnicate_run
inputs: []
outputs:
  - id: frob_out
    path: "${artifact_dir}/frob.json"
    type: frob.json
    required: true
    primary: true
provides:
  role: frobnicator
  result_contract: 3
EOF

# Fixture template whose flow uses the fictitious stage as a leaf (role-bound).
FROB_TPL="$TEST_TEMP_DIR/frob.yaml"
cat > "$FROB_TPL" <<'EOF'
id: frob
name: Frobnicate Pipeline
defaults:
  strategy: fanout

stages:
  - id: frobnicate
    gate: auto
    roles: [frobnicator]
EOF

# ─── SPEC-1: the fictitious-stage template LOADS at the template layer (no fence).
set +e
load_template "$FROB_TPL" 2>/dev/null
_rc_load=$?
set -e
assert_eq "SPEC-1: fictitious-stage template loads (rc=0)" "0" "$_rc_load"
assert_eq "SPEC-1: _TPL_STAGES contains the fictitious leaf" "frobnicate" "${_TPL_STAGES[0]:-}"

# ─── SPEC-2: the fictitious leaf RESOLVES to its plugin via resolve_stage_plugin.
# Template roles are loaded (above), so resolution is role-first.
_resolved="$(resolve_stage_plugin "frobnicate" "$FIXROOT" 2>/dev/null || true)"
assert_contains "SPEC-2: fictitious leaf resolves to its plugin dir" "$_resolved" "tool/frobnicate"

# ─── SPEC-2b: the runner resolvability preflight PASSES for the fictitious leaf.
_active=(frobnicate)
set +e
_runner_validate_leaf_resolvability _active "$FIXROOT" 2>/dev/null
_rc_pf=$?
set -e
assert_eq "SPEC-2b: resolvability preflight passes for resolvable leaf (rc=0)" "0" "$_rc_pf"

# ─── SPEC-3: the harness required ZERO stage-specific code in template.sh. Proven
# two ways: (a) template.sh is byte-identical before/after, and (b) it contains no
# `frobnicate` literal — resolution is manifest-derived, not enumerated.
_tpl_sha_after="$(shasum "$TEMPLATE_SH" | awk '{print $1}')"
assert_eq "SPEC-3a: template.sh byte-identical after onboarding a fictitious stage" "$_tpl_sha_before" "$_tpl_sha_after"
mapfile -t _ep_template < <(zb_test_engine_parts "$REPO_ROOT" core/pipeline/template.sh)
if grep -q "frobnicate" "${_ep_template[@]}"; then
    assert_fail "SPEC-3b: template.sh names no fixture stage" "template.sh contains 'frobnicate'"
else
    assert_pass "SPEC-3b: template.sh names no fixture stage (mechanics name no stage)"
fi

# ─── SPEC-4: an UNRESOLVABLE leaf ERRORS (fail-closed) with the pinned message. ─
_active_bad=(frobnicate no_such_stage_xyz)
set +e
_pf_out="$(_runner_validate_leaf_resolvability _active_bad "$FIXROOT" 2>&1)"
_rc_bad=$?
set -e
assert_eq "SPEC-4: unresolvable leaf → preflight returns non-zero (fail-closed)" "1" "$_rc_bad"
assert_contains "SPEC-4b: error names the unresolvable id" "$_pf_out" "no_such_stage_xyz"
assert_contains "SPEC-4c: error is the pinned ADR-047 §5 resolvability message" \
    "$_pf_out" "resolves to no plugin"

# ─── SPEC-5: an EMPTY leaf set is trivially satisfied (nothing to resolve). ─────
_active_empty=()
set +e
_runner_validate_leaf_resolvability _active_empty "$FIXROOT" 2>/dev/null
_rc_empty=$?
set -e
assert_eq "SPEC-5: empty leaf set → preflight passes (rc=0)" "0" "$_rc_empty"

# ─── SPEC-6: the preflight stands on its own (#1299 — the old canonical fence +
# ZBUILD_LEGACY_STAGE_VALIDATION baseline are deleted; the strangler-agreement
# framing retires with them). The property that must hold: the manifest-derived
# preflight ACCEPTS the SHIPPED templates (config/templates — every leaf resolves to
# a real plugin) and REJECTS a template with a genuinely-unresolvable leaf. No
# comparison to a legacy verdict — the preflight is now the sole membership
# enforcement.
#
# Scope note: only config/templates (the shipped, production templates) are asserted
# to fully resolve. tests/fixtures/templates deliberately contains synthetic stages
# with no backing plugin (harness fixtures), so they are NOT a resolvability corpus.
#
# NOTE: the template layer no longer fences on membership (load succeeds for any
# id); the resolvability preflight over the resolved leaves is what has teeth.
REAL_PLUGINS="$REPO_ROOT/plugins"

# The shipped corpus: every production template must LOAD and every resolved leaf
# must resolve to a real plugin (regression guard — no shipped template names a
# missing plugin).
_corpus=()
for _t in "$REPO_ROOT/config/templates"/*.yaml; do
    [[ -f "$_t" ]] && _corpus+=("$_t")
done
_corpus_ok=1
for _t in "${_corpus[@]}"; do
    set +e
    load_template "$_t" >/dev/null 2>&1
    _load_rc=$?
    set -e
    if [[ $_load_rc -ne 0 ]]; then
        _corpus_ok=0
        printf '  corpus REGRESSION: %s failed to load\n' "$(basename "$_t")" >&2
        continue
    fi
    # shellcheck disable=SC2034  # passed BY NAME to the resolvability helper
    local_leaves=("${_TPL_STAGES[@]+"${_TPL_STAGES[@]}"}")
    set +e
    _runner_validate_leaf_resolvability local_leaves "$REAL_PLUGINS" >/dev/null 2>&1
    _pf_rc=$?
    set -e
    if [[ $_pf_rc -ne 0 ]]; then
        _corpus_ok=0
        printf '  corpus REGRESSION: %s has an unresolvable leaf\n' "$(basename "$_t")" >&2
    fi
done
assert_eq "[SPEC-6] shipped corpus loads and every leaf resolves (preflight accepts, corpus=${#_corpus[@]})" "1" "$_corpus_ok"

# Synthetic membership-violation templates: a genuinely-unresolvable leaf MUST be
# rejected by the preflight (the teeth of the sole membership enforcement).
_MEMBER_BAD_1="$TEST_TEMP_DIR/member-bad-1.yaml"
cat > "$_MEMBER_BAD_1" <<'EOF'
id: member-bad-1
name: Member Bad 1
defaults:
  strategy: fanout
stages:
  - id: intake
    gate: auto
    roles: [intake]
  - id: zzz_bogus_stage
    gate: auto
    roles: [zzz_bogus_role]
EOF
_MEMBER_BAD_2="$TEST_TEMP_DIR/member-bad-2.yaml"
cat > "$_MEMBER_BAD_2" <<'EOF'
id: member-bad-2
name: Member Bad 2
defaults:
  strategy: fanout
stages:
  - id: qqq_not_a_stage
    gate: auto
    roles: [qqq_not_a_role]
EOF
_rejected=0
for _t in "$_MEMBER_BAD_1" "$_MEMBER_BAD_2"; do
    # Reset before each load so a load failure can never leave stale _TPL_STAGES
    # from the prior iteration masquerading as this template's leaves (Copilot #1352).
    _TPL_STAGES=()
    set +e
    load_template "$_t" >/dev/null 2>&1   # template layer no longer fences on id
    _bad_load_rc=$?
    set -e
    # A synthetic template must at least LOAD — its unresolvability is a role/plugin
    # concern caught by the preflight below, not a load-time fence. A load failure here
    # means the fixture is malformed; surface it rather than reading stale/empty stages.
    if [[ $_bad_load_rc -ne 0 ]]; then
        assert_fail "SPEC-6b: synthetic template loads before preflight ($_t)" "load_template rc=$_bad_load_rc"
        continue
    fi
    # shellcheck disable=SC2034  # passed BY NAME to the resolvability helper
    bad_leaves=("${_TPL_STAGES[@]+"${_TPL_STAGES[@]}"}")
    set +e
    _runner_validate_leaf_resolvability bad_leaves "$REAL_PLUGINS" >/dev/null 2>&1
    _bad_pf_rc=$?
    set -e
    [[ $_bad_pf_rc -ne 0 ]] && _rejected=$((_rejected + 1))
done
# Guard against a vacuous green: BOTH synthetic unresolvable-leaf templates must be
# rejected. If not, the resolvability path stopped catching truly-missing plugins.
assert_eq "SPEC-6b: preflight rejects both genuinely-unresolvable-leaf templates" "2" "$_rejected"

# ─── SPEC-7: ACCEPTED RESIDUAL — an order-only swap of two resolvable, dependency-
# free stages is NOT a resolvability failure. The new world's order enforcement is
# the data-dependency DAG (contract-validator, tested separately): no declared
# dependency = no constraint. This is the documented, accepted ADR-047 §5 residual.
# We prove the direction directly (no legacy-fence baseline): swapped resolvable
# leaves still resolve.
_ORDER_RESIDUAL="$TEST_TEMP_DIR/order-residual.yaml"
cat > "$_ORDER_RESIDUAL" <<'EOF'
id: order-residual
name: Order Residual
defaults:
  strategy: fanout
stages:
  - id: pr
    gate: auto
    roles: [pr]
  - id: intake
    gate: auto
    roles: [intake]
EOF
set +e
load_template "$_ORDER_RESIDUAL" >/dev/null 2>&1
set -e
_residual_leaves=("${_TPL_STAGES[@]+"${_TPL_STAGES[@]}"}")
set +e
_runner_validate_leaf_resolvability _residual_leaves "$REAL_PLUGINS" >/dev/null 2>&1
_residual_pf_rc=$?
set -e
assert_eq "SPEC-7: residual — swapped resolvable leaves still resolve (accepted, rc=0)" "0" "$_residual_pf_rc"

# ─── SPEC-8: fail-closed — ghost role with id-matching plugin → rc!=0, error ─
# CHANGE: before fail-closed, a ghost role falls to id-match (finds the
# spec8test plugin by id, rc=0). After fail-closed, rc=1 immediately and the
# error output names the unresolved role — id-match is NOT attempted.
mkdir -p "$FIXROOT/tool/spec8test"
cat > "$FIXROOT/tool/spec8test/manifest.yaml" <<'EOF'
id: spec8test
name: Spec8 Test Plugin
kind: tool
version: 0.0.1
inputs: []
outputs: []
EOF
_tsr_saved_s8="$(declare -f template_stage_roles)"
template_stage_roles() { [[ "$1" == "spec8test" ]] && printf '%s\n' "ghost_role"; }
set +e
_spec8_out="$(resolve_stage_plugin "spec8test" "$FIXROOT" 2>&1)"
_spec8_rc=$?
set -e
eval "$_tsr_saved_s8"
assert_eq "[SPEC-8] fail-closed: ghost_role declared, id-match plugin exists → rc=1" "1" "$_spec8_rc"
assert_contains "[SPEC-8] fail-closed error output names the unresolved role" "$_spec8_out" "ghost_role"

# ─── SPEC-9 (#2482, ADR-001): every stage declares its own two-letter id prefix.
# On #1805 run 42293991602 a SPEC and a requirement could take the same code,
# and design's checks told it two things that could not both hold. Each stage's
# ids now start with its own prefix, so no two stages' ids can be the same — and
# the engine refuses a stage without one, or two stages with the same one,
# whether or not the stage makes ids.
PXROOT="$TEST_TEMP_DIR/px"
_px_plugin() {   # <kind> <id> [id_prefix line]
    mkdir -p "$PXROOT/$1/$2"
    printf 'id: %s\nname: %s\nkind: %s\nversion: 0.0.1\n%s\nhooks:\n  run: %s_run\ninputs: []\noutputs: []\n' \
        "$2" "$2" "$1" "${3:-}" "$2" > "$PXROOT/$1/$2/manifest.yaml"
    printf '%s_run() { return 0; }\n' "$2" > "$PXROOT/$1/$2/plugin.sh"
}
_px_check() { discovery_cache_flush 2>/dev/null; yaml_cache_flush 2>/dev/null; set +e; _px_out="$(zb_id_prefixes_check "$PXROOT" 2>&1)"; _px_rc=$?; set -e; }
_px_plugin tool alpha 'id_prefix: AL'
_px_plugin tool beta
_px_check
assert_eq "[SPEC-9] a stage with no id_prefix: the engine refuses (rc 1)" "1" "$_px_rc"
assert_contains "[SPEC-9] ...naming the stage and its manifest" "$_px_out" "$PXROOT/tool/beta/manifest.yaml"
_px_plugin tool beta 'id_prefix: be'
_px_check
assert_eq "[SPEC-9] a prefix that is not two capital letters is refused" "1" "$_px_rc"
_px_plugin tool beta 'id_prefix: AL'
_px_check
assert_eq "[SPEC-9] two stages with the same prefix are refused" "1" "$_px_rc"
assert_contains "[SPEC-9] ...naming both" "$_px_out" "alpha"
assert_contains "[SPEC-9] ...naming both (2)" "$_px_out" "beta"
_px_plugin tool beta 'id_prefix: BE'
_px_plugin persona gamma
_px_check
assert_eq "[SPEC-9] every stage has its own: passes (a persona is not a stage)" "0" "$_px_rc"
# #2679 R3: a map stage's elements each write under a prefix of their own
# (id_prefixes), checked with the rest: one another stage holds is refused.
_px_plugin tool gamma2 $'id_prefix: GA\nid_prefixes:\n  one: GO\n  two: BE'
_px_check
assert_eq "[LR3E] an element prefix another stage holds is refused" "1" "$_px_rc"
assert_contains "[LR3E] ...naming the element" "$_px_out" "id_prefix 'BE' is declared by both"
_px_plugin tool gamma2 $'id_prefix: GA\nid_prefixes:\n  one: GO\n  two: GO'
_px_check
assert_eq "[LR3E] ...and two elements sharing one" "1" "$_px_rc"
_px_plugin tool gamma2 $'id_prefix: GA\nid_prefixes:\n  one: GO\n  two: gx'
_px_check
assert_eq "[LR3E] ...and one not two capital letters" "1" "$_px_rc"
_px_plugin tool gamma2 $'id_prefix: GA\nid_prefixes:\n  one: GO\n  two: GT'
_px_check
assert_eq "[LR3E] each its own: passes" "0" "$_px_rc"
discovery_cache_flush 2>/dev/null; yaml_cache_flush 2>/dev/null
set +e; _px_real="$(zb_id_prefixes_check "$REAL_PLUGINS" 2>&1)"; _px_real_rc=$?; set -e
assert_eq "[SPEC-9] every shipped stage declares its own prefix" "0" "$_px_real_rc"
[[ $_px_real_rc -eq 0 ]] || printf '%s\n' "$_px_real" >&2
assert_eq "[SPEC-9] intake's requirements start with RQ" "RQ" "$(awk '/^id_prefix:/{print $2}' "$REAL_PLUGINS/agent/intake/manifest.yaml")"
assert_eq "[SPEC-9] design's SPECs start with DS" "DS" "$(awk '/^id_prefix:/{print $2}' "$REAL_PLUGINS/agent/design/manifest.yaml")"
if grep -q 'zb_id_prefixes_check' "$REPO_ROOT/core/pipeline/runner.sh"; then
    assert_pass "[SPEC-9] the runner checks the prefixes before a run starts"
else
    assert_fail "[SPEC-9] the runner checks the prefixes before a run starts"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
