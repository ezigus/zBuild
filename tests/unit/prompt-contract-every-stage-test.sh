#!/usr/bin/env bash
# tests/unit/prompt-contract-every-stage-test.sh — every stage that calls a model
# sends a prompt in the contract order (ADR-067 §2, amended).
#
# For every stage whose code calls a model (route_to_model / route_to_model_loop),
# this runs the stage's real prompt code with only the model call stubbed, and
# checks the prompt the stage actually sends:
#
#   E17 [change]: (#2887) each check reads the check's rules; no building call
#   E1 [change]: the six sections, each once, in the contract order — From the
#                repo, What you own, What you judge against, Records, What you
#                must not do, Rules for this stage (#2678: design's records too)
#   E2 [change]: the engine's three blocks sit in their own sections, unchanged
#                — for each check call too: design's, test-author's and build's
#                step check (#2678: an own part that opens with its heading
#                still shows it once)
#   E3 [change]: every model-calling stage has a composer here, or this fails
#   T1 [guard] : test-author is told to check the new value or file itself, not
#                only that the step finished without an error
#   E5 [change]: no stage frames a persona itself — no prompt a stage sends
#                carries the perspective of a persona a shipped template pins a
#                stage to (a lens persona's perspective IS its lens question,
#                which the lens states as its own job), and no plugin calls
#                persona_stage_framing (the persona reaches the model through the
#                provider, ADR-054 amended)
#   E6 [change]: every stage's What you own opens with its job — not with a
#                heading, the output-contract boilerplate, a role sentence
#                ("You are a/the …") or a list of its tools ("You have …"): the engine's rules point at this section as
#                the whole of the stage's job, so it must say what that job is
#                first (#1801: plan's job sentence sat 40 lines down)
#   E15 [change]: no prompt a stage sends (its checks' too) shows a record line
#                with a numbered id as its form: a record is shown as <its id>,
#                so a new record is never written numbered (ADR-067 §5)
#   E7 [change]: every call that asks for records (the lenses, issue-acceptance
#                and intake's check too, #2778) states the record form in one
#                shared wording (zb_record_form_v): text that carries on, the
#                only lines, and a quote: line that holds only the quote — the
#                rule the block-form prompts state (#2609), kept for records
#   E11 [change]: (#2678 review) every stage that answers findings is shown the
#                answer lines in one wording (zb_record_answer_form_v), its
#                fix: line naming the kinds that are not its own
#   E14 [change]: (decided with the user 2026-12-14) the engine's rules ask a
#                stage's status once, in one wording (zb_record_seen_form_v), on
#                the kinds it answers, and its checks' on the kinds it makes too
#                (#2887); never on a kind its own code states (states_itself,
#                #2800)
#   E16 [change]: (#2887) no stage's own prompt shows a holds line
#   E12 [change]: (ADR-067 §7, decided with the user 2026-12-07) every stage
#                that answers findings is told it may answer a finding its own
#                check raised, and that its check decides; and (ADR-077 §5)
#                that it closes one it raised itself, never answering it
#   E13 [change]: (decided with the user 2026-12-07) every single model call of
#                a rebuilt stage takes its reply through the one call take
#                (zb_rec_call_take), with no ask of its own
#   E10 [change]: (#2678 review: one take, not copies) build and test-author,
#                whose calls write their records to a reply file as they go,
#                take them through the one loop take (zb_rec_loop_take), with
#                no ask or take of their own
#   E9 [change]: (#2678 review) a stage that keeps records is never shown the
#                ANSWER line form its take refuses
#   E8 [change]: every stage that answers other stages' findings shows its
#                not mine with the fix: line that names what must change
#                (ADR-077) — design as build and test-author do
#   M1-M6 [change] (#2548, ADR-054 §8 amended): each rule a persona held about
#                one kind of job is in the prompt of the call that does it —
#                test-author (the false case, boundaries, an empty result,
#                values derived not hard-coded), build (no more and no less,
#                the simplest way, a failing test understood first), issue-
#                acceptance (a behaviour runs when the program runs; a file
#                nothing uses), test-author's check (a narrower test does not
#                do the part), design (the smallest plan, the code's own
#                patterns); M5 (monitor) went with the monitor stage (#2680)
#   E4 [moved]  : (#2363) "read data the way its writer writes it" (#1799) is a
#                rule about writing code: it left the engine's rules for build,
#                test-author and the review lenses — engine-blocks-shared-only B4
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
export ZBUILD_RUN_ID="prompt-contract" ZBUILD_STAGE_TRY=1
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
print_test_header "every model-calling stage sends a prompt in the contract order"
setup_test_env "prompt-contract-every-stage"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_RUN_ID="prompt-contract-$$"
unset ZBUILD_STAGE_INPUTS ZBUILD_SCOPE_MANIFEST ZBUILD_CYCLE_FEEDBACK_DIR

