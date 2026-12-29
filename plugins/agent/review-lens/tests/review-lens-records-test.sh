#!/usr/bin/env bash
# plugins/agent/review-lens/tests/review-lens-records-test.sh — each lens writes
# its findings as records (#2679 R2 R3, ADR-077; decided with the user
# 2026-12-07/08): under its own id prefix, declared per lens in the manifest;
# types declared in the manifest; its check call is the validator that closes
# them; findings name the kind that must change and go to its creators.
#
#   LR1 [change] its manifest: creates findings; one prefix per lens, each its
#                own and none another stage's; its records file an output
#                (stage-output.json@1), its result a v2 result (stage-output.json@1); no
#                routed-findings or reply file
#   LR2 [change] the prompt asks, in the record form, for findings of type
#                finding (severity, category, introduced, trigger, fix, quote),
#                suspicion (what would confirm it) and question; the severity
#                scale and the lens's job stay
#   LR3 [change] a finding is a record under the lens's own prefix, its fields
#                kept; one the change introduced at a fail_on severity fails the
#                lens, a low one passes it, one not introduced passes it
#   LR4 [change] a suspicion is a record, proven false, saying what would confirm
#                it; it fails the lens the round it is raised, not after
#   LR5 [change] a finding that the issue itself is wrong (fix: issue-text) at a
#                fail_on severity fails the lens; it stops nothing itself — the
#                finding waits on intake, which stops the run (audit C3, ADR-077)
#   LR3b [change] one the lens does not hold against the change (a low one, one
#                not introduced, or any when the template names no fail_on) is a
#                note: it waits on no one and goes to a person (audit C1, decided
#                with the user 2026-12-12); one it holds stays a finding; the same
#                claim on the next round is the same record
#   LR3c [change] (audit D7, rewritten) an unchecked finding is never made a
#                note for being unchecked, whether its quote failed the check or
#                it does not say what would be accepted: it stays what the lens
#                holds it to be, marked unchecked, and the check judges it (LR18)
#   LR3d [change] (audit D6) a note says why it is one, in its reason:
#                already there before this change, below the bar, or no bar
#                set; a finding the lens holds has none, and a note it holds
#                again loses its reason
#   LR6 [change] a question is a record about the issue's words, failing nothing
#   LR7 [change] the check is the lens's validator: it is shown the lens's open
#                findings and confirms, overturns or closes each; an overturned or
#                closed one fails nothing
#   LR8 [change] (#2598 R2 kept) a quote not in the change is asked again once;
#                still not there, it costs only its own finding: the others are
#                kept, it is kept marked unchecked (saying why), the lens never
#                passes even when it is low until the check judges it (a check
#                that cannot: unusable), and the check is shown it (audit D7)
#   LR18 [change] (audit D7) the check judges an unchecked finding: confirmed
#                with a quote that is a whole line of a file, it is checked, that
#                quote its own; confirmed with none, or with a quote that is no
#                whole line, it is not taken (D-3: a claim with no evidence does
#                not stand) and a check with no answer it can take leaves the
#                lens unusable; overturned, it is overturned
#   LR9 [change] a finding already open is kept on the next round, one id
#   LR10 [change] a finding is the same record only when it makes the same
#                claim — its type, record, kind to fix and quoted line (audit
#                A2: never its words, category or severity): another kind to fix
#                on a quoted line is its own record; one the check overturned,
#                raised again, is a new record, checked again
#   LR16 [change] a lens is shown the change it sees and states its status on it
#   LR19 [change] a finding names the outcome it threatens, so that every case
#                is covered (outcome:): the prompt asks for it, and one with no
#                outcome is refused in the prompt's own words and asked again
#   LR20 [change] the stage that fixes it is shown its outcome, and told that a
#                finding with an outcome is fixed only when every case is
#   LR21 [change] a finding of the same kind as an earlier one of the lens's
#                names it (same_as:); the fixer is shown both, told the first
#                fix covered the case, not the outcome
#   LR22 [change] (ADR-077 §9) a lens closes its own question not needed, with
#                no quote: it closes; a quote it does give is checked
#   LR17 [change] that status is owed: none, and no finding, is asked again;
#                a low finding whose quote is unchecked is no note (D-3, audit
#                D7): a finding, it keeps the round going, so it is not asked
#                again (red-team review on D-1: no note excuses the status)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "review-lens writes records (#2679)"
setup_test_env "review-lens-records"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; mkdir -p "$ZBUILD_EVENTS_DIR"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_RUN_ID=lr ZBUILD_STAGE_TRY=1
# The change: one file in a repository with no history, so the lens is pointed at the patch.
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo"; mkdir -p "$ZBUILD_REPO_ROOT/core"
printf '%s\n' '#!/usr/bin/env bash' 'rm -rf "$dir/$name"' 'printf done' > "$ZBUILD_REPO_ROOT/core/x.sh"

# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" >/dev/null 2>&1
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../plugin.sh
source "$PLUGIN_DIR/plugin.sh"
set +e
# The run's template first: the dispatch's blocks are drawn from it, and this test sets its own fail_on.
declare -F load_template >/dev/null 2>&1 || source "$REPO_ROOT/core/pipeline/template.sh"
load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1
export ZBUILD_CURRENT_STAGE=lens-correctness _TPL_STAGE_FAIL_ON_lens_correctness="medium high critical"

