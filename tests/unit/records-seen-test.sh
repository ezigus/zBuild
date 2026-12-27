#!/usr/bin/env bash
# tests/unit/records-seen-test.sh — the stages of a run that see each record
# kind, as the engine gives them to every stage and to the status comment
# (#2677, ADR-077; decided with the user 2026-12-05).
#
# Why: a record is done only when every stage of the run that answers its kind has
# stated its status on it since its latest change, so a stage that never looked
# keeps it open, named. Which stages answer a kind is the template's stages and
# their manifests' records: answers:, nothing else.
#
# RS1 [change] for a real template and the real manifests: each kind some stage
#              of the run answers, with those stages (their manifests' ids), in the
#              template's order, each once; a kind no stage answers is left out
# RS2 [change] a stage the template names that no manifest serves, a loop's own
#              name, and a stage that answers nothing add nothing
# RS3 [change] the run's (zb_records_seen_run_v): ZBUILD_RECORDS_SEEN when set;
#              else from the template the process has loaded (the runner); else
#              from the template file the runner names (_TPL_SOURCE_FILE), loaded
#              once (the status comment's own process); none, or one that
#              cannot be read, rc 1 and nothing kept
# RS4 [change] the status comment's process works it out once, before its loop
# RS5 [change] ...writing no event into the file it watches; with no template
#              to read, its log says it cannot work them out
# RS6 [change] a map's stages count each by its own id (#2679 R5; ADR-054: a
#              map lists stages), and each lens's own prefix names its own lens
#              stage, where its findings' answers go (#2679 R3)
# RS7 [change] a delivery run judges the records of the run that built the
#              change (#2680 item 1): with ZBUILD_RECORDS_TEMPLATE set, the
#              stages come from that template, not the one the process loaded
#              (deliver, whose stages see nothing, so every record read done);
#              one that cannot be found: rc 1, nothing kept. The deliver job is
#              given the building run's template.
# RS8 [change] ...and reads that run's records files: with deliver loaded and
#              the building template given, the done rule lists intake's file,
#              so its open requirement waits and the text it holds does not,
#              and the PR stage is handed it (correctness lens, #2680)
# RS9 [change] ...that template is the main checkout's: a template file of the
#              same name on the work branch (the run's worktree) is not read
#              (red-team lens, #2680)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the stages of a run that see each record kind (#2677)"
setup_test_env "records-seen"

# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 \
    || assert_fail "simple.yaml loads" "load_template failed"

# ── RS1 ──────────────────────────────────────────────────────────────────────
_seen=""
zb_records_seen_v _seen "$REPO_ROOT/plugins" "${_TPL_STAGES[@]}" "${_TPL_ALWAYS_RUN[@]}"; _rc=$?
assert_eq "[RS1] the run's stages that see each kind, from their manifests, in the template's order" \
    "0|change:test,issue-acceptance design-part:test-author,build issue-text:intake requirement:design,test-author,issue-acceptance test:build,test" "$_rc|$_seen"
zb_records_seen_v _seen "$REPO_ROOT/plugins" design build design test-author build
assert_eq "[RS1] a stage named twice is listed once" "design-part:build,test-author requirement:design,test-author test:build" "$_seen"

# ── RS2 ──────────────────────────────────────────────────────────────────────
zb_records_seen_v _seen "$REPO_ROOT/plugins" no-such-stage delivery_loop pr
assert_eq "[RS2] no manifest, a loop's name, a stage that answers nothing: nothing" "" "$_seen"
_px="$TEST_TEMP_DIR/plugins"; mkdir -p "$_px/agent/judge"
printf 'id: judge\nkind: agent\nrecords:\n  answers: [requirement, finding]\n' > "$_px/agent/judge/manifest.yaml"
zb_test_stage_of "$_px/agent/judge/manifest.yaml"
zb_records_seen_v _seen "$_px" judge
assert_eq "[RS1] every kind a stage answers, kinds in name order" "finding:judge requirement:judge" "$_seen"

# ── RS6 (#2679 R5) ───────────────────────────────────────────────────────────
# A map is a mechanism: it lists stages, and each is counted by its own id once
# it answers a kind (ADR-054).
_pm="$TEST_TEMP_DIR/map-plugins"; mkdir -p "$_pm/agent/lensy"
printf 'id: lensy\nkind: agent\nrecords:\n  answers: [change]\n' > "$_pm/agent/lensy/manifest.yaml"
zb_test_stage_of "$_pm/agent/lensy/manifest.yaml"
_sm="$( unset ZBUILD_RECORDS_SEEN; _TPL_STAGES=(lens_group); _TPL_ALWAYS_RUN=(); _TPL_MAP_ELEMENTS_lens_group=lensy
        ZBUILD_PLUGINS_ROOT="$_pm" zb_records_seen_run_v _r; printf '%s' "$_r")"
