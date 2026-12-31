#!/usr/bin/env bash
# plugins/agent/build/tests/build-records-test.sh — build keeps its answers to
# other stages' records, and its own findings, in its own records file (#2677
# PR 4a, ADR-077; decided with the user 2026-12-04: "not mine" takes the path
# "done" takes; #2678: build writes its records to its reply file).
#
# BR0 [change] build's Records, drawn by the engine, shows test's records
# BR1 [change] build's answers to test's records, written to its reply file by
#              the model behind the real router, are kept in build-output.json:
#              "the test is wrong" is not-mine for the test, a not mine naming
#              the design not-mine for the design
# BR3 [change] a records file build cannot write ends the try broken, said in
#              the records library's words
#              — and a verdict it cannot write, rc 1 (#2754)
# BR4 [change] build's own findings (here: its change to the test folders, put
#              back) are records in build-output.json naming who fixes it (the
#              code), never a findings list in build-output.json, and build is
#              shown them next try
# BR20 [change] (audit D5/F22) a finding of build's that names a file is about
#             the change records that changed it, read with build's reader: the
#             files a record lists, or the file its quote names (step work)
# BR22 [change] (F29) others' records only through the input index; its own file read itself
# BR23 [guard] with no records file to read, stdin is never read as one
# BR24 [guard] a records reader that cannot be loaded fails the lookup, named
# BR21 [change] a records file that cannot be read fails the write, named
# BR25 [change] (#2834) a finding naming no record or file is filed once, about
#             the try's first step
# BR6 [change] a try whose checks ran to the end and no longer find it closes
#              the record; found again later, it is a new record (D-3, decided with the user 2026-12-15: a closed finding is never reopened)
# (BR2, BR5, BR7-BR16: build-tests-output.json and build-design-output.json are
#  gone, and build never answers its own findings (ADR-077) — a wrong test
#  reaches it as another stage's finding, answered not-mine, fix: test:
#  build-reply-form-test.sh BR2, build-test-is-wrong-run-test.sh.)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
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
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build
# shellcheck source=../../../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO/tests/fixtures"
( cd "$REPO" && git init -q && git config user.email t@zbuild && git config user.name t \
  && echo seed > tests/fixtures/seed.txt && git add -A && git commit -q -m seed )
export ZBUILD_REPO_ROOT="$REPO"
# The model, replaced at the outside: a fake claude on PATH (ADR-012). It writes
# $FAKE_RECORDS to the reply file its prompt names, and makes a change when
# asked (FAKE_EDIT: a path). Scope redaction runs as itself.
export HOME="$TEST_TEMP_DIR/home"; mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1
mkdir -p "$TEST_TEMP_DIR/bin"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
p="$(cat)"
rf="$(grep -m1 -oE '/[^ ]*/build-reply\.txt' <<< "$p")"
[[ -n "$rf" && -s "${FAKE_RECORDS:-/nonexistent}" ]] && cp "$FAKE_RECORDS" "$rf"
[[ -n "${FAKE_EDIT:-}" ]] && printf 'edited\n' >> "$PWD/$FAKE_EDIT"
jq -n '{type:"result",result:"LOOP_COMPLETE",usage:{input_tokens:1,output_tokens:1}}'
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"
export PATH="$TEST_TEMP_DIR/bin:$PATH" FAKE_RECORDS="$TEST_TEMP_DIR/records-reply"
A="$TEST_TEMP_DIR/artifacts"; mkdir -p "$A"
# test's records, by the records library.
_t1=""; _t2=""
zb_rec_new_v _t1 "$A/test-output.json" test finding TELOCK "tests/lock-test.sh fails: LOCK-1" '{"about": "DSSTEP-1", "fix": "change"}'
zb_rec_new_v _t2 "$A/test-output.json" test finding TELOCK "tests/lock-test.sh fails: LOCK-2" '{"about": "DSSTEP-1", "fix": "change"}'
# Build's Records, as the engine writes it for a dispatch of build.
# shellcheck source=../../../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
_TPL_STAGES=(design test test-author build)
# The engine's setup is not run under set -e; neither is it here.
set +e
init_state "$TEST_TEMP_DIR/pipeline-state.json" run-1 7 >/dev/null 2>&1
_update_stage_status "$TEST_TEMP_DIR/pipeline-state.json" test complete
_update_stage_status "$TEST_TEMP_DIR/pipeline-state.json" design complete
_blocks() {
    # What the dispatch hands build of its inputs (a stage reads records only through them, D-3).
    _inputs_stage_env build "$REPO_ROOT/plugins" "$TEST_TEMP_DIR"
    export ZBUILD_STAGE_INPUTS ZBUILD_STAGE_READERS ZBUILD_STAGE_RECORDS ZBUILD_STAGE_INPUT_PATHS
    _b=""; stage_blocks_write_v _b build "$TEST_TEMP_DIR" "$REPO_ROOT/config/stages/build.yaml" "$REPO_ROOT/plugins" "$ZBUILD_STAGE_INPUTS" "$REPO" >/dev/null 2>&1
    export ZBUILD_STAGE_BLOCKS="$_b"
}
_blocks
set -e
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR" ZBUILD_ARTIFACT_DIR="$A"
# The design build works from, as design writes it: a put-back edit is about its step (audit D5/F22).
zb_test_design "$A" $'DSLOCK: proposed — the lock is released\ntype: spec\ntag: code\nrequirements: RQLOCK-1\nparts: When: it exits\nparts: Then: the lock is released\n\nDSSTEP: proposed — release the lock in core/x.sh\ntype: step\nareas: core/x.sh\nserves: DSLOCK-1\nwork: the change — serves DSLOCK-1' > /dev/null
set +e; _blocks; set -e   # design's records, now written, in the index
_run() { set +e; _build_stage_run_inner "" "$A/design-output.json" "$A/diff.patch" "$A/build-output.json" "$A" >/dev/null 2>&1; set -e; }

