#!/usr/bin/env bash
# tests/unit/test-author-test.sh — assertions are authored from the SPEC, by a
# stage that cannot see the implementation (#2022).
#
# Build authoring both the code and the assertion is correlated error: the two
# agree by construction, so no check comparing them can catch a misreading. Two
# runs shipped exactly that (ADR-069:512; #1978). This stage takes assertion
# authorship back, and its ISOLATION is the mechanism — an author that can read
# the implementation would just describe it, which is the defect wearing a
# different hat.
#
#   SPEC-1 [change]: the prompt carries the SPEC's requirement TEXT, not just
#                    its id — the #1978 defect was the text sitting 130 lines
#                    away while the instruction named only the id
#   SPEC-2 [guard] : the prompt carries NO implementation — not the diff, not
#                    the build summary. Isolation is the whole mechanism
#   SPEC-3 [change]: a completed authoring pass records the assertion digests,
#                    so assertion-integrity has a baseline to compare against
#   SPEC-4 [guard] : result contract — output: 1 on the result, rc binary
#   SPEC-5 [change]: a router failure maps to a DISPOSITION (ADR-054 §5), not to
#                    a cheerful verdict — the stage did not do its job
#   SPEC-7 [change]: same budget as build, and blocking (#2188)
#   SPEC-10..12 [change]: the author commits its testfiles — also partial work
#                    from a timed-out call — and continues earlier work (#2188)
#   SPEC-13 [change]: the prompt has the author write one testfile at a time —
#                    finish and save each before starting the next. Run
#                    36202825273 (#1849): both attempts spent their whole 15
#                    minutes planning all 23 SPECs, wrote nothing, and a
#                    timeout left the next attempt nothing to continue
#   T1/T2 (#2304, ADR-069 §4; #2517): a [done] requirement gets a test too (and an
#                    all-done design still calls the model); a [no-code] one need not
#                    fail before the change
#   SPEC-14 [change]: the result reports the testfiles as they stand after the
#                    call (path → content hash), so an attempt that wrote
#                    changes the stage's artifact and the engine's progress
#                    check sees it; an attempt that wrote nothing does not
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "test-author: assertions from the SPEC, blind to the code (#2022)"
setup_test_env "test-author"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh" 2>/dev/null || true

_TA_PROMPT="$TEST_TEMP_DIR/prompt.txt"
_TA_RC=0

# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test-author
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-test-author}" ZBUILD_STAGE_TRY=1

# The stubs come AFTER the source, the convention every other agent-plugin unit
# test follows (build-acceptance-charter-test.sh:33-37). The plugin sources
# core/router/route.sh (#2060), which defines the real route_to_model and
# resolve_tier — a stub declared first would simply be overwritten.
#
# This file remains blind by construction to whether the plugin has a router at
# all: it prepares one either way. tests/integration/test-author-router-dispatch-test.sh
# is the test that can see that, and it dispatches in a fresh process for exactly
# this reason.
# #2370: test-author then checks its assertions with a second model call. The
# fake model answers that check as a model would — every part of every SPEC is
# met (#2467) — so these tests of the authoring keep seeing only the authoring prompt.
_ta_judge() { zb_test_check_ok "$1"; }
route_to_model() { _ta_judge "$2" && return 0; printf '%s' "$2" > "$_TA_PROMPT"; printf 'authored\n'; return $_TA_RC; }
resolve_tier() { printf 'T2'; }
# #2225: test-author calls the model through route_to_model_loop now. These
# tests' requirements are unchanged, so the loop is stubbed to hand its prompt
# to whichever route_to_model stub a section defines, and to end the way the
# real loop would: done on rc=0, otherwise with the router's reason.
route_to_model_loop() {
    local _p; _p="$(cat "$2")"
    local _rc=0; route_to_model "$1" "$_p" >/dev/null || _rc=$?
    zb_test_author_holds "$_p"
    case "$_rc" in
        0)   _ROUTE_LOOP_TERMINATED_REASON="done_sentinel" ;;
        124) _ROUTE_LOOP_TERMINATED_REASON="router_timeout" ;;
        *)   _ROUTE_LOOP_TERMINATED_REASON="error" ;;
    esac
    return "$_rc"
}

