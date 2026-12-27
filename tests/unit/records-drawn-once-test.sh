#!/usr/bin/env bash
# tests/unit/records-drawn-once-test.sh — the engine draws every record a stage
# sees once, in Records, drawn again for each model call from the outputs
# as they stand then (ADR-067 §2).
#
# Why: Records was written once, at dispatch, so a stage's later call (its
# check) could not see what its first call wrote, and each stage drew those
# records into its own section, where most of them were drawn a second time.
#
# DO1 [change] a later call in one dispatch is shown, in Records, a record
#     the stage wrote after the dispatch began; a judging (fresh) call too
# DO2 [guard] a call with nothing written since keeps the Records it has:
#     nothing is drawn again
# DO9 [change] a later call is shown an answer an earlier call wrote, though
#     it wrote no record
# DO10 [guard] a call answering what the last draw marked is not drawn again
# DO3 [change] issue-acceptance's prompt draws each record once, in
#     Records, with its words: its own sections draw none; run again, each it
#     judges is drawn in full though its status on it stands
# DO4 [change] a record drawn in full carries every field it holds: a limit
#     says it is one, and where in the issue it comes from
# DO5 [change] a lens's prompt and its check's draw each record once, in
#     Records: the check is shown the findings the lens just wrote
# DO6 [change] design's writing call and its validator draw each record once,
#     in Records: the validator is shown the parts just written
# DO8 [change] a record a call judges is drawn in full though every stage that
#             sees it has given its status (ADR-067 §4)
# DO7 [change] intake's repository check and its check call draw each of its
#     requirements once, in Records, with its words
# DO12 [change] Records that cannot be written again: the compose fails, and
#     says why
# DO13 [change] --answers given no ids: the compose fails, and says why
# DO14 [change] no blocks folder set: the compose fails, naming it
# DO11 [change] no stage's own sections name a record or copy one: records are
#     in Records alone (issue-acceptance, a lens and its check, design and its
#     validator, intake's repository check and its check)
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every record drawn once, in Records, for each call (ADR-067 §2)"
setup_test_env "records-drawn-once"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW ZBUILD_MAP_ELEMENT 2>/dev/null || true
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1
zb_test_stages_root >/dev/null 2>&1

# An earlier stage's design step, then build's dispatch: the engine's blocks.
_r=""; zb_rec_new_v _r "$ART/design-output.json" design design-part DSSTEP "add the flag --keep" >/dev/null
_update_stage_status "$STATE/pipeline-state.json" design complete
_idx="$(_inputs_resolve_stage build "$PROOT" "$STATE")"
_b=""; stage_blocks_write_v _b build "$STATE" "$REPO_ROOT/config/stages/build.yaml" "$PROOT" "$_idx" "$TEST_TEMP_DIR"
export ZBUILD_STAGE_BLOCKS="$_b" ZBUILD_CURRENT_STAGE=build
_pwof() {   # <prompt> — its Records section
    awk -v h="$_ZB_SP_PREV" -v e="$_ZB_SP_LIMITS" '$0 == h { on = 1; next } $0 == e { on = 0 } on' <<< "$1"
}

# ── DO2 ──────────────────────────────────────────────────────────────────────
_p0="$(stage_prompt_compose_text "own" "judge" "limits")"
assert_contains "[DO2] [setup] the first call's Records holds the earlier record" "$(_pwof "$_p0")" "$_r"
# A mark in the drawn block: only a redraw would take it out.
printf 'DO2-KEPT\n' >> "$ZBUILD_STAGE_BLOCKS/previous-work.md"
_p1="$(stage_prompt_compose_text "own" "judge" "limits")"
assert_contains "[DO2] a call with nothing written since is not drawn again: it keeps the Records it has" "$(_pwof "$_p1")" "DO2-KEPT"

