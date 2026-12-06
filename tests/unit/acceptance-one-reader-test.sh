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
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"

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

_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: ../../etc/passwd' '/etc/hosts'
assert_eq "[#2647/SPEC-1] a WIRING list whose every path is refused is still a WIRING list" "" "$(_wiring)"

print_test_section "only a SPEC, WIRING, TESTFILES or REMOVED ends a SPEC"
_design 'DSX-1[code]: the status lists each stage covers: RQX-1' '  When: the operator runs zbuild status' '  Then: the output lists:' '    - the stage name' '    - its state' '  And: the exit code is 0' 'WIRING: none'
assert_eq "[#2647/SPEC-3] a list under a part is that part's, and the parts after it stay the SPEC's" \
    "When: the operator runs zbuild status | Then: the output lists: - the stage name - its state | And: the exit code is 0" "$(_parts DSX-1)"
_design 'DSX-1[code]: the release script tags covers: RQX-1' 'NOTE: see the ADR' '  When: release runs' '  Then: a tag exists' 'WIRING: none'
assert_eq "[#2647/SPEC-3] a label line inside a SPEC does not end it" "When: release runs | Then: a tag exists" "$(_parts DSX-1)"

print_test_section "lines inside a SPEC that look like heads are its words"
_design 'DSX-1[code]: the comment names the issue covers: RQX-1' '  Given: a run' '  When: it posts' '  Then: the comment starts with' '    issue-2647: and the run id' '  And: nothing else' 'WIRING: none'
assert_eq "[#2647/SPEC-3] a wrapped line that starts like a lowercase id is the part's words" \
    "Given: a run | When: it posts | Then: the comment starts with issue-2647: and the run id | And: nothing else" "$(_parts DSX-1)"
_bads=(); _dck_bad_id_lines_v _bads "$D" 2>/dev/null || true
assert_eq "[#2647/SPEC-3] ...and is no bad id" "" "${_bads[*]:-}"
_design 'DSX-1[code]: the trace check names each requirement covers: RQ-1' '  Given: a design' '  Then: the report lists:' '    - RQX-1: covered' '    - RQX-2: not covered' '  And: exit 1' 'WIRING: none'
assert_eq "[#2647/SPEC-3] a bulleted item under a part that starts with an id is the part's words" \
    "Given: a design | Then: the report lists: - RQX-1: covered - RQX-2: not covered | And: exit 1" "$(_parts DSX-1)"
_design 'DSX-1[code]: x covers: RQ-1' '  When: it fails' '  Then: stderr says' '    ERROR: no such file' '    and it exits 1' 'WIRING: none'
assert_eq "[#2647/SPEC-3] a capitals label line inside a part keeps its words and the words after it" \
    "When: it fails | Then: stderr says ERROR: no such file and it exits 1" "$(_parts DSX-1)"
_design 'DSX-1[Code]: x covers: RQ-1' '  When: a' '  Then: b' 'WIRING: none'
_bads=(); _dck_bad_id_lines_v _bads "$D" 2>/dev/null || true
assert_eq "[#2647/SPEC-3] a good id with a wrongly cased tag is not a bad id" "" "${_bads[*]:-}"
assert_eq "[#2647/SPEC-3] ...it keeps its parts, for the tag check to name" "When: a | Then: b" "$(_parts DSX-1)"

print_test_section "a WIRING list is the paths it lists"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: scripts/release.sh' 'the release command calls the new helper'
assert_eq "[#2647/SPEC-1] a line of words after a WIRING path is not paths" "scripts/release.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: scripts/a.sh (the runner calls it)'
assert_eq "[#2647/SPEC-1] a description after an inline path is not paths" "scripts/a.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: none (nothing calls it yet)'
assert_eq "[#2647/SPEC-1] WIRING: none with a reason is none" "none" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING:' '' 'scripts/release.sh'
assert_eq "[#2647/SPEC-1] a blank line between WIRING: and its path keeps the path" "scripts/release.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING:' '- `scripts/a.sh`,' '' '- **scripts/b.sh**'
assert_eq "[#2647/SPEC-1] items with marks, a comma or a blank line between them are each a path" "scripts/a.sh scripts/b.sh" "$(_wiring)"

