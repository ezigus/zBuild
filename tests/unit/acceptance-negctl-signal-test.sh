#!/usr/bin/env bash
# tests/unit/acceptance-negctl-signal-test.sh — a test file that dies on a
# signal is not a timeout.
#
# Why: #1847 run 20260928144733-57620. A TESTFILE stubbed the model call as
# `kill -TERM "$$"` — it signalled its own process. At the merge-base (no
# handler yet) the file died after ~1s with rc=143, and the negative control
# reported `negctl_error:timeout` for every SPEC after that point: infra, owned
# by nobody, under a 60s timer that never fired.
#
# Exit codes 124/137/143 are OS conventions, not zBuild's: GNU `timeout` exits
# 124 when ITS timer fires (137 if its -k kill-after lands); 143 is 128+15 —
# "a SIGTERM killed it", from anyone. So only the timer's own codes mean timeout.
#
# S1 [change] a [change] SPEC whose baseline run dies on SIGTERM (no verdict
#             printed) is `NEGCTL FAIL <spec> killed_by_signal`, not a timeout
# S2 [change] a SPEC that printed its ✗ before the file died keeps that evidence:
#             the control holds (NEGCTL PASS)
# S3 [change] a SPEC whose file dies on a signal on both the old and new code
#             is killed_by_signal too — not a timeout
# S4 [guard]  a run the timer really stops is still `NEGCTL ERROR timeout:`
# S5 [change] the gate classes killed_by_signal as recoverable, and its reason
#             names the cause and the fix
# S6 [change] (review #2220) a SIGKILL the timer did not send (rc=137 with no
#             kill-after in use) is infrastructure — usually the OOM killer — so
#             it reads `NEGCTL ERROR sigkill:<spec>`, never "signal a child"
# (S7, the design-gate [guard] pre-check's label, went with [guard] — #2304.)
# S8 [change] the gate emits acceptance.gate.negctl_sigkill for a sigkill line and
#             enriches it with the SPEC's design text, as it does for a timeout
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# _design <repo> <records> — design's records for the run on <repo>, by design's
# own reply path (#2678), kept beside the repo (never in its working tree).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design() { zb_test_design "$TEST_TEMP_DIR/designs/${1##*/}" "$2" > /dev/null || echo "fixture: design refused the records for ${1##*/}" >&2; }
# _design_at <records-file> <records> — design's records, by design's own reply
# path (#2678), written afresh at <records-file> (beside the repo, never in it).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design_at() { rm -f "$1"; zb_test_design "${1%/*}" "$2" > /dev/null || echo "fixture: design refused the records for $1" >&2; }
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"

print_test_header "acceptance negctl — a signal is not a timeout"
setup_test_env "acceptance-negctl-signal"
unset ZBUILD_ISSUE 2>/dev/null || true

GIT="$(command -v git)"
REPO="$(setup_git_temp_repo negctl-signal-repo)"   # main @ seed = baseline

(
    cd "$REPO" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p tests
    # HEAD's implementation installs the handler the baseline lacks.
    printf '#!/usr/bin/env bash\ntrap "true" TERM\n' > impl.sh
    # S1: no verdict before the self-signal.
    cat > tests/s1-test.sh <<'EOF'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
# shellcheck disable=SC1090
[[ -f "$impl" ]] && source "$impl"
kill -TERM "$$"
echo "  ✓ [DSSPEC-1] survives a TERM"
EOF
    # S2: its own ✗ first, then the self-signal.
    cat > tests/s2-test.sh <<'EOF'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
if [[ -f "$impl" ]]; then echo "  ✓ [DSSPEC-2] handler installed"; else echo "  ✗ [DSSPEC-2] handler installed"; fi
# shellcheck disable=SC1090
[[ -f "$impl" ]] && source "$impl"
kill -TERM "$$"
[[ -f "$impl" ]]
EOF
    # S3: a file that kills itself on both sides.
    cat > tests/s3-test.sh <<'EOF'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
# shellcheck disable=SC1090
[[ -f "$impl" ]] && source "$impl"
kill -TERM "$$"
echo "  ✓ [DSSPEC-3] still fine"
EOF
    chmod +x tests/*.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: handler + self-signalling tests"
)
DM="$TEST_TEMP_DIR/designs/${REPO##*/}/design-records.json"
_design_at "$DM" $'DSSPEC: proposed — survives a TERM\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: survives a TERM\n\nDSSPEC: proposed — handler installed\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: handler installed\n\nDSSPEC: proposed — still fine\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: still fine\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'

print_test_section "S1–S3: a file that dies on a signal"
OUT="$(ZBUILD_NEGCTL_TIMEOUT=60 acceptance_negctl_check "$DM" "$REPO" 2>/dev/null || true)"
assert_eq "[S1] no verdict before the signal → killed_by_signal" \
    "NEGCTL FAIL DSSPEC-1 killed_by_signal" "$(grep 'SPEC-1' <<< "$OUT" || true)"
assert_eq "[S2] a ✗ printed before the signal is still evidence → the control holds" \
    "NEGCTL PASS DSSPEC-2" "$(grep 'SPEC-2' <<< "$OUT" || true)"
assert_eq "[S3] a file that dies on a signal on both sides → killed_by_signal" \
    "NEGCTL FAIL DSSPEC-3 killed_by_signal" "$(grep 'SPEC-3' <<< "$OUT" || true)"
if grep -q 'timeout' <<< "$OUT"; then
    assert_fail "[S1] nothing here is reported as a timeout" "$(grep timeout <<< "$OUT")"
