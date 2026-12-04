#!/usr/bin/env bash
# plugins/tool/test/lib/own-checks.sh — test checks its own run (#2372, ADR-040,
# ADR-068).
#
# After the suite, test runs the checks that were stages of their own: the
# acceptance contract (lib/acceptance-check.sh), and that the assertion files are the ones their
# author wrote. test has no model to go back to: its one outcome is fail when any
# check fails, and the build loop goes round. Each check's numbered findings stay
# in that check's own result (#2428); test's result names the check in its reason.
#
# Sourced by plugin.sh after its bootstrap. Sourced library: no set -euo.

[[ -n "${_ZBUILD_TEST_OWN_CHECKS_LOADED:-}" ]] && return 0
_ZBUILD_TEST_OWN_CHECKS_LOADED=1
# shellcheck source=../../../../scripts/lib/stage-handoff.sh
declare -F stage_findings_route_each >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-handoff.sh"
# #2574 (ADR-068 §5): the code test's findings' ids take (TEFND).
[[ -n "${_TEST_FCODE:-}" ]] || { _TEST_FCODE=""; zb_finding_code_v _TEST_FCODE "${BASH_SOURCE[0]%/*}/../manifest.yaml"; }

# _test_assertion_fingerprints <repo_root>
# The assertion files' fingerprints are found by what they are, never by which
# stage wrote them: any earlier output whose result carries data.testfiles (a
# path → content hash map) is one. Each file whose content no longer matches is
# a finding. Sets _TEST_FP_FINDINGS (and the file each is about, _TEST_FP_FILES;
# every file whose fingerprint was checked, _TEST_FP_CHECKED),
# and _TEST_FP_FOUND=1 when any fingerprint
# was given. rc 0.
_test_assertion_fingerprints() {
    local repo="$1" f p want got
    _TEST_FP_FINDINGS=(); _TEST_FP_FILES=(); _TEST_FP_CHECKED=(); _TEST_FP_FOUND=0
    [[ -s "${ZBUILD_STAGE_INPUTS:-}" ]] || return 0
    while IFS= read -r f; do
        [[ "$f" == *.json && -s "$f" ]] || continue
        while IFS=$'\t' read -r p want; do
            [[ -n "$p" ]] || continue
            _TEST_FP_FOUND=1
            got="$(git -C "$repo" hash-object -- "$p" 2>/dev/null || printf 'ABSENT')"
            _TEST_FP_CHECKED+=("$p")
            [[ "$got" == "$want" ]] && continue
            _TEST_FP_FINDINGS+=("$p was changed after its tests were written; the version its author wrote is restored before the next build")
            _TEST_FP_FILES+=("$p")
        done < <(jq -r '(.data.testfiles // {}) | to_entries[]? | select(.value | type == "string") | "\(.key)\t\(.value)"' "$f" 2>/dev/null || true)
    done < <(jq -r '.inputs // {} | .[] | if type == "array" then .[] else . end | select(type == "string")' "$ZBUILD_STAGE_INPUTS" 2>/dev/null || true)
    return 0
}

# _test_last_run_rows_v <var> <timing_log> — the rows of its latest full run
# (`run N full`): the log keeps every run of the issue, and only the latest says
# how fast a file is now (#2677: a file made fast again closes its record); a
# narrowed run times only the files it chose, so it sets no bar. A log with no
# run line is one full run.
_test_last_run_rows_v() {
    local -n _tlr="$1"; local _l _cur="" _full=1
    _tlr=""
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "run "* ]]; then
            (( _full )) && _tlr="$_cur"
            _cur=""; [[ "$_l" =~ ^run\ [0-9]+\ full$ ]] && _full=1 || _full=0
        else _cur+="$_l"$'\n'; fi
    done < "$2"
    (( _full )) && _tlr="$_cur"
    return 0
}

