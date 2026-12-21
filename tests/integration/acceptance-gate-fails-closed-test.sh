#!/usr/bin/env bash
# tests/integration/acceptance-gate-fails-closed-test.sh — the gates fail closed
# (ADR-069 amendment 2026-10-09).
#
# #1752 run 37920468204: the contract-lib snapshot left out a sibling lib, the
# negative control died on `_ACCEPTANCE_TOUT: unbound variable`, and the
# acceptance gate wrote `verdict: pass` — "0 checked on the old and new code,
# 0 already done, 0 no code" — for a block that listed SPEC lines.
#
#   F1: a lib the gate's libraries load is missing → fail, naming it
#   F2: a lib the gate loads itself is missing → fail, naming it
#   F3: the #1752 shape — the libs load, a helper moved out is gone, the
#       negative control reports on no requirement → fail, not pass
#   F4: a whole-run skip still names each SPEC → still a pass (guard)
#   (F5 went with the shape floor, #2556)
#   F6: build's secret scan: merge-base.sh is missing → broken, not clean (#2371)
#   F7: the reason names every file that did not load
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# _design <repo> <records> — design's records for the run on <repo>, by design's
# own reply path (#2678), kept beside the repo (never in its working tree).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design() { zb_test_design "$TEST_TEMP_DIR/designs/${1##*/}" "$2" > /dev/null || echo "fixture: design refused the records for ${1##*/}" >&2; }

print_test_header "the gates fail closed (#1752)"
setup_test_env "acceptance-gate-fails-closed"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
GIT="$(command -v git)"

# A copy of every top-level lib — what the self-grading snapshot holds — with
# <missing> removed.
_lib_without() {
    local name="$1" missing="$2"
    local dir="$TEST_TEMP_DIR/lib-$name"
    mkdir -p "$dir"
    cp "$REPO_ROOT"/scripts/lib/*.sh "$dir/"; mkdir -p "$dir/records"; cp "$REPO_ROOT"/config/records/*.json "$dir/records/"   # as the snapshot is made
    [[ -n "$missing" ]] && rm -f "$dir/$missing"
    printf '%s' "$dir"
}

# A repo whose feature branch adds impl.sh and a test that needs it: SPEC-1 is a
# real negative control (fails on main, passes on feature).
_build_repo() {
    local repo; repo="$(setup_git_temp_repo "$1")"
    zb_fixture_repo_tests "$repo"   # its test commands (ADR-078 §5)
    (
        cd "$repo"
        "$GIT" checkout -q -b feature
        mkdir -p tests
        printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
        printf '%s\n' '#!/usr/bin/env bash
# [DSSPEC-1] feature is implemented
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1
# shellcheck disable=SC1090
source "$impl"; my_feature' > tests/feature-test.sh
        chmod +x impl.sh tests/feature-test.sh
        "$GIT" add -A; "$GIT" commit -q -m "feat"
    ) >/dev/null 2>&1
    _design "$repo" $'DSSPEC: proposed — feature is implemented\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature is implemented\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
    printf '%s' "$repo"
}

# _run_gate <repo> [lib_dir] — RESULT, RC
_run_gate() {
    local repo="$1" lib="${2:-}"
    local state_dir="$repo/.zbuild-state"
    mkdir -p "$state_dir/artifacts" "$state_dir/events"
    export ZBUILD_EVENTS_DIR="$state_dir/events"
    export ZBUILD_EVENTS_JSONL="$state_dir/events/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    cp "$TEST_TEMP_DIR/designs/${repo##*/}/design-output.json" "$state_dir/artifacts/design-output.json"
    zb_test_stage_index "$state_dir/stage-inputs.json" "$state_dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$state_dir/stage-inputs.json"
    set +e
    (
        unset _ZBUILD_ACCEPTANCE_GATE_LOADED _ACCEPTANCE_REACHABILITY_LOADED \
              _ACCEPTANCE_NEGCTL_LOADED _ACCEPTANCE_BLOCK_LOADED _ZBUILD_MERGE_BASE_LOADED \
              _ACCEPTANCE_COVERAGE_LOADED
        if [[ -n "$lib" ]]; then export ZBUILD_CONTRACT_LIB_DIR="$lib"; else unset ZBUILD_CONTRACT_LIB_DIR; fi
        cd "$repo" || exit 99
        # shellcheck disable=SC1090
        source "$REPO_ROOT/plugins/tool/test/plugin.sh"
        acceptance_gate_run "acceptance-gate" "$state_dir/pipeline-state.json"
    ) >/dev/null 2>&1
    RC=$?
    set -e
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
}

