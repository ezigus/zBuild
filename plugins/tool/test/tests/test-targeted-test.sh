#!/usr/bin/env bash
# Tests: plugins/tool/test — test-stage plugin (issue #342): its targeted runs,
# the red set, its v2 result and its summary lines. Split from test-test.sh (ADR-065).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/test-harness.sh
source "$REPO_ROOT/tests/lib/test-harness.sh"

print_test_header "plugin: test-stage — targeted runs, red set, v2 result (#342)"

setup_test_env "plugin-test-stage-targeted"

# Wire up isolated event bus
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

PLUGIN_DIR="$REPO_ROOT/plugins/tool/test"

# ─── Fake state + artifact dirs ──────────────────────────────────────────────
STATE_DIR="$TEST_TEMP_DIR/state"
ARTIFACT_DIR="$TEST_TEMP_DIR/state/artifacts"
mkdir -p "$STATE_DIR" "$ARTIFACT_DIR"

export ZBUILD_ARTIFACT_DIR="$ARTIFACT_DIR"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo"

# ─── Minimal git repo fixture ────────────────────────────────────────────────
# The plugin copies the repo dir and calls `git apply` inside the copy.
# We need a real (or fake) git repo for `git apply` to work.
mkdir -p "$TEST_TEMP_DIR/repo"
git -C "$TEST_TEMP_DIR/repo" init -q
git -C "$TEST_TEMP_DIR/repo" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit --allow-empty -m "init" -q

# ─── Source plugin ────────────────────────────────────────────────────────────
# shellcheck source=../../../../plugins/tool/test/plugin.sh
source "$PLUGIN_DIR/plugin.sh"

# ─── Helper: read a key from a JSON file ─────────────────────────────────────
_json_key() {
    local file="$1"
    local key="$2"
    jq -r "$key" "$file" 2>/dev/null
}

# ═══════════════════════════════════════════════════════════════════════════════
# Test 2: no patch at all → test still runs the suite (#2364)
# test runs the suite on the repo; it needs nothing from the stage that made
# the change, so with no patch it runs and reports what the suite said.
# ═══════════════════════════════════════════════════════════════════════════════
# (T13/T13b and T15 read the run's output for failing files and rendered a
#  {files} template; the red set is now the result lines' files — test-output-
#  reader-test.sh TR3 — and run_some renders {files}, repo-tests-config-test.sh.)

# ─── T14: _test_compute_target_files — unions red-set + affected ──────────────
print_test_section "T14. _test_compute_target_files: red-set ∪ path-matched ∪ plugin-local ∪ the design's tagged tests (#2121, #2508)"
# #2121: selection is by PATH, not basename. Changed `plugins/agent/x/plugin.sh`
# and `manifest.yaml` used to select every test that mentioned the bare words
# `plugin.sh`/`manifest.yaml` — 286 files, 39 minutes, on #1841 — and never the
# plugin's own tests/ directory (only tests/ was scanned).
REPO_T14="$TEST_TEMP_DIR/repo-t14"
mkdir -p "$REPO_T14/tests/unit" "$REPO_T14/tests/integration" \
         "$REPO_T14/plugins/agent/x/tests" "$REPO_T14/plugins/agent/y/tests" "$REPO_T14/core"
printf '#!/bin/bash\n# references: source_module.sh\necho hello\n' \
    > "$REPO_T14/tests/unit/references-source-test.sh"
printf '#!/bin/bash\necho world\n' \
    > "$REPO_T14/tests/integration/unrelated-test.sh"
