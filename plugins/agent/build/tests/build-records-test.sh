#!/usr/bin/env bash
# plugins/agent/build/tests/build-records-test.sh — build keeps its answers to
# other stages' records in its own records file (#2677 PR 4a, ADR-077; decided
# with the user 2026-12-04: "not mine" takes the path "done" takes).
#
# BR1 [change] build's answers to test's records are kept in build-records.json:
#              "the test is wrong" is not-mine for the test, a not mine naming
#              the design not-mine for the design
# BR2 [change] such an answer is not also handed to build-tests-result.json or
#              build-design-result.json, which keep only answers to findings of
#              stages not yet moved to records
# BR3 [change] a records file build cannot write ends the try broken, said in
#              the records library's words
# BR4 [change] build's own findings (here: its change to the test folders, put
#              back) are records in build-records.json, each naming who fixes
#              it (the code), never a findings list in build-summary.json
# BR5 [change] build answers its own finding not mine, naming the test: a
#              record naming the test holds the finding and the answer, so
#              test-author is shown it; it is not also handed to
#              build-tests-result.json
# BR6 [change] a try whose checks ran to the end (here its design-step check
#              refuses a step) and no longer find it closes the record; found
#              again later, the same record is reopened
# BR7 [change] build answers its own finding not mine, naming the test, and does
#              not make that change again: a record naming the test holds the
#              finding and build's answer, so test-author is shown it
# BR8 [change] the hand-over stays until test-author has run: build's later tries, run to
#              the end, keep it open until test-author has run; then it closes;
#              handed on again later, it waits again
# BR9 [change] no stage of the run takes who it names: it is handed on all the
#              same and stays open (seen by people, never lost)
# BR10 [change] on the loop's last round, and any number of times, a hand-over
#              is made and kept
# BR11 [change] the issue's next run (its hand-off files dropped) keeps it open
#              until a stage that takes it has run
# BR12 [change] a try that does not pass closes a hand-over whose taker has run
# BR13 [change] in the issue's next run, a taker that started before build
#              counts: the hand-over closes
# BR14 [change] only an answer build gave this try hands it on: one carried
#              from an earlier try does not start the wait again
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "build keeps its answers to records (#2677)"
setup_test_env "plugin-build-records"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_RUN_ID="build-records-$$" ZBUILD_STAGE_TRY=1 ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE

# shellcheck source=../../../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# shellcheck source=../../../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

SCOPE_MANIFEST="$TEST_TEMP_DIR/scope-manifest.md"
printf '+ tests/\n+ plugins/\n' > "$SCOPE_MANIFEST"
REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO/tests/fixtures"
( cd "$REPO" && git init -q && git config user.email t@zbuild && git config user.name t \
  && echo seed > tests/fixtures/seed.txt && git add -A && git commit -q -m seed )
export ZBUILD_REPO_ROOT="$REPO"
# The model, replaced at the outside: a fake claude on PATH that answers with
# the reply in $FAKE_REPLY (ADR-012). Scope redaction runs as itself.
export HOME="$TEST_TEMP_DIR/home"; mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
cat > /dev/null
# A change to the repository, when the test asks for one (FAKE_EDIT: a path).
[[ -n "${FAKE_EDIT:-}" ]] && printf 'edited\n' >> "$PWD/$FAKE_EDIT"
jq -n --arg r "$(cat "$FAKE_REPLY")" '{type:"result",result:$r,usage:{input_tokens:1,output_tokens:1}}'
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"
export PATH="$TEST_TEMP_DIR/bin:$PATH" FAKE_REPLY="$TEST_TEMP_DIR/reply"
A="$TEST_TEMP_DIR/artifacts"; mkdir -p "$A"
printf '%s' '{"schema_version":1,"goal":"g","steps":[{"id":"s1","description":"d","files":["tests/fixtures/x.txt"],"estimated_lines":1}]}' > "$A/plan.json"
# test's records, by the records library; the prompt build is shown holds them
# as the engine draws them (Previous work), and a lens finding not yet a record.
_t1=""; _t2=""
zb_rec_new_v _t1 "$A/test-records.json" test finding TELOCK "tests/lock-test.sh fails: LOCK-1" '{"kinds": ["test", "change"]}'
zb_rec_new_v _t2 "$A/test-records.json" test finding TELOCK "tests/lock-test.sh fails: LOCK-2" '{"kinds": ["test", "change"]}'
# A lens finding not yet a record, by the result writer.
stage_result_write "$A/lens-red-team-code-result.json" fail "1 finding" \
    '{"findings":[{"n":1,"id":"RLREDTEAM-4","text":"no guard"}]}' >/dev/null
