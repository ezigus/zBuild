#!/usr/bin/env bash
# tests/unit/lens-fresh-test.sh — a lens reviews the whole change fresh in
# every round (#2584 R1; ADR-069, ADR-067 §7 §5, amended 2026-11-22).
#
# Why: on #1764 run 44910536811 each changed file came into the lens round as
# an earlier "clean" verdict on older code, and a new finding counted only on
# a line changed since: judge.held dropped three medium findings. A lens keeps
# no verdict and holds no pass: each round it is called, over the whole
# change, and every finding it gives is taken. Checks that judge fixed items
# (design, issue-acceptance, build's steps) keep theirs.
#
# LF1 [change] the first round: one call over the whole change; no verdict is
#              kept (no lens-<id>-judged.json)
# LF2 [change] nothing changed: the next round calls the lens again, over the
#              whole change, and its finding stands as given
# LF3 [change] build answers the finding: the next round is called over the
#              whole change and is shown the answer — and so is its check, the
#              validator, which closes the finding (#2679: the answer is in
#              build's own records file)
# LF4 [change] a file found clean before, the code moved: a finding quoting a
#              line that was there before is taken — no judge.held, and the
#              lens is not told it passed the file before
# LF5 [change] build answers a finding not mine: the next round still calls
#              the lens over the whole change; nothing waits
# LF6 [change] the check of the lens's findings is called every round: it
#              keeps no answer (no lens-<id>-check-judged.json)
# (LF7 retired, #2679: each lens's prefix is declared in the manifest, and
#  zb_id_prefixes_check refuses two that clash — template-resolvability LR3E.)
# LF8 [guard]  under the caller's IFS=, the call still reviews the change and
#              its finding is taken
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a lens reviews the whole change fresh in every round (#2584 R1)"
setup_test_env "lens-fresh"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

# The repository: a base on main, and a branch that changed a.sh and b.sh.
XR="$TEST_TEMP_DIR/repo"; mkdir -p "$XR"
(
    cd "$XR" && /usr/bin/git init -q -b main && /usr/bin/git config user.email t@t && /usr/bin/git config user.name t
    printf '# a line\n' > a.sh; printf '# b line\n' > b.sh
    /usr/bin/git add -A && /usr/bin/git commit -qm base
    /usr/bin/git checkout -q -b zbuild/issue-1
    printf 'read_cfg "$1"\n' >> a.sh; printf 'b=1\n' >> b.sh; /usr/bin/git commit -qam change
) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$XR"
_commit() { /usr/bin/git -C "$XR" add -A >/dev/null 2>&1; /usr/bin/git -C "$XR" commit -qm "$1" >/dev/null 2>&1; }

# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
ART="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ART"
printf 'diff --git a/a.sh b/a.sh\n+read_cfg "$1"\ndiff --git a/b.sh b/b.sh\n+b=1\n' > "$ART/diff.patch"
zb_test_change_record "$ART" > /dev/null
printf 'scope: all\n' > "$TEST_TEMP_DIR/scope.md"

FA='{"accepted_if":"a missing config is refused","trigger":"a run with no config file","quote":"read_cfg \"$1\"","file":"a.sh","severity":"high","message":"the config is read unchecked","introduced":true,"fix":"code"}'
FB='{"accepted_if":"b is set once","trigger":"any run","quote":"b=1","file":"b.sh","severity":"high","message":"b is set twice","introduced":true,"fix":"code"}'
FINDINGS="[$FB]"
_N="$TEST_TEMP_DIR/n"; _P="$TEST_TEMP_DIR/p"; _CK="$TEST_TEMP_DIR/ck"
CHECK_CLOSE="" BUILD_ANSWER=""
route_to_model() {
    if [[ -n "$BUILD_ANSWER" ]]; then printf '%s\n' "$BUILD_ANSWER"; return 0; fi
    if [[ "$2" == *"Your job: for each finding marked answer this under Records, try to show that it cannot happen"* ]]; then
        printf 'x\n' >> "$_CK"; printf '%s' "$2" > "$TEST_TEMP_DIR/check-prompt"
        if [[ -n "$CHECK_CLOSE" ]]; then printf '%s: closed — b is set once now\n' "$CHECK_CLOSE"; else zb_test_lens_check_answer "$2"; fi
        return 0
    fi
    local n; n=$(( $(cat "$_N" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$_N"; printf '%s' "$2" > "$_P.$n"
    zb_test_lens_lines "{\"score\":5,\"findings\":$FINDINGS}" "$2"
}
_lens() {
    rm -f "$_N" "$_P".* "$_CK"
    zb_test_index_dir "$ART"
    ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_CURRENT_STAGE=lens-red-team zb_test_dispatch_blocks lens-red-team "${ART%/artifacts}" build
    ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_CURRENT_STAGE=lens-red-team _TPL_STAGE_FAIL_ON_lens_red_team="high critical" \
        _review_lens_run_inner red-team "$TEST_TEMP_DIR/scope.md" "$ART/diff.patch" "$ART/lens-red-team-output.json" "$ART" >/dev/null 2>&1
    CALLS="$(cat "$_N" 2>/dev/null || echo 0)"
    CHECKS="$(wc -l < "$_CK" 2>/dev/null | tr -d ' ')"; CHECKS="${CHECKS:-0}"
    OUT="$(jq -r '.outcome // "MISSING"' "$ART/lens-red-team-output.json" 2>/dev/null)"
    MSGS="$(jq -r '[.records[] | select(.kind == "finding" and (.state == "open" or .state == "confirmed")) | .text] | join("|")' "$ART/lens-red-team-output.json" 2>/dev/null)"
    PROMPT="$(cat "$_P.1" 2>/dev/null)"
}
ONLY="REVIEW ONLY THESE FILES"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_absent() { if [[ -e "$2" ]]; then assert_fail "$1" "$2 exists"; else assert_pass "$1"; fi; }

print_test_section "LF1: the first round"
_lens
assert_eq "[LF1] one call" "1" "$CALLS"
_lacks "[LF1] ...over the whole change" "$PROMPT" "$ONLY"
assert_eq "[LF1] b's finding fails the lens" "fail" "$OUT"
_absent "[LF1] no verdict is kept" "$ART/lens-red-team-judged.json"

print_test_section "LF2: nothing changed"
_lens
assert_eq "[LF2] the lens is called again" "1" "$CALLS"
_lacks "[LF2] ...over the whole change" "$PROMPT" "$ONLY"
assert_contains "[LF2] its finding stands as given" "$MSGS" "b is set twice"

print_test_section "LF3: build answers the finding"
# build answers it with its own take, as it does in a run (the writer's own code).
# shellcheck source=../../scripts/lib/record-takes.sh
source "$REPO_ROOT/scripts/lib/record-takes.sh"
LREC="$ART/lens-red-team-output.json"; BREC="$ART/build-output.json"
FID="$(jq -r '[.records[] | select(.text | contains("set twice")) | .id][0]' "$LREC")"
_build_answers() {   # <answer line>
    BUILD_ANSWER="$1" zb_rec_call_take "$BREC" "$(zb_rec_message engine build "$FID" "$FID" "$BREC" "$LREC")" \
        '{"by":"build","prefix":"BU","creates":["change"]}' "" "the prompt" T1 >/dev/null 2>&1
}
_build_answers "$FID: fixed — b is set once now"
assert_eq "[LF3] (fixture) build's answer is in its own records file" "fixed" "$(jq -r --arg i "$FID" '[.answers[]? | select(.id == $i)][-1].state' "$BREC" 2>/dev/null)"
CHECK_CLOSE="$FID"
FINDINGS="[]"
_lens
assert_eq "[LF3] one call" "1" "$CALLS"
_lacks "[LF3] ...over the whole change" "$PROMPT" "$ONLY"
assert_contains "[LF3] ...shown the answer" "$(tr -s '[:space:]' ' ' <<< "$PROMPT")" "; answered fixed: b is set once now"
assert_contains "[LF3] its check is shown the answer too" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/check-prompt")" "b is set once now"
assert_eq "[LF3] the check closes it: nothing found, it passes" "closed|pass" "$(jq -r --arg i "$FID" '.records[] | select(.id == $i) | .state' "$LREC")|$OUT"
CHECK_CLOSE=""

print_test_section "LF4: a file found clean before; the code moved"
FINDINGS="[]"; _lens
printf '# unrelated\n' >> "$XR/a.sh"; _commit "a, unrelated"
FINDINGS="[$FA]"; : > "$ZBUILD_EVENTS_JSONL"
_lens
assert_contains "[LF4] a finding quoting a line that was there before is taken" "$MSGS" "the config is read unchecked"
_lacks "[LF4] ...no judge.held" "$(cat "$ZBUILD_EVENTS_JSONL")" '"judge.held"'
_lacks "[LF4] ...and the lens is not told it passed the file" "$PROMPT" "YOUR EARLIER VERDICTS ON PARTS YOU PASSED"

print_test_section "LF5: a finding handed to test-author"
FID="$(jq -r '[.records[] | select(.text | contains("read unchecked")) | .id][0]' "$LREC")"
_build_answers "$FID: not-mine — the test must change: tests/cfg-test.sh pins the unchecked read"
FINDINGS="[]"
_lens
assert_eq "[LF5] the lens is called" "1" "$CALLS"
_lacks "[LF5] ...over the whole change" "$PROMPT" "$ONLY"
_lacks "[LF5] ...and nothing waits" "$(cat "$ART/lens-red-team-summary.md" 2>/dev/null)" "waiting"

print_test_section "LF6: the check is called every round"
FINDINGS="[$FB]"; _lens
assert_eq "[LF6] the check is called" "1" "$CHECKS"
_lens
assert_eq "[LF6] ...and called again, nothing changed" "1" "$CHECKS"
_absent "[LF6] the check keeps no answer" "$ART/lens-red-team-check-judged.json"

print_test_section "LF8: the caller's IFS"
FINDINGS="[$FA]"
_ifs_lens() { local IFS=,; _lens; }
_ifs_lens
assert_eq "[LF8] under IFS=, one call" "1" "$CALLS"
assert_contains "[LF8] ...and its finding is taken" "$MSGS" "the config is read unchecked"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