_setup() {
    _S="$TEST_TEMP_DIR/$1"; _A="$_S/artifacts"; _R="$_S/repo"
    mkdir -p "$_A" "$_R/tests"
    export ZBUILD_REPO_ROOT="$_R" ZBUILD_ARTIFACT_DIR="$_A"
    # Every SPEC but the doc one has a labelled test, as the test stage's check requires.
    printf '%s\n' 'assert_eq "[DSSPEC-1] placeholder" "1" "$got"' 'assert_eq "[DSSPEC-2] top-level keys" "1" "$k"' \
        'assert_eq "[DSSPEC-3] schema_version" "1" "$v"' > "$_R/tests/acc-test.sh"
    ( cd "$_R" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
        && git add -A && git commit -q -m seed ) >/dev/null 2>&1
    # Design's records (#2678), by design's own reply path.
    zb_test_design "$_A" $'DSSPEC: proposed — plugin-specific fields live under data:{} not at the top level\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: a plugin writes its result\nparts: Then: its fields are under data\n\nDSSPEC: proposed — the top-level result keys are unchanged\ntype: spec\ntag: no-code\nrequirements: RQSPEC-1\n\nDSSPEC: proposed — results already carry a schema_version\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: tests/acc-test.sh | assert_eq\nparts: When: a result is written\nparts: Then: it carries a schema_version\n\nDSSPEC: proposed — the result doc says where plugin fields go\ntype: spec\ntag: doc\nrequirements: RQSPEC-1\n\nDSWIRE: proposed — scripts/thing.sh\ntype: wiring\nfiles: scripts/thing.sh' > /dev/null
    printf '{}' > "$_S/pipeline-state.json"
    zb_test_dispatch test-author "$_S" design   # its inputs and blocks: design's output
    # The implementation, sitting right beside the design where a careless
    # prompt builder would sweep it in.
    printf 'diff --git a/x b/x\n+exit_code at top level\n' > "$_A/diff.patch"
    printf '{"verdict":"pass","files_changed_count":3}' > "$_A/build-output.json"
    printf '{}' > "$_S/pipeline-state.json"
}
_res() { jq -r "$1" "$_A/test-author-output.json" 2>/dev/null || echo MISSING; }

# ─── Happy path ─────────────────────────────────────────────────────────────
_setup ok
_TA_RC=0
set +e; test_author_run "test-author" "$_S/pipeline-state.json"; _rc=$?; set -e
_P="$(cat "$_TA_PROMPT" 2>/dev/null || true)"
# #2269: test-author is told what each tag demands, in before-and-after words —
# it is the stage first asked to fix a wrong one.
assert_contains "[TA-P1] a [change] requirement says its test must fail before and pass after" \
    "$_P" "must FAIL on the code as it was before this change, and pass after"
# #2304 (ADR-069 §4): a [no-code] requirement's test need not fail first.
# #2517: a [done] requirement gets a test too, which passes on the old code (ADR-069 §4).
assert_contains "[T1] a [no-code] requirement says its test must pass after and need not fail before" \
    "$_P" "its test must pass after this change; it need not fail before"
assert_eq "[T1] a [done] requirement is in the prompt, its record under Records (#2517)" "1" \
    "$(grep -c '^- DSSPEC-3[^:]*: results already carry a schema_version; type: spec; tag: done' <<< "$_P" || true)"
assert_contains "[T1] ...its test passes on the code from before the change, and after" "$_P" \
    "the code from before this change already does this: its test must pass on that code, and after this change"
# #2525 (ADR-069 §4): a [doc] requirement has no test, so it is not asked for:
# no tag line tells a doc what its test must do.
assert_contains "[T1] a [doc] requirement is not asked for a test: its tag says it has none" "$_P" "- doc: it has no test: write none for it."
assert_eq "[T1] only the [done] requirement is told its test passes before and after" "1" \
    "$(grep -c 'its test must pass on that code, and after this change' <<< "$_P" || true)"

assert_contains "[SPEC-1][change] the prompt carries the SPEC's requirement TEXT" \
    "$_P" "fields live under data:{} not at the top level"
assert_eq "[SPEC-2][guard] the prompt carries NO diff" \
    "0" "$(grep -c 'diff --git' <<< "$_P" || true)"
assert_eq "[SPEC-2][guard] nor the build summary" \
    "0" "$(grep -c 'files_changed_count' <<< "$_P" || true)"
