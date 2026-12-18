#!/usr/bin/env bash
# Integration test: merge_policy auto dispatch (I9-B / #1050)
#
# Test coverage:
#   merge_policy==auto + gate verdict==pass → merge path: pr-output.json
#            pass, data.mode==merge, gh pr merge called (not a draft PR)
#   merge_policy==auto + gate verdict==fail → PR fallback: pr-url.txt
#            written, pr-output.json pass, data.mode==pr_fallback [SPEC-19]
#   merge_policy==auto + gate artifact absent → PR fallback: same as above [SPEC-19]
#   merge_policy==auto_unless_flagged + a review lens flagged → PR, not merged:
#            pr-url.txt written
#   every path writes only the outputs config/stages/pr.yaml declares
#   merge_policy==auto + gate pass but no word that a review ran → fail-closed:
#            PR fallback (data.mode==pr_fallback), gh pr merge NOT called (ADR-054/#358)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "merge_policy auto dispatch: auto-merge on clean gates (#1050)"
setup_test_env "merge-policy-auto"

_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_RUN_ID="merge-policy-auto-test-$$"
mkdir -p "$ZBUILD_EVENTS_DIR"
: > "$ZBUILD_EVENTS_JSONL"

_MERGE_RECORD="$TEST_TEMP_DIR/merge-calls.txt"

# Helper: build a state dir with an optional gate-aggregator artifact. Whether a
# review ran is the engine's word, ZBUILD_STAGE_REQUIRES_MET (#2611; was ZBUILD_RUN_FLAGGED, yes|no, #2368); each run
# below says it, or leaves it unset for "no review ran" (#2364: review.json is
# no longer read).
# Usage: _setup_run <tag> [gate_verdict]
#   gate_verdict: omit = absent, "pass" or "fail"
# #2368: the engine says whether every loop passed (ZBUILD_RUN_LOOPS_PASSED);
# a helper records the word for its gate outcome beside the state file.
_loops() { cat "$(dirname "$1")/loops-passed" 2>/dev/null; }
_setup_run() {
    local tag="$1" gate_verdict="${2:-}"
    local d="$TEST_TEMP_DIR/run-${tag}"
    mkdir -p "$d/artifacts"
    printf '{"issue":1050,"branch":"zbuild/issue-1050-test"}\n' \
        > "$d/pipeline-state.json"
    if [[ -n "$gate_verdict" ]]; then
        printf '{"output":1,"outcome":"%s","reason":"gate"}\n' "$gate_verdict" \
            > "$d/artifacts/gate-aggregator-output.json"
    fi
    # The engine's index for the pr stage (lifecycle.sh exports ZBUILD_STAGE_INPUTS
    # for every dispatched stage; merge/pr-open read their inputs only from it).
    zb_test_stage_index "$d/stage-inputs.json" "$d/artifacts"
    case "${gate_verdict:-}" in pass) printf yes ;; "") : ;; *) printf no ;; esac > "$d/loops-passed"
    printf '%s/pipeline-state.json' "$d"
}

# ADR-069 §9: the stage writes only the outputs its stage file declares. Lists
# what a scenario wrote to artifacts (beyond what _setup_run put there) that
# config/stages/pr.yaml does not declare; empty when it wrote only those.
_DECLARED="$(sed -n 's|^[[:space:]]*path: *"*\${artifact_dir}/\([^"]*\)"*$|\1|p' "$REPO_ROOT/config/stages/pr.yaml" | tr '\n' ' ')"
_undeclared() {
    local f n out=""
    for f in "$1"/*; do
        [[ -e "$f" ]] || continue
        n="${f##*/}"
        case "$n" in gate-aggregator-output.json|review.json) continue ;; esac
        [[ " $_DECLARED " == *" $n "* ]] || out+="$n "
    done
    printf '%s' "$out"
}