# Build's Previous work, as the engine writes it for a dispatch of build.
# shellcheck source=../../../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# test-author, which takes the test's findings, runs before build.
_TPL_STAGES=(test test-author lens-red-team-code build)
# The engine's setup is not run under set -e; neither is it here.
set +e
init_state "$TEST_TEMP_DIR/pipeline-state.json" run-1 7 >/dev/null 2>&1
_update_stage_status "$TEST_TEMP_DIR/pipeline-state.json" test complete
_update_stage_status "$TEST_TEMP_DIR/pipeline-state.json" lens-red-team-code complete
_idx="$(_inputs_resolve_stage build "$REPO_ROOT/plugins" "$TEST_TEMP_DIR")"
_b=""; stage_blocks_write_v _b build "$TEST_TEMP_DIR" "$REPO_ROOT/plugins/agent/build/manifest.yaml" "$REPO_ROOT/plugins" "$_idx" "$REPO" >/dev/null 2>&1
set -e
assert_contains "[BR0] build's Previous work shows test's record (the engine's own drawing)" "$(cat "$_b/previous-work.md" 2>/dev/null)" "$_t1 (opened by test)"
export ZBUILD_STAGE_BLOCKS="$_b" ZBUILD_STATE_DIR="$TEST_TEMP_DIR" ZBUILD_ARTIFACT_DIR="$A"
_run() {
    set +e
    _build_stage_run_inner "$SCOPE_MANIFEST" "$A/plan.json" "$A/diff.patch" \
        "$A/build-summary.json" "$A" >/dev/null 2>&1
    set -e
}

# ── BR1 / BR2 ────────────────────────────────────────────────────────────────
cat > "$FAKE_REPLY" <<EOF
ANSWER $_t1: wrong — the test is wrong: tests/lock-test.sh: it reads a stale pid
ANSWER $_t2: not mine — the design must change: SPEC-4 names no release
ANSWER RLREDTEAM-4: not mine — the design must change: no guard asked for
ANSWER BUFND-9: not mine — the design must change: it is not mine
ANSWER BUFND-8: not mine — tests/lock-test.sh pins it
LOOP_COMPLETE
EOF
_run
_ans() { jq -r --arg i "$1" '[.answers[]? | select(.id == $i)][-1] | "\(.state)|\((.kinds // []) | join(","))"' "$A/build-records.json" 2>/dev/null; }
assert_eq "[BR1] \"the test is wrong\" to test's record is kept as not-mine for the test" "not-mine|test" "$(_ans "$_t1")"
assert_eq "[BR1] a not mine naming the design is not-mine for the design" "not-mine|design-part" "$(_ans "$_t2")"
assert_eq "[BR2] neither is also in build-tests-result.json" "0" \
    "$(jq --arg a "$_t1" --arg b "$_t2" '[.data.findings[]?.text | select(startswith($a) or startswith($b))] | length' "$A/build-tests-result.json" 2>/dev/null || echo 0)"
assert_eq "[BR2] ...nor in build-design-result.json" "0" \
    "$(jq --arg b "$_t2" '[.data.findings[]?.text | select(startswith($b))] | length' "$A/build-design-result.json" 2>/dev/null || echo 0)"
assert_eq "[BR2] a not mine to a finding in build's own result (BUFND) goes to neither file" "0" \
    "$(for f in "$A/build-design-result.json" "$A/build-tests-result.json"; do [[ -s "$f" ]] && jq -r '.data.findings[]?.text' "$f"; done | grep -c 'BUFND-[89]' || true)"
