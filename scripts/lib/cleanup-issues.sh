# cleanup-issues.sh — which issue a ref is for, and whether its work can go. Moved from cleanup.sh (move only); sourced by it.

# ─── _cleanup_issue_from_ref <ref> ──────────────────────────────────────────
# Extract the issue number from a zbuild ref. Handles both shapes:
#   zbuild/issue-1809-some-slug   → 1809
#   zbuild/state/issue-1809       → 1809
# Prints nothing and returns 1 when the ref carries no issue number.
_cleanup_issue_from_ref() {
    local ref="${1:-}"
    [[ -n "$ref" ]] || return 1
    local n=""
    case "$ref" in
        zbuild/state/issue-*) n="${ref#zbuild/state/issue-}" ;;
        zbuild/issue-*)       n="${ref#zbuild/issue-}" ;;
        *) return 1 ;;
    esac
    n="${n%%-*}"
    [[ "$n" =~ ^[0-9]+$ ]] || return 1
    printf '%s' "$n"
}

# ─── _cleanup_issue_state <issue_number> ────────────────────────────────────
# Prints one of: open | closed | missing | unknown
#
# FAIL-CLOSED, exactly like _cleanup_has_merged_pr above: `gh` absent, an API
# error, or an unparseable answer all yield `unknown`, and every caller treats
# `unknown` as "keep". A reclaimer that cannot establish an issue's state must
# never be the thing that deletes a branch holding unmerged work.
#
# `missing` is distinct from `unknown` and is NOT fail-closed: the issue was
# looked up successfully and does not exist. #1632 settled that case — fall back
# to plain age.
_cleanup_issue_state() {
    local n="${1:-}"
    [[ "$n" =~ ^[0-9]+$ ]] || { printf 'unknown'; return 0; }
    # ONE call, not two. Distinguishing "no such issue" from "could not ask"
    # needs the error text, and gh exits non-zero for both — but asking twice
    # doubles the API load AND can race, since a transient failure followed by a
    # permanent one (or the reverse) would classify off the second answer while
    # the first decided the rc. Capture stdout and stderr together instead: on
    # success the jq filter emits only the state, so there is nothing to confuse.
    local out rc=0
    out="$(gh issue view "$n" --json state --jq '.state' 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        # 127: gh did not run at all, so nothing was looked up.
        [[ "$rc" -eq 127 ]] && { printf 'unknown'; return 0; }
        case "$out" in
            *"not found"*|*"Not Found"*|*"Could not resolve"*) printf 'missing' ;;
            *) printf 'unknown' ;;
        esac
        return 0
    fi
    case "$out" in
        OPEN|open)     printf 'open' ;;
        CLOSED|closed) printf 'closed' ;;
        *)             printf 'unknown' ;;
    esac
}

# ─── _cleanup_issue_closed_age_days <issue_number> ──────────────────────────
# Days since the issue closed, or empty when that cannot be established.
_cleanup_issue_closed_age_days() {
    local n="${1:-}"
    [[ "$n" =~ ^[0-9]+$ ]] || return 1
    local closed_at
    closed_at="$(gh issue view "$n" --json closedAt --jq '.closedAt // empty' 2>/dev/null)" || return 1
    [[ -n "$closed_at" ]] || return 1
    # _zbuild_iso8601_to_epoch lives in core/state/resume.sh, which this library
    # does not source. Pull it in lazily; if it cannot be loaded, return 1 and let
    # the caller fail closed rather than hand-rolling a date parse here — GNU
    # `date -d` and BSD `date -j` disagree, and getting that wrong would silently
    # mis-age every issue-keyed target.
    if ! declare -F _zbuild_iso8601_to_epoch >/dev/null 2>&1; then
        local _cl_resume="${_CLEANUP_LIB_DIR:-$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)}/../../core/state/resume.sh"
        # shellcheck source=../../core/state/resume.sh
        [[ -f "$_cl_resume" ]] && source "$_cl_resume" 2>/dev/null || true
    fi
    declare -F _zbuild_iso8601_to_epoch >/dev/null 2>&1 || return 1
    local closed_epoch now
    closed_epoch="$(_zbuild_iso8601_to_epoch "$closed_at" 2>/dev/null || echo "")"
    [[ "$closed_epoch" =~ ^[0-9]+$ ]] || return 1
    now="$(date +%s)"
    printf '%s' $(( (now - closed_epoch) / 86400 ))
}

