#!/usr/bin/env bash
# tests/integration/records-saved-copy-test.sh — a records file that is not in
# the record standard never reaches the saved copy (audit C3, F32; ADR-067 §4,
# decided with the user 2026-12-10): after a stage, the engine's check finds
# it; the saved copy is put back in the stage's folder (none yet: the file is
# moved aside) before anything is saved, and the try is unusable — run again,
# not a broken stage that stops the run.
#
# SC1 [change] a saved copy: the stage's bad file is replaced by it
# SC2 [change] ...the try is unusable, never broken
# SC3 [change] no saved copy yet: the bad file is moved aside, the try unusable
# SC4 [guard]  a records file in the standard is kept: the try is complete
# SC5 [change] a second one from the stage in the run: it broke — retried once,
#              never taken as done with its records set aside (write-boundary's
#              rule, ADR-058 C12: the first offence in a run is retried)
# SC6 [change] a sound try after a bad one is complete: the put-back is that
#              try's alone (review on C3)
# SC7 [change] a try that exits non-zero, or says it did not finish, is checked
#              too: its bad file never reaches the saved copy (review on C3)
# SC9 [guard]  the count is the run's, not consecutive tries': bad, sound, bad —
#              the second bad one broke (write-boundary's rule; review on C3)
# SC8 [change] two stages that run one plugin (a map's lenses, ADR-054) are
#              judged each on its own: one's first offence is no other's second
#
# One try each, through the dispatch's own call (_plugin_hook_call_once); the
# saved copy is made by the engine's own saver (_artifact_persist_keep_saved).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

print_test_header "a bad records file never reaches the saved copy (audit C3)"
setup_test_env "records-saved-copy"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
zb_test_record_stages sc:SC:finding

JOB="$TEST_TEMP_DIR/state/runs/sc"; SF="$JOB/pipeline-state.json"; ART="$JOB/artifacts"
mkdir -p "$ART" "$JOB/runtime"; echo '{}' > "$SF"
export ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=sc ZBUILD_STAGE_TRY=1

# A stage that writes its result and, when SC_BAD is set, a records file that
# is not in the standard (its records not a list).
FX="$TEST_TEMP_DIR/plugins/sc"; mkdir -p "$FX"
# shellcheck disable=SC2016  # ${artifact_dir} is the manifest's, filled at dispatch
printf 'id: sc\nname: sc\nkind: agent\nversion: 0.0.1\nid_prefix: SC\nhooks:\n  run: sc_run\nprovides:\n  output: 1\nrecords:\n  creates: [finding]\noutputs:\n  - id: sc_output\n    path: ${artifact_dir}/sc-output.json\n    type: stage-output.json@1\n    required: true\n    primary: true\n' > "$FX/manifest.yaml"
zb_test_stage_of "$FX/manifest.yaml"
cat > "$FX/plugin.sh" <<PEOF
sc_run() {
    source "$REPO_ROOT/scripts/lib/stage-result.sh"
    local s="\${ZBUILD_CURRENT_STAGE:-sc}"
    stage_result_write "$ART/\$s-output.json" "\${SC_OUTCOME:-pass}" ok
    [[ -z "\${SC_BAD:-}" ]] || printf '{"records": "not a list"}\n' > "$ART/\$s-output.json"
    return "\${SC_RC:-0}"
}
PEOF
# _try [stage] / _disp [stage] — a try of the stage (sc), and what it came to.
_try() { RC=0; _plugin_hook_call_once "$FX" run "${1:-sc}" "$SF" 2>"$TEST_TEMP_DIR/stderr.txt" || RC=$?; }
_disp() { runner_read_stage_disposition "$JOB" "$ZBUILD_STAGES_ROOT/${1:-sc}.yaml" "${1:-sc}" "$RC" "" 0 2>/dev/null; }
_good() { rm -f "$ART/sc-output.json"; _i=""; zb_rec_new_v _i "$ART/sc-output.json" sc finding SCONE "a finding" '{}' >/dev/null 2>&1; }

