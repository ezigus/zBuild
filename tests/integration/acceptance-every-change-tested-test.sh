#!/usr/bin/env bash
# tests/integration/acceptance-every-change-tested-test.sh — every changed code
# file, put back on its own, makes some test fail (ADR-069 Amendment 2026-10-11).
#
# Why: #1932's run changed core/state/run-cap.sh and runner.sh. Its tests called
# run-cap.sh directly, so putting back the whole change failed them and the
# check passed; nothing tested the runner.sh change. The check that puts back
# one file only looked at the file the design named, and "WIRING: none" turned
# it off. The list of changed files now comes from git, and every one is put
# back on its own; a stage cannot declare a file out of it.
#
# E1 [code] a changed code file no test notices is reported, by name, even
#           under WIRING: none
# E2 [code] a changed code file a test notices passes
# E3 [code] a file whose only changes are comments or blank lines, a deleted
#           file, a test file and a document are not put back; a changed
#           shebang line is code (it picks the interpreter)
# E4 [code] with no WIRING section at all the files are still checked
# E5 [code] the gate fails on it, as a finding the build loop can act on, in
#           plain words that name the file
#
# #1764 run 44782866204: a design step that changed config/shape-change-paths.txt
# was removed, nothing undid its line, and the check said "add a test" — so
# test-author pinned a change nothing asks for (#2575, ADR-069).
# E6 [code] a changed file no test checks and nothing asks for — no design
#           step's areas, no WIRING file and no requirement names it — is
#           reported as unasked_change, not untested_change
# E7 [code] a file the design names anywhere — a step's areas (here a folder
#           holding it), a SPEC's words — is untested_change, with the old
#           routing; a step that names it gives its number
# E8 [code] the finding for a file the design names nowhere says "nothing asks
#           for this change — take it out, or name what asks for it", and goes
#           to the code only: build takes it out, or answers not mine
# E9 [code] second review on #2575: a SPEC on a.sh, a step on b.sh, b.sh
#           untested — b.sh is untested_change naming step 2, to the code and
#           the tests (test-author's check takes a step's change as asked), not
#           to the design, which can close nothing there
# E10 [code] (#2888) a change only a check of the suite that is no test file
#           guards (its lint, ADR-078 §3: a count the lint holds to a file's
#           length) is guarded: put back, the lint fails; with no such check
#           named, it is still untested_change
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"

print_test_header "acceptance: every changed code file is put back on its own (ADR-069)"
setup_test_env "acceptance-every-change"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
GIT="$(command -v git)"

REPO="$(setup_git_temp_repo "every-change")"
zb_fixture_repo_tests "$REPO"   # its test commands (ADR-078 §5)
(
    cd "$REPO"
    printf '#!/usr/bin/env bash\nlimit() { echo 1; }\n' > lib.sh
    printf '#!/usr/bin/env bash\nsource lib.sh\nmain() { echo run; }\n' > caller.sh
    printf '#!/usr/bin/env bash\n# old comment\nother() { echo o; }\n' > other.sh
    printf '#!/usr/bin/env bash\nold() { :; }\n' > old.sh
    printf '#!/bin/sh\nshebang() { :; }\n' > shebang.sh
    "$GIT" add -A && "$GIT" commit -q -m base
    "$GIT" checkout -q -b feature
    # lib.sh: the tested change. caller.sh: a change no test looks at.
    printf '#!/usr/bin/env bash\nlimit() { echo 2; }\n' > lib.sh
    printf '#!/usr/bin/env bash\nsource lib.sh\nmain() { echo run; limit; }\n' > caller.sh
    # other.sh: comments and blank lines only. old.sh: deleted.
    printf '#!/usr/bin/env bash\n# new comment\n\n// another\nother() { echo o; }\n' > other.sh
    "$GIT" rm -q old.sh
    printf '#!/usr/bin/env bash\nshebang() { :; }\n' > shebang.sh
    mkdir -p tests docs
    printf 'notes\n' > docs/notes.md
    cat > tests/limit-test.sh <<'TESTEOF'
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo_root/lib.sh"
if [[ "$(limit)" == "2" ]]; then echo "  ✓ [DSSPEC-1] the limit is 2"; exit 0; fi
echo "  ✗ [DSSPEC-1] the limit is 2"; exit 1
TESTEOF
    chmod +x tests/limit-test.sh
    "$GIT" add -A && "$GIT" commit -q -m "feat: limit 2"
) >/dev/null 2>&1