# The engine's blocks, each with a sentinel, so E2 can find them.
export ZBUILD_STAGE_BLOCKS="$TEST_TEMP_DIR/blocks"
mkdir -p "$ZBUILD_STAGE_BLOCKS"
printf 'REPO-BLOCK-SENTINEL\n' > "$ZBUILD_STAGE_BLOCKS/from-repo.md"
printf 'PREVIOUS-WORK-SENTINEL\n' > "$ZBUILD_STAGE_BLOCKS/previous-work.md"
printf 'RULES-BLOCK-SENTINEL\n' > "$ZBUILD_STAGE_BLOCKS/rules.md"
# #2458: and the forms a judging call composes from; #2887: and a check.
printf 'PREVIOUS-WORK-SENTINEL\n' > "$ZBUILD_STAGE_BLOCKS/previous-work-fresh.md"
printf 'RULES-BLOCK-SENTINEL\n' > "$ZBUILD_STAGE_BLOCKS/rules-fresh.md"; printf 'RULES-BLOCK-SENTINEL\nCHECK-RULES\n' > "$ZBUILD_STAGE_BLOCKS/rules-check.md"

RAW="$TEST_TEMP_DIR/raw"; mkdir -p "$RAW"

# _fixture <name> — a throwaway git repo with state/artifacts, a scope manifest,
# a plan and a design. Echoes the artifacts dir.
_fixture() {
    local fix="$TEST_TEMP_DIR/fix-$1" ad
    ad="$fix/state/artifacts"; mkdir -p "$ad" "$fix/tests"
    git -C "$fix" init -q -b main >/dev/null 2>&1
    git -C "$fix" config user.email t@e.st; git -C "$fix" config user.name t
    printf 'assert_eq "[SPEC-1] placeholder" "1" "$got"\n' > "$fix/tests/acc-test.sh"
    git -C "$fix" add -A >/dev/null 2>&1; git -C "$fix" commit -q -m seed >/dev/null 2>&1
    printf 'scope: all\n' > "$fix/state/scope-manifest.md"
    printf '{"schema_version":1}\n' > "$fix/state/pipeline-state.json"
    printf '%s\n' '{"schema_version":1,"title":"t","goal":"g","steps":[{"id":"s1","description":"d","files":["foo.sh"],"estimated_lines":5}],"estimated_total_lines":5,"notes":""}' > "$ad/plan.json"
    zb_test_design "$ad" $'DSRSLT: proposed — the stage writes its result on every exit\ntype: spec\ntag: code\nrequirements: RQRSLT-1\nparts: When: it runs\nparts: Then: its result is written\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' >/dev/null
    zb_test_requirements "$fix/req/artifacts" '{"requirements":[{"id":"RQRSLT-1","text":"make the stage write its result"}]}' >/dev/null
    cp "$fix/req/artifacts/intake-output.json" "$ad/"   # a run keeps every output in one folder
    zb_test_stage_index "$fix/state/stage-inputs.json" "design_records=$ad/design-output.json" "intake_records=$ad/intake-output.json"
    export ZBUILD_STAGE_INPUTS="$fix/state/stage-inputs.json"
    printf '%s' "$ad"
}

# One composer per model-calling stage. Each runs in a subshell, sources the
# real plugin, stubs only the model call, and writes the prompt the plugin
# built to $RAW/<stage>.txt.
# #2445: intake's model calls write and check the issue's requirement list.
_c_intake() { ( ad="$(_fixture intake)"; export ZBUILD_REPO_ROOT="${ad%/state/artifacts}"
    export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
    _route_call_claude() {   # the model, at our innermost wrapper (ADR-012)
        if [[ "$2" == *"Your job: check the list of requirements"* ]]; then printf '%s' "$2" > "$RAW/intake-check.txt"; _ROUTE_RESPONSE='LOOP_COMPLETE'
        else [[ -s "$RAW/intake.txt" ]] || printf '%s' "$2" > "$RAW/intake.txt"; _ROUTE_RESPONSE=$'RQTYPO: open — fix the typo\nsource: HYTEXT-1:2'; fi; return 0; }
    _intake_requirements_take '{"title":"Fix a typo","body":"1. Fix the typo in README.md"}' "$ad/intake-output.json" "$(zb_test_issue_texts "$ad" '{"title":"Fix a typo","body":"1. Fix the typo in README.md"}')" ) >/dev/null 2>&1; }
_c_design() { ( ad="$(_fixture design)"; export ZBUILD_REPO_ROOT="${ad%/state/artifacts}"
    export ZBUILD_CURRENT_STAGE=design; unset ZBUILD_STAGE_FILE   # as design runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
    route_to_model() { printf '%s' "$2" > "$RAW/design.txt"; return 1; }
    _design_stage_run_inner "${ad%/artifacts}/scope-manifest.md" "$ad" ) >/dev/null 2>&1; }