print_test_section "SC1/SC2: a saved copy is put back"
_good; _artifact_persist_keep_saved "$JOB"
_saved="$(cat "$JOB/saved/sc-output.json")"
SC_BAD=1 _try
assert_eq "[SC1] the stage's bad records file is replaced by the saved copy" "$_saved" "$(cat "$ART/sc-output.json" 2>/dev/null)"
assert_eq "[SC2] the try is unusable (run again), never broken" "unusable" "$(_disp)"
_artifact_persist_keep_saved "$JOB"
assert_eq "[SC1] ...so the next save keeps the sound copy" "$_saved" "$(cat "$JOB/saved/sc-output.json")"

print_test_section "SC3: no saved copy yet"
rm -rf "$JOB/saved" "$JOB/runtime"; mkdir -p "$JOB/runtime"
SC_BAD=1 _try
assert_file_not_exists "[SC3] the bad file is no longer the stage's records file" "$ART/sc-output.json"
assert_eq "[SC3] ...it is moved aside, kept to read" '{"records": "not a list"}' "$(cat "$ART/sc-output.json.unusable" 2>/dev/null)"
assert_eq "[SC3] the try is unusable" "unusable" "$(_disp)"

print_test_section "SC5: a second bad try in a row"
SC_BAD=1 _try
assert_eq "[SC5] the stage broke: its records could not be used twice in a row" "broken" "$(_disp)"
assert_eq "[SC5] ...the bad file is still kept out of the records" "no" "$([[ -e "$ART/sc-output.json" ]] && echo yes || echo no)"

print_test_section "SC4: a sound records file is kept"
rm -rf "$JOB/runtime" "$ART/sc-output.json.unusable"; mkdir -p "$JOB/runtime"
# #2754: its records part, which its verdict, written by the try, comes before.
_rp() { jq -c '{by, next, records, answers}' "$ART/sc-output.json" 2>/dev/null; }
_good; _before="$(_rp)"
_try
assert_eq "[SC4] kept as written" "$_before" "$(_rp)"
assert_eq "[SC4] the try is complete" "complete" "$(_disp)"

print_test_section "SC6: a sound try after a bad one"
rm -rf "$JOB/runtime" "$JOB/saved" "$ART"/sc-output.json*; mkdir -p "$JOB/runtime"
SC_BAD=1 _try
_good; _try
assert_eq "[SC6] the sound try is complete, not unusable" "complete" "$(_disp)"

print_test_section "SC7: a try that exits non-zero or did not finish"
for _how in "SC_RC=1" "SC_OUTCOME=timed_out"; do
    rm -rf "$JOB/runtime" "$JOB/saved" "$ART"/sc-output.json*; mkdir -p "$JOB/runtime"
    _good; _artifact_persist_keep_saved "$JOB"; _saved="$(cat "$JOB/saved/sc-output.json")"
    export "${_how?}" SC_BAD=1; _try; unset SC_RC SC_OUTCOME SC_BAD
    _artifact_persist_keep_saved "$JOB"
    assert_eq "[SC7] $_how: the saved copy still holds the sound records" "$_saved" "$(cat "$JOB/saved/sc-output.json")"
done

print_test_section "SC9: bad, sound, bad"
rm -rf "$JOB/runtime" "$JOB/saved" "$ART"/sc-output.json*; mkdir -p "$JOB/runtime"
SC_BAD=1 _try; _good; _try; SC_BAD=1 _try
assert_eq "[SC9] the stage's second bad records file in the run: it broke" "broken" "$(_disp)"

print_test_section "SC8: two stages that run one plugin"
for _s in sc-red:SR sc-blue:SB; do
    sed -e "s|^id: sc$|id: ${_s%:*}|" -e "s|^id_prefix: SC|id_prefix: ${_s#*:}|" -e "s|/sc-|/${_s%:*}-|" \
        "$ZBUILD_STAGES_ROOT/sc.yaml" > "$ZBUILD_STAGES_ROOT/${_s%:*}.yaml"
done
unset ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN
rm -rf "$JOB/runtime" "$JOB/saved" "$ART"/sc-*records.json*; mkdir -p "$JOB/runtime"
SC_BAD=1 _try sc-red; _red="$(_disp sc-red)"
SC_BAD=1 _try sc-blue
assert_eq "[SC8] each stage's first offence is unusable, neither broken" "unusable|unusable" "$_red|$(_disp sc-blue)"
assert_eq "[SC8] ...and one stage's try leaves the other's mark" "unusable" "$(_disp sc-red)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
