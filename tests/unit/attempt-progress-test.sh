#!/usr/bin/env bash
# tests/unit/attempt-progress-test.sh — "did this attempt make progress?" counts
# the stage's work, not its summary of the work (#2252 D1; #2439).
#
# Why: a timed-out stage is retried only while its last attempt made progress
# (#2187). The check counted ANY changed output — and a stage's own report
# (build-output.json, build-summary.md) changes on every attempt, because it
# describes that attempt. #1844 run 36969128968: build attempt 1 committed its
# work and timed out; attempts 2 and 3 changed nothing (diff.patch "unchanged")
# but rewrote their reports, so each counted as progress — ~60 more minutes of
# model calls before the cycle moved on. #2439 (ADR-021 §4, amended
# 2026-10-31): one rule for every stage — the code AND the declared outputs
# count; only the narrative summary does not. A try is now one model call and
# the template's retry: bounds the tries.
#
# P1 [change] a repository-writing stage whose attempt changed its result made
#             progress; one that changed only its summary did not
# P2 [guard]  ...one whose attempt committed a change made progress
# P3 [guard]  ...one whose attempt only left an uncommitted edit — no output
#             changed — made progress (isolated per review on #2253)
# P4 [change] any other stage: a change to only its narrative summary is no
#             progress
# P5 [change] ...a change to only its result file (primary) is no progress
# P6 [change] a change to the stage's notes alone is no progress (#2586: they
#             are run state; #2532 run 45017980554's build rewrote its notes
#             on 6 tries that changed no code, and each counted)
# P7 [guard]  a change to any other declared output is progress
# P8 [guard]  a stage that does not write the repository, whose call was cut
#             off and whose steps were saved, made progress: it is tried again
#             from those steps (#2454; review of #2586 kept it)
# P9 [guard]  ...the same steps again, or none, are no progress either
# P13 [change] a repository-writing stage: its tracked files and its records
#             count — its notes, its diff.patch-like reports and new findings
#             in its result, with neither changed, are no progress (#2586)
# P14 [change] (ADR-054 §2) whether a stage writes the repository is its
#             plugin's code: read from the plugin's manifest, never its stage file
# P10 [change] (audit C2, ADR-077) a try whose records changed — a finding
#             raised, a record moved, an answer to another's record, all in its
#             own records file — made progress, for a stage that writes the
#             repository as for any other (a build try that only answered
#             findings counted as none)
# P11 [change] ...the same records again are none, and findings in its result
#             count for nothing: a stage's findings are records (#2460's
#             result findings, and the twin-result rule, go)
# P15 [change] (#2754, ADR-054 §5) a stage's one output file counts by its
#             records part: a new verdict with the same records is no
#             progress; a records change is
# P16 [change] (#2754) ...and a file holding its verdict alone counts as none:
#             a try cut off that only said so made no progress, whatever keys
#             its data holds
# P17 [change] (ADR-021 §4) its records count by what they say, not by their
#             bytes: an answer said again with the same word, in other words or
#             on a later try, is no progress; an answer word given or changed,
#             a record made, moved, reworded or given a field is (#1762 run
#             51106280091: build's tries 2 and 3 only re-worded one answer)
# P18 [change] (ADR-021 §4) ...nor is what a check notes on its finding after
#             reading that answer again (its judged and answered fields): the
#             same word reworded to a check's finding is no progress either
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/attempt-archive.sh
source "$REPO_ROOT/core/plugin-registry/attempt-archive.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

print_test_header "attempt progress counts the work, not the report (#2252 D1)"
setup_test_env "attempt-progress"
GIT="$(command -v git)"

# A run's state folder, as the runner admits it (runtime/ beside artifacts/).
S="$TEST_TEMP_DIR/state"; ART="$S/artifacts"; mkdir -p "$ART" "$S/runtime"
export ZBUILD_STATE_DIR="$S" ZBUILD_ARTIFACT_DIR="$ART"
REPO="$(setup_git_temp_repo "attempt-progress")"
export ZBUILD_REPO_ROOT="$REPO"

