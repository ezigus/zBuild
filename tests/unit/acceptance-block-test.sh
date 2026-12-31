#!/usr/bin/env bash
# Tests: scripts/lib/acceptance-block.sh — the readers of design's acceptance
# contract (ADR-069 / issue #864; #2678: design's records, read by their fields).
# #2508 (ADR-069 §3): design names no files: a SPEC's test files are the
# test-folder files holding its tag (TC-14, TC-17).
# (TC-2 to TC-5, the markdown block's extraction: design's records are read by
#  their fields, so there is no block to extract, malform or mix with another.)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"

print_test_header "acceptance contract readers (ADR-069, #2678)"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
export ZBUILD_RUN_ID="acceptance-block" ZBUILD_STAGE_TRY=1
# _d <records> — design's records, by design's own reply path; prints the file.
_d() { zb_test_design "$(mktemp -d "$WORK_DIR/d.XXXXXX")" "$1"; }
_spec() { printf 'DSSPEC: proposed — %s\ntype: spec\ntag: %s\nrequirements: RQSPEC-1' "$1" "${2:-no-code}"; }
_wire() { printf '\n\nDSWIRE: proposed — the wiring\ntype: wiring\nfiles: %s' "$1"; }

# ── TC-1: no design records: no SPEC, non-zero exit ──────────────────────────
set +e
tc1_out="$(acceptance_list_spec_ids "$WORK_DIR/no-design-output.json")"; tc1_rc=$?
set -e
assert_eq "TC-1: absent design records return non-zero" "1" "$tc1_rc"
assert_eq "TC-1: absent design records produce empty stdout" "" "$tc1_out"

# ── TC-7: acceptance_list_spec_ids returns bare ids ──────────────────────────
tc7_file="$(_d "$(_spec "first new behavior")"$'\n\n'"$(_spec "second, already there" done)"$'\nevidence: foo.sh | x\nparts: When: it runs\nparts: Then: it holds\n\n'"$(_spec "no status, legacy")")"
set +e
tc7_out="$(acceptance_list_spec_ids "$tc7_file")"; tc7_rc=$?
set -e
assert_eq "TC-7: acceptance_list_spec_ids returns 0 with classified ids" "0" "$tc7_rc"
assert_eq "TC-7: first id is bare DSSPEC-1" "1" "$(grep -c '^DSSPEC-1$' <<< "$tc7_out")"
assert_eq "TC-7: second id is bare DSSPEC-2" "1" "$(grep -c '^DSSPEC-2$' <<< "$tc7_out")"
assert_eq "TC-7: third id is bare DSSPEC-3" "1" "$(grep -c '^DSSPEC-3$' <<< "$tc7_out")"

# ── TC-8: acceptance_list_wiring — WIRING: none returns "none" token ──────────
# [SPEC-1] acceptance_list_wiring prints "none" and returns 0 for WIRING: none
tc8_file="$(_d "$(_spec "something new")$(_wire none)")"
set +e
tc8_out="$(acceptance_list_wiring "$tc8_file")"; tc8_rc=$?
set -e
assert_eq "[SPEC-1] TC-8: WIRING: none returns 0" "0" "$tc8_rc"
assert_eq "[SPEC-1] TC-8: WIRING: none prints 'none' token" "none" "$tc8_out"

# ── TC-9: acceptance_list_wiring — single path target ────────────────────────
# [SPEC-2] acceptance_list_wiring prints the declared single wiring path
tc9_file="$(_d "$(_spec "something new")$(_wire plugins/agent/acceptance-gate/plugin.sh)")"
set +e
tc9_out="$(acceptance_list_wiring "$tc9_file")"; tc9_rc=$?
set -e
assert_eq "[SPEC-2] TC-9: single WIRING path returns 0" "0" "$tc9_rc"
assert_eq "[SPEC-2] TC-9: single path printed" "plugins/agent/acceptance-gate/plugin.sh" "$tc9_out"

# ── TC-10: acceptance_list_wiring — multi-path WIRING section ────────────────
# [SPEC-3] acceptance_list_wiring prints all declared wiring paths
tc10_file="$(_d "$(_spec "something new")$(_wire "plugins/agent/acceptance-gate/plugin.sh, config/event-schema.json")")"
set +e
tc10_out="$(acceptance_list_wiring "$tc10_file")"; tc10_rc=$?
set -e
assert_eq "[SPEC-3] TC-10: multi-path WIRING returns 0" "0" "$tc10_rc"
assert_eq "[SPEC-3] TC-10: first wiring path present" "1" "$(grep -c 'plugins/agent/acceptance-gate/plugin.sh' <<< "$tc10_out")"
assert_eq "[SPEC-3] TC-10: second wiring path present" "1" "$(grep -c 'config/event-schema.json' <<< "$tc10_out")"

