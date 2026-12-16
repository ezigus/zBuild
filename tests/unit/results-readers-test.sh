#!/usr/bin/env bash
# tests/unit/results-readers-test.sh — a stage's results are read with its own
# reader, as its records are (decided with the user 2026-12-07; ADR-077
# amendment): its manifest declares the results it provides, by topic, and the
# reader that finds them; the engine hands the reader on, keyed by topic. A
# result shape several stages write (a PR link, a deploy result) stays shared.
#
# RS1 [change] a manifest declares the topics it provides and their reader
#             (results: provides: [...], reader: <file>), read with no process
# RS2 [change] the engine's index and hand-on carry each flow stage's results
#             reader, keyed by each topic it provides
# RS3 [change] zb_reader_load <topic> loads it (handed on, else by the manifests)
# RS4 [change] the lint refuses a results reader missing or outside its plugin
#             (and none is handed on), results with no reader, and a result
#             two stages provide
# RS6 [change] with nothing handed on, the manifests are read once a process
#             into one map of every declared reader
# RS5 [change] a finder of a single-writer result is its stage's: calling it
#             reads with the reader handed on for its topic (test-run,
#             test-timing, test-report, test-lint, test-coverage,
#             test-mutation, change-patch, review-findings, scope-manifest, issue)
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
print_test_header "a stage's results read with its own reader (#2678)"
setup_test_env "results-readers"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW ZBUILD_STAGE_READERS 2>/dev/null || true

PR="$TEST_TEMP_DIR/plugins"; mkdir -p "$PR/tool/runner/lib" "$PR/agent/user"
cat > "$PR/tool/runner/manifest.yaml" <<'EOF'
id: runner
name: runner
kind: tool
version: 1.0.0
hooks:
  run: runner_run
results:
  provides: [run-log, run-report]
  reader: lib/reader.sh
outputs:
  - id: runner_result
    path: "{artifact_dir}/runner-result.json"
    format: json
    required: true
EOF
zb_test_stage_of "$PR/tool/runner/manifest.yaml"
printf 'runner_reader_loaded() { printf loaded; }\n' > "$PR/tool/runner/lib/reader.sh"
printf 'id: user\nname: user\nkind: agent\nversion: 1.0.0\nhooks:\n  run: user_run\n' > "$PR/agent/user/manifest.yaml"
zb_test_stage_of "$PR/agent/user/manifest.yaml"

print_test_section "RS1: the declaration"
_p=""; zb_manifest_results_v _p "$PR/tool/runner/manifest.yaml" provides
assert_eq "[RS1] the topics a manifest provides" "run-log run-report" "$_p"
_r=""; zb_manifest_results_v _r "$PR/tool/runner/manifest.yaml" reader
assert_eq "[RS1] ...and their reader" "lib/reader.sh" "$_r"
_x=""; zb_manifest_results_v _x "$PR/agent/user/manifest.yaml" provides
assert_eq "[RS1] none when it declares none" "" "$_x"

