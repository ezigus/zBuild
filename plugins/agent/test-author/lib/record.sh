#!/usr/bin/env bash
# plugins/agent/test-author/lib/record.sh — test-author records the assertions it
# wrote: a digest of each testfile and a copy of its bytes (#2022, #2163), so a
# later edit can be undone. (#2372: the check that compared them was the
# assertion-integrity stage; test now compares the testfiles' content against the
# fingerprints test-author's own result carries, data.testfiles.)
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_TA_RECORD_LOADED:-}" ]] && return 0
_ZBUILD_TA_RECORD_LOADED=1
# shellcheck source=../../../../scripts/lib/earlier-output.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../.." && pwd)/scripts/lib/earlier-output.sh"

_AI_DIGESTS="assertion-digests.txt"
_AI_COPIES="authored-testfiles"

_ai_digest_of() {
    [[ -f "$1" ]] || { printf 'ABSENT'; return 0; }
    shasum -a 256 "$1" 2>/dev/null | awk '{print $1}' || printf 'UNREADABLE'
}

# ─── assertion_integrity_record <artifact_dir> <repo_root> ───────────────────
# Records the digest of every acceptance test file (#2508: found by its tag). Called by the stage that
# AUTHORS the assertions, immediately after it writes them — the recorded state
# is by definition the author's, so any later difference is someone else's edit.
# The acceptance contract is found among the earlier outputs by what it is (#2364).
assertion_integrity_record() {
    local art="${1:-}" repo="${2:-}" design
    [[ -n "$art" && -n "$repo" ]] || return 0
    design="$(earlier_acceptance_contract "$art" 2>/dev/null || true)"
    [[ -n "$design" && -f "$design" ]] || return 0
    declare -f acceptance_list_testfiles >/dev/null 2>&1 || return 0
    local tf out=""
    # #2163: keep the authored BYTES too, under authored-testfiles/<path>, so a
    # modified file can be restored (by the stage that owns repo writes) instead
    # of only being reported. A digest can prove a change; only a copy can undo it.
    rm -rf "${art:?}/${_AI_COPIES:?}" 2>/dev/null || true
    while IFS= read -r tf; do
        [[ -n "$tf" ]] || continue
        out="${out}$(_ai_digest_of "$repo/$tf")  $tf"$'\n'
        if [[ -f "$repo/$tf" ]]; then
            mkdir -p "$art/$_AI_COPIES/$(dirname "$tf")" 2>/dev/null || true
            cp -p "$repo/$tf" "$art/$_AI_COPIES/$tf" 2>/dev/null || true
        fi
    done < <(acceptance_list_testfiles "$design" "$repo" 2>/dev/null || true)
    [[ -n "$out" ]] || return 0
    # #2180: record WHICH stage authored these files. The engine resolves the
    # owner of a finding about one of them from this line, so a criticism of an
    # assertion reaches the stage that can change it. The caller is that stage.
    printf '# authored_by: %s\n%s' "${ZBUILD_CURRENT_STAGE:-}" "$out" \
        > "$art/$_AI_DIGESTS" 2>/dev/null || true
}

# _ta_commit_testfiles <design_records> <repo_root> <message>
# #2188: the author's testfiles are committed — after a pass AND after a call
# that stopped mid-write — so the next attempt, or a new session restoring the
# work branch, continues from them instead of from nothing. #2508 (ADR-069 §4):
# every file it changed inside the test folders is committed — a test, a helper
# file it needs — and nothing outside them. A failed commit sets _TA_COMMIT_ERR
# and the stage ends broken: its work would be lost. Sets _TA_CHANGED to how
# many testfiles this attempt changed, for a pass's or fail's reason (as build's
# says). Never in a retryable outcome's: the engine retries only while an attempt
# changes the stage's outputs, and a count would make a no-op attempt look like
# one that wrote (#2186).
_TA_CHANGED=0
_ta_commit_testfiles() {
    local repo="$2" msg="$3"; : "$1"
    local -a files=()
    local err="" p
    local -a gone=() commit=()
    local -A g=()
    _TA_CHANGED=0 _TA_COMMIT_ERR=""
    git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || return 0
    zb_test_folder_changes_v files "$repo" gone
    # A file already untracked when the run started is not the change: the
    # secret scan leaves it out, and so does the commit (the engine's list).
    if [[ -s "${ZBUILD_RUN_UNTRACKED_AT_START:-}" && ${#files[@]} -gt 0 ]]; then
        local -A was=(); local -a mine=()
        while IFS= read -r -d '' p; do was[$p]=1; done < "$ZBUILD_RUN_UNTRACKED_AT_START"
        for p in "${files[@]}"; do [[ -n "${was[$p]:-}" ]] || mine+=("$p"); done
        files=(${mine[@]+"${mine[@]}"})
    fi
    [[ ${#files[@]} -gt 0 ]] || return 0
    # A path new to the index and since deleted is only taken out of it: git
    # knows no such path to commit. With none left, there is nothing to commit.
    for p in "${gone[@]}"; do g[$p]=1; done
    for p in "${files[@]}"; do [[ -n "${g[$p]:-}" ]] || commit+=("$p"); done
    # Each path takes the state it has on disk, whatever the call did to it:
    # new, edited, removed (rm or git rm, already staged or not) or renamed.
    # git's error kept in a file, not a $( ): no process for it (ADR-065).
    local ef="${ZBUILD_STAGE_SCRATCH:-${TMPDIR:-/tmp}}/test-author-commit.err"
    if ! git -C "$repo" update-index --add --remove -- "${files[@]}" 2>"$ef" \
        || { (( ${#commit[@]} )) && ! git -C "$repo" commit -q --no-verify --author "zbuild-pipeline <pipeline@local>" \
            -m "$msg" -m "Zbuild-Stage: test-author" -- "${commit[@]}" >/dev/null 2>"$ef"; }; then
        IFS= read -r -d '' err < "$ef" || true
        _TA_COMMIT_ERR="could not commit its change to the test folders: ${err//$'\n'/ }"
        return 1
    fi
    _TA_CHANGED=${#files[@]}
    _ta_emit "test_author.committed" "files=${#files[@]}"
}