# ── BR0 ──────────────────────────────────────────────────────────────────────
assert_contains "[BR0] build's Records shows test's record (the engine's own drawing)" "$(cat "$ZBUILD_STAGE_BLOCKS/previous-work.md" 2>/dev/null)" "- $_t1 "

# ── BR1 ──────────────────────────────────────────────────────────────────────
printf '%s\n' "$_t1: not-mine — the test is wrong: tests/lock-test.sh reads a stale pid" "fix: test" "" \
    "$_t2: not-mine — the design must change: no release is asked for" "fix: design-part" "" \
    "DSLOCK-1: holds — the lock must be released" "" "DSSTEP-1: holds — the step is the one to do" \
    > "$FAKE_RECORDS"   # its status on each design part it is shown (ADR-077)
_run
_ans() { jq -r --arg i "$1" '[.answers[]? | select(.id == $i)][-1] | "\(.state)|\(.fix // "")"' "$A/build-output.json" 2>/dev/null; }
assert_eq "[BR1] \"the test is wrong\" to test's record is kept as not-mine for the test" "not-mine|test" "$(_ans "$_t1")"
assert_eq "[BR1] a not mine naming the design is not-mine for the design" "not-mine|design-part" "$(_ans "$_t2")"
: > "$FAKE_RECORDS"

# ── BR4 / BR6 ────────────────────────────────────────────────────────────────
_own() { jq -r '.records[]? | select(.kind == "finding" and (.text | contains("in the test folders"))) | "\(.id)|\(.state)|\(.fields.fix // "")"' "$A/build-output.json" 2>/dev/null; }
FAKE_EDIT=tests/fixtures/seed.txt _run
_o="$(_own)"; _own_id="${_o%%|*}"
assert_eq "[BR4] its change to the test folders, put back, is an open record naming the code" "open|change" "${_o#*|}"
assert_eq "[BR4] build-output.json keeps no findings list" "null" "$(jq -c '.data.findings' "$A/build-output.json" 2>/dev/null)"
set +e; _update_stage_status "$TEST_TEMP_DIR/pipeline-state.json" build complete; _blocks; set -e
assert_contains "[BR4] ...which build is shown next try" "$(cat "$ZBUILD_STAGE_BLOCKS/previous-work.md" 2>/dev/null)" "$_own_id"
mkdir -p "$REPO/plugins"; printf 'x\n' > "$REPO/plugins/seed.sh"; ( cd "$REPO" && git add -A && git commit -q -m plug )
FAKE_EDIT=plugins/seed.sh _run
assert_eq "[BR6] its checks ran to the end and found it no more: the record is closed" "$_own_id|closed|change" "$(_own)"
FAKE_EDIT=tests/fixtures/seed.txt _run
assert_eq "[BR6] found again later: a new record; the closed one stays closed" "$_own_id|closed|change|open" \
    "$(_o6="$(_own)"; printf '%s' "${_o6%%$'\n'*}")|$(jq -r '[.records[]? | select(.kind == "finding" and (.text | contains("in the test folders")) and .id != "'"$_own_id"'")][0].state' "$A/build-output.json")"

# ── NK1 (#2858) ───────────────────────────────────────────────────────────────
# #2858 (ADR-068 §4): a stage that cannot tell which kind names each it could be.
printf '%s\n' "$_t1: not-mine — the test or the code, cannot tell which" "fix: test change" "" \
    "DSLOCK-1: holds — the lock must be released" "" "DSSTEP-1: holds — the step is the one to do" > "$FAKE_RECORDS"