print_test_section "RS2: the engine hands it on"
STATE="$TEST_TEMP_DIR/state"; mkdir -p "$STATE/artifacts"
_TPL_STAGES=(runner user)
_idx=""; _inputs_resolve_stage_v _idx user "$PR" "$STATE"
_abs="$(cd "$PR" && pwd)/tool/runner/lib/reader.sh"
assert_eq "[RS2] the index carries the results reader by topic" "$_abs|$_abs" \
    "$(jq -r '"\(.readers["run-log"] // "")|\(.readers["run-report"] // "")"' "$_idx" 2>/dev/null)"
assert_contains "[RS2] ...and the hand-on, one a line" "$_IR_READERS" "run-report=$_abs"

print_test_section "RS3: loaded by topic"
assert_eq "[RS3] zb_reader_load <topic>, by the manifests" "0|loaded" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load run-log; printf "%s|" "$?"; runner_reader_loaded' _ "$REPO_ROOT")"

print_test_section "RS4: the lint"
L="$TEST_TEMP_DIR/lr"; mkdir -p "$L/config/records" "$L/plugins/tool"
cp "$REPO_ROOT"/config/records/*.json "$L/config/records/"; cp -R "$PR/tool/runner" "$L/plugins/tool/"
sed -i.bak 's|  reader: lib/reader.sh|  reader: lib/gone.sh|' "$L/plugins/tool/runner/manifest.yaml"
assert_contains "[RS4] a results reader that is missing is refused" "$(zb_manifest_records_check "$L" 2>&1)" "results: reader lib/gone.sh"
sed -i.bak 's|  reader: lib/gone.sh|  reader: ../../../x.sh|' "$L/plugins/tool/runner/manifest.yaml"; : > "$L/x.sh"
assert_contains "[RS4] ...and one outside its plugin" "$(zb_manifest_records_check "$L" 2>&1)" "results: reader ../../../x.sh is outside its plugin"
_rv=""; zb_manifest_readers_v _rv "$L/plugins/tool/runner/manifest.yaml"
assert_eq "[RS4] ...which hands on no reader" "" "$_rv"
sed -i.bak '/  reader: /d' "$L/plugins/tool/runner/manifest.yaml"
assert_contains "[RS4] results provided with no reader are refused" "$(zb_manifest_records_check "$L" 2>&1)" "results: provides names with no reader"
cp "$PR/tool/runner/manifest.yaml" "$L/plugins/tool/runner/manifest.yaml"
zb_test_stage_of "$L/plugins/tool/runner/manifest.yaml"
mkdir -p "$L/plugins/tool/runner2/lib"; sed 's/^id: runner$/id: runner2/' "$PR/tool/runner/manifest.yaml" > "$L/plugins/tool/runner2/manifest.yaml"
zb_test_stage_of "$L/plugins/tool/runner2/manifest.yaml"
: > "$L/plugins/tool/runner2/lib/reader.sh"
_o4="$(bash "$REPO_ROOT/scripts/lib/lint-record-readers.sh" "$L" 2>&1)"
assert_contains "[RS4] a topic two stages provide is refused" "$_o4" "run-log is provided by plugins/tool/runner and plugins/tool/runner2"

print_test_section "RS5: the finders read with the stage's reader"
# A stand-in reader for each topic, defining only its finder: each finder must
# reach its own. Nothing is handed on for design-part or requirement.
_h=""
while read -r t fn; do
    printf '%s() { printf "%s-from-reader"; }\n' "$fn" "$fn" > "$TEST_TEMP_DIR/r-$t.sh"
    _h+="$t=$TEST_TEMP_DIR/r-$t.sh"$'\n'
done <<'EOF'
test-run earlier_test_run
test-timing earlier_test_timing
test-report earlier_test_report
change-patch earlier_change_patch
review-findings earlier_review_findings
scope-manifest earlier_scope_manifest
issue earlier_issue_file
issue earlier_issue_text
issue earlier_issue_text_in
test-lint earlier_test_lint
test-coverage earlier_test_coverage
test-mutation earlier_test_mutation
EOF
for t in issue; do printf 'earlier_issue_file() { printf "earlier_issue_file-from-reader"; }\nearlier_issue_text() { printf "earlier_issue_text-from-reader"; }\nearlier_issue_text_in() { printf "earlier_issue_text_in-from-reader"; }\n' > "$TEST_TEMP_DIR/r-$t.sh"; done
for fn in earlier_test_run earlier_test_timing earlier_test_report earlier_change_patch earlier_review_findings earlier_scope_manifest earlier_issue_file earlier_issue_text earlier_issue_text_in earlier_test_lint earlier_test_coverage earlier_test_mutation; do
    assert_eq "[RS5] $fn reads with the reader handed on for its topic" "$fn-from-reader" \
        "$(ZBUILD_STAGE_READERS="$_h" bash -c 'source "$1/scripts/lib/earlier-output.sh" 2>/dev/null; '"$fn"' /nowhere' _ "$REPO_ROOT" 2>/dev/null)"
done

assert_eq "[RS5] the issue text in no file is none: rc 1, nothing printed" "1|" \
    "$(bash -c 'source "$1/scripts/lib/earlier-output.sh" 2>/dev/null; o="$(earlier_issue_text_in 2>&1)"; printf "%s|%s" "$?" "$o"' _ "$REPO_ROOT")"

print_test_section "RS6: with nothing handed on, the manifests are read once"
assert_eq "[RS6] one load with no hand-on maps every declared reader, read once a process" "1|${PR//\/\//\/}/tool/runner/lib/reader.sh|${PR//\/\//\/}/tool/runner/lib/reader.sh" \
    "$(ZBUILD_PLUGINS_ROOT="$PR" bash -c 'source "$1/scripts/lib/stage-readers.sh"; zb_reader_load run-log; printf "%s|%s|%s" "${_ZB_READER_MAP_BUILT:-}" "${_ZB_READER_MAP[run-log]:-}" "${_ZB_READER_MAP[run-report]:-}"' _ "$REPO_ROOT")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
