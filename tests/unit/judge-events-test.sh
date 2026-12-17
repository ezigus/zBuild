#!/usr/bin/env bash
# tests/unit/judge-events-test.sh — the old-code copy and every kept answer
# leave events (#2466, ADR-072 §2 §4).
#
# Why: on #1805 run 41757933766 whether the old-code copy was removed, and which
# SPECs reused a kept verdict, could only be inferred: nothing recorded the copy
# being made or removed, and `judge.kept` fired only when every item was kept.
#
# V1 making the copy emits judge.base.created with its base commit; asking
#    again emits nothing; no base commit emits judge.base.failed with why
# V2 teardown removing it emits judge.base.released; with no copy, nothing
# V4 issue-acceptance and a lens keep no verdict, so judge again each run and
#    emit no judge.kept.* event (#2584; issue-acceptance since #2679)
# (V3 and design's V4: design's and test-author's checks keep their verdicts as
#  holds notes on their records, which are what shows them — #2678.)
# V5 judge.kept.*, judge.handoff.* and judge.held* are gone: no code emits them
#    and no stage declares them (#2679);
#    the judge.base.* events are declared by the plugins that emit them
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "the old-code copy and every kept answer leave events (#2466)"
setup_test_env "judge-events"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export _RUNNER_ENGINE_SHA="engine-a"

# _ev <type> [jq filter on .data] — how many events of <type> match.
_ev() { jq -c --arg t "$1" "select(.type == \$t) | .data | select(${2:-true})" "$ZBUILD_EVENTS_JSONL" 2>/dev/null | grep -c .; }
_reset() { : > "$ZBUILD_EVENTS_JSONL"; }

XR="$TEST_TEMP_DIR/xrepo"; mkdir -p "$XR/scripts"
(
    cd "$XR" || exit 1
    git init -q -b main; git config user.email t@t; git config user.name t
    printf 'refuse_missing_config() { [[ -f "$1" ]] || return 2; }\n' > scripts/cfg.sh
    git add -A; git commit -qm base; git checkout -qb feature
)
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state/runs/r1"; mkdir -p "$ZBUILD_STATE_DIR/artifacts"
export ZBUILD_REPO_ROOT="$XR"
_BASE_SHA="$(git -C "$XR" rev-parse main)"

print_test_section "V1-V2: the old-code copy"
(
    # shellcheck source=../../core/event-bus/event-bus.sh
    source "$REPO_ROOT/core/event-bus/event-bus.sh"
    # shellcheck source=../../scripts/lib/judge.sh
    source "$REPO_ROOT/scripts/lib/judge.sh"
    b=""; judge_base_dir_v b "$XR"; judge_base_dir_v b "$XR"
    printf '%s' "$b" > "$TEST_TEMP_DIR/v1-base"
    ZBUILD_STATE_DIR="" judge_base_dir_v b "$XR"
    nb="$TEST_TEMP_DIR/nobase"; mkdir -p "$nb"; git -C "$nb" init -q
    judge_base_dir_v b "$nb"
) >/dev/null 2>&1
assert_eq "[V1] making the copy emits judge.base.created, with its base commit" "1" \
    "$(_ev judge.base.created ".base == \"$_BASE_SHA\"")"
assert_eq "[V1] ...once: asking again emits nothing" "1" "$(_ev judge.base.created)"
assert_eq "[V1] no run folder: judge.base.failed, saying so" "1" "$(_ev judge.base.failed '.reason == "no_state_dir"')"
assert_eq "[V1] no base commit: judge.base.failed, saying so" "1" "$(_ev judge.base.failed '.reason == "no_base_commit"')"
_reset
(
    cd "$XR" || exit 1
    export ZBUILD_CURRENT_STAGE=release; unset ZBUILD_STAGE_FILE   # as release runs (ADR-078)
    # shellcheck source=../../plugins/tool/teardown/plugin.sh
    source "$REPO_ROOT/plugins/tool/teardown/plugin.sh"
    printf '{"stage_statuses":{}}\n' > "$ZBUILD_STATE_DIR/pipeline-state.json"
    ZBUILD_TEARDOWN_SCOPE=release teardown_run teardown "$ZBUILD_STATE_DIR/pipeline-state.json"
    ZBUILD_TEARDOWN_SCOPE=release teardown_run teardown "$ZBUILD_STATE_DIR/pipeline-state.json"
) >/dev/null 2>&1
assert_eq "[V2] teardown removing the copy emits judge.base.released" "1" \
    "$(_ev judge.base.released '.by == "teardown" and (.path | endswith("base-code"))')"
assert_eq "[V2] ...and with no copy left, nothing" "1" "$(_ev judge.base.released)"

