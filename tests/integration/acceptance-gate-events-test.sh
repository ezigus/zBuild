#!/usr/bin/env bash
# Integration: acceptance.gate.complete event carries outcome and reason (#1722)
# DSEVNT-1..6: every exit path of acceptance_gate_run emits the closing event
# with outcome= and reason= matching the result it wrote.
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

print_test_header "acceptance-gate events — outcome and reason (#1722)"
setup_test_env "acceptance-gate-events"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
GIT="$(command -v git)"

# ── Repo builder ──────────────────────────────────────────────────────────────
# _build_repo <name> <head_test_body> [<impl>]
_build_repo() {
    local name="$1" body="$2" impl="${3:-impl.sh}"
    local repo; repo="$(setup_git_temp_repo "$name")"
    zb_fixture_repo_tests "$repo"   # its test commands (ADR-078 §5)
    (
        cd "$repo" || exit 1
        "$GIT" checkout -q -b feature
        mkdir -p tests "$(dirname "$impl")"
        printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > "$impl"
        printf '%s\n' "$body" > tests/feature-test.sh
        chmod +x tests/feature-test.sh "$impl"
        "$GIT" add -A; "$GIT" commit -q -m "feat"
    )
    printf '%s' "$repo"
}

# ── Gate runner ───────────────────────────────────────────────────────────────
# _run_gate <repo> [lib_dir] → sets RC, RESULT, EVENTS. With lib_dir, the gate
# loads its contract libraries from there (ZBUILD_CONTRACT_LIB_DIR), the way
# acceptance-gate-fails-closed-test.sh reaches a gate whose code is damaged.
_run_gate() {
    local repo="$1" lib="${2:-}"
    local state_dir="$repo/.zbuild-state"
    mkdir -p "$state_dir/artifacts"
    export ZBUILD_EVENTS_DIR="$state_dir/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
    export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    cp "$TEST_TEMP_DIR/designs/${repo##*/}/design-output.json" "$state_dir/artifacts/design-output.json" 2>/dev/null || true
    local _si_json="$state_dir/stage-inputs.json"
    zb_test_stage_index "$_si_json" "$state_dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$_si_json"
    # shellcheck disable=SC1090
    ( cd "$repo" || exit 99
      unset _ZBUILD_ACCEPTANCE_GATE_LOADED _ACCEPTANCE_REACHABILITY_LOADED \
            _ACCEPTANCE_NEGCTL_LOADED _ACCEPTANCE_BLOCK_LOADED _ZBUILD_MERGE_BASE_LOADED \
            _ACCEPTANCE_COVERAGE_LOADED
      if [[ -n "$lib" ]]; then export ZBUILD_CONTRACT_LIB_DIR="$lib"; else unset ZBUILD_CONTRACT_LIB_DIR; fi
      source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
        && acceptance_gate_run "acceptance-gate" "$state_dir/pipeline-state.json" ) >/dev/null 2>&1
    RC=$?
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
    EVENTS="$ZBUILD_EVENTS_JSONL"
}

