#!/usr/bin/env bash
# scripts/release.sh — the single release entry point (REL-B, #874).
# Computes the next version (ADR-011 / ADR-048), writes per-issue release notes
# to CHANGELOG.md and stamps VERSION. The release workflow and `zbuild release`
# (#1355) call this script.
#
# #1490 — the ONE release flow is branch → commit → PR → publish, split into:
#   PREPARE (default apply, no --force): bump VERSION+CHANGELOG, regenerate docs,
#     then create a release/<version> branch and COMMIT the bump on it. Never
#     mutates the caller's current branch in place; never tags or publishes.
#     release.yml's open-release-pr job opens the PR from that branch.
#   PUBLISH (--force, release.yml's post-merge publish job): build the tarball,
#     tag the merged commit, PUSH the tag to origin BEFORE `gh release create`
#     (fixes "tag exists locally but not pushed"), publish the Release, push wiki.
#
# Flags: see release_usage below.
#
# NOTE: tarball build, git tag, and GitHub publish run in lib/release-ship.sh (REL-C #875 /
# REL-D #877 seams: ZBUILD_GIT_TAG_CMD, ZBUILD_GH_RELEASE_CMD, signing files).
# The per-phase/cadence GATE stays a REL-D hook point, and `_release_on_merge_hook`
# is a forward stub for REL-D's on-merge automation (#877/#1357).
set -euo pipefail

RELEASE_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# RELEASE_SCRIPT_DIR is used ONLY to source the libs below. The TARGET repo — the
# repository being released — is the CWD/worktree, NOT the install dir. zBuild is
# target-agnostic: `zbuild release` releases whatever repo you run it in, not its
# own source tree (#1487). Honor an explicit ZBUILD_REPO_ROOT, else the enclosing
# git worktree, else $PWD; export it so sourced libs + the doc-style gate agree.
REPO_ROOT="${ZBUILD_REPO_ROOT:-}"
if [[ -z "$REPO_ROOT" ]]; then
    # git may be mocked/absent (empty output, exit 0) — guard on empty, not just rc.
    REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
fi
[[ -n "$REPO_ROOT" ]] || REPO_ROOT="$PWD"
export ZBUILD_REPO_ROOT="$REPO_ROOT"

# shellcheck source=lib/helpers.sh
source "$RELEASE_SCRIPT_DIR/lib/helpers.sh"
# shellcheck source=lib/version.sh
source "$RELEASE_SCRIPT_DIR/lib/version.sh"
# shellcheck source=lib/release-notes.sh
source "$RELEASE_SCRIPT_DIR/lib/release-notes.sh"
# shellcheck source=lib/release-notes-coverage.sh
source "$RELEASE_SCRIPT_DIR/lib/release-notes-coverage.sh"
# shellcheck source=lib/release-tarball.sh
source "$RELEASE_SCRIPT_DIR/lib/release-tarball.sh"
# shellcheck source=lib/doc-publish.sh
source "$RELEASE_SCRIPT_DIR/lib/doc-publish.sh"
# shellcheck source=lib/release-lock.sh
source "$RELEASE_SCRIPT_DIR/lib/release-lock.sh"
# shellcheck source=lib/timeout-cmd.sh
source "$RELEASE_SCRIPT_DIR/lib/timeout-cmd.sh"
# shellcheck source=lib/release-ship.sh
source "$RELEASE_SCRIPT_DIR/lib/release-ship.sh"