# _plugin <dir> <writes_repository:true|false> — a stage with a report, a
# summary, and (for a non-repo stage) a work product as its primary.
_plugin() {
    mkdir -p "$1"
    {
        printf 'id: %s\nkind: agent\n' "$(basename "$1")"
        printf 'capabilities:\n  writes_repository: %s\n' "$2"
        printf 'outputs:\n'
        printf '  - id: result\n    path: "${artifact_dir}/%s-output.json"\n    primary: true\n' "$(basename "$1")"
        printf '  - id: summary\n    path: "${artifact_dir}/%s-summary.md"\n    summary: true\n' "$(basename "$1")"
        printf '  - id: work\n    path: "${artifact_dir}/%s-work.md"\n' "$(basename "$1")"
    } > "$1/manifest.yaml"
    zb_test_stage_of "$1/manifest.yaml"
}
# _attempt <plugin_dir> <stage> <cmds> — fingerprint, run <cmds>, archive.
_attempt() {
    local -x ZBUILD_CURRENT_STAGE="$2"
    local before; before="$(attempt_outputs_fingerprint "$1" "$S/pipeline-state.json")"
    eval "$3"
    attempt_archive_outputs "$1" "$S/pipeline-state.json" "$2" 0 "$before" >/dev/null 2>&1
}
_progress() { [[ "${_ATTEMPT_LAST_PROGRESS:-}" == "true" ]] && echo yes || echo no; }
export ZBUILD_CYCLE_ITER=1

print_test_section "P1-P3: a repository-writing stage"
P="$TEST_TEMP_DIR/plugins/builder"; _plugin "$P" true
_attempt "$P" builder 'printf "{\"n\":1}" > "$ART/builder-output.json"; printf "a1" > "$ART/builder-summary.md"'
_attempt "$P" builder 'printf "{\"n\":2}" > "$ART/builder-output.json"; printf "a2" > "$ART/builder-summary.md"'
assert_eq "[P1] only its result and its summary changed → no progress" "no" "$(_progress builder)"
_attempt "$P" builder 'printf "a3" > "$ART/builder-summary.md"'
assert_eq "[P1] only its summary changed → no progress" "no" "$(_progress builder)"
_attempt "$P" builder 'printf x > "$REPO/f.txt"; "$GIT" -C "$REPO" add f.txt; "$GIT" -C "$REPO" commit -qm c'
assert_eq "[P2] it committed a change → progress" "yes" "$(_progress builder)"
_attempt "$P" builder 'printf y > "$REPO/g.txt"'
assert_eq "[P3] an uncommitted edit alone (no output changed) → progress" "yes" "$(_progress builder)"

print_test_section "P4-P5: any other stage"
Q="$TEST_TEMP_DIR/plugins/designer"; _plugin "$Q" false
_attempt "$Q" designer 'printf "d1" > "$ART/designer-output.json"; printf "s1" > "$ART/designer-summary.md"'
_attempt "$Q" designer 'printf "s2" > "$ART/designer-summary.md"'
assert_eq "[P4] only its summary changed → no progress" "no" "$(_progress designer)"
_attempt "$Q" designer 'printf "d2" > "$ART/designer-output.json"'
assert_eq "[P5] only its result file changed → no progress" "no" "$(_progress designer)"

print_test_section "P6-P7: notes and other outputs"
mkdir -p "$ART/notes"
_attempt "$Q" designer 'printf "found X" > "$ART/notes/designer.md"'
assert_eq "[P6] its notes changed, nothing else → no progress" "no" "$(_progress designer)"
_attempt "$Q" designer 'printf "d4" > "$ART/designer-output.json"'
assert_eq "[P6] ...its notes unchanged, only its result → no progress" "no" "$(_progress designer)"
_attempt "$Q" designer 'printf "w1" > "$ART/designer-work.md"'
assert_eq "[P7] another declared output changed → progress" "yes" "$(_progress designer)"

print_test_section "P8-P9: a cut-off call's saved steps"
_cut="$ART/notes/designer.cut-off.md"
_attempt "$Q" designer 'printf -- "- Read: a.sh\n" > "$_cut"'
assert_eq "[P8] its call was cut off and its steps saved → progress: it resumes from them" "yes" "$(_progress designer)"
_attempt "$Q" designer 'printf -- "- Read: a.sh\n" > "$_cut"'
assert_eq "[P9] the same steps again → no progress" "no" "$(_progress designer)"
_attempt "$Q" designer 'rm -f "$_cut"'
assert_eq "[P9] the call finished and the list was removed → no progress" "no" "$(_progress designer)"

