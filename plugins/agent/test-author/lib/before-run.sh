#!/usr/bin/env bash
# plugins/agent/test-author/lib/before-run.sh — test-author's own script runs
# the test files its model call created or changed on the code from before this
# change, and lists which requirements each test file already covers (#2445,
# ADR-068 §4).
#
# The model writes tests and runs nothing but a test file of its own it is told
# fails (#2506); whether a test fails where it must is measured here, never
# taken from the model. A [code] requirement's test must
# fail on that code; one that passes there, or one with no result there, is a
# finding — and only findings send the model round again. The files run with
# the repository's run_some, and a SPEC's result is read from the repository's
# result lines (ADR-078 §5), never from a file's output or exit code.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_TA_BEFORE_RUN_LOADED:-}" ]] && return 0
_ZBUILD_TA_BEFORE_RUN_LOADED=1

# #2010: zbuild_engine_tmpdir names where engine code writes temp files.
if ! declare -F zbuild_engine_tmpdir >/dev/null 2>&1; then
    # shellcheck source=../../../../scripts/lib/helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../../scripts/lib/helpers.sh"
fi

# _ta_testfile_sums_v <var> <design_md> <repo> — "<file>\t<cksum|absent>" for
# every test file holding a SPEC's tag (#2508: found by tag, never named by
# design), taken before and after the model call.
_ta_testfile_sums_v() {
    local -n _tts="$1"; _tts=""
    local tf sum
    while IFS= read -r tf; do
        # Only a path inside the repository is ever summed, copied or run
        # (review on #2446): the same rule design's checks apply.
        [[ -n "$tf" && "$tf" != /* && "/$tf/" != *"/../"* ]] || continue
        if [[ -f "$3/$tf" ]]; then sum="$(cksum 2>/dev/null < "$3/$tf" || printf 'absent')"; else sum="absent"; fi
        _tts+="$tf"$'\t'"$sum"$'\n'
    done < <(acceptance_list_testfiles "$2" 2>/dev/null || true)
}

# _ta_written_list <design_md> <repo> [needed ids] — for the prompt: each test
# file and the requirements of this contract whose tag it already holds, then
# the needed ones no file holds yet (#2506: a gap shown only by its absence
# was missed).
_ta_written_list() {
    local design="$1" repo="$2" tf sid have found=" " missing=""
    while IFS= read -r tf; do
        [[ -n "$tf" && "$tf" != /* && "/$tf/" != *"/../"* ]] || continue
        have=""
        if [[ -f "$repo/$tf" ]]; then
            while IFS= read -r sid; do
                [[ -n "$sid" ]] || continue
                local -a _brt=(); acceptance_spec_tags_v _brt "$sid"
                grep -qF "${_brt[@]/#/-e}" "$repo/$tf" 2>/dev/null && { have+="${have:+, }$sid"; found+="$sid "; }
            done < <(acceptance_list_spec_ids "$design" 2>/dev/null || true)
        fi
        printf -- '- %s: %s\n' "$tf" "${have:-none yet}"
    done < <(acceptance_list_testfiles "$design" 2>/dev/null || true)
    for sid in ${3:-}; do
        [[ "$found" == *" $sid "* ]] || missing+="${missing:+, }$sid"
    done
    printf 'Not written yet: %s\n' "${missing:-none}"
}

# _ta_fail_said_v <var> <lines> <sid> <file> — what the file's failed lines for
# the SPEC said, and the file's own failed line: a file that died says why there.
_ta_fail_said_v() {
    local -n _tfs="$1"; local st f id m t hit
    local -a mk=(); acceptance_spec_tags_v mk "$3"
    _tfs=""
    while IFS=$'\t' read -r st f id m || [[ -n "$st" ]]; do
        [[ "$f" == "$4" && ( "$st" == failed || "$st" == not-built ) ]] || continue
        if [[ "$id" != "$4" ]]; then
            hit=0; for t in "${mk[@]}"; do [[ "$id" == *"$t"* ]] && { hit=1; break; }; done
            (( hit )) || continue
        fi
        _tfs+="${_tfs:+; }$id${m:+: $m}"
    done < "$2"
    (( ${#_tfs} <= 600 )) || _tfs="${_tfs:0:600}…"
}

# _ta_before_run <design_md> <repo> <sums_before> — sets _TA_BEFORE_FINDINGS:
# what running the changed test files on the code from before this change found.
# A file the last round found something in is run again even if the call left
# it as it was: an open finding is not closed by silence.
_TA_BEFORE_OPEN=""
_ta_before_run() {
    local design="$1" repo="$2" before="$3"
    _TA_BEFORE_FINDINGS=(); _TA_BEFORE_RAN=(); _TA_BEFORE_LISTED=(); _TA_REC_FILE=()
    local after tf sum was
    local -a changed=()
    local -A _brf=()
    _ta_testfile_sums_v after "$design" "$repo"
    acceptance_spec_files_v _brf "$design" "$repo"
    while IFS=$'\t' read -r tf sum; do
        [[ -n "$tf" && "$sum" != absent ]] || continue
        _TA_BEFORE_LISTED+=("$tf")
        was=""
        while IFS=$'\t' read -r _bf _bs; do [[ "$_bf" == "$tf" ]] && { was="$_bs"; break; }; done <<< "$before"
        if [[ "$sum" != "$was" || $'\n'"$_TA_BEFORE_OPEN" == *$'\n'"$tf"$'\n'* ]]; then changed+=("$tf"); fi
    done <<< "$after"
    _TA_BEFORE_OPEN=""
    [[ ${#changed[@]} -gt 0 ]] || return 0

    local base; base="$(zbuild_resolve_merge_base "$repo" 2>/dev/null || true)"
    [[ -n "$base" ]] || return 0
    # ADR-078 §5: the files run with the repository's own commands; commands it
    # cannot use are said of each file.
    local wt rr=0
    zb_repo_tests_load "$repo" || rr=3
    wt="$(mktemp -d "$(zbuild_engine_tmpdir)/zb-ta-before.XXXXXX")" || return 0
    if ! git -C "$repo" worktree add --detach "$wt" "$base" >/dev/null 2>&1; then
        rm -rf "${wt:?}"; return 0
    fi
    local lines log sid st v _nf _said
    local -a ran=() _mk=()
    # Every file the branch added or changed in the test folders goes too: a
    # test sources helpers this try left as they were (#2830).
    local -a _bcp=() _cp=(); local -A _cpd=()
    zb_test_folder_branch_files_v _bcp "$repo"
    for tf in "${changed[@]}" ${_bcp[@]+"${_bcp[@]}"}; do
        [[ -z "${_cpd[$tf]:-}" && "$tf" != /* && "$tf" != -* && "/$tf/" != *"/../"* && -f "$repo/$tf" ]] || continue
        _cpd[$tf]=1; _cp+=("$tf")
    done
    # One copy for every file (two processes); a file that did not arrive is not run.
    (( ${#_cp[@]} )) && { tar -C "$repo" -cf - "${_cp[@]}" | tar -C "$wt" -xf -; } 2>/dev/null
    for tf in "${changed[@]}"; do [[ -f "$wt/$tf" && -n "${_cpd[$tf]:-}" ]] && ran+=("$tf"); done
    lines="$(mktemp "$(zbuild_engine_tmpdir)/zb-ta-lines.XXXXXX")" && log="$(mktemp "$(zbuild_engine_tmpdir)/zb-ta-run.XXXXXX")" || ran=()
    if [[ ${#ran[@]} -gt 0 && "$rr" -eq 0 ]]; then
        acceptance_spec_run "$wt" "$lines" "$log" \
            "$(_acceptance_files_timeout "${ZBUILD_NEGCTL_TIMEOUT:-60}" "${ran[@]}")" "${ran[@]}" || rr=$?
    fi
    for tf in ${ran[@]+"${ran[@]}"}; do
        _nf=${#_TA_BEFORE_FINDINGS[@]}
        # #2677: only a file run this try closes its records (records.sh).
        _TA_BEFORE_RAN+=("$tf")
        if [[ "$rr" -eq 3 ]]; then
            _TA_BEFORE_FINDINGS+=("$tf was not run: $ZB_RT_PROBLEM")
        elif [[ "$rr" -eq 1 ]]; then
            _TA_BEFORE_FINDINGS+=("$tf gave no usable result on the code from before this change: $ACC_RUN_PROBLEM")
        else
            while IFS= read -r sid; do
                [[ -n "$sid" ]] || continue
                [[ " ${_brf[$sid]:-} " == *" $tf "* ]] || continue
                st="$(acceptance_spec_status "$design" "$sid" 2>/dev/null || true)"
                acceptance_spec_result_v v "$lines" "$sid" "$tf" "$rr"
                if [[ "$v" == interrupted ]]; then
                    _TA_BEFORE_FINDINGS+=("$sid: $tf gave no result for it on the code from before this change — the run was stopped before its end")
                elif [[ "$v" == failed && "$st" == "done" ]]; then
                    # #2517: the old code is said to do it, so its test passes there.
                    _ta_fail_said_v _said "$lines" "$sid" "$tf"
                    _TA_BEFORE_FINDINGS+=("$sid: $tf fails on the code from before this change, which the design says already does this — the test or the [done] is wrong${_said:+. It said: $_said}")
                elif [[ "$v" == passed && "$st" != no-code && "$st" != "done" ]]; then
                    _TA_BEFORE_FINDINGS+=("$sid: $tf passes on the code from before this change — a requirement that needs code must have a test that fails there")
                elif [[ "$v" == skipped ]]; then
                    _TA_BEFORE_FINDINGS+=("$sid: $tf gave no result for it on the code from before this change — its tests were skipped")
                elif [[ "$v" == untested ]]; then
                    acceptance_spec_tags_v _mk "$sid"
                    local _mks="${_mk[*]}"
                    _TA_BEFORE_FINDINGS+=("$sid: $tf gave no result for it on the code from before this change — no test's id holds ${_mks// / or }")
                fi
            done < <(acceptance_list_spec_ids "$design" 2>/dev/null || true)
        fi
        local _bi; for (( _bi = _nf; _bi < ${#_TA_BEFORE_FINDINGS[@]}; _bi++ )); do _TA_REC_FILE["${_TA_BEFORE_FINDINGS[$_bi]}"]="$tf"; done
        (( ${#_TA_BEFORE_FINDINGS[@]} > _nf )) && _TA_BEFORE_OPEN+="$tf"$'\n'
    done
    rm -f "${lines:-}" "${log:-}" "${lines:+$lines.rc}"
    git -C "$repo" worktree remove --force "$wt" >/dev/null 2>&1 || true
    rm -rf "${wt:?}" 2>/dev/null || true
    return 0
}

# _ta_tag_shape <design_md> <repo> — sets _TA_TAG_FINDINGS (#2554, ADR-069): on
# the lines this branch added to its test files (ADR-069 §3, the same lines
# the stale-tag step reads), text shaped like a tag for more than one SPEC —
# `[DSCLA-1/5]`, `[DSCLA-1, DSCLA-5]` — and two tags side by side in one label.
# Text that only mentions an id (`[[ $id == X-1 ]]`, `'\[X-1\]'`, JSON) is not
# shaped like a tag and is left alone. At most 10 findings, then a count.
_ta_tag_shape() {
    local design="$1" repo="$2" ids="" id issue="${ZBUILD_ISSUE:-}" tf line n=0 extra=0
    _TA_TAG_FINDINGS=()
    while IFS= read -r id; do [[ -n "$id" ]] && ids+="${ids:+ }$id"; done \
        < <(acceptance_list_spec_ids "$design" 2>/dev/null || true)
    [[ -n "$ids" ]] || return 0
    # The tag reader's own rule: this issue's [#<n>/<id>] only for a real issue.
    [[ "$issue" =~ ^[1-9][0-9]*$ ]] || issue=""
    local -A _tsl=()
    if [[ "${_TA_BRANCH_LINES_REPO:-}" == "$repo" ]]; then
        for tf in "${!_TA_BRANCH_LINES[@]}"; do _tsl[$tf]="${_TA_BRANCH_LINES[$tf]}"; done
    else
        zb_test_folder_branch_lines_v _tsl "$repo"
    fi
    # The files in a fixed order, so the findings are the same each try.
    local -a order=(); local i
    for tf in "${!_tsl[@]}"; do
        i=${#order[@]}
        while (( i > 0 )) && [[ "${order[i-1]}" > "$tf" ]]; do order[i]="${order[i-1]}"; i=$((i - 1)); done
        order[i]="$tf"
    done
    for tf in ${order[@]+"${order[@]}"}; do
        [[ -f "$repo/$tf" ]] || continue
        while IFS= read -r line; do
            [[ -n "$line" ]] || continue
            if (( n < 10 )); then _TA_TAG_FINDINGS+=("$line"); n=$((n + 1)); else extra=$((extra + 1)); fi
        done < <(LC_ALL=C awk -v ids="$ids" -v issue="$issue" -v f="$tf" -v lines=" ${_tsl[$tf]} " '
            BEGIN {
                all = (lines ~ / all /)
                k = split(ids, a, " ")
                for (i = 1; i <= k; i++) { ok[a[i]] = 1; alt = alt (alt ? "|" : "") a[i] }
                bad = "^(#[0-9]+/)?(" alt ")[/, ][A-Za-z0-9#/, -]*$"
            }
            function valid(c,    r) {
                if (c in ok) return 1
                if (issue != "" && index(c, "#" issue "/") == 1) { r = substr(c, length(issue) + 3); return (r in ok) }
                return 0
            }
            !all && index(lines, " " FNR " ") == 0 { next }
            {
                rest = $0; prev = ""
                while (match(rest, /\[[^][]*\]/)) {
                    t = substr(rest, RSTART, RLENGTH); c = substr(t, 2, RLENGTH - 2)
                    v = valid(c); side = (substr(rest, 1, RSTART - 1) ~ /^[ \t]*$/)
                    if (v && prev != "" && side)
                        printf "%s line %d holds two tags (%s, %s) — one tag per line: write the assertion once for each SPEC\n", f, FNR, prev, t
                    if (!v && c ~ bad)
                        printf "%s line %d: %s is not a tag — a tag names one SPEC: [<id>]. An assertion that proves two SPECs is written twice, one line per SPEC, each with its own tag\n", f, FNR, t
                    prev = v ? t : ""
                    rest = substr(rest, RSTART + RLENGTH)
                }
            }' "$repo/$tf" 2>/dev/null)
    done
    (( extra > 0 )) && _TA_TAG_FINDINGS+=("and $extra more lines like these in the test files — fix each the same way")
    return 0
}

# shellcheck source=../../../../scripts/lib/lint-test-real-tree.sh
declare -F zb_lint_real_tree_lines_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/lint-test-real-tree.sh"
# Found now, while the try can fix it, not by the suite's lint later (ADR-012 §3); reuses the stale-tag step's diff.
_ta_real_tree() {
    local repo="$1" tf l lines; local -A _tsl=()
    _TA_TREE_FINDINGS=()
    if [[ "${_TA_BRANCH_LINES_REPO:-}" == "$repo" ]]; then
        for tf in "${!_TA_BRANCH_LINES[@]}"; do _tsl[$tf]=1; done
    else
        zb_test_folder_branch_lines_v _tsl "$repo"
    fi
    for tf in "${!_tsl[@]}"; do
        [[ "$tf" == *-test.sh && -f "$repo/$tf" ]] || continue
        zb_lint_real_tree_lines_v lines "$repo/$tf"
        for l in $lines; do
            _TA_TREE_FINDINGS+=("$tf line $l runs a lint over the real checkout — a test runs a lint only on fixtures of its own; npm run lint runs each lint over the tree")
        done
    done
    return 0
}

# shellcheck source=../../../../scripts/lib/secret-patterns.sh
declare -F zbuild_scan_secret_content >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/secret-patterns.sh"
# _ta_secrets <repo> — sets _TA_SECRET_FINDINGS: a secret-like value on a line
# the branch added to the test folders, or a .env file there, found by the
# stage that can fix it. It runs build's own scan (secret-patterns.sh) on the
# test folders as they stand against the merge base — what build's scan read
# before it left them out — files not committed yet included. With no merge
# base it scans none: build's scan then keeps the test folders (ADR-069 §4,
# §5). A diff it could not read returns 1, why in _TA_SECRET_ERR.
# shellcheck disable=SC2034  # the ZB_SECRET_* settings are read by zbuild_secret_scan_diff
_ta_secrets() {
    local repo="$1" base g f l r dt; local -a globs=() d=(-c color.ui=never -c core.quotePath=false diff
        --no-color --no-ext-diff --no-textconv --no-renames -a --src-prefix=a/ --dst-prefix=b/)
    local -A seen=()
    _TA_SECRET_FINDINGS=() _TA_SECRET_ERR=""
    zbuild_resolve_merge_base_v base "$repo" 2>/dev/null || true
    [[ -n "$base" ]] || return 0
    zb_test_path_globs_v g "$repo"; read -ra globs <<< "$g"
    (( ${#globs[@]} )) || return 0
    # git's messages kept apart from the diff: a warning cannot break a line
    # of it, and the reason holds git's words, none of the diff.
    local ef="${ZBUILD_STAGE_SCRATCH:-${TMPDIR:-/tmp}}/test-author-secrets.err" e=""
    # Plain pathspecs: their * crosses a /, as the globs' does in bash.
    if ! dt="$(git -C "$repo" "${d[@]}" "$base" -- "${globs[@]}" 2>"$ef")" \
        || ! dt+=$'\n'"$(_ta_untracked_diff "$repo" "${globs[@]}" 2>"$ef")"; then
        IFS= read -r -d '' e < "$ef" || true
        _TA_SECRET_ERR="its secret scan could not read the branch's change: ${e//$'\n'/ }"
        _TA_SECRET_ERR="${_TA_SECRET_ERR:0:400}"; return 1
    fi
    ZB_SECRET_SKIP_GLOBS=(); ZB_SECRET_KEEP=(); ZB_SECRET_ONLY_GLOBS=("${globs[@]}")
    while IFS=$'\t' read -r f l r; do
        [[ -n "$f" && -z "${seen["$f"$'\t'"$l"$'\t'"$r"]:-}" ]] || continue
        seen["$f"$'\t'"$l"$'\t'"$r"]=1
        if [[ "$r" == env_file ]]; then
            _TA_SECRET_FINDINGS+=("$f is a .env secrets file — a test writes such a file at run time, in a temp folder of its own")
        else
            _TA_SECRET_FINDINGS+=("$f line $l holds a secret-like value ($r) — a test builds a fake secret at run time from pieces, or its line carries the comment secret-scan:allow")
        fi
    done < <(zbuild_secret_scan_diff <<< "$dt")
    ZB_SECRET_ONLY_GLOBS=()
    return 0
}

# _ta_untracked_diff <repo> <glob>... — each untracked file in the test
# folders, as a diff that adds it whole; 1 when one cannot be listed or read.
_ta_untracked_diff() {
    local repo="$1" f l; shift
    local lf="${ZBUILD_STAGE_SCRATCH:-${TMPDIR:-/tmp}}/test-author-untracked.lst"
    git -C "$repo" ls-files -o --exclude-standard -z -- "$@" > "$lf" || return 1
    while IFS= read -r -d '' f; do
        [[ -f "$repo/$f" ]] || continue
        [[ -r "$repo/$f" ]] || { printf '%s cannot be read\n' "$f" >&2; return 1; }
        printf 'diff --git a/%s b/%s\nnew file mode 100644\n@@ -0,0 +1 @@\n' "$f" "$f"
        while IFS= read -r l || [[ -n "$l" ]]; do printf '+%s\n' "$l"; done < "$repo/$f"
    done < "$lf"
}