# ── TC-11: acceptance_list_wiring — no wiring record returns non-zero ────────
# [SPEC-4] acceptance_list_wiring returns 1 when no WIRING: section declared
tc11_file="$(_d "$(_spec "something new")")"
set +e
tc11_out="$(acceptance_list_wiring "$tc11_file")"; tc11_rc=$?
set -e
assert_eq "[SPEC-4] TC-11: absent WIRING section returns non-zero" "1" "$tc11_rc"
assert_eq "[SPEC-4] TC-11: absent WIRING produces empty output" "" "$tc11_out"

# ── TC-12: the wiring is read whatever else the design holds ─────────────────
# (#2678: no TESTFILES list exists to come before it; a step and a decision do.)
tc12_file="$(_d "$(_spec "something new" code)"$'\nparts: When: it runs\nparts: Then: it holds\n\nDSSTEP: proposed — change it\ntype: step\nareas: scripts/x.sh\nserves: DSSPEC-1\nwork: the change — serves DSSPEC-1\n\nDSDECI: proposed — one way\ntype: decision'"$(_wire plugins/agent/acceptance-gate/plugin.sh)")"
set +e
tc12_wiring="$(acceptance_list_wiring "$tc12_file")"; tc12_wiring_rc=$?
set -e
assert_eq "[SPEC-2] TC-12: acceptance_list_wiring still parses WIRING after TESTFILES" "0" "$tc12_wiring_rc"
assert_eq "[SPEC-2] TC-12: wiring path returned when WIRING after TESTFILES" \
    "plugins/agent/acceptance-gate/plugin.sh" "$tc12_wiring"

# ── TC-13: acceptance_list_wiring — path-traversal guard drops unsafe targets ─
# A WIRING path that is absolute or contains '..' must never be surfaced as a
# target the gate reverts.
set +e
tc13_file="$(_d "$(_spec "something new")$(_wire "../../etc/passwd, /etc/hosts, config/templates/simple.yaml")" 2>/dev/null)"
tc13_out="$([[ -n "$tc13_file" ]] && acceptance_list_wiring "$tc13_file")"
set -e
assert_eq "TC-13: traversal '..' path dropped" "0" "$(grep -c 'passwd' <<< "$tc13_out" || true)"
assert_eq "TC-13: absolute path dropped" "0" "$(grep -c '/etc/hosts' <<< "$tc13_out" || true)"
if [[ -n "$tc13_file" ]]; then
    assert_eq "TC-13: safe wiring path retained" "1" "$(grep -c '^config/templates/simple.yaml$' <<< "$tc13_out" || true)"
else
    assert_pass "TC-13: design refuses the unsafe paths outright, so none can be read"
fi

# ── TC-14: [SPEC-1] acceptance_list_testfiles_for_spec — found by tag (#2508) ──
# A SPEC's test files are the files in the repository's test folders that hold
# its tag; a sibling SPEC's file is not its (#1480).
TAGREPO="$WORK_DIR/tagrepo"
mkdir -p "$TAGREPO/tests/unit" "$TAGREPO/tests/integration" "$TAGREPO/docs"
git -C "$TAGREPO" init -q
printf 'assert "[DSSPEC-1] a"\n' > "$TAGREPO/tests/unit/foo-test.sh"
printf 'assert "[DSSPEC-2] b"\n' > "$TAGREPO/tests/integration/bar-test.sh"
printf 'assert "[DSSPEC-1] a" ; assert "[DSSPEC-2] b"\n' > "$TAGREPO/tests/unit/both-test.sh"
printf '[DSSPEC-1] in a document\n' > "$TAGREPO/docs/notes.md"
printf 'assert "untagged"\n' > "$TAGREPO/tests/unit/listed-test.sh"
# The design names tests/unit/listed-test.sh, in a step's areas — not by a tag.
tc14_file="$(_d "$(_spec "per-SPEC feature")"$'\n\n'"$(_spec "other feature")"$'\n\nDSSTEP: proposed — change the listed test\ntype: step\nareas: tests/unit/listed-test.sh\nserves: DSSPEC-1\nwork: the change — serves DSSPEC-1'"$(_wire none)")"
set +e
tc14_s1="$(ZBUILD_ISSUE='' acceptance_list_testfiles_for_spec "$tc14_file" "DSSPEC-1" "$TAGREPO" | tr '\n' ' ')"
tc14_s2="$(ZBUILD_ISSUE='' acceptance_list_testfiles_for_spec "$tc14_file" "DSSPEC-2" "$TAGREPO" | tr '\n' ' ')"
set -e
assert_eq "[SPEC-1] TC-14: SPEC-1's test files are those holding its tag, sorted" \
    "tests/unit/both-test.sh tests/unit/foo-test.sh " "$tc14_s1"