# ── Control: the fixture passes with the real libs ───────────────────────────
print_test_section "control: the fixture passes with every lib present"
R0="$(_build_repo fc-control)"
_run_gate "$R0" "$(_lib_without control "")"
assert_eq "control: outcome pass with every lib present" "pass" "$(jq -r .outcome <<<"$RESULT")"

# ── F1: a dependency of the gate's libraries does not load ───────────────────
print_test_section "F1: a library's own dependency is missing"
R1="$(_build_repo fc-f1)"
_run_gate "$R1" "$(_lib_without f1 env-scrub.sh)"
assert_eq "[F1] outcome broken when env-scrub.sh does not load — the gate could not do its work (#2366)" "broken" "$(jq -r .outcome <<<"$RESULT")"
assert_contains "[F1] the reason names the file that did not load" \
    "$(jq -r .reason <<<"$RESULT")" "env-scrub.sh"
assert_eq "[F1] rc 1" "1" "$RC"

# ── F2: a library the gate loads itself does not load ───────────────────────
print_test_section "F2: a library the gate loads is missing"
R2="$(_build_repo fc-f2)"
_run_gate "$R2" "$(_lib_without f2 acceptance-coverage.sh)"
assert_eq "[F2] outcome broken when acceptance-coverage.sh does not load" "broken" "$(jq -r .outcome <<<"$RESULT")"
assert_contains "[F2] the reason names it" "$(jq -r .reason <<<"$RESULT")" "acceptance-coverage.sh"

# ── F3: the #1752 shape — nothing evaluated is not a pass ────────────────────
print_test_section "F3: the block lists SPEC lines and none of them was checked"
R3="$(_build_repo fc-f3)"
L3="$(_lib_without f3 "")"
# What the #1752 build did: the helper left acceptance-block.sh for a sibling,
# loaded with the `$(cd …)` form, and the sibling is not there.
printf '\n# shellcheck source=/dev/null\nsource "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/zb-gone-1752.sh"\nunset -f _acceptance_timeout_prefix\n' \
    >> "$L3/acceptance-block.sh"
_run_gate "$R3" "$L3"
assert_eq "[F3] outcome broken when no SPEC got a status" "broken" "$(jq -r .outcome <<<"$RESULT")"
assert_contains "[F3] failures name nothing_checked" \
    "$(jq -c '.failures' <<<"$RESULT")" "nothing_checked"
assert_contains "[F3] the reason says no requirement was checked" \
    "$(jq -r .reason <<<"$RESULT")" "none of them was checked"
assert_eq "[F3] rc 1" "1" "$RC"

# ── F7: the reason names every file that did not load ────────────────────────
print_test_section "F7: the reason keeps every gate_load_failed entry"
_r7="$(
    # shellcheck disable=SC1090
    source "$REPO_ROOT/plugins/tool/test/plugin.sh" >/dev/null 2>&1
    _ag_build_reason "gate_load_failed:a-lib.sh" "gate_load_failed:b-lib.sh"
)"
assert_contains "[F7] the first file is named" "$_r7" "a-lib.sh"
assert_contains "[F7] the second file is named" "$_r7" "b-lib.sh"

# ── F4 (guard): a whole-run skip names each SPEC — still a pass ──────────────
print_test_section "F4: a test-only change still passes"
R4="$(setup_git_temp_repo fc-f4)"
zb_fixture_repo_tests "$R4"   # its test commands (ADR-078 §5)
(
    cd "$R4"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] test-only\nexit 0\n' > tests/feature-test.sh
    chmod +x tests/feature-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "test only"
) >/dev/null 2>&1
_design "$R4" $'DSSPEC: proposed — test-only\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: test-only\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
_run_gate "$R4"
assert_eq "[F4] a test-only change (no_prod_delta for SPEC-1) still passes" "pass" \
    "$(jq -r .outcome <<<"$RESULT")"

# ── F6: build's secret scan — merge-base.sh is missing (#2371) ───────────────
print_test_section "F6: build's secret scan is broken when merge-base.sh does not load"
L6="$(_lib_without f6 merge-base.sh)"
_O6="$(
    export ZBUILD_CONTRACT_LIB_DIR="$L6" ZBUILD_REPO_ROOT="$R0"
    unset _ZBUILD_BUILD_LOADED _ZBUILD_BUILD_SECRETS_LOADED _ZBUILD_MERGE_BASE_LOADED
    # shellcheck disable=SC1090
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    _build_secret_check "$R0" >/dev/null 2>&1
    printf '%s' "$_BUILD_SECRET_OUTCOME"
)"
assert_eq "[F6] the scan is broken, not clean" "broken" "$_O6"

cleanup_test_env
print_test_results
