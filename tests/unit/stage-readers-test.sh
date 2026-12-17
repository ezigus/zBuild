#!/usr/bin/env bash
# tests/unit/stage-readers-test.sh — a stage's reader of its own records is part
# of that stage, declared in its manifest, and the engine hands it to every
# stage, keyed by kind (decided with the user 2026-12-07; ADR-077 amendment).
#
# SR1 [change] a manifest declares its reader under records: (reader: <file in
#             its plugin>), read with no process
# SR2 [change] the engine's input index carries each flow stage's reader, keyed
#             by each kind the stage creates — never the shared finding — at its
#             absolute path
# SR3 [change] the dispatch hands the readers on (ZBUILD_STAGE_READERS) and
#             zb_reader_load <kind> loads the one handed on for it
# SR4 [change] with no index (a test, the command line), it finds the reader by
#             the manifests: the stage whose records: creates the kind
# SR6 [change] a self-grading run reads the run's tree's reader only where the
#             contract's libraries come from its snapshot
# SR7 [change] a reader that does not load never reads as no records: a handed
#             path may hold a space, a gone one falls back to the manifests, a
#             failed load fails every call and is named, and the dispatch runs
#             no hook of a stage whose reader did not load
# SR8 [change] the finders' readers load with the finders (earlier-output.sh)
# SR5 [change] the lint over every manifest refuses a reader that is missing or
#             outside its plugin
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" >/dev/null 2>&1
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
# shellcheck source=../../scripts/lib/stage-readers.sh
source "$REPO_ROOT/scripts/lib/stage-readers.sh"
print_test_header "a stage's reader of its records, declared and handed on (#2678)"
setup_test_env "stage-readers"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW 2>/dev/null || true

# A plugin tree: a writer whose records have their own reader, and a reader of them.
PR="$TEST_TEMP_DIR/plugins"; mkdir -p "$PR/agent/maker/lib" "$PR/agent/user"
cat > "$PR/agent/maker/manifest.yaml" <<'EOF'
id: maker
name: maker
kind: agent
id_prefix: MK
version: 1.0.0
hooks:
  run: maker_run
records:
  creates: [thing, finding]
  sees: [finding]
  reader: lib/reader.sh
outputs:
  - id: maker_records
    path: "{artifact_dir}/maker-output.json"
    format: json
    type: stage-output.json@1
    required: true
EOF
zb_test_stage_of "$PR/agent/maker/manifest.yaml"
printf 'maker_reader_loaded() { printf loaded; }\n' > "$PR/agent/maker/lib/reader.sh"
cat > "$PR/agent/user/manifest.yaml" <<'EOF'
id: user
name: user
kind: agent
version: 1.0.0
hooks:
  run: user_run
outputs:
  - id: user_result
    path: "{artifact_dir}/user-output.json"
    format: json
    required: true
EOF
zb_test_stage_of "$PR/agent/user/manifest.yaml"

print_test_section "SR1: the declaration"
_r1=""; zb_manifest_records_reader_v _r1 "$PR/agent/maker/manifest.yaml"
assert_eq "[SR1] a manifest's reader, under records:" "lib/reader.sh" "$_r1"
_r1x=""; zb_manifest_records_reader_v _r1x "$PR/agent/user/manifest.yaml"
assert_eq "[SR1] ...none when it declares none" "" "$_r1x"

print_test_section "SR2: the engine's index"
STATE="$TEST_TEMP_DIR/state"; mkdir -p "$STATE/artifacts"
_TPL_STAGES=(maker user)
_idx=""; _inputs_resolve_stage_v _idx user "$PR" "$STATE"
assert_eq "[SR2] the index carries the reader, keyed by the kind the stage creates" "$(cd "$PR" && pwd)/agent/maker/lib/reader.sh" \
    "$(jq -r '.readers.thing // ""' "$_idx" 2>/dev/null)"
assert_eq "[SR2] ...never by the shared finding" "" "$(jq -r '.readers.finding // ""' "$_idx" 2>/dev/null)"

