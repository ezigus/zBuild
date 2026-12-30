#!/usr/bin/env bash
# plugins/agent/intake — the intake stage's code: reads the issue's text from
# hydrate's issue-text records and writes the issue's requirement list with a
# model call, checked by a second; a part that reads two ways is a question.
# Also writes state/scope-manifest.md and state/intake.md.

[[ -n "${_ZBUILD_INTAKE_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_LOADED=1

# shellcheck source=../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]}"
# shellcheck source=../../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-summary.sh"
_INTAKE_DIR="$_ZBUILD_PLUGIN_DIR"
_INTAKE_ROOT="$_ZBUILD_PLUGIN_ROOT"
# shellcheck source=../../../core/event-bus/event-bus.sh
source "$_INTAKE_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../../core/output/stage-io.sh
source "$_INTAKE_ROOT/core/output/stage-io.sh"

# shellcheck source=lib/sanitize.sh
source "$_INTAKE_DIR/lib/sanitize.sh"
# Audit D2/D3: the issue as hydrate read it, found by what it holds.
# shellcheck source=../../../scripts/lib/earlier-output.sh
declare -F earlier_issue_read_v >/dev/null 2>&1 || source "$_INTAKE_ROOT/scripts/lib/earlier-output.sh"
# #2445: intake writes the requirement list with a model call (its prompt
# composed and redacted by the engine's router, like every stage's).
# shellcheck source=../../../core/router/route.sh
source "$_INTAKE_ROOT/core/router/route.sh"
# shellcheck source=lib/requirements.sh
source "$_INTAKE_DIR/lib/requirements.sh"
# shellcheck source=lib/repo-check.sh
source "$_INTAKE_DIR/lib/repo-check.sh"
# shellcheck source=../../../scripts/lib/stage-result.sh
source "$_INTAKE_ROOT/scripts/lib/stage-result.sh"

# ─── result writer (contract 3, #2366) ───────────────────────────────────────
# _intake_labelled_result <art_dir> <why> — an issue sentence names an item by
# its label: intake's finding stops the run (ADR-068 §6), and its result says why.
_intake_labelled_result() {
    _INTAKE_REQ_META='{"input_fp":null}' _intake_write_result "$1" fail "$2" "{}" || return 1
    stage_summary_write "${_intake_art:+$_intake_art/intake-summary.md}" "intake" "fail" "$2" ""
}

# _intake_write_result <art_dir> <outcome> <reason> [data-json]
# One outcome from the engine's list (stage_result_write). There is no fallback
# directory: the engine names the artifact dir, and a result that cannot be
# written is reported, never skipped — a stage with no result reads as a
# pass-less run.
# _intake_pass_summary_write <path> <issue> <records file|""> <changes_md> <title>
# #2476 (ADR-064 §3): the line says what intake listed — the requirements, by
# id, each with its words under it — not how long the goal was. Drawn from
# intake's records (#2678).
_intake_pass_summary_write() {
    local path="$1" issue="$2" rec="$3" chg="$4" title="${5:-}" head="" body=""
    if [[ -n "$rec" && -s "$rec" ]]; then
        # #2550 (ADR-069 §2): a limit is counted and listed apart.
        local _o
        _o="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'def words: rec_words;
            [.records[]? | select(.kind == "requirement" and .state != "removed")] as $r
            | ($r | map(select(.fields.limit != true)) | "\(length) requirement(s): \(map(.id) | join(", "))")
              + ($r | map(select(.fields.limit == true)) | if length > 0 then "; \(length) limit(s): \(map(.id) | join(", "))" else "" end),
              ($r[] | "- \(.id): \(words | gsub("[\r\n]+"; " "))\(if .fields.limit == true then " (limit)" else "" end)")' "$rec" 2>/dev/null || true)"
        head="${_o%%$'\n'*}"; [[ "$_o" == *$'\n'* ]] && body="${_o#*$'\n'}"
    fi
    [[ -n "$head" ]] || head="took in the goal for issue #$issue: $title"
    [[ -n "$chg" ]] && body+="${body:+$'\n'}$chg"
    stage_summary_write "$path" "intake" "pass" "$head" "$body"
}

_intake_write_result() {
    local art_dir="$1" outcome="$2" reason="$3" data_json="${4:-}"
    if [[ -z "$art_dir" ]]; then
        error "intake: ZBUILD_ARTIFACT_DIR is not set — the engine gave intake nowhere to write intake-output.json"
        return 1
    fi
    # #2678: a try that ends before its check judged the list keeps what the
    # last list was written from (its input_fp and issue ids), so an
    # unchanged issue still keeps it next time. Its questions stay in its
    # records (#2680: no copy in its result).
    if [[ "$outcome" != pass && "${_INTAKE_PREV_META:-{\}}" != "{}" ]]; then
        [[ -n "$data_json" ]] || data_json='{}'
        # Not once this try wrote to the records (#2678): they now hold what
        # the last fingerprint never described.
        local _ipf="${_INTAKE_PREV_META:-{\}}"; [[ -n "${_INTAKE_REQ_WROTE:-}" ]] && _ipf=null
        [[ "${_INTAKE_REQ_META:-{\}}" != "{}" ]] && _ipf="$_INTAKE_REQ_META"
        data_json="$(jq -c --argjson p "$_ipf" \
            '. + (($p // {}) | {input_fp, issue_ids} | with_entries(select(.value != null)))' \
            <<< "$data_json" 2>/dev/null || printf '%s' "$data_json")"
    fi
    stage_result_write "$art_dir/intake-output.json" "$outcome" "$reason" "$data_json" \
        && _INTAKE_RESULT_VERDICT="$outcome" && return 0
    error "intake: could not write $art_dir/intake-output.json"
    return 1
}

# A signal ends the stage: record it with the one word for it, then leave. A
# stage that already wrote its result has finished — a late signal (a graceful
# drain) leaves that result, and the exit status it implies, alone.
_intake_on_signal() {
    case "${_INTAKE_RESULT_VERDICT:-}" in
        pass) exit 0 ;;
        "")   _intake_write_result "${ZBUILD_ARTIFACT_DIR:-}" \
                  "${1:-$STAGE_SIGNAL_DISPOSITION}" "${2:-$STAGE_SIGNAL_REASON}" || true ;;
    esac
    exit 1
}

