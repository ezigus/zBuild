#!/usr/bin/env bash
# tests/unit/acceptance-one-reader-test.sh — design's acceptance block is read
# by the one reader of model-written text (#2647, ADR-072 §3, ADR-069).
#
# #1608 run 46149344347 and #2534 run 46122034172: design's prompt asks for a
# WIRING list on the lines under a bare `WIRING:`. The block's own line walker
# glued those paths onto the SPEC above, so its covers read `RQADR-2
# scripts/release.sh` and the trace check refused the design three times.
#
# [#2647/SPEC-1] a WIRING list, in any form, is WIRING and never the SPEC's
# [#2647/SPEC-2] covers are read as ids, wherever and however they are written
# [#2647/SPEC-3] parts are read with their formatting set aside
# [#2647/SPEC-4] a fence is a fence whatever trails it
# [#2647/SPEC-5] design's checks read the block the reader gives them
# [#2647/SPEC-6] design's prompt shows WIRING as a KEY: list
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
print_test_header "design's acceptance block is read by the one reader (#2647)"
setup_test_env "acceptance-one-reader"

D="$TEST_TEMP_DIR/design.md"
# _design <block lines...> — a design.md holding one acceptance block.
_design() { { printf '# Design\n\n```acceptance\n'; printf '%s\n' "$@"; printf '```\n'; } > "$D"; }
# _covers <id> — the SPEC's covers, as the checks read them.
_covers() { local b; b="$(extract_acceptance_block "$D" 2>/dev/null)"; _acceptance_spec_line "$b" "$1" >/dev/null 2>&1 || { printf 'NO-SPEC'; return; }; printf '%s' "$_ACC_SPEC_COVERS"; }
_parts() { local b; b="$(extract_acceptance_block "$D" 2>/dev/null)"; _acceptance_spec_line "$b" "$1" >/dev/null 2>&1; printf '%s' "${_ACC_SPEC_PARTS//$'\x1f'/ | }"; }
_wiring() { local w; w="$(acceptance_list_wiring "$D" 2>/dev/null)" || { printf 'NONE-FOUND'; return; }; printf '%s' "${w//$'\n'/ }"; }

print_test_section "a WIRING list is WIRING, never the SPEC's words"
_design 'DSX-1[doc]: the ADR names its tests covers: RQ-1' 'WIRING:' 'scripts/release.sh'
assert_eq "[#2647/SPEC-1] a path under a bare WIRING: is not one of the SPEC's covers" "RQ-1" "$(_covers DSX-1)"
assert_eq "[#2647/SPEC-1] ...it is the WIRING" "scripts/release.sh" "$(_wiring)"
_design 'DSX-1[code]: x covers: RQ-1' '  Given: a' '  When: b' '  Then: c' 'WIRING:' 'plugins/agent/build/plugin.sh' 'core/pipeline/runner.sh'
assert_eq "[#2647/SPEC-1] a SPEC with parts keeps its last part's words" "Given: a | When: b | Then: c" "$(_parts DSX-1)"
assert_eq "[#2647/SPEC-1] ...and both paths are the WIRING" "plugins/agent/build/plugin.sh core/pipeline/runner.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING:' '- scripts/a.sh' '- scripts/b.sh'
assert_eq "[#2647/SPEC-1] a bulleted WIRING list is read without its bullets" "scripts/a.sh scripts/b.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' '    WIRING:' '    plugins/a.sh'
assert_eq "[#2647/SPEC-1] an indented WIRING, as the prompt's example shows it, is read" "plugins/a.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: scripts/a.sh'
assert_eq "[#2647/SPEC-1] WIRING: <path> on one line" "scripts/a.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: none'
assert_eq "[#2647/SPEC-1] WIRING: none is none" "none" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING:' 'scripts/a.sh' '' 'Note: the runner calls it from main().'
assert_eq "[#2647/SPEC-1] a note after a blank line is not a WIRING path" "scripts/a.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1'
assert_eq "[#2647/SPEC-1] no WIRING line is no WIRING" "NONE-FOUND" "$(_wiring)"

