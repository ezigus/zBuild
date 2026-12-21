#!/usr/bin/env bash
# tests/unit/acceptance-negctl-status-test.sh — the acceptance check reads each
# requirement's status (#2304, ADR-069 §6, §4).
#
# Why: a requirement that is already done, or that needs no code, has nothing
# on the old code to fail. Running its test there only ever produced the
# [guard] failures that caught no regression in 1,831 requirements. A code
# requirement keeps the rule it always had.
#
# N1 a [done] requirement is not run: NEGCTL SKIP <id> already_done
# N2 a [no-code] requirement is not run: NEGCTL SKIP <id> no_code
# N3 the tag-coverage check asks every requirement for a tagged assertion,
#    [done] and [no-code] too (#2517: each is proven by a test at the end)
# N4 [code], the old [change], and an untagged requirement are still checked on
#    the old and new code; an old [guard] is a done requirement (never
#    "guard_spec"; #2678: design's records take code, no-code, doc or done)
# N5 the gate's pass reason says how many requirements were checked on the old
#    and new code, how many were already done, and how many need no code
set -uo pipefail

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
# _design_at <records-file> <records> — design's records, by design's own reply
# path (#2678), written afresh at <records-file> (beside the repo, never in it).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design_at() { rm -f "$1"; zb_test_design "${1%/*}" "$2" > /dev/null || echo "fixture: design refused the records for $1" >&2; }
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"

print_test_header "the acceptance check reads requirement status (#2304, ADR-069 §6, §4)"
setup_test_env "acceptance-negctl-status"
unset ZBUILD_ISSUE 2>/dev/null || true

GIT="$(command -v git)"
REPO="$(setup_git_temp_repo negctl-status)"
zb_fixture_repo_tests "$REPO"   # its test commands (ADR-078 §5)
MARK="$TEST_TEMP_DIR/ran"; mkdir -p "$MARK"

# Feature branch: impl.sh is new; each test file records that it ran.
(
    cd "$REPO" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
    # load-bearing: fails without impl.sh
    cat > tests/new-test.sh <<EOF
#!/usr/bin/env bash
: > "$MARK/new"
[[ -f "\$(dirname "\$0")/../impl.sh" ]] && echo "✓ [DSSPEC-1] works" || { echo "✗ [DSSPEC-1] works"; exit 1; }
EOF
    # tautology: passes on both sides
    cat > tests/same-test.sh <<EOF
#!/usr/bin/env bash
: > "$MARK/same"
echo "✓ [DSSPEC-2] same"
EOF
    # would fail everywhere — only a done or no-code status keeps it from being run
    cat > tests/done-test.sh <<EOF
#!/usr/bin/env bash
: > "$MARK/done"
echo "✗ [DSSPEC-3] x"; exit 1
EOF
    cat > tests/nocode-test.sh <<EOF
#!/usr/bin/env bash
: > "$MARK/nocode"
echo "✗ [DSSPEC-4] x"; exit 1
EOF
    chmod +x tests/*.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feature"
) >/dev/null 2>&1

DM="$TEST_TEMP_DIR/designs/${REPO##*/}/design-output.json"
_design_at "$DM" $'DSSPEC: proposed — the feature works\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the feature works\n\nDSSPEC: proposed — something that is already true\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: something that is already true\n\nDSSPEC: proposed — the old behaviour stays\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: impl.sh | my_feature() { return 0; }\nparts: When: it runs\nparts: Then: the old behaviour stays\n\nDSSPEC: proposed — the docs explain the feature\ntype: spec\ntag: no-code\nrequirements: RQSPEC-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
OUT="$(acceptance_negctl_check "$DM" "$REPO" 2>&1)"; RC=$?

print_test_section "N1: an already-done requirement is not run"
assert_eq "[N1] a [done] requirement → NEGCTL SKIP DSSPEC-3 already_done" \
    "NEGCTL SKIP DSSPEC-3 already_done" "$(grep 'SPEC-3' <<< "$OUT" || true)"
assert_eq "[N1] ...and its test file never ran" "absent" \
    "$([[ -e "$MARK/done" ]] && echo present || echo absent)"

print_test_section "N2: a no-code requirement is not run"
assert_eq "[N2] a [no-code] requirement → NEGCTL SKIP DSSPEC-4 no_code" \
    "NEGCTL SKIP DSSPEC-4 no_code" "$(grep 'SPEC-4' <<< "$OUT" || true)"
assert_eq "[N2] ...and its test file never ran" "absent" \
    "$([[ -e "$MARK/nocode" ]] && echo present || echo absent)"

print_test_section "N4: code requirements keep the old-and-new-code check"
assert_eq "[N4] a load-bearing [code] requirement passes" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<< "$OUT" || true)"
assert_eq "[N4] a [code] requirement whose test passes on the old code fails as before" \
    "NEGCTL FAIL DSSPEC-2 tautology" "$(grep 'SPEC-2' <<< "$OUT" || true)"
assert_eq "[N4] ...so the check returns 1" "1" "$RC"