# ── DO1 ──────────────────────────────────────────────────────────────────────
# build's first call writes a change; its check is composed after.
_c=""; zb_rec_new_v _c "$ART/build-output.json" build change BUFLAG "the flag is added" '{"step":"DSSTEP-1"}' >/dev/null
assert_eq "[DO1] [setup] build wrote its change" "yes" "$([[ "$_c" == BUFLAG-* ]] && echo yes || echo "no: $_c")"
_p2="$(stage_prompt_compose_text "own" "judge" "limits")"
assert_contains "[DO1] a later call is shown, in Records, the record written after the dispatch began" "$(_pwof "$_p2")" "$_c"
assert_contains "[DO1] ...and the earlier record still" "$(_pwof "$_p2")" "$_r"
_c2=""; zb_rec_new_v _c2 "$ART/build-output.json" build change BUMORE "one more change" '{"step":"DSSTEP-1"}' >/dev/null
_p3="$(stage_prompt_compose_text --fresh "own" "judge" "limits")"
assert_contains "[DO1] a judging (fresh) call too" "$(_pwof "$_p3")" "$_c2"

# ── DO9 / DO10 ───────────────────────────────────────────────────────────────
# build answers the step, writing no record: the next call is shown the answer.
zb_rec_answer "$ART/build-output.json" build "$(zb_rec_message engine build "$_r" "" "$ART/design-output.json")" "$_r" holds "the step stands as written" '{}' >/dev/null 2>&1
_p4="$(stage_prompt_compose_text "own" "judge" "limits")"
assert_contains "[DO9] a later call is shown an answer an earlier call wrote, with no record written: the step, answered, is one line" "$(_pwof "$_p4")" "· $_r (design-part)"
# A call answering what the last draw marked keeps the Records it has.
_p5="$(stage_prompt_compose_text --answers "$_c" "own" "judge" "limits")"
printf 'DO10-KEPT\n' >> "$ZBUILD_STAGE_BLOCKS/previous-work.md"
_p5="$(stage_prompt_compose_text --answers "$_c" "own" "judge" "limits")"
assert_contains "[DO10] a call answering what the last draw marked is not drawn again" "$(_pwof "$_p5")" "DO10-KEPT"