# The model is faked at the router's own wrapper: call 1 is the lens, call 2
# the check (or the re-ask); each prompt is kept.
_N="$TEST_TEMP_DIR/n"; _P="$TEST_TEMP_DIR/prompt"
_A1="" _A2="" _A3=""
_route_call_claude() {
    local n; n=$(( $(cat "$_N" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$_N"
    printf '%s' "${_ROUTE_PROMPT:-$*}" > "$_P.$n"
    case "$n" in 1) _ROUTE_RESPONSE="$_A1" ;; 2) _ROUTE_RESPONSE="${_A2:-$_A1}" ;; *) _ROUTE_RESPONSE="${_A3:-${_A2:-$_A1}}" ;; esac
    return 0
}
S="$TEST_TEMP_DIR/state"; A="$S/artifacts"
_lens() {   # _lens <lens> [try] — one lens round
    mkdir -p "$A"; printf '{}' > "$S/pipeline-state.json"; printf '0' > "$_N"
    [[ -s "$A/build-output.json" ]] || zb_test_change_record "$A" core/x.sh > /dev/null
    [[ -s "$A/intake-output.json" ]] || zb_test_requirements "$A" '{"requirements":[{"id":"RQCLEN-1","text":"Clean the folder."}]}' > /dev/null
    printf '%s\n' 'diff --git a/core/x.sh b/core/x.sh' '+rm -rf "$dir/$name"' > "$A/diff.patch"
    [[ -n "${_OWN_INDEX:-}" ]] || zb_test_index_dir "$A"   # the folder as the dispatch hands it on, unless the case hands its own
    ZBUILD_ARTIFACT_DIR="$A" zb_test_dispatch_blocks "lens-$1" "$S" intake build   # its dispatch's blocks (ADR-067 §2)
    ZBUILD_CURRENT_STAGE="lens-$1" ZBUILD_ARTIFACT_DIR="$A" ZBUILD_STAGE_TRY="${2:-1}" review_lens_run "lens-$1" "$S/pipeline-state.json" >/dev/null 2>&1
}
_dbg() { cat "$A/lens-$1-output.json"; ls "$A"; }
_res() { jq -r "$2" "$A/lens-$1-output.json" 2>/dev/null || echo MISSING; }
_recs() { jq -r "$2" "$A/lens-$1-output.json" 2>/dev/null || echo MISSING; }
F_HIGH=$'LCWIPE: open — an empty name wipes the whole folder — ACCEPTED IF: the name is checked before the rm\ntype: finding\nseverity: high\ncategory: logic\nintroduced: true\ntrigger: a caller passes an empty name on a normal run\nfix: change\nquote: core/x.sh | rm -rf "$dir/$name"\noutcome: no name a caller passes can remove anything outside the folder'
F_NOOUT="${F_HIGH%$'\n'outcome:*}"
CHECK_OK=$'LCWIPE-1: confirmed — the name is not checked anywhere'

print_test_section "LR1: its stage files"
# Each lens is a stage of its own (ADR-054): config/stages/lens-<lens>.yaml.
# shellcheck source=../../../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
source "$REPO_ROOT/core/plugin-registry/output-paths.sh"
_px=""
for _l in correctness performance red-team rules scope security sre tests; do
    M="$REPO_ROOT/config/stages/lens-$_l.yaml"
    _c=""; zb_manifest_records_v _c "$M" creates
    assert_eq "[LR1] the $_l lens creates findings" "finding" "$_c"
    _score=0; grep -qiE 'score' "$M" && _score=1
    assert_eq "[LR1] the $_l lens keeps no score: its stage file names none (decided with the user 2026-12-09)" "0" "$_score"
    _p="$(awk '/^id_prefix:/{print $2}' "$M")"
    assert_contains_regex "[LR1] the $_l lens has a prefix of its own" "${_p:-none}" "^[A-Z]{2,}$"
    _px+="$_p"$'\n'
    _rows=""; _registry_output_rows_v _rows "$M"
    assert_contains "[LR1] its records file is an output" "$_rows" "lens-$_l-output.json"$'\x1f'"stage-output.json@1"
    assert_contains "[LR1] its result is a v2 result" "$_rows" "stage-output.json@1"
    assert_eq "[LR1] no routed-findings or reply file" "0" "$(grep -cE 'review-lens-routed|review-lens-reply' "$M" || true)"
    declare -A _ld=(); zb_manifest_records_decl_v _ld "$M"
    for _t in finding suspicion note; do
        assert_contains "[LR1] the $_l lens's $_t requires an outcome of each new one (outcome!)" " ${_ld[type.finding.$_t.fields]:-} " " outcome! "
    done
    unset _ld
done
_vals="$(sort <<< "${_px%$'\n'}")"
assert_eq "[LR1] ...each prefix distinct" "$(sort -u <<< "$_vals" | wc -l | tr -d ' ')" "$(wc -l <<< "$_vals" | tr -d ' ')"
_others="$(grep -h '^id_prefix:' "$REPO_ROOT"/config/stages/*.yaml | grep -v '/lens-' | awk '{print $2}' | sort)"
_others="$(for _f in "$REPO_ROOT"/config/stages/*.yaml; do [[ "$_f" == */lens-* ]] || awk '/^id_prefix:/{print $2}' "$_f"; done | sort -u)"
assert_eq "[LR1] ...and none another stage's" "" "$(comm -12 <(sort -u <<< "$_vals") <(printf '%s\n' "$_others"))"