assert_file_exists "[SPEC-3][change] a completed pass records the assertion digests" \
    "$_A/assertion-digests.txt"
assert_eq "[SPEC-4][guard] the result declares output version 1 (#2366, #2754)" "1" "$(_res '.output')"
assert_eq "[SPEC-4][guard] one outcome: no verdict or disposition field (#2366)" "false" "$(_res 'has("verdict") or has("disposition")')"
assert_eq "[SPEC-4][guard] rc is binary — a good pass is 0" "0" "$_rc"
assert_eq "[SPEC-4][guard] a completed pass is outcome=pass" \
    "pass" "$(_res '.outcome')"

# ─── T2 (#2517): every requirement already done → the model still writes their tests ─
_setup alldone
rm -f "$_A/design-output.json"
zb_test_design "$_A" $'DSSPEC: proposed — results already carry a schema_version\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: tests/acc-test.sh | assert_eq\nparts: When: a result is written\nparts: Then: it carries a schema_version\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null
rm -f "$_TA_PROMPT" "$_A/build-output.json"; zb_test_dispatch test-author "$_S" design   # (no decoy here: a hand-made build output is no records file)
set +e; test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1; _rc_ad=$?; set -e
assert_eq "[T2] a design whose requirements are all done still calls the model" "present" \
    "$([[ -s "$_TA_PROMPT" ]] && echo present || echo absent)"
assert_contains "[T2] ...asking for the done requirement's test" "$(grep -o 'DSSPEC-1[^:]*: [^;]*; type: spec; tag: done' "$_TA_PROMPT" 2>/dev/null)" "DSSPEC-1"
assert_eq "[T2] ...and the stage passes" "0" "$_rc_ad"

# ─── Router failure ─────────────────────────────────────────────────────────
_setup timeout
_TA_RC=124
set +e; test_author_run "test-author" "$_S/pipeline-state.json"; _rc2=$?; set -e
assert_eq "[SPEC-5][change] a router timeout is NOT reported as a clean authoring pass" \
    "1" "$(_o="$(_res '.outcome // ""')"; [[ -n "$_o" && "$_o" != "pass" && "$_o" != "fail" ]] && echo 1 || echo 0)"
assert_eq "[SPEC-5][change] and its outcome says how the stage stopped" \
    "timed_out" "$(_res '.outcome')"
assert_eq "[SPEC-4][guard] rc stays binary on failure" \
    "1" "$([[ "$_rc2" == "0" || "$_rc2" == "1" ]] && echo 1 || echo 0)"
# #2640: a cut-off try that wrote nothing says so. On #2534 the row and the
# next round's prompt said "what it wrote is kept" after a try that wrote nothing.
_ta_sum() { cat "$_A/test-author-summary.md" 2>/dev/null; }
assert_contains "[#2640/SPEC-2] a cut-off try that wrote nothing says so, on its row" "$(_ta_sum)" "it wrote nothing"
_ta_kept=no; [[ "$(_ta_sum)" == *"kept"* ]] && _ta_kept=yes
assert_eq "[#2640/SPEC-2] ...and does not say anything was kept" "no" "$_ta_kept"

# ─── SPEC-6/7 (#2170): the author knows its budget, and the budget fits the job ─
# #1841: test-author ran under the engine default of 25 tool-call turns (plan and
# impact get 45; design and build are unbounded) with no budget block in its
# prompt, and hit "Reached max turns (25)" on every call.
print_test_section "SPEC-6: the prompt carries the ADR-021 TURN BUDGET block from the enforcing value"
_setup s6
_TA_RC=0
_route_resolve_max_turns() { printf '45'; }
_route_resolve_timeout() { printf '600'; }
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
# ADR-067 §2: the budget is the engine's, stated in Rules for this stage from
# the same resolvers (stage-prompt-contract-test R3); the prompt carries it.
assert_eq "[SPEC-6][change] the prompt carries the engine's rules, where the budget is stated" "1" \
    "$(grep -cxF '## Rules for this stage' "$_TA_PROMPT" || true)"
