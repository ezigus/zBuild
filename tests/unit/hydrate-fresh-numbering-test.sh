#!/usr/bin/env bash
# tests/unit/hydrate-fresh-numbering-test.sh — a run that starts from nothing
# keeps each stage's record numbering from the saved work, and nothing else of
# it (ADR-077 §4, ADR-021 §6 §7): no number is given twice, so a new record is
# never taken for the one an earlier test was written for.
#
# FN1 [no resume] a run started with --no-resume: the saved records file is put
#     back holding no record and no result, and the next record its maker
#     writes takes the number after the highest its code had; no other saved
#     output is put back
# FN2 [other code] a new run whose saved work was taken at other code: the same
# Both: the file kept is a records file every reader reads as one (its records
#     part found after the next record), and the result counts nothing restored.
# FN3 [unreadable] --no-resume with saved work that cannot be read: the run still
#     passes, nothing put back, and says why
# FN4 [every stage] a saved records file keeps its numbering whether or not its
#     stage is in this run's flow
# FN5 [not run] a stage whose file holds only the numbering a fresh start kept
#     has not run: --from-stage after it is refused, as with no file
# FN6 [first run] --no-resume where nothing was saved says it is a first run,
#     never that numbering was kept
# FN7 [any size] a fresh start puts back no earlier output however many files
#     the saved work holds
# FN8 [fails closed] a trim that cannot finish leaves nothing to put back
# FN9 [says so] ...and hydrate's result says the numbering could not be kept
# FN10 [says so] ...as when a records file's numbering cannot be written
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../plugins/tool/hydrate/plugin.sh
source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"

print_test_header "a run that starts from nothing keeps each stage's record numbering"
setup_test_env "zb-hydrate-fresh-numbering"

_ZB_ID="$(zb_test_issue)"
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch" ZBUILD_RUN_ID=r ZBUILD_STAGE_TRY=1
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
mkdir -p "$ZBUILD_STAGE_SCRATCH" "$ZBUILD_EVENTS_DIR"
# Hydrate reads the issue on every run: GitHub, faked.
# shellcheck source=../lib/gh-issue-fake.sh
source "$REPO_ROOT/tests/lib/gh-issue-fake.sh"; _set_gh_mock "an issue" "its body" 0

# Two stages of the run, ot then mk, whose records files are their outputs.
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins" ZBUILD_INPUTS_FLOW="ot mk"
for _s in ot:OT:finding mk:MK:requirement; do
    IFS=: read -r _n _p _k <<< "$_s"; mkdir -p "$ZBUILD_PLUGINS_ROOT/$_n"
    # shellcheck disable=SC2016  # ${artifact_dir} is the manifest's own, kept literal
    printf 'id: %s\nkind: agent\nid_prefix: %s\nrecords:\n  creates: [%s]\noutputs:\n  - id: %s_records\n    path: "${artifact_dir}/%s-output.json"\n    type: stage-output.json@1\n    primary: true\n' \
        "$_n" "$_p" "$_k" "$_n" "$_n" > "$ZBUILD_PLUGINS_ROOT/$_n/manifest.yaml"
    zb_test_stage_of "$ZBUILD_PLUGINS_ROOT/$_n/manifest.yaml"
done

# Real repositories and a real bare remote: the subject is what git holds.
_REMOTE="$TEST_TEMP_DIR/remote.git"; _AUTHOR="$TEST_TEMP_DIR/author"
git init -q --bare "$_REMOTE" 2>/dev/null
mkdir -p "$_AUTHOR"
(
    cd "$_AUTHOR" || exit 1
    git init -q -b main .
    git config user.email t@e.st; git config user.name t
    git remote add origin "$_REMOTE"
    : > f; git add f; git commit -q -m init
    git push -q -u origin main
) >/dev/null 2>&1

# The earlier run: mk wrote three records, answered one of ot's, and wrote its
# result; a plan was kept.
_A="$TEST_TEMP_DIR/author-state/artifacts"; mkdir -p "$_A"
( _o=""; for _t in one two three; do zb_rec_new_v _i "$_A/mk-output.json" mk requirement MKREQ "requirement $_t" '{}' >/dev/null 2>&1; done
  zb_rec_new_v _o "$_A/ot-output.json" ot finding OTFND "a finding" '{}' >/dev/null 2>&1
  zb_rec_answer "$_A/mk-output.json" mk "$(zb_rec_message engine mk "$_o" "$_o" "$_A/ot-output.json")" "$_o" not-mine "not mk's" '{}' "$_A/ot-output.json" >/dev/null 2>&1
  stage_result_write "$_A/mk-output.json" pass "three requirements" '{}' >/dev/null 2>&1 )