print_test_section "LR2: the prompt"
_A1="$F_HIGH"; _A2="$CHECK_OK"; _lens correctness
_p="$(cat "$_P.1")"
assert_contains "[LR2] the record form, under the lens's own prefix" "$_p" "LCCODE: open —"
for _t in finding suspicion question; do assert_contains "[LR2] ...a finding of type $_t" "$_p" "type: $_t"; done
for _f in severity category introduced trigger fix quote confirm_by; do assert_contains "[LR2] ...its field $_f" "$_p" "$_f:"; done
assert_contains "[LR2] the severity scale stays" "$_p" '`high`: the change is wrong on a path the issue cares about'
assert_eq "[LR2] no old FINDING blocks asked" "0" "$(grep -cE '^(FINDING|SUSPICION|SCORE:)' <<< "$_p" || true)"

print_test_section "LR3: a finding"
assert_eq "[LR3] a record under the lens's own prefix, its fields kept" "LCWIPE-1|finding|high|logic|true|change" \
    "$(_recs correctness '.records[] | select(.kind == "finding") | "\(.id)|\(.fields.type)|\(.fields.severity)|\(.fields.category)|\(.fields.introduced)|\(.fields.fix)"')"
assert_eq "[LR3] introduced at a fail_on severity: the lens fails" "fail" "$(_res correctness .outcome)"
assert_eq "[LR3b] one the lens holds stays a finding" "finding" "$(_recs correctness '.records[0].fields.type')"
assert_eq "[LR3d] ...with no reason of a note" "" "$(_recs correctness '.records[0].fields.reason // ""')"
rm -rf "$A"; _A1="${F_HIGH/severity: high/severity: low}"; _A2="$CHECK_OK"; _lens correctness
assert_eq "[LR3] a low one passes it" "pass" "$(_res correctness .outcome)"
assert_eq "[LR3b] ...a note" "note" "$(_recs correctness '.records[0].fields.type')"
assert_eq "[LR3d] ...below the bar" "below the bar" "$(_recs correctness '.records[0].fields.reason // ""')"
_lens correctness 2
assert_eq "[LR3b] the same claim next round: the same record, still a note" "LCWIPE-1 note" \
    "$(_recs correctness '[.records[] | "\(.id) \(.fields.type)"] | join(";")')"
rm -rf "$A"; _A1="${F_HIGH/introduced: true/introduced: false}"; _A2="$CHECK_OK"; _lens correctness
assert_eq "[LR3] one not introduced passes it" "pass" "$(_res correctness .outcome)"
assert_eq "[LR3b] ...a note" "note" "$(_recs correctness '.records[0].fields.type')"
assert_eq "[LR3d] ...already there before this change" "already there before this change" "$(_recs correctness '.records[0].fields.reason // ""')"
rm -rf "$A"; _A1="$F_HIGH"; _A2="$CHECK_OK"; _TPL_STAGE_FAIL_ON_lens_correctness="" _lens correctness
assert_eq "[LR3b] no fail_on: a note" "note" "$(_recs correctness '.records[0].fields.type')"
assert_eq "[LR3d] ...no bar set" "no bar set" "$(_recs correctness '.records[0].fields.reason // ""')"
_A1="${F_HIGH/LCWIPE: open — an empty name wipes the whole folder/LCSPLT: open — a name with a space is split in two}"; _A2="$CHECK_OK"; _lens correctness 2
assert_eq "[LR3b] once fail_on holds it: the stored note, raised again in other words, is a finding again" "LCWIPE-1 finding" \
    "$(_recs correctness '[.records[] | "\(.id) \(.fields.type)"] | join(";")')"
assert_eq "[LR3d] ...and loses its reason" "" "$(_recs correctness '.records[0].fields.reason // ""')"

print_test_section "LR4: a suspicion"
rm -rf "$A"
SUS=$'LCNAME: open — the name may come from the issue text — ACCEPTED IF: it is read from the index only\ntype: suspicion\nseverity: medium\ncategory: input\nintroduced: true\ntrigger: an issue body holding a slash\nfix: test\nconfirm_by: a test that passes a name with a slash\nquote: core/x.sh | rm -rf "$dir/$name"\noutcome: no input can make the change act outside what it is asked'
_A1="$SUS"; _A2=$'LCNAME-1: confirmed — it is not proven either way'; _lens correctness 1
assert_eq "[LR4] a record, proven false, saying what would confirm it" "suspicion|false|a test that passes a name with a slash" \
    "$(_recs correctness '.records[] | select(.kind == "finding") | "\(.fields.type)|\(.fields.proven)|\(.fields.confirm_by)"')"
assert_eq "[LR4] it fails the lens the round it is raised" "fail" "$(_res correctness .outcome)"
_lens correctness 2
assert_eq "[LR4] ...not the next" "pass" "$(_res correctness .outcome)"

print_test_section "LR5: the issue itself is wrong"
rm -rf "$A"; _A1="${F_HIGH/fix: change/fix: issue-text}"; _A2="$CHECK_OK"; _lens correctness
assert_eq "[LR5] fail, stopping nothing itself, saying why (audit C3)" "fail|yes" \
    "$(_res correctness .outcome)|$(grep -q "the issue itself is wrong" <<< "$(_res correctness .reason)" && echo yes)"
