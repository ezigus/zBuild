#!/usr/bin/env bash
# Integration: the acceptance-gate plugin (ADR-069 #922) end-to-end through its
# run hook — load-bearing → pass, tautological → fail, no block → skipped no-op.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"

print_test_header "acceptance-gate plugin — end-to-end (#922)"
setup_test_env "acceptance-gate-plugin"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
GIT="$(command -v git)"

# build a repo whose `main` lacks impl and whose feature HEAD adds impl + tests
# <impl> (default impl.sh) is the non-test file the branch adds. A done-only
# design that edits production code fails as unclaimed code (#2304, ADR-069 §6),
# so the cases that pin other behaviour add docs/impl.md: the backstop does not
# count docs/ as code, and the negative control still sees a change to run against.
_build_repo() {  # _build_repo <name> <head_test_body> [<impl>]
    local name="$1" body="$2" impl="${3:-impl.sh}"
    local repo; repo="$(setup_git_temp_repo "$name")"
    zb_fixture_repo_tests "$repo"   # its test commands (ADR-078 §5)
    (
        cd "$repo"
        "$GIT" checkout -q -b feature
        mkdir -p tests "$(dirname "$impl")"
        printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > "$impl"
        printf '%s\n' "$body" > tests/feature-test.sh
        chmod +x tests/feature-test.sh "$impl"
        "$GIT" add -A; "$GIT" commit -q -m "feat"
    )
    printf '%s' "$repo"
}

# _design <repo> <records> — design's records for the run on <repo>, by design's
# own reply path (#2678), kept beside the repo (never in its working tree).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-gate}" ZBUILD_STAGE_TRY=1
_design() { zb_test_design "$TEST_TEMP_DIR/designs/${1##*/}" "$2" > /dev/null || echo "fixture: design refused the records for ${1##*/}" >&2; }

# Variant that also captures the operator summary emitted to fd 2.
# Defines template_stage_io_dests to enable summary output. Sets SUMMARY in
# addition to RC, RESULT, EVENTS.
_run_gate_with_summary() {
    local repo="$1"
    local state_dir="$repo/.zbuild-state"
    mkdir -p "$state_dir/artifacts"
    export ZBUILD_EVENTS_DIR="$state_dir/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
    export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    cp "$TEST_TEMP_DIR/designs/${repo##*/}/design-output.json" "$state_dir/artifacts/design-output.json" 2>/dev/null || true
    local _si_json="$state_dir/stage-inputs.json"
    zb_test_stage_index "$_si_json" "$state_dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$_si_json"
    unset _ZBUILD_ACCEPTANCE_GATE_LOADED
    local _sf; _sf="$(mktemp)"
    # Define stub AFTER source so it overrides the template.sh lookup-based version
    # that stage-io.sh transitively loads when the plugin is sourced.
    ( cd "$repo" && source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
          && template_stage_io_dests() { printf 'stdout\n'; } \
          && acceptance_gate_run "acceptance-gate" "$state_dir/pipeline-state.json" ) 2>"$_sf"
    RC=$?
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
    EVENTS="$ZBUILD_EVENTS_JSONL"
    SUMMARY="$(cat "$_sf")"
    rm -f "$_sf"
}

_run_gate() {  # _run_gate <repo> → sets RC, RESULT, EVENTS
    local repo="$1"
    local state_dir="$repo/.zbuild-state"
    mkdir -p "$state_dir/artifacts"
    export ZBUILD_EVENTS_DIR="$state_dir/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
    export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    cp "$TEST_TEMP_DIR/designs/${repo##*/}/design-output.json" "$state_dir/artifacts/design-output.json" 2>/dev/null || true
    local _si_json="$state_dir/stage-inputs.json"
    zb_test_stage_index "$_si_json" "$state_dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$_si_json"
    # fresh plugin load per call (guard var would block re-source)
    unset _ZBUILD_ACCEPTANCE_GATE_LOADED
    # shellcheck disable=SC1090
    ( cd "$repo" && source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
        && acceptance_gate_run "acceptance-gate" "$state_dir/pipeline-state.json" )
    RC=$?
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
    EVENTS="$ZBUILD_EVENTS_JSONL"
}