_design_at "$DM" $'DSSPEC: proposed — the feature works\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the feature works\n\nDSSPEC: proposed — something that is already true\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: something that is already true\n\nDSSPEC: proposed — an old guard\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: impl.sh | my_feature() { return 0; }\nparts: When: it runs\nparts: Then: it holds\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
rm -f "$MARK"/*
OUT4="$(acceptance_negctl_check "$DM" "$REPO" 2>&1)"
assert_eq "[N4] an old [change] requirement is checked as code" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<< "$OUT4" || true)"
assert_eq "[N4] an untagged requirement is checked as code" \
    "NEGCTL FAIL DSSPEC-2 tautology" "$(grep 'SPEC-2' <<< "$OUT4" || true)"
assert_eq "[N4] what an old [guard] was, a done requirement (#2678: the record form has no guard), is skipped as already done" \
    "NEGCTL SKIP DSSPEC-3 already_done" "$(grep 'SPEC-3' <<< "$OUT4" || true)"
assert_eq "[N4] ...and is not run" "absent" \
    "$([[ -e "$MARK/done" ]] && echo present || echo absent)"
assert_eq "[N4] no line says guard_spec any more" "" \
    "$(grep -F 'guard_spec' <<< "$OUT4" || true)"

print_test_section "N3: tag coverage asks every requirement for a tagged assertion (#2517)"
CV="$TEST_TEMP_DIR/cov"; mkdir -p "$CV/tests"; "$GIT" -C "$CV" init -q
printf 'echo "[DSSPEC-1] tagged"\n' > "$CV/tests/a-test.sh"
_design "$CV" $'DSSPEC: proposed — tagged\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: tagged\n\nDSSPEC: proposed — not tagged anywhere\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: not tagged anywhere\n\nDSSPEC: proposed — not tagged either\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: tests/a-test.sh | my_feature() { return 0; }\nparts: When: it runs\nparts: Then: not tagged either\n\nDSSPEC: proposed — not tagged either\ntype: spec\ntag: no-code\nrequirements: RQSPEC-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
COV="$(acceptance_coverage_check "$TEST_TEMP_DIR/designs/${CV##*/}/design-output.json" "$CV" 2>&1 || true)"
assert_eq "[N3] every untagged requirement is reported, [done] and [no-code] too" \
    "UNTAGGED DSSPEC-2 UNTAGGED DSSPEC-3 UNTAGGED DSSPEC-4" "$(tr '\n' ' ' <<< "$COV" | sed 's/ $//')"

print_test_section "N5: the pass reason states the counts"
R5="$(setup_git_temp_repo negctl-status-gate)"
zb_fixture_repo_tests "$R5"   # its test commands (ADR-078 §5)
(
    cd "$R5" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
    cat > tests/new-test.sh <<'EOF'
#!/usr/bin/env bash
[[ -f "$(dirname "$0")/../impl.sh" ]] && echo "✓ [DSSPEC-1] works" || { echo "✗ [DSSPEC-1] works"; exit 1; }
echo "✓ [DSSPEC-2] the old flag still parses"
echo "✓ [DSSPEC-3] the docs explain the feature"
EOF
    chmod +x tests/new-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feature"
) >/dev/null 2>&1
_design "$R5" $'DSSPEC: proposed — the feature works\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the feature works\n\nDSSPEC: proposed — the old flag still parses\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: impl.sh | my_feature() { return 0; }\nparts: When: it runs\nparts: Then: the old flag still parses\n\nDSSPEC: proposed — the docs explain the feature\ntype: spec\ntag: no-code\nrequirements: RQSPEC-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
ST5="$R5/.zbuild-state"; mkdir -p "$ST5/artifacts" "$ST5/events"
cp "$TEST_TEMP_DIR/designs/${R5##*/}/design-output.json" "$ST5/artifacts/design-output.json"
zb_test_stage_index "$ST5/stage-inputs.json" "$ST5/artifacts"
( cd "$R5" || exit 1
  export ZBUILD_EVENTS_DIR="$ST5/events" ZBUILD_EVENTS_JSONL="$ST5/events/events.jsonl"
  export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
  export ZBUILD_STAGE_INPUTS="$ST5/stage-inputs.json" ZBUILD_NEGCTL_TIMEOUT=60
  unset _ZBUILD_ACCEPTANCE_GATE_LOADED
  source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
      && acceptance_gate_run "acceptance-gate" "$ST5/pipeline-state.json" ) >/dev/null 2>&1 || true
RES5="$ST5/artifacts/acceptance-gate-result.json"
REASON5="$(jq -r '.reason // empty' "$RES5" 2>/dev/null)"
assert_eq "[N5] the gate passes" "pass" "$(jq -r '.outcome // empty' "$RES5" 2>/dev/null)"
assert_contains "[N5] the reason counts the requirements checked on the old and new code" \
    "$REASON5" "1 checked on the old and new code"
assert_contains "[N5] ...the ones already done" "$REASON5" "1 already done"
assert_contains "[N5] ...and the ones that need no code" "$REASON5" "1 no code"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