print_test_section "SR3: handed on by the engine"
# The dispatch hands each kind's reader on in ZBUILD_STAGE_READERS: it wins
# over the manifests, and costs no process to read.
printf 'maker_reader_loaded() { printf handed; }\n' > "$TEST_TEMP_DIR/handed.sh"
assert_eq "[SR3] zb_reader_load loads the reader the engine handed on" "0|handed" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" ZBUILD_STAGE_READERS="other=/x"$'\n'"thing=$TEST_TEMP_DIR/handed.sh" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load thing; printf "%s|" "$?"; maker_reader_loaded' _ "$REPO_ROOT")"
assert_eq "[SR3] ...a kind with no reader: rc 1" "1" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load nothing; printf "%s" "$?"' _ "$REPO_ROOT")"
printf 'user_run() { printf "%%s" "${ZBUILD_STAGE_READERS-<unset>}" > "%s"; printf "{}" > "$ZBUILD_STATE_DIR/artifacts/user-output.json"; }\n' "$TEST_TEMP_DIR/seen.txt" > "$PR/agent/user/plugin.sh"
ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=user ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev.jsonl" \
    plugin_hook_call "$PR/agent/user" run user "$STATE/pipeline-state.json" >/dev/null 2>&1
assert_eq "[SR3] the dispatch hands each flow stage's reader on, kind=path" \
    "thing=$(cd "$PR" && pwd)/agent/maker/lib/reader.sh" "$(cat "$TEST_TEMP_DIR/seen.txt" 2>/dev/null)"

print_test_section "SR4: found by the manifests"
assert_eq "[SR4] with no index, the reader is found by the manifests" "0|loaded" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" bash -c 'unset ZBUILD_STAGE_INPUTS; source "$1/scripts/lib/stage-readers.sh"; zb_reader_load thing; printf "%s|" "$?"; maker_reader_loaded' _ "$REPO_ROOT")"

