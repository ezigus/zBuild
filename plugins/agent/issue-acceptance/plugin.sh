#!/usr/bin/env bash
# plugins/agent/issue-acceptance/plugin.sh — does the finished change do what
# the issue asked?
#
# Kind: agent  Tier: T2. One call judges every open requirement and limit each
# run, in the record reply form; each holds, or is a finding about it that
# names the kind that must change.
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_ISSUE_ACCEPTANCE_LOADED:-}" ]] && return 0
_ZBUILD_ISSUE_ACCEPTANCE_LOADED=1

# shellcheck source=../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]}"
# shellcheck source=../../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-summary.sh"
# #2366: the one writer of a stage's result (contract 3).
# shellcheck source=../../../scripts/lib/stage-result.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-result.sh"
_IA_ROOT="$_ZBUILD_PLUGIN_ROOT"
# shellcheck source=../../../core/event-bus/event-bus.sh
source "$_IA_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../../core/router/route.sh
source "$_IA_ROOT/core/router/route.sh"
# shellcheck source=../../../scripts/lib/trace.sh
source "$_IA_ROOT/scripts/lib/trace.sh"
# shellcheck source=../../../scripts/lib/acceptance-block.sh
source "$_IA_ROOT/scripts/lib/acceptance-block.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/test-paths.sh
source "$_IA_ROOT/scripts/lib/test-paths.sh"
# #2364: earlier work is found by what it contains, never by which stage made it.
# shellcheck source=../../../scripts/lib/earlier-output.sh
source "$_IA_ROOT/scripts/lib/earlier-output.sh"
# shellcheck source=../../../scripts/lib/test-output-sanitize.sh
source "$_IA_ROOT/scripts/lib/test-output-sanitize.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/llm-agent.sh
source "$_IA_ROOT/scripts/lib/llm-agent.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/judge.sh
source "$_IA_ROOT/scripts/lib/judge.sh"
# #2584: the rule on outside assumptions, as design, build and the lenses get it.
# shellcheck source=../../../scripts/lib/outside-assumptions.sh
source "$_IA_ROOT/scripts/lib/outside-assumptions.sh"
# shellcheck source=./lib/records.sh
source "${BASH_SOURCE[0]%/*}/lib/records.sh"
# shellcheck source=./lib/check.sh
source "${BASH_SOURCE[0]%/*}/lib/check.sh"
# shellcheck source=../../../scripts/lib/merge-base.sh
declare -F zbuild_change_files_v >/dev/null 2>&1 || source "$_IA_ROOT/scripts/lib/merge-base.sh"
# shellcheck source=../../../scripts/lib/router-rc-classify.sh
source "$_IA_ROOT/scripts/lib/router-rc-classify.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/persona-resolve.sh
source "$_IA_ROOT/scripts/lib/persona-resolve.sh" 2>/dev/null || true
# shellcheck source=../../../core/plugin-registry/persona.sh
source "$_IA_ROOT/core/plugin-registry/persona.sh" 2>/dev/null || true
_IA_SF=""; zb_stage_file_v _IA_SF; zb_id_prefix_v _IA_PREFIX "$_IA_SF" 2>/dev/null || _IA_PREFIX=IA

_ia_emit() { declare -f eb_emit_event >/dev/null 2>&1 && eb_emit_event "$@" || true; }