# _test_slow_files <repo_root> <timing_log>
# A test file this change added or changed that takes more than twice the
# slowest file the change did not touch, and over a minute, is a finding: on
# #1754's run a new file took 210 s against 72 s, and every re-run of it by the
# acceptance check went past its limit. The two are measured in the same run,
# so a slow runner slows both. The timing log (`file <ms> <path>`) names files
# under the run's staging copy, so files match on their repo-relative suffix.
# No untouched file measured (a targeted re-run): nothing to compare. Sets
# _TEST_SLOW_FINDINGS, and the file each is about in _TEST_SLOW_FILES; the
# changed files the latest run timed against an untouched one in
# _TEST_SLOW_TIMED. rc 0.
_test_slow_files() {
    local repo="$1" log="$2" base kind ms path f
    _TEST_SLOW_FINDINGS=(); _TEST_SLOW_FILES=(); _TEST_SLOW_TIMED=()
    [[ -s "$log" ]] || return 0
    local factor="${ZBUILD_TEST_SLOW_FACTOR:-2}" floor_s="${ZBUILD_TEST_SLOW_FLOOR_S:-60}"
    [[ "$factor" =~ ^[1-9][0-9]*$ ]] || factor=2
    [[ "$floor_s" =~ ^[0-9]+$ ]] || floor_s=60
    base="$(zbuild_resolve_merge_base "$repo" 2>/dev/null || true)"
    [[ -n "$base" ]] || return 0
    local -A changed=()
    while IFS= read -r f; do [[ -n "$f" ]] && changed[$f]=1; done \
        < <(git -C "$repo" diff --name-only "$base" -- 2>/dev/null; git -C "$repo" ls-files --others --exclude-standard 2>/dev/null)
    local -a mine=()
    local top_ms=0 top_path="" _rows="" entry
    _test_last_run_rows_v _rows "$log"   # in this shell: no subshell (ADR-065)
    while read -r kind ms path; do
        [[ "$kind" == file && "$ms" =~ ^[0-9]+$ && -n "$path" ]] || continue
        local rel="" c
        for c in "${!changed[@]}"; do [[ "$path" == "$c" || "$path" == */"$c" ]] && { rel="$c"; break; }; done
        if [[ -n "$rel" ]]; then
            mine+=("$ms $rel")
        elif (( ms > top_ms )); then
            top_ms=$ms; top_path="$path"
        fi
    done <<< "$_rows"
    (( top_ms > 0 )) || return 0
    # The changed files this latest run timed, against an untouched one: only
    # their records can close (#2677).
    for entry in ${mine[@]+"${mine[@]}"}; do _TEST_SLOW_TIMED+=("${entry#* }"); done
    local top_rel="$top_path" top_s=$(( (top_ms + 500) / 1000 )) m_s
    [[ "$top_path" =~ ^/.*/((tests|plugins|scripts|core)/.*)$ ]] && top_rel="${BASH_REMATCH[1]}"
    for entry in ${mine[@]+"${mine[@]}"}; do
        ms="${entry%% *}"; path="${entry#* }"
        (( ms > top_ms * factor && ms > floor_s * 1000 )) || continue
        m_s=$(( (ms + 500) / 1000 ))
        _TEST_SLOW_FINDINGS+=("$path took ${m_s} s — more than ${factor} times the slowest test file this change did not touch ($top_rel, ${top_s} s): make it, or the code it runs, faster")
        _TEST_SLOW_FILES+=("$path")
    done
    return 0
}