# ── S1: load-bearing tagged test → outcome=pass ───────────────────────────────
REPO1="$(_build_repo gate-lb '#!/usr/bin/env bash
# [DSSPEC-1] feature is implemented
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1
source "$impl"; my_feature')"
_design "$REPO1" $'DSSPEC: proposed — feature is implemented\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature is implemented\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO1"; set -e
assert_eq "S1: load-bearing → rc=0" "0" "$RC"
assert_eq "[SPEC-4] S1: outcome=pass (v2 migration preserves the behavioral contract)" "pass" "$(jq -r .outcome <<<"$RESULT")"
assert_event_emitted "S1: complete event" "$EVENTS" "acceptance.gate.complete"

# ── S2: tautological tagged test → outcome=fail ───────────────────────────────
REPO2="$(_build_repo gate-taut '#!/usr/bin/env bash
# [DSSPEC-1] always true
exit 0')"
_design "$REPO2" $'DSSPEC: proposed — always true\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: always true\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO2"; set -e
assert_eq "S2: tautological → rc=1" "1" "$RC"
assert_eq "S2: outcome=fail" "fail" "$(jq -r .outcome <<<"$RESULT")"
assert_event_emitted "S2: tautology event" "$EVENTS" "acceptance.gate.tautology"

# ── S3: untagged SPEC → outcome=fail (Level-1) ────────────────────────────────
REPO3="$(_build_repo gate-untagged '#!/usr/bin/env bash
# no spec tag here
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1')"
_design "$REPO3" $'DSSPEC: proposed — feature is implemented\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature is implemented\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO3"; set -e
assert_eq "S3: untagged → rc=1" "1" "$RC"
assert_event_emitted "S3: untagged_spec event" "$EVENTS" "acceptance.gate.untagged_spec"

# ── S4: no design records → no-op pass (precondition_unmet) ───────────────────
# Precondition `design_acceptance_block` unmet: the SPEC methodology is not in
# use, so the gate no-ops (this is what makes it safe on foreign repos).
REPO4="$(_build_repo gate-noblock '#!/usr/bin/env bash
# [DSSPEC-1] x
exit 0')"
# (no design records at all)
set +e; _run_gate "$REPO4"; set -e
assert_eq "S4: no block → rc=0" "0" "$RC"
assert_eq "S4: outcome=pass" "pass" "$(jq -r .outcome <<<"$RESULT")"
assert_eq "S4: reason=precondition_unmet" "precondition_unmet" "$(jq -r .reason <<<"$RESULT")"
assert_eq "S4: precondition=design_acceptance_block" "design_acceptance_block" "$(jq -r .precondition <<<"$RESULT")"
assert_event_emitted "S4: skipped event" "$EVENTS" "acceptance.gate.skipped"

# ── S5: design records with no SPEC → fail closed ─────────────────────────────
REPO5="$(_build_repo gate-malformed '#!/usr/bin/env bash
# [DSSPEC-1] x
exit 0')"
_design "$REPO5" $'DSDECI: proposed — no requirement needs a test\ntype: decision'
set +e; _run_gate "$REPO5"; set -e
assert_eq "S5: malformed block → rc=1 (fail closed, not skipped)" "1" "$RC"
assert_eq "S5: outcome=fail" "fail" "$(jq -r .outcome <<<"$RESULT")"

# ── S6 (#2304, ADR-069 §6): an already-done SPEC is not run → outcome=pass ─────
# Its test would fail everywhere; a done requirement has nothing on the old code
# to fail, so it is skipped (NEGCTL SKIP already_done), never judged.
REPO6="$(_build_repo gate-done '#!/usr/bin/env bash
echo "  ✗ [DSSPEC-1] would fail if it were run"; exit 1' docs/impl.md)"
_design "$REPO6" $'DSSPEC: proposed — the behaviour is already there\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: docs/impl.md | my_feature() { return 0; }\nparts: When: it runs\nparts: Then: the behaviour is already there\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO6"; set -e
assert_eq "S6: a done SPEC is not run → rc=0" "0" "$RC"
assert_eq "S6: outcome=pass" "pass" "$(jq -r .outcome <<<"$RESULT")"
assert_contains "S6: the pass reason counts it as already done" \
    "$(jq -r .reason <<<"$RESULT")" "1 already done"

