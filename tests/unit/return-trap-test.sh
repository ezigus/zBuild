#!/usr/bin/env bash
# Tests: a cleanup RETURN trap clears itself (ADR-065 amendment 2026-12-16).
# A RETURN trap set in a function stays set after the function returns, so it
# fires again on every later return in its caller's frame: one more process for
# each, and its cleanup run where it does not belong. Its body ends with
# `trap - RETURN`, so it fires once, on its own function's return.
#
# RT1 [change] the scan sees a trap however its line ends, and one continued
#     onto a second line; a trap that clears itself, and a comment, it passes
# RT2 [change] no RETURN trap under core/, scripts/ or plugins/ is left set
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a cleanup RETURN trap clears itself"
setup_test_env "return-trap"

# _rt_scan <file>... — `file:line` of each RETURN trap that does not clear
# itself; a line continued with `\` is read with the next.
_rt_scan() {
    awk '
        FNR == 1 { buf = "" }
        {
            l = $0
            if (buf != "") { l = buf " " l; buf = "" }
            if (l ~ /\\$/) { buf = substr(l, 1, length(l) - 1); if (!start) start = FNR; next }
            at = start ? start : FNR; start = 0
            t = l; sub(/^[[:space:]]+/, "", t)
            if (t ~ /^#/) next
            if (l ~ /(^|[;&|{([:space:]])trap[[:space:]]/ && l ~ /[[:space:]]RETURN([[:space:];#]|$)/ && l !~ /trap - RETURN/)
                print FILENAME ":" at
        }' "$@"
}

print_test_section "RT1: the scan"
_fx="$TEST_TEMP_DIR/fixture.sh"
cat > "$_fx" <<'FX'
f() {
    trap "rm -f a" RETURN   # cleanup
    trap "rm -f b" RETURN;
    trap "rm -f c" \
        RETURN
    trap "rm -f d; trap - RETURN" RETURN
    # trap "rm -f e" RETURN
    trap - RETURN
}
FX
assert_eq "[RT1] the three left set are found, by the line each starts on" \
    "$_fx:2 $_fx:3 $_fx:4" "$(_rt_scan "$_fx" | tr '\n' ' ' | sed 's/ $//')"

print_test_section "RT2: every RETURN trap clears itself"
mapfile -t _rt_files < <(find "$REPO_ROOT/core" "$REPO_ROOT/scripts" "$REPO_ROOT/plugins" -name '*.sh' -type f | sort)
_rt_left="$(_rt_scan "${_rt_files[@]}")"
assert_eq "[RT2] no RETURN trap is left set (${#_rt_files[@]} files)" "" "${_rt_left//$REPO_ROOT\//}"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
