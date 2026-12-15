#!/usr/bin/env bash
# tests/unit/checks-see-source-test.sh — every check that judges work against
# a summary is shown what the summary is of (#2579 R2; ADR-072 §3, amended
# 2026-11-21).
#
# Why: on #1764 run 44863026881 build's step check judged build's answer
# against the step alone; the SPEC the step summarized said "only", the step
# did not, and a fallback that broke the SPEC passed. Each check is run here
# through the code that calls it, with the model mocked, and the source it
# judges against must be in the prompt it was given — in its "What you judge
# against" part when it has one.
#
# CS1 design's check (_design_validate): the issue's requirements
# CS2 test-author's check (_ta_check): each SPEC, with its
#     parts
# CS3 issue-acceptance (issue_acceptance_run): the issue's words and its
#     requirements
# CS4 a lens (_review_lens_run_inner): the issue the change was for
# CS5 build's step check (_build_steps_check): the SPECs each step serves,
#     with their parts
# CS6 intake's requirements check (_intake_write_requirements): the issue
# CS7 test-author's check (_ta_check), of the lines with no tag too: every SPEC
# CS8 a lens's knock-down check (_review_lens_run_inner): the findings and the
#     change
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="checks-see-source" ZBUILD_STAGE_TRY=1
print_test_header "every check sees the source it judges against (#2579 R2)"
setup_test_env "checks-see-source"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export _RUNNER_ENGINE_SHA="engine-a"

ISSUE='The holder is read only from comments by the authenticated actor.'
REQ="RQCLA-1: open — the holder is read only from the actor's comments"
SPEC_TEXT='the holder is only read from comments authored by the authenticated GitHub actor'
THEN="the holder read is the actor's"
P="$TEST_TEMP_DIR/prompt"
# _against — the captured prompt's "What you judge against" part, or the whole
# prompt for one written without the three parts.
_against() { local p; p="$(cat "$P" 2>/dev/null)"; [[ "$p" == *"## What you judge against"* ]] && { p="${p#*## What you judge against}"; p="${p%%## What you must not do*}"; }; printf '%s' "$p"; }
_repo() {   # <dir> — a repository with a base on main and a branch
    mkdir -p "$1"
    ( cd "$1" && git init -q -b main . && git config user.email t@t && git config user.name t \
        && printf 'read_holder() { :; }\n' > h.sh && git add -A && git commit -q -m base && git checkout -q -b work ) >/dev/null 2>&1
}
_design_rec() {   # <dir> — design's records: the SPEC and the step that serves it
    zb_test_design "$1" "DSCLA: proposed — $SPEC_TEXT
type: spec
tag: code
requirements: RQCLA-1
parts: When: another user posts a holder comment
parts: Then: $THEN

DSSTEP: proposed — filter by the actor before scanning
type: step
areas: h.sh
serves: DSCLA-1

DSWIRE: proposed — none
type: wiring
files: none"
}
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req" "$(jq -nc '{requirements: [{id: "RQCLA-1", text: "the holder is read only from the actor'"'"'s comments"}]}')")"

print_test_section "CS1: design's check"
(
    export ZBUILD_CURRENT_STAGE=design; unset ZBUILD_STAGE_FILE   # as design runs (ADR-078)
    # shellcheck source=../../plugins/agent/design/plugin.sh
    source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
    route_to_model() { printf '%s' "$2" > "$P"; printf 'RQCLA-1: holds — covered by DSCLA-1\n\nDSCLA-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n'; }
    export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/cs1/repo"; _repo "$ZBUILD_REPO_ROOT"
    _design_validate "$(_design_rec "$TEST_TEMP_DIR/cs1/art")" "$RF" "$ISSUE" "" "" T2 >/dev/null 2>&1
)
assert_contains "[CS1] the requirements it judges the design against" "$(_against)" "$REQ"