# ── S6b (#2304, ADR-069 §6): a done-only design cannot carry code ──────────────
# The change edits impl.sh but its only requirement is [done]: the gate fails on
# the code nobody claims, and no guard class appears.
REPO6b="$(_build_repo gate-done-with-code '#!/usr/bin/env bash
echo "  ✓ [DSSPEC-1] fine"')"
_design "$REPO6b" $'DSSPEC: proposed — the behaviour is already there\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: impl.sh | my_feature() { return 0; }\nparts: When: it runs\nparts: Then: the behaviour is already there\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO6b"; set -e
assert_eq "[SPEC-1] S6b: a done-only design that edits code → rc=1" "1" "$RC"
assert_contains "[SPEC-2] S6b: the failure is the unclaimed code" \
    "$(jq -rc .failures <<<"$RESULT")" "unclaimed_code:impl.sh"
assert_eq "[SPEC-2] S6b: no guard class is reported" "false" \
    "$(jq -r '[.failures[]|test("guard")]|any' <<<"$RESULT")"

# ── S6c: [SPEC-3] a run that cannot be measured → advisory, does not block ────
# #1670's third criterion: a run that proves nothing must warn rather than
# block. A test the runner reports not-built is a failed test (ADR-078 §5); a
# run stopped before its end — here, killed — is what cannot be measured. The
# unit tests pin the emitted token; this pins the consequence that matters.
# #2368: gate-aggregator, which demoted an advisory fail, is retired — the gate
# itself reports pass when its only failures are ones it could not measure,
# and still lists them.
REPO6c="$(_build_repo gate-harness '#!/usr/bin/env bash
# [DSSPEC-1] invariant
exit 0' docs/impl.md)"
sed -i.bak "s|^  run_some: .*|  run_some: bash -c 'kill -KILL \\$\\$' {files}|" "$REPO6c/.zbuild/config.yaml" \
    && mv "$REPO6c/.zbuild/config.yaml.bak" "$TEST_TEMP_DIR/s6c.bak"
"$GIT" -C "$REPO6c" commit -qam "a run that is killed"
_design "$REPO6c" $'DSSPEC: proposed — the helper runs\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the helper runs\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO6c"; set -e
assert_contains "[SPEC-3] S6c: a run that cannot be measured is an infra class, not a violation" \
    "$(jq -rc .failures <<<"$RESULT")" "negctl_error:interrupted"
assert_eq "[SPEC-3] S6c: it does NOT become a test failure" \
    "false" "$(jq -r '[.failures[]|test("tautology|not_passing_at_head")]|any' <<<"$RESULT")"
assert_eq "[SPEC-3] S6c: severity=advisory (warns, does not block the cycle)" \
    "advisory" "$(jq -r .severity <<<"$RESULT")"
assert_eq "[SPEC-3] S6c: outcome pass — it does not block the loop (#2368)" \
    "pass" "$(jq -r .outcome <<<"$RESULT")"
assert_contains "[SPEC-3] S6c: ...and the reason says what could not be measured" \
    "$(jq -r .reason <<<"$RESULT")" "SPEC-1"
assert_eq "[SPEC-3] S6c: rc=0 (#2368)" "0" "$RC"

# ── S7: change SPEC with tautological test still caught ───────────────────────
# A [change]-classified SPEC with a tautological test must still fail (negctl
# runs baseline check for code SPECs; the done/no-code skip must not apply here).
REPO7="$(_build_repo gate-change-taut '#!/usr/bin/env bash
# [DSSPEC-1] change: always true
exit 0')"
_design "$REPO7" $'DSSPEC: proposed — new behavior introduced\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: new behavior introduced\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO7"; set -e
assert_eq "S7: [change] SPEC with tautological test → rc=1" "1" "$RC"
assert_eq "S7: outcome=fail" "fail" "$(jq -r .outcome <<<"$RESULT")"

# ── S8: a test that outlives the timeout → INFRA class, not a violation (#1188) ─
# The plugin resolves ZBUILD_NEGCTL_TIMEOUT (env wins) and exports the artifact
# dir; a timeout records negctl_error:interrupted:DSSPEC-1 (ADR-078 §5), emits
# the negctl_timeout event, and captures each side's diagnostic log.
if command -v timeout >/dev/null 2>&1; then
    # The test hangs, saying so; each run's limit (`acceptance`) is fired: the
    # negative control's base and head, then the reachability check's two.
    REPO8="$(_build_repo gate-timeout "#!/usr/bin/env bash
