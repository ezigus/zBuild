#!/usr/bin/env bash
# plugins/agent/build/tests/build-clean-start-test.sh — build starts from test
# folders an earlier stage left committed (ADR-069 §5).
#
# CS1 [not clean] an uncommitted change in the test folders when build starts
#     (an edited file, or a new one) ends build broken, naming the file; build
#     neither calls its model nor puts the change back
# CS2 [baseline] an untracked file there since the run started does not stop it
# CS3 [control] committed test folders: build calls its model
# CS5 [commit] build's commit that fails ends it broken, with git's error
# CS7 [latest] a saved copy of a test file older than the committed one is
#     never laid over it: the committed file is the one build leaves
# CS6 [rename] a file build renames is committed whole: the old path removed,
#     the new one added, nothing left uncommitted
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "build starts from committed test folders"
setup_test_env "plugin-build-clean-start"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_RUN_ID="build-clean-$$" ZBUILD_STAGE_TRY=1 ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
export ZBUILD_CURRENT_STAGE=build
set +e
# The model, at its binary: build's call is counted. With $ZB_T/mode
# "nocommit", it edits core/name.sh and leaves the repository no committer;
# with "rename", it moves core/name.sh to core/named.sh.
export ZB_T="$TEST_TEMP_DIR"
mkdir -p "$TEST_TEMP_DIR/bin"
mock_binary claude 'p="$(cat)"; m="$(cat "$ZB_T/mode" 2>/dev/null)"
rf="$(grep -m1 -oE "/[^ ]*/build-reply\.txt" <<< "$p")"
[[ -n "$rf" ]] && { printf x >> "$ZB_T/calls"; : > "$rf"; }
if [[ -n "$rf" && "$m" == nocommit ]]; then
    printf "name() { echo name; }\n" > core/name.sh
    git config user.useConfigOnly true; git config --unset user.email; git config --unset user.name
fi
[[ -n "$rf" && "$m" == rename ]] && mv core/name.sh core/named.sh
jq -n "{result: \"done\nLOOP_COMPLETE\", usage: {input_tokens: 5, output_tokens: 5}}"'
export PATH="$TEST_TEMP_DIR/bin:$PATH"

DESIGN=$'DSPRNT: proposed — the tool prints its name\ntype: spec\ntag: code\nrequirements: RQPRNT-1\nparts: When: the tool runs\nparts: Then: it prints its name\n\nDSSTEP: proposed — print the name in name()\ntype: step\nareas: core/name.sh\nserves: DSPRNT-1\nwork: the change — serves DSPRNT-1'
# _run <name> — a fresh repository and artifacts; $1's setup runs before build.
_run() {
    R="$TEST_TEMP_DIR/$1/repo"; AD="$TEST_TEMP_DIR/$1/artifacts"; mkdir -p "$R/core" "$R/tests" "$AD"
    printf 'name() { :; }\n' > "$R/core/name.sh"
    printf '#!/usr/bin/env bash\n# a test\n' > "$R/tests/name-test.sh"
    ( cd "$R" && git init -q && git config user.email t@zbuild && git config user.name t && git add -A && git commit -q -m seed ) >/dev/null 2>&1
    ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse HEAD)"; export ZBUILD_REPO_ROOT="$R" ZBUILD_RUN_START_COMMIT
    zb_test_design "$AD" "$DESIGN" > /dev/null || echo "fixture: design refused" >&2
    zb_test_index_dir "$AD"
    "$2"
    : > "$ZB_T/calls"
    _pass
}
_pass() { _build_stage_run_inner "" "$AD/design-output.json" "$AD/diff.patch" "$AD/build-output.json" "$AD" >/dev/null 2>&1; }
_calls() { local c; c="$(cat "$ZB_T/calls" 2>/dev/null)"; printf '%s' "${#c}"; }
_out() { jq -r "$1" "$AD/build-output.json" 2>/dev/null; }