assert_eq "[LR5] ...its finding held, meant for the issue's words" "finding|issue-text|open" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")][0] | "\(.fields.type)|\(.fields.fix)|\(if .state == "closed" then "closed" else "open" end)"')"

# #2858 (ADR-068 §4): a lens that cannot tell names each kind; issue-text among
# them is still the issue's words, held even when the change did not bring it.
rm -rf "$A"; _A1="${F_HIGH/fix: change/fix: change issue-text}"; _A1="${_A1/introduced: true/introduced: false}"; _A2="$CHECK_OK"; _lens correctness
assert_eq "[#2858/NK5] issue-text among the kinds named: fail, saying the issue itself is wrong" "fail|yes" \
    "$(_res correctness .outcome)|$(grep -q "the issue itself is wrong" <<< "$(_res correctness .reason)" && echo yes)"
assert_eq "[#2858/NK5] ...its finding held, never made a note" "finding|change issue-text|open" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")][0] | "\(.fields.type)|\(.fields.fix)|\(if .state == "closed" then "closed" else "open" end)"')"

print_test_section "LR6: a question"
rm -rf "$A"; mkdir -p "$A"; zb_test_issue_output "$A" "Clean the folder when the run ends." >/dev/null
_A1=$'LCWORD: open — the artifact folder or the repository; ASSUMED: the artifact folder — ACCEPTED IF: the issue says which folder\ntype: question\nquote: Clean the folder\n\nBUWORK-1: holds — the change does what it says'; _A2=""; _lens correctness
assert_eq "[LR6] a question record, failing nothing" "question|pass" "$(_recs correctness '[.records[] | select(.kind == "finding")][0].fields.type')|$(_res correctness .outcome)"
_A1=$'LCWORD-1: open — not needed: the plugin keeps no folder of its own\n\nBUWORK-1: holds — the change does what it says'; _A2=""; _lens correctness 2
assert_eq "[LR22] closed not needed with no quote: it closes" "closed" "$(_recs correctness '.records[] | select(.id == "LCWORD-1") | .state')"

print_test_section "LR7: the check is the validator"
rm -rf "$A"; _A1="$F_HIGH"; _A2=$'LCWIPE-1: overturned — the script ends before an empty name reaches it\nquote: core/x.sh | printf done'; _lens correctness
assert_contains "[LR7] the check is shown the lens's open finding" "$(cat "$_P.2")" "an empty name wipes the whole folder"
assert_eq "[LR7] an overturned finding fails nothing" "overturned|pass" "$(_recs correctness '.records[] | select(.id == "LCWIPE-1") | .state')|$(_res correctness .outcome)"
rm -rf "$A"; _A1="$F_HIGH"; _A2="$CHECK_OK"; _lens correctness 1
_A1="$F_HIGH"; _A2=$'LCWIPE-1: closed — the change now checks the name'; _lens correctness 2
assert_eq "[LR7] a finding the check closes fails nothing" "closed|pass" "$(_recs correctness '.records[] | select(.id == "LCWIPE-1") | .state')|$(_res correctness .outcome)"