# Install a git mock that always returns a feature branch (never main/master).
cat > "$TEST_TEMP_DIR/bin/git" <<'GITMOCK'
#!/usr/bin/env bash
case "${1:-}" in
    rev-parse)
        if [[ "${2:-}" == "--abbrev-ref" ]]; then echo "zbuild/issue-1050-test"
        elif [[ "${2:-}" == "--show-toplevel" ]]; then echo "/tmp/mock-repo"
        else echo "/tmp/mock-repo"
        fi ;;
    checkout) exit 0 ;;
    push)     exit 0 ;;
    config)   exit 0 ;;
    *)        exit 0 ;;
esac
GITMOCK
chmod +x "$TEST_TEMP_DIR/bin/git"

# Install a gh mock that records pr merge calls.
cat > "$TEST_TEMP_DIR/bin/gh" <<GHMOCK
#!/usr/bin/env bash
case "\${1:-}" in
    pr)
        case "\${2:-}" in
            create) echo "https://github.com/mock/repo/pull/1050" ;;
            merge)  printf 'merged\n' >> "${_MERGE_RECORD}"; exit 0 ;;
            *)      echo "https://github.com/mock/repo/pull/1050" ;;
        esac ;;
    *) exit 0 ;;
esac
GHMOCK
chmod +x "$TEST_TEMP_DIR/bin/gh"

# Source the real pr-delivery plugin (which will delegate to merge plugin).
# shellcheck source=../../plugins/tool/pr-delivery/plugin.sh
source "$REPO_ROOT/plugins/tool/pr-delivery/plugin.sh"

# ─── SPEC-1: auto + gate pass → merge path ────────────────────────────────────
print_test_section "SPEC-1: merge_policy==auto + gate verdict==pass → merged"

_sf1="$(_setup_run s1 pass)"
_art1="$(dirname "$_sf1")/artifacts"
> "$_MERGE_RECORD"

export _TPL_MERGE_POLICY="auto"
( ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_sf1")" ZBUILD_STAGE_INPUTS="$(dirname "$_sf1")/stage-inputs.json" pr_stage_run "pr" "$_sf1" ) >/dev/null 2>&1; _rc1=$?

assert_eq "pr_stage_run exits 0 on merge path" "0" "$_rc1"
assert_eq "[SPEC-1] pr-output.json says it merged (data.mode==merge)" "pass|merge" \
    "$(jq -r '"\(.outcome)|\(.data.mode)"' "$_art1/pr-output.json" 2>/dev/null || true)"
assert_eq "[SPEC-1] the merge path writes only declared outputs" "" "$(_undeclared "$_art1")"
_merge_calls1="$(cat "$_MERGE_RECORD" 2>/dev/null || true)"
_merge_called=0
[[ "$_merge_calls1" == *"merged"* ]] && _merge_called=1
assert_eq "gh pr merge --squash called on gate-pass path" "1" "$_merge_called"
# pr-delivery's manifest declares pr-output.json a REQUIRED output on every pr-stage
# path (#1064 review) — the merge path must write it.
assert_file_exists "pr-output.json written on merge path (manifest output)" \
    "$_art1/pr-output.json"
_pr_result_verdict1="$(jq -r '.outcome // empty' "$_art1/pr-output.json" 2>/dev/null || true)"
assert_eq "pr-output.json verdict==pass on merge path" "pass" "$_pr_result_verdict1"

# ─── SPEC-2: auto + gate verdict==fail → PR fallback ─────────────────────────
print_test_section "SPEC-2: merge_policy==auto + gate verdict==fail → PR fallback"

_sf2="$(_setup_run s2 fail)"
_art2="$(dirname "$_sf2")/artifacts"
> "$_MERGE_RECORD"

export _TPL_MERGE_POLICY="auto"
( ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_sf2")" ZBUILD_STAGE_INPUTS="$(dirname "$_sf2")/stage-inputs.json" pr_stage_run "pr" "$_sf2" ) >/dev/null 2>&1; _rc2=$?

