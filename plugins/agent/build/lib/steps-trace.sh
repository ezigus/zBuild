#!/usr/bin/env bash
# plugins/agent/build/lib/steps-trace.sh — every file build's round changed
# traces to the work build was handed (#2629, ADR-075 §2): a design step whose
# areas hold it, or a finding build answered done, naming the file. Read by
# script, by name.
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

# _build_trace_check <files> <repo> — <files>, one a line, are the files the
# round changed (_build_trace_files_v). A file traces when a design step's
# areas hold it (_BUILD_STEP_AREAS), or when build names it in a quote of its
# own records (#2678): a change record's quote, or the quote under an answer of
# its, fixed, to a finding it was shown — `<file> | <a line you added>`. Each
# file outside the test folders that traces to neither is a finding in
# _BUILD_STEP_FINDINGS. With no steps there is nothing to trace to.
_BUILD_TRACE_OWN="traces to no design step and no finding you answered fixed"
_build_trace_check() {
    local files="$1" repo="${2:-}" f n q msg rec="${artifact_dir:-}/build-records.json"
    (( ${#_BUILD_STEP_DESC[@]} > 0 )) || return 0
    local -A named=() handed=()
    if [[ -s "$rec" ]]; then
        # A file whose untraced finding build handed to design (a finding of
        # its own about it, for design) waits on design (#2629, ADR-072 §5).
        while IFS= read -r q; do [[ -n "$q" ]] && handed["$q"]=1; done < <(jq -r '
            (.records // []) as $r
            | [$r[] | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and .fields.type == "handed") | .fields.about[]?] as $a
            | $r[] | select(.fields.check == "build-check" and (.id as $i | $a | index($i)) and (.text | contains(" traces to no design step")))
            | .text | split(" traces to no design step")[0]' "$rec" 2>/dev/null)
        while IFS= read -r q; do
            [[ "$q" == *"|"* ]] || continue
            q="${q%%|*}"; q="${q//[[:space:]]/}"; zb_trace_path_v q "$q"
            [[ -n "$q" ]] && named["$q"]=1
        done < <(jq -r '(.records[]? | select(.kind == "change") | .fields.quote // empty),
                        (.answers[]? | select(.state == "fixed") | .quote // empty)' "$rec" 2>/dev/null)
    fi
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        zb_is_test_path "$f" "$repo" && continue
        for (( n = 0; n < ${#_BUILD_STEP_DESC[@]}; n++ )); do
            zb_trace_covered "$f" "${_BUILD_STEP_AREAS[n]:-}" && continue 2
        done
        [[ -n "${named[$f]+x}" ]] && continue
        [[ -n "${handed[$f]+x}" ]] && { _BUILD_STEP_LINES+=("$f: (waits on design)"); continue; }
        zb_trace_finding_v msg "$f" "design step and no finding you answered fixed" "design, with a step whose areas hold it,"
        _BUILD_STEP_FINDINGS+=("$msg (an answer fixed to a finding names a file it changed under it: quote: <file> | <a line you added>)"); _BUILD_STEP_ABOUT+=("")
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