# [DSSPEC-1] slow feature
: > '$TEST_TEMP_DIR/s8-hung'
exec sleep 600")"
    _design "$REPO8" $'DSSPEC: proposed — slow feature\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: slow feature\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
    # #2611 R11 (ADR-021 §7): each per-item log type has its own folder, emptied
    # when the gate starts — on #2533 run 45644128060 a log for a SPEC design
    # had since merged away came back in every run.
    mkdir -p "$REPO8/.zbuild-state/artifacts/negctl" "$REPO8/.zbuild-state/artifacts/reachability"
    printf 'old\n' > "$REPO8/.zbuild-state/artifacts/negctl/negctl-DSSPEC-14.log"
    printf 'old\n' > "$REPO8/.zbuild-state/artifacts/reachability/reachability-gone.sh.log"
    printf 'kept\n' > "$REPO8/.zbuild-state/artifacts/kept-elsewhere.json"
    export ZBUILD_NEGCTL_TIMEOUT=600
    _s8() { _run_gate "$REPO8"; return "$RC"; }
    set +e; zb_test_run_firing "$TEST_TEMP_DIR/s8-hung" acceptance,acceptance,acceptance,acceptance _s8; RC=$?; set -e
    unset ZBUILD_NEGCTL_TIMEOUT
    RESULT="$(cat "$REPO8/.zbuild-state/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
    EVENTS="$REPO8/.zbuild-state/events/events.jsonl"
    # #2368: a check the gate could not measure does not block — pass, rc 0,
    # the failure still listed.
    assert_eq "S8: timeout → rc=0 (an unmeasured check does not block; not the test's bound 124, nor a missed fire 125)" "0" "$RC"
    assert_eq "S8: outcome=pass" "pass" "$(jq -r .outcome <<<"$RESULT")"
    assert_eq "S8: failure class is negctl_error:interrupted:DSSPEC-1 (not a violation)" \
        "negctl_error:interrupted:DSSPEC-1" "$(jq -r '.failures[0]' <<<"$RESULT")"
    assert_event_emitted "S8: negctl_timeout event" "$EVENTS" "acceptance.gate.negctl_timeout"
    [[ -f "$REPO8/.zbuild-state/artifacts/negctl/negctl-base.log" ]] \
        && assert_pass "S8: negctl-base.log diagnostic artifact captured, in negctl/" \
        || assert_fail "S8: expected negctl/negctl-base.log artifact" "missing"
    assert_file_not_exists "S8/#2611: a log for a SPEC no longer in the design is gone" \
        "$REPO8/.zbuild-state/artifacts/negctl/negctl-DSSPEC-14.log"
    assert_file_not_exists "S8/#2611: ...and a reachability log for a file no longer changed" \
        "$REPO8/.zbuild-state/artifacts/reachability/reachability-gone.sh.log"
    assert_file_exists "S8/#2611: nothing outside those folders is cleared" \
        "$REPO8/.zbuild-state/artifacts/kept-elsewhere.json"
else
    assert_pass "S8: skipped (no 'timeout' binary available)"
fi

# (S9, a placeholder block with no SPEC and no test: design's records with no
#  SPEC fail closed — S5.)

# ── S10: BOTH untagged AND tautological SPECs surface in ONE pass (#1220) ─────
# The whack-a-mole fix: a design with an untagged SPEC AND a tautological
# [change] SPEC must report BOTH classes in a single gate run (not one class per
# cycle iteration). SPEC-1 is tagged but tautological; SPEC-2 has no tagged
# assertion. Both must appear in failures[], both events must fire, and the
# untagged SPEC-2 must NOT be double-reported as no_testfile.
REPO10="$(_build_repo gate-both '#!/usr/bin/env bash
# [DSSPEC-1] change: always true (tautological)
exit 0')"
_design "$REPO10" $'DSSPEC: proposed — new behavior introduced\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: new behavior introduced\n\nDSSPEC: proposed — second requirement (no tagged assertion)\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: second requirement (no tagged assertion)\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO10"; set -e
FAILURES="$(jq -rc .failures <<<"$RESULT")"
assert_eq "S10: both violations → rc=1" "1" "$RC"
assert_eq "S10: outcome=fail" "fail" "$(jq -r .outcome <<<"$RESULT")"
assert_eq "S10: severity=recoverable (#1585 — tautology+untagged both build-fixable → cycle re-iterates)" "recoverable" "$(jq -r .severity <<<"$RESULT")"
assert_contains "S10: untagged_spec:DSSPEC-2 present in one pass" "$FAILURES" "untagged_spec:DSSPEC-2"
assert_contains "S10: tautology:DSSPEC-1 present in the SAME pass" "$FAILURES" "tautology:DSSPEC-1"
assert_event_emitted "S10: untagged_spec event" "$EVENTS" "acceptance.gate.untagged_spec"
assert_event_emitted "S10: tautology event" "$EVENTS" "acceptance.gate.tautology"
if grep -qF "no_testfile:DSSPEC-2" <<<"$FAILURES"; then
    assert_fail "S10: SPEC-2 double-reported (untagged AND no_testfile)" "$FAILURES"
