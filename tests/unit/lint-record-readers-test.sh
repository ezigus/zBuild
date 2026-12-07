#!/usr/bin/env bash
# tests/unit/lint-record-readers-test.sh — a stage's records are read with that
# stage's own reader, never a copy elsewhere (decided with the user 2026-12-07;
# ADR-077 amendment). scripts/lib/lint-record-readers.sh, in npm run lint.
#
# RR1 [change] a file outside a stage's plugin that selects one of the kinds the
#             stage declares a reader for (.kind == "<kind>") fails, naming the
#             file and the kind
# RR2 [change] the stage's own plugin may (its reader, its own code), and the
#             shared finding is read anywhere
# RR3 [change] npm run lint runs it (over the tree)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage's records are read with its own reader (#2678)"
setup_test_env "lint-record-readers"
LINT="$REPO_ROOT/scripts/lib/lint-record-readers.sh"

R="$TEST_TEMP_DIR/r"; mkdir -p "$R/plugins/agent/maker/lib" "$R/plugins/agent/user/lib" "$R/scripts/lib" "$R/core"
printf 'id: maker\nid_prefix: MK\nrecords:\n  creates: [thing, finding]\n  reader: lib/reader.sh\n' > "$R/plugins/agent/maker/manifest.yaml"
printf 'id: user\n' > "$R/plugins/agent/user/manifest.yaml"
printf 'jq %s\n' "'.records[] | select(.kind == \"thing\")'" > "$R/plugins/agent/maker/lib/reader.sh"
printf 'jq %s\n' "'.records[] | select(.kind == \"thing\")'" > "$R/plugins/agent/maker/lib/other.sh"
printf 'jq %s\n' "'.records[] | select(.kind == \"finding\")'" > "$R/plugins/agent/user/lib/ok.sh"
_lint() { _o="$(bash "$LINT" "$R" 2>&1)"; _rc=$?; }

print_test_section "RR1–RR2"
_lint
assert_eq "[RR2] its own plugin may, and finding is read anywhere: pass" "0" "$_rc"
printf 'jq %s\n' "'.records[] | select(.kind == \"thing\") | .fields.x'" > "$R/plugins/agent/user/lib/copy.sh"
printf 'x="$(jq %s f)"\n' "'[.records[] | select(.kind==\"thing\")]'" > "$R/scripts/lib/shared.sh"
_lint
assert_eq "[RR1] a copy of the reader elsewhere fails" "1" "$_rc"
assert_contains "[RR1] ...naming the file and the kind" "$_o" "plugins/agent/user/lib/copy.sh reads thing records"
assert_contains "[RR1] ...a shared library too" "$_o" "scripts/lib/shared.sh reads thing records"
printf 'grep -q %s f\n' "'\"kind\":\"thing\"'" > "$R/core/finder.sh"; mkdir -p "$R/core/x"; mv "$R/core/finder.sh" "$R/core/x/finder.sh"
_lint
assert_contains "[RR1] ...a file found by its compact form (\"kind\":\"<kind>\") too" "$_o" "core/x/finder.sh reads thing records"

print_test_section "RR3: in npm run lint"
assert_contains "[RR3] npm run lint runs it" "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "lint-record-readers.sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
