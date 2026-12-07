#!/usr/bin/env bash
# tests/unit/acceptance-one-reader-test.sh — design's acceptance contract is read
# by the one reader of model-written text (#2647, ADR-072 §3, ADR-069; #2678:
# design's records, each value read with the marks a model writes set aside).
#
# #1608 run 46149344347 and #2534 run 46122034172: design's prompt asks for a
# WIRING list; the block's own line walker glued its paths onto the SPEC above,
# so its covers read `RQADR-2 scripts/release.sh` and the trace check refused
# the design three times. In the record form each is a field of its own, and
# a model still writes marks around what it lists.
#
# [#2647/SPEC-1] a WIRING list, in any form, is WIRING and never the SPEC's
# [#2647/SPEC-2] covers are read as ids, wherever and however they are written
# [#2647/SPEC-3] parts are read with their formatting set aside
# [#2647/SPEC-4] a fence is a fence whatever trails it (#2678: the record form
#                has no fences; the tag's CRLF case, a line end a model or a
#                copy may leave, is kept)
# [#2647/SPEC-5] design's checks read the records the reader gives them; the
#                shared reply reader of every other stage is unchanged
# [#2647/SPEC-6] design's prompt shows the wiring as a record whose files: line
#                lists its paths, and that example reads as its paths
# (The markdown block's own cases — fences, labels inside a SPEC, wrapped heads,
#  example lists inside a part — cannot be written in the record form.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "design's acceptance contract is read by the one reader (#2647)"
setup_test_env "acceptance-one-reader"
export ZBUILD_RUN_ID="acceptance-one-reader" ZBUILD_STAGE_TRY=1