_c_build() { ( ad="$(_fixture build)"; export ZBUILD_REPO_ROOT="${ad%/state/artifacts}"
    export ZBUILD_CURRENT_STAGE=build; unset ZBUILD_STAGE_FILE   # as build runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    route_to_model_loop() { cp "$2" "$RAW/build.txt"; _ROUTE_LOOP_TERMINATED_REASON=done_sentinel; return 1; }
    _route_resolve_max_iterations() { echo 1; }
    _route_loop_close_final_banner() { :; }
    _build_stage_run_inner "${ad%/artifacts}/scope-manifest.md" "" "$ad/diff.patch" "$ad/build-output.json" "$ad" ) >/dev/null 2>&1; }
_c_test_author() { ( ad="$(_fixture test-author)"; export ZBUILD_REPO_ROOT="${ad%/state/artifacts}" ZBUILD_ARTIFACT_DIR="$ad"
    export ZBUILD_CURRENT_STAGE=test-author; unset ZBUILD_STAGE_FILE   # as test-author runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    route_to_model_loop() { cp "$2" "$RAW/test-author.txt"; _ROUTE_LOOP_TERMINATED_REASON=router_timeout; return 1; }
    resolve_tier() { printf 'T2'; }
    test_author_run test-author "${ad%/artifacts}/pipeline-state.json" ) >/dev/null 2>&1; }
_c_review_lens() { ( ad="$(_fixture review-lens)"; export ZBUILD_CURRENT_STAGE=lens-correctness; unset ZBUILD_STAGE_FILE   # a lens stage (ADR-054)
    source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" >/dev/null 2>&1
    route_to_model() { printf '%s' "$2" > "$RAW/review-lens.txt"; return 1; }
    resolve_tier() { printf 'T2'; }
    printf 'diff --git a/foo.sh b/foo.sh\n+echo hi\n' > "$ad/bundle.txt"
    _review_lens_run_inner correctness "${ad%/artifacts}/scope-manifest.md" "$ad/bundle.txt" "$ad/lens.json" "$ad" ) >/dev/null 2>&1; }
# #2369: design's second model call — does the design cover the issue? Captured
# beside design's own prompt and checked like a stage.
_c_design_coverage() { ( ad="$(_fixture design-coverage)"; export ZBUILD_REPO_ROOT="${ad%/state/artifacts}"
    export ZBUILD_CURRENT_STAGE=design; unset ZBUILD_STAGE_FILE   # as design runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
    route_to_model() { printf '%s' "$2" > "$RAW/design-coverage.txt"; printf 'RQRSLT-1: holds — covered by DSRSLT-1\n\nDSRSLT-1: holds — it holds\n'; }
    _design_validate "$ad/design-output.json" "${ad%/state/artifacts}/req/artifacts/intake-output.json" "" "" "" T2 ) >/dev/null 2>&1; }
_c_issue_acceptance() { ( ad="$(_fixture issue-acceptance)"; sd="${ad%/artifacts}"
    zb_test_issue_output "$ad" "ISSUE-TEXT: make the stage write its result" >/dev/null
    printf 'diff --git a/foo.sh b/foo.sh\n' > "$ad/diff.patch"
    # #2679: it judges intake's requirements, from intake's records.
    zb_test_stage_index "$sd/idx.json" "hydrate_records=$ad/hydrate-output.json" "design_records=$ad/design-output.json" \
        "diff_patch=$ad/diff.patch" "intake_records=$ad/intake-output.json"
    export ZBUILD_CURRENT_STAGE=issue-acceptance; unset ZBUILD_STAGE_FILE   # as issue-acceptance runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" >/dev/null 2>&1
    route_to_model() { printf '%s' "$2" > "$RAW/issue-acceptance.txt"; return 1; }
    ZBUILD_STAGE_INPUTS="$sd/idx.json" ZBUILD_ARTIFACT_DIR="$ad" ZBUILD_REPO_ROOT="${sd%/state}" \
        issue_acceptance_run issue-acceptance "$sd/pipeline-state.json" ) >/dev/null 2>&1; }
# #2614 (ADR-069; audit E): intake's repository check, over its own requirements.
_c_intake_repo() { ( ad="$(_fixture intake-repo)"; sd="${ad%/artifacts}"
    export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
    _t="$(zb_test_issue_texts "$sd" '{"title":"Result","body":"ISSUE-TEXT: make the stage write its result"}')"
    ( _route_call_claude() {   # the model, at our innermost wrapper (ADR-012)
          if [[ "$2" == *"check the list of requirements"* ]]; then _ROUTE_RESPONSE="$(zb_test_intake_holds "$2")"; else _ROUTE_RESPONSE=$'RQRSLT: open — the stage writes its result\nsource: HYTEXT-1:1'; fi; return 0; }
      _intake_write_requirements "$sd" '{"title":"Result","body":"ISSUE-TEXT: make the stage write its result"}' "$_t" ) >/dev/null 2>&1
    _route_call_claude() { printf '%s' "$2" > "$RAW/intake-repo.txt"; return 1; }   # the model, at our innermost wrapper
    ZBUILD_ARTIFACT_DIR="$ad" ZBUILD_REPO_ROOT="${sd%/state}" _intake_repo_check "$sd/intake-output.json" "$_t" ) >/dev/null 2>&1; }