print_test_section "P10-P11: its records (audit C2)"
_fr() { printf '{"outcome":"unusable","data":{"findings":[{"n":1,"text":"%s"}]}}' "$1" > "$ART/designer-output.json"; }
_attempt "$Q" designer '_fr "tests/a-test.sh still fails"'
_attempt "$Q" designer '_fr "tests/b-test.sh still fails"'
assert_eq "[P11] new findings in its result, nothing else changed → no progress" "no" "$(_progress designer)"
RP="$TEST_TEMP_DIR/plugins/recorder"; _plugin "$RP" false
# #2754: its records are in its one output file, its primary.
sed -i.bak -e 's#recorder-output.json"#recorder-output.json"\n    type: stage-output.json@1#' "$RP/manifest.yaml"
printf 'id_prefix: RE\nrecords:\n  creates: [finding]\n' >> "$RP/manifest.yaml"
zb_test_stage_of "$RP/manifest.yaml"
_attempt "$RP" recorder 'zb_rec_new_v _p10 "$ART/recorder-output.json" recorder finding REONE "a finding" "{}" >/dev/null'
_attempt "$RP" recorder 'zb_rec_new_v _p10 "$ART/recorder-output.json" recorder finding RETWO "another finding" "{}" >/dev/null'
# A stage that does not write the repository already counted any declared
# output (P7): a guard that its records file is one of them.
assert_eq "[P10] (guard) a stage that does not write the repository: its records changed → progress" "yes" "$(_progress recorder)"
_attempt "$RP" recorder ':'
assert_eq "[P11] the same records again → no progress" "no" "$(_progress recorder)"

print_test_section "P13: a repository-writing stage counts only the repository (#2586)"
B="$TEST_TEMP_DIR/plugins/build"; mkdir -p "$B"
{
    printf 'id: build\nkind: agent\ncapabilities:\n  writes_repository: true\noutputs:\n'
    printf '  - id: diff\n    path: "${artifact_dir}/diff.patch"\n'
    printf '  - id: result\n    path: "${artifact_dir}/build-output.json"\n    primary: true\n'
    printf '  - id: summary\n    path: "${artifact_dir}/build-summary.md"\n    summary: true\n'
} > "$B/manifest.yaml"
zb_test_stage_of "$B/manifest.yaml"
_bt() { stage_result_write "$ART/build-output.json" unusable "$1" "$(jq -cn --arg t "$1" '{findings: [{n: 1, text: $t}]}')"; }
_attempt "$B" build 'printf "d1" > "$ART/diff.patch"; _bt "step 2 not done"; printf "n1" > "$ART/notes/build.md"'
_attempt "$B" build 'printf "d2" > "$ART/diff.patch"; _bt "step 3 not done"; printf "n2" > "$ART/notes/build.md"; printf -- "- Read: x\n" > "$ART/notes/build.cut-off.md"'
assert_eq "[P13] its notes, cut-off steps, a report and new findings changed, the repository did not → no progress" "no" "$(_progress build)"
_attempt "$B" build 'printf z > "$REPO/h.txt"'
assert_eq "[P13] ...a change to its files → progress" "yes" "$(_progress build)"
B2="$TEST_TEMP_DIR/plugins2/build"; mkdir -p "$B2"
# #2754: its verdict and records are its one output file.
sed -e 's#build-output.json"#build-output.json"\n    type: stage-output.json@1#' "$B/manifest.yaml" > "$B2/manifest.yaml"
# As build's stage: its prefix and the kinds it keeps (ADR-054: in its stage file).
printf 'id_prefix: BU\nrecords:\n  creates: [finding, change]\n  types:\n    finding:\n      own-check:\n        description: "one of its checks found its try wrong"\n        raise_when: "never"\n        fields: [about, fix, check, quote?, failure?]\n' >> "$B2/manifest.yaml"
zb_test_stage_of "$B2/manifest.yaml"
# The archive keeps the last stage file's reading (stage files do not change
# during a run); this test rewrote build's.
_ATT_FACTS_FOR=""
# test raises a finding meant for build; build answers it — written by the
# records library, as the stages write them.
export ZBUILD_RUN_ID=ap ZBUILD_STAGE_TRY=1
zb_test_hold_loop "$ART" test change open
_attempt "$B2" build 'zb_test_answer_hold "$ART" build test'
assert_eq "[P10] (setup) build's answer is in its records file" "1" "$(jq '.answers | length' "$ART/build-output.json" 2>/dev/null)"
assert_eq "[P10] a repository-writing stage that only answered (its records changed, the repository not) → progress" "yes" "$(_progress build)"
_attempt "$B2" build ':'
assert_eq "[P11] ...a try that answered nothing and changed nothing → no progress" "no" "$(_progress build)"