assert_eq "pr_stage_run exits 0 on PR fallback (gate fail)" "0" "$_rc2"
assert_file_exists "pr-url.txt written on gate-fail fallback" "$_art2/pr-url.txt"
assert_eq "[SPEC-19] pr-output.json: pass, data.mode==pr_fallback on gate-fail fallback" "pass|pr_fallback" \
    "$(jq -r '"\(.outcome)|\(.data.mode)"' "$_art2/pr-output.json" 2>/dev/null || true)"
assert_eq "[SPEC-19] ...its reason never says merged" "no" \
    "$(_r="$(jq -r '.reason' "$_art2/pr-output.json" 2>/dev/null)"; [[ "${_r,,}" == *merged* ]] && echo yes || echo no)"
assert_eq "[SPEC-19] the fallback writes only declared outputs" "" "$(_undeclared "$_art2")"
# The merge code's own result cannot be read (its scratch cannot be written):
# what it did is unknown, so the stage never calls it merged.
_sf2u="$(_setup_run s2u fail)"; _art2u="$(dirname "$_sf2u")/artifacts"
( ZBUILD_STAGE_SCRATCH=/dev/null/x ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_sf2u")" ZBUILD_STAGE_INPUTS="$(dirname "$_sf2u")/stage-inputs.json" pr_stage_run "pr" "$_sf2u" ) >/dev/null 2>&1 || true
assert_eq "[SPEC-19] an unreadable merge result is never reported merged" "no" \
    "$(jq -r 'if .outcome == null then "no output" elif .data.mode == "merge" or ((.reason // "") | ascii_downcase | test("merged")) then "yes" else "no" end' "$_art2u/pr-output.json" 2>/dev/null || echo "no output")"
# An earlier try merged; this one falls back and cannot write its result: the
# earlier try's word is never read back as this one's.
_sf2s="$(_setup_run s2s fail)"; _art2s="$(dirname "$_sf2s")/artifacts"; _scr2s="$TEST_TEMP_DIR/scratch-s2s"
mkdir -p "$_scr2s"; stage_result_write "$_scr2s/merge-result.json" pass "merged" '{"mode":"merge"}'; chmod 555 "$_scr2s"
( ZBUILD_STAGE_SCRATCH="$_scr2s" ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_sf2s")" ZBUILD_STAGE_INPUTS="$(dirname "$_sf2s")/stage-inputs.json" pr_stage_run "pr" "$_sf2s" ) >/dev/null 2>&1 || true
chmod 755 "$_scr2s"
assert_eq "[SPEC-19] an earlier try's merge result is never this try's" "no" \
    "$(jq -r 'if .outcome == null then "no output" elif .data.mode == "merge" then "yes" else "no" end' "$_art2s/pr-output.json" 2>/dev/null || echo "no output")"
_merge_calls2="$(cat "$_MERGE_RECORD" 2>/dev/null || true)"
_gh_merge2=0
[[ "$_merge_calls2" == *"merged"* ]] && _gh_merge2=1
assert_eq "gh pr merge NOT called on gate-fail fallback" "0" "$_gh_merge2"

# ─── SPEC-3: auto + gate artifact absent → PR fallback ───────────────────────
print_test_section "SPEC-3: merge_policy==auto + gate artifact absent → PR fallback"

_sf3="$(_setup_run s3)"  # no gate artifact
_art3="$(dirname "$_sf3")/artifacts"
> "$_MERGE_RECORD"

export _TPL_MERGE_POLICY="auto"
( ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_sf3")" ZBUILD_STAGE_INPUTS="$(dirname "$_sf3")/stage-inputs.json" pr_stage_run "pr" "$_sf3" ) >/dev/null 2>&1; _rc3=$?