else
    assert_pass "[S1] nothing here is reported as a timeout"
fi

print_test_section "S4: the timer's own stop is still a timeout"
if command -v gtimeout >/dev/null 2>&1 || command -v timeout >/dev/null 2>&1; then
    REPO4="$(setup_git_temp_repo negctl-signal-repo4)"
    ( cd "$REPO4" || exit 1; "$GIT" checkout -q -b feature; mkdir -p tests
      printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
      printf '#!/usr/bin/env bash\n# [DSSPEC-1] slow\nsleep 30\n' > tests/slow-test.sh
      chmod +x tests/slow-test.sh impl.sh; "$GIT" add -A; "$GIT" commit -q -m slow )
    _design "$REPO4" $'DSSPEC: proposed — slow\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: slow\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
    OUT4="$(ZBUILD_NEGCTL_TIMEOUT=1 ZBUILD_NEGCTL_KILL_GRACE=1 acceptance_negctl_check "$TEST_TEMP_DIR/designs/${REPO4##*/}/design-records.json" "$REPO4" 2>/dev/null || true)"
    assert_eq "[S4] a run the timer stops → NEGCTL ERROR timeout:DSSPEC-1" \
        "NEGCTL ERROR timeout:DSSPEC-1" "$(grep 'SPEC-1' <<< "$OUT4" || true)"
else
    assert_pass "[S4] skipped — no timeout binary"
fi

print_test_section "S6: an outside SIGKILL is infrastructure"
REPO6="$(setup_git_temp_repo negctl-signal-repo6)"
( cd "$REPO6" || exit 1; "$GIT" checkout -q -b feature; mkdir -p tests
  printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
  cat > tests/k-test.sh <<'EOF2'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || kill -KILL "$$"
echo "  ✓ [DSSPEC-1] survives"
EOF2
  chmod +x tests/k-test.sh impl.sh; "$GIT" add -A; "$GIT" commit -q -m k )
_design "$REPO6" $'DSSPEC: proposed — survives\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: survives\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
OUT6="$(_ACCEPTANCE_TIMEOUT_KILL_OK=no ZBUILD_NEGCTL_TIMEOUT=60 acceptance_negctl_check "$TEST_TEMP_DIR/designs/${REPO6##*/}/design-records.json" "$REPO6" 2>/dev/null || true)"
assert_eq "[S6] rc=137 with no kill-after → NEGCTL ERROR sigkill:DSSPEC-1 (infra)" \
    "NEGCTL ERROR sigkill:DSSPEC-1" "$(grep 'SPEC-1' <<< "$OUT6" || true)"

print_test_section "S8: the gate reports a sigkill like a timeout"
_st8="$REPO6/.zbuild-state"; mkdir -p "$_st8/artifacts" "$_st8/events"
cp "$TEST_TEMP_DIR/designs/${REPO6##*/}/design-records.json" "$_st8/artifacts/design-records.json"
printf '{"inputs":{"design":"%s"}}\n' "$_st8/artifacts/design-records.json" > "$_st8/stage-inputs.json"
: > "$_st8/events/events.jsonl"
( cd "$REPO6" || exit 1
  export ZBUILD_EVENTS_DIR="$_st8/events" ZBUILD_EVENTS_JSONL="$_st8/events/events.jsonl"
  export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
  export ZBUILD_STAGE_INPUTS="$_st8/stage-inputs.json" _ACCEPTANCE_TIMEOUT_KILL_OK=no ZBUILD_NEGCTL_TIMEOUT=60
  unset _ZBUILD_ACCEPTANCE_GATE_LOADED
  source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
      && acceptance_gate_run "acceptance-gate" "$_st8/pipeline-state.json" ) >/dev/null 2>&1 || true
assert_contains "[S8] the negctl_sigkill event is emitted" \
    "$(cat "$_st8/events/events.jsonl" 2>/dev/null)" "acceptance.gate.negctl_sigkill"
_sum8="$(cat "$_st8/artifacts/acceptance-summary.txt" 2>/dev/null)"
assert_contains "[S8] the summary carries the sigkill line" "$_sum8" "NEGCTL ERROR sigkill:DSSPEC-1"
assert_contains "[S8] ...enriched with the SPEC's design text" "$_sum8" "design : survives"

print_test_section "S5: the gate's class and wording"
# shellcheck source=../../scripts/lib/acceptance-disposition.sh
source "$REPO_ROOT/scripts/lib/acceptance-disposition.sh"
assert_eq "[S5] killed_by_signal is recoverable (the test's author can fix it)" \
    "recoverable" "$(_ag_failure_class_disposition killed_by_signal)"
assert_contains "[S5] the gate declares the class" \
    "$(cat "$REPO_ROOT/plugins/tool/test/manifest.yaml")" "- killed_by_signal"
# The real plugin, sourced in a subshell — no extraction by line pattern (review #2220).
_reason="$( source "$REPO_ROOT/plugins/tool/test/plugin.sh" >/dev/null 2>&1
            _ag_build_reason "killed_by_signal:SPEC-8" "killed_by_signal:SPEC-9" 2>/dev/null )"
assert_contains "[S5] the reason names the SPECs" "$_reason" "SPEC-8/SPEC-9"
assert_contains "[S5] ...says the file died on a signal, not a timeout" "$_reason" "died on a signal"
assert_contains "[S5] ...and names the usual cause" "$_reason" 'its own process'
if grep -q '^infra' <<< "${_reason#*— }"; then
    assert_fail "[S5] it is not listed as infra" "$_reason"
else
    assert_pass "[S5] it is not listed as infra"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