print_test_section "a WIRING or TESTFILES line inside a part is the part's words"
_design 'DSX-1[code]: a covers: RQ-1' '  Given: a design whose block has a list:' '    - `TESTFILES:` and its lines' '  When: b' '  Then: c' 'DSX-2[code]: d covers: RQ-2' '  When: e' '  Then: f' 'WIRING: scripts/a.sh'
assert_eq "[#2647/SPEC-1] a TESTFILES: item in a part hides no SPEC after it" "RQ-2" "$(_covers DSX-2)"
assert_eq "[#2647/SPEC-1] ...and the part keeps its words and the parts after it" "Given: a design whose block has a list: - \`TESTFILES:\` and its lines | When: b | Then: c" "$(_parts DSX-1)"
_design 'DSX-1[code]: a covers: RQ-1' '  When: b' '  Then: c' 'TESTFILES: none' 'DSX-2[code]: d covers: RQ-2' '  When: e' '  Then: f' 'WIRING: none'
assert_eq "[#2647/SPEC-1] a TESTFILES: line with words on it is no old TESTFILES list" "RQ-2" "$(_covers DSX-2)"
_design 'DSX-1[code]: a covers: RQ-1' '  Given: the prompt shows' '    WIRING:' '    - plugins/agent/build/plugin.sh' '  When: b' '  Then: c' 'WIRING: scripts/a.sh'
assert_eq "[#2647/SPEC-1] an example WIRING list inside a part is not the WIRING" "scripts/a.sh" "$(_wiring)"
assert_eq "[#2647/SPEC-1] ...and the SPEC keeps its parts" "RQ-1|Given: the prompt shows WIRING: - plugins/agent/build/plugin.sh | When: b | Then: c" "$(_covers DSX-1)|$(_parts DSX-1)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: the build plugin (plugins/agent/build/plugin.sh)'
assert_eq "[#2647/SPEC-1] a WIRING entry of words with no path is passed on whole, for design's check to refuse" "the build plugin (plugins/agent/build/plugin.sh)" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING:' '- Makefile, which runs it'
assert_eq "[#2647/SPEC-1] ...as is a list's first item of words" "Makefile, which runs it" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: ..'
assert_eq "[#2647/SPEC-1] WIRING: .. is refused, not read as ." "" "$(_wiring)"

print_test_section "round three: covers after a part, a wrapped WIRING item, a bad head's parts"
_design 'DSX-1[code]: words' '  When: x' '  Then: the summary covers: every stage' '  covers: RQ-4' 'WIRING: none'
assert_eq "[#2647/SPEC-2] a covers: line after a part that says covers is the SPEC's" "RQ-4" "$(_covers DSX-1)"
assert_eq "[#2647/SPEC-2] ...and the part keeps its words" "When: x | Then: the summary covers: every stage" "$(_parts DSX-1)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING:' '- core/x.sh — calls the' '  reader'
assert_eq "[#2647/SPEC-1] a WIRING item that wraps is one item, one path" "core/x.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'WIRING: core/pipeline/runner.sh, which calls' '  acceptance_units_v'
assert_eq "[#2647/SPEC-1] ...as is an inline one" "core/pipeline/runner.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQ-1' 'zb-3[code]: bad id' '  When: x' 'WIRING: none'
_b="$(extract_acceptance_block "$D")"
_orph=0; grep -q '^When: x' <<< "$_b" && _orph=1
assert_eq "[#2647/SPEC-5] a bad head's parts are its own, not parts with no SPEC" "0" "$_orph"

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

_design 'DSX-1[doc]: the tool discovers: new files covers: RQX-1' 'WIRING: none'
assert_eq "[#2647/SPEC-2] covers: is a word of its own, never the end of one (discovers:)" "RQX-1" "$(_covers DSX-1)"
_b="$(extract_acceptance_block "$D")"; _acceptance_spec_line "$_b" DSX-1
assert_eq "[#2647/SPEC-2] ...and the SPEC's words are kept whole" "the tool discovers: new files" "$_ACC_SPEC_TEXT"
_design 'DSX-1[code]: ok evidence: the file scripts/a.sh contains foo covers: RQX-1' '  When: a' '  Then: b' 'WIRING: none'
_b="$(extract_acceptance_block "$D")"; _acceptance_spec_line "$_b" DSX-1
assert_eq "[#2647/SPEC-2] evidence: on a SPEC that is not [done] stays in its words, for the contents check" \
    "ok evidence: the file scripts/a.sh contains foo" "$_ACC_SPEC_TEXT"

_design 'DSX-1[code]: x covers: RQX-1' '  When: it runs' '  Then: the report covers: every stage' 'WIRING: none'
assert_eq "[#2647/SPEC-2] covers: in a part's own words, not followed by ids, is the part's words" "RQX-1" "$(_covers DSX-1)"
assert_eq "[#2647/SPEC-2] ...and the part keeps them" "When: it runs | Then: the report covers: every stage" "$(_parts DSX-1)"
_design 'DSX-1[doc]: prints X (covers: RQ-1), and exits 0' 'WIRING: none'
assert_eq "[#2647/SPEC-2] (covers: …) ends at its bracket" "RQ-1" "$(_covers DSX-1)"
_b="$(extract_acceptance_block "$D")"; _acceptance_spec_line "$_b" DSX-1
assert_eq "[#2647/SPEC-2] ...and the words after it stay the SPEC's" "prints X, and exits 0" "$_ACC_SPEC_TEXT"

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
printf '```acceptance\nDSX-1[doc]: x covers: RQX-1\nWIRING: none\n``` \r\nDSX-9[doc]: after the block covers: RQX-9\n' > "$D"
assert_eq "[#2647/SPEC-4] a closing fence with a trailing space and CR ends the block" "NO-SPEC" "$(_covers DSX-9)"