assert_eq "pr_stage_run exits 0 on PR fallback (gate absent)" "0" "$_rc3"
assert_file_exists "pr-url.txt written on gate-absent fallback" "$_art3/pr-url.txt"
assert_eq "[SPEC-19] pr-output.json: pass, data.mode==pr_fallback on gate-absent fallback" "pass|pr_fallback" \
    "$(jq -r '"\(.outcome)|\(.data.mode)"' "$_art3/pr-output.json" 2>/dev/null || true)"
assert_eq "[SPEC-19] ...its reason never says merged" "no" \
    "$(_r="$(jq -r '.reason' "$_art3/pr-output.json" 2>/dev/null)"; [[ "${_r,,}" == *merged* ]] && echo yes || echo no)"
assert_eq "[SPEC-19] the fallback writes only declared outputs" "" "$(_undeclared "$_art3")"
_merge_calls3="$(cat "$_MERGE_RECORD" 2>/dev/null || true)"
_gh_merge3=0
[[ "$_merge_calls3" == *"merged"* ]] && _gh_merge3=1
assert_eq "gh pr merge NOT called when gate artifact absent" "0" "$_gh_merge3"

# ─── SPEC-8 (#1219): auto + gate verdict==specification → PR fallback ──────────
# ADR-021: a design-rooted acceptance failure surfaces as gate-aggregator
# verdict==specification (≠pass). The merge guard (verdict != pass → PR path) must
# treat it exactly like any non-pass verdict: NEVER auto-merge, fall back to a PR.
# This guards the invariant that a specification in-flight (the bounded rewind is
# handled by the runner, not merge) can never ship to main.
print_test_section "SPEC-8: merge_policy==auto + gate verdict==specification → PR fallback"

_sf8="$(_setup_run s8 specification)"
_art8="$(dirname "$_sf8")/artifacts"
> "$_MERGE_RECORD"

export _TPL_MERGE_POLICY="auto"
( ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_sf8")" ZBUILD_STAGE_INPUTS="$(dirname "$_sf8")/stage-inputs.json" pr_stage_run "pr" "$_sf8" ) >/dev/null 2>&1; _rc8=$?

assert_eq "pr_stage_run exits 0 on specification PR fallback" "0" "$_rc8"
assert_file_exists "pr-url.txt written on specification fallback" "$_art8/pr-url.txt"
assert_eq "[SPEC-19] pr-output.json: pass, data.mode==pr_fallback on specification fallback" "pass|pr_fallback" \
    "$(jq -r '"\(.outcome)|\(.data.mode)"' "$_art8/pr-output.json" 2>/dev/null || true)"
assert_eq "[SPEC-19] ...its reason never says merged" "no" \
    "$(_r="$(jq -r '.reason' "$_art8/pr-output.json" 2>/dev/null)"; [[ "${_r,,}" == *merged* ]] && echo yes || echo no)"
assert_eq "[SPEC-19] the fallback writes only declared outputs" "" "$(_undeclared "$_art8")"
_merge_calls8="$(cat "$_MERGE_RECORD" 2>/dev/null || true)"
_gh_merge8=0
[[ "$_merge_calls8" == *"merged"* ]] && _gh_merge8=1
assert_eq "gh pr merge NOT called under specification" "0" "$_gh_merge8"

# ─── SPEC-4: auto_unless_flagged + a flagged review → PR, not merged ──────────
# #2611: a lens that did not pass leaves its loop unpassed (ZBUILD_RUN_LOOPS_PASSED=no);
# ZBUILD_RUN_FLAGGED is retired.
print_test_section "SPEC-4: merge_policy==auto_unless_flagged + a flagged review → opens a PR, no merge"

_sf4="$(_setup_run s4 pass)"
_art4="$(dirname "$_sf4")/artifacts"
> "$_MERGE_RECORD"

export _TPL_MERGE_POLICY="auto_unless_flagged"
( ZBUILD_STAGE_REQUIRES_MET=yes ZBUILD_RUN_LOOPS_PASSED=no ZBUILD_STAGE_INPUTS="$(dirname "$_sf4")/stage-inputs.json" pr_stage_run "pr" "$_sf4" ) >/dev/null 2>&1; _rc4=$?

