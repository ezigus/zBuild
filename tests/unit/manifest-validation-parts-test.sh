#!/usr/bin/env bash
# tests/unit/manifest-validation-parts-test.sh — manifest-validation.sh's YAML
# readers live in yaml-get.sh (ADR-065 split); loading it fails when that part
# is missing, as a missing line of one file would have, so a caller's
# "missing include" stop still fires.
#
# P1 [change] loading manifest-validation.sh without yaml-get.sh fails
# P2 [guard]  with every part there it loads, and yaml_get is defined
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "manifest-validation.sh loads only whole (ADR-065)"
setup_test_env "manifest-validation-parts"

_C="$TEST_TEMP_DIR/copy"; mkdir -p "$_C"
cp -R "$REPO_ROOT/core" "$REPO_ROOT/scripts" "$REPO_ROOT/config" "$_C/"
_load() { ( source "$_C/core/plugin-registry/manifest-validation.sh" >/dev/null 2>&1 || exit 1
            declare -F yaml_get >/dev/null || exit 2 ); printf '%s' "$?"; }

assert_eq "[P2] with every part there it loads, yaml_get defined" "0" "$(_load)"
rm -f "$_C/core/plugin-registry/yaml-get.sh"
assert_eq "[P1] without yaml-get.sh the load fails" "1" "$(_load)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
