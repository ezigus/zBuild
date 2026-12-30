#!/usr/bin/env bash
# tests/lib/lens-answer-fixture.sh — a lens's answer as the records it gives
# (zb_test_lens_lines) and its check call's answer (zb_test_lens_check_answer):
# a part of tests/lib/test-helpers-repos.sh, which sources it (split to keep
# each file under 500 lines, ADR-065). Not sourced on its own.

# zb_test_lens_lines <answer> [prompt] — a lens answer written as the JSON object
# the lens used to give, as the records it gives now (#2679): each finding a
# record of type finding (severity, category, introduced — true unless it says
# false —, trigger, its kind to fix from its fix word, quote), each suspicion one of type
# suspicion; under the lens's prefix, read from [prompt] (its "<P>CODE: open —"
# line); one with nothing, LOOP_COMPLETE. An answer that is not a JSON object is printed as it is, so a test of a
# bad answer stays one.
zb_test_lens_lines() {
    local _j="${1:-}" _px="LC"
    jq -e 'type == "object"' <<< "$_j" >/dev/null 2>&1 || { printf '%s' "$_j"; return 0; }
    [[ "${2:-}" =~ ([A-Z]{2})CODE:\ open\ — ]] && _px="${BASH_REMATCH[1]}"
    # Nothing found: holds on each record it sees (#2737), else the word for none.
    if jq -e '((.findings // []) + (.unclear // []) + (.unclear_answers // [])) | length == 0' <<< "$_j" >/dev/null 2>&1; then
        local _seen; _seen="$(zb_test_seen_holds "${2:-}" "$_px")"
        if [[ -n "$_seen" ]]; then printf '%s\n' "$_seen"; else printf 'LOOP_COMPLETE\n'; fi
        return 0
    fi
    jq -r --arg px "$_px" 'def q: (if (.file // "") != "" then "\(.file) | " else "" end) + ((.quote // "") | tostring | gsub("\n"; "\n| "));
        def fixkind: {"code": "change", "test": "test", "design": "design-part", "issue": "issue-text"}[. // "code"] // .;
        def acc: if (.accepted_if // "") != "" then " — ACCEPTED IF: \(.accepted_if)" else "" end;
        ((.findings // []) | to_entries[] | .key as $i | .value | if type == "object" then
            "\($px)F\(1000 + $i | tostring | .[1:]): open — \(.message // "")\((.also_at // []) | map(" — also at: " + .) | join(""))\(acc)",
            "type: finding",
            (if .severity then "severity: \(.severity)" else empty end),
            (if .category then "category: \(.category)" else empty end),
            "introduced: \(if .introduced == false then "false" else "true" end)",
            (if .trigger then "trigger: \(.trigger)" else empty end),
            "fix: \(.fix | fixkind)",
            "outcome: \(.outcome // "no case of it happens: \(.message // "")")",
            (if (.quote // "") != "" or (.file // "") != "" then "quote: \(q)" else empty end),
            ""
          else "\($px)F\(1000 + $i | tostring | .[1:]): open — \(.)", "type: finding", "" end),
        ((.unclear // []) | to_entries[] | .key as $i | .value | if type == "object" then
            "\($px)S\(1000 + $i | tostring | .[1:]): open — \(.suspicion // "")\(if (.accepted_if // "") != "" then acc else " — ACCEPTED IF: it is shown not to happen" end)",
            "type: suspicion",
            "severity: \(.severity // "medium")",
            "introduced: true",
            "trigger: \(.suspicion // "")",
            "fix: \(.fix | fixkind)",
            "outcome: \(.outcome // "no case of it happens: \(.suspicion // "")")",
            (if .confirm_by then "confirm_by: \(.confirm_by)" else empty end),
            (if (.quote // "") != "" or (.file // "") != "" then "quote: \(q)" else empty end),
            ""
          else tostring end),
        ((.unclear_answers // [])[] | tostring)' <<< "$_j"
}

# zb_test_lens_check_answer <prompt> — when <prompt> is a lens's check call
# (#2552), print ZB_TEST_LENS_CHECK_REPLY's file when a test gives one, else
# "<id>: confirmed — …" per finding its Records marks answer this; rc 1 for any other prompt.
zb_test_lens_check_answer() {
    [[ "${1:-}" == *"Your job: for each finding marked answer this under Records, try to show that it cannot happen"* ]] || return 1
    [[ -s "${ZB_TEST_LENS_CHECK_REPLY:-}" ]] && { cat "$ZB_TEST_LENS_CHECK_REPLY"; return 0; }
    declare -F zb_test_marked_holds >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-fixtures.sh"
    zb_test_marked_holds "$1" finding "confirmed — it can happen"
}

# zb_test_lens_run_inner <lens> <scope> <evidence> <out> <artifacts> — a lens
# run as its dispatch runs it: the folder's outputs handed on and the engine's
# blocks written first (ADR-067 §2), so its check call is shown its findings
# under Records, then _review_lens_run_inner. <artifacts> is the run's
# <state>/artifacts folder.
zb_test_lens_run_inner() {
    local -x ZBUILD_CURRENT_STAGE="${ZBUILD_CURRENT_STAGE:-lens-$1}"
    zb_test_index_dir "$5" && zb_test_dispatch_blocks "$ZBUILD_CURRENT_STAGE" "${5%/*}" intake build || return 1
    _review_lens_run_inner "$@"
}