assert_eq "pr_stage_run exits 0 for auto_unless_flagged" "0" "$_rc4"
assert_file_exists "pr-url.txt written (PR opened, not merged)" "$_art4/pr-url.txt"
assert_eq "[SPEC-4] auto_unless_flagged writes only declared outputs" "" "$(_undeclared "$_art4")"
_merge_calls4="$(cat "$_MERGE_RECORD" 2>/dev/null || true)"
_gh_merge4=0
[[ "$_merge_calls4" == *"merged"* ]] && _gh_merge4=1
assert_eq "gh pr merge NOT called for auto_unless_flagged" "0" "$_gh_merge4"

# ─── SPEC-5: auto + gate pass but no review ran → fail-closed PR fallback ─────
# ADR-054/#358: pr-open refuses to publish unless a review ran;
# merge_run must mirror that and NEVER auto-merge an unreviewed branch even on a
# clean objective gate (#1064 review).
print_test_section "SPEC-5: merge_policy==auto + gate pass + no review ran → fail-closed (no merge)"

_sf5="$(_setup_run s5 pass)"
_art5="$(dirname "$_sf5")/artifacts"
# The retired review stage's file on disk authorises nothing (#2364).
printf '{"schema_version":1,"verdict":"approve","summary":"ok"}\n' > "$_art5/review.json"
> "$_MERGE_RECORD"

export _TPL_MERGE_POLICY="auto"
_rc5=0
( unset ZBUILD_STAGE_REQUIRES_MET; ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_sf5")" ZBUILD_STAGE_INPUTS="$(dirname "$_sf5")/stage-inputs.json" pr_stage_run "pr" "$_sf5" ) >/dev/null 2>&1 || _rc5=$?

_merge_verdict5="$(jq -r '.outcome // empty' "$_art5/pr-output.json" 2>/dev/null || true)"
_merge_mode5="$(jq -r '.data.mode // empty' "$_art5/pr-output.json" 2>/dev/null || true)"
# The open code refuses an unreviewed branch: a refusal (fail), never a pass
# that reads as delivered, and never broken (R4).
assert_eq "gate pass but review absent → the refusal is fail (not broken, not a pass)" \
    "fail" "$_merge_verdict5"
assert_eq "gate pass but review absent → data.mode==pr_fallback (not merged)" \
    "pr_fallback" "$_merge_mode5"
_merge_calls5="$(cat "$_MERGE_RECORD" 2>/dev/null || true)"
_gh_merge5=0
[[ "$_merge_calls5" == *"merged"* ]] && _gh_merge5=1
assert_eq "gh pr merge NOT called when no review ran (fail-closed)" "0" "$_gh_merge5"

# ─── R3 (#2582, ADR-064): pr says what the merge code did ─────────────────────
# #1764 run 44910536811: the merge code opened PR #2581, then GitHub refused the
# auto-merge. pr-delivery wrote "No PR was delivered" and an empty pr_url
# without reading what the merge code had recorded. The real merge code runs
# here, with gh refusing the merge.
print_test_section "R3: a refused merge — pr reports the PR as opened, with its link, and the merge as refused"
mkdir -p "$TEST_TEMP_DIR/bin-refuse"
cat > "$TEST_TEMP_DIR/bin-refuse/gh" <<'GHREFUSE'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
    "pr create") echo "https://github.com/mock/repo/pull/2581" ;;
    "pr merge")  echo "GraphQL: Auto merge is not allowed for this repository (enablePullRequestAutoMerge)" >&2; exit 1 ;;
    *)           exit 0 ;;
