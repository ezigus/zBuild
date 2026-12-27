#!/usr/bin/env bash
# tests/unit/test-author-loop-test.sh — test-author's model call, like build's
# (#2225 §3; #2439: one call per try).
#
# Why: test-author made ONE model call for the whole contract, and a 15–25 SPEC
# contract regularly overran it (#1846 twice, #1837 twice on 2026-09-28/29 —
# 15 minutes each plus a retry that started over). build does not have this
# problem: route_to_model_loop keeps calling until the model says it is done,
# each call with its own time limit, the work committed as it goes.
#
# #2439 (ADR-021 §4): one model call per try; a try that does not finish is
# run again by the engine (the template's retry:), from the work it committed.
#
# Drives the REAL route_to_model_loop with a fake model on PATH that writes one
# assertion per call.
#
# A1 [change] a call that says it is done is the only call, and the stage passes
# A2 retired (#2439): there is no second call inside a try to build on the first
# A3 [change] a call that does not say it is done is the only call: the try
#             ends unusable (no_done_sentinel, the shared mapping), rc=1, its
#             work committed for the engine's next try
# A4 [change] the prompt tells the model to say it is done once every SPEC has
#             its assertion
# A6 [change] a loop that cannot start (no model CLI) is misconfigured — not
#             unavailable, which would read as "an external service is down"
# A7 [change] the loop's spending-cap exit names its cause (router_budget_exceeded
#             → misconfigured) instead of leaving no reason
# A8 [change] a loop that fails at startup never reports the PREVIOUS loop's
#             end reason (a stale done_sentinel read as success)
# A9 [change] a pass's reason says how many test files this attempt changed,
#             as build's does: a rerun that rewrites nothing says 0, so a round
#             that added no test can be told from one that did (a retryable
#             outcome's reason carries no count: test-author-test.sh SPEC-14)
# A5 [change] the loop never shows the author the implementation (review #2229):
#             neither the uncommitted change nor build's commits reach any call's
#             prompt — only the testfiles' own progress does
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"

print_test_header "test-author works until it is done, like build (#2225 §3)"
setup_test_env "test-author-loop"

export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export HOME="$TEST_TEMP_DIR/home"; mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1

cat > "$TEST_TEMP_DIR/template.yaml" <<'YAML'
id: standard
name: Standard Pipeline
extends: null
defaults:
  strategy: fanout
stages:
  - id: design
  - id: test-author
YAML

# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# _specs_reply <CODE>… — a design of [code] SPECs DS<CODE>-1, "first", "second", …
_specs_reply() {
    local c w r="" i=0; local -a words=(first second third)
    for c in "$@"; do w="${words[i]}"; i=$((i + 1))
        r+="DS$c: proposed — $w"$'\n'"type: spec"$'\n'"tag: code"$'\n'"requirements: RQ$c-1"$'\n'"parts: When: it runs"$'\n'"parts: Then: $w holds"$'\n\n'
    done
    printf '%sDSWIRE: proposed — none\ntype: wiring\nfiles: none' "$r"
}

# The fake model: each call appends one assertion to the testfile and records
# its prompt; it says done on call $FAKE_DONE_AT (never, when 0).
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
_in="$(cat)"
# #2370: test-author's check of its assertions is a model call too; the fake
# answers it as a model would (every assertion corresponds) and it is not one
# of the authoring calls this file counts.
if [[ "$_in" == *"Your job: judge each test record"* ]]; then
    # #2678: the check in the record form — each test record Records marks answer this holds.
    _r="$(awk '/^### / { on = ($0 ~ /^### test:/) } on && /^- [A-Z0-9]+-[0-9]+ \([^)]*answer this/ { print $2 ": holds — it holds\n" }' <<< "$_in")"
    jq -n --arg r "$_r" '{type:"result",result:$r,usage:{input_tokens:1,output_tokens:1}}'
    exit 0