printf 'prior plan\n' > "$_A/plan.json"
# A stage's verdict alone, and an archived try's copy of a records file.
stage_result_write "$_A/gt-output.json" pass "a verdict alone" '{}' >/dev/null 2>&1
mkdir -p "$_A/attempts/mk/iter-1-attempt-1"; cp "$_A/mk-output.json" "$_A/attempts/mk/iter-1-attempt-1/mk-output.json"
assert_eq "[SETUP] the saved file holds three records, an answer and its result" "MKREQ-1 MKREQ-2 MKREQ-3|1|pass" \
    "$(jq -r '([.records[].id] | join(" ")) + "|\(.answers | length)|" + (.outcome // "")' "$_A/mk-output.json" 2>/dev/null)"
_seed_rc=0
( cd "$_AUTHOR" && ZBUILD_REPO_ROOT="$_AUTHOR" _artifact_persist_snapshot "${_A%/*}" "$_ZB_ID" \
    && _artifact_persist_push "$_ZB_ID" ) >"$TEST_TEMP_DIR/seed.log" 2>&1 || _seed_rc=$?
assert_exit_code "[SETUP] the earlier run saved and pushed" "0" "$_seed_rc"

_clone() {
    git clone -q --branch main "$_REMOTE" "$1" 2>/dev/null
    git -C "$1" config user.email t@e.st; git -C "$1" config user.name t
}
# _hydrate <clone> <state> [resume] — one run's hydrate, in the clone.
_hydrate() {
    mkdir -p "$2/artifacts"; : > "$ZBUILD_EVENTS_JSONL"
    ( cd "$1" && ZBUILD_RESUME="${3:-1}" ZBUILD_REPO_ROOT="$1" ZBUILD_ISSUE_NUMBER="${4:-$_ZB_ID}" ZBUILD_STATE_DIR="$2" \
        ZBUILD_ARTIFACT_DIR="$2/artifacts" hydrate_run hydrate "" ) >/dev/null 2>&1 || true
}
# _fresh <label> <state> — what a run that starts from nothing holds.
_fresh() {
    local f="$2/artifacts/mk-output.json" id="" part=""
    assert_eq "[$1] the saved records file holds no record, answer or result: its numbering alone" '{"records":[],"answers":[]}' \
        "$(jq -c 'del(.next, .by, .output)' "$f" 2>/dev/null)"
    assert_eq "[$1] ...and the result counts nothing restored" "0" \
        "$(jq -r '.data.restored' "$2/artifacts/hydrate-output.json" 2>/dev/null)"
    assert_file_not_exists "[$1] ...and no other saved output is put back" "$2/artifacts/plan.json"
    assert_file_not_exists "[$1] ...not a stage's verdict" "$2/artifacts/gt-output.json"
    assert_file_not_exists "[$1] ...nor an archived try" "$2/artifacts/attempts/mk/iter-1-attempt-1/mk-output.json"
    ( zb_rec_new_v id "$f" mk requirement MKREQ "a new requirement" '{}' >/dev/null 2>&1; printf '%s' "$id" ) > "$TEST_TEMP_DIR/$1.id"
    assert_eq "[$1] the next record takes the number after the highest its code had" "MKREQ-4" "$(cat "$TEST_TEMP_DIR/$1.id")"
    zb_output_records_part_v part "$(cat "$f" 2>/dev/null)"
    assert_contains "[$1] ...and the file is read as a records file after it" "$part" '"by":"mk","next":{'
}

# ─── FN1 ─────────────────────────────────────────────────────────────────────
print_test_section "FN1: a run started with --no-resume"
_clone "$TEST_TEMP_DIR/nr"
_hydrate "$TEST_TEMP_DIR/nr" "$TEST_TEMP_DIR/nr-state" 0
_fresh FN1 "$TEST_TEMP_DIR/nr-state"

# ─── FN2 ─────────────────────────────────────────────────────────────────────
print_test_section "FN2: saved work taken at other code"
( cd "$_AUTHOR" && printf 'newer\n' > g && git add g && git commit -q -m newer && git push -q origin main ) >/dev/null 2>&1
_clone "$TEST_TEMP_DIR/newer"
_hydrate "$TEST_TEMP_DIR/newer" "$TEST_TEMP_DIR/newer-state"
assert_contains "[FN2] (setup) the saved work was taken at other code" \
    "$(jq -r '.reason' "$TEST_TEMP_DIR/newer-state/artifacts/hydrate-output.json" 2>/dev/null)" "the saved work was taken at other code"