# _test_own_checks <stage> <state_file> <output_json> <repo_root>
# Runs the checks and folds them into test's one result (<output_json>). A run
# that did not finish keeps its own word; a check that could not run says how.
_test_own_checks() {
    local stage="$1" state_file="$2" out="$3" repo="$4"
    local art; art="$(dirname "$out")"
    local own; own="$(jq -r '.outcome // empty' "$out" 2>/dev/null || true)"
    case "$own" in pass|fail) ;; *) return 0 ;; esac

    ( cd "$repo" 2>/dev/null && acceptance_gate_run "$stage" "$state_file" ) >/dev/null 2>&1 || true
    _test_assertion_fingerprints "$repo"

    local -a why=()
    local outcome="$own" r o
    # One check since #2556 removed the shape floor; the loop keeps its shape.
    # shellcheck disable=SC2066
    for r in "$art/acceptance-gate-result.json:the acceptance check"; do
        local f="${r%%:*}" name="${r#*:}"
        o="$(jq -r '.outcome // empty' "$f" 2>/dev/null || true)"
        case "$o" in
            pass) ;;
            fail)
                [[ "$outcome" == pass || "$outcome" == fail ]] && outcome=fail
                why+=("$name failed: $(jq -r '.reason // ""' "$f" 2>/dev/null)")
                # #2428 (ADR-071 §2): a finding lives in one output — the
                # check's own result, whose topic decides who reads it. A
                # check that failed with no findings gets its reason as one;
                # #2569 (review): it does not say what must change, so it goes
                # to every stage that can change something.
                if [[ "$(jq -r '(.data.findings // []) | length' "$f" 2>/dev/null)" == 0 ]]; then
                    local fj1 tmp1
                    local _fn1="${f##*/}"; _fn1="${_fn1%-result.json}"
                    fj1="$(printf 'design-findings,test-findings,code-findings\t%s failed: %s\n' "$name" "$(jq -r '(.reason // "") | gsub("[\r\n]+"; " ")' "$f" 2>/dev/null)" | stage_findings_route_each "$art" "$_fn1" design-findings "$_TEST_FCODE")"
                    tmp1="$(jq --argjson f "${fj1:-[]}" '.data = ((.data // {}) + {findings: $f})' "$f" 2>/dev/null)" \
                        && printf '%s\n' "$tmp1" | atomic_write "$f" || true
                fi ;;
            "") outcome=broken; why+=("$name wrote no result") ;;
            *)  # A check that could not run says how; it is never a pass.
                [[ "$outcome" == pass || "$outcome" == fail ]] && outcome="$o"
                why+=("$name could not run ($o): $(jq -r '.reason // ""' "$f" 2>/dev/null)") ;;
        esac
    done
    if [[ ${#_TEST_FP_FINDINGS[@]} -gt 0 ]]; then
        [[ "$outcome" == pass || "$outcome" == fail ]] && outcome=fail
        why+=("assertion files were changed after their tests were written")
    fi
    _test_slow_files "$repo" "$art/test-timing.log"
    if [[ ${#_TEST_SLOW_FINDINGS[@]} -gt 0 ]]; then
        [[ "$outcome" == pass || "$outcome" == fail ]] && outcome=fail
        why+=("a test file this change added or changed is far slower than the rest of the suite")
    fi

    # No fingerprints given: nothing to compare — a warning, never a failure.
    local _note=""
    if [[ $_TEST_FP_FOUND -eq 0 ]]; then
        _note="the assertions were not fingerprinted, so changes to them were not checked"
        emit_event "test.assertions.unchecked" "stage=$stage" 2>/dev/null || true
    fi

    local tmp reason
    # #2677 (ADR-077): the suite's failing checks and these checks' findings are
    # records in test's own records file, which every stage that sees findings
    # is shown. One that cannot be written says so in the result's reason.
    local _rrc=0 _rmsg="" _rterm=0
    # What the library says goes to the run's runtime folder, not the outputs.
    local _rerr="${art%/*}/runtime/test-records.err"
    [[ -d "${art%/*}/runtime" ]] || mkdir -p "${art%/*}/runtime" 2>/dev/null || _rerr=/dev/null
    _test_records_write "$stage" "$art" "$out" 2> "$_rerr" || _rrc=$?
    if (( _rrc )); then
        [[ "$outcome" == pass || "$outcome" == fail ]] && outcome=fail
        [[ -r "$_rerr" ]] && { IFS= read -r -d '' _rmsg < "$_rerr" || true; }
        why+=("$(zb_rec_status_line "$_rrc" "$art/test-records.json" "$stage" "$_rmsg")")
        # A file it cannot use is not build's to fix: the run stops, said why.
        (( _rrc == 2 )) && _rterm=1
    fi
    # A check's failure the loop cannot fix (a malformed contract) still ends
    # the run: the engine reads `severity: terminal` on a member's result, so
    # test carries it from the acceptance check.
    if [[ "$outcome" == fail ]] && { (( _rterm )) || [[ "$(jq -r '.severity // empty' "$art/acceptance-gate-result.json" 2>/dev/null)" == terminal ]]; }; then
        tmp="$(jq '. + {severity: "terminal"}' "$out" 2>/dev/null)" && printf '%s\n' "$tmp" | atomic_write "$out" || true
    fi
    if [[ "$outcome" != "$own" || ${#why[@]} -gt 0 ]]; then
        reason="$(jq -r '.reason // ""' "$out" 2>/dev/null)"
        [[ ${#why[@]} -gt 0 ]] && reason="${reason:+$reason; }$(IFS=';'; printf '%s' "${why[*]}")"
        stage_result_add "$out" "$outcome" "$reason" >/dev/null 2>&1 || true
    fi
    local summ="$art/test-failures-summary.md"
    if [[ -n "$_note" || ${#why[@]} -gt 0 ]]; then
        {
            [[ ${#why[@]} -gt 0 ]] && { printf '\n## The checks of this run\n'; printf -- '- %s\n' "${why[@]}"; }
            [[ -n "$_note" ]] && printf '\nNote: %s.\n' "$_note"
        } >> "$summ" 2>/dev/null || true
    fi
    return 0
}