fi
_ids=(DSFRST-1 DSSCND-1 DSTHRD-1)
_parts=("${_ids[@]}" DSWIRE-1)
printf '%s' "$_in" > "$FAKE_DIR/prompt.$(( $(wc -l < "$FAKE_DIR/calls") + 1 ))"
echo x >> "$FAKE_DIR/calls"
n="$(wc -l < "$FAKE_DIR/calls" | tr -d ' ')"
[[ "${FAKE_NOWRITE:-0}" == "1" ]] || printf 'assert_eq "[%s] assertion %s" "1" "$v"\n' "${_ids[$(( (n - 1) % 3 ))]}" "$n" >> "$FAKE_REPO/tests/acc-test.sh"
grep -c 'assertion' "$FAKE_REPO/tests/acc-test.sh" >> "$FAKE_DIR/commits-seen" || true
# Its status on each design part it sees, on its first call, in its reply file
# (asked in the engine's rules for every stage; decided with the user 2026-12-14).
rf="$(grep -m1 -oE '/[^ ]*/test-author-reply\.txt' <<< "$_in")"
[[ "$n" == 1 && -n "$rf" ]] && printf '%s: holds — it is the requirement\n\n' "${_parts[@]}" > "$rf"
if [[ "${FAKE_DONE_AT:-0}" != "0" && "$n" -ge "$FAKE_DONE_AT" ]]; then last=LOOP_COMPLETE; else last="wrote ${_ids[$(( (n - 1) % 3 ))]}"; fi
jq -n --arg r "$(printf 'done some\n%s' "$last")" '{type:"result",result:$r,usage:{input_tokens:1,output_tokens:1}}'
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"

# _run <name> <done_at> — one test-author run in a subshell;
# prints the rc. Leaves the state, repo and fake-model records under $TEST_TEMP_DIR/<name>.
_run() {
    local d="$TEST_TEMP_DIR/$1"
    mkdir -p "$d/state/artifacts/stage-io" "$d/repo/tests" "$d/fake" "$d/events"
    : > "$d/fake/calls"; : > "$d/fake/commits-seen"; : > "$d/events/events.jsonl"
    # Runnable on its own: test-author's script runs it on the old code (#2445),
    # where each assertion fails ($v is never 1 there).
    printf '#!/usr/bin/env bash\nassert_eq() { if [[ "$2" == "$3" ]]; then printf "  ✓ %%s\\n" "$1"; else printf "  ✗ %%s\\n" "$1"; fi; }\n' > "$d/repo/tests/acc-test.sh"
    # A9: a testfile an earlier attempt already wrote in full.
    [[ "${ZB_SEEDED:-0}" == "1" ]] && printf 'assert_eq "[%s] assertion %s" "1" "$v"\n' DSFRST-1 1 DSSCND-1 2 DSTHRD-1 3 >> "$d/repo/tests/acc-test.sh"
    ( cd "$d/repo" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
        && git add -A && git commit -q -m seed ) >/dev/null 2>&1
    zb_fixture_repo_tests "$d/repo"   # its test commands (ADR-078 §5)
    # An implementation the author must not see: a build commit since intake,
    # and an uncommitted change.
    mkdir -p "$d/repo/src"; printf 'impl_secret() { echo IMPL-SECRET-COMMITTED; }\n' > "$d/repo/src/impl.sh"
    ( cd "$d/repo" && git add -A && git commit -q -m "build: IMPL-SECRET-SUBJECT" ) >/dev/null 2>&1
    printf 'IMPL-SECRET-UNCOMMITTED\n' > "$d/repo/src/wip.sh"
    # Design's records (#2678), by design's own reply path.
    ZBUILD_RUN_ID="loop-$1" ZBUILD_STAGE_TRY=1 zb_test_design "$d/state/artifacts" "$(_specs_reply FRST SCND THRD)" > /dev/null
    printf '{}' > "$d/state/pipeline-state.json"
    (
        if [[ "${ZB_HIDE_CLAUDE:-0}" == "1" ]]; then
            # Only the tools the loop needs — never a directory that also holds
            # a real `claude` (Homebrew keeps jq and claude side by side).
            local _t; for _t in jq gtimeout timeout gstat; do
                command -v "$_t" >/dev/null 2>&1 && ln -sf "$(command -v "$_t")" "$TEST_TEMP_DIR/nobin/$_t"
            done
            export PATH="$TEST_TEMP_DIR/nobin:/usr/bin:/bin"
        else export PATH="$TEST_TEMP_DIR/bin:$PATH"; fi
        export FAKE_DIR="$d/fake" FAKE_REPO="$d/repo" FAKE_DONE_AT="$2"
        export ZBUILD_STATE_DIR="$d/state" ZBUILD_ARTIFACT_DIR="$d/state/artifacts" ZBUILD_REPO_ROOT="$d/repo"
        export ZBUILD_EVENTS_DIR="$d/events" ZBUILD_EVENTS_JSONL="$d/events/events.jsonl"
        export ZBUILD_RUN_ID="ta-loop-$$" ZBUILD_CURRENT_STAGE=test-author
        unset ZBUILD_ISSUE
        source "$REPO_ROOT/core/event-bus/event-bus.sh"
        source "$REPO_ROOT/core/pipeline/template.sh"
        source "$REPO_ROOT/core/output/stage-io.sh"
        load_template "$TEST_TEMP_DIR/template.yaml" >/dev/null 2>&1
        source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
        zb_test_index_dir "$d/state/artifacts"   # its inputs, as the dispatch hands them on (D-3)
        zb_test_dispatch_blocks test-author "$d/state" design   # its blocks, Records among them (ADR-067 §2)
        cd "$d/repo" && test_author_run test-author "$d/state/pipeline-state.json"
    ) >/dev/null 2>&1
    printf '%s' "$?"
}
_calls() { wc -l < "$TEST_TEMP_DIR/$1/fake/calls" | tr -d ' '; }
_res() { jq -r "$2 // empty" "$TEST_TEMP_DIR/$1/state/artifacts/test-author-output.json" 2>/dev/null || true; }