unset -f _route_resolve_max_turns _route_resolve_timeout
print_test_section "SPEC-7: simple.yaml gives test-author the same budget as build (#2188)"
_tpl="$REPO_ROOT/config/templates/simple.yaml"
_ta_field() { awk -v k="$1" '/^test-author:/{f=1;next} /^[a-z]/{f=0} f && $1==k":"{print $2}' "$_tpl"; }
_b_field()  { awk -v k="$1" '/^build:/{f=1;next} /^[a-z]/{f=0} f && $1==k":"{print $2}' "$_tpl"; }
# router.timeout_s only (4-space indent): the stage-level timeout_s is the
# whole-stage limit, which differs by design (ADR-021, amended 2026-10-15).
_ta_rt() { awk '/^test-author:/{f=1;next} /^[a-z]/{f=0} f && /^    timeout_s:/{print $2}' "$_tpl"; }
_b_rt()  { awk '/^build:/{f=1;next} /^[a-z]/{f=0} f && /^    timeout_s:/{print $2}' "$_tpl"; }
assert_eq "[SPEC-7][change] test-author.router.timeout_s equals build's" "$(_b_rt)" "$(_ta_rt)"
assert_eq "[SPEC-7][change] test-author.router.max_turns equals build's" "$(_b_field max_turns)" "$(_ta_field max_turns)"
# #2491 (ADR-027): it no longer stops the run — out of tries, the round goes on
# with the tests as they are and the next round starts from design.
assert_eq "[SPEC-7][change] test-author is not blocking" "" "$(_ta_field blocking)"
assert_eq "[SPEC-7][change] …and the engine loads it as not blocking" "" \
    "$(bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/core/pipeline/template.sh"; load_template "$2" >/dev/null 2>&1; printf "%s" "${_TPL_STAGE_BLOCKING_test_author:-}"' _ "$REPO_ROOT" "$_tpl")"

# ─── SPEC-8/9 (#2174): the author owns every [SPEC-n] tag in the files it writes ─
# #1841: security-lens-test.sh carried [SPEC-5]/[SPEC-6] labels from an older
# contract; the gate greps by tag, matched those, and called the new SPEC-5/6
# tautologies. A tag whose number is not in THIS contract is stale by
# definition: the assertion stays, the tag goes.
print_test_section "SPEC-8: the prompt tells the author stale tags are dropped"
_setup s8
_TA_RC=0
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_contains "[SPEC-8][change] the prompt says a [SPEC-n] tag not in this contract is dropped (assertion kept)" \
    "$(cat "$_TA_PROMPT")" "not in this contract"
print_test_section "SPEC-9: stale tags are stripped mechanically after authoring"
_setup s9
git -C "$_R" checkout -qb work   # #2520: a stale tag is stripped only on a line the branch added
printf '%s\n' 'assert_eq "[DSSPEC-1] placeholder" "1" "$got"' 'assert_eq "[DSSPEC-5] old contract: ANSI bytes stripped" "x" "$y"' 'assert_eq "[DSSPEC-12] old contract too" "a" "$b"' > "$_R/tests/acc-test.sh"
_TA_RC=0
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[SPEC-9][change] a tag whose number is not in the contract is removed" "0" "$(grep -c '\[DSSPEC-5\]\|\[DSSPEC-12\]' "$_R/tests/acc-test.sh" || true)"
assert_contains "[SPEC-9][change] …the assertion itself stays" "$(cat "$_R/tests/acc-test.sh")" 'old contract: ANSI bytes stripped'
assert_contains "[SPEC-9][guard] a tag in the contract is kept" "$(cat "$_R/tests/acc-test.sh")" '[DSSPEC-1] placeholder'
assert_eq "[SPEC-9][change] the strip is recorded as an event" "1" "$(grep -c '"test_author.stale_tags_dropped"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)"


# ─── SPEC-10..12 (#2188): the author's work survives an attempt ──────────────
# #1849 run 35949629759: test-author timed out twice mid-write, wrote nothing
# durable, and each attempt started from nothing.
print_test_section "SPEC-10: authored testfiles are committed"
_setup s10
_TA_RC=0
route_to_model() { _ta_judge "$2" && return 0; printf '%s' "$2" > "$_TA_PROMPT"; printf 'assert_eq "[SPEC-1] data lives under data" "1" "$n"\n' >> "$ZBUILD_REPO_ROOT/tests/acc-test.sh"; return $_TA_RC; }
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[SPEC-10][change] the authored testfile is committed" "" "$(git -C "$_R" status --porcelain -- tests/acc-test.sh 2>/dev/null)"
assert_eq "[SPEC-10][change] …in a commit that says who wrote it, in its trailer as build's do (#2868: the subject names no stage)" "test-author" \
    "$(git -C "$_R" log -1 --format='%(trailers:key=Zbuild-Stage,valueonly)' 2>/dev/null | tr -d '\n')"