assert_eq "[RS6] a map's stage that answers a kind is counted, by its own id" "change:lensy" "$_sm"
_mk=""; _fl=(); template_flow_stages_v _fl; zb_records_makers_v _mk "$REPO_ROOT/plugins" "${_fl[@]}"
for _l in LC:correctness LP:performance LR:red-team LU:rules LS:scope LY:security LE:sre LT:tests; do
    assert_contains "[RS6] each lens's own prefix names its own lens stage, where its findings' answers go" "$_mk" "@${_l%%:*}:lens-${_l#*:}"
done

# ── RS3 ──────────────────────────────────────────────────────────────────────
_r=""; ZBUILD_RECORDS_SEEN="test:judge" zb_records_seen_run_v _r
assert_eq "[RS3] ZBUILD_RECORDS_SEEN when set" "test:judge" "$_r"
unset ZBUILD_RECORDS_SEEN
# The file named is another template, whose stages see nothing: only the loaded one gives this.
_r=""; _TPL_SOURCE_FILE="$REPO_ROOT/config/templates/deliver.yaml" ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" zb_records_seen_run_v _r
assert_eq "[RS3] else from the template this process has loaded" "change:test,issue-acceptance,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules design-part:test-author,build,lens-scope issue-text:intake requirement:design,test-author,issue-acceptance,lens-scope test:build,test,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules" "$_r"
unset ZBUILD_RECORDS_SEEN
_sc="$( _TPL_STAGES=(no-such-stage); _TPL_ALWAYS_RUN=(judge); ZBUILD_PLUGINS_ROOT="$_px" zb_records_seen_run_v _r; printf '%s' "$_r")"
assert_eq "[RS3] the template's always-run stages count too" "finding:judge requirement:judge" "$_sc"
_sc="$(env -u ZBUILD_RECORDS_SEEN _TPL_SOURCE_FILE="$REPO_ROOT/config/templates/simple.yaml" ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" \
    bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/scripts/lib/records-seen.sh"; _r=""; zb_records_seen_run_v _r; printf "%s|%s" "$_r" "${ZBUILD_RECORDS_SEEN-unset}"' _ "$REPO_ROOT" 2>/dev/null)"
assert_eq "[RS3] else from the template file the runner names, kept for the next read" "change:test,issue-acceptance,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules design-part:test-author,build,lens-scope issue-text:intake requirement:design,test-author,issue-acceptance,lens-scope test:build,test,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules|change:test,issue-acceptance,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules design-part:test-author,build,lens-scope issue-text:intake requirement:design,test-author,issue-acceptance,lens-scope test:build,test,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules" "$_sc"
_sc="$(env -u ZBUILD_RECORDS_SEEN -u _TPL_SOURCE_FILE bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/scripts/lib/records-seen.sh"; _r=x; zb_records_seen_run_v _r; printf "%s|%s|%s" "$?" "$_r" "${ZBUILD_RECORDS_SEEN-unset}"' _ "$REPO_ROOT" 2>/dev/null)"
assert_eq "[RS3] no template at all: rc 1, nothing kept (the reader then takes nothing as done)" "1||unset" "$_sc"
_sc="$(env -u ZBUILD_RECORDS_SEEN _TPL_SOURCE_FILE="$TEST_TEMP_DIR/gone.yaml" bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/scripts/lib/records-seen.sh"; _r=x; zb_records_seen_run_v _r; printf "%s|%s|%s" "$?" "$_r" "${ZBUILD_RECORDS_SEEN-unset}"' _ "$REPO_ROOT" 2>/dev/null)"
assert_eq "[RS3] a template file that is gone: the same" "1||unset" "$_sc"