print_test_section "A1/A4: a call that says it is done"
# Its "done" is true: an earlier attempt wrote the other assertions, so every
# SPEC has one (#2445: test-author's script finds a SPEC left without one).
_rc1="$(ZB_SEEDED=1 _run a1 1)"
assert_eq "[A1] one call was made" "1" "$(_calls a1)"
assert_eq "[A1] ...and the stage passed" "pass" "$(_res a1 .outcome)"
assert_eq "[A1] rc=0" "0" "$_rc1"
assert_contains "[A4] the prompt says how to finish" "$(cat "$TEST_TEMP_DIR/a1/fake/prompt.1" 2>/dev/null)" "LOOP_COMPLETE"

print_test_section "A5: the author stays blind to the implementation"
_all="$(cat "$TEST_TEMP_DIR"/a1/fake/prompt.* 2>/dev/null)"
if grep -qE 'IMPL-SECRET' <<< "$_all"; then
    assert_fail "[A5] no prompt shows the implementation" "$(grep -oE 'IMPL-SECRET[A-Z-]*' <<< "$_all" | sort -u | tr '\n' ' ')"
else
    assert_pass "[A5] no prompt shows the implementation"
fi
# A later call sees its own progress in the testfile on disk and in its notes
# file; the loop adds nothing to the prompt (ADR-067 §2).

print_test_section "A3: a call that does not say it is done"
_rc3="$(_run a3 0)"
assert_eq "[A3] one call was made — not another inside the try" "1" "$(_calls a3)"
assert_eq "[A3] rc=1" "1" "$_rc3"
assert_eq "[A3] outcome unusable (the shared mapping)" "unusable" "$(_res a3 .outcome)"
assert_eq "[A3] the work is committed" "" "$(git -C "$TEST_TEMP_DIR/a3/repo" status --porcelain -- tests/acc-test.sh 2>/dev/null)"