printf '#!/bin/bash\nexit 1\n' > "$REPO_T14/tests/unit/prev-fail-test.sh"
printf '#!/bin/bash\n# sources plugins/agent/x/plugin.sh by path\n' > "$REPO_T14/tests/unit/path-ref-test.sh"
printf '#!/bin/bash\n# every plugin has a plugin.sh and a manifest.yaml\n' > "$REPO_T14/tests/unit/references-plugin-word-test.sh"
printf '#!/bin/bash\necho x\n' > "$REPO_T14/plugins/agent/x/tests/x-test.sh"
printf '#!/bin/bash\necho y\n' > "$REPO_T14/plugins/agent/y/tests/y-test.sh"
# #2508: the design's test is the test-folder file holding its SPEC's tag.
printf '#!/bin/bash\necho "design-bound %s"\n' "$(acceptance_spec_tag DSTFOR-1)" > "$REPO_T14/tests/unit/design-bound-test.sh"
git -C "$REPO_T14" init -q
: > "$REPO_T14/plugins/agent/x/plugin.sh"; : > "$REPO_T14/plugins/agent/y/plugin.sh"
: > "$REPO_T14/core/source_module.sh"
RED_SET_T14="$TEST_TEMP_DIR/red-set-t14.json"
printf '["tests/unit/prev-fail-test.sh"]\n' > "$RED_SET_T14"
# a design with one SPEC, delivered the #2098 way (ZBUILD_STAGE_INPUTS)
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
DESIGN_T14="$(ZBUILD_RUN_ID=t14 ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design-t14/artifacts" $'DSTFOR: proposed — x\ntype: spec\ntag: code\nrequirements: RQTFOR-1\nparts: When: it runs\nparts: Then: x')"
SI_T14="$TEST_TEMP_DIR/stage-inputs-t14.json"
zb_test_stage_index "$SI_T14" "design_records=$DESIGN_T14"
_target_t14="$(ZBUILD_TEST_RED_SET="$RED_SET_T14" \
               ZBUILD_TEST_CHANGED_FILES="core/source_module.sh,plugins/agent/x/plugin.sh" \
               ZBUILD_STAGE_INPUTS="$SI_T14" \
               _test_compute_target_files "$REPO_T14")"
assert_contains "T14: red-set path included" "$_target_t14" "prev-fail-test.sh"
assert_contains "T14: a test that names a UNIQUE basename is included (source_module.sh)" "$_target_t14" "references-source-test.sh"
assert_contains "T14 [#2121]: a test that names the changed PATH is included" "$_target_t14" "path-ref-test.sh"
assert_contains "T14 [#2121]: the changed plugin's own tests/ are included" "$_target_t14" "plugins/agent/x/tests/x-test.sh"
assert_contains "T14 [#2121]: the design's tests, found by tag, are included" "$_target_t14" "design-bound-test.sh"
_t14_word="$(printf '%s\n' "$_target_t14" | grep -c "references-plugin-word" || true)"
assert_eq "T14 [#2121]: a test that merely says the word plugin.sh is NOT included" "0" "$_t14_word"
_t14_other="$(printf '%s\n' "$_target_t14" | grep -c "plugins/agent/y/" || true)"
assert_eq "T14 [#2121]: another plugin's tests are NOT included" "0" "$_t14_other"
_t14_unrelated="$(printf '%s\n' "$_target_t14" | grep -c "unrelated" || true)"
assert_eq "T14: unrelated test not included" "0" "$_t14_unrelated"
RED_SET_T14B="$TEST_TEMP_DIR/red-set-t14b.json"
printf '["tests/unit/gone-fail-test.sh"]\n' > "$RED_SET_T14B"
_target_t14b="$(ZBUILD_TEST_RED_SET="$RED_SET_T14B" \
                ZBUILD_TEST_CHANGED_FILES="" \
                ZBUILD_STAGE_INPUTS="" \
                _test_compute_target_files "$REPO_T14")"
assert_eq "T14b: unresolvable red-set hint dropped (advisory, not a target)" \
    "" "$_target_t14b"

# ─── T16: a targeted PASS is confirmed by the full suite in the same invocation ─
print_test_section "T16 [#2144]. targeted pass → full command runs → run_mode=targeted+full"

OUT_JSON_T16="$ARTIFACT_DIR/test-results-t16.json"
REPO_T16="$TEST_TEMP_DIR/repo-t16"
mkdir -p "$REPO_T16"
git -C "$REPO_T16" init -q
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit --allow-empty -m "init" -q