# ── CS1 ──────────────────────────────────────────────────────────────────────
print_test_section "CS1: an uncommitted test-folder change stops build"
_dirty() { printf '# an earlier stage left this\n' >> "$R/tests/name-test.sh"; }
_run dirty _dirty
assert_eq "[CS1] build ends broken" "broken" "$(_out .outcome)"
assert_contains "[CS1] ...saying the test folders held uncommitted changes" "$(_out .reason)" "not committed at the start"
assert_contains "[CS1] ...naming the file" "$(_out .reason)" "tests/name-test.sh"
assert_eq "[CS1] ...without calling its model" "0" "$(_calls)"
assert_contains "[CS1] ...and the change is not put back" "$(cat "$R/tests/name-test.sh")" "an earlier stage left this"
_new() { printf '#!/usr/bin/env bash\n# a new test\n' > "$R/tests/new-test.sh"; }
_run new _new
assert_eq "[CS1] a new test file left uncommitted: build ends broken" "broken" "$(_out .outcome)"
assert_contains "[CS1] ...naming it" "$(_out .reason)" "tests/new-test.sh"
assert_eq "[CS1] ...without calling its model, the file kept" "0|yes" "$(_calls)|$([[ -f "$R/tests/new-test.sh" ]] && echo yes)"

# ── CS2 ──────────────────────────────────────────────────────────────────────
print_test_section "CS2: an untracked file there since the run started"
_stray() {
    printf 'stray\n' > "$R/tests/stray.txt"
    printf 'tests/stray.txt\0' > "$TEST_TEMP_DIR/untracked-at-start"; export ZBUILD_RUN_UNTRACKED_AT_START="$TEST_TEMP_DIR/untracked-at-start"
}
_run stray _stray
assert_eq "[CS2] does not stop build: it calls its model" "1" "$(_calls)"
unset ZBUILD_RUN_UNTRACKED_AT_START

# ── CS3 ──────────────────────────────────────────────────────────────────────
print_test_section "CS3: committed test folders"
_clean() { :; }
_run clean _clean
assert_eq "[CS3] control: build calls its model" "1" "$(_calls)"
if [[ "$(_out .reason)" == *"not committed at the start"* ]]; then assert_fail "[CS3] ...and is not stopped" "$(_out .reason)"
else assert_pass "[CS3] ...and is not stopped"; fi

# ── CS7 ──────────────────────────────────────────────────────────────────────
print_test_section "CS7: a saved copy of a test file older than the committed one"
_oldcopy() {
    : > "$ZB_T/mode"
    mkdir -p "$AD/authored-testfiles/tests"
    printf '#!/usr/bin/env bash\n# an older version\n' > "$AD/authored-testfiles/tests/name-test.sh"
}
_run oldcopy _oldcopy
assert_eq "[CS7] setup: build calls its model" "1" "$(_calls)"
assert_eq "[CS7] the committed test file is the one build leaves" "# a test" "$(sed -n 2p "$R/tests/name-test.sh")"
assert_eq "[CS7] ...with nothing in the test folders changed" "" "$(git -C "$R" status --porcelain -- tests 2>/dev/null)"
if grep -rqs 'tests/name-test.sh' "$AD/build-output.json"; then assert_fail "[CS7] ...and build is not told it changed that file" "$(_out .reason)"
else assert_pass "[CS7] ...and build is not told it changed that file"; fi

# ── CS5 ──────────────────────────────────────────────────────────────────────
print_test_section "CS5: build's commit that fails"
_nocommit() { printf nocommit > "$ZB_T/mode"; }
_run nocommit _nocommit
assert_eq "[CS5] setup: build made its change" "1" "$(_calls)"
assert_eq "[CS5] build ends broken" "broken" "$(_out .outcome)"
assert_contains "[CS5] ...its reason that its change could not be committed" "$(_out .reason)" "could not commit"
assert_contains "[CS5] ...with git's error" "$(_out .reason)" "no email was given"
assert_contains "[CS5] ...and its summary says so" "$(head -3 "$AD/build-summary.md" 2>/dev/null)" "broken"

# ── CS6 ──────────────────────────────────────────────────────────────────────
print_test_section "CS6: a file build renames"
_rename() { printf rename > "$ZB_T/mode"; }
_run rename _rename
assert_eq "[CS6] setup: build made its change" "1" "$(_calls)"
CH="$(git -C "$R" show --no-renames --name-status --format= HEAD 2>/dev/null)"
assert_contains "[CS6] build's commit removes the old path" "$CH" $'D\tcore/name.sh'
assert_contains "[CS6] ...and adds the new one" "$CH" $'A\tcore/named.sh'
assert_eq "[CS6] ...leaving nothing uncommitted" "" "$(git -C "$R" status --porcelain 2>/dev/null)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