# #2370: test-author's check of its own tests (#2678: one call over its test
# records). Checked beside test-author's own prompt.
_c_test_author_check() { ( ad="$(_fixture test-author-check)"; R="${ad%/state/artifacts}"
    export ZBUILD_REPO_ROOT="$R"
    export ZBUILD_CURRENT_STAGE=test-author; unset ZBUILD_STAGE_FILE   # as test-author runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    printf 'assert_eq "[DSRSLT-1] x" 1 "$got"\n' > "$R/tests/acc-test.sh"
    _ta_records_set "$ad" add >/dev/null 2>&1
    route_to_model() { printf '%s' "$2" > "$RAW/test-author-check.txt"; return 1; }
    _ta_check "$ad/design-output.json" "$R" T2 "$ad" ) >/dev/null 2>&1; }

# Build's step check: one call over build's change records.
_c_build_check() { ( ad="$(_fixture build-check)"; R="${ad%/state/artifacts}"
    export ZBUILD_REPO_ROOT="$R" ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse HEAD)"
    zb_test_design "$ad" $'DSRSLT: proposed — the stage writes its result on every exit\ntype: spec\ntag: code\nrequirements: RQRSLT-1\nparts: When: it runs\nparts: Then: its result is written\n\nDSSTEP: proposed — write the result in foo.sh\ntype: step\nareas: foo.sh\nserves: DSRSLT-1\nwork: the change — serves DSRSLT-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' >/dev/null
    git -C "$R" checkout -q -b work >/dev/null 2>&1; printf 'write_result\n' > "$R/foo.sh"; git -C "$R" add -A >/dev/null 2>&1; git -C "$R" commit -qm step >/dev/null 2>&1
    export ZBUILD_CURRENT_STAGE=build; unset ZBUILD_STAGE_FILE   # as build runs (ADR-054)
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    _build_steps_load "$ad/design-output.json"
    printf 'BUSTEP: done — writes it\nstep: DSSTEP-1\nquote: foo.sh | write_result\n' > "$ad/r.txt"; printf 'p\n' > "$ad/p.txt"
    _BUILD_REPLY_FILE="$ad/r.txt" _build_take "$R" "$ad" "$ad/p.txt" T2
    route_to_model() { printf '%s' "$2" > "$RAW/build-check.txt"; return 1; }
    _build_steps_check "$R" "$ad" T2 ) >/dev/null 2>&1; }

# ─── E3: every model-calling stage has a composer ───────────────────────────
STAGES=()
for _d in "$REPO_ROOT"/plugins/*/*/; do
    _calls=0
    for _f in "$_d"*.sh "$_d"lib/*.sh; do
        [[ -f "$_f" ]] || continue
        # A call of its own, or through one of the shared takes (#2678).
        grep -qE '^[^#]*(route_to_model(_loop)?|zb_rec_call_take|zb_rec_loop_take)[[:space:]]' "$_f" && { _calls=1; break; }
    done
    [[ $_calls -eq 1 ]] && STAGES+=("$(basename "$_d")")
done
_missing=""
for _s in "${STAGES[@]}"; do
    declare -F "_c_${_s//-/_}" >/dev/null 2>&1 || _missing+="$_s "
done
assert_eq "[E3] every model-calling stage has a composer here" "" "$_missing"
assert_eq "[E3] the model-calling stages were found (fixture live; 6 since #2680 removed monitor)" "1" "$([[ ${#STAGES[@]} -ge 6 ]] && echo 1 || echo 0)"

SECTIONS=("## From the repo" "## What you own" "## What you judge against" "## Records" "## What you must not do" "## Rules for this stage")

# _section_of <file> <line-text> — the contract section a line sits in.
_section_of() {
    awk -v want="$2" '/^## (From the repo|What you own|What you judge against|Records|What you must not do|Rules for this stage)$/ { sec = $0 }
        $0 == want { print sec; exit }' "$1"
}

_check() {
    local s="$1" f="$2"
    if [[ ! -s "$f" ]]; then
        assert_fail "[E1] $s: the prompt it sends was captured" "nothing captured at $f"
        return
    fi
    local rc=0; stage_prompt_check "$f" || rc=$?
    assert_eq "[E1] $s: the six sections in the contract order" "0" "$rc"
    local h counts=""
    for h in "${SECTIONS[@]}"; do counts+="$(grep -cxF -- "$h" "$f" || true) "; done
    assert_eq "[E1] $s: each section once" "1 1 1 1 1 1 " "$counts"
    assert_eq "[E2] $s: From the repo holds the engine's block" "## From the repo" "$(_section_of "$f" REPO-BLOCK-SENTINEL)"
    assert_eq "[E2] $s: Records holds the engine's block" "## Records" "$(_section_of "$f" PREVIOUS-WORK-SENTINEL)"
    assert_eq "[E2] $s: Rules for this stage holds the engine's block" "## Rules for this stage" "$(_section_of "$f" RULES-BLOCK-SENTINEL)"
}

for _s in "${STAGES[@]}"; do
    declare -F "_c_${_s//-/_}" >/dev/null 2>&1 || continue
    "_c_${_s//-/_}"
    _check "$_s" "$RAW/$_s.txt"
done
_c_intake_repo
_check "intake (repository check)" "$RAW/intake-repo.txt"
_c_test_author_check
_check "test-author (check)" "$RAW/test-author-check.txt"
_c_build_check
_check "build (step check)" "$RAW/build-check.txt"
_c_design_coverage
_check "design (coverage call)" "$RAW/design-coverage.txt"

# ─── PN3: no stage's prompt names a stage (audit E, F28) ─────────────────────
# shellcheck source=../lib/stage-named.sh
source "$REPO_ROOT/tests/lib/stage-named.sh"
# What a prompt shows as data is set aside: a path, and who answered a record.
for f in "$RAW"/*.txt; do
    _t="$(grep -v '^ *-* *answer from ' "$f" | tr -s '[:space:]' '\n' | grep -v /)"
    assert_eq "[PN3] ${f##*/}: names no stage" "" "$(zb_test_stage_named "$_t")"