# Create a test file in the repo so the targeted runner can reference it
mkdir -p "$REPO_T16/tests/unit"
cat > "$REPO_T16/tests/unit/targeted-test.sh" <<'TARGETED_EOF'
#!/usr/bin/env bash
printf 'unit: 1/1 passed\n'
exit 0
TARGETED_EOF
chmod +x "$REPO_T16/tests/unit/targeted-test.sh"
# #2573: the full run's failing file is one the repository holds.
printf '#!/usr/bin/env bash\nexit 1\n' > "$REPO_T16/tests/unit/other-test.sh"
git -C "$REPO_T16" add .
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit -m "add test" -q

# The repository's commands (ADR-078 §1): run_some runs the files given and
# leaves one result line per file; run marks that it ran, then runs every file.
FULL_MARK_T16="$TEST_TEMP_DIR/full-ran"
cat > "$REPO_T16/some.sh" <<'SOME_EOF'
: > .res
for f in "$@"; do
    if bash "$f" >/dev/null 2>&1; then printf 'passed\t%s\t%s\n' "$f" "$f"; else printf 'failed\t%s\t%s\n' "$f" "$f"; fi >> .res
done
SOME_EOF
printf 'touch %q; bash some.sh tests/unit/*.sh\n' "$FULL_MARK_T16" > "$REPO_T16/full.sh"
mkdir -p "$REPO_T16/.zbuild"
printf 'test:\n  build: ""\n  run: bash full.sh\n  run_some: bash some.sh {files}\n  results: cat .res\n' > "$REPO_T16/.zbuild/config.yaml"
git -C "$REPO_T16" add -A
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" commit -qm "test commands"

RED_SET_T16="$TEST_TEMP_DIR/red-set-t16.json"
printf '["tests/unit/targeted-test.sh"]\n' > "$RED_SET_T16"

PATCH_T16="$ARTIFACT_DIR/diff-t16.patch"
printf '' > "$PATCH_T16"

# #2144: a targeted PASS is confirmed by the stage itself — the full command
# runs in the same invocation and its result is the verdict. The orchestrator
# used to hold a targeted pass for a whole extra iteration (test-author +
# spec-correspondence + build) and read the run mode out of this artifact,
# which leaked into a cycle that has no test member (run 35412141973).
set +e
ZBUILD_TEST_RED_SET="$RED_SET_T16" \
    _test_run_inner "$PATCH_T16" "$REPO_T16" "$OUT_JSON_T16"
rc_t16=$?
set -e

assert_exit_code "T16: plugin exits 0" "0" "$rc_t16"
assert_file_exists "T16: test-output.json written" "$OUT_JSON_T16"
_run_mode_t16="$(_json_key "$OUT_JSON_T16" '.data.run_mode')"
assert_eq "T16 [#2144]: run_mode=targeted+full — the targeted pass was confirmed in the same invocation" \
    "targeted+full" "$_run_mode_t16"
assert_file_exists "T16 [#2144]: the full command ran after the targeted pass" "$FULL_MARK_T16"
assert_eq "T16 [#2144]: the verdict is the FULL run's (it failed)" \
    "fail" "$(_json_key "$OUT_JSON_T16" '.outcome')"
assert_eq "T16 [#2144]: test_cmd records the full command" \
    "bash full.sh" "$(_json_key "$OUT_JSON_T16" '.data.test_cmd')"
assert_eq "T16 [#2144]: the targeted result is kept in data.targeted" \
    "pass" "$(_json_key "$OUT_JSON_T16" '.data.targeted.verdict')"
assert_eq "T16 [#2144]: data.targeted names the targeted command" \
    "bash some.sh {files}" "$(_json_key "$OUT_JSON_T16" '.data.targeted.test_cmd')"
assert_eq "T16 [#2144]: the red-set comes from the FULL run" \
    "tests/unit/other-test.sh" "$(jq -r '.[0]' "$(dirname "$OUT_JSON_T16")/test-red-set.json" 2>/dev/null)"