print_test_section "P15: the one output file's verdict is not progress (#2754)"
# Its verdict, written by the engine's writer, said again differently with its
# records unchanged: no progress; its records changed: progress.
_attempt "$B2" build 'stage_result_write "$ART/build-output.json" unusable "step 2 not done" "{\"n\":1}"'
_attempt "$B2" build 'stage_result_write "$ART/build-output.json" fail "step 3 not done" "{\"n\":2}"'
assert_eq "[P15] (setup) its records stay after the new verdict" "1" "$(jq '.answers | length' "$ART/build-output.json" 2>/dev/null)"
assert_eq "[P15] a new verdict, its records the same → no progress" "no" "$(_progress build)"
_attempt "$B2" build 'zb_rec_new_v _p15 "$ART/build-output.json" build change BUP15 "the change to y" "{\"files\":[\"y\"]}" >/dev/null'
assert_eq "[P15] ...its records changed → progress" "yes" "$(_progress build)"
rm -f "$ART/build-output.json"
_attempt "$B2" build ':'
_attempt "$B2" build 'stage_result_write "$ART/build-output.json" timed_out "cut off" >/dev/null'
assert_eq "[P16] no file, then its verdict alone (a try cut off that changed nothing) → no progress" "no" "$(_progress build)"
_attempt "$B2" build 'stage_result_write "$ART/build-output.json" timed_out "cut off again" "{\"k\":1,\"by\":\"x\",\"next\":1}" >/dev/null'
assert_eq "[P16] ...its verdict alone again, its data holding by and next keys → no progress" "no" "$(_progress build)"

print_test_section "P17: records count by what they say (ADR-021 §4)"
zb_test_hold_loop "$ART" test change open
_ans() {   # <word> <text> — build answers test's open finding, by the records library
    local _id; _id="$(jq -r '[.records[] | select(.kind == "finding" and .state == "open" and .text == "a test holds the loop open") | .id][0]' "$ART/test-output.json")"
    zb_rec_answer "$ART/build-output.json" build "$(zb_rec_message engine build "$_id" "$_id" "$ART/test-output.json")" "$_id" "$1" "$2" '{}' "$ART/test-output.json" > /dev/null
}
_p17=""
_attempt "$B2" build '_ans fixed "the trap releases it now"; zb_rec_new_v _p17 "$ART/build-output.json" build change BUP17 "the change to y" "{\"files\":[\"y\"]}" > /dev/null'
assert_eq "[P17] (setup) an answer given and a record made → progress" "yes|BUP17-1" "$(_progress build)|$_p17"
export ZBUILD_STAGE_TRY=2
_attempt "$B2" build '_ans fixed "the trap releases it, said again in other words"'
assert_eq "[P17] the same word again, in other words, on a later try → no progress" "no" "$(_progress build)"
export ZBUILD_STAGE_TRY=3
_attempt "$B2" build '_ans wrong "it does not hold: the lock is never taken"'
assert_eq "[P17] ...the answer word changed → progress" "yes" "$(_progress build)"
_attempt "$B2" build 'zb_rec_apply "$ART/build-output.json" build "$(jq -cn --arg i "$_p17" "[{op: \"reword\", id: \$i, at: \"open\", note: {text: \"the change to y and z\"}}]")" > /dev/null'
assert_eq "[P17] ...a record reworded → progress" "yes" "$(_progress build)"
_attempt "$B2" build 'zb_rec_apply "$ART/build-output.json" build "$(jq -cn --arg i "$_p17" "[{op: \"field\", id: \$i, field: \"files\", value: [\"y\", \"z\"]}]")" > /dev/null'
assert_eq "[P17] ...a field changed → progress" "yes" "$(_progress build)"
_attempt "$B2" build 'zb_rec_move "$ART/build-output.json" build "$_p17" done > /dev/null'
assert_eq "[P17] ...a record moved → progress" "yes" "$(_progress build)"