print_test_section "LR8: a quote not in the change"
F_BAD=$'LCLOW: open — a low thing — ACCEPTED IF: it is gone\ntype: finding\nseverity: low\ncategory: logic\nintroduced: true\ntrigger: any run\nfix: change\nquote: core/x.sh | this line is nowhere at all\noutcome: no input can make the change act outside what it is asked'
# The check answers every finding it is shown, the unchecked one too (audit D7).
CHECK_BAD=$'LCLOW-1: confirmed — it can happen'
rm -rf "$A"; _A1="$F_HIGH"$'\n\n'"$F_BAD"; _A2="$_A1"; _A3="$CHECK_OK"$'\n\n'"$CHECK_BAD"; _lens correctness
assert_contains "[LR8] asked again once, naming the quote" "$(cat "$_P.2")" "LCLOW's quote"
assert_eq "[LR8] the other finding is kept (and checked)" "confirmed" "$(_recs correctness '[.records[] | select(.text | startswith("an empty name"))][0].state')"
assert_contains "[LR8] the unchecked one is kept, marked, saying why" "$(_recs correctness '[.records[] | select(.text | startswith("a low thing"))][0].fields.unchecked')" "not"
_HBAD="${F_HIGH/rm -rf \"\$dir\/\$name\"/this line is nowhere at all}"
rm -rf "$A"; _A1="$_HBAD"; _A2="$_A1"; _A3="$CHECK_OK"; _lens correctness
assert_eq "[LR3c] high, introduced, its quote unchecked: still a finding, marked" "finding|yes" \
    "$(_recs correctness '.records[0] | "\(.fields.type)|\(if (.fields.unchecked // "") != "" then "yes" else "no" end)"')"
assert_eq "[LR3d] ...no reason of a note" "" "$(_recs correctness '.records[0].fields.reason // ""')"
rm -rf "$A"; _A1="${F_HIGH/ — ACCEPTED IF: the name is checked before the rm/}"; _A2="$_A1"; _A3="$CHECK_OK"; _lens correctness
assert_eq "[LR3c] high, introduced, not saying what would be accepted: still a finding, marked" "finding|yes" \
    "$(_recs correctness '.records[0] | "\(.fields.type)|\(if (.fields.unchecked // "") != "" then "yes" else "no" end)"')"
# ADR-065: a bad quote starts no process of its own — three cost what one does.
_jqn() {   # _jqn <reply> — the jq calls one lens round makes
    : > "$TEST_TEMP_DIR/jqn"; rm -rf "$A"; _A1="$1"; _A2="$1"; _A3="$CHECK_OK"
    ( jq() { printf 'x\n' >> "$TEST_TEMP_DIR/jqn"; command jq "$@"; }; _lens correctness )
    grep -c x "$TEST_TEMP_DIR/jqn"
}
_bad() { printf '%s' "${F_BAD//LCLOW/$1}" | sed "s/nowhere at all/nowhere at all $1/"; }
assert_eq "[LR8] three bad quotes cost no more jq calls than one" "$(_jqn "$F_HIGH"$'\n\n'"$(_bad LCONE)")" \
    "$(_jqn "$F_HIGH"$'\n\n'"$(_bad LCONE)"$'\n\n'"$(_bad LCTWO)"$'\n\n'"$(_bad LCTRI)")"
_TPL_STAGE_FAIL_ON_lens_correctness="high critical"
# The check's answer cannot be used: the finding waits, unchecked, for the next round's (D-3).
rm -rf "$A"; _A1="$F_BAD"; _A2="$_A1"; _A3="not an answer"; _lens correctness
# Decision: a failed check call maps the same way — the check could not judge it: the lens never passes, it is unusable.
assert_eq "[LR8] an unchecked finding never passes the lens even when it is low, until the check judges it (unusable)" "unusable" "$(_res correctness .outcome)"
assert_eq "[LR8] ...and the check is shown it (audit D7: the lens, its re-ask, the check and its re-ask)" "4" "$(cat "$_N")"
assert_contains "[LR8] ...the check's prompt holds it" "$(cat "$_P.3" 2>/dev/null)" "a low thing"
_TPL_STAGE_FAIL_ON_lens_correctness="medium high critical"; _A3=""

print_test_section "LR18: the check judges an unchecked finding"
_QOK='quote: core/x.sh | rm -rf "$dir/$name"'
rm -rf "$A"; _A1="$_HBAD"; _A2="$_A1"; _A3=$'LCWIPE-1: confirmed — it can happen
'"$_QOK"; _lens correctness
assert_eq "[LR18] confirmed with a whole line: checked, that quote its own, a finding" "confirmed|no|core/x.sh | rm -rf \"\$dir/\$name\"|finding" \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'.records[0] | "\(.state)|\(if (.fields.unchecked // "") != "" then "yes" else "no" end)|\(rec_quote)|\(.fields.type)"' "$A/lens-correctness-output.json")"
assert_eq "[LR18] ...and, held, it fails the lens as a finding" "fail" "$(_res correctness .outcome)"
rm -rf "$A"; _A1="$_HBAD"; _A2="$_A1"; _A3=$'LCWIPE-1: confirmed — it can happen'; _lens correctness
assert_eq "[LR18] confirmed with no quote: overturned" "overturned" "$(_recs correctness '.records[0].state')"
rm -rf "$A"; _A1="$_HBAD"; _A2="$_A1"; _A3=$'LCWIPE-1: confirmed — it can happen\nquote: core/x.sh | rm -rf'; _lens correctness
# Decision: kept unchecked — a confirm whose quote is no whole line is not taken (the one check, ADR-077 §9): it stays open, unchecked.
# Decision: a failed check call maps the same way — with nothing else it can take, the check leaves the lens unusable.
assert_eq "[LR18] confirmed with a quote that is no whole line: not taken, still open and unchecked; the lens is unusable" "open|yes|unusable" \
    "$(_recs correctness '.records[0] | "\(.state)|\(if (.fields.unchecked // "") != "" then "yes" else "no" end)"')|$(_res correctness .outcome)"
rm -rf "$A"; _A1="$_HBAD"; _A2="$_A1"; _A3=$'LCWIPE-1: overturned — the script ends first
quote: core/x.sh | printf done'; _lens correctness
assert_eq "[LR18] overturned: overturned" "overturned" "$(_recs correctness '.records[0].state')"
# Dropping an unchecked finding needs the same proof as an overturn (red-team on D-2).
rm -rf "$A"; _A1="$_HBAD"; _A2="$_A1"; _A3=$'LCWIPE-1: closed — nothing'; _lens correctness
# Decision: a failed check call maps the same way — the close refused, the check gave no answer it can take: unusable.
assert_eq "[LR18] an unchecked finding closed with no quote: not closed, and the lens is unusable" "open|unusable" \
    "$(_recs correctness '.records[0].state')|$(_res correctness .outcome)"
_A3=""

print_test_section "LR9: kept on the next round"
rm -rf "$A"; _A1="$F_HIGH"; _A2="$CHECK_OK"; _lens correctness 1; _lens correctness 2
assert_eq "[LR9] one finding, one id" "1|LCWIPE-1" "$(_recs correctness '[.records[] | select(.kind == "finding")] | length')|$(_recs correctness '[.records[] | select(.kind == "finding")][0].id')"

print_test_section "LR10: the same line, another claim"
F_LOW=$'LCNAME: open — the name is not trimmed — ACCEPTED IF: the name is trimmed\ntype: finding\nseverity: low\ncategory: logic\nintroduced: true\ntrigger: a name with spaces\nfix: change\nquote: core/x.sh | rm -rf "$dir/$name"\noutcome: no input can make the change act outside what it is asked'
F_SEC=$'LCPATH: open — a name with ../ deletes outside the folder — ACCEPTED IF: the name cannot leave the folder\ntype: finding\nseverity: critical\ncategory: security\nintroduced: true\ntrigger: a caller passes ../x\nfix: change\nquote: core/x.sh | rm -rf "$dir/$name"\noutcome: no input can make the change act outside what it is asked'
rm -rf "$A"; _A1="$F_LOW"; _A2=$'LCNAME-1: confirmed — it can happen'; _lens correctness 1
_A1="$F_SEC"; _A2=$'LCPATH-1: confirmed — it can happen'; _lens correctness 2
assert_eq "[LR10] the same line, record and kind to fix is the same claim, whatever its words or severity (audit A2): one record" "1|LCNAME-1" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")] | length')|$(_recs correctness '[.records[] | select(.kind == "finding")][0].id')"
rm -rf "$A"; _A1="$F_LOW"; _A2=$'LCNAME-1: confirmed — it can happen'; _lens correctness 1
_A1="${F_SEC/fix: change/fix: test}"; _A2=$'LCPATH-1: confirmed — it can happen\n\nLCNAME-1: confirmed — it can happen'; _lens correctness 2
assert_eq "[LR10] another kind to fix on a quoted line is another claim: its own record, and fails the lens" "2|fail" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")] | length')|$(_res correctness .outcome)"
rm -rf "$A"; _A1="$F_HIGH"; _A2=$'LCWIPE-1: overturned — the script ends before an empty name reaches it\nquote: core/x.sh | printf done'; _lens correctness 1
rm -f "$_P".*; _A1="$F_HIGH"; _A2=$'LCWIPE-2: confirmed — the guard is gone'; _lens correctness 2
assert_contains "[LR10] an overturned finding raised again is shown to the check again" "$(cat "$_P.2" 2>/dev/null)" "an empty name wipes the whole folder"
assert_eq "[LR10] ...and, confirmed, fails the lens" "fail" "$(_res correctness .outcome)"
# [F30] confirmed, then judged wrong on a later round: overturned, never closed,
# so the lens is shown it as judged wrong and does not raise it again.
_A1="$F_HIGH"; _A2=$'LCWIPE-2: overturned — the guard is back\nquote: core/x.sh | printf done'; _lens correctness 3
assert_eq "[F30] a confirmed finding judged wrong later is overturned" "overturned" "$(_recs correctness '.records[] | select(.id == "LCWIPE-2") | .state')"

# LR11 (review on #2725): a field the finding's type does not list is a
# problem the lens is asked again about, never a reply thrown away as broken.
print_test_section "LR11–LR12: a field its type does not list; a question with no ACCEPTED IF"
rm -rf "$A" "$_P".*; _A1="$F_HIGH"$'\nfiles: core/x.sh'; _A2="$F_HIGH"; _A3="$CHECK_OK"; _lens correctness
assert_contains "[LR11] a field its type does not list is asked about again" "$(cat "$_P.2" 2>/dev/null)" "has no field files"
assert_eq "[LR11] ...the answer kept: the finding stands and fails the lens" "LCWIPE-1|fail" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")][0].id')|$(_res correctness .outcome)"
# LR12: the lens marks a question with no ACCEPTED IF unchecked; its type lists it.
_QNA=$'LCWORD: open — the artifact folder or the repository; ASSUMED: the artifact folder\ntype: question\nquote: Clean the folder'
rm -rf "$A"; mkdir -p "$A"; zb_test_issue_output "$A" "Clean the folder when the run ends." >/dev/null
_A1="$_QNA"; _A2="$_QNA"; _A3=""; _lens correctness
assert_eq "[LR12] a question with no ACCEPTED IF, twice, is kept, marked unchecked" "question|yes" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")][0] | "\(.fields.type)|\(if (.fields.unchecked // "") != "" then "yes" else "no" end)"')"

# LR13 (review on #2725, audit A2): a finding naming no record is about one:
# the quoted file's first change record; with no change to that file, the
# issue's current text.
print_test_section "LR13: what a finding naming no record is about"
rm -rf "$A"; _A1="$F_HIGH"; _A2="$CHECK_OK"; _A3=""; _lens correctness
_chg="$(jq -r '[.records[] | select(.kind == "change") | .id] | join(" ")' "$A/build-output.json")"
assert_eq "[LR13] quoting a changed file: that file's first change record" "${_chg%% *}" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")][0].fields.about')"
rm -rf "$A"; mkdir -p "$A"; zb_test_issue_output "$A" "Clean the folder when the run ends." >/dev/null
_A1="${F_HIGH/quote: core\/x.sh | rm -rf \"\$dir\/\$name\"/quote: core/y.sh | rm -rf \"\$dir\/\$name\"}"$'\n\nBUWORK-1: holds — the change does what it says'; _lens correctness
_itx="$(jq -r '[.records[] | select(.kind == "issue-text" and .state == "current") | .id][0] // ""' "$A/hydrate-output.json" 2>/dev/null)"
assert_eq "[LR13] quoting a file no change touches: the issue's current text" "yes|$_itx" \
    "$([[ -n "$_itx" ]] && echo yes)|$(_recs correctness '[.records[] | select(.kind == "finding")][0].fields.about')"

# LR14 (review on #2725): a records file that cannot be read stops the lens,
# named — never read as "about nothing" and blamed on the reply.
print_test_section "LR14: a records file that cannot be read"
rm -rf "$A"; mkdir -p "$A"; printf '{"records": [' > "$A/build-output.json"; _A1="$F_HIGH"; _A2="$CHECK_OK"; _lens correctness
assert_eq "[LR14] the lens stops, naming the file, before it is asked (audit B: the router reads it first)" "broken|yes|0" \
    "$(_res correctness .outcome)|$([[ "$(_res correctness .reason)" == *build-output.json* ]] && echo yes || _res correctness .reason)|$(cat "$_N")"

# LR15 (review on #2725, F29): records are found only through the input index:
# a change record in the folder the index does not name is never read.
print_test_section "LR15: only through the input index"
rm -rf "$A"; _A1="$F_HIGH"; _A2="$CHECK_OK"; _A3=""; _lens correctness   # writes the folder's files
rm -rf "$S/in15/artifacts"; mkdir -p "$S/in15/artifacts"; cp "$A/intake-output.json" "$A/hydrate-output.json" "$A/diff.patch" "$S/in15/artifacts/"
zb_test_stage_index "$S/index15.json" "intake_records=$S/in15/artifacts/intake-output.json" "hydrate_records=$S/in15/artifacts/hydrate-output.json" "diff_patch=$S/in15/artifacts/diff.patch"
rm -f "$A/lens-correctness-output.json"; _OWN_INDEX=1 ZBUILD_STAGE_INPUTS="$S/index15.json" _lens correctness
_itx15="$(jq -r '[.records[] | select(.kind == "issue-text" and .state == "current") | .id][0]' "$S/in15/artifacts/hydrate-output.json")"
assert_eq "[LR15] the folder's change record, not named by the index, is not read: the issue's text" "$_itx15" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")][0].fields.about')"

# LR16 (#2737, ADR-077 amended): a lens sees the change and the tests: shown the
# build's change record in full, it states its status on it, and that status
# is kept, so the change is done only once every lens has said it holds.
print_test_section "LR16: a lens states its status on the change it sees"
unset ZBUILD_STAGE_RECORDS   # LR15's index is not this round's
# The run's who-sees-what, as the engine makes it from its stages' files.
source "$REPO_ROOT/scripts/lib/records-seen.sh"
ZBUILD_RECORDS_SEEN=""; zb_records_seen_v ZBUILD_RECORDS_SEEN "$REPO_ROOT/plugins" \
    "$ZBUILD_STAGES_ROOT/build.yaml" "$ZBUILD_STAGES_ROOT/lens-correctness.yaml"; export ZBUILD_RECORDS_SEEN
rm -rf "$A"; _A1=$'BUWORK-1: holds — the change does what the issue asks'; _A2=""; _A3=""; _lens correctness
assert_contains "[LR16] the change record is in the lens's prompt" "$(cat "$_P.1")" "BUWORK-1"
# (Its status on what it sees is asked in the engine's rules, for every stage:
#  prompt-contract-every-stage-test.sh E14.)
assert_eq "[LR16] ...and its status on it is kept in its own records file" "holds" \
    "$(_recs correctness '[.answers[]? | select(.id == "BUWORK-1") | .state][0] // "none"')"

# LR17 (#2737, decided with the user): a seen record shown in full is owed
# the lens's status. A reply that gives none, and raises no finding, is asked
# again, naming it; a finding instead keeps the round going, so it is not.
print_test_section "LR17: its status on what it sees is owed"
rm -rf "$A"; _A1="LOOP_COMPLETE"; _A2=$'BUWORK-1: holds — the change does what the issue asks'; _A3=""; _lens correctness
assert_eq "[LR17] no status and no finding: asked again" "2" "$(cat "$_N")"
assert_contains "[LR17] ...naming the record it owes" "$(cat "$_P.2")" "BUWORK-1 is owed your status"
assert_eq "[LR17] ...and the status given then is kept" "holds" \
    "$(_recs correctness '[.answers[]? | select(.id == "BUWORK-1") | .state][0] // "none"')"
rm -rf "$A"; _A1="$F_HIGH"; _A2="$CHECK_OK"; _A3=""; _lens correctness
assert_eq "[LR17] a finding instead: not asked again (the second call is its check)" "0" "$(grep -c 'is owed your status' "$_P.2" || true)"
rm -rf "$A"; _A1="$F_BAD"; _A2="$_A1"$'\n\nBUWORK-1: holds — the change does what the issue asks'; _A3="$CHECK_BAD"; _lens correctness
assert_eq "[LR17] a low finding whose quote is unchecked: a finding, not a note, so not asked again" "finding|0" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")][0].fields.type')|$(grep -c 'is owed your status' "$_P.2" || true)"
unset ZBUILD_RECORDS_SEEN

# A message of any size reaches the hold: every record a lens answers is
# carried, so it is not bounded by one command-line argument. (The padding
# stays spaces: substituting in 1.2 MB takes bash minutes.)
printf -v _pad '%*s' 1200000 ''
_RL_MSG="$(printf '{"from":"engine","to":"lens-correctness","carries":[],"owes":[],"pad":"%s"}' "$_pad")"
_RL_REC=""; _RL_FILES=()
_rl_hold '[]' > /dev/null 2>&1; _rcb=$?
assert_eq "[RLB1] a message past the size of one argument is held to the rules" "0|" "$_rcb|${_ZB_REC_HOLD_WHY:-}"
unset _RL_MSG _pad

print_test_section "LR19: a finding names the outcome it threatens"
_OUT=$'\noutcome: no name a caller passes can remove anything outside the folder'
_TOLD="outcome: <what this problem threatens, stated so that every case of it is covered>"
rm -rf "$A"; _A1="$F_NOOUT"; _A2="$F_HIGH"; _A3="$CHECK_OK"; _lens correctness
assert_contains "[LR19] the prompt asks for it" "$(cat "$_P.1")" "$_TOLD"
assert_eq "[LR19] ...and its field list never says it is optional (what the reader requires, the call is told)" "0" "$(grep -c 'outcome (optional)' "$_P.1" || true)"
assert_contains "[LR19] one with no outcome is asked again, in the prompt's words" "$(cat "$_P.2" 2>/dev/null)" "LCWIPE has no outcome: $_TOLD"
assert_eq "[LR19] ...and the outcome given then is kept" "no name a caller passes can remove anything outside the folder" \
    "$(_recs correctness '[.records[] | select(.kind == "finding")][0].fields.outcome // "none"')"
assert_eq "[LR19] no finding is kept without one" "0" \
    "$(_recs correctness '[.records[] | select(.kind == "finding" and (.fields.type | IN("finding", "suspicion", "note")) and ((.fields.outcome // "") == ""))] | length')"

print_test_section "LR20: the fixer is shown the outcome"
# What build is shown: the change's maker, so a finding about the change waits on it.
_build_shown() {
    local _kd="" _o="" _mk=""
    zb_manifest_kinds_v _kd "$REPO_ROOT/config/stages/build.yaml" || return 1
    # The makers, worked out by the engine's own code from the stages' files.
    declare -F zb_records_makers_v >/dev/null 2>&1 || source "$REPO_ROOT/scripts/lib/records-seen.sh"
    zb_records_makers_v _mk "$REPO_ROOT/plugins" build lens-correctness
    zb_rec_render_sections_v _o build "$_kd" "$_mk" "change:build" "" build \
        "$A/build-output.json" "$A/lens-correctness-output.json" || return 1
    printf '%s' "$_o"
}
_shown="$(_build_shown 2>/dev/null)"
assert_contains "[LR20] build is shown the finding's outcome" "$_shown" "outcome: no name a caller passes can remove anything outside the folder"
_af=""; zb_record_answer_form_v _af "change"
assert_contains "[LR20] ...and told it is fixed only when every case is" "$_af" "A finding that names an outcome is fixed only when every case of it is: not only the one it quotes."

print_test_section "LR21: the same kind as an earlier finding"
_SAME=$'LCDOTS: open — a name of .. leaves the folder — ACCEPTED IF: the name is checked before the rm\ntype: finding\nseverity: high\ncategory: logic\nintroduced: true\ntrigger: a caller passes .. on a normal run\nfix: change\nsame_as: LCWIPE-1\nquote: core/x.sh | printf done'"$_OUT"
_A1="$_SAME"; _A2=$'LCDOTS-1: confirmed — the name is not checked\nLCWIPE-1: closed — the empty name is now refused'; _A3=""; _lens correctness 2
assert_eq "[LR21] the finding names the earlier one" "LCWIPE-1" \
    "$(_recs correctness '[.records[] | select(.fields.same_as? != null)][0].fields.same_as // "none"')"
_shown="$(_build_shown 2>/dev/null)"
assert_contains "[LR21] build is told the first fix covered the case, not the outcome" "$_shown" \
    "same kind as LCWIPE-1: its fix covered the case, not the outcome"
assert_eq "[LR21] ...the earlier one closed" "closed" "$(_recs correctness '.records[] | select(.id == "LCWIPE-1") | .state')"
assert_contains "[LR21] ...and shown in full too" "$_shown" "- LCWIPE-1 (closed"
_BADSAME="${_SAME//LCDOTS/LCELSE}"; _BADSAME="${_BADSAME//same_as: LCWIPE-1/same_as: LSWORK-1}"
# A real finding LSWORK-1, lens-scope's: the refusal can come only from its being no finding of this lens's.
rm -rf "$A"; mkdir -p "$A"; _ch21="$(zb_test_change_record "$A" core/x.sh)"; _lsw=""
zb_rec_new_v _lsw "$A/lens-scope-output.json" lens-scope finding LSWORK "the change edits a file nothing asked for" \
    "$(jq -cn --arg i "$_ch21" '{type: "finding", severity: "medium", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "nothing outside the issue is changed"}')" > /dev/null
assert_eq "[LR21] (fixture) LSWORK-1 is a real finding, lens-scope's" "LSWORK-1" "$_lsw"
_A1="$_BADSAME"; _A2="${_BADSAME//same_as: LSWORK-1/same_as: }"; _A3=""; _lens correctness
assert_contains "[LR21] same_as naming no finding of the lens's own is asked again, saying so" "$(cat "$_P.2" 2>/dev/null)" \
    "LCELSE names LSWORK-1 on same_as: and it is no finding of yours"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
