#!/usr/bin/env bash
# tests/unit/judge-kept-test.sh — a judge's answer is kept while what it judged
# is unchanged, and judged again when a stage disputes it (#2464, ADR-072 §4
# §5, ADR-068 §6 §7).
#
# Why: on #1805 run 41643063636 test-author's assertion check called BNDY-1
# "corresponds" twice and then "partial", on the same unchanged test files, and
# that flip ended the run. Asked the same question, a judge gives a different
# answer; the engine took each one as fact.
#
# K9 (review on #2465) the fingerprint leaves no file behind
# K10 (review on #2471) an answer with no fingerprint is not kept
# K6 build's answer to a judge's finding (in the one reply form, #2678) is kept
#    in its result, where the judge reads it
# K7 issue-acceptance: kept while unchanged; build's answer to one of its
#    findings is judged again, with the answer shown
# K8 a review lens keeps nothing (#2584): called again while unchanged; build's
#    answer to one of its findings is shown to the next call
# (Design's and test-author's checks keep their verdicts as every rebuilt
#  stage's validator does, by its records: design-unclear-judged-test.sh DU5,
#  design-check-every-part-test.sh E9, test-author-reply-form-test.sh TR3.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "a judge's answer is kept while nothing it judged changes (#2464)"
setup_test_env "judge-kept"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export _RUNNER_ENGINE_SHA="engine-a"

XR="$TEST_TEMP_DIR/xrepo"; mkdir -p "$XR/scripts" "$XR/tests"
(
    cd "$XR" || exit 1
    git init -q -b main; git config user.email t@t; git config user.name t
    printf 'refuse_missing_config() { [[ -f "$1" ]] || return 2; }\n' > scripts/cfg.sh
    git add -A; git commit -qm base; git checkout -qb feature
)
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state/runs/r1"; mkdir -p "$ZBUILD_STATE_DIR/artifacts"
export ZBUILD_REPO_ROOT="$XR"

# _counting_judge <reply-var> — route_to_model that counts its calls, keeps
# each prompt, and lists $XR/scripts/cfg.sh as a file it opened.
_N="$TEST_TEMP_DIR/n"; _P="$TEST_TEMP_DIR/p"
_counting_judge() {
    eval 'route_to_model() { zb_test_lens_check_answer "$2" && return 0;
        : stdin is not read
        local n; n=$(( $(cat "$_N") + 1 )); printf "%s" "$n" > "$_N"; printf "%s" "$2" > "$_P.$n"
        [[ -n "${ZBUILD_ROUTER_OPENED_FILE:-}" ]] && printf "%s\n" "$XR/scripts/cfg.sh" >> "$ZBUILD_ROUTER_OPENED_FILE"
        zb_test_lens_lines "${'"$1"'}"
    }'
}
_calls() { cat "$_N"; }

print_test_section "K10: an answer with no fingerprint is not kept (review on #2471)"
(
    # shellcheck source=../../scripts/lib/judge.sh
    source "$REPO_ROOT/scripts/lib/judge.sh"
    kf="$TEST_TEMP_DIR/k10/design-judged.json"; mkdir -p "${kf%/*}"
    declare -A p=([WORK-1]="WORK-1: ok" [WORK-2]="WORK-2: ok") f=([WORK-1]="1-1" [WORK-2]="") d=()
    judge_kept_put_all "$kf" p f d
    jq -r 'keys | join(" ")' "$kf"
) > "$TEST_TEMP_DIR/k10.out" 2>/dev/null
assert_eq "[K10] a SPEC whose fingerprint could not be made is not kept; the others are" "WORK-1" "$(cat "$TEST_TEMP_DIR/k10.out")"