print_test_section "V4: issue-acceptance and a lens"
_reset
(
    export ZBUILD_CURRENT_STAGE=issue-acceptance; unset ZBUILD_STAGE_FILE   # as issue-acceptance runs (ADR-078)
    # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
    source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh"
    # shellcheck source=../../scripts/lib/stage-result.sh
    source "$REPO_ROOT/scripts/lib/stage-result.sh"
    resolve_tier() { printf 'T2'; }
    _C="$TEST_TEMP_DIR/v4calls"; : > "$_C"
    zb_test_model _t_model; _t_model() { printf 'x\n' >> "$_C"; printf 'RQFLAG-1: holds — the flag is read\n'; }
    S="$TEST_TEMP_DIR/v4ia"; A="$S/artifacts"; IN="$S/inputs/artifacts"; mkdir -p "$A" "$IN"; printf '{}' > "$S/pipeline-state.json"
    zb_test_requirements "$IN" '{"requirements":[{"id":"RQFLAG-1","text":"add a flag"}]}' >/dev/null
    zb_test_intake_result "$IN" "Add a flag." >/dev/null
    printf '%s\n' 'diff --git a/p.sh b/p.sh' '+flag=1' > "$IN/diff.patch"
    zb_test_change_record "$IN" > /dev/null
    zb_test_stage_index "$S/stage-inputs.json" "intake_records=$IN/intake-output.json" "intake_result=$IN/intake-output.json" "diff_patch=$IN/diff.patch"
    export ZBUILD_STAGE_INPUTS="$S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$A"
    issue_acceptance_run issue-acceptance "$S/pipeline-state.json"
    issue_acceptance_run issue-acceptance "$S/pipeline-state.json"
) >/dev/null 2>&1
assert_eq "[V4] issue-acceptance judges again each run" "2" "$(grep -c . "$TEST_TEMP_DIR/v4calls")"
assert_eq "[V4] ...and saves, uses and finds stale nothing" "0|0|0" \
    "$(_ev judge.kept.saved)|$(_ev judge.kept.used)|$(_ev judge.kept.stale)"
_reset
(
    # shellcheck source=../../core/plugin-registry/registry.sh
    source "$REPO_ROOT/core/plugin-registry/registry.sh"
    # shellcheck source=../../plugins/agent/review-lens/plugin.sh
    source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
    ART="$TEST_TEMP_DIR/v4lens"; mkdir -p "$ART"
    printf '%s\n' 'diff --git a/scripts/cfg.sh b/scripts/cfg.sh' '+x=1' > "$ART/diff.patch"
    zb_test_change_record "$ART" > /dev/null
    printf 'scope: all\n' > "$TEST_TEMP_DIR/v4-scope.md"
    route_to_model() { printf '{"score":9,"findings":[]}'; }
    _l() { ZBUILD_CURRENT_STAGE=lens-red-team \
        _review_lens_run_inner red-team "$TEST_TEMP_DIR/v4-scope.md" "$ART/diff.patch" "$ART/lens-red-team-output.json" "$ART"; }
    _l; _l
    printf '%s\n' 'diff --git a/scripts/cfg.sh b/scripts/cfg.sh' '+x=2' > "$ART/diff.patch"
    zb_test_change_record "$ART" > /dev/null
    _l
) >/dev/null 2>&1
# #2584 (ADR-072 §4): a lens keeps no verdict, so it saves, uses and finds
# stale nothing.
assert_eq "[V4] a lens: nothing saved, used or stale" "0|0|0" \
    "$(_ev judge.kept.saved '.check == "lens-red-team"')|$(_ev judge.kept.used '.check == "lens-red-team"')|$(_ev judge.kept.stale '.check == "lens-red-team"')"

print_test_section "V5: declared, and judge.kept gone"
_decl() { grep -c -- "- $2\$" "$REPO_ROOT/plugins/$1/manifest.yaml" || true; }
# #2584: a lens keeps nothing, and declares none of them.
for _e in judge.kept.saved judge.kept.used judge.kept.stale judge.held; do
    assert_eq "[V5] agent/review-lens does not declare $_e" "0" "$(_decl agent/review-lens "$_e")"
done
for _p in agent/design agent/test-author agent/build agent/issue-acceptance; do
    for _e in judge.kept judge.kept.saved judge.kept.used judge.kept.stale judge.handoff.waiting judge.handoff.back judge.handoff.capped judge.held judge.held.no_baseline; do
        assert_eq "[V5] $_p does not declare $_e" "0" "$(_decl "$_p" "$_e")"
    done
done
assert_eq "[V5] design declares judge.base.created" "1" "$(_decl agent/design judge.base.created)"
assert_eq "[V5] design declares judge.base.failed" "1" "$(_decl agent/design judge.base.failed)"
assert_eq "[V5] teardown declares judge.base.released" "1" "$(_decl tool/teardown judge.base.released)"
assert_eq "[V5] ...and so does design, which replaces a copy for a new base commit" "1" "$(_decl agent/design judge.base.released)"
assert_eq "[V5] no code emits judge.kept any more" "0" \
    "$(grep -rn 'judge\.kept' "$REPO_ROOT/scripts" "$REPO_ROOT/plugins" --include='*.sh' | grep -v '/tests/' | grep -c . || true)"
assert_eq "[V5] ...nor judge.handoff or judge.held: hand-offs and held passes are gone" "0" \
    "$(grep -rnE 'judge\.(handoff|held)' "$REPO_ROOT/scripts" "$REPO_ROOT/plugins" --include='*.sh' | grep -v '/tests/' | grep -c . || true)"

cleanup_test_env
print_test_results