# ── RS4 ──────────────────────────────────────────────────────────────────────
# The status comment's own process (rsc_main, one flush), GitHub replaced at its
# wrapper (rsc_gh). It works out the stages once, before its loop, so each flush
# (a subshell) inherits them rather than loading the template again.
_rsc() {   # <state_dir> <template or ""> — prints ZBUILD_RECORDS_SEEN after rsc_main
    env -u ZBUILD_RECORDS_SEEN _TPL_SOURCE_FILE="$2" ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" ZBUILD_EVENTS_JSONL="$1/events.jsonl" \
        bash -c 'source "$1/scripts/lib/run-status-comment.sh"; rsc_gh() { printf "[]\n" > "$2"; return 0; }
                 rsc_main --once --state-dir "$2" --events "$2/events.jsonl" --slug o/r --issue 90000001 --run-id r1 >/dev/null 2>&1
                 printf "%s" "${ZBUILD_RECORDS_SEEN-unset}"' _ "$REPO_ROOT" "$1" 2>/dev/null
}
mkdir -p "$TEST_TEMP_DIR/sd4" "$TEST_TEMP_DIR/sd5" "$TEST_TEMP_DIR/sd6"
: > "$TEST_TEMP_DIR/sd4/events.jsonl"; : > "$TEST_TEMP_DIR/sd5/events.jsonl"; : > "$TEST_TEMP_DIR/sd6/events.jsonl"
assert_eq "[RS4] the status comment works it out once, before its loop" "change:test,issue-acceptance,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules design-part:test-author,build,lens-scope issue-text:intake requirement:design,test-author,issue-acceptance,lens-scope test:build,test,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules" \
    "$(_rsc "$TEST_TEMP_DIR/sd4" "$REPO_ROOT/config/templates/simple.yaml")"

# ── RS5 ──────────────────────────────────────────────────────────────────────
# A template naming a stage that has no stage file.
printf 'id: nofile\nname: No stage file\nstages:\n  - no-such-stage\n' > "$TEST_TEMP_DIR/nofile.yaml"
_rsc "$TEST_TEMP_DIR/sd5" "$TEST_TEMP_DIR/nofile.yaml" > /dev/null
assert_eq "[RS5] loading the template writes no event into the file the status comment watches (ADR-064 §2)" "" \
    "$(grep -o '"type":"[a-z_.]*"' "$TEST_TEMP_DIR/sd5/events.jsonl" 2>/dev/null)"
assert_eq "[RS5] no template to read: nothing kept, and its log says why" "unset|yes" \
    "$(_rsc "$TEST_TEMP_DIR/sd6" "")|$(grep -q 'cannot work out the stages that see each kind' "$TEST_TEMP_DIR/sd6/status-comment.log" 2>/dev/null && echo yes || echo no)"

# ── RS7 ──────────────────────────────────────────────────────────────────────
_rs7() {   # <records template> — rc|seen|kept, the process having loaded deliver
    env -u ZBUILD_RECORDS_SEEN _TPL_SOURCE_FILE="$REPO_ROOT/config/templates/deliver.yaml" ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" \
        ZBUILD_RECORDS_TEMPLATE="$1" bash -c 'cd "$1"; source "$1/scripts/lib/helpers.sh"; source "$1/core/pipeline/template.sh"
            load_template "$_TPL_SOURCE_FILE" >/dev/null 2>&1; source "$1/scripts/lib/records-seen.sh"
            _r=x; zb_records_seen_run_v _r; printf "%s|%s|%s|%s" "$?" "$_r" "${ZBUILD_RECORDS_SEEN-unset}" "${_TPL_SOURCE_FILE##*/}"' _ "$REPO_ROOT" 2>/dev/null
}
_simple_seen="change:test,issue-acceptance,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules design-part:test-author,build,lens-scope issue-text:intake requirement:design,test-author,issue-acceptance,lens-scope test:build,test,lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules"
assert_eq "[RS7] a delivery run: the stages of the template that built the change, the run's own template kept" \
    "0|$_simple_seen|$_simple_seen|deliver.yaml" "$(_rs7 simple)"
assert_eq "[RS7] a building template that cannot be found: rc 1, nothing kept" "1||unset|deliver.yaml" "$(_rs7 no-such-template)"
_dw="$REPO_ROOT/.github/workflows"
assert_eq "[RS7] the deliver job is given the building run's template" "yes" \
    "$(grep -q 'ZBUILD_RECORDS_TEMPLATE: \${{ needs.pipeline.outputs.template }}' "$_dw/zbuild-daemon.yml" \
        && grep -q 'value: \${{ jobs.pipeline.outputs.template }}' "$_dw/zbuild-pipeline.yml" && echo yes || echo no)"

