#!/usr/bin/env bash
# plugins/tool/test/lib/report.sh — the suite's output, events, failures summary and timing (moved from plugin.sh, #2565:
# plugin.sh under 500 lines).
#
# Sourced by plugin.sh after its bootstrap. Sourced library: no set -euo.

[[ -n "${_ZBUILD_TEST_REPORT_LOADED:-}" ]] && return 0
_ZBUILD_TEST_REPORT_LOADED=1

# ─── _test_write_output_log <path> <raw_output> ─────────────────────────────
# The suite's raw output, sanitized, replaced each run (#2180). Bounded by
# ZBUILD_TEST_OUTPUT_MAX_BYTES (default 4 MiB): the TAIL is kept, because a
# suite that dies mid-way says why at the end, and the truncation is stated —
# a silently clipped log reads as a complete one. Best-effort throughout: a
# diagnostic artifact must never change the stage's verdict.
_test_write_output_log() {
    local path="${1:-}" raw="${2:-}"
    [[ -n "$path" ]] || return 0
    local cap="${ZBUILD_TEST_OUTPUT_MAX_BYTES:-4194304}"
    [[ "$cap" =~ ^[0-9]+$ ]] || cap=4194304
    mkdir -p "$(dirname "$path")" 2>/dev/null || true
    local clean
    if declare -F _zbuild_sanitize_test_output >/dev/null 2>&1; then
        clean="$(_zbuild_sanitize_test_output <<< "$raw" 2>/dev/null || printf '%s' "$raw")"
    else
        clean="$raw"
    fi
    local n=${#clean} body
    if (( n > cap )); then
        printf -v body '[… %s of %s bytes truncated — the tail is kept, it is where a dying suite says why]\n%s\n' \
            "$(( n - cap ))" "$n" "${clean: -$cap}"
    else
        body="$clean"$'\n'
    fi
    # Kept program output is masked as it is written (ADR-004 §6).
    declare -F zb_keep_output_text >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/secret-patterns.sh"
    zb_keep_output_text "$path" write "$body" || true
    return 0
}

# ─── _test_emit_io_end ───────────────────────────────────────────────────────
# #497: close the stage-io banner pair opened by stage_io_begin at the start of
# _test_run_inner. Computes wall duration from $t0_us, then calls stage_io_end
# with the derived one-line summary as --output. Best-effort — failures are
# swallowed so they can never destabilize the test verdict path. Skips entirely
# when seq is empty (begin was suppressed, e.g. no template destinations).
# Usage: _test_emit_io_end <seq> <t0_us> <verdict> <exit_code> <passed> <failed> <summary>
_test_emit_io_end() {
    local seq="$1" t0_us="$2" verdict="$3" exit_code="$4"
    local passed="$5" failed="$6" summary="$7"
    [[ -z "$seq" ]] && return 0
    local t1_us="${EPOCHREALTIME/./}"
    local dur_ms=$(( (10#${t1_us} - 10#${t0_us}) / 1000 ))
    (( dur_ms < 0 )) && dur_ms=0
    stage_io_end --stage test --kind command --seq "$seq" \
        --output "$summary" \
        --exit-code "$exit_code" \
        --duration-ms "$dur_ms" \
        --metadata "verdict=$verdict" \
        --metadata "passed=$passed" \
        --metadata "failed=$failed" \
        --metadata "exit_code=$exit_code" 2>/dev/null || true
    return 0
}

# ─── _test_emit_failures_summary (#511 F2, ADR-067 §8) ──────────────────────
# This stage's SUMMARY output. Written on EVERY terminal verdict — pass, fail
# and error alike — because §9 (amended #1988) makes absence illegitimate: "this
# stage ran and found nothing" and "this stage published nothing" are different
# facts, and if the file may be missing the pipeline cannot tell them apart. A
# summary states what the stage DID, not only what went wrong, so a passing run
# still reports the suite it ran and the counts it saw.
#
# This inverts the older #511 F2 "missing == empty" contract, and the clear-on-
# non-fail step it needed goes with it: when every run rewrites the file, a
# stale summary from a previous iter can no longer render as a current finding.
#
# Size cap: 8 KB (summaries are injected as prompt context and must stay small).
# When truncated, append a `[truncated]` marker so the reader knows the slice is
# partial.
#
# Usage: _test_emit_failures_summary <out_path> <verdict> <failed_count>
#                                    <exit_code> <failing> [passed_count] [findings_md]
# <failing>: the failed and not-built result lines, the build's output, or why
# the result is unusable.
_test_emit_failures_summary() {
    local out_path="$1" verdict="$2" failed_count="$3" exit_code="$4" failing="$5"
    local passed_count="${6:-}" findings_md="${7:-}"

    # ADR-078 §4: what failed is the result lines' — the failed and not-built
    # tests, or the build's output — never a scrape of the run's own output.
    local extracted=""
    [[ "$verdict" != "pass" ]] && extracted="${failing//$'\t'/ | }"

    mkdir -p "$(dirname "$out_path")" 2>/dev/null || true
    local tmp; tmp="$(mktemp "${out_path}.XXXXXX" 2>/dev/null || echo "${out_path}.tmp")"
    local _head; _test_summary_head_v _head "$verdict" "$passed_count" "$failed_count" "$exit_code" "$findings_md"
    {
        printf '# Test stage summary\n\n'
        printf -- '- %s\n' "$_head"
        # `--` is mandatory: bash's printf option-parses a format beginning with
        # `-` and dies with "invalid option". The group redirects stderr to
        # /dev/null, so without this the metadata lines vanished in silence —
        # every summary shipped as heading + body with no verdict or counts.
        printf -- '- verdict: %s\n' "$verdict"
        if [[ -n "$passed_count" ]]; then
            printf -- '- passed: %s\n' "$passed_count"
        fi
        printf -- '- failed: %s\n' "$failed_count"
        printf -- '- exit_code: %s\n\n' "$exit_code"
        if [[ "$verdict" == "pass" ]]; then
            printf 'The suite ran to completion with no failing assertions.\n'
        elif [[ -n "$extracted" ]]; then
            # $( ) strips the section's trailing newlines — restore the gap.
            [[ -n "$findings_md" ]] && printf '%s\n\n' "$findings_md"
            printf '## Failing tests\n\n'
            printf '```\n%s\n```\n' "$extracted"
        else
            printf 'The suite gave no failing test, so nothing more can be said\n'
            printf 'than the verdict above.\n'
        fi
    } > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }

    # 8 KB cap with truncation marker.
    local _max=8192
    local _bytes
    _bytes="$(wc -c 2>/dev/null < "$tmp" | tr -d ' ')"
    if [[ "$_bytes" =~ ^[0-9]+$ && "$_bytes" -gt "$_max" ]]; then
        local _tmp2; _tmp2="$(mktemp "${out_path}.XXXXXX" 2>/dev/null || echo "${out_path}.tmp2")"
        head -c "$_max" "$tmp" > "$_tmp2" 2>/dev/null
        printf '\n\n[truncated]\n' >> "$_tmp2"
        mv -f "$_tmp2" "$tmp"
    fi

    mv -f "$tmp" "$out_path" 2>/dev/null || rm -f "$tmp"
    return 0
}

# ─── _test_summarize_timing (#1058 Phase A) ──────────────────────────────────
# _test_timing_mark_run <log> <mode> <bytes_before> (#2167) — after a run,
# label the rows it appended with a `run <n> <mode>` line above them. A run
# that appended nothing (a suite that writes no timing) leaves the log alone,
# so a run with no measurements adds no artifact.
_test_timing_mark_run() {
    local log="$1" mode="${2:-full}" before="${3:-0}" n=0 tmp
    [[ -f "$log" ]] || return 0
    [[ "$before" =~ ^[0-9]+$ ]] || before=0
    local after; after="$(wc -c 2>/dev/null < "$log" | tr -d ' ')"
    [[ "$after" =~ ^[0-9]+$ && "$after" -gt "$before" ]] || return 0
    n="$(grep -c '^run ' "$log" 2>/dev/null || true)"; [[ "$n" =~ ^[0-9]+$ ]] || n=0
    tmp="$(mktemp "${log}.XXXXXX" 2>/dev/null)" || return 0
    {
        [[ "$before" -gt 0 ]] && head -c "$before" "$log"
        printf 'run %d %s\n' "$((n + 1))" "$mode"
        tail -c +"$((before + 1))" "$log"
    } > "$tmp" 2>/dev/null && mv -f "$tmp" "$log" || rm -f "$tmp"
    return 0
}

# Parse a run-tests.sh timing log into a compact JSON object for test-output.json.
# #2167: the log holds every run's block; the summary describes the LAST one.
# The log holds two line kinds (whitespace-separated):
#   tier <ms> <name>
#   file <ms> <path>
# Emits a JSON object:
#   { "tiers": {"<name>": <total_ms>, ...},
#     "slowest_files": [ {"file": "<path>", "ms": <ms>}, ... (top 10) ] }
# Per-tier value SUMS all `tier` lines for that name (a tier may run more than
# once across --tier all paths). slowest_files is the top-10 `file` lines by ms,
# descending. Emits nothing (return 1) when the log is absent/empty/unparseable,
# so the caller omits the `timing` field entirely rather than writing `null`.
# Usage: _test_summarize_timing <timing_log_path>
_test_summarize_timing() {
    local log="$1"
    [[ -n "$log" && -s "$log" ]] || return 1
    local _out
    _out="$(awk '
        $1 == "run" { delete tier; n = 0; have = 0; next }
        $1 == "tier" && $2 ~ /^[0-9]+$/ { tier[$3] += $2; have = 1 }
        $1 == "file" && $2 ~ /^[0-9]+$/ {
            # path may contain spaces: rejoin fields 3..NF
            p = $3
            for (i = 4; i <= NF; i++) p = p " " $i
            fms[++n] = $2; fpath[n] = p; have = 1
        }
        END {
            if (!have) exit 1
            # jq -n consumes this as two streams via --slurpfile-style stdin?
            # Simpler: emit TSV the jq filter below reshapes. tier rows first.
            for (t in tier) printf "T\t%s\t%d\n", t, tier[t]
            for (i = 1; i <= n; i++) printf "F\t%s\t%d\n", fpath[i], fms[i]
        }
    ' "$log" 2>/dev/null)" || return 1
    [[ -n "$_out" ]] || return 1

    printf '%s\n' "$_out" | jq -Rn '
        [inputs | split("\t")] as $rows
        | {
            tiers: ( [ $rows[] | select(.[0] == "T") | {key: .[1], value: (.[2]|tonumber)} ] | from_entries ),
            slowest_files: ( [ $rows[] | select(.[0] == "F") | {file: .[1], ms: (.[2]|tonumber)} ]
                             | sort_by(-.ms) | .[0:10] )
          }
    ' 2>/dev/null || return 1
}
