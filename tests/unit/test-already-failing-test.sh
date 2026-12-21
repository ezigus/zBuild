#!/usr/bin/env bash
# tests/unit/test-already-failing-test.sh — a test that already fails on the
# starting code does not send the round back (#2591, ADR-021 §4).
#
# #2532 runs 45017980554 (C7) and 45102665787 (RG9): a test outside the change
# failed every round, no stage could fix it, and the cycle ran out of rounds.
#
# AF1 [change] a failing test file the branch did not change, that fails on the
#              starting code too, is "already failing": the stage passes, the
#              file is listed in data.already_failing, it is no finding, and it
#              is not in the red set
# AF2 [guard]  a file that fails only with the change is still a failure, with
#              its finding, even beside one that was already failing
# AF3 [guard]  a test file the branch changed is never checked on the starting
#              code: its failure stands
# AF4 [change] an already-failing file stays visible: the open items name it,
#              though its result passed
# AF5 [change] a narrowed run whose only failure is excused is confirmed by the
#              full suite: a file the change broke elsewhere still fails it
# AF6 [change] a file is excused only when every check failing with the change
#              failed on the starting code too: a new failing check in the same
#              file stands
# AF7 [change] the starting code is set up like the copy tested — the files git
#              ignores are there — so a test does not fail there for want of them
# AF8 [change] in a run folder made the way CI makes it (a linked checkout),
#              the check still runs, and the run is left as it was: on its
#              branch, at its commit, with its files and staged state (#2605:
#              on #2533 run 45403848593 the check moved the run itself back to
#              the starting code, through a copy that shared the run's git)
# AF9 [change] the tested copy alone, with nothing failing, leaves the run's
#              staged state as it was
# AF10 [change] the copy leaves out what the run's folder leaves out (a run
#              folder leaves out legacy-DoNotUse/, ADR-059 §2)
# AF11 [change] the nested run's state folder is not the repository's work:
#              git status in the copy does not show it (#2367)
# AF12 a file is excused only when every test that ran in it on the starting
#      code also ran with the change: a change that stops its tests is its own
# AF13 the starting code's own problem (its result unusable) never replaces the
#      change's failure in what the next stage reads
# AF14 a file's own failure (its id is the file) is already failing only when
#      a named test in it still fails: a file that now only stops is the change's
# AF15 a path spelled other than git spells it is never excused
# AF18 a file whose only failure is its own line (it stopped, no named test
#      failing) is never already failing: why it stopped cannot be compared
# AF19 a file whose only failure is its own line, failing the same way, is
#      already failing though its message names a temp path
# AF20 a file that stops before its tagged tests (not built) stops for a new
#      reason: its tags explain nothing, so it is the change's
# AF21 only the temp path is taken out of a message: what follows it still counts
# AF22 the temp folder's path inside another path (fixtures/<tmp>/x) is not a temp path
# AF17 a test not built on the starting code that fails with the change fails
#      for a new reason: it is the change's
# AF16 an old failure whose message differs each run (a temp path) is still
#      the same failure: the test's id says which test it is
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a test already failing before the change does not send the round back (#2591)"
setup_test_env "test-already-failing"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
# shellcheck source=../../scripts/lib/run-open-items.sh
source "$REPO_ROOT/scripts/lib/run-open-items.sh"

_g() { git -C "$R" -c user.name=t -c user.email=t@t "$@"; }
# A repo on main: lib.sh, a test that already fails (old), one that reads lib
# (ok), a runner that, like zbuild's, runs every file or the --files given and
# leaves one result line per check (a `✗ <check>` it prints) or per file, and
# the commands that declare it (ADR-078 §1).
_repo() {
    R="$TEST_TEMP_DIR/$1"; rm -rf "$R"; mkdir -p "$R/tests/unit" "$R/scripts"
    printf 'ok=1\n' > "$R/lib.sh"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$R/tests/unit/old-test.sh"
    printf '#!/usr/bin/env bash\nsource lib.sh; [[ "$ok" == 1 ]]\n' > "$R/tests/unit/ok-test.sh"
    cat > "$R/scripts/run-tests.sh" <<'RUN'
#!/usr/bin/env bash
T=$'\t'; files=(); if [[ "${1:-}" == "--files" ]]; then shift; files=("$@"); else files=(tests/unit/*.sh); fi
res=""; for f in "${files[@]}"; do
    out="$(bash "$f" 2>&1)"; rc=$?; n=0
    while IFS= read -r l; do [[ "$l" == *"✗ "* ]] && { res+="failed$T$f$T${l#*✗ }"$'\n'; n=$((n + 1)); }; done <<< "$out"
    if (( rc == 0 )); then res+="passed$T$f$T$f"$'\n'; elif (( n == 0 )); then res+="failed$T$f$T$f${T}exited $rc"$'\n'; fi
done
printf '%s' "$res" > .res
RUN
    mkdir -p "$R/.zbuild"
    printf 'test:\n  build: ""\n  run: bash scripts/run-tests.sh\n  run_some: bash scripts/run-tests.sh --files {files}\n  results: cat .res\n' > "$R/.zbuild/config.yaml"
    git init -q -b main "$R"; _g add -A; _g commit -q -m base; _g checkout -q -b work
}
# The run's folder as CI makes it (#2605): a linked checkout, whose .git is a
# file pointing at the repository's own git. The branch is checked out there.
_linked() {
    _repo "$1"; local _m="$R"
    _g checkout -q main; R="$TEST_TEMP_DIR/$1-run"; rm -rf "$R"
    git -C "$_m" worktree add -q "$R" work >/dev/null 2>&1
}
_state() { printf '%s %s [%s]' "$(git -C "$R" symbolic-ref -q HEAD)" "$(git -C "$R" rev-parse HEAD)" "$(git -C "$R" status --porcelain | tr '\n' ' ')"; }
_run() {
    A="$TEST_TEMP_DIR/art-$1"; rm -rf "$A"; mkdir -p "$A"; : > "$A/diff.patch"
    ( unset ZBUILD_TEST_CHANGED_FILES
      [[ -n "${RED:-}" ]] && export ZBUILD_TEST_RED_SET="$RED" || unset ZBUILD_TEST_RED_SET
      _test_run_inner "$A/diff.patch" "$R" "$A/test-output.json" >/dev/null 2>&1 ) || true
}
_j() { jq -r "$1" "$A/test-output.json" 2>/dev/null; }

print_test_section "AF1: already failing on the starting code"
_repo r1; printf '# a change\n' > "$R/README.md"; _g add -A; _g commit -q -m change
_run 1
assert_eq "[AF1] setup: the suite ran: one file passed" "1" "$(_j '.data.passed')"
assert_eq "[AF1] the failed count is what still fails" "0" "$(_j '.data.failed')"
assert_eq "[AF1] the stage passes: the failure is not this change's" "pass" "$(_j '.outcome')"
assert_eq "[AF1] ...the file is listed as already failing" "tests/unit/old-test.sh" "$(_j '.data.already_failing // [] | join(",")')"
assert_eq "[AF1] ...it is no failure (#2677: test's findings are its records, from its failures)" "0" "$(_j '.data.failures // [] | length')"
assert_eq "[AF1] ...and not in the red set" "no" "$(jq -e 'index("tests/unit/old-test.sh")' "$A/test-red-set.json" >/dev/null 2>&1 && echo yes || echo no)"

print_test_section "AF2: a failure the change made stands"
_repo r2; printf 'ok=0\n' > "$R/lib.sh"; _g add -A; _g commit -q -m break
_run 2
assert_eq "[AF2] the stage fails" "fail" "$(_j '.outcome')"
assert_contains "[AF2] ...on the file the change broke" "$(_j '[.data.failures[]?.file] | join("\n")')" "tests/unit/ok-test.sh"
_f2="$(_j '[.data.failures[]?.file] | join("\n")')"
if [[ "$_f2" == *old-test.sh* ]]; then assert_fail "[AF2] ...not on the one already failing" "$_f2"; else assert_pass "[AF2] ...not on the one already failing"; fi
assert_eq "[AF2] ...which is listed as already failing" "tests/unit/old-test.sh" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF3: a test file the branch changed is not excused"
_repo r3; printf '#!/usr/bin/env bash\n# changed\nexit 1\n' > "$R/tests/unit/old-test.sh"; _g add -A; _g commit -q -m edit
_run 3
assert_eq "[AF3] the stage fails" "fail" "$(_j '.outcome')"
assert_eq "[AF3] ...nothing is excused" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF4: open items name an already-failing file"
_repo r4; printf '# a change\n' > "$R/README.md"; _g add -A; _g commit -q -m change
_run 4
SD="$TEST_TEMP_DIR/sd4"; mkdir -p "$SD/artifacts"; cp "$A/test-output.json" "$SD/artifacts/"
assert_contains "[AF4] the open items name it" "$(open_items_json "$SD")" "tests/unit/old-test.sh"
assert_contains "[AF4] ...as failing before this change" "$(open_items_json "$SD")" "already fails before this change"

print_test_section "AF5: a narrowed run is confirmed by the full suite"
_repo r5; printf 'ok=0\n' > "$R/lib.sh"; _g add -A; _g commit -q -m break
RED="$TEST_TEMP_DIR/red5.json"; printf '["tests/unit/old-test.sh"]\n' > "$RED"
_run 5; RED=""
assert_eq "[AF5] the stage fails: the full suite found the broken file" "fail" "$(_j '.outcome')"
assert_eq "[AF5] ...after the narrowed run" "targeted+full" "$(_j '.data.run_mode')"
assert_contains "[AF5] ...on the file the change broke" "$(_j '[.data.failures[]?.file] | join("\n")')" "tests/unit/ok-test.sh"

print_test_section "AF6: a new failing check in an already-failing file stands"
_repo r6
printf '#!/usr/bin/env bash\nsource lib.sh\necho "  ✗ old check"\n[[ "$ok" == 1 ]] || echo "  ✗ new check"\nexit 1\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'ok=0\n' > "$R/lib.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/ok-test.sh"; _g add -A; _g commit -q -m break
_run 6
assert_eq "[AF6] the stage fails" "fail" "$(_j '.outcome')"
assert_eq "[AF6] ...nothing is excused" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF7: the starting code has the files git ignores"
_repo r7
printf 'deps/\n' > "$R/.gitignore"; mkdir -p "$R/deps"; : > "$R/deps/x"
printf '#!/usr/bin/env bash\nsource lib.sh; [[ -f deps/x && "$ok" == 1 ]]\n' > "$R/tests/unit/ok-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'ok=0\n' > "$R/lib.sh"; _g add -A; _g commit -q -m break
_run 7
assert_eq "[AF7] the stage fails on the file the change broke" "fail" "$(_j '.outcome')"
_a7="$(_j '.data.already_failing // [] | join(",")')"
if [[ "$_a7" == *ok-test.sh* ]]; then assert_fail "[AF7] ...which is not excused" "$_a7"; else assert_pass "[AF7] ...which is not excused"; fi

print_test_section "AF8: a linked checkout, as CI makes it, is left as it was"
_linked r8; printf '# a change\n' > "$R/README.md"; _g add -A; _g commit -q -m change
printf 'ok=1 # staged, not committed\n' > "$R/lib.sh"; _g add lib.sh
_s8="$(_state)"
_run 8
assert_eq "[AF8] setup: the run folder is a linked checkout" "file" "$([[ -f "$R/.git" ]] && echo file || echo other)"
assert_eq "[AF8] the check still runs there: the file is listed as already failing" "tests/unit/old-test.sh" "$(_j '.data.already_failing // [] | join(",")')"
assert_eq "[AF8] the run is on its branch, at its commit, with its files and staged state" "$_s8" "$(_state)"

print_test_section "AF9: the tested copy alone leaves the run's staged state"
_linked r9; rm -f "$R/tests/unit/old-test.sh"; _g add -A; _g commit -q -m drop-old
printf 'ok=1 # staged, not committed\n' > "$R/lib.sh"; _g add lib.sh
_s9="$(_state)"
_run 9
assert_eq "[AF9] setup: nothing failed" "pass" "$(_j '.outcome')"
assert_eq "[AF9] the run is as it was" "$_s9" "$(_state)"

print_test_section "AF10: the copy leaves out what the run's folder leaves out"
_repo r10; rm -f "$R/tests/unit/old-test.sh"; mkdir -p "$R/left-out"; printf 'x\n' > "$R/left-out/a.txt"
printf '#!/usr/bin/env bash\n[[ ! -e left-out ]]\n' > "$R/tests/unit/sparse-test.sh"; _g add -A; _g commit -q -m sparse
_m10="$R"; _g checkout -q main; _g config extensions.worktreeConfig true
R="$TEST_TEMP_DIR/r10-run"; git -C "$_m10" worktree add -q "$R" work >/dev/null 2>&1
git -C "$R" sparse-checkout set --no-cone '/*' '!/left-out/' >/dev/null 2>&1
_s10="$(_state)"
assert_eq "[AF10] setup: the run's folder leaves left-out/ out" "absent" "$([[ -e "$R/left-out" ]] && echo present || echo absent)"
_run 10
assert_eq "[AF10] the tested copy leaves it out too: the suite passes" "pass" "$(_j '.outcome')"
assert_eq "[AF10] ...and the run is as it was" "$_s10" "$(_state)"

print_test_section "AF11: the nested run's state folder is hidden from git"
_linked r11; rm -f "$R/tests/unit/old-test.sh"
printf '#!/usr/bin/env bash\nmkdir -p "$ZBUILD_STATE_ROOT" && printf x > "$ZBUILD_STATE_ROOT/probe"\n[[ -z "$(git status --porcelain --untracked-files=all)" ]]\n' > "$R/tests/unit/fence-test.sh"
_g add -A; _g commit -q -m fence
_run 11
assert_eq "[AF11] git status in the copy does not show the nested run's state: the suite passes" "pass" "$(_j '.outcome')"

# A runner like zbuild's: a line for every check it ran and one for the file.
_zrunner() {
cat > "$R/scripts/run-tests.sh" <<'RUN'
#!/usr/bin/env bash
T=$'\t'; files=(); if [[ "${1:-}" == "--files" ]]; then shift; files=("$@"); else files=(tests/unit/*.sh); fi
res=""; for f in "${files[@]}"; do
    out="$(bash "$f" 2>&1)"; rc=$?
    # A line is "✗ <label>[: <detail>]": the label is its id, the detail its message.
    while IFS= read -r l; do
        [[ "$l" == *"✗ "* ]] && { x="${l#*✗ }"; res+="failed$T$f$T${x%%: *}"; [[ "$x" == *": "* ]] && res+="$T${x#*: }"; res+=$'\n'; }
        [[ "$l" == *"✓ "* ]] && res+="passed$T$f$T${l#*✓ }"$'\n'
        [[ "$l" == *"⊘ "* ]] && res+="not-built$T$f$T${l#*⊘ }"$'\n'
    done <<< "$out"
    if (( rc == 0 )); then res+="passed$T$f$T$f"$'\n'; else res+="failed$T$f$T$f${T}exited $rc: ${out##*$'\n'}"$'\n'; fi
done
printf '%s' "$res" > .res
RUN
}

print_test_section "AF12: a change that stops an already-failing file's tests stands"
_repo r12
_zrunner
printf '#!/usr/bin/env bash
source lib.sh
echo "  ✗ A"
echo "  ✓ B"
echo "  ✓ C"
exit 1
' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'exit 3\n' > "$R/lib.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/ok-test.sh"; _g add -A; _g commit -q -m stop
_run 12
assert_eq "[AF12] the stage fails" "fail" "$(jq -r '.outcome' "$A/test-output.json" 2>/dev/null)"
assert_eq "[AF12] ...it is not excused: B and C no longer run" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF13: the starting code's problem does not replace the change's failure"
_repo r13
git -C "$R" mv scripts/run-tests.sh scripts/run.sh
printf 'test:\n  build: ""\n  run: bash scripts/run.sh\n  run_some: bash scripts/run.sh --files {files}\n  results: cat .res\n' > "$R/.zbuild/config.yaml"
_g add -A; _g commit -q -m "move the runner"
_run 13
assert_eq "[AF13] setup: the stage fails on the old file" "fail" "$(_j '.outcome')"
_s13="$(cat "$A/test-failures-summary.md" 2>/dev/null)"
assert_contains "[AF13] the summary names the change's failing file" "$_s13" "tests/unit/old-test.sh"
if [[ "$_s13" == *"results command"* ]]; then assert_fail "[AF13] ...not the starting code's unusable result" "$_s13"; else assert_pass "[AF13] ...not the starting code's unusable result"; fi

print_test_section "AF14: the same id failing for a new reason stands"
_repo r14; _zrunner
printf '#!/usr/bin/env bash\nsource lib.sh\n[[ "$ok" == 1 ]] && echo "  ✗ A" || echo "  ✓ A"\nexit "$ok"\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'ok=2\n' > "$R/lib.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/ok-test.sh"; _g add -A; _g commit -q -m change
_run 14
assert_eq "[AF14] the stage fails: the file fails, exiting 2 where it exited 1" "fail" "$(_j '.outcome')"
assert_eq "[AF14] ...nothing is excused" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF15: a path spelled ./x is not excused"
_repo r15
_rs="$(< "$R/scripts/run-tests.sh")"; printf '%s\n' "${_rs//\$T\$f\$T\$f\$\{T\}exited/\$T./\$f\$T\$f\$\{T\}exited}" > "$R/scripts/run-tests.sh"
assert_contains "[AF15] setup: the runner names the file ./tests/..." "$(< "$R/scripts/run-tests.sh")" 'res+="failed$T./$f$T$f${T}exited'
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf '#!/usr/bin/env bash\n# edited by the branch\nexit 1\n' > "$R/tests/unit/old-test.sh"; _g add -A; _g commit -q -m edit
(cd "$R" && _run 15)
assert_eq "[AF15] the stage fails" "fail" "$(_j '.outcome')"
assert_eq "[AF15] a test file the branch edited, named ./tests/..., is not excused" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF16: an old failure whose message names a temp path is excused"
_repo r16; _zrunner
printf '#!/usr/bin/env bash\nd="${TMPDIR:-/tmp}"; d="${d%%/}/zb.$$"\necho "  ✗ A: got $d"\nexit 1\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf '# a change\n' > "$R/README.md"; _g add -A; _g commit -q -m change
_run 16
assert_eq "[AF16] the stage passes: the failure is not this change's" "pass" "$(_j '.outcome')"
assert_eq "[AF16] ...the file is already failing" "tests/unit/old-test.sh" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF17: a test not built before, failing now, is the change's"
_repo r17; _zrunner
printf '#!/usr/bin/env bash\nsource lib.sh\n[[ "$ok" == 1 ]] && echo "  ⊘ A" || echo "  ✗ A"\nexit 1\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'ok=0\n' > "$R/lib.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/ok-test.sh"; _g add -A; _g commit -q -m change
_run 17
assert_eq "[AF17] the stage fails" "fail" "$(_j '.outcome')"
assert_eq "[AF17] ...nothing is excused" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF18: a file that only stops is not excused"
_repo r18; _zrunner
printf '#!/usr/bin/env bash\nsource lib.sh\necho "  ✓ A"\nif [[ "$ok" == 1 ]]; then helper_old; else ZB_X_unset_crash; fi\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'ok=0\n' > "$R/lib.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/ok-test.sh"; _g add -A; _g commit -q -m change
_run 18
assert_eq "[AF18] the stage fails: the file stops for a reason the change may have made" "fail" "$(_j '.outcome')"
assert_eq "[AF18] ...nothing is excused" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF19: a file that stops the same way, naming a temp path, is excused"
_repo r19; _zrunner
printf '#!/usr/bin/env bash\nd="${TMPDIR:-/tmp}"; d="${d%%/}/zb.$$"\necho "cannot read $d/fixture"\nexit 1\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf '# a change\n' > "$R/README.md"; _g add -A; _g commit -q -m change
_run 19
assert_eq "[AF19] the stage passes" "pass" "$(_j '.outcome')"
assert_eq "[AF19] ...the file is already failing" "tests/unit/old-test.sh" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF20: a file that stops before its tags, for a new reason, is not excused"
_repo r20; _zrunner
printf '#!/usr/bin/env bash\nsource lib.sh\necho "  ⊘ [#9/SPEC-1]"\nif [[ "$ok" == 1 ]]; then helper_old; else ZB_X_unset_crash; fi\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'ok=0\n' > "$R/lib.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/ok-test.sh"; _g add -A; _g commit -q -m change
_run 20
assert_eq "[AF20] the stage fails" "fail" "$(_j '.outcome')"
assert_eq "[AF20] ...nothing is excused" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF21: text after a temp path still counts"
_repo r21; _zrunner
printf '#!/usr/bin/env bash\nsource lib.sh\nd="${TMPDIR:-/tmp}"; d="${d%%/}/zb.$$"\necho "wrote $d,rc=$ok"\nexit 1\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'ok=0\n' > "$R/lib.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/ok-test.sh"; _g add -A; _g commit -q -m change
_run 21
assert_eq "[AF21] the stage fails: the file now says rc=0, not rc=1" "fail" "$(_j '.outcome')"
assert_eq "[AF21] ...nothing is excused" "" "$(_j '.data.already_failing // [] | join(",")')"

print_test_section "AF22: a path that only holds the temp folder's name still counts"
_repo r22; _zrunner
printf '#!/usr/bin/env bash\nsource lib.sh\necho "expected fixtures${TMPDIR%%/}/case-$ok.txt"\nexit 1\n' > "$R/tests/unit/old-test.sh"
_g add -A; _g commit -q --amend -m base; _g branch -f main HEAD
printf 'ok=0\n' > "$R/lib.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$R/tests/unit/ok-test.sh"; _g add -A; _g commit -q -m change
_run 22
assert_eq "[AF22] the stage fails: the file now names case-0, not case-1" "fail" "$(_j '.outcome')"
assert_eq "[AF22] ...nothing is excused" "" "$(_j '.data.already_failing // [] | join(",")')"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
