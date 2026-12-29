#!/usr/bin/env bash
# scripts/lib/run-open-items.sh — what is still open when a run ends, in plain
# words (#2330, ADR-067 §1).
#
# Every place a run reports how it ended — the report of items no stage could
# act on, the live status comment, the issue completion comment, the end-of-run
# banner — names each open item the same way: what is unresolved, and what would
# settle it. The reader may be a person, an agent or a later run, so the words
# say WHAT must be checked, never who must check it, and never the engine's own
# codes (events keep those).
#
# An item comes from the checks' latest results (ADR-067 §1): every check whose
# result did not pass — each of its numbered findings, or its reason when it has
# none. Nothing is kept beside those results.
# A finding is named by its record's id (#2579, ADR-064 §3); by its check and
# place only when it has none.
# A finding may say what would settle it itself, after "What would settle it:"
# or, as every check's refusal says it (#2569, ADR-067 §6), "ACCEPTED IF:".
#
# Source-only; no `set -e` at top level. Needs jq.
[[ -n "${_ZBUILD_RUN_OPEN_ITEMS_LOADED:-}" ]] && return 0
_ZBUILD_RUN_OPEN_ITEMS_LOADED=1

_OPEN_ITEMS_SETTLE_RE='[[:space:]]*(What would settle it|ACCEPTED IF):[[:space:]]*'
# The one rule for a check result that passed — every reader of results uses it.
# A contract-3 result carries `outcome` (#2366); a contract-2 one `verdict`.
_OPEN_ITEMS_JQ_PASSED='def passed: (.outcome // "" | ascii_downcase)
    | IN("pass", "passed", "approve", "approved", "complete", "success", "skip", "skipped", "");'

# What a stage wrote, as text (#2480, ADR-064 §3): `<` and `>` outside a code
# span escaped, so GitHub never takes `<s>` for a tag. Every jq that puts a
# stage's words into the comment or the PR body uses it.
# The last piece after an unpaired backtick is text too (review on #2481).
# shellcheck disable=SC2016  # $n is jq's, not the shell's
# shellcheck source=./run-status-records.sh
source "${BASH_SOURCE[0]%/*}/run-status-records.sh"
_RSC_JQ_ESC='def esc: split("`") | length as $n | to_entries
    | map(if .key % 2 == 0 or .key == $n - 1 then .value | gsub("<"; "&lt;") | gsub(">"; "&gt;") else .value end) | join("`");'