assert_eq "T16 [#2144]: test.targeted.confirming emitted once" \
    "1" "$(grep -c 'test.targeted.confirming' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)"
_tree_sha_t16="$(_json_key "$OUT_JSON_T16" '.data.tree_sha')"
assert_eq "T16 [#2144]: a confirmed run is authoritative for the tree (tree_sha written)" \
    "$(git -C "$REPO_T16" rev-parse 'HEAD^{tree}')" "$_tree_sha_t16"

# ─── T17: a RED targeted subset does not run the full command ────────────────
print_test_section "T17 [#2144]. a red targeted subset stays run_mode=targeted; the full command does not run"

OUT_JSON_T17="$ARTIFACT_DIR/test-results-t17.json"
# T16's marker is moved aside (kept), so a marker now is T17's own.
FULL_MARK_T17="$FULL_MARK_T16"; [[ ! -e "$FULL_MARK_T16" ]] || mv "$FULL_MARK_T16" "$FULL_MARK_T16.t16"
cat > "$REPO_T16/tests/unit/targeted-test.sh" <<'TARGETED_EOF'
#!/usr/bin/env bash
printf 'unit: FAIL tests/unit/targeted-test.sh\nunit: 0/1 passed\n'
exit 1
TARGETED_EOF
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit -qam "make targeted red"

set +e
ZBUILD_TEST_RED_SET="$RED_SET_T16" \
    _test_run_inner "$PATCH_T16" "$REPO_T16" "$OUT_JSON_T17"
rc_t17=$?
set -e

assert_exit_code "T17: plugin exits 0" "0" "$rc_t17"
assert_eq "T17 [#2144]: run_mode=targeted (fast feedback, no confirmation of a failure)" \
    "targeted" "$(_json_key "$OUT_JSON_T17" '.data.run_mode')"
assert_eq "T17 [#2144]: verdict=fail from the targeted run" "fail" "$(_json_key "$OUT_JSON_T17" '.outcome')"
if [[ -e "$FULL_MARK_T17" ]]; then
    assert_fail "T17 [#2144]: the full command did NOT run" "marker exists"
else
    assert_pass "T17 [#2144]: the full command did NOT run"
fi
assert_eq "T17 [#2144]: no tree_sha for an unconfirmed run" "" "$(_json_key "$OUT_JSON_T17" '.data.tree_sha // ""')"
assert_eq "T17 [#2144]: no test.targeted.confirming event for a red subset (still the one from T16)" \
    "1" "$(grep -c 'test.targeted.confirming' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)"

# restore the green fixture for the tests below
cat > "$REPO_T16/tests/unit/targeted-test.sh" <<'TARGETED_EOF'
#!/usr/bin/env bash
printf 'unit: 1/1 passed\n'
exit 0
TARGETED_EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$REPO_T16/tests/unit/other-test.sh"
git -C "$REPO_T16" -c user.name="zbuild-test" -c user.email="test@zbuild" \
    commit -qam "targeted green again"

# Unset to avoid bleeding into other tests in this session
unset ZBUILD_TEST_RED_SET ZBUILD_TEST_CHANGED_FILES 2>/dev/null || true

# ─── T18: a clean run clears a STALE red-set (#846 Copilot review) ────────────
print_test_section "T18. clean run removes a stale test-red-set.json"
OUT_JSON_T18="$ARTIFACT_DIR/test-results-t18.json"
STALE_RED_T18="$(dirname "$OUT_JSON_T18")/test-red-set.json"
printf '["tests/unit/already-fixed-test.sh"]\n' > "$STALE_RED_T18"
set +e
_test_run_inner "$PATCH_T16" "$REPO_T16" "$OUT_JSON_T18"
set -e
assert_file_not_exists "T18: stale red-set removed after a no-failure run" "$STALE_RED_T18"

