#!/usr/bin/env bash
# Tests: an engine file's parts — the files it sources from its own folder
# (tests/lib/engine-parts.sh), and the `# Part of:` line each carries
# (plugins/tool/test/lib/targets.sh _test_part_of_v; ADR-034 amendment
# 2026-12-13). A guard test reads a file with its parts, found from the file's
# own source lines, so a part that drops its header is still read; and every
# part says what it is part of, read by the one reader the test stage uses, so
# a change to it reruns its parent's tests.
#
# EP1 [change] every file runner.sh, cycle-orchestrator.sh or template.sh
#     sources from its own folder says it is part of that file
# EP2 [change] a file's parts are the files it sources from its own folder,
#     header or not
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/engine-parts.sh
source "$REPO_ROOT/tests/lib/engine-parts.sh"
# shellcheck source=../../plugins/tool/test/lib/targets.sh
source "$REPO_ROOT/plugins/tool/test/lib/targets.sh"

print_test_header "an engine file's parts say what they are part of"
setup_test_env "engine-parts-declared"

print_test_section "EP1: every part says what it is part of"
for _par in core/pipeline/runner.sh core/pipeline/cycle-orchestrator.sh core/pipeline/template.sh; do
    mapfile -t _parts < <(zb_test_engine_parts "$REPO_ROOT" "$_par")
    if [[ ${#_parts[@]} -lt 2 ]]; then
        assert_fail "[EP1] $_par has parts" "none found"
        continue
    fi
    for _p in "${_parts[@]:1}"; do
        _got=""
        declare -F _test_part_of_v >/dev/null && _test_part_of_v _got "$_p"
        assert_eq "[EP1] ${_p#"$REPO_ROOT"/} says it is part of $_par" "$_par" "$_got"
    done
done

print_test_section "EP2: parts are found from the parent's source lines"
T="$TEST_TEMP_DIR/tree"
mkdir -p "$T/core/x"
printf '#!/usr/bin/env bash\n_XD="${BASH_SOURCE[0]%%/*}"\n_X2D="$_XD"\nsource "$_XD/x-one.sh"\nsource "$_XD/../y/other.sh"\nsource "${_X2D}/x-two.sh"\n' > "$T/core/x/x.sh"
printf 'one() { :; }\n' > "$T/core/x/x-one.sh"
printf 'two() { :; }\n' > "$T/core/x/x-two.sh"
printf '# Part of: core/x/x.sh\nstray() { :; }\n' > "$T/core/x/x-stray.sh"
assert_eq "[EP2] x.sh's parts: itself and the files it sources from its folder, whatever its folder variable is named (no header needed; a header alone is not enough)" \
    "$T/core/x/x.sh $T/core/x/x-one.sh $T/core/x/x-two.sh " "$(zb_test_engine_parts "$T" core/x/x.sh | tr '\n' ' ')"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