# open_items_json <state_dir> — [{ref, opener, text}]. #2677 R6: a stage that
# keeps records gives each open record (run-status-records.sh), and its result
# adds no item of its own beside them.
open_items_json() {
    local sd="$1" f _oij_rec="[]" _oij_rst=" "
    local -a files=()
    rsc_records_items_v _oij_rec _oij_rst "$sd"
    # #2378: only results this run wrote. Hydrate restores an earlier run's
    # results with their saved times, so one older than this run's start is not
    # this run's — its stage did not run this time.
    local start="$sd/runtime/run-start" _oij_s
    for f in "$sd"/artifacts/*-output.json; do
        [[ -s "$f" ]] || continue
        [[ -e "$start" && "$start" -nt "$f" ]] && continue
        files+=("$f")
    done
    [[ ${#files[@]} -gt 0 ]] || { printf '%s' "$_oij_rec"; return 0; }
    # A result is a check's when it carries a verdict; it is open when that
    # verdict is not a pass. input_filename names the check: <check>-output.json,
    # every stage's one output file (#2754).
    jq -n -c --argjson rec "$_oij_rec" --arg rst "$_oij_rst" "$_OPEN_ITEMS_JQ_PASSED"'
        [ inputs as $r | (input_filename | split("/") | last | sub("\\.json$"; "") | sub("-output$"; "")) as $c
          | $r | select(type == "object" and ((.outcome) | type) == "string")
          # #2591 (ADR-021 §4): a test already failing before this change is
          # open whether or not its result passed.
          | ((.data.already_failing // [])[] | {ref: "\($c): \(.)", opener: $c,
                text: "\(.) already fails before this change. What would settle it: it passes on the default branch"}),
            (select(passed | not)
          | if ($rst | contains(" \($c) ")) then empty
            else
                {ref: $c, opener: $c, text: ("the " + $c + " check did not pass: "
                                              + ((.reason // "") | if . == "" then "it gave no reason" else . end))}
            end) ] + $rec' "${files[@]}" 2>/dev/null || printf '%s' "$_oij_rec"
}

# open_items_count <state_dir>
open_items_count() {
    jq 'length' <<< "$(open_items_json "$1")" 2>/dev/null || printf '0'
}

# open_items_render <items_json> — the numbered list every report shows. Each
# item: its name and what is unresolved, then what would settle it.
open_items_render() {
    local items="$1"
    jq -r --arg re "$_OPEN_ITEMS_SETTLE_RE" "$_RSC_JQ_ESC"'
        to_entries[] | .key as $i | .value as $it
        | ($it.text // "" | esc | [splits($re)]) as $p
        | ($p[0] | sub("[[:space:]]*(\\[FIX IN [A-Z]+:|—|;)?[[:space:]]*$"; "")) as $what
        | (if ($p | length) > 1 and ($p[1:] | join(" ") | length) > 0 then ($p[1:] | join(" ") | sub("\\]+[[:space:]]*$"; ""))
           else "the " + $it.opener + " check no longer reports it when it runs again: a change that resolves it, or evidence that it is already resolved"
           end) as $settle
        | "\($i + 1). **\($it.ref)**" + (if $it.ref == $it.opener then "" else " (opened by \($it.opener))" end)
          + ": " + (if $what == "" then "no words were given for it" else $what end)
          + "\n   - What would settle it: " + $settle' <<< "$items" 2>/dev/null || true
}

# The questions the run could not settle (#2508, #2571, ADR-064 §3, ADR-068
# §1): every stage's, from its question findings in the run's records files
# (#2680: no stage copies them into its result).
# shellcheck source=unclear.sh
source "${BASH_SOURCE[0]%/*}/unclear.sh"
# open_items_questions <state_dir> — the questions section, or nothing.
open_items_questions() {
    local _oiq; open_items_questions_v _oiq "$1" || true   # a read failure is said in it
    [[ -n "$_oiq" ]] && printf '%s\n' "$_oiq"
    return 0
}
# open_items_questions_v <var> <state_dir> — the same: no process when no
# records file holds a question (the status comment renders on every tick).
open_items_questions_v() {
    local -a _oiq_r=()
    _rsc_records_files_v _oiq_r "$2"
    zb_unclear_records_markdown_v "$1" ${_oiq_r[@]+"${_oiq_r[@]}"}
}

# open_items_questions_text <state_dir> — the questions section for a terminal
# (the end-of-run banner): the model's words as they are, not escaped for
# markdown. Nothing when there is none.
open_items_questions_text() {
    local -a _oqt_r=(); local _oqt
    _rsc_records_files_v _oqt_r "$1"
    zb_unclear_records_text_v _oqt ${_oqt_r[@]+"${_oqt_r[@]}"} || true   # a read failure is said in it
    [[ -n "$_oqt" ]] && printf '%s\n' "$_oqt"
    return 0
}

# open_items_markdown <state_dir> — the list, or nothing when no item is open.
open_items_markdown() {
    local items; items="$(open_items_json "$1")"
    [[ "$items" != "[]" && -n "$items" ]] || return 0
    open_items_render "$items"
}

# _open_items_n <count> <noun> — "1 open item", "2 open items".
_open_items_n() {
    if [[ "$1" == "1" ]]; then printf '1 %s' "$2"; else printf '%s %ss' "$1" "$2"; fi
}

# Why the run stopped, in words: a known code is never shown; any other reason is, masked (#2607).
run_end_words() {
    local reason="${1:-}" n="${2:-0}" with="" last=""
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    [[ "$n" -gt 0 ]] && with=" with $(_open_items_n "$n" "open item")"
    # #2660: why the stage's last try failed, one line, masked and capped as any
    # reason; not given, read from the run the engine set (every stop line says it).
    local why="${3-}"
    [[ $# -lt 3 && "$reason" == out_of_tries:?* ]] && why="$(run_end_why "${ZBUILD_STATE_DIR:-}" "$reason")"
    [[ -n "$why" ]] && { _run_end_clean_v last "$why"; last=" — its last try: $last"; }
    case "$reason" in
        max_iterations)
            printf 'ran out of rounds%s' "$with" ;;
        no_progress)
            printf 'stopped: no progress: same input, same result%s' "$with" ;;
        blocking_member_failure)
            printf 'stopped: a check that must pass failed%s' "$with" ;;
        records_unreadable*)
            printf 'stopped: the records cannot be read%s' "$with" ;;
        cycle_abort)
            printf 'stopped: a check asked for the run to stop%s' "$with" ;;
        timed_out)
            printf 'stopped: the run exceeded its wall-clock limit%s' "$with" ;;
        sigterm)
            printf 'stopped: the run was told to stop (TERM signal)%s' "$with" ;;
        sigint)
            printf 'stopped: the run was interrupted (INT signal, Ctrl-C)%s' "$with" ;;
        github_login_rejected)
            printf 'stopped: GitHub no longer accepts this run'"'"'s login (its token was rejected)%s' "$with" ;;
        aborted)
            printf 'stopped: the run was interrupted%s' "$with" ;;
        llm_rate_limited)
            printf 'stopped: the model'"'"'s usage limit was reached%s' "$with" ;;
        llm_unavailable)
            printf 'stopped: the model could not be reached%s' "$with" ;;
        scope_too_large)
            printf 'stopped: the issue is too large to plan in one run — split it%s' "$with" ;;
        not_run:*)
            # #2640 (ADR-021 §2): `not_run:<member>:<what it requires>`.
            local nr="${reason#not_run:}"
            printf 'ran out of rounds: %s never ran — %s failed%s' "${nr%%:*}" "${nr#*:}" "$with" ;;
        out_of_tries:*)
            printf 'stopped: %s found no way forward in its tries%s%s' "${reason#out_of_tries:}" "$last" "$with" ;;
        stage_stopped:*)
            # #2582 (ADR-054 §5): `stage_stopped:<stage>:<the stage's reason>`.
            local s="${reason#stage_stopped:}"
            printf 'stopped: %s stopped the run — %s%s' "${s%%:*}" "${s#*:}" "$with" ;;
        stage_open:*)
            # Audit C2 (ADR-077): something open still waits on the stage.
            printf 'stopped: %s left work open that still waits on it%s' "${reason#stage_open:}" "$with" ;;
        person_needed:*)
            # Audit C3 (ADR-077): what waits on a stops_run stage; no stage is blamed.
            printf "stopped: the issue's words must change (no stage can change them)%s" "$with" ;;
        stage_failed:*)
            printf 'stopped: a stage'\''s output could not be used (%s)%s' "${reason#stage_failed:}" "$with" ;;
        converged|complete|success)
            printf 'finished%s' "$with" ;;
        claimed)
            # ADR-005 §1, §5 (#2534): refused before the first stage.
            printf 'did not start: another run is working on this issue%s' "$with" ;;
        claim_unsure)
            printf 'did not start: it could not tell whether another run had claimed this issue first%s' "$with" ;;
        config_invalid)
            printf 'stopped: the run'"'"'s template is not valid%s' "$with" ;;
        error)
            printf 'stopped: a loop could not keep its own state%s' "$with" ;;
        contract_violation:*)
            local why
            case "${reason#contract_violation:}" in
                missing_result)       why="it left no result" ;;
                malformed_json)       why="its result is not valid JSON" ;;
                missing_field)        why="its result lacks a field it must have" ;;
                no_manifest)          why="it has no manifest" ;;
                no_primary)           why="it wrote no primary output" ;;
                nonjson_primary)      why="its primary output is not JSON" ;;
                unknown_disposition)  why="its result gives a word the engine does not know" ;;
                unknown_outcome)      why="its result gives an outcome the engine does not know" ;;
                unsupported_contract) why="its result's contract is not one the engine reads" ;;
                *)                    why="it broke the stage contract" ;;
            esac
            printf 'stopped: a stage'"'"'s result could not be used — %s%s' "$why" "$with" ;;
        *)
            # #2607 (ADR-064 §3): a reason with no words is shown as written —
            # one line, credentials masked, capped like a stage's stop — never
            # dropped. A blank one is no reason.
            local r="${reason//[$'\n\r\t']/ }"
            if [[ -z "${r//[[:space:]]/}" ]]; then printf 'stopped before finishing%s' "$with"; return 0; fi
            _run_end_clean_v r "$r"
            printf 'stopped: %s%s' "$r" "$with" ;;
    esac
}

# _run_end_clean_v <var> <text> — a reason as a report shows it: one line,
# credentials masked, capped at 300; not shown when it cannot be masked, as a
# stage's stop (_runner_stage_stop_word_v).
_run_end_clean_v() {
    local -n _rec="$1"; _rec="${2//[$'\n\r\t']/ }"
    declare -F zbuild_mask_secrets_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/secret-patterns.sh" 2>/dev/null || true
    if declare -F zbuild_mask_secrets_v >/dev/null 2>&1; then zbuild_mask_secrets_v _rec "$_rec"
    else _rec="its reason could not be cleaned, so it is not shown"; fi
    (( ${#_rec} > 300 )) && _rec="${_rec:0:300}…"
    return 0
}

# run_end_why <state_dir> <reason> — for a stage out of tries, the reason its
# last try gave, from its output file; empty for any other stop, or when the
# stage left none (#2660).
run_end_why() {
    local s="${2:-}" f
    [[ "$s" == out_of_tries:?* ]] || return 0
    s="${s#out_of_tries:}"; [[ "$s" =~ ^[A-Za-z0-9_-]+$ ]] || return 0
    f="${1:-}/artifacts/$s-output.json"
    [[ -f "$f" && ! -L "$f" ]] || return 0
    # An earlier round's passing output is no reason for this stop (sre review).
    jq -r 'select((.outcome // "") | IN("pass", "complete") | not) | .reason // empty | strings | gsub("[\\n\\r\\t]"; " ")' "$f" 2>/dev/null || true
}

# run_end_reason <state_dir> — the engine's code for why the run ended: the last
# pipeline.end event's reason ("claimed" when the run's claim was refused, as it
# then ends before it starts; "claim_unsure" when the claim could not tell
# whether another run was first), else the state file's. Empty when neither says.
run_end_reason() {
    local sd="$1" r=""
    # The last one, whole, on one line (#2607: `| tail -n 1` kept a reason's
    # last line); a line that is not JSON (a crash mid-write) is passed over.
    [[ -s "$sd/events.jsonl" ]] && r="$(jq -Rrn '[inputs | fromjson? | select(type == "object")
        | if .type == "pipeline.refused.claimed" then
            (if (.data.why // "") != "" then "claim_unsure" else "claimed" end)
          elif .type == "pipeline.end" then .data.reason // empty else empty end]
        | last // empty | gsub("[\r\n\t]"; " ")' "$sd/events.jsonl" 2>/dev/null)"
    [[ -z "$r" && -s "$sd/pipeline-state.json" ]] && r="$(jq -r '.reason // empty' "$sd/pipeline-state.json" 2>/dev/null)"
    printf '%s' "$r"
}

# run_completion_body <result> <abort_reason> <abort_detail> <run_url> <started>
#   <open_items_md> <end_words> — the comment posted on the issue when a run
# ends. <result> is the job's result (success | failure | cancelled | …).
run_completion_body() {
    local result="${1:-}" reason="${2:-}" detail="${3:-}" url="${4:-}" started="${5:-}" items="${6:-}" words="${7:-}"
    local body
    if [[ "$result" == "success" ]]; then
        body="**zbuild pipeline completed successfully.**"
    elif [[ "$reason" == "llm_rate_limited" ]]; then
        body="**zbuild pipeline $(run_end_words "$reason" 0)** (${detail:-the reset time was not reported}). State was persisted — re-add \`zbuild-run\` after the reset to resume."
    elif [[ -n "$reason" ]]; then
        local n=0
        [[ -n "$items" ]] && n="$(grep -c '^[0-9][0-9]*\. ' <<< "$items" || true)"
        body="**zbuild pipeline $(run_end_words "$reason" "$n").**"
    elif [[ "$result" == "cancelled" ]] && declare -F rsc_cancel_closing >/dev/null 2>&1; then
        body="$(rsc_cancel_closing "$started")"
    elif [[ -n "$words" ]]; then
        body="**zbuild pipeline ${words}.**"
    else
        body="**zbuild pipeline did not finish.** The run log shows where it stopped."
    fi
    if [[ "$result" != "success" && -n "$items" ]]; then
        body+=$'\n\n'"Still open:"$'\n\n'"$items"
    fi
    printf '%s' "$body"
    [[ -n "$url" ]] && printf '\n\nRun: %s' "$url"
    return 0
}

# open_items_outbound <state_dir> — the end words and the list, cleaned of
# anything the scope manifest hides, for text that leaves the machine (the
# completion comment). Prints nothing when no item is open; a redactor failure
# prints nothing too — never post unredacted.
open_items_outbound() {
    local sd="$1" md q
    md="$(open_items_markdown "$sd")"
    # #2508: and the questions design could not settle, cleaned the same way.
    q="$(open_items_questions "$sd")"
    [[ -n "$q" ]] && md+="${md:+$'\n\n'}${q}"
    [[ -n "$md" ]] || return 0
    run_text_outbound "$sd" "$md"
}

# run_text_outbound <state_dir> <text> — <text> cleaned of anything the scope
# manifest hides, for text that leaves the machine (the open items, the end
# words, #2660). Nothing when the redactor cannot run — never post unredacted.
run_text_outbound() {
    local sd="$1" md="$2" manifest root
    [[ -n "$md" ]] || return 0
    manifest="$sd/scope-manifest.md"
    if [[ ! -s "$manifest" ]]; then printf '%s\n' "$md"; return 0; fi
    root="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)"
    if ! declare -F apply_scope_redaction >/dev/null 2>&1; then
        # shellcheck source=../../core/redaction/scope-redaction.sh
        source "$root/core/redaction/scope-redaction.sh" 2>/dev/null || return 0
    fi
    local tin tout
    tin="$(mktemp "${TMPDIR:-/tmp}/open-items-in.XXXXXX")" || return 0
    tout="$(mktemp "${TMPDIR:-/tmp}/open-items-out.XXXXXX")" || { rm -f "$tin"; return 0; }
    printf '%s\n' "$md" > "$tin"
    apply_scope_redaction "$tin" "$tout" "$manifest" "" "0" >/dev/null 2>&1 && cat "$tout"
    rm -f "$tin" "$tout"
    return 0
}