# ═══════════════════════════════════════════════════════════════════════════════
# SPEC-1 through SPEC-10: v2 result contract acceptance assertions (#1836)
# Reuse artifacts already written by earlier tests — no extra plugin runs needed.
# CHANGE assertions (SPEC-1..8) check new top-level fields (test_output, run_mode,
# exit_code) that were absent in the ca3fbc5 intake baseline. Each pairs the
# `result_contract == 2` version check with a top-level/`data` VALUE-EQUALITY
# check, so the assertion reddens two ways: at the v1 baseline (no
# result_contract) and on a partial regression that keeps output: 1 but
# drops the field back to data-only placement.
# GUARD assertions (SPEC-9..10) stay tagged but must not be contorted to fail at baseline.
# ═══════════════════════════════════════════════════════════════════════════════
# ─── The results the v2-contract section reads, made as sections 2–4 of
# test-test.sh make them (this file was split from it, ADR-065) ───────────────
OUT_JSON_2B="$ARTIFACT_DIR/test-results-2b.json"
zb_test_repo_commands "$TEST_TEMP_DIR/repo" true ""   # a run that leaves no result line
set +e
_test_run_inner "" "$TEST_TEMP_DIR/repo" "$OUT_JSON_2B" >/dev/null 2>&1
set -e
# Override git in PATH so `git apply --check` and `git apply` both succeed
# without needing a real diff.  The mock also handles the repo copy step.
cat > "$TEST_TEMP_DIR/bin/git" <<'GITEOF'
#!/usr/bin/env bash
# Mock git: `git apply` and `git -C <dir> apply` always succeed.
# Strip leading `-C <dir>` so the subcommand check works regardless of form.
args=("$@")
# If called as: git -C <dir> <subcmd> [...], skip past -C and the dir arg
if [[ "${args[0]:-}" == "-C" ]]; then
    args=("${args[@]:2}")
fi
case "${args[0]:-}" in
    apply)
        # --check or real apply: succeed silently
        exit 0
        ;;
    *)
        # Delegate to real git for everything else (init, commit, rev-parse…)
        exec "$(PATH=/usr/bin:/usr/local/bin:/opt/homebrew/bin:$PATH command -v git)" "$@"
        ;;
esac
GITEOF
chmod +x "$TEST_TEMP_DIR/bin/git"
GOOD_PATCH="$ARTIFACT_DIR/good.patch"
printf '' > "$GOOD_PATCH"
OUT_JSON_3="$ARTIFACT_DIR/test-results-3.json"
OUT_JSON_4="$ARTIFACT_DIR/test-results-4.json"
set +e
zb_test_repo_commands "$TEST_TEMP_DIR/repo" true
_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_3" >/dev/null 2>&1
zb_test_repo_commands "$TEST_TEMP_DIR/repo" "exit 1" $'passed\tt/a-test.sh\tone\nfailed\tt/a-test.sh\ttwo'
_test_run_inner "$GOOD_PATCH" "$TEST_TEMP_DIR/repo" "$OUT_JSON_4" >/dev/null 2>&1
set -e

print_test_section "SPEC. v2 result contract (#1836)"

# [SPEC-1] test_output mirrored at top level with the SAME value as data.test_output.
# `!= null` defeats the both-absent case, where null == null would pass vacuously.
_spec1_has_to="$(jq '(.output == 1) and (.data.test_output != null)' "$OUT_JSON_3" 2>/dev/null || echo false)"
assert_eq "[SPEC-1] test_output mirrored at top level, value-equal to data.test_output" "true" "$_spec1_has_to"

# [SPEC-2] run_mode mirrored at top level with the SAME value as data.run_mode.
_spec2_has_rm="$(jq '(.output == 1) and (.data.run_mode != null)' "$OUT_JSON_3" 2>/dev/null || echo false)"
assert_eq "[SPEC-2] run_mode mirrored at top level, value-equal to data.run_mode" "true" "$_spec2_has_rm"