# intake writes the literal "GitHub issue #<N>" when the fetch fails (#1804);
# judging a change against that must not read as satisfied.
_ia_issue_is_placeholder() {
    local t="${1-}"
    t="${t//[[:space:]]/}"
    [[ -z "$t" ]] && return 0
    [[ "$t" =~ ^GitHubissue#[0-9]+$ ]]
}

# _ia_prompt <change> <test verdict> — the call's text: what it owns, in the
# record form, and what it judges against. The records are drawn in Records
# alone (ADR-067 §2): this text names none.
_ia_prompt() {
    local _rf="" _trace="" _ans=""; zb_record_form_v _rf
    zb_record_answer_form_v _ans finding
    local _fk="" _fl="" _fd=""; zb_run_fix_kinds_v _fk _fl _fd
    zb_trace_rule_v _trace "a requirement of the issue" "the issue's text"
    local P="${_IA_PREFIX:-IA}" _none=""
    [[ -n "${_IA_NONE:-}" ]] && _none="There are no requirement records: judge
THE CHANGE against the issue's own words, its text under Records. If it does not do what the issue asks,
in full, that is one finding of yours about the issue itself: the unmet block
below with no about: line. With
nothing to raise, answer LOOP_COMPLETE alone.

"
    local _qu="" _qn="" _qq=""; zb_quote_form_v _qu issue-acceptance finding.unmet; zb_quote_form_v _qn issue-acceptance finding.unasked; zb_quote_form_v _qq issue-acceptance finding.question
    cat <<EOF
You are checking whether a finished CHANGE does what an issue asked for.

## What you own
${_none}One judgement for every record marked answer this under Records, by its id:
for a requirement or limit, does THE CHANGE meet it, in full — including what
its tests must catch? A change record holds when it is the change you judged.
Answer only with records, one block each, a blank line after each. Your check
judges each finding of yours by these rules:
${_IA_JUDGED}
Each SPEC of the plan under Records has a tag, which says what was checked:
- tag code: its test failed on the old code and passes now
- tag no-code: nothing checked it mechanically; judge it yourself, and say whether its tests would catch it broken
- tag done: the plan says the code already does this; check the claim: its evidence names a file and the text in it — open the file and read the code around that text

A requirement the change meets, or a limit it keeps, holds: its why says how
the change meets it. Your finding about one it does not meet has the code $P, then 3 or 4
capital letters or digits, a letter first, that say what it is about, with no number:
${P}CODE: open — <what the change does not do> — ACCEPTED IF: <the requirement or limit, in its own words>
type: unmet
about: <the requirement's id>
${_fl}
${_qu}

- unmet — a requirement the change does not meet in full.
- broken-limit — a LIMIT, something the change must not do, that code the
  change adds or changes does: its QUOTE is that code. Its block is the same,
  with type: broken-limit and the limit's id on its about: line.
With no fix: line, the code must change. Otherwise
fix names the kind that must change, by what a record of each holds:
${_fd}

Then answer the reverse question: each part of the change that no requirement
asks for — not the issue's text, not a requirement record, not the plan's SPECs. $_trace
Each is a finding of yours, quoting the code that does it; it is taken out of
the change:
${P}CODE: open — <what the change does, and why no requirement asks for it> — ACCEPTED IF: the change without it
type: unasked
${_qn}
When words of the issue could be read as asking for it, it is not one of these:
ask about them instead.

Words of the issue that could be read two ways are a question, quoting them;
judge the requirement by the reading you assumed, and say which in the finding:
${P}CODE: open — <the requirement's id>: <the question, and the reading you assumed> — ACCEPTED IF: <what the issue should say>
type: question
${_qq}
A question is never a verdict: the requirement is still judged.
A finding raised about one of your records is answered by its id:
${_ans}

${ZB_OUTSIDE_ASSUMPTIONS_RULE:-}
A requirement whose change rests on an outside assumption it does not handle is
unmet: say which assumption in the finding. To see whether one about GitHub
holds — that a label, a branch or a setting exists — check it, read-only, with
zbuild-gh-get <endpoint> [jq-filter] rather than guess it.

A holds needs no quote.
${_rf}

## What you judge against
Under Records: the issue's text — what was asked for, in the requester's own
words, and the standard (a word its Terms section defines means that, and only
that); the requirement records — the issue's requirements
and limits; the plan's parts — what the plan committed to, each SPEC with
what was done about it; and the change records. At the end of this part:
THE CHANGE — the commit the branch started from and the files it changed.
Read each change yourself with git, as it says there.
TEST VERDICT — whether the test suite passed.

Judge every requirement record: decide whether the change meets it
IN FULL, and raise a finding about one not met, by its id. Read the issue's text for what a
requirement means.
Judge against the issue's own words, not the SPECs: a SPEC that narrowed a
requirement does not make the narrowed version enough. A requirement met only
partly — a subset of the cases, a weaker condition, some of the files — is unmet.
A requirement is met only when the behaviour it asks for
runs when the program runs: code that nothing calls, or
a new file nothing uses, does not meet it — say what should call or use it.
A requirement with a test the change puts off ("to be tested later"), or with
behaviour the change makes optional (off by default, or skipped when a value
is missing), is unmet unless the issue asks for it that way.

An issue contains more than requirements — context, rationale, links, history.
Those are not requirements. Judge every requirement the issue states, including
what its tests must catch (for example "putting the old code back turns the test
red"). Check those yourself. For each one, ask: if the
change were broken, would its tests catch it? If they would not, it is unmet.

Some of the plan's SPECs were not run against the old code: those that need work but
no code, the doc changes, and those the plan says are already done. Check them
yourself. For a doc change, read the doc on the branch: no test checks
it. For one already done, open the file its evidence names and check the claim
against the code. If you cannot
tell whether such a requirement is met, it is unmet: say in the finding what
you cannot tell, and in its ACCEPTED IF what would settle it.

A failing test you cannot trace to the change within a few reads: the
requirement it bears on is unmet, the finding naming the test and that you
could not tell whether the change broke it. Do not
work out why a test fails: your answer is lost if your time runs out first.

THE CHANGE:
$1

TEST VERDICT: $2

## What you must not do
- Do not change any file, and do not suggest code.
- Do not guess whether a requirement is met: when you cannot tell, it is unmet, saying what you cannot tell.
- Do not work out why a test fails: a failure you cannot trace to the change is unmet, saying so.
- Answer only, in the form above.
EOF
}

# _ia_write <dir> <outcome> <reason> [body] — the result and the report.
_ia_write() {
    local dir="$1" o="$2" r="$3" b="${4:-}"
    mkdir -p "$dir" 2>/dev/null || true
    stage_result_write "$dir/issue-acceptance-output.json" "$o" "$r" '{}' >/dev/null 2>&1 \
        || _ia_emit "issue_acceptance.result.write_failed" "dir=$dir"
    stage_summary_write "$dir/issue-acceptance-summary.md" "issue-acceptance" "$o" "$r" "${b:-- $r}"
}

# _ia_finish <dir> — the result and report from its open records: fail when a
# requirement or limit is not met or a part of the change is not asked for; a
# question alone is no failure.
_ia_finish() {
    local dir="$1" o n=0 names="" body="" q="" nt=""
    # What the take left out or kept unchecked, said with the verdict (F14).
    [[ -z "${_ZB_REC_TAKE_NOTES:-}" ]] || nt="; notes: ${_ZB_REC_TAKE_NOTES//$'\n'/; }"
    [[ -z "${_IA_CHECK_NOTE:-}" ]] || nt+="; $_IA_CHECK_NOTE"
    o="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'
        [.records[]? | select(rec_isfinding and rec_live)] as $open
        | [$open[] | select(.fields.type != "question")] as $p
        | [($p | length), ([$open[] | select(.fields.type == "question")] | length),
           ([$p[] | (if .fields.type == "unasked" then "\(.id) (a part nothing asks for)" else "\(.fields.about // .id) \(.fields.type)" end)] | join(", ")),
           ([$open[] | "- \(.id) \(.fields.type)\(if (.fields.about // "") != "" then " about \(.fields.about)" else "" end): \(rec_words)"] | join("\n"))]
        | map(tostring | gsub("\u001e"; " ")) | join("\u001e")' "$dir/issue-acceptance-output.json" 2>/dev/null)" || o=""
    if [[ -n "$o" ]]; then
        n="${o%%$'\x1e'*}"; o="${o#*$'\x1e'}"; q="${o%%$'\x1e'*}"; o="${o#*$'\x1e'}"; [[ "$q" == 0 ]] && q=""
        names="${o%%$'\x1e'*}"; body="${o#*$'\x1e'}"
    fi
    if (( n == 0 )); then
        _ia_emit "issue_acceptance.judged" "verdict=pass"
        _ia_write "$dir" pass "judged the change against the issue: every requirement is met$nt" \
            "- every requirement the issue states is met by the change${body:+$'\n'$body}"
        return 0
    fi
    _ia_emit "issue_acceptance.judged" "verdict=fail"
    _ia_write "$dir" fail "judged the change against the issue: $n finding(s) — $names${q:+ ($q question(s) asked)}$nt" "$body"
    return 0
}

# ─── issue_acceptance_run <stage_id> <state_file> ────────────────────────────
# ADR-054 §4: rc is binary; the verdict lives in the result.
issue_acceptance_run() {
    local IFS=$' \t\n'
    local stage_id="${1:-issue-acceptance}" state_file="${2:-}"; : "$stage_id"
    local art="${ZBUILD_ARTIFACT_DIR:-}"
    [[ -n "$art" ]] || { [[ -n "$state_file" ]] && art="$(dirname "$state_file")/artifacts"; }
    [[ -n "$art" ]] || return 1
    mkdir -p "$art" 2>/dev/null || true
    local here="${artifact_dir:-${artifacts_dir:-${art:-}}}"
    # #2364: each piece of earlier work found by what it contains.
    local issue="" diff_f tests_f req_f change="" verdict=""
    issue="$(earlier_issue_text "$here" "${state_dir:-}" 2>/dev/null || true)"
    if _ia_issue_is_placeholder "$issue"; then
        _ia_emit "issue_acceptance.unreadable_issue" "stage=$stage_id"
        _ia_write "$art" fail "the issue text is absent or a placeholder — the change was not judged against anything"
        return 0
    fi
    diff_f="$(earlier_change_patch "$here" "${state_dir:-}" 2>/dev/null || true)"
    tests_f="$(earlier_test_run "$here" "${state_dir:-}" 2>/dev/null || true)"
    # The requirement records, found by what they hold (the issue's words, the
    # plan and the requirements are in Records, ADR-067 §2).
    local ir_f=""; earlier_requirements_pair_v req_f ir_f "$here" "${state_dir:-}" 2>/dev/null; : "$ir_f"   # the issue's: Records draws it
    local root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
    # #2482, #2507 (ADR-067 §7): the whole branch's change, as the judge reads it with git.
    local _fp=""; zbuild_change_files_v change _fp "$diff_f" "$root"
    [[ -n "$tests_f" && -f "$tests_f" ]] && verdict="$(jq -r '.outcome // empty' "$tests_f" 2>/dev/null || true)"
    # #2679 R1: every open requirement and limit, as intake's records, with the
    # stage's own open findings and every answer to them.
    local rec="$art/issue-acceptance-output.json" reqs="" lims="" msg=""
    if [[ -n "$req_f" && -s "$req_f" ]]; then
        reqs="$(jq -r "$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq_listed) | .id] | join(" ")' "$req_f" 2>/dev/null)"
        lims="$(jq -r "$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq_open and .fields.limit == true) | .id] | join(" ")' "$req_f" 2>/dev/null)"
    fi
    # With none left, the change is still judged, against the issue's own words
    # (decided with the user 2026-12-09): nothing passes unjudged. What it is
    # shown, may answer and owes is the one router's (zb_stage_msg_v: its own
    # findings, those meant for it, the requirements it sees), with every open
    # requirement and limit besides: it judges each, each run. Records
    # draws them (ADR-067 §2); its check is shown the files read.
    local -a files=()
    zb_stage_msg_v msg files "" "" "$rec" "$reqs $lims" \
        || { _ia_write "$art" broken "the records shown could not be read: ${_ZB_ABOUT_WHY:-$req_f}"; return 1; }
    local tier="T2"
    declare -f resolve_tier >/dev/null 2>&1 \
        && tier="$(resolve_tier issue-acceptance "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null || printf 'T2')"
    local framed
    # #2458: it judges, so it composes fresh — no notes, no rule to confirm earlier work.
    local _IA_NONE=""; [[ -n "$reqs$lims" ]] || _IA_NONE=1
    # It answers what its message owes and every open requirement and limit,
    # each run: drawn in full though its status on it stands (ADR-067 §2 §4).
    local _owed=""; zb_msg_owed_v _owed "$msg"
    if ! framed="$(stage_prompt_compose_parts --fresh --answers "$reqs $lims $_owed" "$(_ia_prompt "$change" "${verdict:-unknown}")")"; then
        _ia_write "$art" misconfigured "the prompt could not be composed from the engine's blocks; the change was not judged"
        return 1
    fi
    # ADR-067 §5, ADR-067 §5: the reply in the record form, through the one
    # take: an answer that cannot be used is asked again once; a failed call is not.
    local rc=0
    # What a finding the reply names no record for is about (audit D5/F22,
    # never none): the issue's texts, and each changed file's change records.
    local _IA_ART="$art"
    _IA_REC="$rec" _IA_REQS="$reqs" _IA_LIMS="$lims" _IA_ISSUE="$issue" _IA_REPO="$root"; zb_quote_where issue="$issue" repo="$root"
    # A finding another stage answered not-required is moved only by its check (ADR-068 §4):
    # neither the main call's status nor the mechanical close touches one.
    local _IA_NR=""
    _ia_nr_ids_v _IA_NR "$rec" "${files[@]}" \
        || { _ia_write "$art" broken "the records could not be read: ${_ZB_REC_ERR:-the records view failed} — the change was not judged"; return 1; }
    local _h=""; zb_stage_hold_v _h issue-acceptance main || { _ia_write "$art" misconfigured "this stage's file names no hold for its call; the change was not judged"; return 1; }   # the hold its stage file names (ADR-054 §1)
    zb_rec_call_take "$rec" "$msg" "{\"by\":\"issue-acceptance\",\"prefix\":\"${_IA_PREFIX:-IA}\",\"creates\":[\"finding\"]}" \
        "$_h" "$framed" "$tier" > /dev/null 2>&1 || rc=$?
    case "$rc" in
        0) ;;
        4)  local _v="" _reason="" _disp="broken"
            declare -f _llm_router_classify >/dev/null 2>&1 && _llm_router_classify "$_ZB_REC_TAKE_ASK_RC" _v _reason 2>/dev/null
            declare -f router_reason_disposition >/dev/null 2>&1 \
                && _disp="$(router_reason_disposition "${_reason:-router_rc_nonzero}")"
            _ia_write "$art" "$_disp" "the model call failed (${_reason:-rc=$_ZB_REC_TAKE_ASK_RC}) — the change was not judged"
            return 1 ;;
        # ADR-021 §4: the stage ran but its answer cannot be used — retry.
        2)  _ia_write "$art" unusable "the answer could not be used, even when asked again: ${_ZB_REC_TAKE_WHY#unusable: } — the change was not judged"
            return 0 ;;
        *)  _ia_write "$art" broken "the records could not be written: ${_ZB_REC_TAKE_WHY:-the records write failed}"
            return 1 ;;
    esac
    local _rm=""
    if ! _rm="$(_ia_records_close "$rec" "$req_f" "${_ZB_REC_HOLD_X[0]:-}" "$_IA_NR" 2>&1)"; then
        _ia_write "$art" broken "the records could not be written: ${_rm:-the records write failed}"
        return 1
    fi
    # A finding kept unchecked, or answered not-required, is judged by the check call (ADR-069 §7, ADR-068 §4).
    _ia_check "$rec" "$tier" "$change" "$_IA_NR" "${files[@]}"
    # A check call that did not land ends the stage as every stage's does (ADR-068 §6).
    if [[ -n "$_IA_CHECK_DISP" ]]; then
        _ia_write "$art" "$_IA_CHECK_DISP" "the check of its findings could not be used (${_ZB_REC_TAKE_WHY:-$_IA_CHECK_DISP}) — the change was not judged"
        [[ "$_IA_CHECK_DISP" == unusable ]]; return
    fi
    _ia_finish "$art"
}

issue_acceptance_cleanup() { return 0; }
