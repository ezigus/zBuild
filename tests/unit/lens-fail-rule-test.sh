#!/usr/bin/env bash
# tests/unit/lens-fail-rule-test.sh — the template defines a lens's fail rule
# (#2368 part 3, ADR-069).
#
# Why: when a lens fails was written into review-lens's code ("a high or
# critical problem the change introduced"). What makes a stage fail is the
# template's to say, like what blocks a loop.
#
#   F1 [change] a stage's `fail_on:` list reaches its plugin as
#               _TPL_STAGE_FAIL_ON_<stage>
#   F2 [change] a lens fails only on a problem the change introduced whose
#               severity the template lists — and passes on any other
#   F3 [change] the shipped templates say a lens fails on high or critical
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the template defines a lens's fail rule (#2368 part 3)"
setup_test_env "lens-fail-rule"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"

print_test_section "F1: the template's list reaches the plugin"
_got="$(bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/core/pipeline/template.sh"
    load_template "$1/config/templates/simple.yaml" >/dev/null 2>&1; printf "%s" "${_TPL_STAGE_FAIL_ON_review_lenses:-unset}"' _ "$REPO_ROOT")"
# Decided with the user 2026-12-14: a low problem the change introduced is a
# finding too, never a note (a note is the lens's word that the record holds).
assert_eq "[F1] simple.yaml's review_lenses fail_on reaches the plugin (every severity, low included)" "low medium high critical" "$_got"

print_test_section "F2: the lens fails only on what the template lists"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
ART="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ART"
# #2464 (ADR-067 §6): each finding quotes the change.
printf 'diff --git a/a.sh b/a.sh\n+x=1\n' > "$ART/diff.patch"; printf 'scope: all\n' > "$TEST_TEMP_DIR/scope-manifest.md"
zb_test_change_record "$ART" > /dev/null
# The template loaded once, before any case: each case's fail_on is its own, never the template's.
zb_test_index_dir "$ART" && zb_test_dispatch_blocks lens-red-team "$TEST_TEMP_DIR" intake build
_lens() {  # <fail_on> <findings json> — prints the lens's outcome
    zb_test_model _t_model; _t_model() { zb_test_lens_check_answer "$2" && return 0; zb_test_lens_lines "{\"score\":7,\"findings\":$_FINDINGS}" "$2"; return 0; }
    rm -f "$ART"/lens-red-team*.json   # each case its own records
    _FINDINGS="$2" _TPL_STAGE_FAIL_ON_lens_red_team="$1" ZBUILD_CURRENT_STAGE=lens-red-team \
        zb_test_lens_run_inner red-team "$TEST_TEMP_DIR/scope-manifest.md" "$ART/diff.patch" "$ART/lens-red-team-output.json" "$ART" >/dev/null 2>&1 || true
    jq -r '.outcome // "none"' "$ART/lens-red-team-output.json" 2>/dev/null
}
_med='[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"x=1","file":"a.sh","category":"x","severity":"medium","line":1,"message":"m","introduced":true}]'
_high_old='[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"x=1","file":"a.sh","category":"x","severity":"high","line":1,"message":"h","introduced":false}]'
_high='[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"x=1","file":"a.sh","category":"x","severity":"high","line":1,"message":"h","introduced":true}]'
assert_eq "[F2] fail_on medium: a medium problem the change introduced fails" "fail" "$(_lens "medium" "$_med")"
assert_eq "[F2] fail_on critical: a high problem passes" "pass" "$(_lens "critical" "$_high")"
assert_eq "[F2] fail_on high: a high problem the change did NOT introduce passes" "pass" "$(_lens "high critical" "$_high_old")"
# ADR-069 (#2368 part 3): a lens with no list never fails (review on PR #2392).
assert_eq "[F2] no fail_on: a high problem the change introduced passes" "pass" "$(_lens "" "$_high")"

print_test_section "F3: the shipped templates"
# shellcheck disable=SC2043  # one shipped template or stage since #2680
for _t in simple; do   # #2680: the deployed template removed
    assert_contains "[F3] $_t.yaml: a lens fails on any problem the change introduced, low included (2026-12-14)" \
        "$(awk '/^review_lenses:/{f=1} f&&/^[a-z_-]+:/&&!/^review_lenses:/{exit} f' "$REPO_ROOT/config/templates/$_t.yaml")" "fail_on: [low, medium, high, critical]"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
