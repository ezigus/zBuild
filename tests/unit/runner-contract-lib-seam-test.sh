#!/usr/bin/env bash
# tests/unit/runner-contract-lib-seam-test.sh — the contract-reader seam (#1783).
#
#   SPEC-1 [change]: the snapshot set is DERIVED, so it includes the transitive
#                    deps the old hand-list missed (env-scrub; merge-base via shape-floor)
#   SPEC-2 [change]: the snapshot is a self-contained root — every lib it copies
#                    can be sourced from it without reaching outside
#   SPEC-3 [change]: no once-guard — a later call picks up a changed tree
#   SPEC-4 [change]: a design whose reported WIRING targets a contract lib is detected
#   SPEC-5 [guard] : a design with no contract-lib target is NOT detected
#
# The engine grades a run with the contract readers from the INSTALLED engine.
# When the run's own change edits one of those libs, the pre-change reader
# judges the fix and the verdict cannot move. This seam is the carve-out.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "runner — contract-reader seam (#1783)"
setup_test_env "runner-contract-lib-seam"

# runner.sh is guarded, so sourcing yields its functions without running a pipeline.
# shellcheck source=/dev/null
source "$REPO_ROOT/core/pipeline/runner.sh" >/dev/null 2>&1 || true

# At the merge-base these functions do not exist yet. Stub them to a failing
# value rather than letting `set -e` kill the file on the first call: an aborted
# baseline marks NO assertion, so every [change] SPEC here would be inconclusive
# instead of red, and the negative control would prove nothing.
declare -F _runner_contract_lib_closure >/dev/null 2>&1 \
    || _runner_contract_lib_closure() { return 1; }
declare -F _runner_snapshot_contract_libs >/dev/null 2>&1 \
    || _runner_snapshot_contract_libs() { return 1; }
declare -F _runner_design_targets_contract_lib >/dev/null 2>&1 \
    || _runner_design_targets_contract_lib() { return 1; }

LIB="$REPO_ROOT/scripts/lib"

# ─── SPEC-1: the set is derived, not hand-listed ─────────────────────────────
print_test_section "1. closure includes transitive dependencies"

CLOSURE="$(_runner_contract_lib_closure "$LIB" || true)"

assert_contains "[SPEC-1] closure includes env-scrub.sh (sourced by acceptance-negctl)" \
    "$CLOSURE" "env-scrub.sh"
assert_contains "[SPEC-1] closure includes merge-base.sh (sourced by shape-floor)" \
    "$CLOSURE" "merge-base.sh"
assert_contains "[SPEC-1] closure still includes the entry points" \
    "$CLOSURE" "acceptance-negctl.sh"

# ─── SPEC-2: the snapshot is a self-contained root ───────────────────────────
print_test_section "2. snapshot is self-contained"

SNAP="$TEST_TEMP_DIR/snap"
rc=0
_runner_snapshot_contract_libs "$LIB" "$SNAP" || rc=$?
assert_eq "[SPEC-2] snapshot succeeds" "0" "$rc"

# The real property: every same-dir `source` inside a copied lib resolves within
# the snapshot. A missing transitive dep is an UNGUARDED source, so it breaks the
# reader at parse time rather than degrading.
_missing=0
for _f in "$SNAP"/*.sh; do
    [[ -f "$_f" ]] || continue
    while IFS= read -r _dep; do
        [[ -z "$_dep" ]] && continue
        [[ -f "$SNAP/$_dep" ]] || _missing=$((_missing + 1))
    done < <(/usr/bin/grep -oE '^[[:space:]]*(source|\.)[[:space:]]+"\$[A-Za-z_][A-Za-z0-9_]*/[A-Za-z0-9._-]+\.sh"' \
                "$_f" 2>/dev/null | sed -E 's#.*/([A-Za-z0-9._-]+\.sh)"$#\1#')
done
assert_eq "[SPEC-2] every same-dir dependency resolves inside the snapshot" "0" "$_missing"

# ─── SPEC-3: no once-guard — the snapshot tracks the tree ────────────────────
print_test_section "3. snapshot refreshes rather than freezing"

FAKE="$TEST_TEMP_DIR/tree/scripts/lib"
mkdir -p "$FAKE"
for _f in $(_runner_contract_lib_closure "$LIB" || true); do cp "$LIB/$_f" "$FAKE/$_f" 2>/dev/null || true; done

SNAP2="$TEST_TEMP_DIR/snap2"
_runner_snapshot_contract_libs "$FAKE" "$SNAP2" >/dev/null 2>&1 || true

printf '\n# ZBUILD_1783_MARKER\n' >> "$FAKE/acceptance-block.sh" 2>/dev/null || true
_runner_snapshot_contract_libs "$FAKE" "$SNAP2" >/dev/null 2>&1 || true

_hits="$(/usr/bin/grep -cF 'ZBUILD_1783_MARKER' "$SNAP2/acceptance-block.sh" 2>/dev/null || true)"
assert_eq "[SPEC-3] a second snapshot picks up a changed lib (no once-guard)" \
    "1" "${_hits//[^0-9]/}"

# ─── SPEC-4 / SPEC-5: declarative detection off the design's WIRING ──────────
print_test_section "4. detection keys on the design's declared WIRING targets"

# Deliberately NOT sourcing acceptance-block.sh here. Pre-sourcing it made these
# assertions pass while the live path was dead: the WIRING reader is defined in
# that lib, which only PLUGINS source, and they run inside a subshell whose
# definitions never reach the runner. The detection must stand up in the shell
# the runner actually has — which is this one.
assert_eq "[SPEC-4] the WIRING reader is NOT pre-loaded (matches the live runner shell)" \
    "" "$(declare -F acceptance_list_wiring 2>/dev/null || true)"

