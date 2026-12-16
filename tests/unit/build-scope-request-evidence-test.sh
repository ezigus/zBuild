#!/usr/bin/env bash
# tests/unit/build-scope-request-evidence-test.sh — build reads the paths it
# reported as not reproducing from its own answer (#2252 B, #2322).
#
# #2508 (ADR-030 §8): build has no file list, so it makes no scope request and
# the request evidence rules (E1–E6) are gone with it. What stays is build's
# own report: the path it ran and found passing, read from its answer.
#
# E7 [change] build's answer to a finding, `<id>: wrong — not reproduced:
#             <path>` (#2322; #2677: kept in build's records), names the path
#             build ran, and a path that looks like a glob is kept beside its
#             look-alike. (D, 2026-12-14: the answer is what brings the raiser
#             back — the finding waits on it; build's summary no longer
#             reports the paths, nothing read them but the unchanged-tree
#             shortcut, gone.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "build reads the paths it reported not reproducing (#2252 B)"
setup_test_env "build-scope-request-evidence"
# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# ADR-078: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build

# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
export ZBUILD_RUN_ID="scope-evidence" ZBUILD_STAGE_TRY=1 ZBUILD_REPO_ROOT="$TEST_TEMP_DIR"
A="$TEST_TEMP_DIR/art/artifacts"; mkdir -p "$A"
_f1=""; _f2=""; _f3=""
zb_rec_new_v _f1 "$A/test-author-records.json" test-author finding TAORDR "order-test.sh fails" '{"about": "DSSTEP-1", "fix": "change"}' >/dev/null
zb_rec_new_v _f2 "$A/test-author-records.json" test-author finding TAORDR "a1.sh fails" '{"about": "DSSTEP-1", "fix": "change"}' >/dev/null
zb_rec_new_v _f3 "$A/test-author-records.json" test-author finding TAORDR "a[1].sh fails" '{"about": "DSSTEP-1", "fix": "change"}' >/dev/null
printf '%s\n' "$_f1: wrong — not reproduced: tests/unit/order-test.sh" "" "$_f2: wrong — not reproduced: tests/a1.sh" "" "$_f3: wrong — not reproduced: tests/a[1].sh" > "$A/r.txt"
printf 'p\n' > "$A/p.txt"
zb_test_index_dir "$A"
_BUILD_REPLY_FILE="$A/r.txt" _build_take "$TEST_TEMP_DIR" "$A" "$A/p.txt" T2 >/dev/null 2>&1 || echo "fixture: build's take: ${_BUILD_TAKE_WHY:-}" >&2
_nr="$(jq -r '.answers[]? | select(.state == "wrong") | .text' "$A/build-records.json" 2>/dev/null)"
assert_contains "[E7] a not-reproduced answer, kept in build's records as wrong, names the path build ran" "$_nr" "not reproduced: tests/unit/order-test.sh"
assert_contains "[E7] a bracketed path is kept beside its look-alike: the look-alike" "$_nr" "not reproduced: tests/a1.sh"
assert_contains "[E7] ...and the bracketed path" "$_nr" "not reproduced: tests/a[1].sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