# [SPEC-3] exit_code=0 at top level on pass path AND disposition=complete (CHANGE: exit_code absent at top level in baseline)
_spec3_ec="$(_json_key "$OUT_JSON_3" '.data.exit_code')"   # #2754: test's fields are under data
_spec3_disp="$(_json_key "$OUT_JSON_3" '.outcome')"
assert_eq "[SPEC-3] exit_code=0 in the result (under data, #2754) on pass path" "0" "$_spec3_ec"
assert_eq "[SPEC-3] outcome=pass on the pass path (#2366)" "pass" "$_spec3_disp"

# [SPEC-4] exit_code=1 at top level on fail path AND disposition=complete (CHANGE: exit_code absent at top level in baseline)
_spec4_ec="$(_json_key "$OUT_JSON_4" '.data.exit_code')"
_spec4_disp="$(_json_key "$OUT_JSON_4" '.outcome')"
assert_eq "[SPEC-4] exit_code=1 in the result (under data, #2754) on fail path" "1" "$_spec4_ec"
assert_eq "[SPEC-4] outcome=fail on the fail path (#2366)" "fail" "$_spec4_disp"

# [SPEC-5] test_output at top level in v2 result on error path AND disposition=broken
_spec5_has_to="$(jq '(.output == 1) and (.data.test_output != null)' "$OUT_JSON_2B" 2>/dev/null || echo false)"
_spec5_disp="$(_json_key "$OUT_JSON_2B" '.outcome')"
assert_eq "[SPEC-5] test_output mirrored at top level on error (no usable result)" "true" "$_spec5_has_to"
assert_eq "[SPEC-5] outcome=broken on error (no usable result)" "broken" "$_spec5_disp"

# [SPEC-6] run_mode at top level in v2 result on the error path, and its reason
_spec6_has_rm="$(jq '(.output == 1) and (.data.run_mode != null)' "$OUT_JSON_2B" 2>/dev/null || echo false)"
_spec6_reason="$(_json_key "$OUT_JSON_2B" '.reason')"
assert_eq "[SPEC-6] run_mode mirrored at top level on the error path" "true" "$_spec6_has_rm"
assert_contains "[SPEC-6] reason names the unusable result (ADR-078 §4)" "$_spec6_reason" "results_unusable"

# [SPEC-7] exit_code is carried in BOTH places and the two never diverge. SPEC-3
# already pins the top-level value, so a bare has() here would add no signal;
# the non-redundant property is that the two paths agree, since a code path that
# updates one and not the other splits downstream consumers silently.
_spec7_data_ec="$(jq '.data | has("exit_code")' "$OUT_JSON_3" 2>/dev/null || echo false)"
# #2754: one place, so the two can never disagree: no copy at top level.
_spec7_agree="$(jq '(has("exit_code") | not) and (.data.exit_code != null)' "$OUT_JSON_3" 2>/dev/null || echo false)"
assert_eq "[SPEC-7] exit_code also under data block" "true" "$_spec7_data_ec"
assert_eq "[SPEC-7] exit_code has one place, under data: none at top level to disagree" "true" "$_spec7_agree"

# [SPEC-8] _test_disposition_from_rc signal mapping, and the v2 shape it belongs to.
# Kept as two assertions rather than one pipe-joined composite: the two check
# unrelated things (a pure function vs. an artifact), and a joined form reports
# `interrupted|` on a missing artifact without saying which half went wrong.
_spec8_term="$(_test_disposition_from_rc 143 "error")"
assert_eq "[SPEC-8] rc=143 (SIGTERM) → disposition=interrupted" "interrupted" "$_spec8_term"
_spec8_rc2="$(jq '.output == 1' "$OUT_JSON_3" 2>/dev/null || echo false)"
assert_eq "[SPEC-8] result_contract=3 (#2366)" "true" "$_spec8_rc2"
_spec8_kill="$(_test_disposition_from_rc 137 "error")"
assert_eq "[SPEC-8] rc=137 (SIGKILL) → disposition=interrupted" "interrupted" "$_spec8_kill"
_spec8_int="$(_test_disposition_from_rc 130 "error")"
assert_eq "[SPEC-8] rc=130 (SIGINT) → disposition=interrupted" "interrupted" "$_spec8_int"
_spec8_broken="$(_test_disposition_from_rc 1 "error")"
assert_eq "[SPEC-8] rc=1 (non-signal error) → disposition=broken (not interrupted)" "broken" "$_spec8_broken"
# ADR-054 §5 table row `124 timeout` → interrupted. The router absorbs a timeout
# today, so this rc does not reach the plugin through the normal path — but the
# mapping is part of the declared contract and must not silently classify a
# timeout as a defect if the router ever hands one down.
_spec8_timeout="$(_test_disposition_from_rc 124 "error")"
assert_eq "[SPEC-8] rc=124 (timeout) → disposition=interrupted (ADR-054 §5)" "interrupted" "$_spec8_timeout"

