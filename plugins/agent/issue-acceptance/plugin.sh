#!/usr/bin/env bash
# plugins/agent/issue-acceptance/plugin.sh — does the finished change do what
# the ISSUE asked? (#1849, ADR-040 §5, ADR-054, ADR-055)
#
# Kind: agent  Tier: T2  convergence: gate (its standard is the issue, which the
# judged parties cannot re-author). Its judgements are records (#2679 R1,
# ADR-077): one call judges every open requirement and limit each run, in the
# record reply form, through the call take every stage uses; each holds, or is
# a finding of its own about it. Its findings name the kinds that must change
# and go to the stages that create them, who answer them.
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
# shellcheck source=../../../scripts/lib/merge-base.sh
declare -F zbuild_change_files_v >/dev/null 2>&1 || source "$_IA_ROOT/scripts/lib/merge-base.sh"
# shellcheck source=../../../scripts/lib/router-rc-classify.sh
source "$_IA_ROOT/scripts/lib/router-rc-classify.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/persona-resolve.sh
source "$_IA_ROOT/scripts/lib/persona-resolve.sh" 2>/dev/null || true
# shellcheck source=../../../core/plugin-registry/persona.sh
source "$_IA_ROOT/core/plugin-registry/persona.sh" 2>/dev/null || true
# shellcheck source=../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "$_IA_ROOT/scripts/lib/record-render.sh"
zb_id_prefix_v _IA_PREFIX "${BASH_SOURCE[0]%/*}/manifest.yaml" 2>/dev/null || _IA_PREFIX=IA

_ia_emit() { declare -f eb_emit_event >/dev/null 2>&1 && eb_emit_event "$@" || true; }