# #2189: detection keys on the WIRING files the design REPORTED (the run's
# artifacts/stage-reports.json), not on design.md read by path.
mk_design() {   # <state_dir> <wiring target>
    mkdir -p "$1/artifacts"
    jq -n --arg t "$2" '{wiring_files: [$t]}' > "$1/artifacts/stage-reports.json"
}

D_HIT="$TEST_TEMP_DIR/state-hit"
mk_design "$D_HIT" "scripts/lib/acceptance-negctl.sh"
_out="$(_runner_design_targets_contract_lib "$D_HIT" "$LIB" 2>/dev/null || true)"
assert_contains "[SPEC-4] a WIRING target inside the contract-reader set is detected" \
    "$_out" "acceptance-negctl.sh"

D_MISS="$TEST_TEMP_DIR/state-miss"
mk_design "$D_MISS" "plugins/tool/pr-delivery/lib/open.sh"
_out2="$(_runner_design_targets_contract_lib "$D_MISS" "$LIB" 2>/dev/null || true)"
assert_eq "[SPEC-5] an ordinary WIRING target does not trigger self-grading" "" "$_out2"

# A stage's reader of its records is part of the contract (ADR-077, decided
# with the user 2026-12-07: design's and intake's readers moved out of
# scripts/lib): a design that wires one grades its run with its own copy.
D_RDR="$TEST_TEMP_DIR/state-reader"
mk_design "$D_RDR" "plugins/agent/design/lib/reader-contract.sh"
assert_eq "[RDS1] a WIRING target that is a stage's reader is detected" "plugins/agent/design/lib/reader-contract.sh" \
    "$(_runner_design_targets_contract_lib "$D_RDR" "$LIB" 2>/dev/null || true)"
D_RDX="$TEST_TEMP_DIR/state-reader-x"
mk_design "$D_RDX" "plugins/agent/design/lib/records.sh"
assert_eq "[RDS1] ...another file of the stage is not" "" "$(_runner_design_targets_contract_lib "$D_RDX" "$LIB" 2>/dev/null || true)"

# A same-named file OUTSIDE scripts/lib is not this seam.
D_DECOY="$TEST_TEMP_DIR/state-decoy"
mk_design "$D_DECOY" "vendor/other/merge-base.sh"
_out3="$(_runner_design_targets_contract_lib "$D_DECOY" "$LIB" 2>/dev/null || true)"
assert_eq "[SPEC-5] a same-named file outside scripts/lib does not trigger it" "" "$_out3"

# ─── SPEC-6 / SPEC-7: the snapshot copies all of scripts/lib (ADR-057 §1) ────
# #1752 run 37920468204: build moved a helper into a new sibling and loaded it
# with `source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/<file>.sh"`. The
# closure does not follow that form, so the sibling was left out of the snapshot,
# the gates failed to load, and the acceptance check passed having checked
# nothing. helpers.sh is loaded the same way today and was never copied either.
print_test_section "6. the snapshot copies every top-level lib, however it is loaded"

T6="$TEST_TEMP_DIR/tree6/scripts/lib"
mkdir -p "$T6"
for _f in "$LIB"/*.sh; do cp "$_f" "$T6/" 2>/dev/null || true; done
printf '#!/usr/bin/env bash\nzb_sibling_1752() { printf sibling-loaded; }\n' > "$T6/zb-sibling-1752.sh"
printf '\n# shellcheck source=/dev/null\nsource "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/zb-sibling-1752.sh"\n' \
    >> "$T6/acceptance-block.sh"
SNAP6="$TEST_TEMP_DIR/snap6"
_runner_snapshot_contract_libs "$T6" "$SNAP6" >/dev/null 2>&1 || true
assert_file_exists "[SPEC-6] a sibling loaded with the \$(cd …) form is in the snapshot" \
    "$SNAP6/zb-sibling-1752.sh"
assert_file_exists "[SPEC-6] helpers.sh (loaded with the \$(cd …) form) is in the snapshot" \
    "$SNAP6/helpers.sh"
_s6="$(bash -c 'source "$1/acceptance-block.sh" >/dev/null 2>&1; zb_sibling_1752' _ "$SNAP6" 2>/dev/null || true)"
assert_eq "[SPEC-6] the snapshot's acceptance-block.sh loads the sibling from the snapshot" \
    "sibling-loaded" "$_s6"

SNAP7="$TEST_TEMP_DIR/snap7"
_runner_snapshot_contract_libs "$LIB" "$SNAP7" >/dev/null 2>&1 || true
_absent=""
for _f in "$LIB"/*.sh; do
    [[ -f "$SNAP7/${_f##*/}" ]] || _absent="$_absent ${_f##*/}"
done
assert_eq "[SPEC-7] every top-level scripts/lib/*.sh of the real tree is in the snapshot" "" "$_absent"
# CS8 (audit A2, ADR-057 §1): the snapshot is a whole root, the kinds'
# definitions with it: a reader loaded from it reads its records, with no
# engine tree or run's tree beside it.
_cs8="$(cd "$TEST_TEMP_DIR" && env -u ZBUILD_RECORD_RULES -u ZBUILD_REPO_ROOT bash -c 'source "$1/record-jq.sh" && jq "${ZB_REC_RULES_ARGS[@]}" -nr "$ZB_REC_JQ"'"'"'rec_findkind'"'"'' _ "$SNAP7" 2>&1 || true)"
assert_eq "[CS8] a reader loaded from the snapshot finds the kinds' definitions in it" "finding" "$_cs8"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