print_test_section "CS2 / CS7: test-author's check"
rm -f "$P"
(
    export ZBUILD_CURRENT_STAGE=test-author; unset ZBUILD_STAGE_FILE   # as test-author runs (ADR-078)
    # shellcheck source=../../plugins/agent/test-author/plugin.sh
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    R="$TEST_TEMP_DIR/cs2/repo"; _repo "$R"; mkdir -p "$R/tests"
    printf '# Given\nh=a\n# When\nread_holder\n# Then\nassert_eq "[DSCLA-1] actor" "a" "$h"\n' > "$R/tests/h-test.sh"
    ( cd "$R" && git add -A && git commit -qm tests ) >/dev/null 2>&1
    A="$TEST_TEMP_DIR/cs2/art/artifacts"; D="$(_design_rec "$A")"
    zb_test_stage_index "$A/idx.json" "design_records=$D"
    export ZBUILD_REPO_ROOT="$R" ZBUILD_STAGE_INPUTS="$A/idx.json"
    _ta_records_set "$A" add >/dev/null 2>&1
    route_to_model() { printf '%s' "$2" > "$P"; printf 'TATEST-1: holds — it holds\n'; }
    _ta_check "$D" "$R" T2 "$A" >/dev/null 2>&1
)
assert_contains "[CS2][CS7] the SPEC it judges the test against" "$(_against)" "DSCLA-1 [code]: $SPEC_TEXT"
assert_contains "[CS2] ...with its parts" "$(_against)" "Then: $THEN"
assert_contains "[CS7] ...and the design's steps" "$(_against)" "filter by the actor before scanning"

print_test_section "CS3: issue-acceptance"
rm -f "$P"
(
    S="$TEST_TEMP_DIR/cs3"; A="$S/artifacts"; IN="$S/inputs"; mkdir -p "$A" "$IN"; printf '{}' > "$S/pipeline-state.json"
    export ZBUILD_REPO_ROOT="$S/repo"; _repo "$ZBUILD_REPO_ROOT"
    zb_test_issue_output "$IN" "$ISSUE" >/dev/null
    (
        export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs (ADR-078)
        # shellcheck source=../../plugins/agent/intake/plugin.sh
        source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
        route_to_model() {
            if [[ "$2" == *"check the list of requirements"* ]]; then printf 'LOOP_COMPLETE\n'
            else printf "RQCLA: open — the holder is read only from the actor's comments\nsource: HYTEXT-1:2\n"; fi
        }
        _intake_write_requirements "$IN" "$(jq -nc --arg b "$ISSUE" '{title: "Holder", body: $b}')" "$(zb_test_issue_texts "$IN" "$(jq -nc --arg b "$ISSUE" '{title: "Holder", body: $b}')")"
    ) >/dev/null 2>&1
    _design_md "$IN/design.md"
    printf '%s\n' 'diff --git a/h.sh b/h.sh' '+read_holder' > "$IN/diff.patch"
    zb_test_change_record "$IN" > /dev/null
    zb_test_test_run_output "$IN" pass 1 0 >/dev/null
    zb_test_stage_index "$S/stage-inputs.json" "intake_result=$IN/intake-result.json" "intake_records=$IN/intake-records.json" "design_summary=$IN/design.md" "diff_patch=$IN/diff.patch" "test_results=$IN/test-results.json"
    export ZBUILD_STAGE_INPUTS="$S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$A"
    export ZBUILD_CURRENT_STAGE=issue-acceptance; unset ZBUILD_STAGE_FILE   # as issue-acceptance runs (ADR-078)
    # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
    source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" >/dev/null 2>&1
    zb_test_model _t_model; _t_model() { printf '%s' "$2" > "$P"; printf 'RQCLA-1: holds — read from the comments\n'; }
    resolve_tier() { printf 'T2'; }
    issue_acceptance_run issue-acceptance "$S/pipeline-state.json" >/dev/null 2>&1
)
assert_contains "[CS3] the issue's words" "$(_against)" "$ISSUE"
assert_contains "[CS3] ...and its requirements, as intake's records (#2679)" "$(_against)" "RQCLA-1: open — the holder is read only from the actor's comments"