# _intake_result_data_v <var> <issue_text> <platform_count> <changed_json>
# <notes> <meta_json> — intake's result data (its questions are its records,
# and the issue's words hydrate's, #2680: only the length is kept). The issue
# text reaches jq on stdin, never as one argument (#2592, ADR-054): an issue can be
# past Linux's 128 KiB per argument or macOS's ~1 MiB for all of them.
_intake_result_data_v() {
    local -n _ird="$1"
    _ird="$(jq -Rsc --argjson n "$3" --argjson c "${4:-null}" --arg notes "$5" --argjson m "${6:-{\}}" \
        '.[:-1] as $t
         | {goal_len: ($t | length), platform_count: $n} + $m
         + (if $c != null then {requirements_changed: $c} else {} end)
         + ($notes | split("\n") | map(select(length > 0)) | if length > 0 then {notes: .} else {} end)' <<< "$2")"
    [[ -n "$_ird" ]]
}

# ─── run ─────────────────────────────────────────────────────────────────────
# Args: $1 = stage_id, $2 = state_file
# Reads: ZBUILD_GOAL (env), ZBUILD_ISSUE (env, optional)
# Writes: $(dirname $state_file)/scope-manifest.md
#         $(dirname $state_file)/intake.md
#         $ZBUILD_ARTIFACT_DIR/intake-output.json (every exit path)
intake_run() {
    # The signal guard spans the whole stage and is ended on every return, so
    # the caller's own TERM/INT handlers come back (#2225 stage-signal).
    stage_signal_begin _intake_on_signal || return 1
    local rc=0
    _intake_run_inner "$@" || rc=$?
    stage_signal_end
    return "$rc"
}

