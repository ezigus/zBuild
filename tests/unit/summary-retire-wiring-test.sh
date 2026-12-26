#!/usr/bin/env bash
# tests/unit/summary-retire-wiring-test.sh — one path for stage feedback (#1979).
#
# Before #1976 every consumer of another stage's output paid for it twice: a
# `feedback:` wire in each template, and a bespoke reader in the plugin
# (_build_read_prior_gate, _design_read_design_gate_feedback). Two consumers,
# two readers, and a third would have cost a third.
#
# #1977 marked gate_feedback `summary: true` while its wire was still in place,
# so the same content would reach the build prompt TWICE — once framed "resolve
# every finding above", once framed "context, not instruction". Contradictory
# framing of identical text is worse than either alone. This retires the wires
# and the readers, and moves the imperative framing into the collector where it
# applies to any failing gate rather than to two hand-named ones.
#
#   SPEC-1 [change]: a FAILED stage's summary is framed as findings to resolve,
#                    not as passive context — the imperative the wired path
#                    carried must not be lost with the wire
#   SPEC-2 [guard] : a PASSED stage's summary stays plain context
#   SPEC-3 [change]: both bespoke readers are gone
#   SPEC-4 [change]: both retired wires are gone from both templates, and no
#                    inert declaration is left behind (the #1865/#1898 lesson)
#   SPEC-5 [change]: design's self-feedback wire is retired too (ADR-067 §1,
#                    amended 2026-10-12) — design gets its own latest output
#                    under Previous work (ADR-067 §1), so no template wires any
#                    feedback:
#   SPEC-6 [guard] : no prompt section still cross-references a heading that no
#                    longer exists
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/manifest-graph.sh
source "$REPO_ROOT/scripts/lib/manifest-graph.sh"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh" 2>/dev/null || true
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" 2>/dev/null || true
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"

print_test_header "retire the hand-plumbed feedback wiring (#1979)"
setup_test_env "summary-retire-wiring"

STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; PROOT="$TEST_TEMP_DIR/plugins"
mkdir -p "$ART" "$PROOT/tool/rw-gate"

cat > "$PROOT/tool/rw-gate/manifest.yaml" <<'EOF'
id: rw-gate
name: RW Gate
kind: tool
version: 0.0.1
convergence: gate
hooks:
  run: rwg_run
inputs: []
outputs:
  - id: rw_gate_result
    path: ${artifact_dir}/rw-gate-output.json
    type: json
    required: true
    primary: true
  - id: rw_gate_detail
    path: ${artifact_dir}/rw-gate-detail.txt
    type: text
    required: false
    summary: true
EOF
zb_test_stage_of "$PROOT/tool/rw-gate/manifest.yaml"
printf 'rwg_run() { return 0; }\n' > "$PROOT/tool/rw-gate/plugin.sh"
_TPL_STAGES=(rw-gate)
printf 'GATE-FINDINGS-BODY\n' > "$ART/rw-gate-detail.txt"

_state_with_verdict() {
    cat > "$STATE/pipeline-state.json" <<EOF
{"schema_version":1,"stage_statuses":{"rw-gate":"$1"},"stage_verdicts":{"rw-gate":"$2"}}
EOF
    zb_test_previous_work "$STATE/pipeline-state.json" "$PROOT" 2>/dev/null || true
}

# ─── SPEC-1 / SPEC-2: framing follows the verdict ────────────────────────────
print_test_section "1. a failed stage's summary is framed as findings to resolve"

FAILED_BLOCK="$(_state_with_verdict failed fail)"
assert_contains "[SPEC-1] the failing stage's body is present" "$FAILED_BLOCK" "GATE-FINDINGS-BODY"
# Case-insensitive: the requirement is that the framing is imperative, not that
# it is shouted.
# #2271: findings to answer — every stage answers each one itself.
if grep -qiF '(verdict: fail)' <<< "$FAILED_BLOCK"; then
    assert_pass "[SPEC-1] and it is framed as something to resolve"
else
    assert_fail "[SPEC-1] and it is framed as something to resolve" \
        "no imperative framing on a failed stage"
fi
assert_eq "[SPEC-1] naming no stage (#2863)" "0" "$(grep -cF -- rw-gate <<< "$FAILED_BLOCK" || true)"

