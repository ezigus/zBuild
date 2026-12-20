#!/usr/bin/env bash
# Tests: design's scripted checks of its own records (plugins/agent/design/
# lib/checks.sh; #2369 moved them out of the design-gate stage, ADR-068, #1218;
# #2678: design keeps its design as records, made by design's own take). No
# model, nothing executed; pure reads of design's records and the files they
# name. Reports ALL violations in ONE pass. #2508 (ADR-069 §3): design names
# no files — no scope block and no test file per SPEC are asked for or checked.
# A SPEC with no status, or one that is not a status, is refused when design
# writes it (its take's rules), so no record holds one (G1, G2).
# G8 (ADR-069 §4, #2508): a wiring file in one of the repo's test folders is no
# wiring file; the repo's own list decides which folders those are.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "design checks its own design.md — the scripted checks (#2369, #1218)"
setup_test_env "design-checks"
_test_cleanup_hook() { cleanup_test_env; }


# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-checks" ZBUILD_STAGE_TRY=1

# repo_root for the checks = a temp tree where the WIRING and evidence files live.
ROOT="$TEST_TEMP_DIR/repo"
mkdir -p "$ROOT/tests" "$ROOT/scripts"
export ZBUILD_REPO_ROOT="$ROOT"

# _run_gate <design records reply> → design's records from the reply (design's
# own take), _design_checks on them; sets $VERDICT, $RESULT_JSON
# (.data.violations), $FEEDBACK_PATH (the plain sentences design is told) and
# $GATE_RC. With no wiring line given, the wiring is scripts/wire.sh.
_run_gate() {
    local art v r="$1"
    art="$(mktemp -d "$TEST_TEMP_DIR/state.XXXXXX")"
    [[ "$r" == *"type: wiring"* || -n "${NO_WIRE:-}" ]] || r+=$'\n\nDSWIRE: proposed — the wire\ntype: wiring\nfiles: scripts/wire.sh'
    REC="$(zb_test_design "$art" "$r")" || { VERDICT=refused; return 0; }
    _design_checks "$REC" "$ROOT" "${REQ_JSON:-}"
    GATE_RC=$?
    RESULT_JSON="$art/checks.json"
    FEEDBACK_PATH="$art/checks-feedback.md"
    if [[ ${#_DESIGN_VIOLATIONS[@]} -eq 0 ]]; then
        VERDICT=pass; printf '{"data":{"violations":[]}}' > "$RESULT_JSON"; : > "$FEEDBACK_PATH"
    else
        VERDICT=fail
        printf '%s\n' "${_DESIGN_VIOLATIONS[@]}" | jq -R . | jq -s '{data:{violations:.}}' > "$RESULT_JSON"
        for v in "${_DESIGN_VIOLATIONS[@]}"; do _dck_plain "$v"; printf '\n'; done > "$FEEDBACK_PATH"
    fi
}
# _spec <code> <tag> <words> [evidence] — one SPEC block, after a blank line (a
# command substitution keeps leading newlines); code and done SPECs get a When
# and a Then.
_spec() {
    printf '\n\nDS%s: proposed — %s\ntype: spec\ntag: %s\nrequirements: RQWORK-1' "$1" "$3" "$2"
    [[ -n "${4:-}" ]] && printf '\nevidence: %s' "$4"
    [[ "$2" == code || "$2" == done ]] && printf '\nparts: When: it runs\nparts: Then: it is done'
    return 0
}

# A well-formed, clean design (every SPEC classified; WIRING present + path
# exists; no file list, #2508). Baseline for the pass case.
printf 'assert "[DSWORK-1] ok" 1 1\n'  > "$ROOT/tests/a-test.sh"
: > "$ROOT/scripts/wire.sh"

_clean="$(_spec WORK code "the thing works")"

# ─── SPEC-1 (C6 removed): a SPEC with no tagged test yet passes the gate ──────
# C6 tag-presence check is deleted (ADR-068 demotion, issue #1477): design runs
# before any test exists, so a [change] SPEC no test file holds the tag of yet
# passes. Its test is checked downstream, where it becomes answerable.
printf 'assert "unrelated" 1 1\n' > "$ROOT/tests/untagged-test.sh"
_run_gate "$_clean"
assert_eq "[DSWORK-1] no tagged test yet → verdict=pass (C6 removed)" "pass" "$VERDICT"
assert_eq "[DSWORK-1] no tagged test yet → zero violations" \
    "0" "$(jq -r '.data.violations|length' "$RESULT_JSON")"

# ─── SPEC-2: a requirement with no status is refused when design writes it ───
_run_gate $'DSWORK: proposed — no status here\ntype: spec\nrequirements: RQWORK-1'
assert_eq "[DSWORK-2] a SPEC with no status → refused by design's take" "refused" "$VERDICT"
assert_contains "[DSWORK-2] ...saying it has no status" \
    "$(zb_test_design "$TEST_TEMP_DIR/ns" $'DSWORK: proposed — no status here\ntype: spec\nrequirements: RQWORK-1' 2>&1)" "DSWORK is a SPEC with no status"

# ─── SPEC-3 (C5 wiring): a MISSING-WIRING design → verdict=fail ───────────────
# No wiring record.
NO_WIRE=1 _run_gate "$_clean"
assert_eq "[DSWORK-3] missing-WIRING design → verdict=fail" "fail" "$VERDICT"
assert_contains "[DSWORK-3] violation names WIRING_MISSING" \
    "$(jq -r '.data.violations|join(" ")' "$RESULT_JSON")" "WIRING_MISSING"

# ─── SPEC-6 (happy path): a CLEAN design → verdict=pass, proceeds to build ────
_run_gate "$_clean"
assert_eq "[DSWORK-6] clean design → verdict=pass" "pass" "$VERDICT"
assert_eq "[DSWORK-6] clean design → zero violations" \
    "0" "$(jq -r '.data.violations|length' "$RESULT_JSON")"

# ─── SPEC-7 (report-all): MANY violations reported in ONE pass ───────────────
# a contents-only SPEC + no wiring + a [done] SPEC with no evidence, all at once
# → all named in a single run (no whack-a-mole).
NO_WIRE=1 _run_gate "$(_spec WORK code "plugin.sh contains _foo")$(_spec WORK done "already there")"
_all="$(jq -r '.data.violations|join(" ")' "$RESULT_JSON")"
assert_eq "[DSWORK-7] multi-violation design → verdict=fail" "fail" "$VERDICT"
assert_contains "[DSWORK-7] reports CONTENTS_NOT_BEHAVIOUR in one pass" "$_all" "CONTENTS_NOT_BEHAVIOUR"
assert_contains "[DSWORK-7] reports WIRING_MISSING in one pass"   "$_all" "WIRING_MISSING"
assert_contains "[DSWORK-7] reports DONE_NO_EVIDENCE in one pass" "$_all" "DONE_NO_EVIDENCE"

# ─── SPEC-8: _design_checks ALWAYS returns rc=0 ────────
# Even on a failing verdict the plugin returns 0 — the verdict lives in the
# artifact (shape-floor / gate-aggregator idiom); the cycle reads its outcome (#2366).
assert_eq "[DSWORK-8] _design_checks returns rc=0 on a FAIL verdict" "0" "$GATE_RC"
_run_gate "$_clean"
assert_eq "[DSWORK-8] _design_checks returns rc=0 on a PASS verdict" "0" "$GATE_RC"

# ─── SPEC-9 / SPEC-4 (feedback): feedback markdown written on every verdict ───
# ADR-067 §8: written on every terminal verdict (pass and fail); absence is never
# legitimate. Required:true in the manifest enforces this at the engine level.
_run_gate "$_clean"
assert_eq "[DSWORK-4][DSWORK-9] feedback file written on a passing verdict" "present" \
    "$([[ -f "$FEEDBACK_PATH" ]] && echo present || echo absent)"
NO_WIRE=1 _run_gate "$_clean"
assert_eq "[DSWORK-9] feedback file written on a failing verdict" "present" \
    "$([[ -f "$FEEDBACK_PATH" ]] && echo present || echo absent)"

# ─── G1–G6: requirement status (#2304, ADR-069 §3) ───────────────────────
# Each requirement carries one status: [code], [no-code] or [done]. A [done]
# one names evidence that exists in the repository. No status names a test
# file (#2508). Nothing here runs a test (C6 is gone).
printf 'line one\nline two\nline three\n' > "$ROOT/scripts/three.sh"
_viol() { jq -r '.data.violations|join(" ")' "$RESULT_JSON"; }

_g12="$(zb_test_design "$TEST_TEMP_DIR/g1" "$(_spec WORK code x)"$'\n\nDSWORK: proposed — an old guard\ntype: spec\ntag: guard\nrequirements: RQWORK-1' 2>&1)"
assert_contains "[G1][G2] a SPEC whose tag is not a status is refused when design writes it" "$_g12" \
    "is a SPEC with no status: tag: code, no-code, doc or done"
_run_gate "$(_spec WORK code x)$(_spec WORK no-code docs)"
assert_eq "[G2] [no-code] is a status" "pass" "$VERDICT"

_run_gate "$(_spec WORK code "x")$(_spec WORK done "already there")"
assert_eq "[G3] a [done] requirement with no evidence → verdict=fail" "fail" "$VERDICT"
assert_contains "[G3] the violation names it" "$(_viol)" "DONE_NO_EVIDENCE DSWORK-2"
assert_contains "[G3] the feedback says how to name evidence" "$(cat "$FEEDBACK_PATH")" \
    "DSWORK-2 is done but names no evidence"

_run_gate "$(_spec WORK code "x")$(_spec WORK done "already there" "scripts/three.sh:\"line three\" tests/a-test.sh")"
assert_eq "[G4] evidence that exists (a file with its text, and a test file) → pass" "pass" "$VERDICT"
for _ev in /etc/hosts ../outside.sh scripts/missing.sh scripts/three.sh:x; do
    _run_gate "$(_spec WORK code "x")$(_spec WORK done "already there" "$_ev")"
    assert_contains "[G4] evidence '$_ev' is rejected" "$(_viol)" "DONE_BAD_EVIDENCE DSWORK-2 $_ev"
done
assert_contains "[G4] the feedback says what is wrong with the evidence" "$(cat "$FEEDBACK_PATH")" \
    "the evidence scripts/three.sh:x for DSWORK-2"
# #2462 (ADR-069 §3): a line number is never evidence — lines move.
for _ev in scripts/three.sh:3 scripts/three.sh:0; do
    _run_gate "$(_spec WORK code "x")$(_spec WORK done "already there" "$_ev")"
    assert_contains "[G4] evidence '$_ev' names a line number and is rejected" "$(_viol)" "DONE_LINE_EVIDENCE DSWORK-2 $_ev"
done

# #2527 (ADR-067 §6): evidence is a quote like any other — spacing, quote marks
# and the markdown marks aside — not an exact match.
printf '%s\n' 'run_guard "$mode"   # the `guard` runs first' > "$ROOT/scripts/guard.sh"
_run_gate "$(_spec WORK code "x")$(_spec WORK done "already there" 'scripts/guard.sh | run_guard $mode # the guard runs first')"
assert_eq "[G4b] evidence quoted without its quote marks, backticks or spacing → pass" "pass" "$VERDICT"
_run_gate "$(_spec WORK code "x")$(_spec WORK done "already there" 'scripts/guard.sh | run_other $mode')"
assert_contains "[G4b] guard: evidence text the file does not hold is still refused" "$(_viol)" "DONE_TEXT_MISSING DSWORK-2"

_run_gate "$(_spec WORK code "x")$(_spec WORK no-code "docs")$(_spec WORK done "there" "scripts/three.sh:\"line one\"")"
assert_eq "[G5] [no-code] and [done] need no test file of their own" "pass" "$VERDICT"

_run_gate "$(_spec WORK code "x")$(_spec WORK guard "old")"
assert_eq "[G6] the result carries no guard pre-check block" "absent" \
    "$(jq -r 'if has("guard_precheck") then "present" else "absent" end' "$RESULT_JSON")"
assert_eq "[G6] the feedback has no guard coverage section" "0" \
    "$(grep -c 'Guard baseline' "$FEEDBACK_PATH" || true)"
assert_eq "[G6] the gate no longer defines a guard pre-check" "absent" \
    "$(declare -F acceptance_negctl_guard_precheck >/dev/null && echo present || echo absent)"

# ─── G7: a [code] requirement describes behaviour, not file contents ────────
# (#2305, ADR-069 §3) "plugin.sh contains `_foo`" fails on the old code and
# passes on the new, so the fail-first rule accepts it while it proves nothing
# about what the code does. The gate reads the requirement's words: a contents
# or existence verb about a file, with no behaviour verb, is rejected.
_run_gate "$(_spec WORK code "plugin.sh contains `_foo`")"
assert_eq "[G7] 'plugin.sh contains _foo' as [code] → verdict=fail" "fail" "$VERDICT"
assert_contains "[G7] the violation names it" "$(_viol)" "CONTENTS_NOT_BEHAVIOUR DSWORK-1"
assert_contains "[G7] the feedback says it in plain words" "$(cat "$FEEDBACK_PATH")" \
    "DSWORK-1 describes what a file contains, not what the code does — no test can prove that; describe the behaviour someone could observe (an input and what happens)"
assert_eq "[G7] the feedback does not write the code" "0" "$(grep -cF CONTENTS_NOT_BEHAVIOUR "$FEEDBACK_PATH" || true)"
for _t in 'the manifest declares key `x`' 'scripts/x.sh defines function bar' \
          'the file tests/x-test.sh exists' 'the helper is present in scripts/lib/x.sh' \
          'the manifest has a `config.router` key' 'the test greps plugin.sh for `_foo`' \
          '`plugin.sh` contains `fails`'; do
    _run_gate "$(_spec WORK code "$_t")"
    assert_contains "[G7] '$_t' as [code] is rejected" "$(_viol)" "CONTENTS_NOT_BEHAVIOUR DSWORK-1"
done
_run_gate "$(_spec WORK code "plugin.sh contains `_foo`")"
assert_contains "[G7] ...and so is the old [change] tag" "$(_viol)" "CONTENTS_NOT_BEHAVIOUR DSWORK-1"
for _t in 'an empty input returns rc 1' 'build writes a summary when the diff is empty' \
          'scripts/x.sh prints an error and exits 1 when the file does not exist' \
          'the design prompt contains the evidence syntax' \
          'a manifest that declares no key is rejected by the loader' \
          'design-gate fails a design whose scope block is empty' \
          'running scripts/old.sh finds no such script'; do
    _run_gate "$(_spec WORK code "$_t")"
    assert_eq "[G7] guard: '$_t' passes" "pass" "$VERDICT"
done
# #2802: a removal's words, as the shared rules show them, pass (above); #1762's
# words, which say a file no longer exists, are still refused.
_run_gate "$(_spec WORK code "tests/unit/installer-test.sh no longer exists")"
assert_contains "[G7] a removal said as a file no longer existing is refused" "$(_viol)" "CONTENTS_NOT_BEHAVIOUR DSWORK-1"
# #2474 (ADR-069 §3 amended): every SPEC, whatever its tag. #1805 run
# 42090130741's design passed BNDY-1, a [no-code] SPEC about what a test file
# contains; no test could prove it, and it ended the run.
_run_gate "$(_spec WORK code "an empty input returns rc 1")$(_spec WORK done "scripts/three.sh contains line two" "scripts/three.sh:\"line two\"")"
assert_contains "[G7] a [done] requirement that describes what a file contains is rejected" "$(_viol)" "CONTENTS_NOT_BEHAVIOUR DSWORK-2"
_run_gate "$(_spec WORK code "an empty input returns rc 1")$(_spec WORK no-code "docs/x.md contains the new section")"
assert_contains "[G7] a [no-code] requirement that describes what a file contains is rejected" "$(_viol)" "CONTENTS_NOT_BEHAVIOUR DSWORK-2"
_run_gate "$(_spec WORK code "an empty input returns rc 1")$(_spec BNDY no-code "resume-rehydrate-test.sh contains both a resume-side assertion (DSRHYD-1/RHYD-2) and a fresh-run sub-case with --no-resume, pinning both sides of the ADR-021/ADR-021 §7 boundary in one test file")"
assert_contains "[G7] ...as is #1805's DSBNDY-1, word for word" "$(_viol)" "CONTENTS_NOT_BEHAVIOUR DSBNDY-1"
_run_gate "$(_spec WORK code "an empty input returns rc 1")$(_spec WORK no-code "the README tells a user how to resume a run")"
assert_eq "[G7] guard: a [no-code] requirement about what a reader is told passes" "pass" "$VERDICT"
# A contents-only requirement is named even beside a sound one (review #2319):
# the gate reports everything at once (SPEC-7).
_run_gate "$(_spec WORK code "an empty input returns rc 1")$(_spec WORK code "plugin.sh contains `_bar`")"
assert_contains "[G7] a contents-only requirement beside a sound one is named for describing contents" "$(_viol)" "CONTENTS_NOT_BEHAVIOUR DSWORK-2"

