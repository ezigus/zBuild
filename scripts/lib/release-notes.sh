#!/usr/bin/env bash
# scripts/lib/release-notes.sh — per-issue release-notes generator (REL-B, #874).
#
# Deterministic (no LLM): gather the closed issues + merged PRs since the last
# release tag, group them (feat / fix / docs / adr / safety), link each, and
# render Keep-a-Changelog markdown. The release cutter (scripts/release.sh) uses
# these to prepend CHANGELOG.md and to supply D (issues-closed-since) to the
# versioning backend.
#
# Sourced library: inherits caller's pipefail; no set -euo pipefail here.

[[ -n "${_ZBUILD_RELEASE_NOTES_LOADED:-}" ]] && return 0
_ZBUILD_RELEASE_NOTES_LOADED=1

_ZBUILD_RELNOTES_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./helpers.sh
source "$_ZBUILD_RELNOTES_DIR/helpers.sh"

# Repo slug for building GitHub links. Overridable for tests; else `gh repo view`.
_rn_repo_slug() {
    if [[ -n "${ZBUILD_RELEASE_REPO:-}" ]]; then
        printf '%s' "$ZBUILD_RELEASE_REPO"; return 0
    fi
    local slug=""
    slug="$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)"
    [[ -z "$slug" ]] && slug="$(gh repo view 2>/dev/null | head -1 || true)"  # sigpipe-ok: || true supplies the fallback; slug is optional
    printf '%s' "${slug:-ezigus/zBuild}"
}

# ─── release_notes_last_tag ─────────────────────────────────────────────────
# The tag we anchor "since last release" on. Prints the most recent release tag,
# or empty when the repo has no tags (genesis). Overridable via ZBUILD_RELEASE_LAST_TAG.
# First-release case: v1.0.0 already exists, so this returns it and we anchor there.
release_notes_last_tag() {
    # An explicitly DEFINED override wins — even when empty, which forces the
    # genesis (no-prior-tag) path. `${VAR+x}` distinguishes set-empty from unset.
    if [[ -n "${ZBUILD_RELEASE_LAST_TAG+x}" ]]; then
        printf '%s' "$ZBUILD_RELEASE_LAST_TAG"; return 0
    fi
    git rev-parse --git-dir >/dev/null 2>&1 || { printf ''; return 0; }
    # Newest tag by version order that looks like a release tag (vA.B.C or vA.B.C.D).
    # sigpipe-ok: || true supplies the fallback; the tag lookup is optional
    git tag --sort=-version:refname 2>/dev/null \
        | grep -E '^v[0-9]+(\.[0-9]+){2,3}$' 2>/dev/null \
        | head -1 || true
}

# ─── _rn_classify <label_csv> <title> ───────────────────────────────────────
# Deterministic grouping. Labels win; title keywords are the fallback. Prints
# one of: safety feat fix docs adr other. "safety" is checked first so a
# security/redaction change is never mis-filed under feat.
_rn_classify() {
    local labels="$1" title="$2"
    local hay
    hay="$(printf '%s %s' "$labels" "$title" | tr '[:upper:]' '[:lower:]')"
    case "$hay" in
        *security*|*redaction*|*safety*|*vuln*)  printf 'safety' ;;
        *adr*|*architecture*)                    printf 'adr' ;;
        *docs*|*documentation*|*wiki*|*readme*)  printf 'docs' ;;
        *fix*|*bug*|*regression*|*patch*)        printf 'fix' ;;
        *feat*|*enhancement*|*add*)              printf 'feat' ;;
        *)                                       printf 'other' ;;
    esac
}

# ─── _rn_row <num_var> <title_var> <labels_var> ─────────────────────────────
# One row of _rn_fetch_issues / _rn_fetch_prs, read from stdin: each field ends
# in a NUL (#2640: tab-separated, a backslash in a title came back doubled).
# rc 1 at the end, where gh's closing newline is all that is left.
_rn_row() {
    local -n _rnr_n="$1" _rnr_t="$2" _rnr_l="$3"
    IFS= read -r -d '' _rnr_n && IFS= read -r -d '' _rnr_t && IFS= read -r -d '' _rnr_l
}

