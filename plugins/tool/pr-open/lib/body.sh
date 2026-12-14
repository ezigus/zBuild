#!/usr/bin/env bash
# plugins/tool/pr-open/lib/body.sh — the PR description: what the PR is for
# (#2368, ADR-040). Sourced library: no set -euo pipefail.
#
# The body names the issue, the goal, each work item, the files changed and the
# test result. A finding that sent the change back was fixed before the PR; the
# review findings that did not — low ones, and ones already there before the
# change — are listed, each with its lens (#2433), the notes grouped by the
# reason each carries (audit D6).

# Text from the design is LLM-authored and lands in a GitHub PR body and
# comments: strip ANSI, flatten control chars, escape \ [ ] < > — the characters
# that inject (a link, raw HTML) — and stop mentions, issue links and bare links.
# Backticks, _ and * are left alone: they are prose.
_PR_OPEN_FINDING_JQ_DEFS='
    def esc: tostring
        | gsub("\\e\\[[0-9;?]*[A-Za-z~]"; "")
        | gsub("\\p{Cntrl}"; " ")
        | gsub("(?<c>[\\\\\\[\\]<>])"; "\\" + .c)
        # As md-text.sh stops them: an @ mentions no one, a # or GH- before a
        # digit links no issue, :// makes no link (a zero-width space after each).
        | gsub("@"; "@\u200b") | gsub("(?<h>#|[Gg][Hh]-)(?<d>[0-9])"; .h + "\u200b" + .d) | gsub("://"; ":\u200b//");
'

# _pr_open_review_findings <lens-records>... — one line per finding in the
# lenses' records, escaped like plan text: the findings first, then the notes
# under one heading per reason (audit D6), in one jq.
# shellcheck source=../../../../scripts/lib/secret-patterns.sh
declare -F zbuild_mask_secrets_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/secret-patterns.sh"
# shellcheck source=../../../../scripts/lib/record-jq.sh
declare -p ZB_REC_JQ >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-jq.sh"
_pr_open_review_findings() {
    local f; local -a fs=()
    for f in "$@"; do [[ -s "$f" ]] && fs+=("$f"); done
    (( ${#fs[@]} )) || return 0
    # #2679: a lens's open findings, notes (audit C1) and suspicions, from its records.
    jq "${ZB_REC_RULES_ARGS[@]}" -rn "${_PR_OPEN_FINDING_JQ_DEFS}$ZB_REC_JQ"'[inputs | ((.by // "") | ltrimstr("lens-")) as $n
        | .records[]? | select(rec_isfinding and (.fields.type | IN("finding", "note", "suspicion")) and rec_live)
        | {r: (if .fields.type != "note" then "" else .fields.reason // (if .fields.introduced == false then "already there before this change" else "" end) end),
           l: "- \($n | esc) lens, \(.fields.severity | esc)\(if .fields.type == "suspicion" then ", suspected" else "" end): \(rec_words | esc) (\((.fields.quote // "") | split(" | ")[0] | esc))"}]
        | ["", "not checked", "already there before this change", "below the bar", "no bar set"] as $k
        | . as $all | ($k + ([$all[].r] | unique - $k))[] as $r | [$all[] | select(.r == $r) | .l]
        | select(length > 0) | (if $r == "" then empty else (($r[:1] | ascii_upcase) + $r[1:] + ":" | esc) end), .[]' \
        "${fs[@]}" 2>/dev/null || true
}

# _pr_open_person_comment <pr_url> <issue> <review_lines> <questions> — what
# the run left for a person (audit C1, decided with the user 2026-12-12): the
# review notes no stage of the run fixes (problems not held against the change,
# such as ones already there before it) and the questions, as a comment on the
# PR and on the issue. Nothing left: no comment. A refused comment is warned and
# named in _PR_OPEN_COMMENTS_REFUSED for the stage's result, never the stage's
# failure: the PR body holds the same.
_pr_open_person_comment() {
    local url="$1" issue="$2" lines="$3" qs="$4" body
    _PR_OPEN_COMMENTS_REFUSED=""
    [[ -n "$lines" || -n "$qs" ]] || return 0
    body="**For a person to assess:** the review findings this run left open, and its questions. Some were already broken before the PR ran."
    [[ -n "$lines" ]] && body+=$'\n\n'"$lines"
    [[ -n "$qs" ]] && body+=$'\n\n'"$qs"
    # A secret a lens repeats never leaves the machine (secret-patterns.sh).
    zbuild_mask_secrets_v body "$body"; body="${body//<secret>/\\<secret\\>}"
    if [[ -n "$url" ]] && ! gh pr comment "$url" --body "$body" >/dev/null 2>&1; then
        warn "pr_open: the comment on $url was refused"; _PR_OPEN_COMMENTS_REFUSED+="${_PR_OPEN_COMMENTS_REFUSED:+, }$url"
    fi
    if [[ "$issue" =~ ^[1-9][0-9]*$ ]] && ! gh issue comment "$issue" --body "$body" >/dev/null 2>&1; then
        warn "pr_open: the comment on issue #$issue was refused"; _PR_OPEN_COMMENTS_REFUSED+="${_PR_OPEN_COMMENTS_REFUSED:+, }issue #$issue"
    fi
    return 0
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