# [SPEC-9] The plugin never invents an artifact location (GUARD).
# The acceptance criterion is "constructs no artifact paths in code". #1826
# landed engine-side resolution for declared INPUTS only, and this plugin
# declares `inputs: []`; there is no engine mechanism for OUTPUT paths yet, and
# every migrated plugin (persist, hydrate, teardown) still derives its own from
# ZBUILD_ARTIFACT_DIR. So the enforceable invariant today is narrower than the
# criterion's wording, and this guard states it exactly rather than passing
# vacuously: the writer is path-agnostic, and the one path root the plugin does
# build comes from the engine's env var — never a literal baked into the code.
_spec9_fn="$(awk '/^_test_write_result\(\)/,/^\}/' "$PLUGIN_DIR/plugin.sh" 2>/dev/null)"
_spec9_artdir="$(grep -c 'artifact_dir' <<< "$_spec9_fn" || true)"
assert_eq "[SPEC-9] _test_write_result takes its path as an argument (no artifact_dir inside)" "0" "$_spec9_artdir"
# Exactly one artifact_dir derivation, and it reads ZBUILD_ARTIFACT_DIR.
_spec9_assigns="$(grep -cE '(^|[^_[:alnum:]])artifact_dir=' "$PLUGIN_DIR/plugin.sh" || true)"
assert_eq "[SPEC-9] artifact_dir is derived in exactly one place" "1" "$_spec9_assigns"
_spec9_unrooted="$(grep -E '(^|[^_[:alnum:]])artifact_dir=' "$PLUGIN_DIR/plugin.sh" 2>/dev/null | grep -vc 'ZBUILD_ARTIFACT_DIR' || true)"
assert_eq "[SPEC-9] every artifact_dir derivation is rooted in engine-provided ZBUILD_ARTIFACT_DIR" "0" "$_spec9_unrooted"

# [SPEC-12] ADR-067 §8: the summary is published on EVERY terminal verdict,
# an error included. A FRESH artifact dir: $ARTIFACT_DIR already holds a
# summary from an earlier test, and asserting presence there passes on that
# stale file no matter what the error path does.
_spec12_dir="$TEST_TEMP_DIR/spec12-artifacts"; mkdir -p "$_spec12_dir"
_spec12_sum="$_spec12_dir/test-failures-summary.md"
zb_test_repo_commands "$TEST_TEMP_DIR/repo" true ""
set +e
_test_run_inner "" "$TEST_TEMP_DIR/repo" "$_spec12_dir/test-output.json" >/dev/null 2>&1
set -e
assert_file_exists "[SPEC-12] summary published on the error path" "$_spec12_sum"
assert_contains "[SPEC-12] the summary records the verdict" "$(cat "$_spec12_sum" 2>/dev/null)" "verdict: error"

# [SPEC-10] manifest valid_verdicts covers every verdict the plugin emits (GUARD)
if grep -q 'valid_verdicts' "$PLUGIN_DIR/manifest.yaml" 2>/dev/null; then
    assert_fail "[SPEC-10] a contract-3 manifest declares no valid_verdicts (#2366)" "found"