# ── RS8 ──────────────────────────────────────────────────────────────────────
_S8="$TEST_TEMP_DIR/rs8"; mkdir -p "$_S8/artifacts"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
zb_test_requirements "$_S8/artifacts" '{"requirements":[{"id":"RQPUSH-1","text":"push the branch"}]}' >/dev/null \
    || assert_fail "[RS8] (fixture) intake's records written" "zb_test_requirements failed"
_rs8() {   # <records template or empty> — "<open>/<all>|<waits>", deliver loaded
    env -u ZBUILD_RECORDS_SEEN -u ZBUILD_RECORDS_MAKERS -u ZBUILD_INPUTS_FLOW _TPL_SOURCE_FILE="$REPO_ROOT/config/templates/deliver.yaml" \
        ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" ZBUILD_RECORDS_TEMPLATE="$1" bash -c 'cd "$1"; source "$1/scripts/lib/helpers.sh"; source "$1/core/pipeline/template.sh"
            load_template "$_TPL_SOURCE_FILE" >/dev/null 2>&1; source "$1/core/pipeline/input-resolve.sh"; source "$1/core/pipeline/loop-waits.sh"
            [[ -n "$ZBUILD_RECORDS_TEMPLATE" ]] || unset ZBUILD_RECORDS_TEMPLATE
            _zb_lw_done "$1/plugins" "$2" >/dev/null 2>&1; printf "%s/%s|%s" "$_ZB_LW_OPEN_N" "$_ZB_LW_ALL_N" "${_ZB_LW_WAITS//$'"'"'\n'"'"'/;}"' _ "$REPO_ROOT" "$_S8" 2>/dev/null
}
_r8="$(_rs8 simple)"
assert_contains "[RS8] a delivery run reads intake's records: its open requirement waits" "$_r8" "RQPUSH-1"
assert_eq "[RS8] ...and the issue text intake holds does not" "no" "$([[ "$_r8" == *HYTEXT* ]] && echo yes || echo no)"
assert_eq "[RS8] ...one of the two records open" "1/2" "${_r8%%|*}"
_p8="$(env -u ZBUILD_INPUTS_FLOW ZBUILD_RECORDS_TEMPLATE=simple ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" bash -c 'cd "$1"; source "$1/scripts/lib/helpers.sh"; source "$1/core/pipeline/template.sh"
    load_template "$1/config/templates/deliver.yaml" >/dev/null 2>&1; source "$1/core/pipeline/input-resolve.sh"
    _inputs_stage_env pr "$1/plugins" "$2" >/dev/null 2>&1; printf "%s" "$ZBUILD_STAGE_RECORDS"' _ "$REPO_ROOT" "$_S8" 2>/dev/null)"
assert_contains "[RS8] ...and the PR stage is handed intake's records file, for the PR body's questions" "$_p8" "$_S8/artifacts/intake-output.json"

# ── RS9 ──────────────────────────────────────────────────────────────────────
_W9="$TEST_TEMP_DIR/rs9-worktree"; mkdir -p "$_W9/.zbuild/templates"
sed 's/^extends: null$/extends: deliver/' "$REPO_ROOT/config/templates/deliver.yaml" > "$_W9/.zbuild/templates/simple.yaml"
_rs9() {   # done rule and pr's records from inside the worktree, the main checkout named
    env -u ZBUILD_RECORDS_SEEN -u ZBUILD_RECORDS_MAKERS -u ZBUILD_INPUTS_FLOW ZBUILD_MAIN_REPO_ROOT="$REPO_ROOT" \
        ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" ZBUILD_RECORDS_TEMPLATE=simple bash -c 'cd "$3"; source "$1/scripts/lib/helpers.sh"; source "$1/core/pipeline/template.sh"
            load_template "$1/config/templates/deliver.yaml" >/dev/null 2>&1; source "$1/core/pipeline/input-resolve.sh"; source "$1/core/pipeline/loop-waits.sh"
            _zb_lw_done "$1/plugins" "$2" >/dev/null 2>&1; printf "%s/%s|" "$_ZB_LW_OPEN_N" "$_ZB_LW_ALL_N"
            _inputs_stage_env pr "$1/plugins" "$2" >/dev/null 2>&1; printf "%s" "$ZBUILD_STAGE_RECORDS"' _ "$REPO_ROOT" "$_S8" "$_W9" 2>/dev/null
}
_r9="$(_rs9)"
assert_eq "[RS9] a template on the work branch does not replace the building run's: one of two open" "1/2" "${_r9%%|*}"
assert_contains "[RS9] ...and the PR stage is still handed intake's records" "$_r9" "$_S8/artifacts/intake-output.json"

print_test_results