assert_contains "[BR2] a not mine to a lens finding (not yet a record) still goes to design's file" \
    "$(jq -r '[.data.findings[]?.text] | join(" ")' "$A/build-design-result.json" 2>/dev/null)" "RLREDTEAM-4"

# ── BR4 / BR5 / BR6 ──────────────────────────────────────────────────────────
_own() { jq -c '[.records[]? | select(.id | startswith("BUREC-")) | {state, fix: (.fields.kinds // [] | join(",")), text}]' "$A/build-records.json" 2>/dev/null; }
printf 'LOOP_COMPLETE\n' > "$FAKE_REPLY"
FAKE_EDIT=tests/fixtures/seed.txt _run
assert_contains "[BR4] its change to the test folders, put back, is an open record naming the code" \
    "$(jq -r '.[] | select(.text | contains("in the test folders")) | "\(.state)|\(.fix)"' <<< "$(_own)")" "open|change"
_own_id="$(jq -r '[.records[]? | select(.id | startswith("BUREC-")) | select(.text | contains("in the test folders"))][0].id // empty' "$A/build-records.json" 2>/dev/null)"
if [[ "$_own_id" =~ ^BUREC-[0-9]+$ ]]; then assert_pass "[BR4] [setup] the record has its id"; else assert_fail "[BR4] [setup] the record has its id" "got: $_own_id"; fi
assert_eq "[BR4] build-summary.json keeps no findings list" "null" "$(jq -c '.data.findings' "$A/build-summary.json" 2>/dev/null)"
# Build's Previous work in the next round, drawn by the engine again: it shows
# build its own record.
set +e
_update_stage_status "$TEST_TEMP_DIR/pipeline-state.json" build complete
_idx="$(_inputs_resolve_stage build "$REPO_ROOT/plugins" "$TEST_TEMP_DIR")"
_b=""; stage_blocks_write_v _b build "$TEST_TEMP_DIR" "$REPO_ROOT/plugins/agent/build/manifest.yaml" "$REPO_ROOT/plugins" "$_idx" "$REPO" >/dev/null 2>&1
set -e
export ZBUILD_STAGE_BLOCKS="$_b"
assert_contains "[BR4] ...which build is shown next try" "$(cat "$_b/previous-work.md" 2>/dev/null)" "$_own_id"
printf 'ANSWER %s: not mine — the test must change: tests/fixtures/seed.txt: it pins the old text\nLOOP_COMPLETE\n' "$_own_id" > "$FAKE_REPLY"
FAKE_EDIT=tests/fixtures/seed.txt _run
_tr="$(jq -r '[.records[]? | select(.state == "open" and .fields.kinds == ["test"]) | .text] | join("\n")' "$A/build-records.json" 2>/dev/null)"
assert_contains "[BR5] its own finding answered not mine for the test: a record naming the test holds it" "$_tr" "in the test folders"
assert_eq "[BR5] the hand-over is of type handed, build's own of type own-check (#2677 step 5)" "handed|own-check" \
    "$(jq -r '[([.records[]? | select(.fields.check == "handed")][0].fields.type), ([.records[]? | select(.fields.check != "handed")][0].fields.type)] | join("|")' "$A/build-records.json" 2>/dev/null)"