print_test_section "SPEC-11: a call that timed out mid-write still keeps what it wrote"
_setup s11
_TA_RC=124
# Its own stub: the call writes part of the testfile, then times out.
route_to_model() { _ta_judge "$2" && return 0; printf '%s' "$2" > "$_TA_PROMPT"; printf 'assert_eq "[SPEC-1] partial" "1" "$n"\n' >> "$ZBUILD_REPO_ROOT/tests/acc-test.sh"; return 124; }
if [[ -z "$(git -C "$_R" status --porcelain -- tests/acc-test.sh 2>/dev/null)" ]]; then assert_pass "[SPEC-11][guard] the fixture starts clean"; fi
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[SPEC-11][change] the partial testfile is committed for the next attempt" "" "$(git -C "$_R" status --porcelain -- tests/acc-test.sh 2>/dev/null)"
assert_eq "[SPEC-11][guard] …and the result still says the call did not finish" "timed_out" "$(_res '.outcome')"
assert_contains "[#2640/SPEC-2] …and says on its row how many test files it kept" "$(cat "$_A/test-author-summary.md" 2>/dev/null)" "kept 1 test file it wrote"
# The same cut-off call (SPEC-11's), with a second test file its try wrote.
_setup s11b
printf 'assert_eq "[SPEC-1] more" "1" "$n"\n' > "$_R/tests/acc2-test.sh"
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_contains "[#2640/SPEC-2] …two files it wrote are counted as two" "$(cat "$_A/test-author-summary.md" 2>/dev/null)" "kept 2 test files it wrote"

print_test_section "SPEC-12: the prompt tells the author to continue earlier work"
_setup s12
_TA_RC=0
route_to_model() { _ta_judge "$2" && return 0; printf '%s' "$2" > "$_TA_PROMPT"; printf 'authored\n'; return 0; }
: > "$_TA_PROMPT"
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_contains "[SPEC-12][change] the prompt says an earlier attempt's assertions may be there" "$(cat "$_TA_PROMPT")" "earlier attempt"
route_to_model() { _ta_judge "$2" && return 0; printf '%s' "$2" > "$_TA_PROMPT"; printf 'authored\n'; return $_TA_RC; }

print_test_section "SPEC-13: one testfile at a time, each saved before the next"
_setup s13
_TA_RC=0
: > "$_TA_PROMPT"
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_contains "[SPEC-13][change] the prompt says to write one testfile at a time" \
    "$(cat "$_TA_PROMPT")" "one testfile at a time"
assert_contains "[SPEC-13][change] …writing each before planning the next, so a timeout keeps what is written" \
    "$(cat "$_TA_PROMPT")" "before you plan the next"

print_test_section "SPEC-14: the result reports what the testfiles hold after the call"
_setup s14
route_to_model() { printf 'assert_eq "[SPEC-1] part %s" "1" "$n"\n' "$RANDOM" >> "$ZBUILD_REPO_ROOT/tests/acc-test.sh"; return 124; }
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[SPEC-14][change] a timed-out call that wrote reports the file's content hash" \
    "$(git -C "$_R" hash-object tests/acc-test.sh 2>/dev/null)" "$(_res '.data.testfiles["tests/acc-test.sh"]')"
_r1="$(cat "$_A/test-author-output.json" 2>/dev/null)"
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
_r2="$(cat "$_A/test-author-output.json" 2>/dev/null)"
if [[ -n "$_r1" && "$_r1" != "$_r2" ]]; then assert_pass "[SPEC-14][change] an attempt that wrote more changes the result"
else assert_fail "[SPEC-14][change] an attempt that wrote more changes the result" "result identical across attempts"; fi
route_to_model() { return 124; }
test_author_run "test-author" "$_S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[SPEC-14][guard] an attempt that wrote nothing leaves the result identical" \
    "$_r2" "$(cat "$_A/test-author-output.json" 2>/dev/null)"
route_to_model() { _ta_judge "$2" && return 0; printf '%s' "$2" > "$_TA_PROMPT"; printf 'authored\n'; return $_TA_RC; }

print_test_results
exit $((FAIL > 0))