_run
assert_eq "[#2858/NK1] build's not-mine naming two kinds is written, with both" "not-mine|test change" "$(_ans "$_t1")"
# Build's handed list (the test files its guard skips) reads every kind named.
_t3="" _t4=""
zb_rec_new_v _t3 "$A/test-output.json" test finding TEHND1 "tests/one-test.sh fails" '{"about": "DSSTEP-1", "fix": "change", "files": ["tests/one-test.sh"]}'
zb_rec_new_v _t4 "$A/test-output.json" test finding TEHND2 "tests/two-test.sh fails" '{"about": "DSSTEP-1", "fix": "change", "files": ["tests/two-test.sh"]}'
set +e; _blocks; set -e
zb_rec_answer "$A/build-output.json" build "$(zb_rec_message engine build "$_t3" "" "$A/test-output.json")" "$_t3" not-mine "the test is wrong" '{"fix": "test"}' > /dev/null
zb_rec_answer "$A/build-output.json" build "$(zb_rec_message engine build "$_t4" "" "$A/test-output.json")" "$_t4" not-mine "the test or the code, cannot tell" '{"fix": "test change"}' > /dev/null
_h2=""; _build_handed_tests_v _h2 "$A/build-output.json"
assert_eq "[#2858/NK1] build's handed list holds a test named under fix: test, and one named with another kind" \
    $'tests/one-test.sh\ntests/two-test.sh' "$(grep '^tests/' <<< "$_h2" | sort)"

# ── BR3 ──────────────────────────────────────────────────────────────────────
FAKE_EDIT=plugins/seed.sh _run   # a try with nothing else wrong
mv "$A/build-output.json" "$A/records.was"
# #2754: a sound verdict, then a records part the library cannot use.
stage_result_write "$A/build-output.json" pass "an earlier try" > /dev/null
jq -c '. + {by: "build", next: {}, records: "not a list", answers: []}' "$A/build-output.json" > "$A/br3.tmp" && mv "$A/br3.tmp" "$A/build-output.json"
FAKE_EDIT=plugins/seed.sh _run
assert_eq "[BR3] a records file build cannot write ends the try broken" "broken" "$(jq -r '.outcome' "$A/build-output.json" 2>/dev/null)"
assert_contains "[BR3] ...saying why, in the records library's words" "$(jq -r '.reason' "$A/build-output.json" 2>/dev/null)" "build-output.json"
# #2754: its one output file is where its verdict goes too: when none can be
# written there, the try exits 1 (broken, ADR-054) and says why on stderr.
mv "$A/build-output.json" "$A/br3.was"; mkdir -p "$A/build-output.json/x"
set +e; _br3_err="$(_build_stage_run_inner "" "$A/design-output.json" "$A/diff.patch" "$A/build-output.json" "$A" 2>&1 >/dev/null)"; _br3_rc=$?; set -e
assert_eq "[BR3] a verdict build cannot write ends the try with rc 1 (#2754)" "1" "$_br3_rc"
assert_contains "[BR3] ...saying where" "$_br3_err" "build-output.json is not one JSON object; nothing written"

# ── BR20 ─────────────────────────────────────────────────────────────────────
A10="$TEST_TEMP_DIR/br10/artifacts"; mkdir -p "$A10"; _w10=""
ZBUILD_RUN_ID=b10 ZBUILD_STAGE_TRY=1 zb_rec_new_v _w10 "$A10/build-output.json" build change BUSTEP "adds the flag" \
    '{"type": "step-work", "step": "DSSTEP-1", "quote": "core/z.sh | flag=1"}' > /dev/null
zb_test_index_dir "$A10"
_v10=""; _build_findings_about_v _v10 "$A10" $'\x1fyou changed core/z.sh: it was put back'
assert_eq "[BR20] a finding naming the file its step work quotes is about that change record" \
    "$_w10"$'\x1fyou changed core/z.sh: it was put back' "${_v10%$'\n'}"

# ── BR25 (#2834) ─────────────────────────────────────────────────────────────
# A finding that names no record or file is filed once, about the try's first step.
A25="$TEST_TEMP_DIR/br25/artifacts"; mkdir -p "$A25"; zb_test_index_dir "$A25"
_BUILD_STEP_IDS=" DSSTEP-1 DSSTEP-2 DSSTEP-3 " _build_findings_set "$A25" all $'\x1fthe change traces to no step' || true
assert_eq "[#2834/BR25] a finding naming no record or file is one record, about the try's first step" "1|DSSTEP-1" \
    "$(jq -r '[.records[]? | select(.fields.check == "change-check")] | "\(length)|\(map(.fields.about) | join(" "))"' "$A25/build-output.json" 2>/dev/null)"