esac
GHREFUSE
chmod +x "$TEST_TEMP_DIR/bin-refuse/gh"
for _r3_policy in auto auto_unless_flagged; do
    _sf_r3="$(_setup_run "r3-$_r3_policy" pass)"
    _art_r3="$(dirname "$_sf_r3")/artifacts"
    _rc_r3=0
    ( export _TPL_MERGE_POLICY="$_r3_policy"; PATH="$TEST_TEMP_DIR/bin-refuse:$PATH" ZBUILD_STAGE_REQUIRES_MET=yes \
      ZBUILD_RUN_LOOPS_PASSED=yes ZBUILD_STAGE_INPUTS="$(dirname "$_sf_r3")/stage-inputs.json" \
      pr_stage_run "pr" "$_sf_r3" ) >/dev/null 2>&1 || _rc_r3=$?
    _r3_reason="$(jq -r '.reason // empty' "$_art_r3/pr-output.json" 2>/dev/null || true)"
    assert_eq "[R3 $_r3_policy] pr stops (rc=1)" "1" "$_rc_r3"
    assert_eq "[R3 $_r3_policy] pr keeps the PR's link" "https://github.com/mock/repo/pull/2581" \
        "$(jq -r '.data.pr_url // empty' "$_art_r3/pr-output.json" 2>/dev/null || true)"
    assert_contains "[R3 $_r3_policy] pr's reason says the PR was opened, with its link" \
        "$_r3_reason" "PR opened https://github.com/mock/repo/pull/2581"
    assert_contains "[R3 $_r3_policy] ...and that the merge was refused, with why" \
        "$_r3_reason" "merge refused: gh pr merge: GraphQL: Auto merge is not allowed"
    assert_eq "[R3 $_r3_policy] pr ends as the merge code did (misconfigured)" "misconfigured" \
        "$(jq -r '.outcome // empty' "$_art_r3/pr-output.json" 2>/dev/null || true)"
    _r3_sum="$(cat "$_art_r3/pr-delivery-summary.md" 2>/dev/null || true)"
    if [[ "$_r3_sum" == *"No PR was delivered"* ]]; then
        assert_fail "[R3 $_r3_policy] the summary does not say no PR was delivered" "it does"
    else
        assert_pass "[R3 $_r3_policy] the summary does not say no PR was delivered"
    fi
    assert_contains "[R3 $_r3_policy] the summary names the PR" "$_r3_sum" "https://github.com/mock/repo/pull/2581"
done

# ─── R4: a PR fallback the open code refuses is never a merged pass ─────────
# No review's word (ZBUILD_STAGE_REQUIRES_MET unset): the open code refuses to
# deliver. The stage fails, saying so — never "merged by the merge stage".
print_test_section "R4: auto + the fallback refused (no review's word) → the stage fails"
_sf_r4="$(_setup_run r4 fail)"; _art_r4="$(dirname "$_sf_r4")/artifacts"
> "$_MERGE_RECORD"
export _TPL_MERGE_POLICY="auto"
( unset ZBUILD_STAGE_REQUIRES_MET; ZBUILD_RUN_LOOPS_PASSED="$(_loops "$_sf_r4")" ZBUILD_STAGE_INPUTS="$(dirname "$_sf_r4")/stage-inputs.json" pr_stage_run "pr" "$_sf_r4" ) >/dev/null 2>&1 && _rc_r4=0 || _rc_r4=$?
_r4_out="$(jq -r '"\(.outcome)|\(.reason)"' "$_art_r4/pr-output.json" 2>/dev/null || true)"
assert_eq "[R4] the stage exits 1" "1" "$_rc_r4"
assert_eq "[R4] pr-output.json says the refusal: fail" "fail" "${_r4_out%%|*}"
_r4_low="${_r4_out#*|}"
assert_eq "[R4] ...and never says it merged" "no" "$([[ "${_r4_low,,}" == *merged* ]] && echo yes || echo no)"
assert_eq "[R4] no PR link is written" "no" "$([[ -s "$_art_r4/pr-url.txt" ]] && echo yes || echo no)"

# ─── Results ──────────────────────────────────────────────────────────────────
print_test_results