# _lib_1752 <repo> — the #1752 shape (acceptance-gate-fails-closed-test.sh F3):
# a copy of the contract libraries whose acceptance-block.sh loads a sibling
# that is not there and loses a helper the negative control needs. Every
# library loads; the negative control reports on no requirement.
_lib_1752() {
    local lib="$1/.zbuild-lib-1752"
    mkdir -p "$lib"
    cp "$REPO_ROOT"/scripts/lib/*.sh "$lib/"; mkdir -p "$lib/records"; cp "$REPO_ROOT"/config/records/*.json "$lib/records/"   # as the snapshot is made
    # shellcheck disable=SC2016  # written into the copy, expanded when it loads
    printf '\n# shellcheck source=/dev/null\nsource "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/zb-gone-1752.sh"\nunset -f _acceptance_timeout_prefix\n' \
        >> "$lib/acceptance-block.sh"
    printf '%s' "$lib"
}

# _lib_without <repo> <file> — a copy of the contract libraries without one part.
_lib_without() {
    local lib="$1/.zbuild-lib-without"
    mkdir -p "$lib"
    cp "$REPO_ROOT"/scripts/lib/*.sh "$lib/"; mkdir -p "$lib/records"; cp "$REPO_ROOT"/config/records/*.json "$lib/records/"   # as the snapshot is made
    rm -f "$lib/$2"
    printf '%s' "$lib"
}

# _assert_one_closing_event <tag> <events> — one closing event, and it says
# only outcome, reason and stage: no old verdict= beside it, no second event.
_assert_one_closing_event() {
    assert_eq "$1: one closing event, with outcome, reason and stage only" \
        '[["outcome","reason","stage"]]' \
        "$(jq -sc '[.[] | select(.type=="acceptance.gate.complete") | .data | keys]' "$2" 2>/dev/null)"
}

# ── Event field extractors ────────────────────────────────────────────────────
# Extract .data.outcome from the acceptance.gate.complete event in a JSONL file.
_complete_event_outcome() {
    jq -r 'select(.type=="acceptance.gate.complete") | .data.outcome // empty' "$1" 2>/dev/null
}

# Extract .data.reason from the acceptance.gate.complete event in a JSONL file.
_complete_event_reason() {
    jq -r 'select(.type=="acceptance.gate.complete") | .data.reason // empty' "$1" 2>/dev/null
}

# ── E1 [DSEVNT-1]: all SPECs pass → outcome=pass, reason matches result ───────
# Given
REPO_E1="$(_build_repo evnt-pass '#!/usr/bin/env bash
# [DSSPEC-1] feature is implemented
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1
source "$impl"; my_feature')"
_design "$REPO_E1" $'DSSPEC: proposed — feature is implemented\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature is implemented\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
# When
set +e; _run_gate "$REPO_E1"; set -e
# Then
assert_eq "[DSEVNT-1] E1: rc=0 (pass exits 0)" "0" "$RC"
assert_event_emitted "[DSEVNT-1] E1: acceptance.gate.complete emitted on pass" \
    "$EVENTS" "acceptance.gate.complete"
assert_eq "[DSEVNT-1] E1: event outcome=pass" \
    "pass" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-1] E1: event outcome matches result outcome" \
    "$(jq -r .outcome <<<"$RESULT")" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-1] E1: event reason matches result reason" \
    "$(jq -r .reason <<<"$RESULT")" "$(_complete_event_reason "$EVENTS")"
assert_eq "[DSEVNT-1] E1: the check found no failure" "[]" "$(jq -c .failures <<<"$RESULT")"
assert_contains "[DSEVNT-1] E1: the check ran SPEC-1 on the old and new code (not a skip)" \
    "$(cat "$REPO_E1/.zbuild-state/artifacts/acceptance-summary.txt" 2>/dev/null)" "NEGCTL PASS DSSPEC-1"
_assert_one_closing_event "[DSEVNT-1] E1" "$EVENTS"

# ── E7 [DSEVNT-1]: a pass whose only failures could not be measured ──────────
# Given: the run of the test files is killed before it ends (interrupted,
# ADR-078 §5): the check cannot measure SPEC-1, an advisory failure, so it
# writes a pass whose reason names what it could not measure
REPO_E7="$(_build_repo evnt-advisory '#!/usr/bin/env bash
# [DSSPEC-1] feature is implemented
exit 0')"
sed -i.bak "s|^  run_some: .*|  run_some: bash -c 'kill -KILL \\$\\$' {files}|" "$REPO_E7/.zbuild/config.yaml" \
    && mv "$REPO_E7/.zbuild/config.yaml.bak" "$TEST_TEMP_DIR/e7.bak"
"$GIT" -C "$REPO_E7" commit -qam "a run that is killed"
mkdir -p "$TEST_TEMP_DIR/designs/${REPO_E7##*/}" && cp "$TEST_TEMP_DIR/designs/${REPO_E1##*/}/design-output.json" "$TEST_TEMP_DIR/designs/${REPO_E7##*/}/"
# When
set +e; _run_gate "$REPO_E7"; set -e
# Then
assert_eq "[DSEVNT-1] E7: the result is an advisory pass" "advisory pass" \
    "$(jq -r '"\(.severity) \(.outcome)"' <<<"$RESULT")"
assert_eq "[DSEVNT-1] E7: event outcome matches result outcome" \
    "$(jq -r .outcome <<<"$RESULT")" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-1] E7: event reason matches result reason" \
    "$(jq -r .reason <<<"$RESULT")" "$(_complete_event_reason "$EVENTS")"