done

# ─── #2866/DN1: design's own text names no stage ───────────────────────────
# Its writing and coverage calls, whole: no stage by name, by a stand-in or as
# a word (ADR-067 §3). Set aside: the records the prompt shows (data) and the
# engine's own section headings.
_set_aside() { awk '/^[A-Z][A-Z0-9]+-[0-9]+(\.[0-9]+)*: /{r=1} r && /^$/{r=0; next} !r && !/^ *- \[?[A-Z][A-Z0-9]+-[0-9]+/' "$1" \
    | grep -v '^## ' | tr -s '[:space:]' '\n' | grep -v / || true; }
for _s in design design-coverage; do
    assert_eq "[#2866/DN1] (fixture) $_s's prompt was captured" "yes" "$([[ -s "$RAW/$_s.txt" ]] && echo yes || echo no)"
    assert_eq "[#2866/DN1] $_s's prompt names no stage, by name, stand-in or word" "" \
        "$(zb_test_other_stage_words "$REPO_ROOT" "$(_set_aside "$RAW/$_s.txt")")"
done
for _s in test-author test-author-check build build-check; do
    assert_eq "[#2868/TB1] (fixture) $_s's prompt was captured" "yes" "$([[ -s "$RAW/$_s.txt" ]] && echo yes || echo no)"
    assert_eq "[#2868/TB1] $_s's prompt names no stage, by name, stand-in or word" "" \
        "$(zb_test_other_stage_words "$REPO_ROOT" "$(_set_aside "$RAW/$_s.txt")")"
done

# Every stage's prompt, whole, its headings too: it names no other stage, and the
# engine's headings name none; a stage may name itself (#2870, ADR-067 §3). Set aside: the records shown and the issue's
# own words (data).
for f in "$RAW"/*.txt; do
    assert_eq "[#2870/NS1] ${f##*/}: the whole prompt, headings too, names no stage but as itself (Rules for this stage)" "" \
        "$(zb_test_other_stage_words "$REPO_ROOT" "$(awk '/^[A-Z][A-Z0-9]+-[0-9]+(\.[0-9]+)*: /{r=1} r && /^$/{r=0; next} !r && !/^ *- \[?[A-Z][A-Z0-9]+-[0-9]+/ && !/ISSUE-TEXT: /' "$f" | tr -s '[:space:]' '\n' | grep -v / || true)")"
done

# ─── E5: no stage frames a persona ──────────────────────────────────────────
_persp=()
# The personas the stages run as: each manifest's `personas:` block (ADR-054 §8).
_pinned="$(awk '/^personas:/ { p = 1; next } p && /^[^[:space:]]/ { p = 0 } p && /^  [A-Za-z0-9_-]+:/ { print $2 }' \
    "$REPO_ROOT"/config/stages/*.yaml | sort -u)"