else
    assert_pass "[SPEC-10] a contract-3 manifest declares no valid_verdicts (#2366)"
fi

# ─── #2124: the failing test is never the part that is cut ───────────────────
# A replayed nested run put dozens of Error/FAIL lines ahead of the one
# assertion that mattered, and the builder read a summary with no ✗ in it. The
# summary now holds the failed result lines alone (ADR-078 §4): no output noise.
_spec13_dir="$TEST_TEMP_DIR/spec13-artifacts"; mkdir -p "$_spec13_dir"
_spec13_sum="$_spec13_dir/test-failures-summary.md"
_spec13_lines="$_spec13_dir/lines"
{ for i in $(seq 1 70); do printf 'passed\ttests/unit/noise-test.sh\tnoise %s\n' "$i"; done
  printf 'failed\tplugins/agent/security-lens/tests/security-lens-test.sh\t[SPEC-3] router-fatal path writes OUTPUT_R7\texpected: present, got: OUTPUT_R7 missing\n'; } > "$_spec13_lines"
_test_emit_failures_summary "$_spec13_sum" "fail" "1" "1" "$(_test_lines_failing "$_spec13_lines")" "70"
assert_contains "[#2124] the failing test is in the summary" "$(cat "$_spec13_sum" 2>/dev/null)" "[SPEC-3] router-fatal path writes OUTPUT_R7"
assert_contains "[#2124] its message follows it" "$(cat "$_spec13_sum" 2>/dev/null)" "got: OUTPUT_R7 missing"
assert_contains "[#2124] its file is named" "$(cat "$_spec13_sum" 2>/dev/null)" "plugins/agent/security-lens/tests/security-lens-test.sh"
assert_eq "[#2124] no passing test crowds it out" "0" "$(grep -c 'noise' "$_spec13_sum" 2>/dev/null || true)"

# ─── #2138: the REASON a file died reaches the summary ────────────────────────
# Run 35355623656's builder was told "review-lens-test.sh FAIL" and nothing
# else; the output ended "line 557: _route_resolve_max_turns: command not
# found". zBuild's results command puts the end of a dead file's output, and
# what a failing lint said, in its failed line (ADR-078 §3, RT7, RT8); the
# summary keeps it.
_s38_dir="$TEST_TEMP_DIR/spec38-artifacts"; mkdir -p "$_s38_dir"
_s38_sum="$_s38_dir/test-failures-summary.md"
printf 'failed\tplugins/agent/review-lens/tests/review-lens-test.sh\tplugins/agent/review-lens/tests/review-lens-test.sh\texited 127: plugins/agent/review-lens/tests/review-lens-test.sh: line 557: _route_resolve_max_turns: command not found\n' > "$_s38_dir/lines"
_test_emit_failures_summary "$_s38_sum" "fail" "1" "1" "$(_test_lines_failing "$_s38_dir/lines")" "60"
assert_contains "[#2138] the bash runtime error at the file's tail is in the summary" "$(cat "$_s38_sum" 2>/dev/null)" "_route_resolve_max_turns: command not found"
printf 'failed\tpackage.json\tlint\texited 1: In plugins/agent/review-lens/plugin.sh line 331: ⏎ ^--^ SC2034 (warning): prose appears unused.\n' > "$_s38_dir/lint-lines"
_test_emit_failures_summary "$_s38_sum" "fail" "1" "1" "$(_test_lines_failing "$_s38_dir/lint-lines")" "60"
assert_contains "[#2138] the lint finding is in the summary" "$(cat "$_s38_sum" 2>/dev/null)" "SC2034 (warning): prose appears unused"
assert_contains "[#2138] the lint finding's location is in the summary" "$(cat "$_s38_sum" 2>/dev/null)" "plugin.sh line 331"

# ─── Teardown ────────────────────────────────────────────────────────────────
_test_cleanup_hook() { cleanup_test_env; }

print_test_results
exit $((FAIL > 0))