assert_contains "[BR5] ...with build's answer" "$_tr" "it pins the old text"
assert_eq "[BR5] the change put back again this try is still build's own record" "open|change" \
    "$(jq -r --arg i "$_own_id" '.records[]? | select(.id == $i) | "\(.state)|\(.fields.kinds // [] | join(","))"' "$A/build-records.json" 2>/dev/null)"
assert_eq "[BR5] ...and is not also in build-tests-result.json" "0" \
    "$(jq --arg a "$_own_id" '[.data.findings[]?.text | select(contains($a))] | length' "$A/build-tests-result.json" 2>/dev/null || echo 0)"
mkdir -p "$REPO/plugins"; printf 'x\n' > "$REPO/plugins/seed.sh"; ( cd "$REPO" && git add -A && git commit -q -m plug )
printf 'LOOP_COMPLETE\n' > "$FAKE_REPLY"
FAKE_EDIT=plugins/seed.sh _run
assert_eq "[BR6] its checks ran to the end and found it no more: the record is closed" "closed" \
    "$(jq -r --arg i "$_own_id" '.records[]? | select(.id == $i) | .state' "$A/build-records.json" 2>/dev/null)"
printf 'LOOP_COMPLETE\n' > "$FAKE_REPLY"
FAKE_EDIT=tests/fixtures/seed.txt _run
assert_eq "[BR6] found again later: the same record is reopened" "open" \
    "$(jq -r --arg i "$_own_id" '.records[]? | select(.id == $i) | .state' "$A/build-records.json" 2>/dev/null)"
assert_eq "[BR6] ...and no second record of build's own is made for it" "1" \
    "$(jq '[.records[]? | select((.text | contains("in the test folders")) and .fields.kinds == ["change"])] | length' "$A/build-records.json" 2>/dev/null)"
printf 'ANSWER %s: not mine — the test must change: tests/fixtures/seed.txt: it pins the old text\nLOOP_COMPLETE\n' "$_own_id" > "$FAKE_REPLY"
FAKE_EDIT=plugins/seed.sh _run
_tr="$(jq -r '[.records[]? | select(.state == "open" and .fields.kinds == ["test"]) | .text] | join("\n")' "$A/build-records.json" 2>/dev/null)"
assert_contains "[BR7] an open record naming the test holds the finding" "$_tr" "in the test folders"
assert_contains "[BR7] ...and build's answer" "$_tr" "the test must change: tests/fixtures/seed.txt: it pins the old text"
_hid() { jq -r '[.records[]? | select(.fields.kinds == ["test"] and (.text | contains("it pins the old text")))][-1] | "\(.id)|\(.state)"' "$A/build-records.json" 2>/dev/null; }
_h1="$(_hid)"
printf 'LOOP_COMPLETE\n' > "$FAKE_REPLY"
FAKE_EDIT=plugins/seed.sh _run
assert_eq "[BR8] a later try of build, test-author not run since: the hand-over stays open" "${_h1%%|*}|open" "$(_hid)"
# shellcheck source=../../../../scripts/lib/stage-dispatch-mark.sh
source "$REPO_ROOT/scripts/lib/stage-dispatch-mark.sh"
stage_dispatch_mark "$TEST_TEMP_DIR/pipeline-state.json" test-author
FAKE_EDIT=plugins/seed.sh _run
assert_eq "[BR8] after test-author has run: it closes" "${_h1%%|*}|closed" "$(_hid)"
# Handed on again later (a second wait): it waits again.
printf 'ANSWER %s: not mine — the test must change: tests/fixtures/seed.txt: it pins the old text\nLOOP_COMPLETE\n' "$_own_id" > "$FAKE_REPLY"
FAKE_EDIT=tests/fixtures/seed.txt _run
printf 'LOOP_COMPLETE\n' > "$FAKE_REPLY"
FAKE_EDIT=plugins/seed.sh _run
assert_eq "[BR8] handed on again later: it waits again for test-author" "${_h1%%|*}|open" "$(_hid)"
# BR9: a run with no stage taking the test's findings: nothing is handed on.
# A records file of its own, so no earlier wait or count stands in the way.
A9="$TEST_TEMP_DIR/br9"; mkdir -p "$A9"
_build_records_write "$A9" all '[{"fix":"code","text":"you changed tests/x in the test folders"}]' >/dev/null 2>&1
_i9="$(jq -r '.records[0].id' "$A9/build-records.json" 2>/dev/null)"
_hand9() {   # <stages…> — build answers its record not mine for the test, in a run of <stages>
    local _TPL_STAGES=("$@"); local -a _BUILD_ANSWERS=("$_i9: not mine — the test must change: tests/x: it pins it")
    local _ROUTE_LOOP_LAST_RESPONSE="ANSWER ${_BUILD_ANSWERS[0]}"
    _build_records_write "$A9" add '[{"fix":"code","text":"you changed tests/x in the test folders"}]' >/dev/null 2>&1
    jq '[.records[]? | select(.fields.kinds == ["test"])] | length' "$A9/build-records.json" 2>/dev/null
}
assert_eq "[BR9] no stage of the run takes the test's findings: it is still handed on, and stays open" "1" "$(_hand9 test build)"
_build_records_write "$A9" all '[]' >/dev/null 2>&1
assert_eq "[BR9] ...a later try, run to the end, does not close it" "1" \
    "$(jq '[.records[]? | select(.fields.kinds == ["test"] and .state == "open")] | length' "$A9/build-records.json" 2>/dev/null)"
# BR10: on the loop's last round, and a third time, it is handed on all the same.
A10="$TEST_TEMP_DIR/br10"; mkdir -p "$A10"
_build_records_write "$A10" all '[{"fix":"code","text":"you changed tests/y in the test folders"}]' >/dev/null 2>&1
_i10="$(jq -r '.records[0].id' "$A10/build-records.json" 2>/dev/null)"
_hand10() {   # <answer why> — handed on in round 3 of 3, then a try that does not find it
    local -a _BUILD_ANSWERS=("$_i10: not mine — the test must change: tests/y: $1")
    local _ROUTE_LOOP_LAST_RESPONSE="ANSWER ${_BUILD_ANSWERS[0]}"
    ZBUILD_CYCLE_ITER=3 ZBUILD_CYCLE_MAX_ITER=3 _build_records_write "$A10" all '[{"fix":"code","text":"you changed tests/y in the test folders"}]' >/dev/null 2>&1
    _BUILD_ANSWERS=(); _ROUTE_LOOP_LAST_RESPONSE=""; ZBUILD_CYCLE_ITER=3 ZBUILD_CYCLE_MAX_ITER=3 _build_records_write "$A10" all '[]' >/dev/null 2>&1
    jq -r --arg w "$1" '[.records[]? | select(.fields.kinds == ["test"] and .state == "open" and (.text | contains($w)))] | length' "$A10/build-records.json" 2>/dev/null
}
assert_eq "[BR10] on the loop's last round: handed on, and kept open" "1" "$(_hand10 "first why")"
stage_dispatch_mark "$TEST_TEMP_DIR/pipeline-state.json" test-author
_hand10 "second why" >/dev/null; stage_dispatch_mark "$TEST_TEMP_DIR/pipeline-state.json" test-author
assert_eq "[BR10] a third hand-over is kept too" "1" "$(_hand10 "third why")"
# BR11: the issue's next run drops the run's hand-off files (the engine's own
# drop, as hydrate does); the hand-over is still open, and kept, until a stage
# that takes it has run in that run.
# shellcheck source=../../../../core/state/artifact-persist-remote.sh
source "$REPO_ROOT/core/state/artifact-persist-remote.sh"
_open10() { jq '[.records[]? | select(.fields.kinds == ["test"] and .state == "open")] | length' "$A10/build-records.json" 2>/dev/null; }
_artifact_persist_drop_run_only "$A10"
_build_records_write "$A10" all '[]' >/dev/null 2>&1
assert_eq "[BR11] the next run, its hand-off files gone: the hand-over is still open" "1" "$(_open10)"
_build_records_write "$A10" all '[]' >/dev/null 2>&1
assert_eq "[BR11] ...and kept, try after try" "1" "$(_open10)"
stage_dispatch_mark "$TEST_TEMP_DIR/pipeline-state.json" test-author
_build_records_write "$A10" all '[]' >/dev/null 2>&1
assert_eq "[BR11] ...until test-author has run: then it closes" "0" "$(_open10)"
# BR12: a try that does not pass (none of build's checks closes) still closes a
# hand-over whose taker has run; the next try does not open it again.
A12="$TEST_TEMP_DIR/br12"; mkdir -p "$A12"
_build_records_write "$A12" all '[{"fix":"code","text":"you changed tests/z in the test folders"}]' >/dev/null 2>&1
_i12="$(jq -r '.records[0].id' "$A12/build-records.json" 2>/dev/null)"
_ROUTE_LOOP_LAST_RESPONSE="ANSWER $_i12: not mine"; _BUILD_ANSWERS=("$_i12: not mine — the test must change: tests/z: it pins it")
_ROUTE_LOOP_LAST_RESPONSE="ANSWER ${_BUILD_ANSWERS[0]}"; _build_records_write "$A12" all '[]' >/dev/null 2>&1; _BUILD_ANSWERS=(); _ROUTE_LOOP_LAST_RESPONSE=""
_open12() { jq '[.records[]? | select(.fields.kinds == ["test"] and .state == "open")] | length' "$A12/build-records.json" 2>/dev/null; }
assert_eq "[BR12] [setup] handed on" "1" "$(_open12)"
stage_dispatch_mark "$TEST_TEMP_DIR/pipeline-state.json" test-author
_build_records_write "$A12" add '[]' >/dev/null 2>&1
assert_eq "[BR12] test-author has run: a try that does not pass closes it" "0" "$(_open12)"
_build_records_write "$A12" all '[]' >/dev/null 2>&1
assert_eq "[BR12] ...and the next try does not open it again" "0" "$(_open12)"
# BR13: the issue's next run, whose test-author started before build's first
# try (it runs before build): the hand-over from the run before closes there.
A13="$TEST_TEMP_DIR/br13"; mkdir -p "$A13"
_build_records_write "$A13" all '[{"fix":"code","text":"you changed tests/w in the test folders"}]' >/dev/null 2>&1
_i13="$(jq -r '.records[0].id' "$A13/build-records.json" 2>/dev/null)"
_ROUTE_LOOP_LAST_RESPONSE="ANSWER $_i13: not mine"; _BUILD_ANSWERS=("$_i13: not mine — the test must change: tests/w: it pins it")
_ROUTE_LOOP_LAST_RESPONSE="ANSWER ${_BUILD_ANSWERS[0]}"; _build_records_write "$A13" all '[]' >/dev/null 2>&1; _BUILD_ANSWERS=(); _ROUTE_LOOP_LAST_RESPONSE=""
_artifact_persist_drop_run_only "$A13"
S13="$TEST_TEMP_DIR/run2-state"; mkdir -p "$S13"; printf '{}\n' > "$S13/pipeline-state.json"
stage_dispatch_mark "$S13/pipeline-state.json" test-author
ZBUILD_STATE_DIR="$S13" _build_records_write "$A13" all '[]' >/dev/null 2>&1
assert_eq "[BR13] the next run's test-author started before build: the hand-over closes" "0" \
    "$(jq '[.records[]? | select(.fields.kinds == ["test"] and .state == "open")] | length' "$A13/build-records.json" 2>/dev/null)"
# BR14: an answer carried from an earlier try (build did not give it again)
# does not hand the finding on again: the wait ends when the taker has run.
A14="$TEST_TEMP_DIR/br14"; mkdir -p "$A14"
_f14='[{"fix":"code","text":"you said the work was done but changed no file, and tests/v still fails"}]'
_build_records_write "$A14" all "$_f14" >/dev/null 2>&1
_i14="$(jq -r '.records[0].id' "$A14/build-records.json" 2>/dev/null)"
_BUILD_ANSWERS=("$_i14: not mine — the test must change: tests/v: it pins it")
_ROUTE_LOOP_LAST_RESPONSE="ANSWER ${_BUILD_ANSWERS[0]}"
_build_records_write "$A14" all "$_f14" >/dev/null 2>&1
stage_dispatch_mark "$TEST_TEMP_DIR/pipeline-state.json" test-author
_ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
_build_records_write "$A14" all "$_f14" >/dev/null 2>&1
_BUILD_ANSWERS=(); _ROUTE_LOOP_LAST_RESPONSE=""
assert_eq "[BR14] an answer only carried from an earlier try: the hand-over closes once test-author has run" "0" \
    "$(jq '[.records[]? | select(.fields.kinds == ["test"] and .state == "open")] | length' "$A14/build-records.json" 2>/dev/null)"

# ── BR3 ──────────────────────────────────────────────────────────────────────
[[ -e "$A/build-records.json" ]] && mv "$A/build-records.json" "$A/records.was"
mkdir -p "$A/build-records.json/x"
_run
assert_eq "[BR3] a records file build cannot write ends the try broken" "broken" "$(jq -r '.outcome' "$A/build-summary.json" 2>/dev/null)"
assert_contains "[BR3] ...saying why, in the records library's words" "$(jq -r '.reason' "$A/build-summary.json" 2>/dev/null)" "build-records.json"

cleanup_test_env
# ── BR15 ─────────────────────────────────────────────────────────────────────
# #2677 step 7: build's work for each design step is a change record of its own,
# matched by its step: done when the step was accepted done (the file it quoted)
# or not needed, not-mine when handed to another stage, open while its finding
# stands; one write with the rest.
A15="$TEST_TEMP_DIR/a15"; mkdir -p "$A15"
_BUILD_STEP_DESC=("add the flag to the parser" "print its value" "document it"); _BUILD_STEP_RAN=1
_BUILD_STEP_LINES=("step 1: done — lib/parse.sh | --flag) FLAG=1 ;;" "step 3: not needed — the README already says it")
_BUILD_STEP_FINDINGS=("step 2 is answered done with no \`<file> | <line>\`: answer it (the step: print its value)")
_BUILD_ANSWERS=()
_build_records_write "$A15" all '[]' >/dev/null 2>&1; _rc=$?
_ch() { jq -r '[.records[]? | select(.kind == "change") | "\(.fields.step)|\(.state)|\(.fields.files | join(","))|\(.fields.type)"] | join(";")' "$A15/build-records.json" 2>/dev/null; }
assert_eq "[BR15] a change record per design step: done with its file, open while its finding stands, done when not needed" \
    "0|step 1|done|lib/parse.sh|step-work;step 2|open||step-work;step 3|done||step-work" "$_rc|$(_ch)"
assert_eq "[BR15] ...each its step's words" "add the flag to the parser|print its value|document it" "$(jq -r '[.records[]? | select(.kind == "change") | .text] | join("|")' "$A15/build-records.json")"
_BUILD_STEP_LINES=("step 1: done — lib/parse.sh | --flag) FLAG=1 ;;" 'step 2: done — lib/print.sh | echo "$FLAG"' "step 3: not needed — the README already says it")
_BUILD_STEP_FINDINGS=()
_build_records_write "$A15" all '[]' >/dev/null 2>&1
assert_eq "[BR15] the next try: the same records, step 2 now done with its file" \
    "step 1|done|lib/parse.sh|step-work;step 2|done|lib/print.sh|step-work;step 3|done||step-work" "$(_ch)"
_BUILD_STEP_DESC=(); _BUILD_STEP_LINES=(); _BUILD_STEP_FINDINGS=()

# ── BR16 ─────────────────────────────────────────────────────────────────────
# A try whose step check did not run decides nothing: change records stay as
# they are; a step answered done but not judged is still open; one handed on is
# not-mine.
A16="$TEST_TEMP_DIR/a16"; mkdir -p "$A16"; _BUILD_ANSWERS=()
_BUILD_STEP_DESC=("add the flag" "print it" "document it")
_BUILD_STEP_RAN=1
_BUILD_STEP_LINES=("step 1: done — lib/parse.sh | --flag) FLAG=1 ;;" "step 2: done — lib/print.sh | echo x (not judged)" "step 3: waiting for test-author")
_BUILD_STEP_FINDINGS=()
_build_records_write "$A16" all '[]' >/dev/null 2>&1
_c16() { jq -r '[.records[]? | select(.kind == "change") | "\(.fields.step)|\(.state)"] | join(";")' "$A16/build-records.json" 2>/dev/null; }
assert_eq "[BR16] done when accepted; a done not judged still open; handed on not-mine" "step 1|done;step 2|open;step 3|not-mine" "$(_c16)"
_BUILD_STEP_RAN=0; _BUILD_STEP_LINES=(); _BUILD_STEP_FINDINGS=()
_build_records_write "$A16" add '[]' >/dev/null 2>&1
assert_eq "[BR16] a try whose step check did not run changes none of them" "step 1|done;step 2|open;step 3|not-mine" "$(_c16)"
_BUILD_STEP_DESC=(); _BUILD_STEP_RAN=0

print_test_results
exit $((FAIL > 0))