_intake_run_inner() {
    _INTAKE_RESULT_VERDICT=""
    # ADR-067 §8: resolved up-front, because the closed-issue refusal below
    # returns long before state_dir is derived and must still say why.
    local _intake_art=""
    [[ -n "${2:-}" ]] && _intake_art="$(dirname "${2:-}")/artifacts"
    local _art="${ZBUILD_ARTIFACT_DIR:-}"

    local goal="${ZBUILD_GOAL:-}"
    local issue="${ZBUILD_ISSUE:-0}"
    # #2306 (ADR-069 §2): only an issue has a requirement list; a list left by an
    # earlier run must not be read as this run's.
    local _raw_json="" fetched_ok="" _req_written="" _intake_texts=""
    # #2460, #2462: the last run's list is where the writing call starts. It is
    # intake's records (#2678), which are never started again (ADR-077 §1): a
    # try that fails leaves them for the next; a write that fails ends intake
    # broken. A pass that writes no list says so in its result, so no later
    # stage reads these records as its list (earlier_requirements_pair_v).
    # #2678: the list is intake's records, its input_fp and issue ids
    # its last result's.
    _INTAKE_PREV_META="{}" _INTAKE_PREV_FP=""
    if [[ -n "$_art" && -s "$_art/intake-output.json" ]]; then
        _INTAKE_PREV_META="$(jq -c '.data // {} | {input_fp, issue_ids} | with_entries(select(.value != null))' "$_art/intake-output.json" 2>/dev/null)" || _INTAKE_PREV_META="{}"
        [[ -n "$_INTAKE_PREV_META" ]] || _INTAKE_PREV_META="{}"
        [[ "$_INTAKE_PREV_META" =~ \"input_fp\":\"([^\"]*)\" ]] && _INTAKE_PREV_FP="${BASH_REMATCH[1]}"
    fi

    # Support --issue mode: when goal text is absent, derive it from the issue number.
    # Runner exports ZBUILD_GOAL="" in --issue runs, so we fall back rather than hard-fail.
    if [[ -z "$goal" ]]; then
        if [[ -n "$issue" && "$issue" != "0" ]]; then
            # Audit D2/D3 (decided with the user 2026-12-14): hydrate reads the
            # issue at the start of every run — refusing a closed one, failing
            # closed when GitHub does not answer (#1804) — and keeps its texts
            # as issue-text records. Intake takes the issue from there and
            # never asks GitHub: an issue run whose issue no stage read stops.
            local fetched="" _ph=""
            earlier_issue_read_v _raw_json fetched _intake_texts _ph 2>/dev/null || true
            [[ -n "$_intake_texts" || -n "$_ph" ]] || fetched=""
            if [[ -n "$fetched" && -n "$_ph" ]]; then
                # #1804: an offline smoke run's stand-in for the issue is its
                # goal; it holds no words of the issue, so no list is written.
                goal="$fetched"
            elif [[ -n "$fetched" ]]; then
                goal="$fetched"
                fetched_ok=1
            else
                error "intake_run: no stage read issue #${issue}: intake takes the issue from hydrate's issue-text records, and finds none"
                _intake_write_result "$_art" "misconfigured" \
                    "issue #${issue} was not read: the issue is taken from its issue-text records, and the run's earlier outputs hold none"
                return 1
            fi
        else
            error "intake_run: ZBUILD_GOAL is required (or pass --issue <N>)"
            _intake_write_result "$_art" "misconfigured" \
                "ZBUILD_GOAL is required (or pass --issue <N>)"
            return 1
        fi
    fi

    local state_file="${2:-}"
    if [[ -z "$state_file" ]]; then
        error "intake_run: state_file argument required"
        _intake_write_result "$_art" "broken" \
            "it was dispatched with no state file"
        stage_summary_write "${ZBUILD_ARTIFACT_DIR:+$ZBUILD_ARTIFACT_DIR/intake-summary.md}" "intake" "error" \
            "it was dispatched with no state file, so it could not run" \
            "No work was attempted. This is an engine contract violation, not a fault in the change."
        return 1
    fi
    local state_dir; state_dir="$(dirname "$state_file")"

    local sanitized
    sanitized="$(_intake_strip_synthesized "$goal")"
    if [[ -z "$sanitized" ]]; then
        error "intake_run: goal empty after sentinel sanitization"
        # The input is empty, not zBuild: misconfigured.
        _intake_write_result "$_art" "misconfigured" \
            "the goal was empty after sentinel sanitization"
        stage_summary_write "${_intake_art:+$_intake_art/intake-summary.md}" "intake" "fail" \
            "the goal was empty after sanitization, so there is nothing to plan" \
            "No goal was taken in: the run would have had no subject."
        return 1
    fi

    # Read detected platforms (written by core/detect/platforms.sh before intake runs)
    local platforms=()
    while IFS= read -r p; do
        [[ -n "$p" ]] && platforms+=("$p")
    done < <(jq -r '.detected[]' "$state_dir/platforms.json" 2>/dev/null || true)
    [[ ${#platforms[@]} -eq 0 ]] && platforms=("generic")

    # Build scope-manifest: one "+ <platform>/" line per platform.
    # Validate platform IDs to ^[a-z0-9_-]+$ before writing — platform values
    # come from plugin manifests / .zbuild/platforms.json and are not fully
    # trusted; malicious values could expand the redaction allowlist via path
    # injection. Use printf '%s' (not '%b') to prevent backslash interpretation.
    {
        local p
        for p in "${platforms[@]}"; do
            if [[ "$p" == "generic" ]]; then
                printf '+ ./\n'
            elif [[ "$p" =~ ^[a-z0-9_-]+$ ]]; then
                printf '+ %s/\n' "$p"
            else
                warn "intake_run: skipping invalid platform id: $p"
            fi
        done
    } | atomic_write "$state_dir/scope-manifest.md"
    local _sm_aw_rc="${PIPESTATUS[1]}"
    if (( _sm_aw_rc != 0 )); then
        _intake_write_result "$_art" "broken" \
            "failed to write scope-manifest.md" || true
        return 1
    fi
    printf '%s\n' "$sanitized" | atomic_write "$state_dir/intake.md"
    local _im_aw_rc="${PIPESTATUS[1]}"
    if (( _im_aw_rc != 0 )); then
        _intake_write_result "$_art" "broken" \
            "the goal could not be written" || true
        return 1
    fi

    local _title_line
    _title_line="${sanitized%%$'\n'*}"

    # #2306 (ADR-069 §2): the issue's requirements, numbered by the engine.
    # #2445: a model call writes it and a second checks it; a call that fails
    # ends intake with that call's outcome, so the engine can run it again.
    if [[ -n "$fetched_ok" && -n "$_art" ]] && ! _intake_write_requirements "$_art" "$_raw_json" "$_intake_texts"; then
        if [[ -n "${_INTAKE_REQ_OUTCOME:-}" ]]; then
            # #2678: broken is the records write's (its own words); any other a model call's.
            local _irw="a model call ended $_INTAKE_REQ_OUTCOME${_INTAKE_REQ_WHY:+ — $_INTAKE_REQ_WHY}"
            [[ "$_INTAKE_REQ_OUTCOME" == broken ]] && _irw="$_INTAKE_REQ_WHY"
            _intake_write_result "$_art" "$_INTAKE_REQ_OUTCOME" "the issue's requirements could not be written: $_irw" "{}" || true
            stage_summary_write "${_intake_art:+$_intake_art/intake-summary.md}" "intake" "error" \
                "the issue's requirements could not be written ($_INTAKE_REQ_OUTCOME)" ""
            return 1
        fi
        warn "intake_run: could not write $_art/intake-output.json — later stages judge the issue text alone"
    elif [[ -n "$fetched_ok" && -n "$_art" && -n "${_INTAKE_REQ_LABELLED:-}" ]]; then
        _intake_labelled_result "$_art" "$_INTAKE_REQ_LABELLED"; return
    elif [[ -n "$fetched_ok" && -n "$_art" ]]; then
        _req_written=1
    elif [[ -z "$issue" || "$issue" == 0 ]] && [[ -n "$_art" ]]; then
        # A --goal run: hydrate keeps the goal as the run's text; intake states
        # holds on it, so the loop does not wait on intake again (audit D2/D3).
        _intake_texts="$(earlier_issue_texts_file 2>/dev/null)" || _intake_texts=""
        if ! _ireq_texts_hold "$_art/intake-output.json" "$_intake_texts"; then
            _intake_write_result "$_art" "${_INTAKE_REQ_OUTCOME:-broken}" "the run's goal could not be taken in: ${_INTAKE_REQ_WHY:-its holds were not written}" "{}" || true
            return 1
        fi
    fi

    # Audit E (ADR-069): the repository check, after the words check — on an
    # issue's list, or a goal run's text whole. Its findings stop the run by
    # the standard rule (intake's records stop it).
    if [[ -n "$_art" && ( -n "$_req_written" || -z "$issue" || "$issue" == 0 ) ]]; then
        if ! _intake_repo_check "$_art/intake-output.json" "$_intake_texts"; then
            _intake_write_result "$_art" "$_INTAKE_REPO_OUTCOME" "the issue was not checked against the repository: $_INTAKE_REPO_REASON" "{}" || true
            stage_summary_write "${_intake_art:+$_intake_art/intake-summary.md}" "intake" "error" \
                "the issue was not checked against the repository ($_INTAKE_REPO_OUTCOME)" ""
            return 1
        fi
        if [[ "$_INTAKE_REPO_OUTCOME" == fail ]]; then
            # Its findings wait on the writing call: the next try never keeps the list (ADR-068 §4).
            _INTAKE_REQ_META='{"input_fp":null}' _intake_write_result "$_art" fail "$_INTAKE_REPO_REASON" "{}" || return 1
            stage_summary_write "${_intake_art:+$_intake_art/intake-summary.md}" "intake" "fail" \
                "$_INTAKE_REPO_REASON" "$_INTAKE_REPO_BODY"
            return 0
        fi
    fi

    # #2460, #2462 (ADR-069 §2): what changed since the last run's list, by id,
    # with why each removed one went.
    local _chg="null" _chg_md=""
    if [[ -n "$_req_written" && -n "${_INTAKE_REQ_CHANGES:-}" ]]; then
        _chg="$_INTAKE_REQ_CHANGES"
        # #2477: a kept list says why no model was asked.
        if [[ -n "${_INTAKE_REQ_KEPT:-}" ]]; then _chg_md="- the issue is unchanged since the last run: its requirements were kept, with no model call"
        else _chg_md="$(jq -r 'if (.added | length) + (.removed | length) == 0
                then "- the requirements are the same as the last run'"'"'s"
                else "- the requirements changed since the last run:"
                    + ([.added[] | "\n  - added: \(.id) \(.text)"] | join(""))
                    + ([.removed[] | "\n  - removed: \(.id) \(.text) — \(.reason)"] | join("")) end' <<< "$_chg" 2>/dev/null || true)"; fi
    fi

    # #2569 review (ADR-069 §2): a requirement the check still did not write in
    # the issue's words after the re-ask is kept, and named here.
    # #2680: the questions intake goes on with, and those its check closed,
    # are its records; its result carries no copy.
    local _notes="${_req_written:+${_INTAKE_REQ_NOTES:-}}" _n
    # #2780: what the repository check left out, a question it refused, too.
    while IFS= read -r _n; do
        [[ -n "$_n" ]] && _notes+="${_notes:+$'\n'}the repository check left out: $_n"
    done <<< "${_INTAKE_REPO_NOTES:-}"
    while IFS= read -r _n; do
        if [[ -n "$_n" ]]; then _chg_md+="${_chg_md:+$'\n'}- note: $_n"; fi
    done <<< "$_notes"
    # #2680: the issue's words are hydrate's records; intake's result keeps
    # only its length (goal_len), by which a later stage finds the result.
    local _ir_data=""
    # #2678: a pass that wrote no list says so, so no later stage reads an
    # earlier run's records as this run's list.
    local _irm='{"no_requirements":true}'; [[ -n "$_req_written" ]] && _irm="${_INTAKE_REQ_META:-{\}}"
    _intake_result_data_v _ir_data "$sanitized" "${#platforms[@]}" "${_chg:-null}" "$_notes" "$_irm" || return 1
    _intake_write_result "$_art" "pass" \
        "took in the goal for issue #$issue: ${_title_line:0:60}" \
        "$_ir_data" || return 1
    _intake_pass_summary_write "${_intake_art:+$_intake_art/intake-summary.md}" "$issue" \
        "${_req_written:+$_art/intake-output.json}" "$_chg_md" "${_title_line:0:60}"
    emit_event "plugin.result" "plugin=intake" \
        "goal_len=${#sanitized}" \
        "platform_count=${#platforms[@]}"
    return 0
}