# ─── G8 (ADR-069 §4, #2508): a WIRING file in a test folder is refused ─────
# #2429: reachability cannot prove a test load-bearing. With no test-file list
# (#2508) a test is any file in the repository's test folders.
mkdir -p "$ROOT/tests/unit" "$ROOT/spec"
printf 'x\n' > "$ROOT/tests/unit/b-test.sh"; printf 'x\n' > "$ROOT/spec/thing_spec.rb"
_g8_md() {   # _g8_md <wiring file>
    printf '%s\n\nDSWIRE: proposed — the wire\ntype: wiring\nfiles: %s' "$(_spec WORK code x)" "$1"
}
_run_gate "$(_g8_md tests/unit/b-test.sh)"
assert_eq "[G8] a WIRING file under tests/ → verdict=fail" "fail" "$VERDICT"
assert_contains "[G8] the violation names the file" "$(_viol)" "WIRING_IS_TEST tests/unit/b-test.sh"
assert_contains "[G8] the feedback says it in plain words" "$(cat "$FEEDBACK_PATH")" \
    "the wiring file tests/unit/b-test.sh is in a test folder"
_run_gate "$(_g8_md scripts/wire.sh)"
assert_eq "[G8] a source file as WIRING passes" "pass" "$VERDICT"
_run_gate "$(_g8_md spec/thing_spec.rb)"
assert_eq "[G8] spec/ is not a test folder by default" "pass" "$VERDICT"
# The folders are the repository's data: its own list replaces the default.
mkdir -p "$ROOT/.zbuild"; printf '# this repo keeps its tests in spec/\nspec/*\n' > "$ROOT/.zbuild/test-paths.txt"
_run_gate "$(_g8_md spec/thing_spec.rb)"
assert_contains "[G8] a repo's own list decides: spec/ is one of its folders" "$(_viol)" "WIRING_IS_TEST spec/thing_spec.rb"
_run_gate "$(_g8_md tests/unit/b-test.sh)"
assert_eq "[G8] ...and tests/ is not" "pass" "$VERDICT"
rm -f "$ROOT/.zbuild/test-paths.txt"

print_test_results