release_usage() {
    cat <<'EOF'
zbuild release — cut a release: compute version, generate notes, update CHANGELOG,
stamp VERSION, build the tarball, tag, and publish the GitHub release.

Usage:
  release.sh [--dry-run] [--patch|--minor|--major] [--force] [--ship] [--yes] [--milestone <name>]

Flags:
  --dry-run              Print the planned version, tag, notes, and version-stamp. Mutates nothing.
                         With --ship: print the 7-step ship plan and exit 0 (no PR, no tag).
  --patch                Cadence: patch release (default). Bumps D (issues-since count).
  --minor                Cadence: minor release. Bumps B component, resets C to 0.
  --major                Cadence: major release. Bumps A component, resets B.C to 0.
  --force                Bypass release gates (testing / manual cuts).
  --merged               With --force: publish the version VERSION names, as its Release PR merged it.
  --ship                 Full one-shot: prepare → push → PR → checks-wait → confirm → merge → publish.
                         Always gated (incompatible with --force). Requires gh auth + clean tree
                         on main. ZBUILD_SHIP_CHECKS_TIMEOUT controls the checks-wait bound (default 1800s).
                         ZBUILD_SHIP_CHECKS_REGISTER_GRACE tolerates GitHub Actions not yet having
                         registered any check runs right after PR creation (default 60s).
  --yes                  Skip the merge+publish confirm gate in --ship mode (for automation/CI).
                         Equivalent to setting ZBUILD_SHIP_YES=1.
  --milestone <name>     Scope the notes to a GitHub milestone (default: closed-since-tag).
  --skip-if-no-issues    Exit 0 (skip) when no issue closed and nothing merged since last release.
  -h, --help             Show this help.

Versioning is plug-and-play: the shipped A.B.C.D (initiative-count) scheme is one
example — swap in a versioning-backend plugin to version this repo any way you like
(ADR-011 / ADR-048). See `docs/adr/ADR-048-releases.md`.
EOF
}

# A hook point for post-release steps (REL-D #877/#1357).
_release_on_merge_hook() {
    local tag="$1"
    # TODO(REL-D #877/#1357): post-release automation for ${tag}.
    :
}

main() {
    local dry_run=false force=false ship=false yes=false cadence="" milestone="" skip_if_no_issues=false as_merged=false
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)  dry_run=true; shift ;;
            --force)    force=true; shift ;;
            --merged)   as_merged=true; shift ;;
            --ship)     ship=true; shift ;;
            --yes)      yes=true; shift ;;
            --skip-if-no-issues) skip_if_no_issues=true; shift ;;
            --patch)
                [[ -n "$cadence" ]] && { error "Only one cadence flag allowed (--patch, --minor, --major)"; exit 2; }
                cadence="patch"; shift ;;
            --minor)
                [[ -n "$cadence" ]] && { error "Only one cadence flag allowed (--patch, --minor, --major)"; exit 2; }
                cadence="minor"; shift ;;
            --major)
                [[ -n "$cadence" ]] && { error "Only one cadence flag allowed (--patch, --minor, --major)"; exit 2; }
                cadence="major"; shift ;;
            --milestone)
                [[ -z "${2:-}" ]] && { error "--milestone requires a value"; release_usage; exit 2; }
                milestone="$2"; shift 2 ;;
            -h|--help)  release_usage; exit 0 ;;
            *)          error "Unknown release flag: $1"; release_usage; exit 2 ;;
        esac
    done
    if $ship && $force; then
        error "release: --ship and --force are mutually exclusive (--ship is always gated)"
        release_usage; exit 2
    fi
    [[ "${ZBUILD_SHIP_YES:-}" == "1" ]] && yes=true
    cadence="${cadence:-patch}"
    export ZBUILD_VERSION_CADENCE="$cadence"

    # The git/gh and CWD-relative ops below must act on the target repo (#1487).
    cd "$REPO_ROOT" || { error "release: cannot cd to target repo: $REPO_ROOT"; exit 1; }

    # The clean-tree preflight must run before the stamping below dirties the tree.
    if $ship && ! $dry_run; then
        _release_ship_preflight
    fi

    if { $ship || $force; } && ! $dry_run && [[ "${ZBUILD_RELEASE_LOCK_HELD:-}" != "1" ]]; then
        release_lock_take || exit 1
        trap release_lock_delete EXIT
    fi
    # A subshell, so a library's own EXIT trap (the model call sets one) cannot
    # replace the one that gives the lock back.
    ( _release_run )
}