else
    assert_pass "S10: untagged SPEC-2 reported once (not also no_testfile)"
fi

# ── S11: terminal reason NAMES the SPEC ids + violation class (#1220) ─────────
# Replaces the opaque member_terminal_failure: the result artifact carries a
# human-readable `reason` naming the offending SPEC ids and their class.
REASON="$(jq -r '.reason // ""' <<<"$RESULT")"
assert_contains "S11: reason names SPEC-1" "$REASON" "SPEC-1"
assert_contains "S11: reason names SPEC-2" "$REASON" "SPEC-2"
# #2269: the class is said in plain words, not by the check's name.
assert_contains "S11: reason names the already-passing class" "$REASON" "already passes on the code from before this change"

# ── S12 (#1583 + #1585): a tautology is BUILD-FIXABLE → NO fault, RECOVERABLE ─
# Since #1477 removed design's stub-writer, BUILD authors assertion bodies, so a
# tautological [change] SPEC is fixed by build re-authoring it (the mechanical
# negative-control re-verifies). The gate sets NO fault (#1583) AND classifies
# it as severity=recoverable (#1585) so the build_test_cycle RE-ITERATES and feeds
# the tautology to build — instead of halting terminally at iter 1. verdict / rc
# unchanged (still a fail until build fixes it).
# RESULT here still holds REPO10's run (tautology SPEC-1 + untagged SPEC-2).
assert_eq "S12: tautology → fault absent (build-fixable, #1583)" "" "$(jq -r '.fault // ""' <<<"$RESULT")"
assert_eq "S12: tautology verdict unchanged (still fail)" "fail" "$(jq -r .outcome <<<"$RESULT")"
assert_eq "S12: tautology severity=recoverable (#1585 — cycle re-iterates, not terminal)" "recoverable" "$(jq -r .severity <<<"$RESULT")"

# ── S13 (#1219): a build-fixable failure does NOT set fault ─────────────
# As of #1583 NO failure class is design-rooted (tautology became build-fixable
# too — see S12). An untagged_spec (recoverable, build-fixable) stays in the build
# cycle — no fault, so the gate-aggregator keeps outcome=fail and the
# route_back never fires. REPO3 = untagged-only.
set +e; _run_gate "$REPO3"; set -e
assert_eq "S13: untagged-only (build-fixable) → fault absent" "" "$(jq -r '.fault // ""' <<<"$RESULT")"

# ── S14 (#1219/#2097): a not_passing_at_head failure at iter 1 does NOT set fault ──
# not_passing_at_head is recoverable (#2097): iter 1 is the author's honest try
# and must NOT route to design — the iter>=2 escalation lives in
# acceptance-gate-npah-escalation-test.sh (its own file, per #1737). REPO with a
# [change] SPEC whose tagged test fails at BOTH baseline and HEAD (a real
# not_passing_at_head, not a tautology).
REPO14="$(_build_repo gate-nohead '#!/usr/bin/env bash
# [DSSPEC-1] change: never passes anywhere
exit 1')"
_design "$REPO14" $'DSSPEC: proposed — new behavior introduced\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: new behavior introduced\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO14"; set -e
assert_eq "S14: not_passing_at_head → fault absent (build-fixable)" "" "$(jq -r '.fault // ""' <<<"$RESULT")"
assert_eq "S14 (#2097): iter 1 severity is recoverable, not terminal" "recoverable" \
    "$(jq -r '.severity // ""' <<<"$RESULT")"

  # exits with $FAIL

