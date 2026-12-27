#!/usr/bin/env bash
# tests/unit/descriptive-id-readers-test.sh — every reader of a SPEC id reads a
# descriptive one (FSTG-1), and still reads the old SPEC-n form (#2462,
# ADR-069 §3).
#
# Why: SPEC ids now describe their item. Twelve places read an id with a
# pattern written for `SPEC-<n>` alone; each would drop a descriptive id
# silently — a requirement nobody tests, a binding nobody runs, a stale tag
# nobody removes. The 371 test files that carry earlier issues' [SPEC-n] tags
# must still read as before.
#
# R1  [code] the acceptance block's SPEC lines and REMOVED lines read with
#            descriptive ids; a REMOVED line is not part of a SPEC's words
# R2  [code] a SPEC's test files are found by its descriptive tag (#2508:
#            design names no files, so there is no binding to read)
# R3  [code] the WIRING list stops at a descriptive binding line
# R4  [code] [done] evidence `file:"text with spaces"` is one item
# R5  [code] the old-code check finds the last other verdict by a descriptive tag
# R6  [code] the acceptance check reads the id on a NEGCTL line
# R7  [code] build's limits name no test file (#2508: no file list at all), and
#            its false-completion probe does not read SPEC-<n> alone
# R8  [code] the status comment shows a descriptive label as code
# R9  [code] test-author drops this issue's tags no longer in the contract,
#            whatever their form, and keeps other issues' tags
# R10 [code] the coverage check and issue-acceptance name the evidence by its
#            file and text, not a line number (#2464: and no window of lines)
# R11 [code] old SPEC-n ids still read everywhere above
#            (#2482: the ids above carry their stage's prefix, DSFSTG-1: every
#            reader reads the longer form; #2678: design's ids are always
#            DS<code>-n, so the old form remains only in earlier issues' tags)
# R12 [code] issue-acceptance is not told the requirements are numbered R-1, R-2
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
print_test_header "every reader of a SPEC id reads a descriptive one (#2462)"
setup_test_env "descriptive-id-readers"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"
set +e
assert_not_contains() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_ID="$(zb_test_issue)"

# Design's records (#2678), by design's own reply path; a second try removes one.
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="descriptive-ids" ZBUILD_STAGE_TRY=1
DD="$TEST_TEMP_DIR/design"; mkdir -p "$DD"
D="$(zb_test_design "$DD" $'DSFSTG: proposed — --from-stage runs the stage first and puts earlier outputs back\ntype: spec\ntag: code\nrequirements: RQRSUM-1\nparts: When: it runs\nparts: Then: it is first\n\nDSFSTG: proposed — folded later\ntype: spec\ntag: code\nrequirements: RQRSUM-1\nparts: When: it runs\nparts: Then: it is folded\n\nDSGARD: proposed — a new run never skips\ntype: spec\ntag: done\nrequirements: RQRSUM-1\nevidence: core/run.sh | if $resume_mode && x\nparts: When: it runs\nparts: Then: it skips nothing\n\nDSWIRE: proposed — run\ntype: wiring\nfiles: core/run.sh')"
ZBUILD_STAGE_TRY=2 zb_test_design "$DD" 'DSFSTG-2: removed — folded into DSFSTG-1' > /dev/null

# ── R1 ───────────────────────────────────────────────────────────────────────
assert_eq "[R1] descriptive and old ids are listed" "DSFSTG-1 DSGARD-1" \
    "$(acceptance_list_spec_ids "$D" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "[R1] a REMOVED line is read with its reason" "DSFSTG-2	folded into DSFSTG-1" \
    "$(acceptance_list_removed_ids "$D")"
assert_eq "[R1] ...and is not part of the SPEC before it" \
    "--from-stage runs the stage first and puts earlier outputs back" "$(acceptance_spec_text "$D" DSFSTG-1)"
assert_eq "[R1] covers reads after a wrapped line" "RQRSUM-1" "$(acceptance_spec_covers "$D" DSFSTG-1)"

# ── R2 ───────────────────────────────────────────────────────────────────────
TR="$TEST_TEMP_DIR/tagrepo"; mkdir -p "$TR/tests/unit"; git -C "$TR" init -q
printf 'assert "[DSFSTG-1] runs first"\n' > "$TR/tests/unit/from-stage-test.sh"
printf 'assert "[DSFSTG-1] puts back"\n' > "$TR/tests/unit/from-stage-more-test.sh"
assert_eq "[R2] a descriptive id's test files, found by its tag" \
    "tests/unit/from-stage-more-test.sh tests/unit/from-stage-test.sh" \
    "$(acceptance_list_testfiles_for_spec "$D" DSFSTG-1 "$TR" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "[R2] the union of test files" \
    "tests/unit/from-stage-more-test.sh tests/unit/from-stage-test.sh" \
    "$(acceptance_list_testfiles "$D" "$TR" | tr '\n' ' ' | sed 's/ $//')"

# ── R3 ───────────────────────────────────────────────────────────────────────
assert_eq "[R3] WIRING stops at a descriptive SPEC line" "core/run.sh" "$(acceptance_list_wiring "$D")"

# ── R4 ───────────────────────────────────────────────────────────────────────
assert_eq "[R4] quoted evidence text with spaces is one item" \
    "core/run.sh | if \$resume_mode && x" "$(acceptance_spec_evidence "$D" DSGARD-1)"