print_test_section "A9: the reason says the test files it holds, and what this try changed"
assert_contains "[A9] an attempt that wrote its testfile says it holds 1" "$(_res a1 .reason)" "1 test file(s) hold its assertions"
assert_contains "[A9] ...and that this try changed 1" "$(_res a1 .reason)" "1 changed this try"
_rc9="$(ZB_SEEDED=1 FAKE_NOWRITE=1 _run a9 1)"
assert_eq "[A9] fixture: the rerun passed" "pass" "$(_res a9 .outcome)"
assert_contains "[A9] a rerun that rewrote nothing still says it holds 1" "$(_res a9 .reason)" "1 test file(s) hold its assertions"
assert_contains "[A9] ...and that this try changed 0" "$(_res a9 .reason)" "0 changed this try"
assert_contains "[A9] ...naming the file that holds them" "$(_res a9 .reason)" "tests/acc-test.sh"

print_test_section "A6: a loop that cannot start"
mkdir -p "$TEST_TEMP_DIR/nobin"
_rc6="$(ZB_HIDE_CLAUDE=1 _run a6 1)"
assert_eq "[A6] no model CLI → rc=1" "1" "$_rc6"
assert_eq "[A6] ...outcome misconfigured, not unavailable" "misconfigured" "$(_res a6 .outcome)"

print_test_section "A7/A8: the loop's own end reasons"
_a78="$(
    export PATH="$TEST_TEMP_DIR/bin:$PATH" FAKE_DIR="$TEST_TEMP_DIR/a78" FAKE_REPO="$TEST_TEMP_DIR/a78/repo" FAKE_DONE_AT=1
    mkdir -p "$FAKE_DIR/repo/tests" "$FAKE_DIR/state" "$FAKE_DIR/events"; : > "$FAKE_DIR/calls"; : > "$FAKE_DIR/commits-seen"
    printf 'x\n' > "$FAKE_REPO/tests/acc-test.sh"
    ( cd "$FAKE_REPO" && git init -q -b main . && git config user.email t@e.st && git config user.name t && git add -A && git commit -q -m s ) >/dev/null 2>&1
    export ZBUILD_STATE_DIR="$FAKE_DIR/state" ZBUILD_EVENTS_DIR="$FAKE_DIR/events" ZBUILD_EVENTS_JSONL="$FAKE_DIR/events/events.jsonl"
    export ZBUILD_RUN_ID="ta-a78-$$" ZBUILD_CURRENT_STAGE=test-author
    : > "$ZBUILD_EVENTS_JSONL"
    source "$REPO_ROOT/core/event-bus/event-bus.sh"; source "$REPO_ROOT/core/pipeline/template.sh"
    source "$REPO_ROOT/core/output/stage-io.sh"; source "$REPO_ROOT/core/router/route.sh"
    load_template "$TEST_TEMP_DIR/template.yaml" >/dev/null 2>&1
    P="$TEST_TEMP_DIR/a78-prompt.txt"; printf 'go\n' > "$P"
    route_to_model_loop T2 "$P" "$FAKE_REPO" >/dev/null 2>&1
    printf 'first=%s ' "${_ROUTE_LOOP_TERMINATED_REASON:-}"
    route_to_model_loop T9 "$P" "$FAKE_REPO" >/dev/null 2>&1
    printf 'badtier=%s ' "${_ROUTE_LOOP_TERMINATED_REASON:-}"
    _route_check_budget() { return 1; }
    route_to_model_loop T2 "$P" "$FAKE_REPO" >/dev/null 2>&1
    printf 'budget=%s' "${_ROUTE_LOOP_TERMINATED_REASON:-}"
)"
assert_contains "[A8] fixture: the first loop ended done" "$_a78" "first=done_sentinel"
if grep -q 'badtier=done_sentinel' <<< "$_a78"; then
    assert_fail "[A8] a loop that fails at startup does not report the previous loop's done" "$_a78"
else
    assert_pass "[A8] a loop that fails at startup does not report the previous loop's done"
fi
assert_contains "[A7] the spending-cap exit names its cause" "$_a78" "budget=router_budget_exceeded"
assert_eq "[A7] ...which is misconfigured (an operator's cap)" "misconfigured" \
    "$( source "$REPO_ROOT/scripts/lib/router-rc-classify.sh"; router_reason_disposition router_budget_exceeded )"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