# ── DO3 ──────────────────────────────────────────────────────────────────────
# _once <prompt> <id> — "<entries>|<in Records>|<words there>": the lines
# that open an entry for the record, in full or on one line (its marks, if
# any, after its id), whether the one there is is in Previous
# work, and whether it holds its words, not a pointer to them.
_once() {
    local _n _pw
    _n="$(grep -cE "^(- |  · )?$2(:| \\[| \\()" <<< "$1" || true)"
    _pw="$(_pwof "$1" | grep -E "^(- |  · )?$2(:| \\[| \\()" || true)"
    printf '%s|%s|%s' "$_n" "$([[ -n "$_pw" ]] && echo yes || echo no)" \
        "$([[ -n "$_pw" && "$_pw" != *"shown above"* ]] && echo yes || echo no)"
}
# _own_none <prompt> — the ids and words of every record the run's outputs
# hold that the prompt has outside Records, one a line: none when the stage's
# own sections name no record and copy none. Words under 15 characters (a
# wiring record's "none") are any text's.
_own_none() {
    local _own _l
    _own="$(awk -v h="$_ZB_SP_PREV" -v e="$_ZB_SP_LIMITS" '$0 == h { on = 1; next } $0 == e { on = 0 } !on' <<< "$1")"
    while IFS= read -r _l; do
        [[ ( "$_l" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ || ${#_l} -ge 15 ) && "$_own" == *"$_l"* ]] && printf '%s\n' "$_l"
    done < <(bash -c 'cat "$@" 2>/dev/null' _ "$ART"/*.json | jq -r '.records[]? | .id, (.text // empty)' 2>/dev/null)
    return 0
}
# A run up to issue-acceptance, each output made by its writer; its dispatch's
# blocks and inputs as the engine makes them; the model faked at its wrapper.
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
zb_test_requirements "$ART" '{"requirements":[{"id":"RQINDX-1","text":"the plugin reads its inputs from the index"},{"id":"RQPUSH-1","text":"an interrupted push reports unavailable"},{"id":"RQPATH-1","text":"Do not name an artifact path in code","limit":true}]}' >/dev/null
zb_test_intake_result "$ART" "Migrate the plugin: it reads its inputs from the index; an interrupted push reports unavailable." >/dev/null
printf '%s\n' 'diff --git a/p.sh b/p.sh' '+gate=1' > "$ART/diff.patch"
zb_test_test_run_output "$ART" pass 1 0 >/dev/null
for _s in hydrate intake build test; do _update_stage_status "$STATE/pipeline-state.json" "$_s" complete; done
_P="$TEST_TEMP_DIR/prompt.txt"
_fake_model() { _route_call_claude() { printf '%s' "${_ROUTE_PROMPT:-$*}" > "$_P"; _ROUTE_RESPONSE="$_DO_REPLY"; return 0; }; }
_dispatch() {   # <stage> — its blocks and inputs, as the dispatch makes them
    export ZBUILD_CURRENT_STAGE="$1" ZBUILD_REPO_ROOT="$TEST_TEMP_DIR"
    _inputs_stage_env "$1" "$PROOT" "$STATE"
    _b=""; stage_blocks_write_v _b "$1" "$STATE" "$REPO_ROOT/config/stages/$1.yaml" "$PROOT" "$ZBUILD_STAGE_INPUTS" "$TEST_TEMP_DIR"
    export ZBUILD_STAGE_BLOCKS="$_b"; : > "$_P"
}
(
    _dispatch issue-acceptance
    # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
    source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null
    _fake_model
    # It sees the change too: build's two changes above are owed its status.
    _DO_REPLY="RQINDX-1: holds — read from the index"$'\n\n'"RQPUSH-1: holds — reported"$'\n\n'"RQPATH-1: holds — no path named"$'\n\n'"$_c: holds — as it stands"$'\n\n'"$_c2: holds — as it stands"
    issue_acceptance_run issue-acceptance "$STATE/pipeline-state.json" >/dev/null 2>&1
)
_p="$(cat "$_P" 2>/dev/null)"
assert_eq "[DO3] [setup] issue-acceptance was called and judged" "pass" "$(jq -r '.outcome // ""' "$ART/issue-acceptance-output.json" 2>/dev/null)"
assert_eq "[DO11] issue-acceptance's own sections name no record and copy none" "" "$(_own_none "$_p")"
for _id in RQINDX-1 RQPUSH-1 RQPATH-1; do
    assert_eq "[DO3] issue-acceptance's prompt draws $_id once, in Records, with its words" "1|yes|yes" "$(_once "$_p" "$_id")"
done

# Run again, its statuses on them standing: it judges each, each run, so each is in full.
(
    _dispatch issue-acceptance
    # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
    source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null
    _fake_model
    _DO_REPLY="RQINDX-1: holds — read from the index"$'\n\n'"RQPUSH-1: holds — reported"$'\n\n'"RQPATH-1: holds — no path named"$'\n\n'"$_c: holds — as it stands"$'\n\n'"$_c2: holds — as it stands"
    issue_acceptance_run issue-acceptance "$STATE/pipeline-state.json" >/dev/null 2>&1
)
assert_eq "[DO3] run again, it is shown RQINDX-1 in full: it judges each, each run" "1|yes|yes" "$(_once "$(cat "$_P" 2>/dev/null)" RQINDX-1)"

# Every other stage that sees a requirement gives its status too, so no stage
# owes one: a record the call judges is still drawn in full.
for _st in design test-author lens-scope; do
    for _id in RQINDX-1 RQPUSH-1 RQPATH-1; do
        zb_rec_answer "$ART/$_st-output.json" "$_st" "$(zb_rec_message engine "$_st" "$_id" "" "$ART/intake-output.json")" "$_id" holds "it holds" '{}' >/dev/null 2>&1
    done
done
(
    _dispatch issue-acceptance
    # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
    source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null
    _fake_model
    _DO_REPLY="RQINDX-1: holds — read from the index"$'\n\n'"RQPUSH-1: holds — reported"$'\n\n'"RQPATH-1: holds — no path named"$'\n\n'"$_c: holds — as it stands"$'\n\n'"$_c2: holds — as it stands"
    issue_acceptance_run issue-acceptance "$STATE/pipeline-state.json" >/dev/null 2>&1
)
assert_eq "[DO8] every stage that sees it holding, a record the call judges is still drawn in full" "1|yes|yes" "$(_once "$(cat "$_P" 2>/dev/null)" RQINDX-1)"

print_test_section "DO4: a record in full carries its fields"
_tx="$(jq -r '[.records[] | select(.kind == "issue-text" and .state == "current") | .id][0] // ""' "$ART/hydrate-output.json")"
_l="$(_pwof "$_p" | grep -E '^- RQPATH-1( \(|:)' || true)"
assert_contains "[DO4] the limit says it is one" "$_l" "limit: true"
assert_contains "[DO4] ...and where in the issue it comes from" "$_l" "source: [1] $_tx:4"
_l="$(_pwof "$_p" | grep -E '^- RQINDX-1( \(|:)' || true)"
assert_eq "[DO4] a requirement that is no limit says nothing of one" "yes|no" "$([[ -n "$_l" ]] && echo yes || echo no)|$([[ "$_l" == *limit* ]] && echo yes || echo no)"

print_test_section "DO5: a lens and its check"
G="$TEST_TEMP_DIR/repo"; mkdir -p "$G/core"
( cd "$G" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'keep\n' > core/x.sh && git add -A && git commit -q -m base
  git checkout -q -b feature && printf 'keep\nguard_off() { :; }\n' > core/x.sh && git commit -qam change ) >/dev/null 2>&1
printf 'diff --git a/core/x.sh b/core/x.sh\n+guard_off() { :; }\n' > "$ART/diff.patch"
_update_stage_status "$STATE/pipeline-state.json" issue-acceptance complete
_LP="$TEST_TEMP_DIR/lens-prompt.txt" _CP="$TEST_TEMP_DIR/check-prompt.txt"
(
    _dispatch lens-red-team
    export ZBUILD_REPO_ROOT="$G" ZBUILD_PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
    # shellcheck source=../../plugins/agent/review-lens/plugin.sh
    source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" 2>/dev/null
    _route_call_claude() {
        local _p="${_ROUTE_PROMPT:-$*}" _id
        if [[ "$_p" == *"try to show that it cannot happen"* ]]; then
            printf '%s' "$_p" > "$_CP"
            _id="$(jq -r '[.records[] | select(.kind == "finding") | .id][0] // ""' "$ART/lens-red-team-output.json" 2>/dev/null)"
            _ROUTE_RESPONSE="$_id: confirmed — it can happen"
        else
            printf '%s' "$_p" > "$_LP"
            _ROUTE_RESPONSE="$(zb_test_lens_lines '{"findings":[{"file":"core/x.sh","category":"logic","severity":"medium","message":"guard_off turns the safety check off","quote":"guard_off() { :; }","trigger":"any run that calls guard_off","accepted_if":"the safety check stays on","introduced":true,"fix":"code"}]}' "$_p")"
            _ROUTE_RESPONSE+=$'\n\n'"$_c: holds — as it stands"$'\n\n'"$_c2: holds — as it stands"
        fi
        return 0
    }
    cd "$G" && _review_lens_run_inner red-team "" "$ART/diff.patch" "$ART/lens-red-team-output.json" "$ART" >/dev/null 2>&1
)
_f="$(jq -r '[.records[] | select(.kind == "finding") | .id][0] // ""' "$ART/lens-red-team-output.json" 2>/dev/null)"
assert_eq "[DO5] [setup] the lens wrote a finding, and its check was called" "yes|yes" "$([[ -n "$_f" ]] && echo yes || echo no)|$([[ -s "$_CP" ]] && echo yes || echo no)"
assert_eq "[DO5] the lens's prompt draws build's change $_c once, in Records, with its words" "1|yes|yes" "$(_once "$(cat "$_LP" 2>/dev/null)" "$_c")"
assert_eq "[DO5] its check's prompt draws the finding it just wrote once, in Records, with its words" "1|yes|yes" "$(_once "$(cat "$_CP" 2>/dev/null)" "$_f")"
assert_eq "[DO11] the lens's own sections name no record and copy none" "" "$(_own_none "$(cat "$_LP" 2>/dev/null)")"
assert_eq "[DO11] its check's own sections name no record and copy none" "" "$(_own_none "$(cat "$_CP" 2>/dev/null)")"

print_test_section "DO6: design and its validator"
_WP="$TEST_TEMP_DIR/design-prompt.txt" _VP="$TEST_TEMP_DIR/validator-prompt.txt"
(
    _dispatch design
    export ZBUILD_REPO_ROOT="$G"
    # shellcheck source=../../plugins/agent/design/plugin.sh
    source "$REPO_ROOT/plugins/agent/design/plugin.sh" 2>/dev/null
    _route_call_claude() {
        local _p="${_ROUTE_PROMPT:-$*}" _t
        if [[ "$_p" == *"You are checking whether a PLAN"* ]]; then
            printf '%s' "$_p" > "$_VP"
            _ROUTE_RESPONSE="$(jq -r '[.records[] | select(.kind == "requirement" and .state == "open" and (.fields.limit | not)) | "\(.id): holds — covered"] + [.records[] | select(.kind == "design-part" and .state == "proposed") | "\(.id): holds — it holds"] | join("\n\n")' "$ART/intake-output.json" "$ART/design-output.json" 2>/dev/null)"
        else
            printf '%s' "$_p" > "$_WP"
            _t="$(grep -m1 -oE '/[^ ]*design-reply\.txt' <<< "$_p")"
            [[ -n "$_t" ]] && printf '%s\n' $'DSINDX: proposed — the plugin reads the index\ntype: spec\ntag: no-code\nrequirements: RQINDX-1 RQPUSH-1 RQPATH-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none\n\nRQINDX-1: holds — covered\n\nRQPUSH-1: holds — covered\n\nRQPATH-1: holds — kept' > "$_t"
            _ROUTE_RESPONSE="done"
        fi
        return 0
    }
    _design_stage_run_inner "$STATE/scope-manifest.md" "$ART" >/dev/null 2>&1
)
_dp="$(jq -r '[.records[] | select(.kind == "design-part" and (.text | contains("reads the index")))][0].id // ""' "$ART/design-output.json" 2>/dev/null)"
assert_eq "[DO6] [setup] design wrote its part, and its validator was called" "yes|yes" "$([[ -n "$_dp" ]] && echo yes || echo no)|$([[ -s "$_VP" ]] && echo yes || echo no)"
assert_eq "[DO6] design's writing call draws RQINDX-1 once, in Records, with its words" "1|yes|yes" "$(_once "$(cat "$_WP" 2>/dev/null)" RQINDX-1)"
assert_eq "[DO6] its validator draws RQINDX-1 once, in Records, with its words" "1|yes|yes" "$(_once "$(cat "$_VP" 2>/dev/null)" RQINDX-1)"
for _w in "$_WP" "$_VP"; do
    assert_eq "[DO6] ${_w##*/}: the limit RQPATH-1 once, in Records, with its words" "1|yes|yes" "$(_once "$(cat "$_w" 2>/dev/null)" RQPATH-1)"
done
assert_eq "[DO6] its validator draws the part just written once, in Records, with its words" "1|yes|yes" "$(_once "$(cat "$_VP" 2>/dev/null)" "$_dp")"
assert_eq "[DO11] design's own sections name no record and copy none" "" "$(_own_none "$(cat "$_WP" 2>/dev/null)")"
assert_eq "[DO11] its validator's own sections name no record and copy none" "" "$(_own_none "$(cat "$_VP" 2>/dev/null)")"

print_test_section "DO7: intake's repository check and its check"
_RP="$TEST_TEMP_DIR/repo-prompt.txt" _CP="$TEST_TEMP_DIR/check-prompt.txt"
(
    _dispatch intake
    export ZBUILD_REPO_ROOT="$G"
    # shellcheck source=../../plugins/agent/intake/plugin.sh
    source "$REPO_ROOT/plugins/agent/intake/plugin.sh" 2>/dev/null
    _route_call_claude() { printf '%s' "${_ROUTE_PROMPT:-$*}" > "$_RP"; _ROUTE_RESPONSE=$'RQINDX-1: holds — still needed\n\nRQPUSH-1: holds — still needed\n\nRQPATH-1: holds — still needed'; return 0; }
    _intake_repo_check "$ART/intake-output.json" "$ART/hydrate-output.json" >/dev/null 2>&1
    _route_call_claude() { printf '%s' "${_ROUTE_PROMPT:-$*}" > "$_CP"; _ROUTE_RESPONSE=$'RQINDX-1: holds — the issue asks it\n\nRQPUSH-1: holds — the issue asks it\n\nRQPATH-1: holds — the issue asks it'; return 0; }
    _IREQ_TEXTS="$ART/hydrate-output.json" _ireq_take check "$ART/intake-output.json" "the issue" >/dev/null 2>&1
)
assert_eq "[DO7] [setup] intake's repository check and its check were called" "yes|yes" "$([[ -s "$_RP" ]] && echo yes || echo no)|$([[ -s "$_CP" ]] && echo yes || echo no)"
assert_eq "[DO7] its repository check draws RQINDX-1 once, in Records, with its words" "1|yes|yes" "$(_once "$(cat "$_RP" 2>/dev/null)" RQINDX-1)"
assert_eq "[DO7] its check draws RQPUSH-1 once, in Records, with its words" "1|yes|yes" "$(_once "$(cat "$_CP" 2>/dev/null)" RQPUSH-1)"
assert_eq "[DO11] intake's repository check's own sections name no record and copy none" "" "$(_own_none "$(cat "$_RP" 2>/dev/null)")"
assert_eq "[DO11] its check's own sections name no record and copy none" "" "$(_own_none "$(cat "$_CP" 2>/dev/null)")"

# ── DO12 ─────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_BLOCKS="$_b" ZBUILD_CURRENT_STAGE=build
# DO12: a redraw that cannot be written fails the compose, saying so.
_c3=""; zb_rec_new_v _c3 "$ART/build-output.json" build change BUWALL "a change after the folder is shut" '{"step":"DSSTEP-1"}' >/dev/null
chmod 444 "$ZBUILD_STAGE_BLOCKS"/*; chmod 555 "$ZBUILD_STAGE_BLOCKS"
_e12="$(stage_prompt_compose_text "own" "judge" "limits" 2>&1 >/dev/null)"; _r12=$?
chmod 755 "$ZBUILD_STAGE_BLOCKS"; chmod 644 "$ZBUILD_STAGE_BLOCKS"/*
assert_eq "[DO12] Records that cannot be written again: no prompt, and the reason said" "1|yes" \
    "$_r12|$([[ "$_e12" == *"stage_prompt_compose: Records could not be written again"* ]] && echo yes || echo "no: $_e12")"
# DO13: --answers with no value takes no part of the call: it is refused, saying so.
_e13="$(stage_prompt_compose_text --answers own judge limits 2>&1 >/dev/null)"; _r13=$?
assert_eq "[DO13] --answers with no ids: no prompt, and the reason said" "1|yes" \
    "$_r13|$([[ "$_e13" == *"stage_prompt_compose: --answers needs the ids the call answers"* ]] && echo yes || echo "no: $_e13")"
_e13p="$(stage_prompt_compose_parts --answers 2>&1 >/dev/null)"; _r13p=$?
assert_eq "[DO13] ...from the stage's text too" "1|yes" \
    "$_r13p|$([[ "$_e13p" == *"stage_prompt_compose: --answers needs the ids the call answers"* ]] && echo yes || echo "no: $_e13p")"
# DO14: no blocks folder set: the reason names it, never a path at the root.
_e14="$(ZBUILD_STAGE_BLOCKS="" stage_prompt_compose_text own judge limits 2>&1 >/dev/null)"; _r14=$?
assert_eq "[DO14] no blocks folder: no prompt, and the reason names ZBUILD_STAGE_BLOCKS" "1|yes" \
    "$_r14|$([[ "$_e14" == *"stage_prompt_compose: ZBUILD_STAGE_BLOCKS is not set"* ]] && echo yes || echo "no: $_e14")"

cleanup_test_env
print_test_results
