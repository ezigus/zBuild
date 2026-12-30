#!/usr/bin/env bash
# Tests: a lens's findings send the run back to the stage that can fix them
# (#2433, ADR-069, ADR-067 §1).
#
#   R1 [change]: the lens charter defines the four severity levels, once, and
#                asks each finding what must change (#2679: its fix — change,
#                test, design-part, issue-text)
#   R1b [change]: each lens's own job text gives an example of each level for
#                 that lens (#2548: no longer its persona's)
#   R2 [change]: with the shipped fail_on (every severity, low included:
#                decided with the user 2026-12-14), an introduced finding fails
#                the lens, a low one too; a pre-existing one does not. A note is
#                the lens's status "holds" on the record it is about, in the
#                note's words, also when the lens reports it again after the
#                record changed; a finding it holds is no status
#   R3 [change]: (#2679) each finding is a record naming the kind that must
#                change — the code (change), a test, or the design (design-part)
#                — so it goes to the stage that creates that kind; one that does
#                not send the run back is kept too; the lens has no findings
#                topics (ADR-077, replacing ADR-068 §4's outputs)
#   R7 [change]: a finding that the issue itself is wrong fails the lens and it
#                says so; the lens stops nothing itself (audit C3: the finding
#                waits on intake, and the engine stops the run)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "plugin: review-lens — findings send the run back (#2433)"
setup_test_env "plugin-review-lens-loop"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
# The change is the round's patch alone, wherever the test is run from (CI on
# #2574): a folder that is no repository has no starting commit, so the lens
# is pointed at the patch, as on a checkout with no history.
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/no-repo"; mkdir -p "$ZBUILD_REPO_ROOT"

# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../../../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh"
# #2548: the made-up lenses below each get a job text.
zb_test_lens_jobs r2a r2b r2c r3 r3b r7

_RLL_REPLY=""
# shellcheck disable=SC2329  # invoked by the sourced plugin
zb_test_model _t_model; _t_model() { zb_test_lens_check_answer "$2" && return 0; zb_test_lens_lines "$_RLL_REPLY" "$2"; }

artifact_dir="$TEST_TEMP_DIR/artifacts"; mkdir -p "$artifact_dir"
scope_manifest="$TEST_TEMP_DIR/scope-manifest.md"; printf '+ core/\n' > "$scope_manifest"
evidence="$artifact_dir/diff.patch"; printf 'diff --git a/core/x.sh b/core/x.sh\n+ new line\n' > "$evidence"
CH="$(zb_test_change_record "$artifact_dir" core/x.sh)"
RLL_FAIL_ON="low medium high critical"   # the shipped templates' (lens-fail-rule F1, F3)
_f() {   # _f <severity> <introduced> <fix> <message>
    printf '{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"new line","file":"core/x.sh","line":3,"category":"logic","severity":"%s","introduced":%s,"fix":"%s","message":"%s"}' "$1" "$2" "$3" "$4"
}
_lens() {   # _lens <id> <finding-json>... — run one lens on a reply holding those findings
    local id="$1"; shift
    local IFS=,; _RLL_REPLY="{\"score\":5,\"findings\":[$*]}"
    ( export ZBUILD_CURRENT_STAGE="lens-$id" "_TPL_STAGE_FAIL_ON_lens_${id//-/_}=$RLL_FAIL_ON"
      zb_test_index_dir "$artifact_dir"
      zb_test_lens_run_inner "$id" "$scope_manifest" "$evidence" "$artifact_dir/lens-$id-output.json" "$artifact_dir" ) >/dev/null 2>&1
}
_out() { jq -r "$2" "$artifact_dir/lens-$1-output.json" 2>/dev/null; }

# ─── R1 ──────────────────────────────────────────────────────────────────────
_p="$(_rl_build_lens_prompt correctness "diff")"
assert_contains "R1: critical is defined" "$_p" '`critical`: the change makes the program unsafe or wrong for everyone: data loss, a security hole, or the run breaking on a normal path.'
assert_contains "R1: high is defined" "$_p" '`high`: the change is wrong on a path the issue cares about, or breaks something it should not touch.'
assert_contains "R1: medium is defined" "$_p" '`medium`: the change works, but a realistic case gets it wrong, a test does not prove what it claims, or the plan leaves a gap that will cause the next bug.'
assert_contains "R1: low is defined" "$_p" '`low`: style, wording, a small inefficiency, or hardening against an unlikely case.'
assert_contains "R1: each finding says what must change" "$_p" 'fix: <the kind that must change: change, design-part, issue-text, requirement or test; if you cannot tell which, each it could be (such as change or test), and say so in your words, not on this line; a list has spaces, commas, "or" or "and" between>'
assert_contains "R1: issue-text is shown by what its records hold: the issue's own words (ADR-068 §4)" "$_p" "- issue-text: the issue's own words"
assert_eq "R1: the prompt no longer calls the report advisory" "0" "$(grep -ci 'advisory' <<< "$_p" || true)"