print_test_section "CS4 / CS8: a lens and its knock-down check"
rm -f "$P" "$P.check"
(
    XR="$TEST_TEMP_DIR/cs4/repo"; _repo "$XR"
    ( cd "$XR" && printf 'body="$(list_any)"\n' >> h.sh && git commit -qam change ) >/dev/null 2>&1
    export ZBUILD_REPO_ROOT="$XR"
    ART="$TEST_TEMP_DIR/cs4/art/artifacts"; mkdir -p "$ART"
    zb_test_issue_output "$ART" "$ISSUE" >/dev/null
    printf 'diff --git a/h.sh b/h.sh\n+body="$(list_any)"\n' > "$ART/diff.patch"
    zb_test_change_record "$ART" > /dev/null
    printf 'scope: all\n' > "$TEST_TEMP_DIR/cs4/scope.md"
    # shellcheck source=../../core/plugin-registry/registry.sh
    source "$REPO_ROOT/core/plugin-registry/registry.sh"
    # shellcheck source=../../plugins/agent/review-lens/plugin.sh
    source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" >/dev/null 2>&1
    route_to_model() {
        if zb_test_lens_check_answer "$2" >/dev/null; then printf '%s' "$2" > "$P.check"; zb_test_lens_check_answer "$2"; return 0; fi
        printf '%s' "$2" > "$P"
        zb_test_lens_lines "$(printf '{"score":5,"findings":[{"accepted_if":"only the actor is read","trigger":"another commenter","quote":"body=\\"$(list_any)\\"","file":"h.sh","severity":"high","message":"the fallback reads any commenter","introduced":true,"fix":"code"}]}')" "$2"
    }
    zb_test_index_dir "$ART"
    artifact_dir="$ART" ZBUILD_CURRENT_STAGE=lens-red-team _TPL_STAGE_FAIL_ON_lens_red_team="high critical" \
        _review_lens_run_inner red-team "$TEST_TEMP_DIR/cs4/scope.md" "$ART/diff.patch" "$ART/lens-red-team.json" "$ART" >/dev/null 2>&1
)
assert_contains "[CS4] the issue the change was for" "$(_against)" "$ISSUE"
cp "$P.check" "$P" 2>/dev/null || : > "$P"
assert_contains "[CS8] the knock-down check: the findings" "$(_against)" "the fallback reads any commenter"
assert_contains "[CS8] ...and the change" "$(_against)" "THE CHANGE"

print_test_section "CS5: build's step check"
rm -f "$P"
(
    AD="$TEST_TEMP_DIR/cs5/art/artifacts"; D="$(_design_rec "$AD")"
    R="$TEST_TEMP_DIR/cs5/repo"; _repo "$R"
    ( cd "$R" && printf 'body="$(by_actor)"\n' >> h.sh ) >/dev/null 2>&1
    export ZBUILD_REPO_ROOT="$R" ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse main)"
    export ZBUILD_CURRENT_STAGE=build; unset ZBUILD_STAGE_FILE   # as build runs (ADR-078)
    # shellcheck source=../../plugins/agent/build/plugin.sh
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    _build_steps_load "$D"
    printf 'BUSTEP: done — read by the actor\nstep: DSSTEP-1\nquote: h.sh | body="$(by_actor)"\n' > "$AD/r.txt"; printf 'p\n' > "$AD/p.txt"
    _BUILD_REPLY_FILE="$AD/r.txt" _build_take "$R" "$AD" "$AD/p.txt" T2 >/dev/null 2>&1
    route_to_model() { printf '%s' "$2" > "$P"; printf 'BUSTEP-1: holds — it holds\n'; }
    _build_steps_check "$R" "$AD" T2 >/dev/null 2>&1
)
assert_contains "[CS5] the SPEC the step serves" "$(_against)" "DSCLA-1: $SPEC_TEXT"
assert_contains "[CS5] ...with its parts" "$(_against)" "Then: $THEN"
assert_contains "[CS5] ...which the answer must not break" "$(tr -s "[:space:]" " " < "$P")" "breaks one of those SPECs does not hold"

print_test_section "CS6: intake's requirements check"
rm -f "$P"
(
    export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs (ADR-078)
    # shellcheck source=../../plugins/agent/intake/plugin.sh
    source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
    route_to_model() {
        if [[ "$2" == *"check the list of requirements"* ]]; then printf '%s' "$2" > "$P"; printf 'LOOP_COMPLETE\n'
        else printf "RQCLA: open — the holder is read only from the actor's comments\nsource: HYTEXT-1:2\n"; fi
    }
    _intake_write_requirements "$TEST_TEMP_DIR/cs6" "$(jq -nc --arg b "$ISSUE" '{title: "Holder", body: $b}')" "$(zb_test_issue_texts "$TEST_TEMP_DIR/cs6" "$(jq -nc --arg b "$ISSUE" '{title: "Holder", body: $b}')")"
) >/dev/null 2>&1
assert_contains "[CS6] the issue it checks the list against, in its parts, each labelled by its record (#2678)" "$(_against)" "[HYTEXT-1:2] $ISSUE"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