print_test_section "SR6: self-grading, only through the snapshot"
# A run grading itself reads a reader from its own tree only in a stage that
# loads the contract's libraries from the snapshot (ZBUILD_CONTRACT_LIB_DIR) —
# design, test, as before readers moved. A stage loading the engine's
# own libraries (pr-open, issue-acceptance) runs the engine's reader.
_WT="$TEST_TEMP_DIR/wt"; mkdir -p "$_WT/plugins/agent/maker/lib" "$TEST_TEMP_DIR/snap"
printf 'maker_reader_loaded() { printf tree; }\n' > "$_WT/plugins/agent/maker/lib/reader.sh"
cp "$REPO_ROOT"/scripts/lib/*.sh "$TEST_TEMP_DIR/snap/"   # as the run snapshots them (_runner_snapshot_contract_libs)
_sr6() { ZBUILD_PLUGINS_ROOT="$PR" ZBUILD_CONTRACT_LIB_DIR="$TEST_TEMP_DIR/snap" ZBUILD_REPO_ROOT="$_WT" \
    bash -c 'source "$1/stage-readers.sh"; zb_reader_load thing; maker_reader_loaded' _ "$1"; }
assert_eq "[SR6] loaded from the snapshot: the run's tree's reader" "tree" "$(_sr6 "$TEST_TEMP_DIR/snap")"
assert_eq "[SR6] loaded from the engine: the engine's reader" "loaded" "$(_sr6 "$REPO_ROOT/scripts/lib")"

print_test_section "SR7: a reader that does not load never reads as no records"
# The engine hands the readers one a line, so a path may hold a space; a
# handed path that is gone falls back to the manifests.
mkdir -p "$TEST_TEMP_DIR/My Root"; printf 'maker_reader_loaded() { printf spaced; }\n' > "$TEST_TEMP_DIR/My Root/r.sh"
assert_eq "[SR7] a handed path with a space loads" "spaced" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" ZBUILD_STAGE_READERS="other=/x"$'\n'"thing=$TEST_TEMP_DIR/My Root/r.sh" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load thing; maker_reader_loaded' _ "$REPO_ROOT")"
assert_eq "[SR7] a handed path that is gone falls back to the manifests" "loaded" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" ZBUILD_STAGE_READERS="thing=/gone/reader.sh" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load thing; maker_reader_loaded' _ "$REPO_ROOT")"
# A reader that fails part-way (its own guard already set) fails every time,
# named on stderr and in _ZB_READER_ERRORS.
printf '[[ -n "${_BAD_LOADED:-}" ]] && return 0\n_BAD_LOADED=1\nfalse\n' > "$TEST_TEMP_DIR/bad.sh"
_o7="$(ZBUILD_STAGE_READERS="thing=$TEST_TEMP_DIR/bad.sh" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load thing; a=$?; zb_reader_load thing; printf "%s|%s|%s" "$a" "$?" "$_ZB_READER_ERRORS"' _ "$REPO_ROOT" 2>"$TEST_TEMP_DIR/e7")"
assert_eq "[SR7] a reader that fails to load fails each call, named" "1|1| thing" "$_o7"
assert_contains "[SR7] ...and says so on stderr" "$(cat "$TEST_TEMP_DIR/e7")" "the reader for thing did not load"
# The dispatch runs no hook of a stage whose reader did not load.
mkdir -p "$PR/agent/broken"; printf 'id: broken\nname: broken\nkind: agent\nversion: 1.0.0\nhooks:\n  run: broken_run\n' > "$PR/agent/broken/manifest.yaml"
zb_test_stage_of "$PR/agent/broken/manifest.yaml"
printf 'source "%s/scripts/lib/stage-readers.sh"\nZBUILD_STAGE_READERS="thing=%s" zb_reader_load thing\nbroken_run() { printf ran > "%s"; }\n' "$REPO_ROOT" "$TEST_TEMP_DIR/bad.sh" "$TEST_TEMP_DIR/ran7" > "$PR/agent/broken/plugin.sh"
_e7="$(ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=broken ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev.jsonl" \
    plugin_hook_call "$PR/agent/broken" run broken "$STATE/pipeline-state.json" 2>&1 >/dev/null)"; _r7=$?
assert_eq "[SR7] the dispatch of a stage whose reader did not load fails, its hook not run" "1|no" \
    "$(( _r7 != 0 ))|$([[ -f "$TEST_TEMP_DIR/ran7" ]] && echo yes || echo no)"
assert_contains "[SR7] ...naming the kind" "$_e7" "could not load the reader of: thing"

print_test_section "SR8: the finders' readers load when the finders do"
# Loaded with earlier-output.sh, in the stage's own shell: a finder called in
# $( ) does not load them again, and a failure is seen by the dispatch.
assert_eq "[SR8] sourcing earlier-output.sh loads design's and intake's readers" "1|1|yes" \
    "$(env -u ZBUILD_STAGE_READERS -u ZBUILD_PLUGINS_ROOT bash -c 'source "$1/scripts/lib/earlier-output.sh"; printf "%s|%s|%s" "${_ZB_READER_DONE[design-part]:-}" "${_ZB_READER_DONE[requirement]:-}" "$([[ -n "${ZB_REQUIREMENT_JQ:-}" ]] && echo yes)"' _ "$REPO_ROOT")"

print_test_section "SR5: the lint"
mkdir -p "$TEST_TEMP_DIR/lr/config/records"; cp "$REPO_ROOT"/config/records/*.json "$TEST_TEMP_DIR/lr/config/records/"
printf '{"_doc":"x","initial":"open","states":["open"],"closed":[],"moves":[],"fields":{},"answers":["holds"]}\n' > "$TEST_TEMP_DIR/lr/config/records/thing.json"
mkdir -p "$TEST_TEMP_DIR/lr/plugins/agent"; cp -R "$PR/agent/maker" "$TEST_TEMP_DIR/lr/plugins/agent/"
sed -i.bak 's|reader: lib/reader.sh|reader: lib/missing.sh|' "$TEST_TEMP_DIR/lr/plugins/agent/maker/manifest.yaml"
_l5="$(zb_manifest_records_check "$TEST_TEMP_DIR/lr" 2>&1)"
assert_contains "[SR5] a reader that is missing is refused" "$_l5" "reader lib/missing.sh"
sed -i.bak 's|reader: lib/missing.sh|reader: ../../../config/records/thing.json|' "$TEST_TEMP_DIR/lr/plugins/agent/maker/manifest.yaml"
_l5="$(zb_manifest_records_check "$TEST_TEMP_DIR/lr" 2>&1)"
assert_contains "[SR5] ...and one outside its plugin" "$_l5" "outside its plugin"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