# ─── _cleanup_issue_ref_decision <ref> <age_days> <fallback_age_days> ───────
# The issue-close clock, as a decision string: "prune\t<reason>" or "skip\t<reason>".
# <fallback_age_days> is the target's own last-touch age, used only when the
# issue no longer exists.
_cleanup_issue_ref_decision() {
    local ref="$1" age_days="$2" fallback_age="${3:-}"
    local n
    if ! n="$(_cleanup_issue_from_ref "$ref")"; then
        printf 'skip\tno issue number in ref'
        return 0
    fi
    # #1921 follow-up: the reserved test range (zb_test_issue, 90000000+) is
    # ALWAYS prunable. No such issue exists, so the lookup below would return
    # `missing` at best and `unknown` at worst — and unknown is fail-closed, i.e.
    # skip forever. That is exactly why zbuild/state/issue-4244 sat on origin
    # indefinitely: test residue the reclaimer could never justify deleting.
    # Deliberately BEFORE the issue-state lookup, so it needs no network.
    if [[ "$n" =~ ^[0-9]+$ ]] && [[ "$n" -ge 90000000 ]]; then
        printf 'prune\treserved test-identity range (zb_test_issue)'
        return 0
    fi
    local st; st="$(_cleanup_issue_state "$n")"
    case "$st" in
        open)
            printf 'skip\tissue #%s is open' "$n"
            ;;
        unknown)
            printf 'skip\tissue #%s state unprovable (fail-closed)' "$n"
            ;;
        missing)
            # #1632: issue gone → plain age against the same number.
            if [[ "$fallback_age" =~ ^[0-9]+$ ]] && [[ "$fallback_age" -ge "$age_days" ]]; then
                printf 'prune\tissue #%s no longer exists, age %sd' "$n" "$fallback_age"
            else
                printf 'skip\tissue #%s no longer exists, newer than %sd' "$n" "$age_days"
            fi
            ;;
        closed)
            local cd; cd="$(_cleanup_issue_closed_age_days "$n" || true)"
            if [[ "$cd" =~ ^[0-9]+$ ]]; then
                if [[ "$cd" -ge "$age_days" ]]; then
                    printf 'prune\tissue #%s closed %sd ago' "$n" "$cd"
                else
                    printf 'skip\tissue #%s closed %sd ago (<%sd)' "$n" "$cd" "$age_days"
                fi
            else
                printf 'skip\tissue #%s closed, close date unreadable (fail-closed)' "$n"
            fi
            ;;
        *)
            printf 'skip\tissue #%s state unrecognised (fail-closed)' "$n"
            ;;
    esac
}

# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  The four categories that had no reclaimer at all                          ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# Every scanner below emits the 3-field shape `<target>\t<prune|skip>\t<reason>`
# and NAMES THE GUARD that fired on a skip. #1634: reporting only the selected
# entries made a clean scan and a broken scan indistinguishable — "nothing to do"
# and "the filter matched nothing" produced identical empty output, and four
# defects shipped behind that silence.

# ─── _cleanup_scan_scratch <age_days> ───────────────────────────────────────
# Per-stage scratch under <state_root>/runs/<run_id>/scratch (ADR-058).
#
# The single largest consumer on disk and, until now, reclaimed by nothing: the
# test stage rsyncs a full repo copy per stage, and #1918 moved that inside the
# job folder where it accumulates. Throwaway by definition — ADR-058 says nothing
# in scratch is ever an output — so this ages from last touch, not from an issue.
_cleanup_scan_scratch() {
    local age_days="${1:-7}"
    local now; now="$(date +%s)"
    local cutoff=$(( now - age_days * 86400 ))
    local root="${ZBUILD_STATE_ROOT:-${HOME}/.zbuild/state}/runs"
    [[ -d "$root" ]] || return 0
    local d rid scratch mtime age_d
    for d in "$root"/*; do
        [[ -d "$d" ]] || continue
        scratch="$d/scratch"
        [[ -d "$scratch" ]] || continue
        rid="$(basename "$d")"
        if _cleanup_is_active_run "$rid"; then
            printf '%s\tskip\tactive run\n' "$scratch"
            continue
        fi
        mtime="$(stat -c %Y "$scratch" 2>/dev/null || stat -f %m "$scratch" 2>/dev/null || echo 0)"
        [[ "$mtime" =~ ^[0-9]+$ ]] || mtime=0
        age_d=$(( (now - mtime) / 86400 ))
        if [[ "$mtime" -gt "$cutoff" ]]; then
            printf '%s\tskip\tnewer than %sd (age %sd)\n' "$scratch" "$age_days" "$age_d"
            continue
        fi
        printf '%s\tprune\trun=%s age=%sd\n' "$scratch" "$rid" "$age_d"
    done
}
