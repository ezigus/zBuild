#!/usr/bin/env bash
# Tests: plugins/tool/test/lib/targets.sh — a file that says it is part of
# another (`# Part of: <path>` in its header) selects that file's tests too
# (ADR-034; the split of runner.sh, cycle-orchestrator.sh and template.sh,
# 2026-12-13). A function moved out of runner.sh into runner-preflight.sh is
# still tested by the tests that name runner.sh: when build changes
# runner-preflight.sh, the next try's targeted run picks them.
#
# TL1 [change] a part selects the tests of the file it is part of
# TL2 [change] a library that declares no parent selects only the tests naming
#     it, never those of every file that sources it
# TL3 [change] a file nothing names and that declares no parent selects nothing
# TL4 [change] a part some test names in passing still selects its parent's tests
# TL5 [change] two parts of one parent look up the parent's tests once
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "test stage: a part selects its parent's tests (ADR-034)"
setup_test_env "test-targets-loader"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"

# A tree: core/x/parent.sh sources part.sh and part2.sh (as runner.sh sources
# its parts, each saying `# Part of: core/x/parent.sh`) and lib.sh; a test names
# parent.sh, another lib.sh, a third mentions part2.sh in passing; lone.sh is
# loaded by nothing and named by nothing.
TREE="$TEST_TEMP_DIR/tree"
mkdir -p "$TREE/core/x" "$TREE/tests/unit"
printf '#!/usr/bin/env bash\n_D="${BASH_SOURCE[0]%%/*}"\n# shellcheck source=./part.sh\nsource "$_D/part.sh"\nsource "$_D/lib.sh"\n' > "$TREE/core/x/parent.sh"
printf '#!/usr/bin/env bash\n# core/x/part.sh — a part\n# Part of: core/x/parent.sh — moved out whole, sourced by it.\npart_fn() { :; }\n' > "$TREE/core/x/part.sh"
printf '#!/usr/bin/env bash\n# Part of: core/x/parent.sh\npart2_fn() { :; }\n' > "$TREE/core/x/part2.sh"
printf '#!/usr/bin/env bash\n# pins core/x/part2.sh at 0\n' > "$TREE/tests/unit/pins-test.sh"
printf 'lib_fn() { :; }\n' > "$TREE/core/x/lib.sh"
printf 'lone_fn() { :; }\n' > "$TREE/core/x/lone.sh"
printf '#!/usr/bin/env bash\nsource core/x/parent.sh\n' > "$TREE/tests/unit/parent-test.sh"
printf '#!/usr/bin/env bash\nsource core/x/lib.sh\n' > "$TREE/tests/unit/lib-test.sh"

_targets() { ZBUILD_TEST_RED_SET="" ZBUILD_TEST_CHANGED_FILES="$1" _test_compute_target_files "$TREE" 2>/dev/null | LC_ALL=C sort | tr '\n' ' '; }

print_test_section "TL1: a part selects its parent's tests"
assert_eq "[TL1] part.sh selects the tests of parent.sh, which it is part of" \
    "tests/unit/parent-test.sh " "$(_targets core/x/part.sh)"

print_test_section "TL2: a library with no parent selects only the tests naming it"
assert_eq "[TL2] lib.sh selects its own test, not parent.sh's" \
    "tests/unit/lib-test.sh " "$(_targets core/x/lib.sh)"

print_test_section "TL3: a file nothing names, with no parent, selects nothing"
assert_eq "[TL3] lone.sh selects nothing" "" "$(_targets core/x/lone.sh)"

print_test_section "TL4: a part named in passing still selects its parent's tests"
assert_eq "[TL4] part2.sh selects the test naming it and parent.sh's" \
    "tests/unit/parent-test.sh tests/unit/pins-test.sh " "$(_targets core/x/part2.sh)"

print_test_section "TL5: two parts of one parent look up its tests once"
# Every test-folder search the selection makes is logged; the real grep runs.
_GLOG="$TEST_TEMP_DIR/grep.log"; : > "$_GLOG"
grep() { [[ "$1" == "-rlF" ]] && printf '%s\n' "$3" >> "$_GLOG"; command grep "$@"; }
_both="$(_targets core/x/part.sh,core/x/part2.sh)"
unset -f grep
assert_eq "[TL5] both parts still select parent.sh's tests" \
    "tests/unit/parent-test.sh tests/unit/pins-test.sh " "$_both"
assert_eq "[TL5] parent.sh's path is searched for once" "1" "$(command grep -cx 'core/x/parent.sh' "$_GLOG")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