print_test_section "2. a passing stage's summary stays plain context"

PASS_BLOCK="$(_state_with_verdict complete pass)"
assert_contains "[SPEC-2] the passing stage's body is still present" "$PASS_BLOCK" "GATE-FINDINGS-BODY"
if grep -qiF 'resolve every finding' <<< "$PASS_BLOCK"; then
    assert_fail "[SPEC-2] a passing stage is not framed as findings" \
        "the imperative framing leaked onto a passing stage"
else
    assert_pass "[SPEC-2] a passing stage is not framed as findings"
fi

# ─── SPEC-3: the bespoke readers are gone ────────────────────────────────────
print_test_section "3. the per-plugin readers are retired"

_ctx="$REPO_ROOT/plugins/agent/build/lib/context.sh"
if grep -qF '_build_read_prior_gate' "$_ctx" "$REPO_ROOT/plugins/agent/build/plugin.sh" 2>/dev/null; then
    assert_fail "[SPEC-3] _build_read_prior_gate is gone" "the bespoke reader survives"
else
    assert_pass "[SPEC-3] _build_read_prior_gate is gone"
fi

if grep -qF '_design_read_design_gate_feedback' "$REPO_ROOT/plugins/agent/design/plugin.sh" "$REPO_ROOT"/plugins/agent/design/lib/*.sh 2>/dev/null; then
    assert_fail "[SPEC-3] _design_read_design_gate_feedback is gone" "the reader survives"
else
    assert_pass "[SPEC-3] _design_read_design_gate_feedback is gone"
fi

# ─── SPEC-4: the wires are gone, and nothing inert is left ───────────────────
print_test_section "4. the retired wires are gone from both templates"

for _t in simple deployed; do
    _f="$REPO_ROOT/config/templates/${_t}.yaml"
    if grep -qF 'output: gate_feedback' "$_f" 2>/dev/null; then
        assert_fail "[SPEC-4] $_t: the gate_feedback wire is retired" "wire still present"
    else
        assert_pass "[SPEC-4] $_t: the gate_feedback wire is retired"
    fi
    if grep -qF 'output: design_gate_feedback' "$_f" 2>/dev/null; then
        assert_fail "[SPEC-4] $_t: the design_gate_feedback wire is retired" "wire still present"
    else
        assert_pass "[SPEC-4] $_t: the design_gate_feedback wire is retired"
    fi
done

# An input declaration nothing wires is exactly the inert-declaration defect
# #1865 deleted and #1898 was split out of.
for _m in "$REPO_ROOT/config/stages/build.yaml" \
          "$REPO_ROOT/config/stages/design.yaml"; do
    _n="$(basename "$(dirname "$_m")")"
    if grep -qE '^inputs:' "$_m"; then
        assert_fail "[SPEC-4] $_n leaves no inert input declaration" \
            "an inputs: block is still declared"
    else
        assert_pass "[SPEC-4] $_n leaves no inert input declaration"
    fi
done

# ─── SPEC-5: no template wires feedback ──────────────────────────────────────
# Design's own prior design.md reaches it under Previous work (ADR-067 §1), so
# the self-feedback wire went with the others.
print_test_section "5. no template wires feedback:"
for _t in simple deployed; do
    if grep -qE '^[[:space:]]+feedback:' "$REPO_ROOT/config/templates/$_t.yaml" 2>/dev/null; then
        assert_fail "[SPEC-5] $_t.yaml wires no feedback:" "a feedback: block remains"
    else
        assert_pass "[SPEC-5] $_t.yaml wires no feedback:"
    fi
done

# ─── SPEC-6: no dangling cross-reference ─────────────────────────────────────
# The tautology section pointed at "the PRIOR GATE FEEDBACK above". A heading
# that no longer exists is a prompt asserting an engine fact nothing provides
# (EPIC #1811).
print_test_section "6. no prompt text references a heading that is gone"

_pr="$REPO_ROOT/plugins/agent/build/lib/prompt.sh"
if grep -qF 'PRIOR GATE FEEDBACK' "$_pr" 2>/dev/null; then
    assert_fail "[SPEC-6] nothing still references the retired heading" \
        "PRIOR GATE FEEDBACK is still referenced in the prompt"
else
    assert_pass "[SPEC-6] nothing still references the retired heading"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