# The cutoff as a moment, $cut, from ZBUILD_RELNOTES_SINCE in any time zone (git's
# %cI gives the tagger's offset): compared as text, +02:00 would drop two hours.
# shellcheck disable=SC2016  # jq's own variables
_RN_CUT='($ENV.ZBUILD_RELNOTES_SINCE // "") as $since | ($since | if . == "" then 0 else sub("Z$"; "+00:00") | (.[0:19] + "Z" | fromdateiso8601) - ((.[20:22] | tonumber) * 3600 + (.[23:25] | tonumber) * 60) * (if .[19:20] == "+" then 1 else -1 end) end) as $cut'

# ─── _rn_fetch_issues <milestone> <since_iso> ───────────────────────────────
# Emit TSV rows "number<TAB>title<TAB>labels_csv" for CLOSED issues. When a
# milestone is given, scope to it. When <since_iso> is non-empty, ALSO drop
# issues closed before it (the closed-since-tag window) — the jq `select` keeps
# only .closedAt >= since. An empty <since_iso> (genesis) includes everything.
# Fully stubbable: the caller mocks `gh`. Never aborts pipefail on gh miss.
_rn_fetch_issues() {
    local milestone="$1" since="$2"
    local json_fields="number,title,labels,closedAt"
    # gh's `--jq` runs jq internally and has no `--arg`, but exposes the process
    # env via jq's `$ENV`. Read the since-cutoff from ZBUILD_RELNOTES_SINCE so the
    # date is injection-safe. Empty cutoff (genesis) keeps every row.
    local jq_row="${_RN_CUT}"' | [.[] | select($since == "" or (.closedAt != null and (.closedAt | fromdateiso8601) >= $cut)) | "\(.number)\u0000\(.title)\u0000\([.labels[].name] | join(","))\u0000"] | join("")'
    local args=(issue list --state closed --json "$json_fields" --jq "$jq_row")
    [[ -n "$milestone" ]] && args+=(--milestone "$milestone")
    [[ -n "$since" ]] && args+=(--search "closed:>=${since}")
    ZBUILD_RELNOTES_SINCE="$since" _rn_whole "issues closed" gh "${args[@]}"
}

# ─── _rn_fetch_prs <since_iso> ──────────────────────────────────────────────
# Emit TSV rows "number<TAB>title<TAB>labels_csv" for MERGED PRs. When
# <since_iso> is non-empty, drop PRs merged before it; empty includes all.
_rn_fetch_prs() {
    local since="$1"
    local json_fields="number,title,labels,mergedAt"
    local jq_row="${_RN_CUT}"' | [.[] | select($since == "" or (.mergedAt != null and (.mergedAt | fromdateiso8601) >= $cut)) | "\(.number)\u0000\(.title)\u0000\([.labels[].name] | join(","))\u0000"] | join("")'
    local args=(pr list --state merged --json "$json_fields" --jq "$jq_row")
    [[ -n "$since" ]] && args+=(--search "merged:>=${since}")
    ZBUILD_RELNOTES_SINCE="$since" _rn_whole "pull requests merged" gh "${args[@]}"
}

# _rn_whole <what> <gh args…>: runs the list with GitHub search's most, 1000, and
# prints its rows only when the list is whole: a failed lookup, or one that
# reaches 1000, fails with a line on stderr, never a short list.
_rn_whole() {
    local what="$1" list err rows=0 rc=0 _n _t _l; shift
    # The rows end in NULs, which a bash variable cannot hold: they wait in a file.
    list="$(mktemp)" err="$(mktemp)"
    "$@" --limit 1000 > "$list" 2> "$err" || rc=$?
    if (( rc != 0 )); then
        echo "release notes: cannot list the ${what}: $(< "$err")" >&2
    else
        while _rn_row _n _t _l; do rows=$(( rows + 1 )); done < "$list"
        if (( rows >= 1000 )); then
            echo "release notes: 1000 or more ${what} since the last release, more than GitHub's search returns in full" >&2
            rc=1
        else
            cat "$list"
        fi
    fi
    rm -f "$list" "$err"
    return "$rc"
}

# ─── release_notes_issue_count <milestone> <since_iso> ──────────────────────
# Closed issues since <since>, for the empty-week skip only, never the version's D:
# it is a search, capped at 1000. Prints an integer (0 when none); prints nothing
# when the lookup fails, as it does at 1000 or more.
release_notes_issue_count() {
    local milestone="$1" since="$2" n
    local _cn _ct _cl
    n=0
    while _rn_row _cn _ct _cl; do [[ -n "$_cn" ]] && n=$(( n + 1 )); done < <(_rn_fetch_issues "$milestone" "$since")
    # $! is the lookup's process substitution: its status is the only sign gh failed.
    if wait "$!"; then printf '%s' "$n"; fi
}

