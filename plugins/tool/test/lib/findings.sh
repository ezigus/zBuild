#!/usr/bin/env bash
# plugins/tool/test/lib/findings.sh — what a failing suite asks someone to fix.
#
# The stage summary is an extraction of failing LINES. A reader still has to
# work out which file failed, why, and whose file is at fault — and when the
# answer sits in another file (a lint guard naming the line it objects to), the
# result used to say nothing about it. #1845 run 36274909946: the guard failed on
# a line test-author wrote, `about` was null, the finding went to build (which
# may not edit that file) and four rebuilds changed 0 files.
#
# So per failing file: a one-line reason, and the repo files its output names in
# the universal `path:line:` shape (compilers, linters, guards all print it).
# Those are what the failure POINTS AT, and they become the result's `about` —
# the engine resolves an owner from it (#2180) with no stage named here.
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZBUILD_TEST_FINDINGS_LOADED:-}" ]] && return 0
_ZBUILD_TEST_FINDINGS_LOADED=1

# #2573 (ADR-054): the suite's marker lines are read by the one shared reader.
# shellcheck source=../../../../scripts/lib/test-output-read.sh
declare -F zb_test_output_normalize >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/test-output-read.sh"

# _test_failure_findings <raw_output> <staging_dir>
# Prints a JSON array: [{file, reason, points_at: [..], timed_out, finished,
# checks: [{check, detail}]}], one entry per failing file (finished: it printed
# its own tally; the failures listed after it are not read again), paths relative to <staging_dir>; each
# failing check of the file is in checks (#2677: one record each). `[]` when
# nothing failed.
_test_failure_findings() {
    local raw="${1:-}" tmp="${2:-}"
    [[ -n "$tmp" ]] || { printf '[]'; return 0; }
    # The suite prints paths as ITS cwd spells them: the logical form (a
    # doubled slash from a trailing-slash TMPDIR collapsed) or, on macOS, the
    # physical /private/var form. Match all three spellings of the prefix.
    local tmp_log tmp_phys
    tmp_log="$(cd "$tmp" 2>/dev/null && pwd -L)" || tmp_log=""
    tmp_phys="$(cd "$tmp" 2>/dev/null && pwd -P)" || tmp_phys=""

    # awk emits one TSV row per block line: kind \t file \t text. Kinds:
    #   F file-start (FAIL)   T timeout   X ✗ line   D the line after a ✗
    #   P a passing check     E a bash error shape   L path:line: candidate
    # #2573: the shared reader writes every marker in one form first — any
    # suite name, any case, colour codes gone (#1845 run 36332698182), the
    # file relative to the staging folder whether printed absolute or not.
    raw="$(zb_test_output_normalize "$raw" "$tmp")"
    local rows
    rows="$(printf '%s\n' "$raw" | awk -v t="$tmp" -v tl="$tmp_log" -v tp="$tmp_phys" \
        -v mre="$ZB_TEST_MARKER_ERE" -v fre="$ZB_TEST_MARKER_FILE_ERE" -v sre="$ZB_TEST_TALLY_ERE" -v nre="$ZB_TEST_NAMED_LINE_ERE" "$ZB_TEST_MARKER_FILE_AWK"'
        function rel(p) {
            if (tp != "" && index(p, tp "/") == 1) return substr(p, length(tp) + 2)
            if (tl != "" && index(p, tl "/") == 1) return substr(p, length(tl) + 2)
            if (index(p, t "/") == 1) return substr(p, length(t) + 2)
            return ""
        }
        function flushd() { if (after_x) printf "D\t%s\t%s\n", f, det; after_x = 0; det = "" }
        $0 ~ mre {
            flushd()
            f = ($0 ~ fre) ? zb_marker_file($0) : ""; kind = ($2 == "TIMEOUT") ? "T" : "F"
            inblk = (f != ""); after_x = 0; summ = 0; split("", seenx)
            if (inblk) printf "%s\t%s\t\n", kind, f
            next
        }
        $0 ~ sre { flushd(); inblk = 0; next }
        !inblk { next }
        {
            line = $0; sub(/^[[:space:]]+/, "", line)
            # #2677: a row is tab-separated, so a tab in the line is a space:
            # never a check cut short at it (two checks read as one).
            gsub(/\t/, " ", line)
            # #2677: the tally of the file says it ran to its end (Z). The
            # failures it lists after the tally are new checks only when not
            # already read above it (the only place some suites print one).
            if (line ~ /^[0-9]+ of [0-9]+ tests failed/ || line ~ /^All [0-9]+ tests passed/) { flushd(); printf "Z\t%s\t\n", f; summ = 1; next }
            if (summ) { if (line ~ /^(✗|✘)/ && !(line in seenx)) { seenx[line] = 1; printf "X\t%s\t%s\n", f, line }; next }
            # #2460: the message of a failing check is every line after its ✗ up to
            # the next check, a blank line or the tally of the file - however many
            # lines it spans - kept as one, its line breaks shown as ⏎.
            if (after_x) {
                if (line == "" || $0 ~ nre || line ~ /^(✗|✘|✓)/ || line ~ /^[0-9]+ of [0-9]+ tests failed/ || line ~ /^All [0-9]+ tests passed/) flushd()
                else det = (det == "" ? line : det " ⏎ " line)
            }
            if (line ~ /^(✗|✘)/) { seenx[line] = 1; printf "X\t%s\t%s\n", f, line; after_x = 1; det = ""; next }
            if (line ~ /^✓/) { printf "P\t%s\t%s\n", f, line; next }
            if (line ~ /line [0-9]+: |command not found|syntax error|unbound variable/) printf "E\t%s\t%s\n", f, line
            if (match(line, /^[^[:space:]:]+:[0-9]+:/)) {
                c = substr(line, 1, RLENGTH); sub(/:[0-9]+:$/, "", c)
                r = (substr(c, 1, 1) == "/") ? rel(c) : c
                if (r != "") printf "L\t%s\t%s\n", f, r
            }
        }
        END { flushd() }' 2>/dev/null || true)"
    [[ -n "$rows" ]] || { printf '[]'; return 0; }

    # A pointed-at path must exist in the tree and must not be the failing file.
    local out="" kind file text
    local -A _seen_l=()
    while IFS=$'\t' read -r kind file text; do
        if [[ "$kind" == "L" ]]; then
            [[ "$text" == "$file" || "$text" == *".."* ]] && continue
            [[ -f "$tmp/$text" ]] || continue
            [[ -n "${_seen_l[$file|$text]:-}" ]] && continue
            _seen_l[$file|$text]=1
        fi
        out+="${kind}"$'\t'"${file}"$'\t'"${text}"$'\n'
    done <<< "$rows"

    jq -Rsc '
        split("\n") | map(select(length > 0) | split("\t") | {k: .[0], f: .[1], t: (.[2] // "")})
        | group_by(.f)
        | map(. as $r
            | ($r | map(select(.k == "X")) | .[0].t // "") as $x
            | ($r | map(select(.k == "D")) | .[0].t // "") as $d
            | ($r | map(select(.k == "X")) | length) as $nx
            | ($r | map(select(.k == "E")) | .[0].t // "") as $e
            | ($r | map(select(.k == "P")) | last | .t // "") as $p
            | ($r | any(.k == "T")) as $timeout
            | {
                file: $r[0].f,
                reason: (
                    if $x != "" then $x + (if $d != "" then " — " + $d else "" end)
                        + (if $nx > 1 then " (and \($nx - 1) more failing check\(if $nx > 2 then "s" else "" end) in this file)" else "" end)
                    elif $timeout then "timed out before finishing" + (if $p != "" then " (last check that passed: " + ($p | sub("^✓[[:space:]]*"; "")) + ")" else "" end)
                    elif $e != "" then $e
                    elif $p != "" then "exited non-zero without a failing check, after its last passing check: " + ($p | sub("^✓[[:space:]]*"; ""))
                    else "exited non-zero without printing a failing check" end),
                points_at: ($r | map(select(.k == "L") | .t) | unique),
                timed_out: $timeout,
                finished: ($r | any(.k == "Z")),
                checks: (reduce ($r[] | select(.k == "X" or .k == "D")) as $w ([];
                    if $w.k == "X" then . + [{check: ($w.t | sub("^(✗|✘)[[:space:]]*"; "")), detail: ""}]
                    elif length > 0 then .[-1].detail = $w.t else . end))
              })' <<< "$out" 2>/dev/null || printf '[]'
}

# _test_findings_about <findings_json> — the newline-separated union of every
# failure's points_at, or empty. Empty leaves `about` unset: a failure that
# points at no other file is routed by fault class, as before.
_test_findings_about() {
    jq -r '[.[].points_at[]] | unique | join("\n")' <<< "${1:-[]}" 2>/dev/null || true
}

# _test_findings_markdown <findings_json> — the "Failing files" section of the
# stage summary, or empty when nothing failed.
_test_findings_markdown() {
    local md
    md="$(jq -r '.[] | "- \(.file) — \(.reason)"
        + (if (.points_at | length) > 0 then "\n  - points at: " + (.points_at | join(", ")) else "" end)' \
        <<< "${1:-[]}" 2>/dev/null || true)"
    [[ -n "$md" ]] || return 0
    printf '## Failing files\n\n%s\n' "$md"
}

# _test_summary_head_v <var> <verdict> <passed> <failed> <exit_code> <findings_md>
# #2476 (ADR-064 §4): the summary's line — how many passed, or which files
# failed (the `- <file> — ` lines _test_findings_markdown writes) — read by the shell.
_test_summary_head_v() {
    local -n _tsh="$1"; local _v="$2" _p="${3:-}" _f="${4:-0}" _e="${5:-}" _md="${6:-}" _l _files=""
    if [[ "$_v" == pass ]]; then
        if [[ "$_p" =~ ^[0-9]+$ ]]; then _tsh="all ${_p} tests passed"; else _tsh="the suite passed"; fi
        return 0
    fi
    while IFS= read -r _l; do
        [[ "$_l" == "- "*" — "* ]] || continue
        _l="${_l#- }"; _files+="${_files:+, }${_l%% — *}"
    done <<< "$_md"
    if [[ -n "$_files" ]]; then _tsh="failed: ${_files}"
    elif [[ "$_f" =~ ^[1-9][0-9]*$ ]]; then _tsh="${_f} test(s) failed"
    else _tsh="the suite did not run to its end${_e:+ (exit ${_e})}"; fi
}
