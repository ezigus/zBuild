#!/usr/bin/env bash
# plugins/tool/pr-open/lib/body.sh — the PR description: what the PR is for
# (#2368, ADR-040). Sourced library: no set -euo pipefail.
#
# The body names the issue, the goal, each work item, the files changed and the
# test result. A finding that sent the change back was fixed before the PR; the
# review findings that did not — low ones, and ones already there before the
# change — are listed, each with its lens (#2433).

# Text from the design is LLM-authored and lands in a GitHub PR body: strip ANSI,
# flatten control chars, and escape \ [ ] < > — the characters that inject
# (a link, raw HTML). Backticks, _ and * are left alone: they are prose.
_PR_OPEN_FINDING_JQ_DEFS='
    def esc: tostring
        | gsub("\\e\\[[0-9;?]*[A-Za-z~]"; "")
        | gsub("\\p{Cntrl}"; " ")
        | gsub("(?<c>[\\\\\\[\\]<>])"; "\\" + .c);
'

# _pr_open_review_findings <lens-result>... — one line per finding in the lens
# results, escaped like plan text.
# shellcheck source=../../../../scripts/lib/record-jq.sh
declare -p ZB_REC_JQ >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-jq.sh"
_pr_open_review_findings() {
    local f
    for f in "$@"; do
        [[ -s "$f" ]] || continue
        # #2679: a lens's open findings and suspicions, from its records.
        jq "${ZB_REC_RULES_ARGS[@]}" -r "${_PR_OPEN_FINDING_JQ_DEFS}$ZB_REC_JQ"'((.by // "") | ltrimstr("review-lens-")) as $n
            | .records[]? | select(.kind == "finding" and (.fields.type | IN("finding", "suspicion")) and (.state == "open" or .state == "confirmed"))
            | "- \($n | esc) lens, \(.fields.severity | esc)\(if .fields.type == "suspicion" then ", suspected" else "" end)\(if .fields.introduced == false then ", already there before the change" else "" end): \(rec_words | esc) (\((.fields.quote // "") | split(" | ")[0] | esc))"' \
            "$f" 2>/dev/null || true
    done
}

# The questions the run could not settle (#2508, #2571, ADR-040, ADR-069
# §12): design's, read from the design, and every other stage's, from its
# result's data.unclear — each found among the earlier outputs by what it
# contains (#2364): one list of them, each read by the shell (ADR-065). A result
# is read by the rule the run-status comment reads it (zb_unclear_result_ok):
# a stage result of this run, of bounded size (#2571 review).
# shellcheck source=../../../../scripts/lib/unclear.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../../scripts/lib/unclear.sh"
# _pr_open_questions — the questions section, or nothing.
_pr_open_questions() {
    local d="" f t start="${state_dir:+$state_dir/runtime/run-start}"
    local -a all=() res=()
    declare -F _eo_candidates_v >/dev/null 2>&1 || return 0
    _eo_candidates_v all "${artifact_dir:-${artifacts_dir:-}}" "${state_dir:-}"
    for f in ${all[@]+"${all[@]}"}; do
        [[ -n "$f" && -s "$f" ]] || continue
        if [[ "$f" == *.json ]]; then zb_unclear_result_ok "$f" "$start" && res+=("$f"); continue; fi
        # The design: the first output with an ```acceptance block, as
        # earlier_acceptance_contract finds it.
        if [[ -n "$d" ]] || ! _zb_unclear_read_v t "$f"; then continue; fi
        [[ "$t" == '```acceptance'* || "$t" == *$'\n''```acceptance'* ]] && d="$f"
    done
    zb_unclear_markdown "$d" ${res[@]+"${res[@]}"}
}

# _pr_open_compose_body <issue> <plan_json> <test_outcome> <files_changed>
#   [unsettled_block] [forced_draft] [review_findings] [questions]
# #1799: when the run did not settle, its warning block comes first, right after
# the separator, and a forced draft carries zBuild's hidden marker at the end
# (lib/unsettled.sh). <files_changed> is one path per line.
_pr_open_compose_body() {
    local issue_num="$1" plan_json="$2" test_outcome="$3" files="$4"
    local unsettled="${5:-}" forced="${6:-false}" review="${7:-}" questions="${8:-}" others=""
    local goal="" items="" changed="" lead="---" tail="" f n=0
    # #2678: the plan is design's records — its title the goal, its steps the
    # work items, read by the one design reader.
    declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"
    zb_reader_load design-part 2>/dev/null
    if [[ -n "$plan_json" && -f "$plan_json" ]] && zb_design_load "$plan_json" 2>/dev/null; then
        # One jq: the goal on the first line (esc keeps it one line), the items
        # after. The steps go in one --arg, split on a unit separator: a step
        # that starts with a dash is never read as one of jq's options.
        local _st="" _s
        for _s in ${_ZBD_STEP_TEXT[@]+"${_ZBD_STEP_TEXT[@]}"}; do _st+="${_s//$'\x1f'/ }"$'\x1f'; done
        items="$(jq -rn "${_PR_OPEN_FINDING_JQ_DEFS}"'($t | esc), ($s | split("\u001f")[:-1][] | "- " + esc)' \
            --arg t "${_ZBD_TITLE:-}" --arg s "$_st" 2>/dev/null || true)"
        goal="${items%%$'\n'*}"; [[ "$items" == *$'\n'* ]] && items="${items#*$'\n'}" || items=""
    fi
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        n=$((n + 1))
        (( n <= 30 )) && changed+="- ${f}"$'\n'
    done <<< "$files"
    (( n > 30 )) && changed+="- … ($n files in all)"$'\n'
    [[ -n "$unsettled" ]] && lead+=$'\n'"${unsettled}"$'\n'
    [[ "$forced" == "true" ]] && tail=$'\n'"$(_pr_open_forced_draft_marker)"
    [[ -n "$review" ]] && others="**Other review findings** (none of them sends the change back):"$'\n'"${review}"$'\n\n'
    [[ -n "$questions" ]] && others="${questions}"$'\n'"${others}"
    printf '%s\n\n%s\n**What this PR is for:** %s\n\n**Work items:**\n%s\n\n**Files changed:**\n%s\n**Tests:** %s\n\n%s%s%s' \
        "${issue_num:+Closes #${issue_num}}" "$lead" "${goal:-N/A}" \
        "${items:-- (none recorded)}" "${changed:-- (none)$'\n'}" "${test_outcome:-N/A}" \
        "$others" "Generated by zBuild automation." "$tail"
}