# _release_run — the release itself; reads main()'s locals.
_release_run() {
    # The last release tag (empty at genesis); notes and the skip count from its commit date.
    local last_tag; last_tag="$(release_notes_last_tag)"
    local since=""
    if [[ -n "${ZBUILD_RELEASE_SINCE+x}" ]]; then
        since="$ZBUILD_RELEASE_SINCE"
    elif [[ -n "$last_tag" ]]; then
        since="$(git log -1 --format=%cI "$last_tag" 2>/dev/null || true)"
    fi

    # ── Issues closed since the last release: the empty-week skip reads it. ───
    local issues_since; issues_since="$(release_notes_issue_count "$milestone" "$since")"

    # A count that is not a number means the lookup failed: unknown, never zero.
    if [[ ! "$issues_since" =~ ^[0-9]+$ ]]; then
        error "release: indeterminate issue count ('${issues_since}'); refusing to skip or cut (check gh/network)"
        exit 1
    fi

    # ── Skip gate: an empty window has no closed issue AND nothing merged. ─────
    if $skip_if_no_issues && (( issues_since == 0 )) && [[ -n "$last_tag" ]]; then
        local merged
        merged="$(release_notes_merged_since "$last_tag")" || {
            error "release: cannot tell what merged since ${last_tag}"
            exit 1
        }
        if [[ -z "$merged" ]]; then
            info "release: skip — no issues closed since last release and nothing merged (--skip-if-no-issues)"
            exit 0
        fi
    fi

    # ── Next version via the pluggable backend, which gathers its own inputs. ──
    # A merged Release PR is published under the version it names, never a recount.
    local version
    if $as_merged; then
        version="$(<"${ZBUILD_RELEASE_VERSION_FILE:-$REPO_ROOT/VERSION}")" && $force && [[ "$version" =~ ^[0-9]+(\.[0-9]+){2,3}$ ]] \
            || { error "release: --merged needs --force and a VERSION file of three or four parts"; exit 1; }
    else
        version="$(resolve_repo_version)" \
            || { error "release: could not resolve version via versioning backend"; exit 1; }
    fi
    local tag="v${version}"

    # ── Major release preflight: milestone must exist and be fully closed. ────
    # Runs under --dry-run (it is a gate, not a mutation). --force bypasses it.
    if [[ "$cadence" == "major" ]] && ! $force; then
        _release_major_preflight "$version"
    elif [[ "$cadence" == "major" ]] && $force; then
        warn "release: major preflight BYPASSED via --force — milestone/open-issue gate not enforced for ${tag}"
    fi

    # ── Generate the per-issue release notes for this version. ────────────────
    local notes; notes="$(release_notes_generate "$version" "$milestone" "$since")" || {
        error "release: cannot list every issue and pull request since the last release; no release is cut"
        exit 1
    }

    # ── Doc-style + notes-coverage gate (REL-E #876): no LLM, mutates nothing,
    #    so it runs under --dry-run too; --force bypasses it.
    if ! $force; then
        if ! release_docs_and_coverage_gate "$milestone" "$since" "$notes"; then
            error "release: doc/coverage gate FAILED — refusing to cut the release (use --force to bypass for testing)."
            exit 1
        fi
    else
        info "release: --force set — skipping doc-style + coverage gate."
    fi

    if $dry_run; then
        if $ship; then
            info "release --ship (dry-run) — nothing will be mutated"
            printf 'planned version:  %s\n' "$version"
            printf 'planned tag:      %s\n' "$tag"
            printf 'planned branch:   release/%s\n' "$version"
            printf 'planned ship steps:\n'
            printf '  [1/7] prepare: bump VERSION+CHANGELOG, branch release/%s, commit\n' "$version"
            printf '  [2/7] push: release/%s → origin\n' "$version"
            printf '  [3/7] PR create: "chore: release %s" → main\n' "$tag"
            printf '  [4/7] checks-wait: all PR checks pass (timeout: %ss)\n' "${ZBUILD_SHIP_CHECKS_TIMEOUT:-1800}"
            printf '  [5/7] confirm: "Proceed with merge+publish? [y/N]"\n'
            printf '  [6/7] merge: squash-merge PR → main, fast-forward main\n'
            printf '  [7/7] publish: git tag %s → push → gh release create → wiki\n' "$tag"
            return 0
        fi
        info "release (dry-run) — nothing will be mutated"
        printf 'planned version: %s\n' "$version"
        printf 'planned tag:     %s\n' "$tag"
        printf 'cadence:         %s\n' "$cadence"
        if [[ -n "$last_tag" ]]; then
            printf 'since tag:       %s\n' "$last_tag"
        else
            printf 'since tag:       (genesis — no prior tag)\n'
        fi
        printf 'milestone:       %s\n' "${milestone:-<closed-since-tag>}"
        local _dry_outdir="${ZBUILD_RELEASE_OUTDIR:-<tmpdir>}"
        printf 'planned version-stamp: VERSION ← %s\n' "$version"
        printf 'planned tarball: %s/zbuild-%s.tar.gz\n' "$_dry_outdir" "$version"
        printf 'planned tag:     git tag -a %s -m "Release %s"\n' "$tag" "$version"
        printf 'planned publish: gh release create %s <tarball> <SHA256SUMS> --title "zbuild %s" --notes <notes>\n' "$tag" "$tag"
        printf '\n----- release notes -----\n\n'
        printf '%s\n' "$notes"
        # DOC-F preview: print planned doc-regen + wiki-push without mutating anything.
        # || true: a missing ZBUILD_WIKI_REMOTE / origin is surfaced to stderr but does
        # not abort the dry-run; tests set ZBUILD_WIKI_REMOTE for hermeticity.
        printf '\n'
        doc_publish_run --dry-run --repo-root "$REPO_ROOT" || true
        return 0
    fi

    # ── GATE HOOK (REL-C/REL-D): the doc-style + notes-coverage gate (REL-E
    #    #876) already ran above and fails closed. The per-phase/cadence release
    #    gate still lands here for REL-D.
    #    TODO(REL-D #877/#1357): consult the cadence/phase gate before mutating.
    if ! $force; then
        : # cadence/phase gate is REL-D's — REL-B/E leave this a clean hook point.
    fi

    # ── Prepend notes to CHANGELOG.md, preserving the Keep-a-Changelog header
    #    and the existing [1.0.0] section (never clobbered). Path overridable
    #    for tests via ZBUILD_RELEASE_CHANGELOG. ─────────────────────────────────
    local changelog="${ZBUILD_RELEASE_CHANGELOG:-$REPO_ROOT/CHANGELOG.md}"
    _release_prepend_changelog "$changelog" "$notes" "$version"
    # Never claim a write the idempotency guard skipped — a false "updated" line is
    # actively misleading when debugging a failed resume.
    if [[ "${_RELEASE_CHANGELOG_SKIPPED:-0}" == "1" ]]; then
        info "release: CHANGELOG.md already carries the ${version} section — prepend skipped (idempotent re-run)"
    else
        success "CHANGELOG.md updated for ${version}"
    fi

    # ── Stamp VERSION file (overridable for tests via ZBUILD_RELEASE_VERSION_FILE) ──
    #    Stamp BEFORE building the tarball so the packaged VERSION matches the cut.
    local version_file="${ZBUILD_RELEASE_VERSION_FILE:-$REPO_ROOT/VERSION}"
    printf '%s\n' "$version" > "$version_file"
    success "VERSION updated to ${version}"

    # ── SHIP: one-shot orchestration (--ship). ────────────────────────────────
    # Full prepare→push→PR→checks-wait→merge→publish sequence as a single pinned,
    # gated command. Version/tag/notes are already computed above — _release_ship
    # never recomputes them (ZBUILD_GH_PR_CMD seam covers all gh pr subcommands).
    if $ship; then
        _release_ship "$version" "$tag" "$notes" "$changelog" "$version_file" "$yes"
        return 0
    fi

    # ── SPLIT: prepare (default apply) vs publish (--force). ──────────────────
    # #1490: the ONE release flow is branch → commit → PR → publish. The bump we
    # just wrote must NOT tag or publish on the default path — it lands on a
    # release branch for a PR. Only --force (release.yml's post-merge publish job,
    # running on the already-merged tree) tags the merged commit, PUSHES the tag,
    # then publishes the GitHub Release.
    if ! $force; then
        _release_prepare "$version" "$changelog" "$version_file"
    else
        _release_publish "$version" "$tag" "$notes"
    fi
}