# E1-E5's design has no steps block: the check keeps the rule it had, and
# does not guess what is asked for (#2575 review).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-every-change}" ZBUILD_STAGE_TRY=1
# _records <repo> <records> — design's records for the run on <repo>, by design's
# own reply path (#2678), written afresh beside the repo.
_records() {
    local d="$TEST_TEMP_DIR/designs/${1##*/}"; rm -f "$d/design-output.json"
    zb_test_design "$d" "$2" > /dev/null || echo "fixture: design refused the records for ${1##*/}" >&2
}
_design() {   # <wiring: none, a file, or empty for the default>
    _records "$REPO" $'DSSPEC: proposed — the limit is 2\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: limit is called\nparts: Then: it gives 2\n\nDSWIRE: proposed — the wiring\ntype: wiring\nfiles: '"${1:-none}"
}

_reach() {
    unset _ACCEPTANCE_REACHABILITY_LOADED _ACCEPTANCE_NEGCTL_LOADED _ACCEPTANCE_BLOCK_LOADED _ZBUILD_MERGE_BASE_LOADED
    ( cd "$REPO" && source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh" \
        && acceptance_reachability_check "$TEST_TEMP_DIR/designs/${REPO##*/}/design-output.json" "$REPO" ) 2>/dev/null || true
}

print_test_section "E1–E3: under WIRING: none"
_design none
_out="$(_reach)"
assert_contains "[E1] the untested change is reported by name" "$_out" "REACHABILITY FAIL untested_change caller.sh"
assert_contains "[E2] the tested change passes" "$_out" "REACHABILITY PASS change lib.sh"
assert_contains "[E3] a comments-only change is not put back" "$_out" "REACHABILITY SKIP no_code other.sh"
if grep -qF "REACHABILITY SKIP no_code shebang.sh" <<< "$_out"; then
    assert_fail "[E3] a changed shebang line is code, not a comment" "skipped as no_code"
else
    assert_pass "[E3] a changed shebang line is code, not a comment"
fi
for _f in old.sh tests/limit-test.sh docs/notes.md; do
    if grep -qF " $_f" <<< "$_out"; then
        assert_fail "[E3] $_f is not put back" "$(grep -F " $_f" <<< "$_out")"
    else
        assert_pass "[E3] $_f is not put back"
    fi
done

print_test_section "E4: no WIRING section"
_design ""
_out4="$(_reach)"
assert_contains "[E4] the untested change is still reported" "$_out4" "REACHABILITY FAIL untested_change caller.sh"

print_test_section "E5: the gate fails, recoverably, in plain words"
_run_gate() {
    local state_dir="$REPO/.zbuild-state"
    mkdir -p "$state_dir/artifacts"
    export ZBUILD_EVENTS_DIR="$state_dir/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
    export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    cp "$TEST_TEMP_DIR/designs/${REPO##*/}/design-output.json" "$state_dir/artifacts/design-output.json"
    zb_test_stage_index "$state_dir/stage-inputs.json" "$state_dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$state_dir/stage-inputs.json"
    unset _ZBUILD_ACCEPTANCE_GATE_LOADED _ACCEPTANCE_REACHABILITY_LOADED \
          _ACCEPTANCE_NEGCTL_LOADED _ACCEPTANCE_BLOCK_LOADED _ZBUILD_MERGE_BASE_LOADED \
          _ACCEPTANCE_COVERAGE_LOADED
    # shellcheck disable=SC1090
    ( cd "$REPO" && source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
        && acceptance_gate_run "acceptance-gate" "$state_dir/pipeline-state.json" ) >/dev/null 2>&1 || true
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
}
_design none
_run_gate
assert_contains "[E5] the gate lists the untested file" "$(jq -r '.failures[]? // empty' <<< "$RESULT")" "untested_change:caller.sh"
assert_eq "[E5] the build loop can act on it" "recoverable" "$(jq -r '.severity // empty' <<< "$RESULT")"
_reason="$(jq -r '.reason // empty' <<< "$RESULT")"
assert_contains "[E5] the reason names the file" "$_reason" "caller.sh"
assert_contains "[E5] ...in plain words" "$_reason" "was put back to its old version on its own and every test still passed"
assert_eq "[E5] the event is emitted for the file" "1" \
    "$(grep '"acceptance.gate.untested_change"' "$REPO/.zbuild-state/events/events.jsonl" | grep -c '"file":"caller.sh"' || true)"

print_test_section "E6-E8: a change nothing asks for (#1764, #2575)"
R2="$(setup_git_temp_repo "unasked-change")"
zb_fixture_repo_tests "$R2"   # its test commands (ADR-078 §5)
(
    cd "$R2"
    mkdir -p config tools
    printf 'scripts/lib/a.sh\n' > config/shape-change-paths.txt
    printf '#!/usr/bin/env bash\nlimit() { echo 1; }\n' > lib.sh
    printf '#!/usr/bin/env bash\nt() { :; }\n' > tools/t.sh
    printf '#!/usr/bin/env bash\nn() { :; }\n' > named.sh
    "$GIT" add -A && "$GIT" commit -q -m base
    "$GIT" checkout -q -b feature
    printf '#!/usr/bin/env bash\nlimit() { echo 2; }\n' > lib.sh
    # The leftover line of a removed step.
    printf 'scripts/lib/a.sh\nplugins/agent/design/plugin.sh\n' > config/shape-change-paths.txt
    printf '#!/usr/bin/env bash\nt() { echo t; }\n' > tools/t.sh
    printf '#!/usr/bin/env bash\nn() { echo n; }\n' > named.sh
    mkdir -p tests
    cat > tests/limit-test.sh <<'TESTEOF'
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo_root/lib.sh"
if [[ "$(limit)" == "2" ]]; then echo "  ✓ [DSSPEC-1] the limit is 2"; exit 0; fi
echo "  ✗ [DSSPEC-1] the limit is 2"; exit 1
TESTEOF
    "$GIT" add -A && "$GIT" commit -q -m "feat: limit 2"
) >/dev/null 2>&1
_records "$R2" $'DSSPEC: proposed — the limit is 2\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: limit is called\nparts: Then: it gives 2\n\nDSSPEC: proposed — named.sh says n when called\ntype: spec\ntag: no-code\nrequirements: RQSPEC-1\n\nDSRAIS: proposed — raise the limit\ntype: step\nareas: lib.sh\nserves: DSSPEC-1\nwork: the change — serves DSSPEC-1\n\nDSTIDY: proposed — tidy the tools\ntype: step\nareas: tools/\nserves: DSSPEC-1\nwork: the change — serves DSSPEC-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
_out6="$( unset _ACCEPTANCE_REACHABILITY_LOADED _ACCEPTANCE_NEGCTL_LOADED _ACCEPTANCE_BLOCK_LOADED _ZBUILD_MERGE_BASE_LOADED _ZBUILD_DESIGN_STEPS_LOADED
    cd "$R2" && source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh" \
        && acceptance_reachability_check "$TEST_TEMP_DIR/designs/${R2##*/}/design-output.json" "$R2" 2>/dev/null || true )"
assert_contains "[E6] the leftover change is reported as asked for by nothing" "$_out6" \
    "REACHABILITY FAIL unasked_change config/shape-change-paths.txt"
assert_eq "[E6] ...not as an untested change" "0" \
    "$(grep -c 'untested_change config/shape-change-paths.txt' <<< "$_out6" || true)"
assert_contains "[E7] a file in a folder a step names is untested, naming the step" "$_out6" \
    "REACHABILITY FAIL untested_change tools/t.sh@DSTIDY-1"
assert_contains "[E7] a file a requirement names is asked for" "$_out6" \
    "REACHABILITY FAIL untested_change named.sh"
assert_contains "[E7] the tested change still passes" "$_out6" "REACHABILITY PASS change lib.sh"

REPO="$R2"
_run_gate
assert_contains "[E8] the gate lists the unasked file" "$(jq -r '.failures[]? // empty' <<< "$RESULT")" \
    "unasked_change:config/shape-change-paths.txt"
assert_eq "[E8] the build loop can act on it" "recoverable" "$(jq -r '.severity // empty' <<< "$RESULT")"
_reason8="$(jq -r '.reason // empty' <<< "$RESULT")"
assert_contains "[E8] the reason names the file" "$_reason8" "config/shape-change-paths.txt"
assert_contains "[E8] ...and says to take it out, or name what asks for it" "$_reason8" \
    "nothing asks for this change — take it out, or name what asks for it"
_A8="$R2/.zbuild-state/artifacts"
# #2677: the check's problems, each with who fixes it (test makes them records).
_f8() { jq -r --arg w "$1" '.problems[]? | select((.fix // []) | index($w)) | .why' "$_A8/acceptance-gate-result.json" 2>/dev/null || true; }
assert_contains "[E8] the finding goes to the code (build)" "$(_f8 code)" "nothing asks for this change"
assert_eq "[E8] ...not to the design" "0" "$(_f8 design | grep -c 'shape-change-paths' || true)"
assert_eq "[E8] ...nor to the tests" "0" "$(_f8 test | grep -c 'shape-change-paths' || true)"
assert_eq "[E8] the event is emitted for the file" "1" \
    "$(grep '"acceptance.gate.unasked_change"' "$R2/.zbuild-state/events/events.jsonl" | grep -c '"file":"config/shape-change-paths.txt"' || true)"

print_test_section "E9: a step's file is untested, naming the step (#2575 review)"
R3="$(setup_git_temp_repo "step-no-spec")"
zb_fixture_repo_tests "$R3"   # its test commands (ADR-078 §5)
(
    cd "$R3"
    printf '#!/usr/bin/env bash\nlimit() { echo 1; }\n' > a.sh
    printf '#!/usr/bin/env bash\nb() { echo 1; }\n' > b.sh
    "$GIT" add -A && "$GIT" commit -q -m base
    "$GIT" checkout -q -b feature
    printf '#!/usr/bin/env bash\nlimit() { echo 2; }\n' > a.sh
    printf '#!/usr/bin/env bash\nb() { echo 2; }\n' > b.sh
    mkdir -p tests
    cat > tests/limit-test.sh <<'TESTEOF'
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo_root/a.sh"
if [[ "$(limit)" == "2" ]]; then echo "  ✓ [DSSPEC-1] the limit is 2"; exit 0; fi
echo "  ✗ [DSSPEC-1] the limit is 2"; exit 1
TESTEOF
    "$GIT" add -A && "$GIT" commit -q -m change
) >/dev/null 2>&1
_records "$R3" $'DSSPEC: proposed — a.sh\'s limit is 2\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: limit is called\nparts: Then: it gives 2\n\nDSRAIS: proposed — raise the limit\ntype: step\nareas: a.sh\nserves: DSSPEC-1\nwork: the change — serves DSSPEC-1\n\nDSTIDB: proposed — tidy b\ntype: step\nareas: b.sh\nserves: DSSPEC-1\nwork: the change — serves DSSPEC-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
REPO="$R3"
_run_gate
_A9="$R3/.zbuild-state/artifacts"
# #2677: the check's problems, each with who fixes it (test makes them records).
_f9() { jq -r --arg w "$1" '.problems[]? | select((.fix // []) | index($w)) | .why' "$_A9/acceptance-gate-result.json" 2>/dev/null || true; }
assert_contains "[E9] the gate lists the file with the step's number" "$(jq -r '.failures[]? // empty' <<< "$RESULT")" \
    "untested_change:b.sh@DSTIDB-1"
assert_contains "[E9] test-author is asked for a test, told the step" "$(_f9 test)" "b.sh (step DSTIDB-1)"
assert_contains "[E9] ...and build, as before" "$(_f9 code)" "b.sh (step DSTIDB-1)"
assert_eq "[E9] ...not the design" "0" "$(_f9 design | grep -c 'b.sh' || true)"
assert_eq "[E9] the build loop can act on it" "recoverable" "$(jq -r '.severity // empty' <<< "$RESULT")"

print_test_section "E10: a change only the lint guards (#2888)"
R4="$(setup_git_temp_repo "lint-guards")"
zb_fixture_repo_tests "$R4"   # its test commands (ADR-078 §5)
(
    cd "$R4"
    printf 'a\nb\n' > data.sh; printf '2\n' > count.txt; printf 'old\n' > notes.txt; printf 'echo old\n' > code.sh; printf '#!/bin/sh\necho old\n' > tool; printf 'old\n' > a.ts
    # A check that fails in any tree with changes in it, as the mutation run does.
    cat > clean.sh <<'CLEANEOF'
if [[ -z "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]]; then printf 'passed\tclean.sh\tclean\n'
else printf 'failed\tclean.sh\tclean\tthe tree has changes\n'; exit 1; fi
CLEANEOF
    # The repository's lint: a check that is no test file, reporting itself.
    cat > lint.sh <<'LINTEOF'
[[ -z "${STOP_LINT:-}" ]] || exit 143   # stopped before it said anything
if [[ "$(wc -l < data.sh | tr -d ' ')" == "$(cat count.txt)" ]] && ! grep -q old code.sh && ! grep -q old tool && ! grep -q old a.ts && [[ -f cfg/limits.txt && -f extra.txt ]]; then printf 'passed\tlint.sh\tlint\n'
else printf 'failed\tlint.sh\tlint\tcount.txt is not data.sh length\n'; exit 1; fi
LINTEOF
    "$GIT" add -A && "$GIT" commit -q -m base
    "$GIT" checkout -q -b feature
    printf 'a\nb\nc\n' > data.sh; printf '3\n' > count.txt; printf 'new\n' > notes.txt; printf 'echo new\n' > code.sh; printf '#!/bin/sh\necho new\n' > tool; printf 'new\n' > a.ts; mkdir -p cfg; printf '1\n' > cfg/limits.txt; printf 'x\n' > extra.txt
    mkdir -p tests
    cat > tests/data-test.sh <<'TESTEOF'
if [[ "$(wc -l < data.sh | tr -d ' ')" == 3 ]]; then echo "  ✓ [DSSPEC-1] data has three lines"; exit 0; fi
echo "  ✗ [DSSPEC-1] data has three lines"; exit 1
TESTEOF
    "$GIT" add -A && "$GIT" commit -q -m "feat: three lines"
) >/dev/null 2>&1
_records "$R4" $'DSSPEC: proposed — data has three lines\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: data.sh is read\nparts: Then: it has three lines\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
_reach4() { ( unset _ACCEPTANCE_REACHABILITY_LOADED _ACCEPTANCE_NEGCTL_LOADED _ACCEPTANCE_BLOCK_LOADED _ZBUILD_MERGE_BASE_LOADED
    cd "$R4" && source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh" \
        && acceptance_reachability_check "$TEST_TEMP_DIR/designs/${R4##*/}/design-output.json" "$R4" 2>/dev/null || true ); }
# The checks named as the test stage names them: from the suite's result lines.
_cf10="" _cf10c=""
_tlc10() { ( _ZBUILD_TEST_STAGE_ROOT="$REPO_ROOT"; source "$REPO_ROOT/scripts/lib/acceptance-negctl-paths.sh"; source "$REPO_ROOT/plugins/tool/test/lib/results.sh"
    local v; _test_lines_checks_v v <(printf '%s\n' "$@"); printf '%s' "$v" ); }
_cf10="$(_tlc10 $'passed\ttests/data-test.sh\tDSSPEC-1' $'passed\tlint.sh\tlint')"
_cf10c="$(_tlc10 $'passed\ttests/data-test.sh\tDSSPEC-1' $'passed\tlint.sh\tlint' $'passed\tclean.sh\tclean')"
assert_eq "[E10] fixture: the test stage names the lint, not the test" "lint.sh" "$_cf10"
_out10="$(ZB_SUITE_CHECK_FILES="$_cf10" _reach4)"
assert_contains "[E10] the count only the lint guards passes: put back, the lint fails" "$_out10" "REACHABILITY PASS change count.txt"
assert_contains "[E10] ...the file a test guards still passes" "$_out10" "REACHABILITY PASS change data.sh"
assert_contains "[E10] ...a new file in a new folder only the lint needs passes" "$_out10" "REACHABILITY PASS change cfg/limits.txt"
assert_contains "[E10] ...and a new file at the top level" "$_out10" "REACHABILITY PASS change extra.txt"
assert_contains "[E10] ...code in any language (a .ts) is code too, untested" "$_out10" "REACHABILITY FAIL untested_change a.ts"
assert_contains "[E10] ...a file with no extension (a #! script) is code too, untested" "$_out10" "REACHABILITY FAIL untested_change tool"
assert_contains "[E10] ...a code file only the lint notices is untested: a lint guards no code (decided with the user)" "$_out10" "REACHABILITY FAIL untested_change code.sh"
_out10c="$(ZB_SUITE_CHECK_FILES="$_cf10c" _reach4)"
assert_contains "[E10] a check that fails in any put-back tree guards nothing" "$_out10c" "REACHABILITY FAIL untested_change notes.txt"
assert_contains "[E10] ...beside it, the lint still guards the count" "$_out10c" "REACHABILITY PASS change count.txt"
assert_contains "[E10] a check run that gave no result says so, never untested" "$(STOP_LINT=1 ZB_SUITE_CHECK_FILES="$_cf10" _reach4)" "REACHABILITY ERROR results_unusable putting count.txt back"
# A run stopped at its bound, as the timeout stops one: only a run with the lint in it.
cp "$R4/.zbuild/config.yaml" "$TEST_TEMP_DIR/r4-config.yaml"
sed -i.bak 's#^  run_some: .*#  run_some: bash .zbuild/fixture-run.sh {files}; case " {files} " in *lint.sh*) exit 143 ;; esac#' "$R4/.zbuild/config.yaml"
assert_contains "[E10] a check run that was stopped says so, never untested" "$(ZB_SUITE_CHECK_FILES="$_cf10" _reach4)" "REACHABILITY ERROR interrupted:count.txt"
cp "$TEST_TEMP_DIR/r4-config.yaml" "$R4/.zbuild/config.yaml"
# A design whose SPEC no test file holds: no test files, and the lint still guards.
_records "$R4" $'DSNOTE: proposed — the count is three\ntype: spec\ntag: no-code\nrequirements: RQSPEC-1\nparts: When: count.txt is read\nparts: Then: it says 3\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
assert_contains "[E10] with no test file at all, a file only the lint guards passes" "$(ZB_SUITE_CHECK_FILES="$_cf10" _reach4)" "REACHABILITY PASS change count.txt"
_records "$R4" $'DSSPEC: proposed — data has three lines\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: data.sh is read\nparts: Then: it has three lines\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
assert_contains "[E10] with no such check named, the count is untested" "$(ZB_SUITE_CHECK_FILES="" _reach4)" "REACHABILITY FAIL untested_change count.txt"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