print_test_section "P18: a check's notes on its finding are not progress (ADR-021 §4)"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
BR="$ART/build-output.json"; TR="$ART/test-author-output.json"; _v18="" _t18=""
# The check's finding is about a record of another stage's, which that stage moves between tries.
zb_rec_new_v _t18 "$TR" test-author test TAXTST "the x test" '{"type":"test-file","file":"tests/unit/x-test.sh","requirements":["DSSPEC-1"]}' > /dev/null
zb_rec_new_v _v18 "$BR" build finding BUSTEP "the step is not done" "{\"type\":\"own-check\",\"check\":\"validator:step\",\"about\":\"$_t18\",\"fix\":\"change\"}" > /dev/null
_cl18="$(jq -c "${ZB_REC_RULES_ARGS[@]}" --arg i "$_v18" "$ZB_REC_JQ"'[.records[] | select(.id == $i) | {about: .fields.about, check: .fields.check, claim: f_claim}]' "$BR")"
_ans18() {   # <text> — build answers its check's finding wrong; the check notes it, by their writers
    zb_rec_answer "$BR" build "$(zb_rec_message engine build "$_v18" "$_v18" "$BR")" "$_v18" wrong "$1" '{}' "$BR" > /dev/null
    zb_stage_validator_judged "$BR" build "validator:" "$_cl18" "$TR" > /dev/null
}
_notes18() { jq -r --arg i "$_v18" '.records[] | select(.id == $i) | "\(.fields.judged)|\(.fields.answered)"' "$BR"; }
export ZBUILD_STAGE_TRY=4
_attempt "$B2" build '_ans18 "the quoted line sets the flag"'
_n4="$(_notes18)"
assert_eq "[P18] (setup) its answer, and its check's notes on it → progress" "yes|wrong|the quoted line sets the flag" \
    "$(_progress build)|${_n4#*|}"
zb_rec_move "$TR" test-author "$_t18" removed > /dev/null
export ZBUILD_STAGE_TRY=5
_attempt "$B2" build '_ans18 "the quoted line does set the flag, as the step asks"'
_n5="$(_notes18)"
assert_eq "[P18] (setup) the check notes both: the record it is about moved, and the reworded answer" "yes|yes" \
    "$([[ "${_n5%%|*}" != "${_n4%%|*}" ]] && echo yes || echo no)|$([[ "${_n5#*|}" != "${_n4#*|}" ]] && echo yes || echo no)"
assert_eq "[P18] the same word reworded, and the check's notes on it → no progress" "no" "$(_progress build)"

print_test_section "P19: a field the kind measures again is not progress (ADR-021 §4)"
_v19=""
export ZBUILD_STAGE_TRY=6
_attempt "$B2" build 'zb_rec_new_v _v19 "$BR" build finding BUSLOW "the check is slow" "{\"type\":\"own-check\",\"check\":\"slow\",\"about\":\"$_t18\",\"fix\":\"change\",\"failure\":\"took 90 s\"}" > /dev/null'
assert_eq "[P19] (setup) a finding raised → progress" "yes" "$(_progress build)"
export ZBUILD_STAGE_TRY=7
_attempt "$B2" build 'zb_rec_apply "$BR" build "$(jq -cn --arg i "$_v19" "[{op: \"field\", id: \$i, field: \"failure\", value: \"took 93 s\"}]")" > /dev/null'
assert_eq "[P19] only its failure measured again → no progress" "no|took 93 s" "$(_progress build)|$(jq -r --arg i "$_v19" '.records[] | select(.id == $i) | .fields.failure' "$BR")"
export ZBUILD_STAGE_TRY=1

print_test_section "P14: writes_repository is the plugin's (ADR-054 §2)"
W="$TEST_TEMP_DIR/plugins/writer"; mkdir -p "$W"
printf 'id: writer\nkind: agent\ncapabilities:\n  writes_repository: true\n' > "$W/manifest.yaml"
mkdir -p "$ZBUILD_STAGES_ROOT"
printf 'id: wstage\nruns: writer\noutputs:\n  - id: wr\n    path: "${artifact_dir}/wstage-report.md"\n' > "$ZBUILD_STAGES_ROOT/wstage.yaml"
_attempt "$W" wstage 'printf r1 > "$ART/wstage-report.md"'
_attempt "$W" wstage 'printf r2 > "$ART/wstage-report.md"'
assert_eq "[P14] a stage whose plugin writes the repository: its report alone changed → no progress" "no" "$(_progress wstage)"
_attempt "$W" wstage 'printf w > "$REPO/w.txt"'
assert_eq "[P14] ...its files changed → progress" "yes" "$(_progress wstage)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