# _release_prepare <version> <changelog_path> <version_file> — the PREPARE path
# (#1490). Regenerate docs, then create a release/<version> branch and commit the
# bump (VERSION + CHANGELOG + regenerated docs) ON THAT BRANCH — never mutating
# the caller's current branch in place, never tagging or publishing. Leaves the
# branch ready for `gh pr create` (release.yml opens the PR; the publish job runs
# on merge). Git operations go through ZBUILD_GIT_CMD (default git) so tests mock
# them; ZBUILD_RELEASE_NO_PUSH=1 skips the branch/commit for changelog-only tests.
_release_prepare() {
    local version="$1" changelog="$2" version_file="$3"
    local tag="v${version}"

    # ── DOC REGEN: regenerate wiki pages so they ride the release PR. ─────────
    # Runs on the prepare path so the regenerated docs are committed on the
    # release branch alongside VERSION+CHANGELOG.
    if [[ -n "${ZBUILD_DOC_PUBLISH_CMD:-}" ]]; then
        "$ZBUILD_DOC_PUBLISH_CMD" regen "$REPO_ROOT" || { error "release: doc_publish_regen failed"; exit 1; }
    else
        doc_publish_regen "$REPO_ROOT" || { error "release: doc_publish_regen failed"; exit 1; }
    fi

    # ZBUILD_RELEASE_NO_PUSH: changelog/version-only tests bump the files but do
    # not want the branch/commit machinery. NO_GITHUB without a ZBUILD_GIT_CMD
    # seam likewise skips real git in minimal test contexts.
    if [[ "${ZBUILD_RELEASE_NO_PUSH:-}" == "1" ]]; then
        info "release: ZBUILD_RELEASE_NO_PUSH=1 — bump written, skipping release-branch commit"
        return 0
    fi
    if [[ "${NO_GITHUB:-}" == "true" && -z "${ZBUILD_GIT_CMD:-}" ]]; then
        info "release: NO_GITHUB=true (no ZBUILD_GIT_CMD) — bump written, skipping release-branch commit"
        return 0
    fi

    local git_cmd="${ZBUILD_GIT_CMD:-git}"
    # Branch name: release/<version> by default; overridable for a date-stamped
    # release/auto-YYYYMMDD name via ZBUILD_RELEASE_BRANCH.
    local branch="${ZBUILD_RELEASE_BRANCH:-release/${version}}"

    $git_cmd checkout -b "$branch" || {
        error "release: could not create release branch $branch"
        exit 1
    }
    # Stage ONLY the release artifacts (VERSION + CHANGELOG + regenerated docs) —
    # never a blanket `git add -A`, which could sweep in unrelated worktree state.
    $git_cmd add "$version_file" "$changelog" || true
    # Regenerated docs (may not exist in minimal test contexts — best-effort add).
    $git_cmd add "$REPO_ROOT/docs/wiki" "$REPO_ROOT/README.md" 2>/dev/null || true
    $git_cmd commit -m "chore: release ${tag} — bump VERSION + CHANGELOG + regenerated docs" || {
        error "release: could not commit release bump on $branch"
        exit 1
    }
    success "release: bump committed on branch $branch (ready for PR)"
    if declare -F emit_event >/dev/null 2>&1; then
        emit_event "release.prepared" "tag=$tag" "version=$version" "branch=$branch" || true
    fi
}