_fresh FN2 "$TEST_TEMP_DIR/newer-state"

# ─── FN3 ─────────────────────────────────────────────────────────────────────
print_test_section "FN3: --no-resume with saved work that cannot be read"
_clone "$TEST_TEMP_DIR/bad"
# The clone's own state branch names a commit it does not hold.
_br=""; _artifact_persist_branch_v _br "$_ZB_ID"
mkdir -p "$TEST_TEMP_DIR/bad/.git/refs/heads/${_br%/*}"
git -C "$TEST_TEMP_DIR/bad" hash-object --stdin <<< "a commit never made" > "$TEST_TEMP_DIR/bad/.git/refs/heads/$_br"
_hydrate "$TEST_TEMP_DIR/bad" "$TEST_TEMP_DIR/bad-state" 0
assert_eq "[FN3] the run still passes, saying the saved work could not be read" "pass|yes" \
    "$(jq -r '.outcome + "|" + (if (.reason | test("--no-resume.*could not be read")) then "yes" else "no" end)' "$TEST_TEMP_DIR/bad-state/artifacts/hydrate-output.json" 2>/dev/null)"
assert_file_not_exists "[FN3] ...and nothing is put back" "$TEST_TEMP_DIR/bad-state/artifacts/mk-output.json"

# ─── FN4 ─────────────────────────────────────────────────────────────────────
print_test_section "FN4: a stage outside this run's flow keeps its numbering"
_clone "$TEST_TEMP_DIR/flow"
ZBUILD_INPUTS_FLOW="mk" _hydrate "$TEST_TEMP_DIR/flow" "$TEST_TEMP_DIR/flow-state" 0
assert_eq "[FN4] ot's file keeps its numbering alone" '{"next":{"OTFND":2},"records":[]}' \
    "$(jq -c '{next, records}' "$TEST_TEMP_DIR/flow-state/artifacts/ot-output.json" 2>/dev/null)"

# ─── FN5 ─────────────────────────────────────────────────────────────────────
print_test_section "FN5: a stage that holds only kept numbering has not run"
for _l in pipeline/dispatch.sh pipeline/verdict.sh plugin-registry/manifest-index.sh pipeline/cycle-state.sh pipeline/runner-worktree.sh; do
    source "$REPO_ROOT/core/$_l"
done
_fs_stages=(ot mk)
_fs_rc=0; _runner_from_stage_preflight "$_ZB_ID" _fs_stages mk "$TEST_TEMP_DIR/nr-state" "$ZBUILD_PLUGINS_ROOT" 2>"$TEST_TEMP_DIR/fs.err" || _fs_rc=$?
assert_eq "[FN5] --from-stage mk after a fresh start is refused: ot has not run" "1|yes" \
    "$_fs_rc|$(/usr/bin/grep -q "stage 'ot' has no restorable primary artifact" "$TEST_TEMP_DIR/fs.err" && echo yes || echo no)"
stage_result_write "$TEST_TEMP_DIR/nr-state/artifacts/ot-output.json" pass "ot ran" '{}' >/dev/null 2>&1
_fs_rc=0; _runner_from_stage_preflight "$_ZB_ID" _fs_stages mk "$TEST_TEMP_DIR/nr-state" "$ZBUILD_PLUGINS_ROOT" 2>/dev/null || _fs_rc=$?
assert_eq "[FN5] ...and accepted once ot has written its verdict" "0" "$_fs_rc"

# ─── FN6 ─────────────────────────────────────────────────────────────────────
print_test_section "FN6: --no-resume where nothing was saved"
_clone "$TEST_TEMP_DIR/none"
_hydrate "$TEST_TEMP_DIR/none" "$TEST_TEMP_DIR/none-state" 0 "$(zb_test_issue)"
assert_eq "[FN6] the result says it is a first run" "pass|yes" \
    "$(jq -r '.outcome + "|" + (if (.reason | test("first run")) then "yes" else "no" end)' "$TEST_TEMP_DIR/none-state/artifacts/hydrate-output.json" 2>/dev/null)"

