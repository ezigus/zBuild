#!/usr/bin/env bash
# plugins/tool/test/lib/already-failing.sh — a failing test file that already
# fails on the starting code is not this change's (#2591, ADR-021 §4).
#
# #2532 runs 45017980554 (C7) and 45102665787 (RG9): a test outside the change
# failed every round, no stage could fix it, and the cycle ran out of rounds.
# Only a file the branch did not change is checked, so a test this branch wrote
# or edited never hides behind an old failure. Runs only when a file failed.

# _test_af_ids_v <set> <lines> <file> — the ids of <file>'s failed and not-built tests in <lines>.
_test_af_ids_v() {
    local -n _tai="$1"; local st f id _r
    _tai=()
    [[ -f "$2" ]] || return 0
    while IFS=$'\t' read -r st f id _r || [[ -n "$st" ]]; do
        [[ "$f" == "$3" && ( "$st" == failed || "$st" == not-built ) ]] && _tai["$id"]=1
    done < "$2"
}

# _test_already_failing_v <array> <staging> <repo_root> <pid_file> <pgid_file>
#   <failing files, one per line> <result lines> — the failing files whose
# failing tests (ADR-078 §4) all fail on the merge base too. Each file is run
# alone, with the repository's own commands, on a copy of <staging> set to the
# base the same way (so the files git ignores are there too). A file whose run
# on the base gives no usable result is not excused. <staging>-base is removed
# here and by the stage's RETURN trap.
_test_already_failing_v() {
    local -n _taf="$1"; local tmp="$2" repo="$3" pidf="$4" pgidf="$5" failing="$6" lines="$7"
    local base head f id wt="$2-base" ok
    local -A changed=() seen=() hid=() bid=()
    local -a cand=()
    _taf=()
    [[ -n "$failing" ]] || return 0
    zbuild_resolve_merge_base_v base "$repo"
    [[ -n "$base" ]] || return 0
    head="$(git -C "$tmp" rev-parse HEAD 2>/dev/null)" || return 0
    [[ "$base" != "$head" ]] || return 0
    while IFS= read -r f; do [[ -n "$f" ]] && changed[$f]=1; done \
        < <(git -C "$tmp" diff --name-only "$base" HEAD 2>/dev/null || true)
    while IFS= read -r f; do
        [[ -n "$f" && -z "${changed[$f]:-}" && -z "${seen[$f]:-}" ]] || continue
        seen[$f]=1
        git -C "$tmp" cat-file -e "$base:$f" 2>/dev/null && cand+=("$f")
    done <<< "$failing"
    (( ${#cand[@]} > 0 )) || return 0
    rm -rf "$wt"
    rsync -a "$tmp/" "$wt/" 2>/dev/null || { mkdir -p "$wt" && cp -R "$tmp/." "$wt/"; }
    git -C "$wt" checkout -q -f --detach "$base" >/dev/null 2>&1 || { rm -rf "$wt"; return 0; }
    git -C "$wt" clean -fdq >/dev/null 2>&1 || true
    for f in "${cand[@]}"; do
        _test_suite "$wt" "" "$pidf" "$pgidf" "$wt.lines" "$f"
        [[ -z "$_TS_BUILD" && -z "$_TS_BROKEN" ]] || continue
        _test_af_ids_v hid "$lines" "$f"; _test_af_ids_v bid "$wt.lines" "$f"
        (( ${#hid[@]} > 0 )) || continue
        ok=1; for id in "${!hid[@]}"; do [[ -n "${bid[$id]:-}" ]] || { ok=0; break; }; done
        (( ok == 1 )) && _taf+=("$f")
    done
    rm -rf "$wt" "$wt.lines" "$wt.lines.rc"
    emit_event "test.already_failing" "files=${#_taf[@]}" "checked=${#cand[@]}" 2>/dev/null || true
    return 0
}

# _test_subset_excused <tmp> <repo_root> <pid_file> <pgid_file> <lines> — true
# when a narrowed run failed and every failing file already fails on the
# starting code. Reads the caller's run_mode, verdict, _rel_paths, _TS_BUILD.
# shellcheck disable=SC2154
_test_subset_excused() {
    [[ "$run_mode" == targeted && "$verdict" == fail && -n "$_rel_paths" && -z "$_TS_BUILD" ]] || return 1
    local -a _pre=() _fs=()
    mapfile -t _fs <<< "$_rel_paths"
    _test_already_failing_v _pre "$1" "$2" "$3" "$4" "$_rel_paths" "$5"
    (( ${#_pre[@]} > 0 && ${#_pre[@]} == ${#_fs[@]} ))
}