print_test_section "K9: the fingerprint leaves no file behind (review on #2465)"
(
    # shellcheck source=../../scripts/lib/judge.sh
    source "$REPO_ROOT/scripts/lib/judge.sh"
    _fp=""; mkdir -p "$TEST_TEMP_DIR/fp-tmp"; ZBUILD_STAGE_SCRATCH="" TMPDIR="$TEST_TEMP_DIR/fp-tmp" judge_fp_v _fp "text"
    echo "K9c|${_fp:+fp}|$(ls -A "$TEST_TEMP_DIR/fp-tmp" | grep -c .)"
) > "$TEST_TEMP_DIR/k9.out" 2>/dev/null
assert_eq "[K9] the fingerprint leaves no file behind" "fp|0" "$(grep '^K9c|' "$TEST_TEMP_DIR/k9.out" | cut -d'|' -f2-)"

# _build_answers <art> <reply> — build's call answered <reply> (its reply file),
# taken as build takes it, and its result written as build writes it.
_build_answers() {
    ( source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
      local a="$1"; printf '%s\n' "$2" > "$TEST_TEMP_DIR/br.txt"; printf 'p\n' > "$TEST_TEMP_DIR/bp.txt"
      _BUILD_REPLY_FILE="$TEST_TEMP_DIR/br.txt" _build_take "$XR" "$a" "$TEST_TEMP_DIR/bp.txt" T2 >/dev/null 2>&1
      output_summary_json="$a/build-summary.json" artifact_dir="$a" terminated_reason=done_sentinel files_changed_count=1 files_changed_json='["scripts/cfg.sh"]' iterations=1 repo_root="$XR"
      scope_violations=(); scope_violations_created=()   # build sets them before it writes
      _build_write_build_summary >/dev/null 2>&1 )
}

print_test_section "K6: build keeps its answers"
K6="$TEST_TEMP_DIR/k6"; mkdir -p "$K6"
( source "$REPO_ROOT/scripts/lib/stage-result.sh"
  stage_result_write "$K6/issue-acceptance-result.json" fail "not met" '{"findings":[{"id":"IAFND-1","text":"the flag is never read"}]}' ) >/dev/null 2>&1
_build_answers "$K6" 'IAFND-1: wrong — the flag already exists in cfg.sh'
assert_eq "[K6] build's answer is in its result" "IAFND-1: wrong — the flag already exists in cfg.sh" "$(jq -r '.data.answers[0] // ""' "$K6/build-summary.json" 2>/dev/null)"

print_test_section "K7: issue-acceptance"
(
    # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
    source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null
    # shellcheck source=../../scripts/lib/stage-result.sh
    source "$REPO_ROOT/scripts/lib/stage-result.sh"
    resolve_tier() { printf 'T2'; }
    _counting_judge _R
    S="$TEST_TEMP_DIR/k7"; A="$S/artifacts"; IN="$S/inputs"; mkdir -p "$A" "$IN"; printf '{}' > "$S/pipeline-state.json"
    zb_test_issue_output "$IN" "Add a --dry-run flag." >/dev/null
    DREC="$(zb_test_design "$IN" $'DSFLAG: proposed — a --dry-run flag is accepted\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: run with --dry-run\nparts: Then: nothing changes')"
    printf '%s\n' 'diff --git a/p.sh b/p.sh' '+dry_run=1' > "$IN/diff.patch"
    zb_test_test_run_output "$IN" pass 1 0 >/dev/null
    jq -n --arg i "$IN/intake-result.json" --arg d "$DREC" --arg p "$IN/diff.patch" --arg t "$IN/test-results.json" \
        '{inputs: {a: $i, b: $d, c: $p, d: $t}}' > "$S/stage-inputs.json"
    export ZBUILD_STAGE_INPUTS="$S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$A"
    _R=$'UNMET: [fix-code] the flag | WHY: it is never read | ACCEPTED IF: it is accepted | QUOTE: "Add a --dry-run flag"'
    _ia() { printf 0 > "$_N"; issue_acceptance_run issue-acceptance "$S/pipeline-state.json" >/dev/null 2>&1; printf '%s|%s' "$(_calls)" "$(jq -r '.outcome' "$A/issue-acceptance-result.json" 2>/dev/null)"; }
    echo "K7a|$(_ia)"
    echo "K7b|$(_ia)"
    _fid="$(jq -r '.data.findings[0].id' "$A/issue-acceptance-result.json" 2>/dev/null)"
    _build_answers "$A" "$_fid: wrong — p.sh | dry_run=1 — main() reads dry_run"
    _R=$'MET: the flag'
    echo "K7c|$(_ia)|$([[ "$(cat "$_P.1" 2>/dev/null)" == *"main() reads dry_run"* ]] && echo shown)"
    echo "K7d|$(_ia)"
) > "$TEST_TEMP_DIR/k7.out" 2>/dev/null
_l() { grep "^$1|" "$TEST_TEMP_DIR/k7.out" | sed -n 1p | cut -d'|' -f2-; }
assert_eq "[K7] first time: judged" "1|fail" "$(_l K7a)"
assert_eq "[K7] unchanged: no call, the same outcome" "0|fail" "$(_l K7b)"
assert_eq "[K7] build disputes its finding: judged again, the answer shown" "1|pass|shown" "$(_l K7c)"
assert_eq "[K7] ...and kept" "0|pass" "$(_l K7d)"