assert_eq "[SPEC-1] TC-14: SPEC-2's file is not in SPEC-1's" \
    "0" "$(grep -c 'bar-test.sh' <<< "$tc14_s1" || true)"
assert_eq "[SPEC-1] TC-14: SPEC-2's test files" \
    "tests/integration/bar-test.sh tests/unit/both-test.sh " "$tc14_s2"

# ── TC-17: [SPEC-4] acceptance_list_testfiles — every SPEC's files, once ──────
set +e
tc17_out="$(ZBUILD_ISSUE='' acceptance_list_testfiles "$tc14_file" "$TAGREPO")"
set -e
assert_eq "[SPEC-4] TC-17: the union lists each tagged test file once" \
    "tests/integration/bar-test.sh tests/unit/both-test.sh tests/unit/foo-test.sh" "$(tr '\n' ' ' <<< "$tc17_out" | sed 's/ $//')"
assert_eq "[SPEC-4] TC-17: a file outside the test folders is not a test" \
    "0" "$(grep -c 'notes.md' <<< "$tc17_out" || true)"
assert_eq "[SPEC-4] TC-17: an old listed path is not read" \
    "0" "$(grep -c 'listed-test.sh' <<< "$tc17_out" || true)"

# ── TC-19: [SPEC-1] acceptance_spec_desc — plain SPEC text extracted ──────────
tc19_file="$(_d "$(_spec "feature is implemented")")"
assert_eq "[SPEC-1] TC-19: plain SPEC text returned" "feature is implemented" "$(acceptance_spec_desc "$tc19_file" "DSSPEC-1")"

# ── TC-20: [SPEC-1] acceptance_spec_desc — [change]-classified SPEC text ──────
tc20_file="$(_d "$(_spec "new behavior introduced" code)"$'\nparts: When: it runs\nparts: Then: it holds')"
assert_eq "[SPEC-1] TC-20: [change]-classified SPEC text returned" "new behavior introduced" "$(acceptance_spec_desc "$tc20_file" "DSSPEC-1")"

# ── TC-21: [SPEC-1] acceptance_spec_desc — text truncated at 100 chars ────────
# 101-char description: 100 'x' + one trailing 'y' that must be cut.
tc21_desc="$(printf 'x%.0s' $(seq 1 100))y"
tc21_out="$(acceptance_spec_desc "$(_d "$(_spec "$tc21_desc")")" "DSSPEC-1")"
assert_eq "[SPEC-1] TC-21: 101-char desc truncated to 100 chars with ellipsis suffix" \
    "$(printf 'x%.0s' $(seq 1 100))…" "$tc21_out"
assert_eq "[SPEC-1] TC-21: truncated text byte length is 103 (100 ASCII chars + 3-byte UTF-8 ellipsis)" \
    "103" "$(printf '%s' "$tc21_out" | wc -c | tr -d ' ')"

# ── TC-21b: [SPEC-1] a 100-char desc is NOT truncated (boundary) ───────────────
# 60 was too tight: the clause that distinguishes one SPEC from another routinely
# sits past char 60, so the readout truncated away the very thing it exists to
# show. Pin the boundary so the bound cannot silently regress.
tc21b_desc="$(printf 'y%.0s' $(seq 1 100))"
assert_eq "[SPEC-1] TC-21b: exactly-100-char desc is returned whole, no ellipsis" \
    "$tc21b_desc" "$(acceptance_spec_desc "$(_d "$(_spec "$tc21b_desc")")" "DSSPEC-1")"

# ── TC-22: [SPEC-1] acceptance_spec_desc — missing spec_id returns empty ───────
set +e
tc22_out="$(acceptance_spec_desc "$tc19_file" "DSSPEC-99")"; tc22_rc=$?
set -e
assert_eq "[SPEC-1] TC-22: missing spec_id returns 0" "0" "$tc22_rc"
assert_eq "[SPEC-1] TC-22: missing spec_id returns empty string" "" "$tc22_out"

# ── TC-23: [SPEC-1] acceptance_spec_desc — a SPEC's other fields not taken as its text
# (#2678: what a TESTFILES binding was, a field of the SPEC — here its evidence.)
tc23_file="$(_d "$(_spec "real description" done)"$'\nevidence: tests/unit/foo-test.sh | x\nparts: When: it runs\nparts: Then: it holds')"
tc23_out="$(acceptance_spec_desc "$tc23_file" "DSSPEC-1")"
assert_eq "[SPEC-1] TC-23: TESTFILES binding line not misidentified as desc" \
    "real description" "$tc23_out"
assert_eq "[SPEC-1] TC-23: testfile path not leaked into desc output" \
    "0" "$(grep -c 'foo-test.sh' <<< "$tc23_out" || true)"

print_test_results
exit $((FAIL > 0))
