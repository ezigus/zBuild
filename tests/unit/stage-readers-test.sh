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
    path: "{artifact_dir}/maker-records.json"
    format: json
    type: records.json@2
    required: true
EOF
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
    path: "{artifact_dir}/user-result.json"
    format: json
    required: true
EOF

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
    "$(ZBUILD_PLUGINS_ROOT="$PR" ZBUILD_STAGE_READERS="other=/x thing=$TEST_TEMP_DIR/handed.sh" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load thing; printf "%s|" "$?"; maker_reader_loaded' _ "$REPO_ROOT")"
assert_eq "[SR3] ...a kind with no reader: rc 1" "1" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load nothing; printf "%s" "$?"' _ "$REPO_ROOT")"
printf 'user_run() { printf "%%s" "${ZBUILD_STAGE_READERS-<unset>}" > "%s"; printf "{}" > "$ZBUILD_STATE_DIR/artifacts/user-result.json"; }\n' "$TEST_TEMP_DIR/seen.txt" > "$PR/agent/user/plugin.sh"
ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=user ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev.jsonl" \
    plugin_hook_call "$PR/agent/user" run user "$STATE/pipeline-state.json" >/dev/null 2>&1
assert_eq "[SR3] the dispatch hands each flow stage's reader on, kind=path" \
    "thing=$(cd "$PR" && pwd)/agent/maker/lib/reader.sh" "$(cat "$TEST_TEMP_DIR/seen.txt" 2>/dev/null)"

print_test_section "SR4: found by the manifests"
assert_eq "[SR4] with no index, the reader is found by the manifests" "0|loaded" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" bash -c 'unset ZBUILD_STAGE_INPUTS; source "$1/scripts/lib/stage-readers.sh"; zb_reader_load thing; printf "%s|" "$?"; maker_reader_loaded' _ "$REPO_ROOT")"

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