# intake writes the literal "GitHub issue #<N>" when the fetch fails (#1804);
# judging a change against that must not read as satisfied.
_ia_issue_is_placeholder() {
    local t="${1-}"
    t="${t//[[:space:]]/}"
    [[ -z "$t" ]] && return 0
    [[ "$t" =~ ^GitHubissue#[0-9]+$ ]]
}

# _ia_prompt <issue> <records> <specs> <change> <test verdict> <terms> — the
# call's text: what it owns, in the record form, and what it judges against.
_ia_prompt() {
    local _rf="" _trace="" _ans=""; zb_record_form_v _rf
    zb_record_answer_form_v _ans finding
    zb_trace_rule_v _trace "a requirement of the issue" "the issue"
    local P="${_IA_PREFIX:-IA}" _none=""
    [[ -n "${_IA_NONE:-}" ]] && _none="No requirement was drawn from the issue, so ISSUE REQUIREMENTS is empty: judge
THE CHANGE against the ISSUE's own words. If it does not do what the issue asks,
in full, that is one finding of yours about the issue itself: the unmet block
below with no kinds: line. A question then has no kinds: line either. With
nothing to raise, answer LOOP_COMPLETE alone.

"
    cat <<EOF
You are checking whether a finished CHANGE does what an ISSUE asked for.

## What you own
${_none}One judgement for every requirement and limit in ISSUE REQUIREMENTS, by its id:
does THE CHANGE meet it, in full — including what its tests must catch? Answer
only with records, one block each, a blank line after each.

A requirement the change meets, or a limit it keeps, gets its status:
<the requirement's id>: holds — <why the change meets it>

One it does not meet is a finding of yours about it, its code $P, then 3 or 4
capital letters or digits that say what it is about, with no number:
${P}CODE: open — <what the change does not do> — ACCEPTED IF: <the requirement or limit, in its own words>
type: unmet
kinds: <what must change: change, design-part or test> <the requirement's id> — <what it must do>
quote: <file> | <the line that shows it>

- unmet — a requirement the change does not meet in full.
- broken-limit — a LIMIT, something the change must not do, that code the
  change adds or changes does: its QUOTE is that code. Its block is the same,
  with type: broken-limit and the limit's id on its kinds: line.
kinds names what must change — change (the code), test (its tests) or
design-part (the design misses the requirement or gets it wrong) — then the
requirement's id, and what that kind must do: one kinds: line for each kind.

Then answer the reverse question: each part of the change that no requirement
asks for — not the ISSUE, not ISSUE REQUIREMENTS, not REQUIREMENTS. $_trace
Each is a finding of yours, quoting the code that does it; it is taken out of
the change:
${P}CODE: open — <what the change does, and why no requirement asks for it> — ACCEPTED IF: the change without it
type: unasked
quote: <file> | <one line of the code that does it>
When words of the ISSUE could be read as asking for it, it is not one of these:
ask about them instead.

Words of the ISSUE that could be read two ways are a question, quoting them;
judge the requirement by the reading you assumed, and say which in the finding:
${P}CODE: open — <the question, and the reading you assumed> — ACCEPTED IF: <what the issue should say>
type: question
kinds: issue-text <the requirement's id> — <what the issue should say>
quote: <the issue's words, as they are>
A question is never a verdict: the requirement still gets its holds or its finding.

A finding another stage raised about one of your records is answered by its id:
${_ans}

${ZB_OUTSIDE_ASSUMPTIONS_RULE:-}
A requirement whose change rests on an outside assumption it does not handle is
unmet: say which assumption in the finding. To see whether one about GitHub
holds — that a label, a branch or a setting exists — check it, read-only, with
zbuild-gh-get <endpoint> [jq-filter] rather than guess it.

A QUOTE is <file> | <one line from it, at least three words>, copied as it is,
with no quote marks around it: it is checked, and a finding whose quote is not
in that file cannot be checked. A holds needs no quote.
${_rf}

## What you judge against
Five things, shown at the end of this part:

ISSUE — what was asked for, in the requester's own words. This is the standard.
ISSUE REQUIREMENTS — the issue's requirements and limits, as intake's records.
REQUIREMENTS — what the design committed to, each with what was done about it.
THE CHANGE — the commit the branch started from and the files it changed.
Read each change yourself with git, as it says there.
TEST VERDICT — whether the test suite passed.

Judge every requirement in ISSUE REQUIREMENTS: decide whether the change meets it
IN FULL, and raise a finding about one not met, by its id. Read the ISSUE for what a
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
red"). The pipeline does not check those for you. For each one, ask: if the
change were broken, would its tests catch it? If they would not, it is unmet.

Some REQUIREMENTS were not run against the old code: those that need work but
no code, the doc changes, and those design says are already done. Nothing but
you checks them. For a doc change, read the doc on the branch: no test checks
it. For one already done, open the file its evidence names and check the claim
against the code. If you cannot
tell whether such a requirement is met, it is unmet: say in the finding what
you cannot tell, and in its ACCEPTED IF what would settle it.

A failing test you cannot trace to the change within a few reads: the
requirement it bears on is unmet, the finding naming the test and that you
could not tell whether the change broke it. Do not
work out why a test fails: that is the build's job, and your answer is lost if
your time runs out first.

ISSUE:
$1

ISSUE REQUIREMENTS:
$2

REQUIREMENTS:
${3:-<none>}
${6:+
TERMS — what the issue says each of these words means, and only this:
$6
}
THE CHANGE:
$4

TEST VERDICT: $5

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
    stage_result_write "$dir/issue-acceptance-result.json" "$o" "$r" '{"findings":[]}' >/dev/null 2>&1 \
        || _ia_emit "issue_acceptance.result.write_failed" "dir=$dir"
    stage_summary_write "$dir/issue-acceptance-summary.md" "issue-acceptance" "$o" "$r" "${b:-- $r}"
}

# _ia_finish <dir> — the result and report from its open records: fail when a
# requirement or limit is not met or a part of the change is not asked for; a
# question alone is no failure.
_ia_finish() {
    local dir="$1" o n=0 names="" body="" q=""
    o="$(jq -r "$ZB_REC_JQ"'
        [.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed"))] as $open
        | [$open[] | select(.fields.type != "question")] as $p
        | [($p | length), ([$open[] | select(.fields.type == "question")] | length),
           ([$p[] | (if .fields.type == "unasked" then "\(.id) (a part nothing asks for)" else "\([(.fields.kinds // [])[]?.about[]?][0] // .id) \(.fields.type)" end)] | join(", ")),
           ([$open[] | "- \(.id) \(.fields.type)\(if [(.fields.kinds // [])[]?.about[]?] | length > 0 then " about \([(.fields.kinds // [])[]?.about[]?] | join(", "))" else "" end): \(rec_words)"] | join("\n"))]
        | map(tostring | gsub("\u001e"; " ")) | join("\u001e")' "$dir/issue-acceptance-records.json" 2>/dev/null)" || o=""
    if [[ -n "$o" ]]; then
        n="${o%%$'\x1e'*}"; o="${o#*$'\x1e'}"; q="${o%%$'\x1e'*}"; o="${o#*$'\x1e'}"; [[ "$q" == 0 ]] && q=""
        names="${o%%$'\x1e'*}"; body="${o#*$'\x1e'}"
    fi
    if (( n == 0 )); then
        _ia_emit "issue_acceptance.judged" "verdict=pass"
        _ia_write "$dir" pass "judged the change against the issue: every requirement is met" \
            "- every requirement the issue states is met by the change${body:+$'\n'$body}"
        return 0
    fi
    _ia_emit "issue_acceptance.judged" "verdict=fail"
    _ia_write "$dir" fail "judged the change against the issue: $n finding(s) — $names${q:+ ($q question(s) asked)}" "$body"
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
    local issue="" ir_f design_f diff_f tests_f req_f acc="" change="" verdict="" terms=""
    ir_f="$(earlier_issue_file "$here" "${state_dir:-}" 2>/dev/null || true)"
    [[ -n "$ir_f" ]] && issue="$(earlier_issue_text_in "$ir_f" || true)"
    if _ia_issue_is_placeholder "$issue"; then
        _ia_emit "issue_acceptance.unreadable_issue" "stage=$stage_id"
        _ia_write "$art" fail "the issue text is absent or a placeholder — the change was not judged against anything"
        return 0
    fi
    design_f="$(earlier_acceptance_contract "$here" "${state_dir:-}" 2>/dev/null || true)"
    diff_f="$(earlier_change_patch "$here" "${state_dir:-}" 2>/dev/null || true)"
    tests_f="$(earlier_test_run "$here" "${state_dir:-}" 2>/dev/null || true)"
    req_f="$(earlier_requirements "$here" "${state_dir:-}" 2>/dev/null || true)"
    local root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
    # #2304 (ADR-069 §7): design's SPECs in plain words, by status.
    [[ -n "$design_f" && -f "$design_f" ]] && declare -F acceptance_requirements_for_judge >/dev/null 2>&1 \
        && acc="$(acceptance_requirements_for_judge "$design_f" "$root" 2>/dev/null || true)"
    declare -F _zbuild_sanitize_for_llm >/dev/null 2>&1 && [[ -n "$acc" ]] \
        && acc="$(printf '%s\n' "$acc" | _zbuild_sanitize_for_llm)"
    # #2482, #2507 (ADR-072 §7): the whole branch's change, as the judge reads it with git.
    local _fp=""; zbuild_change_files_v change _fp "$diff_f" "$root"
    [[ -n "$tests_f" && -f "$tests_f" ]] && verdict="$(jq -r '.outcome // empty' "$tests_f" 2>/dev/null || true)"
    declare -F acceptance_terms_v >/dev/null 2>&1 && acceptance_terms_v terms "$ir_f"
    # #2679 R1: every open requirement and limit, as intake's records, with the
    # stage's own open findings and every answer to them.
    local rec="$art/issue-acceptance-records.json" reqs="" lims="" own="" msg="" shown=""
    if [[ -n "$req_f" && -s "$req_f" ]]; then
        reqs="$(jq -r "$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq_listed) | .id] | join(" ")' "$req_f" 2>/dev/null)"
        lims="$(jq -r "$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq_open and .fields.limit == true) | .id] | join(" ")' "$req_f" 2>/dev/null)"
    fi
    # With none left, the change is still judged, against the issue's own words
    # (decided with the user 2026-12-09): nothing passes unjudged.
    local -a files=("$req_f")
    if [[ -s "$rec" ]]; then
        own="$(jq -r '[.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed")) | .id] | join(" ")' "$rec" 2>/dev/null)"
        files+=("$rec")
    fi
    # ADR-068 §6: the findings other stages raise about its records, each owed an answer.
    local routed="" owed=""
    zb_stage_routed_v routed files "$art" issue-acceptance "finding" "${_IA_PREFIX:-IA}" owed || routed=""
    msg="$(zb_rec_message engine issue-acceptance "${own:+$own }$reqs${lims:+ $lims}${routed:+ $routed}" "$owed" "${files[@]}" 2>/dev/null)" \
        && shown="$(zb_rec_render_prompt "$msg" "${files[@]}" 2>/dev/null)" \
        || { _ia_write "$art" broken "issue-acceptance could not read intake's requirement records ($req_f)"; return 1; }
    local tier="T2"
    declare -f resolve_tier >/dev/null 2>&1 \
        && tier="$(resolve_tier issue-acceptance "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null || printf 'T2')"
    local framed
    # #2458: it judges, so it composes fresh — no notes, no rule to confirm earlier work.
    local _IA_NONE=""; [[ -n "$reqs$lims" ]] || _IA_NONE=1
    if ! framed="$(stage_prompt_compose_parts --fresh "$(_ia_prompt "$issue" "$shown" "$acc" "$change" "${verdict:-unknown}" "$terms")")"; then
        _ia_write "$art" misconfigured "the prompt could not be composed — the engine's blocks are missing; the change was not judged"
        return 1
    fi
    # ADR-060 §6, ADR-077 §8: the reply in the record form, through the one
    # take: an answer that cannot be used is asked again once; a failed call is not.
    local rc=0
    # What a finding the reply names no record for is about (audit D5/F22,
    # never none): the issue's texts, and each changed file's change records.
    local _IA_ABOUT='{}'; zb_stage_about_map_v _IA_ABOUT "$art"
    _IA_REC="$rec" _IA_REQS="$reqs" _IA_LIMS="$lims" _IA_ROUTED="$routed" _IA_ISSUE="$issue" _IA_REPO="$root"
    zb_rec_call_take "$rec" "$msg" "{\"by\":\"issue-acceptance\",\"prefix\":\"${_IA_PREFIX:-IA}\",\"creates\":[\"finding\"],\"fills_about\":true}" \
        _ia_hold "$framed" "$tier" > /dev/null 2>&1 || rc=$?
    case "$rc" in
        0) ;;
        4)  local _v="" _reason="" _disp="broken"
            declare -f _llm_router_classify >/dev/null 2>&1 && _llm_router_classify "$_ZB_REC_TAKE_ASK_RC" _v _reason 2>/dev/null
            declare -f router_reason_disposition >/dev/null 2>&1 \
                && _disp="$(router_reason_disposition "${_reason:-router_rc_nonzero}")"
            _ia_write "$art" "$_disp" "the model call failed (${_reason:-rc=$_ZB_REC_TAKE_ASK_RC}) — the change was not judged"
            return 1 ;;
        # ADR-054 §6a: the stage ran but its answer cannot be used — retry.
        2)  _ia_write "$art" unusable "the answer could not be used, even when asked again: ${_ZB_REC_TAKE_WHY#unusable: } — the change was not judged"
            return 0 ;;
        *)  _ia_write "$art" broken "issue-acceptance could not write its records: ${_ZB_REC_TAKE_WHY:-the records write failed}"
            return 1 ;;
    esac
    local _rm=""
    if ! _rm="$(_ia_records_close "$rec" "$req_f" "${_ZB_REC_HOLD_X[0]:-}" 2>&1)"; then
        _ia_write "$art" broken "issue-acceptance could not write its records: ${_rm:-the records write failed}"
        return 1
    fi
    _ia_finish "$art"
}

issue_acceptance_cleanup() { return 0; }