# _release_major_preflight <version> — pre-flight checks for a major release.
# Extracts the initiative (A.B) from the post-bump version, prints the label,
# then verifies via ZBUILD_GH_CMD (default: gh) that the GitHub milestone titled
# "Initiative A.B" exists and has zero open issues. Fails rc=1 on either check.
# Runs under --dry-run (it is a gate, not a mutation). --force bypasses it.
_release_major_preflight() {
    local version="$1"
    local initiative; initiative="$(printf '%s' "$version" | cut -d. -f1,2)"
    local label="Initiative ${initiative}"
    local gh_cmd="${ZBUILD_GH_CMD:-gh}"

    info "release: major — releasing ${label}"

    local repo="${ZBUILD_RELEASE_REPO:-}"
    if [[ -z "$repo" ]]; then
        repo="$($gh_cmd repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)"
    fi
    if [[ -z "$repo" ]]; then
        error "release: major preflight — cannot determine repo slug; set ZBUILD_RELEASE_REPO"
        exit 1
    fi
    # Validate the slug before it reaches the API path — a value with '../' segments
    # could redirect the milestone query to an unintended endpoint.
    if [[ ! "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
        error "release: major preflight — refusing malformed repo slug '${repo}' (expected owner/name)"
        exit 1
    fi

    local api_out
    api_out="$($gh_cmd api "repos/${repo}/milestones?state=all" 2>/dev/null || true)"

    local milestone_json
    # Pass the title via --arg (never interpolate into the jq program — a title with a
    # quote/backslash would break the filter or inject jq); take the FIRST match so
    # duplicate milestones don't concatenate into an unparseable multi-object blob.
    milestone_json="$(printf '%s' "$api_out" \
        | jq -c --arg title "$label" '[.[] | select(.title == $title)][0] // empty' 2>/dev/null || true)"

    if [[ -z "$milestone_json" ]]; then
        error "release: major preflight FAILED — no GitHub milestone titled '${label}' found. Create and fully close the milestone before cutting a major release."
        exit 1
    fi

    local open_issues
    open_issues="$(printf '%s' "$milestone_json" | jq -r '.open_issues' 2>/dev/null || echo "")"

    if [[ -z "$open_issues" || ! "$open_issues" =~ ^[0-9]+$ ]]; then
        error "release: major preflight — could not read open_issues from milestone '${label}'"
        exit 1
    fi

    if (( open_issues > 0 )); then
        error "release: major preflight FAILED — milestone '${label}' has ${open_issues} open issue(s). Close all issues before cutting a major release."
        exit 1
    fi

    info "release: major preflight passed — '${label}' exists with all issues closed"
}

# _release_prepend_changelog <changelog_path> <notes> [version] — insert <notes>
# above the first "## [" release section, keeping the file header intact. Atomic write.
# Sets _RELEASE_CHANGELOG_SKIPPED=1 and no-ops when <version>'s section is already
# present: a --ship resume re-runs main()'s pre-split body, and a duplicate section
# dirties the tree and blocks the post-merge checkout (#1601).
# The header match is ANCHORED at line start with the version's dots escaped, and
# $version is format-checked first. An unanchored match would false-positive on prose
# ("see ## [1.2.0.0] for details") and silently skip a legitimate prepend; a $version
# carrying a newline would split the pattern into a fragment matching nearly every line.
_release_prepend_changelog() {
    local path="$1" notes="$2" version="${3:-}"
    _RELEASE_CHANGELOG_SKIPPED=0
    if [[ ! -f "$path" ]]; then
        error "release: CHANGELOG.md not found at $path"
        exit 1
    fi
    # Idempotency guard: if this version's section header already exists, skip.
    local _v_esc="${version//./\\.}"
    if [[ -n "$version" ]] && [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] \
       && grep -qE "^## \[${_v_esc}\]" "$path"; then
        _RELEASE_CHANGELOG_SKIPPED=1
        return 0
    fi
    # Create the temp file in the SAME directory as the target so the final `mv`
    # is a rename within one filesystem (atomic). A temp under $TMPDIR could be a
    # different mount → mv degrades to copy+unlink, which is not atomic.
    local dir; dir="$(cd "$(dirname "$path")" && pwd)"
    local tmp; tmp="$(mktemp "${dir}/.changelog.XXXXXX")"
    local inserted=false line
    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! $inserted && [[ "$line" == '## ['* ]]; then
            printf '%s\n\n' "$notes" >> "$tmp"
            inserted=true
        fi
        printf '%s\n' "$line" >> "$tmp"
    done < "$path"
    # No existing release section (unlikely — [1.0.0] ships): append at end.
    if ! $inserted; then
        printf '\n%s\n' "$notes" >> "$tmp"
    fi
    mv "$tmp" "$path"
}

main "$@"