print_test_section "covers are read as ids"
_design 'DSX-1[doc]: x covers: RQX-1, RQX-2.' 'WIRING: none'
assert_eq "[#2647/SPEC-2] commas and a full stop are not part of an id" "RQX-1 RQX-2" "$(_covers DSX-1)"
_design 'DSX-1[doc]: x covers: `RQX-1`' 'WIRING: none'
assert_eq "[#2647/SPEC-2] a backticked id is the id" "RQX-1" "$(_covers DSX-1)"
_design 'DSX-1[doc]: x (covers: RQX-1)' 'WIRING: none'
assert_eq "[#2647/SPEC-2] covers in parentheses" "RQX-1" "$(_covers DSX-1)"
_design 'DSX-1[doc]: x Covers: RQX-1' 'WIRING: none'
assert_eq "[#2647/SPEC-2] Covers: with a capital" "RQX-1" "$(_covers DSX-1)"
_design 'DSX-1[code]: x' '  Given: a' '  When: b' '  Then: c covers: RQX-1' 'WIRING: none'
assert_eq "[#2647/SPEC-2] covers on a part's line are the SPEC's" "RQX-1" "$(_covers DSX-1)"
assert_eq "[#2647/SPEC-2] ...and not the part's words" "Given: a | When: b | Then: c" "$(_parts DSX-1)"
_design 'DSX-1[code]: x' '  Given: a' '  When: b' '  Then: c' '  covers: RQX-1' 'WIRING: none'
assert_eq "[#2647/SPEC-2] covers on their own line after the parts are the SPEC's" "RQX-1" "$(_covers DSX-1)"
_design 'DSX-1[code]: x covers: RQX-1' 'DSX-2[code]: y covers: RQX-2' 'WIRING: none'
assert_eq "[#2647/SPEC-2] two SPECs on consecutive lines stay two" "RQX-1|RQX-2" "$(_covers DSX-1)|$(_covers DSX-2)"

print_test_section "parts are read with their formatting set aside"
_design 'DSX-1[code]: x covers: RQX-1' '  - **Given:** a' '  - **When:** b' '  - **Then:** c' 'WIRING: none'
assert_eq "[#2647/SPEC-3] bold, bulleted parts are parts" "Given: a | When: b | Then: c" "$(_parts DSX-1)"
_design '- **DSX-1[code]:** x covers: RQX-1' 'Given: a' 'When: b' 'Then: c' 'WIRING: none'
assert_eq "[#2647/SPEC-3] a bulleted, bold SPEC head is the SPEC" "RQX-1" "$(_covers DSX-1)"
assert_eq "[#2647/SPEC-3] ...with its unindented parts" "Given: a | When: b | Then: c" "$(_parts DSX-1)"

print_test_section "a fence is a fence"
{ printf '```acceptance \n'; printf 'DSX-1[doc]: x covers: RQX-1\n'; printf 'WIRING: none\n'; printf '``` \n'; printf '```steps\n- 1. a | areas: scripts/a.sh | serves: DSX-1\n```\n'; } > "$D"
assert_eq "[#2647/SPEC-4] fences with trailing spaces open and close the block" "RQX-1" "$(_covers DSX-1)"
printf '```acceptance\r\nDSX-1[doc]: x covers: RQX-1\r\nWIRING: none\r\n```\r\n' > "$D"
assert_eq "[#2647/SPEC-4] a CRLF design reads the same" "RQX-1|none" "$(_covers DSX-1)|$(_wiring)"

print_test_section "design's checks read the block the reader gives them"
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
_design 'DSX-1[code]: x covers: RQX-1' '  Given: a' '  When: b' '  Then: c' '  dsx-2[code]: bad id' 'WIRING: none'
_bads=(); _dck_bad_id_lines_v _bads "$D"
assert_eq "[#2647/SPEC-5] an indented bad id is found, not glued to the SPEC above" "dsx-2" "${_bads[*]:-}"
_ol=""; _design_one_line_specs_v _ol "$(printf '```acceptance\n%s\n%s\n%s\n%s\n%s\n%s\n```\n' 'DSX-1[code]: x' 'covers: RQX-1' 'Given: a' 'When: b' 'Then: c' 'WIRING: none')"
assert_eq "[#2647/SPEC-5] a SPEC whose words wrap, with unindented parts, is not called one line" "" "$_ol"
_ol=""; _design_one_line_specs_v _ol "$(printf '```acceptance\n%s\n%s\n%s\n%s\n```\n' 'DSX-1[code]: x covers: RQX-1' '  - When: b' '  - Then: c' 'WIRING: none')"
assert_eq "[#2647/SPEC-5] ...nor one with bulleted parts" "" "$_ol"
_ol=""; _design_one_line_specs_v _ol "$(printf '```acceptance\n%s\n%s\n```\n' 'DSX-1[code]: x covers: RQX-1' 'WIRING: none')"
assert_eq "[#2647/SPEC-5] a [code] SPEC with no parts is" "- DSX-1" "${_ol%$'\n'}"

print_test_section "design's prompt"
_pr="$(sed -n '/^WIRING: Which existing file/,/^- After the build/p' "$REPO_ROOT/plugins/agent/design/lib/run.sh")"
_bare=0; grep -qE '^[[:space:]]+(plugins|core|scripts)/[^[:space:]]+$' <<< "$_pr" && _bare=1
assert_eq "[#2647/SPEC-6] the WIRING example lists its paths as - items, as every KEY: list is written" "0" "$_bare"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