_assert_one_closing_event "[DSEVNT-1] E7" "$EVENTS"

# ── E2 [DSEVNT-2]: a SPEC fails (tautological) → outcome=fail, reason matches ─
# Given
REPO_E2="$(_build_repo evnt-fail '#!/usr/bin/env bash
# [DSSPEC-1] always true
exit 0')"
_design "$REPO_E2" $'DSSPEC: proposed — always true\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: always true\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
# When
set +e; _run_gate "$REPO_E2"; set -e
# Then
assert_eq "[DSEVNT-2] E2: rc=1 (fail exits 1)" "1" "$RC"
assert_event_emitted "[DSEVNT-2] E2: acceptance.gate.complete emitted on fail" \
    "$EVENTS" "acceptance.gate.complete"
assert_eq "[DSEVNT-2] E2: event outcome=fail" \
    "fail" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-2] E2: event outcome matches result outcome" \
    "$(jq -r .outcome <<<"$RESULT")" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-2] E2: event reason matches result reason" \
    "$(jq -r .reason <<<"$RESULT")" "$(_complete_event_reason "$EVENTS")"
_assert_one_closing_event "[DSEVNT-2] E2" "$EVENTS"

# ── E3 [DSEVNT-3]: precondition unmet → outcome=pass, reason=precondition_unmet
# Given: a repo with no acceptance block at all
REPO_E3="$(_build_repo evnt-noblock '#!/usr/bin/env bash
# [DSSPEC-1] x
exit 0')"
: # $REPO_E3: no design records at all
# When
set +e; _run_gate "$REPO_E3"; set -e
# Then
assert_eq "[DSEVNT-3] E3: rc=0 (precondition_unmet exits 0)" "0" "$RC"
assert_event_emitted "[DSEVNT-3] E3: acceptance.gate.complete emitted on precondition_unmet" \
    "$EVENTS" "acceptance.gate.complete"
assert_eq "[DSEVNT-3] E3: event outcome=pass" \
    "pass" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-3] E3: event reason=precondition_unmet" \
    "precondition_unmet" "$(_complete_event_reason "$EVENTS")"
assert_eq "[DSEVNT-3] E3: event reason matches result reason" \
    "$(jq -r .reason <<<"$RESULT")" "$(_complete_event_reason "$EVENTS")"
_assert_one_closing_event "[DSEVNT-3] E3" "$EVENTS"

# ── E3b [DSEVNT-3]: skip — no trunk to measure against ───────────────────────
# Given: a repo with one branch and no trunk, so no merge-base resolves
REPO_E3B="$TEST_TEMP_DIR/evnt-notrunk"
mkdir -p "$REPO_E3B/tests"
( cd "$REPO_E3B" && "$GIT" init -q -b feature && "$GIT" config user.email t@t && "$GIT" config user.name t \
    && printf '#!/usr/bin/env bash\n# [DSSPEC-1] x\nexit 0\n' > tests/feature-test.sh \
    && "$GIT" add -A && "$GIT" commit -q -m one ) >/dev/null 2>&1
mkdir -p "$TEST_TEMP_DIR/designs/${REPO_E3B##*/}" && cp "$TEST_TEMP_DIR/designs/${REPO_E1##*/}/design-output.json" "$TEST_TEMP_DIR/designs/${REPO_E3B##*/}/"
# When
set +e; _run_gate "$REPO_E3B"; set -e
# Then
assert_eq "[DSEVNT-3] E3b: the check skipped for no trunk" "merge_base_resolvable" "$(jq -r .precondition <<<"$RESULT")"
assert_eq "[DSEVNT-3] E3b: event outcome=pass" "pass" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-3] E3b: event reason matches result reason" \
    "$(jq -r .reason <<<"$RESULT")" "$(_complete_event_reason "$EVENTS")"
_assert_one_closing_event "[DSEVNT-3] E3b" "$EVENTS"

# (E3c, a block declaring nothing: since #2678 a design whose records hold no
#  SPEC fails closed — E4; no design records at all is skipped — E3.)

