#!/usr/bin/env bash
# plugins/agent/build/lib/steps-trace.sh — every file build's round changed
# traces to the work build was handed (#2629, ADR-069 §3): a design step whose
# areas hold it. Build changes no other file: a fix that needs one is a finding
# for design (decided with the user 2026-12-14). Read by script, by name.
#
# On #1722 run 45872552515 build changed scripts/lib/acceptance-block.sh — in no
# step's areas — to make a test pass, and nothing said so until nine of
# design's tests failed.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_BUILD_STEPS_TRACE_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_STEPS_TRACE_LOADED=1
# shellcheck source=../../../../scripts/lib/trace.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh"
# shellcheck source=../../../../scripts/lib/judge-quotes.sh
declare -F _judge_quote_split >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/judge-quotes.sh"

# _build_trace_check <files> <repo> — <files>, one a line, are the files the
# round changed (_build_trace_files_v). A file traces when a design step's
# areas hold it (_BUILD_STEP_AREAS). Each file outside the test folders that
# does not is a finding in _BUILD_STEP_FINDINGS. With no steps there is
# nothing to trace to.
# _build_trace_read <records> — "H<TAB><file>" for each file whose untraced
# finding build handed to design. One jq.
_build_trace_read() {
    jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'
        (.records // []) as $r
        | [$r[] | select(rec_isfinding and rec_live and .fields.type == "handed") | (.fields.about | strings)] as $a
        | $r[] | select((.fields.check == "change-check" or .fields.check == "build-check") and (.id as $i | $a | index($i)) and (.text | contains(" traces to no design step")))
        | "H\t" + (.text | split(" traces to no design step")[0] | gsub("[\t\n]"; " "))' "$1" 2>/dev/null
}
_build_trace_check() {
    local files="$1" repo="${2:-}" f n q msg rec="${artifact_dir:-}/build-output.json"
    (( ${#_BUILD_STEP_DESC[@]} > 0 )) || return 0
    local -A handed=()
    if [[ -s "$rec" ]]; then
        # Read once with the step check's own read when it ran first (ADR-065):
        # its writes change none of what is read here.
        local _tin
        if [[ "${_BUILD_TRACE_PRE_FOR:-}" == "$rec" ]]; then _tin="$_BUILD_TRACE_PRE"; else _tin="$(_build_trace_read "$rec")"; fi
        # A file whose untraced finding build handed to design (a finding of
        # its own about it, for design) waits on design (#2629, ADR-067 §7).
        local _tk
        while IFS=$'\t' read -r _tk q; do
            [[ "$_tk" == H && -n "$q" ]] && handed["$q"]=1
        done <<< "$_tin"
    fi
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        zb_is_test_path "$f" "$repo" && continue
        for (( n = 0; n < ${#_BUILD_STEP_DESC[@]}; n++ )); do
            zb_trace_covered "$f" "${_BUILD_STEP_AREAS[n]:-}" && continue 2
        done
        [[ -n "${handed[$f]+x}" ]] && { _BUILD_STEP_LINES+=("$f: (waits on the design)"); continue; }
        # This finding is build's own: it cannot answer it, so it hands it to
        # design with a finding about it (ADR-077; build-step-answers BS25).
        msg="$f traces to no design step — take it out, or, when it must stay, raise a finding about this one (about: its id, fix: design-part) asking for a step whose areas hold it"
        _BUILD_STEP_FINDINGS+=("$msg"); _BUILD_STEP_ABOUT+=("")
    done <<< "$files"
    return 0
}

# _build_trace_files_v <var> <repo> <base> — the files the round changed, one
# a line: the working tree, intent-to-add files included, against the round's
# base (round.sh: before its first pass), so every pass's commits are in it.
# One git call, NUL-separated (a name with a space or a quote is read whole);
# a moved file is its new path (#2629 review: a rename's old path is no change
# of its own), a removed file is its path.
_build_trace_files_v() {
    local -n _btf="$1"; local repo="$2" base="${3:-HEAD}" st p
    _btf=""
    [[ -n "$repo" ]] || return 0
    while IFS= read -r -d '' st; do
        case "$st" in
            R*|C*) IFS= read -r -d '' p; IFS= read -r -d '' p ;;
            *) IFS= read -r -d '' p ;;
        esac
        [[ -n "$p" ]] && _btf+="$p"$'\n'
    done < <(git -C "$repo" diff -z --name-status -M "$base" -- 2>/dev/null)
    return 0
}