printf '# Design\n\n  ```acceptance\nDSX-1[doc]: x covers: RQX-1\nWIRING: none\n  ```\n' > "$D"
assert_eq "[#2647/SPEC-4] an indented fence is not a fence, as every later reader of the contract requires" "NO-SPEC" "$(_covers DSX-1)"

print_test_section "the shared reader of every other stage is unchanged"
# shellcheck source=../../scripts/lib/reply-units.sh
source "$REPO_ROOT/scripts/lib/reply-units.sh"
_r=""; zb_reply_join_v _r $'UNMET: DSX-1\nwhy: the test checks the file, but the SPEC says\nThen: state.json holds the cycle\nquote: tests/unit/x-test.sh | assert_contains x\naccepted if: an assertion reads it'
assert_contains "[#2647/SPEC-5] a check's why: that wraps onto a Then: line keeps its quote" "$_r" "UNMET: DSX-1 | WHY: the test checks the file, but the SPEC says Then: state.json holds the cycle"
assert_contains "[#2647/SPEC-5] ...on the finding's own line" "${_r%%$'\n'*}" "| QUOTE: tests/unit/x-test.sh"
_r=""; zb_reply_join_v _r $'REQUIREMENT: RQX-1 the guard holds for\nissue-2647: and the next one'
assert_eq "[#2647/SPEC-5] a reply line that starts like a lowercase id still joins" "REQUIREMENT: RQX-1 the guard holds for issue-2647: and the next one" "$_r"

print_test_section "design's checks read the block the reader gives them"
_design 'DSX-1[code]: x covers: RQX-1' '  Given: a' '  When: b' '  Then: c' '  dsx-2[code]: bad id' 'WIRING: none'
_bads=(); _dck_bad_id_lines_v _bads "$D"
assert_eq "[#2647/SPEC-5] an indented bad id is found, not glued to the SPEC above" "dsx-2" "${_bads[*]:-}"
printf '```acceptance\nDSX-1[doc]: x covers: RQX-1\nWIRING: none\n' > "$D"; printf '\0' >> "$D"; printf 'dsx-2[code]: hidden\n```\n' >> "$D"
_bads=(); _dck_bad_id_lines_v _bads "$D" 2>/dev/null
assert_eq "[#2647/SPEC-5] a NUL byte hides nothing after it" "dsx-2" "${_bads[*]:-}"
_ol=""; _design_one_line_specs_v _ol "$(printf '```acceptance\n%s\n%s\n%s\n%s\n%s\n%s\n```\n' 'DSX-1[code]: x' 'covers: RQX-1' 'Given: a' 'When: b' 'Then: c' 'WIRING: none')"
assert_eq "[#2647/SPEC-5] a SPEC whose words wrap, with unindented parts, is not called one line" "" "$_ol"
_ol=""; _design_one_line_specs_v _ol "$(printf '```acceptance\n%s\n%s\n%s\n%s\n```\n' 'DSX-1[code]: x covers: RQX-1' '  - When: b' '  - Then: c' 'WIRING: none')"
assert_eq "[#2647/SPEC-5] ...nor one with bulleted parts" "" "$_ol"
_ol=""; _design_one_line_specs_v _ol "$(printf '```acceptance\n%s\n%s\n```\n' 'DSX-1[code]: x covers: RQX-1' 'WIRING: none')"
assert_eq "[#2647/SPEC-5] a [code] SPEC with no parts is" "- DSX-1" "${_ol%$'\n'}"

print_test_section "design's prompt"
_pr="$(sed -n '/^WIRING: Which existing file/,/^- After the build/p' "$REPO_ROOT/plugins/agent/design/lib/prompt-text.sh")"
_bare=0; grep -qE '^[[:space:]]+(plugins|core|scripts)/[^[:space:]]+$' <<< "$_pr" && _bare=1
assert_eq "[#2647/SPEC-6] the WIRING example lists its paths as - items, as every KEY: list is written" "0" "$_bare"
# The prompt's own examples, written into a design, read as the WIRING they show.
_one="$(grep -E '^[[:space:]]+WIRING: [^[:space:]]' <<< "$_pr")"
_list="$(sed -n '/^[[:space:]]*WIRING:[[:space:]]*$/,/^- /p' <<< "$_pr" | grep -E '^[[:space:]]+(WIRING:|- )')"
_design 'DSX-1[doc]: x covers: RQX-1' "$_one"
assert_eq "[#2647/SPEC-6] the prompt's one-line WIRING example reads as its path" "plugins/agent/build/plugin.sh" "$(_wiring)"
_design 'DSX-1[doc]: x covers: RQX-1' "$_list"
assert_eq "[#2647/SPEC-6] ...and its list example as its two paths" "plugins/agent/build/plugin.sh core/pipeline/runner.sh" "$(_wiring)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