# ─── R1b ─────────────────────────────────────────────────────────────────────
for _pn in security performance red-team correctness scope sre; do
    _pp="$(cat "$REPO_ROOT/plugins/agent/review-lens/lenses/$_pn.md" 2>/dev/null)"
    for _lv in critical high medium low; do
        assert_contains "R1b: $_pn gives an example of $_lv" "$_pp" "- $_lv: "
    done
done

# ─── R2 ──────────────────────────────────────────────────────────────────────
_lens r2a "$(_f medium true code "a realistic case is wrong")"
assert_eq "R2: an introduced medium finding fails the lens" "fail" "$(_out r2a .outcome)"
_lens r2b "$(_f low true code "a nit")"
assert_eq "R2: an introduced low finding fails it too" "fail" "$(_out r2b .outcome)"
_lens r2c "$(_f high false code "was already wrong")"
assert_eq "R2: a pre-existing finding does not" "pass" "$(_out r2c .outcome)"
# Decided with the user 2026-12-14: a finding the lens does not hold against the
# change is a note, and the note is its status on the record: holds, in its words.
_st() { jq -r --arg c "$CH" '[.answers[]? | select(.id == $c)] | last | "\(.state)|\(.text)"' "$artifact_dir/lens-$1-output.json" 2>/dev/null; }
assert_eq "R2: ...its note is the lens's status on the change: holds, in its words" "holds|was already wrong" "$(_st r2c)"
assert_eq "R2: a finding it holds is no status on the change" "null|null" "$(_st r2a)"
assert_eq "R2: ...a low one neither" "null|null" "$(_st r2b)"
# Build changes the change record (a new field voids every status on it); the
# lens reports the same note again: its status is given again, on the record as
# it is now (lens review on D-1: a note raised before excused nothing).
zb_rec_apply "$artifact_dir/build-output.json" build "$(jq -cn --arg i "$CH" '[{op: "field", id: $i, field: "files", value: ["core/x.sh", "core/y.sh"]}]')" > /dev/null
_cur() { zb_rec_view "$artifact_dir/build-output.json" "$artifact_dir/lens-r2c-output.json" 2>/dev/null \
    | jq -r --arg c "$CH" '.[] | select(.id == $c) | [.statuses[]? | select(.by == "lens-r2c") | .state] | join(",")'; }
assert_eq "R2: (fixture) the change moved: the lens's status no longer counts" "" "$(_cur)"
_lens r2c "$(_f high false code "was already wrong")"
assert_eq "R2: ...the same note again: holds, on the change as it is now" "holds" "$(_cur)"

# ─── R3 ──────────────────────────────────────────────────────────────────────
_lens r3 "$(_f medium true code "the code misses ne")" "$(_f high true test "the test proves nothing")" \
         "$(_f medium true design "the design leaves the empty op open")" "$(_f medium false design "a design nit")"
# #2679: each fix word is the fix on the finding's record.
_k() { jq -r --arg m "$2" '[.records[] | select(.text | startswith($m)) | .fields.fix][0] // ""' "$artifact_dir/lens-$1-output.json" 2>/dev/null; }
assert_eq "R3: a code finding names the change" "change" "$(_k r3 "the code misses ne")"
assert_eq "R3: a test finding names the test" "test" "$(_k r3 "the test proves nothing")"
assert_eq "R3: a design finding names the design" "design-part" "$(_k r3 "the design leaves the empty op open")"
assert_eq "R3: a finding that does not send the run back is kept too" "design-part" "$(_k r3 "a design nit")"
assert_eq "R3: the lens fails on the ones that do" "fail" "$(_out r3 .outcome)"
_lens r3b "$(_f high false code "a nit")"
assert_eq "R3: with nothing to send back, the lens passes" "pass" "$(_out r3b .outcome)"
assert_eq "R3: the manifest declares no findings topics" "0" "$(grep -cE 'topic: (code|test|design)-findings' "$PLUGIN_DIR/manifest.yaml" || true)"

# ─── R7 ──────────────────────────────────────────────────────────────────────
_lens r7 "$(_f medium true issue "R3 contradicts ADR-027")"
assert_eq "R7: the issue being wrong fails the lens, stopping nothing itself" "fail" "$(_out r7 .outcome)"
assert_contains "R7: ...and the lens says so" "$(_out r7 .reason)" "the issue itself is wrong: R3 contradicts ADR-027"
assert_eq "R7: the finding is a record naming the issue's text" "issue-text" "$(_k r7 "R3 contradicts ADR-027")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