# ── E4 [DSEVNT-4]: malformed block → outcome=fail, reason=malformed_acceptance_block
# Given: design's records that hold no SPEC — a contract with nothing in it
# (#2678), which must not bypass the gate
REPO_E4="$(_build_repo evnt-malformed '#!/usr/bin/env bash
# [DSSPEC-1] x
exit 0')"
_design "$REPO_E4" $'DSDECI: proposed — no requirement needs a test\ntype: decision'
# When
set +e; _run_gate "$REPO_E4"; set -e
# Then
assert_eq "[DSEVNT-4] E4: rc=1 (malformed exits 1)" "1" "$RC"
assert_event_emitted "[DSEVNT-4] E4: acceptance.gate.complete emitted on malformed block" \
    "$EVENTS" "acceptance.gate.complete"
assert_eq "[DSEVNT-4] E4: event outcome=fail" \
    "fail" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-4] E4: event reason=malformed_acceptance_block" \
    "malformed_acceptance_block" "$(_complete_event_reason "$EVENTS")"
assert_eq "[DSEVNT-4] E4: event reason matches result reason" \
    "$(jq -r .reason <<<"$RESULT")" "$(_complete_event_reason "$EVENTS")"
_assert_one_closing_event "[DSEVNT-4] E4" "$EVENTS"

# ── E5 [DSEVNT-5]: load failure → outcome=broken, reason matches result ───────
# Given: contract libraries without one part the gate loads itself
REPO_E5="$(setup_git_temp_repo evnt-loadfail)"
zb_fixture_repo_tests "$REPO_E5"   # its test commands (ADR-078 §5)
: # $REPO_E5: no design records at all
# When
set +e; _run_gate "$REPO_E5" "$(_lib_without "$REPO_E5" acceptance-coverage.sh)"; set -e
# Then
assert_eq "[DSEVNT-5] E5: rc=1 (load failure exits 1)" "1" "$RC"
assert_event_emitted "[DSEVNT-5] E5: acceptance.gate.complete emitted on load failure" \
    "$EVENTS" "acceptance.gate.complete"
assert_contains "[DSEVNT-5] E5: the result names the part that did not load" \
    "$(jq -r .reason <<<"$RESULT")" "acceptance-coverage.sh"
assert_eq "[DSEVNT-5] E5: event outcome=broken" \
    "broken" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-5] E5: event outcome matches result outcome" \
    "$(jq -r .outcome <<<"$RESULT")" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-5] E5: event reason matches result reason" \
    "$(jq -r .reason <<<"$RESULT")" "$(_complete_event_reason "$EVENTS")"
_assert_one_closing_event "[DSEVNT-5] E5" "$EVENTS"

# ── E6 [DSEVNT-6]: nothing checked → outcome=broken, reason matches result ────
# Given: a block with a SPEC and a tagged test, and contract libraries in the
# #1752 shape, so the negative control names no SPEC → nothing_checked → broken
REPO_E6="$(_build_repo evnt-nothing '#!/usr/bin/env bash
# [DSSPEC-1] feature is implemented
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1
source "$impl"; my_feature')"
_design "$REPO_E6" $'DSSPEC: proposed — feature is implemented\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature is implemented\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
# When
set +e; _run_gate "$REPO_E6" "$(_lib_1752 "$REPO_E6")"; set -e
# Then
assert_eq "[DSEVNT-6] E6: rc=1 (nothing_checked exits 1)" "1" "$RC"
assert_event_emitted "[DSEVNT-6] E6: the gate found nothing checked (not a load failure)" \
    "$EVENTS" "acceptance.gate.nothing_checked"
assert_event_emitted "[DSEVNT-6] E6: acceptance.gate.complete emitted on nothing_checked" \
    "$EVENTS" "acceptance.gate.complete"
assert_eq "[DSEVNT-6] E6: event outcome=broken (not fail)" \
    "broken" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-6] E6: event outcome matches result outcome" \
    "$(jq -r .outcome <<<"$RESULT")" "$(_complete_event_outcome "$EVENTS")"
assert_eq "[DSEVNT-6] E6: event reason matches result reason" \
    "$(jq -r .reason <<<"$RESULT")" "$(_complete_event_reason "$EVENTS")"
_assert_one_closing_event "[DSEVNT-6] E6" "$EVENTS"

cleanup_test_env
print_test_results