for _pid in $_pinned; do
    _pm="$REPO_ROOT/plugins/persona/$_pid/manifest.yaml"
    _pp="$(awk '/^[[:space:]]+perspective:/ { sub(/^[[:space:]]+perspective:[[:space:]]*/, ""); gsub(/^"|"$/, ""); print; exit }' "$_pm")"
    [[ ${#_pp} -ge 30 ]] && _persp+=("${_pp:0:60}")
done
assert_eq "[E5] the persona perspectives were read (fixture live)" "1" "$([[ ${#_persp[@]} -ge 4 ]] && echo 1 || echo 0)"
_framed=""
for _s in "${STAGES[@]}" test-author-check build-check design-coverage; do
    [[ -s "$RAW/$_s.txt" ]] || continue
    for _pp in "${_persp[@]}"; do
        grep -qF -- "$_pp" "$RAW/$_s.txt" && { _framed+="$_s "; break; }
    done
done
assert_eq "[E5] no stage's prompt carries a persona's perspective" "" "$_framed"
_callers="$(grep -rlE '^[^#]*persona_stage_framing' "$REPO_ROOT/plugins" --include='*.sh' 2>/dev/null | grep -v '/tests/' || true)"
assert_eq "[E5] no plugin frames a persona itself" "" "$_callers"

# ─── E6: What you own opens with the job ─────────────────────────────────────
_bad=""
for _s in "${STAGES[@]}" test-author-check build-check design-coverage; do
    f="$RAW/$_s.txt"; [[ -s "$f" ]] || continue
    _first="$(awk '/^## What you own/{p=1;next} p && NF {print; exit}' "$f")"
    if [[ "$_first" =~ ^# || "$_first" == *"OUTPUT CONTRACT"* || "$_first" =~ ^You\ are\ (an?|the)\  \
          || "$_first" =~ ^You\ have\  ]]; then
        _bad+="$_s($_first) "
    fi
done
assert_eq "[E6] every stage's What you own opens with its job" "" "$_bad"

# ─── E15: no numbered id as a record's form ──────────────────────────────────
_bad=""
for f in "$RAW"/*.txt; do
    _n="$(grep -oE '[A-Z][A-Z0-9]{3,}-[0-9]+: [a-z-]+ (—|–|--?) [^<]*<[^>]*>' "$f")" && { _s="${f##*/}"; _bad+="${_s%.txt}(${_n%%$'\n'*}) "; }
done
assert_eq "[E15] no prompt shows a record line with a numbered id as its form" "" "$_bad"

# ─── M1-M6: the job rules a persona held are in the prompts ─────────────────
_m() {  # <label> <stage capture> <text>
    assert_contains "$1" "$(cat "$RAW/$2.txt" 2>/dev/null)" "$3"
}
_m "[M1] test-author: test the case where a condition is false" test-author "the case where it is false"
_m "[M1] ...the values at each boundary" test-author "at each boundary"
_m "[M1] ...a test that finds nothing must fail" test-author "must fail when it finds nothing"
_m "[M1] ...derive what a test compares against" test-author "never hard-code a value that changes"
_m "[M2] build: no more and no less than was decided" build "no more and no less"
_m "[M2] ...the simplest way that works" build "the simplest change"
_m "[M2] ...a failing test understood before anything else" build "find out why it fails before you change anything else"
_m "[M2] ...the edge cases the requirements name" build "the edge cases the requirements name"
_m "[M2] ...a gap between what was asked and what the code can do is said" build "say so in your answer"
_m "[M3] issue-acceptance: a behaviour runs when the program runs" issue-acceptance "runs when the program runs"
_m "[M3] ...a new file nothing uses" issue-acceptance "a new file nothing uses"
_m "[M3] ...a test put off is not a test" issue-acceptance "a test the change puts off"
_m "[M3] ...behaviour made optional does not meet it" issue-acceptance "behaviour the change makes optional"
_m "[M4] test-author's check: a narrower test does not do the part" test-author-check "narrower than its SPEC"
_m "[#2856/AS1] test-author: an assertion tests its SPEC's Given, When and Thens, and nothing more" test-author "its SPEC's Given, When and Thens, and nothing more"
_m "[#2856/AS1] test-author's check: an assertion that checks more than its SPEC's parts does not correspond" test-author-check "checks more than its SPEC's parts"
_m "[#2856/AS1] test-author: the false case and the boundaries of its SPEC's own condition are part of that SPEC" test-author "the case where its condition is false and the values at its boundaries are part of it"
_m "[#2856/AS1] test-author's check: ...and so are not more than it" test-author-check "the case where its condition is false and the values at its boundaries are part of it"
_m "[M7] intake's check: a listed requirement narrower than the issue misses the rest" intake-check "narrower than the issue's words"
_m "[M6] design: the smallest plan" design "the smallest plan"
_m "[M8] design's coverage check: a requirement too loose for any SPEC to settle is said so" design-coverage "the issue must be fixed by its owner"
_m "[M6] ...the patterns the code already follows" design "patterns the code already follows"

# ─── T1: test-author checks the value itself ────────────────────────────────
_ta="$(cat "$RAW/test-author.txt" 2>/dev/null)"
assert_contains "[T1] test-author is told to check the new value or file itself" \
    "$_ta" "the new value or file itself"
assert_contains "[T1] ...not only that the step finished without an error" \
    "$_ta" "not only that the step finished without an error"

# ─── E7: one record form, worded once ───────────────────────────────────────
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
_form=""; zb_record_form_v _form 2>/dev/null || true
assert_contains "[E7] the shared wording says a quote: line holds only the quote" "$_form" "A quote: line holds only the quote, copied as it is"
_bad7=""
for _s in intake intake-check design build test-author intake-repo test-author-check build-check design-coverage issue-acceptance review-lens; do
    _t7="$(tr '\n' ' ' < "$RAW/$_s.txt" 2>/dev/null | tr -s ' ')"
    [[ -n "$_form" && "$_t7" == *"$(tr '\n' ' ' <<< "$_form" | tr -s ' ' | sed 's/ $//')"* ]] || _bad7+="$_s "
done
assert_eq "[E7] every call that asks for records states the record form in the shared wording" "" "$_bad7"

# ─── E8: a not mine names the kind that must change ─────────────────────────
_bad8=""
for _s in design build test-author; do
    _t8="$(tr -s '[:space:]' ' ' < "$RAW/$_s.txt" 2>/dev/null)"
    [[ "$_t8" =~ \<its\ id\>:\ not-mine\ —\ [^:]*\ fix:\ \<the\ kind\ that\ must\ change ]] || _bad8+="$_s "
done
assert_eq "[E8] every stage that answers findings shows a not mine with its fix: line" "" "$_bad8"

# ─── E9: one answer form ───────────────────────────────────────────────────
# The engine's rules, as it builds them for each stage's working call.
_bad9=""
for _s in intake design build test-author; do
    _r9="" _r9f=""
    _stage_block_rules_pair_v _r9 _r9f "$_s" "$TEST_TEMP_DIR/state9" "$REPO_ROOT/config/stages/$_s.yaml" 2>/dev/null
    [[ -n "$_r9" ]] || { _bad9+="$_s(no rules) "; continue; }
    [[ "$_r9" == *'ANSWER <its id>'* ]] && _bad9+="$_s "
done
assert_eq "[E9] a stage that keeps records is shown no ANSWER line form, only its own record form" "" "$_bad9"

# ─── E11: one answer wording ───────────────────────────────────────────────
_bad11=""
for _sk in "design:design-part" "build:change" "test-author:test"; do
    _s="${_sk%%:*}"; _a11=""
    zb_record_answer_form_v _a11 "${_sk#*:}" 2>/dev/null || { _bad11+="$_s(no shared wording) "; continue; }
    _t11="$(tr -s '[:space:]' ' ' < "$RAW/$_s.txt" 2>/dev/null)"
    _w11="$(tr -s '[:space:]' ' ' <<< "$_a11" | sed 's/^ //; s/ $//')"
    while IFS= read -r _l11; do
        _l11="$(tr -s '[:space:]' ' ' <<< "$_l11" | sed 's/^ //; s/ $//')"
        [[ -z "$_l11" || "$_t11" == *"$_l11"* ]] || { _bad11+="$_s(${_l11:0:30}) "; break; }
    done <<< "$_a11"
done
assert_eq "[E11] every stage that answers findings shows the answer lines in the one wording" "" "$_bad11"
_k11=""; zb_record_answer_form_v _k11 design-part 2>/dev/null
assert_contains "[E11] ...its fix: line names the kinds a finding may name, the same for every stage (ADR-068 §4)" "$_k11" "fix: <the kind that must change: change, design-part, issue-text, requirement or test; if you cannot tell which, each it could be (such as change or test), and say so in your words, not on this line; a list has spaces, commas, \"or\" or \"and\" between>"

# ─── E12: its own check's findings ─────────────────────────────────────────
_bad12=""
for _s in design build test-author; do
    _t12="$(tr -s '[:space:]' ' ' < "$RAW/$_s.txt" 2>/dev/null)"
    [[ "$_t12" == *"A finding of yours: answer it fixed or wrong by its id, saying why, or close it once you no longer find it: <its id>: closed — <why you no longer find it> A question of yours is never answered fixed or wrong: close it, saying why. An answer to a finding of yours has no fix: line. While you still find it, leave it as it is."* ]] || _bad12+="$_s(one-rule) "
    # Nothing else in its prompt tells it to answer every finding it is given, its own among them.
    [[ "$_t12" != *"Every finding you are given is answered"* ]] || _bad12+="$_s(answer-every) "
done
assert_eq "[E12] every stage that answers findings may answer its own check's, which decides, and closes one it raised itself (ADR-077 §5)" "" "$_bad12"

# ─── E14: every stage that answers kinds is asked their status ─────────────
_e14() {   # <rules> <kinds> — the form for <kinds> once in <rules>, or none for none
    local _x _w="" _n; _x="$(tr -s '[:space:]' ' ' <<< "$1")"
    [[ -n "$2" ]] || { [[ "$_x" != *"gets your status by its id"* ]]; return; }
    zb_record_seen_form_v _w "$2"; _w="$(tr -s '[:space:]' ' ' <<< "$_w" | sed 's/^ //; s/ $//')"
    _n="${_x//"$_w"/}"; (( (${#_x} - ${#_n}) == ${#_w} ))
}
_bad14=""
for _sf in "$REPO_ROOT"/config/stages/*.yaml; do
    _s="$(basename "$_sf" .yaml)"; _sv14="" _r14="" _r14f="" _cr14="" _si14=""
    zb_manifest_records_v _sv14 "$_sf" answers 2>/dev/null; zb_manifest_records_v _cr14 "$_sf" creates 2>/dev/null
    _cr14=" $_cr14 "; _svf14="$_sv14 ${_cr14// finding / }"   # #2887: a check also judges what its stage makes, never a finding
    zb_manifest_records_v _si14 "$_sf" states_itself 2>/dev/null
    for _k14 in $_si14; do _sv14=" $_sv14 "; _sv14="${_sv14// $_k14 / }"; _svf14=" $_svf14 "; _svf14="${_svf14// $_k14 / }"; done
    read -r -a _a14 <<< "$_sv14"; _sv14="${_a14[*]}"; read -r -a _a14 <<< "$_svf14"; _svf14="${_a14[*]}"
    _stage_block_rules_pair_v _r14 _r14f "$_s" "$TEST_TEMP_DIR/state14" "$_sf" 2>/dev/null
    _e14 "$_r14" "$_sv14" || _bad14+="$_s(full) "; _e14 "$_r14f" "$_sv14" || _bad14+="$_s(fresh) "; _e14 "${_SBR_CHECK_RULES:-}" "$_svf14" || _bad14+="$_s(check) "
done
assert_eq "[E14] every stage is asked its status once, in the one wording, on the kinds it answers, and its checks on the kinds it makes too" "" "$_bad14"
_w14=""; zb_record_seen_form_v _w14 "change test"
assert_contains "[E14] ...the wording names them as the kinds it makes or answers, never the kinds it only reads (ADR-077 §6)" "$_w14" "Each record marked answer this under Records, of the kinds you make or answer (change, test), gets your status"

# ─── E16: one form for a record that holds, in the engine's words ─────────
_bad16=""
for _f in "$RAW"/*.txt; do grep -qE '<[^>]+>: holds — |is answered by a finding|by its id, one block|holds,? or (its|one|a) finding|its holds or' "$_f" && _bad16+="$(basename "$_f" .txt) "; done
assert_eq "[E16] no stage's own prompt, in any call, shows a holds line, or says how one that does not hold is answered: the engine's rules do (E14)" "" "$_bad16"
assert_contains "[E16] ...saying a record that does not hold gets no line of its own" "$_w14" "One that does not hold gets no line of its own: a finding of yours about it is its answer"
_si14=""; zb_manifest_records_v _si14 "$REPO_ROOT/config/stages/intake.yaml" states_itself 2>/dev/null
_r14="" _r14f=""; _stage_block_rules_pair_v _r14 _r14f intake "$TEST_TEMP_DIR/state14" "$REPO_ROOT/config/stages/intake.yaml" 2>/dev/null
assert_eq "[E14] intake states the issue's text itself: only its check is asked a status, on its requirements (#2800)" "issue-text|no|yes|no" \
    "$_si14|$([[ "$_r14$_r14f" == *"gets your status"* ]] && echo yes || echo no)|$([[ "${_SBR_CHECK_RULES:-}" == *"make or answer (requirement), gets your status"* ]] && echo yes || echo no)|$([[ "$_r14$_r14f" == *issue-text* ]] && echo yes || echo no)"
_bad17=""   # E17 (#2887): each check reads the check's rules; no building call does
for _f in intake-check intake-repo test-author-check build-check design-coverage; do grep -q CHECK-RULES "$RAW/$_f.txt" || _bad17+="$_f "; done
for _f in intake design build test-author; do grep -q CHECK-RULES "$RAW/$_f.txt" && _bad17+="$_f(building) "; done
assert_eq "[E17] every check, and no building call, is composed with the check's rules" "" "$_bad17"

# ─── E13: one call take ────────────────────────────────────────────────────
_bad13=""
for _f in plugins/agent/design/lib/run.sh plugins/agent/design/lib/validate.sh plugins/agent/intake/lib/reply.sh \
          plugins/agent/intake/lib/repo-check.sh plugins/agent/test-author/lib/reply.sh plugins/agent/build/lib/steps.sh; do
    grep -qE '^_(design|dval|ireq|irc|tck|bsj)_ask\(\)' "$REPO_ROOT/$_f" && _bad13+="$_f(its own ask) "
    grep -qE '^[[:space:]]*zb_rec_reply_take ' "$REPO_ROOT/$_f" && _bad13+="$_f(the take, not the call take) "
    grep -qE '^[^#]*zb_rec_call_take ' "$REPO_ROOT/$_f" || _bad13+="$_f(no call take) "
    grep -qE '^[^#]*route_to_model[[:space:]]' "$REPO_ROOT/$_f" && _bad13+="$_f(a call of its own) "
done
assert_eq "[E13] every single model call takes its reply through the one call take" "" "$_bad13"

# ─── E10: one loop take ────────────────────────────────────────────────────
_bad10=""
for _f in plugins/agent/build/lib/reply.sh plugins/agent/test-author/lib/reply.sh; do
    grep -q 'zb_rec_loop_take ' "$REPO_ROOT/$_f" || _bad10+="$_f(no shared take) "
    grep -qE '^_(build|ta)_ask\(\)' "$REPO_ROOT/$_f" && _bad10+="$_f(its own ask) "
done
assert_eq "[E10] build and test-author take through the one loop take, with no ask of their own" "" "$_bad10"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