# ── BR21 (review on #2725) ───────────────────────────────────────────────────
# A records file that cannot be read fails the write, named — never read as
# "about nothing" and refused as the finding's shape.
printf '{"records": [' > "$A10/test-output.json"   # a stage in the run's flow
zb_test_index_dir "$A10"
_rc21=0; _build_findings_set "$A10" all $'\x1fyou changed core/z.sh: it was put back' || _rc21=$?
assert_eq "[BR21] a records file that cannot be read fails the write, named" "1|yes" \
    "$_rc21|$([[ "$_BUILD_REC_FAIL" == *test-output.json* ]] && echo yes || echo "no: $_BUILD_REC_FAIL")"

# ── BR22 (F29) ───────────────────────────────────────────────────────────────
# Others' records are found only through the input index; build's own file it
# reads itself. A test record in the folder the index does not name is never read.
A22="$TEST_TEMP_DIR/br22/artifacts"; IN22="$TEST_TEMP_DIR/br22-in/artifacts"; mkdir -p "$A22" "$IN22"
_t22=""; zb_rec_new_v _t22 "$A22/test-author-output.json" test-author test TAGARD "the guard test" '{"type":"test-file","file":"tests/unit/guard-test.sh","requirements":[]}' > /dev/null
cp "$A22/test-author-output.json" "$IN22/test-author-output.json"
_w22=""; ZBUILD_RUN_ID=b22 zb_rec_new_v _w22 "$A22/build-output.json" build change BUSTEP "adds the flag" \
    '{"type": "step-work", "step": "DSSTEP-1", "quote": "core/z.sh | flag=1"}' > /dev/null
_f22=$'\x1fsaid done: tests/unit/guard-test.sh still fails'
zb_test_stage_index "$TEST_TEMP_DIR/br22-index.json"
_v22=""; ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/br22-index.json" _BUILD_STEP_IDS=" DSSTEP-1 " _build_findings_about_v _v22 "$A22" "$_f22"
assert_eq "[BR22] a records file the index does not name is not read: the try's steps" "DSSTEP-1" "${_v22%%$'\x1f'*}"
zb_test_stage_index "$TEST_TEMP_DIR/br22-index.json" "test_author_records=$IN22/test-author-output.json"
_v22=""; ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/br22-index.json" _BUILD_STEP_IDS=" DSSTEP-1 " _build_findings_about_v _v22 "$A22" "$_f22"
assert_eq "[BR22] ...one it names is: that test's record" "$_t22" "${_v22%%$'\x1f'*}"
_v22=""; ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/br22-index.json" _build_findings_about_v _v22 "$A22" $'\x1fyou changed core/z.sh: it was put back'
assert_eq "[BR22] build's own file it reads itself" "$_w22" "${_v22%%$'\x1f'*}"

# ── BR23 (review on #2725) ───────────────────────────────────────────────────
# With no records file to read, what comes in on stdin is never read as one.
A23="$TEST_TEMP_DIR/br23/artifacts"; mkdir -p "$A23"; zb_test_stage_index "$TEST_TEMP_DIR/br23-index.json"
_v23=""; ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/br23-index.json" _BUILD_STEP_IDS=" DSSTEP-1 " _build_findings_about_v _v23 "$A23" $'\x1fyou changed src/a.sh: it was put back' \
    <<< '{"records":[{"id":"XXSTDN-1","kind":"change","state":"open","fields":{"files":["src/a.sh"]}}]}'
assert_eq "[BR23] stdin is never read as a records file: the try's steps" "DSSTEP-1" "${_v23%%$'\x1f'*}"
unset ZBUILD_STAGE_RECORDS

# ── BR24 (review on #2725) ───────────────────────────────────────────────────
# A records reader that cannot be loaded fails the lookup, named — findings
# are never left about nothing.
mkdir -p "$TEST_TEMP_DIR/no-plugins"
zb_test_index_dir "$A23"
_o24="$( unset _ZB_READER_DONE _ZB_READER_MAP; declare -A _ZB_READER_DONE=() _ZB_READER_MAP=()
    export ZBUILD_STAGE_READERS="" ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/no-plugins"
    _v=""; _build_findings_about_v _v "$A23" $'\x1fyou changed src/a.sh: it was put back'; printf '%s|%s' "$?" "$_BUILD_REC_FAIL")"
assert_eq "[BR24] a reader that cannot be loaded fails the lookup, named" "1|a records reader cannot be loaded" "$_o24"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