# ─── FN7 ─────────────────────────────────────────────────────────────────────
print_test_section "FN7: saved work of any size"
_big="$TEST_TEMP_DIR/big/artifacts"; _deep="$_big/attempts/$(printf 'd%.0s' {1..180})"
mkdir -p "$_deep"; cp "$TEST_TEMP_DIR/nr-state/artifacts/mk-output.json" "$_big/mk-output.json"
# More names than one command line holds (getconf ARG_MAX), each over 200 bytes.
_n=$(( $(getconf ARG_MAX) / 200 + 500 ))
( cd "$_deep" && printf 'f%06d\0' $(seq "$_n") | xargs -0 touch )
_artifact_persist_keep_numbering "$_big" 2>/dev/null
assert_eq "[FN7] only the numbering is left" "mk-output.json" "$(cd "$_big" && find . -type f | sed 's|^\./||')"

# ─── FN8 ─────────────────────────────────────────────────────────────────────
print_test_section "FN8: a trim that cannot finish"
_fc="$TEST_TEMP_DIR/closed/artifacts"; mkdir -p "$_fc"
cp "$TEST_TEMP_DIR/nr-state/artifacts/mk-output.json" "$_fc/"; printf 'prior plan\n' > "$_fc/plan.json"
: > "$_fc.keep"   # where the kept files go cannot be made
_fc_rc=0; _artifact_persist_keep_numbering "$_fc" 2>/dev/null || _fc_rc=$?
assert_eq "[FN8] it fails, and nothing is left to put back" "yes|no" \
    "$( (( _fc_rc != 0 )) && echo yes || echo no)|$([[ -e "$_fc" ]] && echo yes || echo no)"

# ─── FN9 ─────────────────────────────────────────────────────────────────────
print_test_section "FN9: hydrate when the trim cannot finish"
# The filesystem refuses the folder the kept files go to (mkdir stands in for a
# full or read-only disk; every other call runs for real).
mkdir -p "$TEST_TEMP_DIR/nokeep-bin"
cat > "$TEST_TEMP_DIR/nokeep-bin/mkdir" <<'MK'
#!/usr/bin/env bash
for a in "$@"; do [[ "$a" == *.keep ]] && exit 1; done
exec /bin/mkdir "$@"
MK
chmod +x "$TEST_TEMP_DIR/nokeep-bin/mkdir"
_clone "$TEST_TEMP_DIR/nokeep"
PATH="$TEST_TEMP_DIR/nokeep-bin:$PATH" _hydrate "$TEST_TEMP_DIR/nokeep" "$TEST_TEMP_DIR/nokeep-state" 0
assert_eq "[FN9] nothing is put back, and the result says the numbering could not be kept" "no|yes" \
    "$([[ -e "$TEST_TEMP_DIR/nokeep-state/artifacts/mk-output.json" ]] && echo yes || echo no)|$(jq -r 'if (.reason | test("numbering could not be kept")) then "yes" else "no" end' "$TEST_TEMP_DIR/nokeep-state/artifacts/hydrate-output.json" 2>/dev/null)"

# ─── FN10 ────────────────────────────────────────────────────────────────────
print_test_section "FN10: hydrate when a kept file cannot be written"
# The folder the kept files go to is made, but nothing can be written in it
# (a full disk); every other call runs for real.
mkdir -p "$TEST_TEMP_DIR/rokeep-bin"
cat > "$TEST_TEMP_DIR/rokeep-bin/mkdir" <<'MK'
#!/usr/bin/env bash
/bin/mkdir "$@" || exit
for a in "$@"; do [[ "$a" == *.keep ]] && chmod 555 "$a"; done
exit 0
MK
chmod +x "$TEST_TEMP_DIR/rokeep-bin/mkdir"
_clone "$TEST_TEMP_DIR/rokeep"
PATH="$TEST_TEMP_DIR/rokeep-bin:$PATH" _hydrate "$TEST_TEMP_DIR/rokeep" "$TEST_TEMP_DIR/rokeep-state" 0
assert_eq "[FN10] nothing is put back, and the result says the numbering could not be kept" "no|yes" \
    "$([[ -e "$TEST_TEMP_DIR/rokeep-state/artifacts/mk-output.json" ]] && echo yes || echo no)|$(jq -r 'if (.reason | test("numbering could not be kept")) then "yes" else "no" end' "$TEST_TEMP_DIR/rokeep-state/artifacts/hydrate-output.json" 2>/dev/null)"
chmod -R u+w "$TEST_TEMP_DIR/rokeep-state" 2>/dev/null

cleanup_test_env
print_test_results
exit $((FAIL > 0))