# ── S10b (#1649): a design's PROMISE is still enforced — just later ───────────
# #1649 removed the design-gate's on-disk existence check, because design runs
# before anything is built and rejecting a proposed new test file forced every
# design onto a pre-existing crowded file. That removal is only safe because the
# promise is enforced HERE, after build has had its chance to create the file.
# This pins that guarantee: a [change] SPEC whose declared testfile was never
# created must fail as no_testfile. Without it, "declared but never written"
# would sail through both gates unnoticed.
REPO10B="$(_build_repo gate-unfulfilled '#!/usr/bin/env bash
# [DSSPEC-1] x
exit 0')"
_design "$REPO10B" $'DSSPEC: proposed — promised in design, never created by build\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: promised in design, never created by build\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; _run_gate "$REPO10B"; set -e
FAILURES_10B="$(jq -rc .failures <<<"$RESULT")"
assert_eq "S10b: an unfulfilled testfile promise → outcome=fail" "fail" "$(jq -r .outcome <<<"$RESULT")"
# Reported by the ADR-069 tagging check, which fires ahead of negctl's
# no_testfile arm: with the file absent there is no [SPEC-1] assertion to find.
# Either class is a correct refusal; this pins the one that actually happens.
assert_contains "S10b: names the offending SPEC" "$FAILURES_10B" "SPEC-1"
# recoverable, not terminal — the build cycle gets to go and write the file,
# which is the right disposition for "promised it, did not create it".
assert_eq "S10b: unfulfilled promise is recoverable (cycle re-iterates)" \
    "recoverable" "$(jq -r .severity <<<"$RESULT")"

# ── S15 (#1686): WIRING target not in this commit's diff → wiring_not_on_path ───
# A WIRING file declared in design.md that this commit never touched cannot flip
# when reverted. The gate must emit outcome=fail, severity=recoverable and
# fault=specification, so the aggregator fires specification and route_back rewinds
# to design_verify_cycle — the first live activation of the dormant carrier.
#
# NOT the #1664 shape: PR #1680 DID change .github/workflows/test.yml (+9/-2), so
# that target was in the diff and still lands on inert_wiring. See #1711.
REPO15="$(setup_git_temp_repo gate-nopath)"
zb_fixture_repo_tests "$REPO15"   # its test commands (ADR-078 §5)
(
    cd "$REPO15"
    "$GIT" checkout -q -b feature
    mkdir -p scripts tests
    printf '#!/usr/bin/env bash\nmy_script() { return 0; }\n' > scripts/helper.sh
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] change: helper is present\n[[ -f "$(dirname "$0")/../scripts/helper.sh" ]] || exit 1\nsource "$(dirname "$0")/../scripts/helper.sh"; my_script\n' \
        > tests/helper-test.sh
    chmod +x scripts/helper.sh tests/helper-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: add helper (workflow file never touched)"
) >/dev/null 2>&1
_design "$REPO15" $'DSSPEC: proposed — helper is present\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: helper is present\n\nDSWIRE: proposed — .github/workflows/test.yml\ntype: wiring\nfiles: .github/workflows/test.yml'
set +e; _run_gate "$REPO15"; set -e
RC15="$RC"; RESULT15="$RESULT"; EVENTS15="$EVENTS"

assert_eq "[SPEC-3] S15: wiring_not_on_path → rc=1" "1" "$RC15"
assert_eq "[SPEC-3] S15: outcome=fail" "fail" "$(jq -r .outcome <<<"$RESULT15")"
assert_eq "[SPEC-3] S15: severity=recoverable (not a terminal halt)" \
    "recoverable" "$(jq -r .severity <<<"$RESULT15")"
assert_eq "[#2271] S15: no fault class — the gate never decides who fixes it" \
    "" "$(jq -r '.fault // ""' <<<"$RESULT15")"
assert_contains "[SPEC-3] S15: failures[] contains wiring_not_on_path" \
    "$(jq -rc .failures <<<"$RESULT15")" "wiring_not_on_path"
assert_event_emitted "[SPEC-3] S15: wiring_not_on_path event emitted" \
    "$EVENTS15" "acceptance.gate.wiring_not_on_path"

# (S16–S19 — the NEGCTL summary lines, enriched with each SPEC's words and label —
#  are in acceptance-gate-summary-test.sh, split to keep each file under 500 lines, ADR-065.)

cleanup_test_env
print_test_results