print_test_section "K8: a review lens"
(
    # shellcheck source=../../core/plugin-registry/registry.sh
    source "$REPO_ROOT/core/plugin-registry/registry.sh"
    # shellcheck source=../../plugins/agent/review-lens/plugin.sh
    source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
    ART="$TEST_TEMP_DIR/k8"; mkdir -p "$ART"
    printf '%s\n' 'diff --git a/scripts/cfg.sh b/scripts/cfg.sh' '+refuse_missing_config() { [[ -f "$1" ]] || return 2; }' > "$ART/diff.patch"
    printf 'scope: all\n' > "$TEST_TEMP_DIR/k8-scope.md"
    _counting_judge _R
    _R='{"score":5,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","file":"scripts/cfg.sh","severity":"high","message":"exit code 2 is not documented","introduced":true,"quote":"|| return 2"}]}'
    _lens() {
        printf 0 > "$_N"
        _TPL_STAGE_FAIL_ON_review_lenses="medium high critical" ZBUILD_CURRENT_STAGE=review_lenses ZBUILD_REVIEW_LENS_ID=red-team \
            _review_lens_run_inner red-team "$TEST_TEMP_DIR/k8-scope.md" "$ART/diff.patch" "$ART/lens-red-team.json" "$ART" >/dev/null 2>&1 || true
        printf '%s|%s' "$(_calls)" "$(jq -r '.outcome // "none"' "$ART/lens-red-team.json" 2>/dev/null)"
    }
    echo "K8a|$(_lens)"
    echo "K8b|$(_lens)"
    # The finding is one the code must fix: it is in the lens's code output (#2556, #2569). #2574: named by its id.
    _fid="$(jq -r '.data.findings[0].id' "$ART/lens-red-team-code-result.json" 2>/dev/null)"
    _build_answers "$ART" "$_fid: wrong — exit code 2 is in the README"
    _R='{"score":9,"findings":[]}'
    echo "K8c|$(_lens)|$([[ "$(cat "$_P.1" 2>/dev/null)" == *"exit code 2 is in the README"* ]] && echo shown)"
) > "$TEST_TEMP_DIR/k8.out" 2>/dev/null
_l() { grep "^$1|" "$TEST_TEMP_DIR/k8.out" | sed -n 1p | cut -d'|' -f2-; }
assert_eq "[K8] first time: judged" "1|fail" "$(_l K8a)"
assert_eq "[K8] unchanged: called again (#2584: a lens keeps no verdict), the same outcome" "1|fail" "$(_l K8b)"
assert_eq "[K8] build disputes its finding: judged again, the answer shown" "1|pass|shown" "$(_l K8c)"

cleanup_test_env
print_test_results