# _d <records> — design's records, by design's own reply path; prints the file.
_d() { zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$1"; }
_spec() { printf 'DSONER: proposed — it reads\ntype: spec\ntag: code\nrequirements: %s\nparts: When: it runs\nparts: Then: it holds' "$1"; }
_wire() { printf '\n\nDSWIRE: proposed — the wiring\ntype: wiring\nfiles: %s' "$1"; }
_covers() { acceptance_spec_covers "$1" DSONER-1 | tr '\n' ' ' | sed 's/ $//'; }
_wiring() { acceptance_list_wiring "$1" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }

print_test_section "SPEC-1: the WIRING list"
D="$(_d "$(_spec RQONE-1)$(_wire scripts/release.sh)")"
assert_eq "[#2647/SPEC-1] a path in the WIRING is not one of the SPEC's covers" "RQONE-1" "$(_covers "$D")"
assert_eq "[#2647/SPEC-1] ...it is the WIRING" "scripts/release.sh" "$(_wiring "$D")"
D="$(_d "$(_spec RQONE-1)$(_wire '`scripts/a.sh`, - scripts/b.sh, **core/c.sh**')")"
assert_eq "[#2647/SPEC-1] items with marks, bullets or bold are each a path" "scripts/a.sh scripts/b.sh core/c.sh" "$(_wiring "$D")"
D="$(_d "$(_spec RQONE-1)$(_wire none)")"
assert_eq "[#2647/SPEC-1] WIRING: none is none" "none" "$(_wiring "$D")"
D="$(_d "$(_spec RQONE-1)")"
assert_eq "[#2647/SPEC-1] no WIRING line is no WIRING" "" "$(_wiring "$D")"
for _w1 in .. ../../etc/passwd /etc/hosts; do
    D="$(_d "$(_spec RQONE-1)$(_wire "$_w1")" 2>/dev/null)"
    if [[ -z "$D" ]]; then assert_pass "[#2647/SPEC-1] a WIRING path outside the repository is refused ($_w1)"
    else assert_eq "[#2647/SPEC-1] a WIRING path outside the repository is refused ($_w1)" "" "$(_wiring "$D")"; fi
done

print_test_section "SPEC-2: covers are ids"
D="$(_d "$(_spec '`RQONE-1`')")"
assert_eq "[#2647/SPEC-2] a backticked id is the id" "RQONE-1" "$(_covers "$D")"
D="$(_d "$(_spec 'RQONE-1, RQONE-2.')")"
assert_eq "[#2647/SPEC-2] commas and a full stop are not part of an id" "RQONE-1 RQONE-2" "$(_covers "$D")"
D="$(_d "$(_spec '**RQONE-3**')")"
assert_eq "[#2647/SPEC-2] a bold id is the id" "RQONE-3" "$(_covers "$D")"

print_test_section "SPEC-3: parts, their formatting aside"
D="$(_d $'DSONER: proposed — it reads\ntype: spec\ntag: code\nrequirements: RQONE-1\nparts: **Given:** a run\nparts: - When: it starts\nparts: * **Then:** it holds')"
_p=(); acceptance_spec_parts_v _p "$D" DSONER-1
assert_eq "[#2647/SPEC-3] bold, bulleted parts are parts" "Given 1|a run;When|it starts;Then 1|it holds" \
    "$(printf '%s;' "${_p[@]}" | tr '\t' '|' | sed 's/;$//')"

print_test_section "SPEC-4: CRLF line ends"
D="$(_d "$(_spec 'RQONE-1, RQONE-2' | sed 's/$/\r/')")"
assert_eq "[#2647/SPEC-4] a CRLF design reads the same" "RQONE-1 RQONE-2" "$(_covers "$D")"
_p=(); acceptance_spec_parts_v _p "$D" DSONER-1
assert_eq "[#2647/SPEC-4] ...its parts too" "When|it runs;Then 1|it holds" "$(printf '%s;' "${_p[@]}" | tr '\t' '|' | sed 's/;$//')"

print_test_section "SPEC-5: design's checks read what the reader gives them"
R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/scripts"; git -C "$R" init -q; printf 'x\n' > "$R/scripts/a.sh"
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req" '{"requirements":[{"id":"RQONE-1","text":"it reads"},{"id":"RQONE-2","text":"it holds"}]}')"
D="$(_d "$(_spec '`RQONE-1`, RQONE-2.')$(_wire '- `scripts/a.sh`')")"
_design_checks "$D" "$R" "$RF" >/dev/null 2>&1
_v="$(printf '%s\n' "${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}")"
if grep -qE 'SPEC_COVERS_UNKNOWN|SPEC_COVERS_NOTHING|WIRING_MISSING' <<< "$_v"; then
    assert_fail "[#2647/SPEC-5] marked covers and a marked WIRING item are read as the checks need them" "$_v"
else assert_pass "[#2647/SPEC-5] marked covers and a marked WIRING item are read as the checks need them"; fi
# shellcheck source=../../scripts/lib/reply-units.sh
source "$REPO_ROOT/scripts/lib/reply-units.sh"
_r=""; zb_reply_join_v _r $'UNMET: DSX-1\nwhy: the test checks the file, but the SPEC says\nThen: state.json holds the cycle\nquote: tests/unit/x-test.sh | assert_contains x\naccepted if: an assertion reads it'
assert_contains "[#2647/SPEC-5] a check's why: that wraps onto a Then: line keeps its quote" "$_r" "UNMET: DSX-1 | WHY: the test checks the file, but the SPEC says Then: state.json holds the cycle"
assert_contains "[#2647/SPEC-5] ...on the finding's own line" "${_r%%$'\n'*}" "| QUOTE: tests/unit/x-test.sh"
_r=""; zb_reply_join_v _r $'REQUIREMENT: RQX-1 the guard holds for\nissue-2647: and the next one'
assert_eq "[#2647/SPEC-5] a reply line that starts like a lowercase id still joins" "REQUIREMENT: RQX-1 the guard holds for issue-2647: and the next one" "$_r"

print_test_section "SPEC-6: design's prompt"
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
_pt="$(set +u; reply_copy="$TEST_TEMP_DIR/design-reply.txt" _design_prompt_text 2>/dev/null)"   # the prompt design sends
assert_contains "[#2647/SPEC-6] the wiring is a record of its own, its files on one files: line" "$_pt" $'type: wiring\nfiles: <the existing files whose code calls the new behaviour, comma separated>'
D="$(_d "$(_spec RQONE-1)$(_wire 'plugins/agent/build/plugin.sh, core/pipeline/runner.sh')")"
assert_eq "[#2647/SPEC-6] written as the prompt shows it, it reads as its paths" "plugins/agent/build/plugin.sh core/pipeline/runner.sh" "$(_wiring "$D")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