# Prints a commit merged since <tag>, or nothing when there is none; fails when git cannot tell.
release_notes_merged_since() {
    git log -1 --format=%H "$1..HEAD"
}

# ─── release_notes_generate <version> <milestone> <since_iso> [date] ────────
# Render the full release-notes markdown block for <version>. Groups closed
# issues + merged PRs, links each to GitHub, and includes the plug-and-play
# versioning note (issue #874 requirement — ADR-011 / ADR-048). Deterministic.
release_notes_generate() {
    local version="$1" milestone="$2" since="$3" date="${4:-$(date -u +%Y-%m-%d)}"
    local slug; slug="$(_rn_repo_slug)"

    # Collect rows into per-group buffers. Bash 3.2-safe (no assoc arrays).
    # Buffers are mutated in-place by _rn_append_row (same-shell function call).
    local feat="" fix="" docs="" adr="" safety="" other=""
    local num title labels
    # $! is each lookup's process substitution: a failed one fails the notes.
    while _rn_row num title labels; do
        [[ -z "$num" ]] && continue
        _rn_append_row "$num" "$title" "$labels" "$slug" "issues"
    done < <(_rn_fetch_issues "$milestone" "$since")
    wait "$!" || return 1
    while _rn_row num title labels; do
        [[ -z "$num" ]] && continue
        _rn_append_row "$num" "$title" "$labels" "$slug" "pull"
    done < <(_rn_fetch_prs "$since")
    wait "$!" || return 1

    # Header.
    printf '## [%s] — %s\n\n' "$version" "$date"
    # Plug-and-play note (#874 requirement): the shipped A.B.C.D scheme is just
    # ONE example; the versioning backend is swappable (ADR-011 / ADR-048).
    printf '%s\n\n' "$(release_notes_versioning_note)"

    _rn_emit_group "Features"      "feat"   "$feat"
    _rn_emit_group "Fixes"         "fix"    "$fix"
    _rn_emit_group "Docs"          "docs"   "$docs"
    _rn_emit_group "Architecture"  "adr"    "$adr"
    _rn_emit_group "Safety"        "safety" "$safety"
    _rn_emit_group "Other"         "other"  "$other"

    printf '[%s]: https://github.com/%s/releases/tag/v%s\n' "$version" "$slug" "$version"
}

# _rn_append_row — classify one row and append a linked bullet to the right buffer.
# Mutates the caller's group buffers (feat/fix/docs/adr/safety/other) via nameref-free
# convention: it runs in the same shell as release_notes_generate.
_rn_append_row() {
    local num="$1" title="$2" labels="$3" slug="$4" kind="$5"
    local g bullet
    g="$(_rn_classify "$labels" "$title")"
    # Each entry LINKED to its issue/PR (#874: per-issue, each linked).
    bullet="$(printf -- '- %s ([#%s](https://github.com/%s/%s/%s))' "$title" "$num" "$slug" "$kind" "$num")"
    case "$g" in
        feat)   feat="${feat}${bullet}"$'\n' ;;
        fix)    fix="${fix}${bullet}"$'\n' ;;
        docs)   docs="${docs}${bullet}"$'\n' ;;
        adr)    adr="${adr}${bullet}"$'\n' ;;
        safety) safety="${safety}${bullet}"$'\n' ;;
        *)      other="${other}${bullet}"$'\n' ;;
    esac
}

# _rn_emit_group <heading> <slug> <buffer> — print a "### heading" section iff non-empty.
_rn_emit_group() {
    local heading="$1" _slug="$2" buf="$3"
    [[ -z "$buf" ]] && return 0
    printf '### %s\n\n' "$heading"
    printf '%s\n' "$buf"
}

# The plug-and-play versioning note (issue #874, per-maintainer requirement).
# Kept as a single function so release.sh + CHANGELOG header stay DRY.
release_notes_versioning_note() {
    cat <<'EOF'
> **Versioning is plug-and-play.** The `A.B.C.D` (`initiative-count`) scheme
> shown here is just one example — the versioning backend is a swappable plugin
> (ADR-011 / ADR-048). Drop in a different `versioning-backend` to version this
> repo any way you like, with zero engine changes.
EOF
}