# ── R5 ───────────────────────────────────────────────────────────────────────
LOG="$TEST_TEMP_DIR/negctl.log"
export ZBUILD_ISSUE="$_ID"
printf 'passed\ttests/a\t[#%s/DSFSTG-1] runs first\nfailed\ttests/a\t[#%s/DSGARD-1] never skips\n' "$_ID" "$_ID" > "$LOG"
_r=""; acceptance_spec_result_v _r "$LOG" DSGARD-1
assert_eq "[R5] a SPEC's result, by a descriptive tag" "failed" "$_r"
printf 'passed\ttests/a\t[#%s/SPEC-2] old\n' "$_ID" > "$LOG"
_r=""; acceptance_spec_result_v _r "$LOG" SPEC-2
assert_eq "[R11] ...and by an old one" "passed" "$_r"
unset ZBUILD_ISSUE

# ── R6 ───────────────────────────────────────────────────────────────────────
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh" 2>/dev/null
_id=""; _ag_negctl_line_id_v _id "NEGCTL PASS DSFSTG-1 control_valid"
assert_eq "[R6] the id on a NEGCTL PASS line" "DSFSTG-1" "$_id"
_id=""; _ag_negctl_line_id_v _id "NEGCTL ERROR interrupted:DSGARD-1"
assert_eq "[R6] ...and on a NEGCTL ERROR line" "DSGARD-1" "$_id"
_id=""; _ag_negctl_line_id_v _id "NEGCTL FAIL SPEC-4 tautology"
assert_eq "[R11] ...and an old one" "SPEC-4" "$_id"

# ── R7 ───────────────────────────────────────────────────────────────────────
# shellcheck source=../../plugins/agent/build/lib/prompt.sh
source "$REPO_ROOT/plugins/agent/build/lib/prompt.sh" 2>/dev/null
_lim="$(_build_compose_limits "" 2>/dev/null)"
if [[ "$_lim" == *"tests/unit/from-stage-test.sh"* || "$_lim" == *"### Scope"* ]]; then
    assert_fail "[R7] build's limits name no test file and no scope list" "$_lim"
else
    assert_pass "[R7] build's limits name no test file and no scope list"
fi
_sum_src="$(cat "$REPO_ROOT/plugins/agent/build/lib/summary.sh")"
_probe_re="$(sed -n '/_build_guard_false_completion()/,/^}/p' <<< "$_sum_src" | grep -c 'SPEC-\[0-9\]' || true)"
assert_eq "[R7] the false-completion probe no longer reads SPEC-<n> alone" "0" "$_probe_re"

# ── R8 ───────────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/run-status-render.sh
source "$REPO_ROOT/scripts/lib/run-status-render.sh" 2>/dev/null
_o=""; _rsc_code_labels_v _o "failed [#1805/DSFSTG-1] and [#1805/SPEC-2]"
assert_eq "[R8] descriptive and old labels are shown as code" 'failed `[#1805/DSFSTG-1]` and `[#1805/SPEC-2]`' "$_o"

# ── R9 ───────────────────────────────────────────────────────────────────────
REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO/tests/unit"
git -C "$REPO" init -q -b main; git -C "$REPO" config user.email t@t; git -C "$REPO" config user.name t
git -C "$REPO" commit -q --allow-empty -m base; git -C "$REPO" checkout -qb work   # #2520: the step reads the branch's lines
printf 'assert "[#%s/DSFSTG-1] keep" 1\nassert "[#%s/DSLOOP-2] stale" 1\nassert "[#99/DSLOOP-2] other issue" 1\nassert "[UTF-8] not a tag" 1\n' "$_ID" "$_ID" \
    > "$REPO/tests/unit/from-stage-test.sh"
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" 2>/dev/null
ZBUILD_ISSUE="$_ID" _ta_drop_stale_tags "$D" "$REPO"
_tf="$(cat "$REPO/tests/unit/from-stage-test.sh")"
assert_contains "[R9] a tag still in the contract stays" "$_tf" "[#$_ID/DSFSTG-1] keep"
assert_not_contains "[R9] ...and a descriptive one" "$_tf" "[#$_ID/DSLOOP-2]"
assert_contains "[R9] another issue's tag stays" "$_tf" "[#99/DSLOOP-2]"
assert_contains "[R9] a bracket that is no tag stays" "$_tf" "[UTF-8]"

# ── R10 ──────────────────────────────────────────────────────────────────────
G="$(setup_git_temp_repo id-readers)"
zb_fixture_repo_tests "$G"   # its test commands (ADR-078 §5)
mkdir -p "$G/core"; printf 'a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk\nl\nif $resume_mode && x\nfin\n' > "$G/core/run.sh"
git -C "$G" add -A >/dev/null 2>&1; git -C "$G" -c user.email=t@t -c user.name=t commit -qm r >/dev/null 2>&1
# #2464 (ADR-067 §7): the judges are pointed at the file and its text, and
# open it themselves — no window of lines. (#2678: design's coverage call reads
# the records, its evidence a field: design-coverage-test.sh.)
_jdg="$(zb_test_records_of issue-acceptance "$D" 2>/dev/null)"
assert_contains "[R10] issue-acceptance's Records names the evidence by its text" "$_jdg" 'if $resume_mode'
assert_not_contains "[R10] ...with no window of lines" "$_jdg" '13| if $resume_mode && x'

# ── R12 ──────────────────────────────────────────────────────────────────────
# shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null
_iap="$(_ia_prompt "D" "pass" 2>/dev/null | tr -s '[:space:]' ' ')"
assert_contains "[R12] issue-acceptance's prompt names the issue's requirements, the requirement records" "$_iap" "Judge every requirement record"
_num=0; [[ "$_iap" == *"numbered R-1"* || "$_iap" == *"(R-2:"* ]] && _num=1
assert_eq "[R12] ...and does not say they are numbered R-1, R-2" "0" "$_num"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
