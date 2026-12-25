#!/usr/bin/env bash
# scripts/lib/release-ship.sh — publishing a merged release, and --ship, the
# whole release from one command. Sourced by scripts/release.sh, whose locals and
# libraries these functions use.
#
# ZBUILD_GH_PR_CMD (default: gh) — seam for all `gh pr` subcommands used by
# _release_ship (pr create, pr checks, pr merge). Parallel to ZBUILD_GH_RELEASE_CMD
# and ZBUILD_GH_CMD; a single mock binary covers all three in tests.

# _release_publish <version> <tag> <notes> — the PUBLISH path (--force, #1490).
# Runs post-merge on the already-merged tree (release.yml publish job). Builds the
# tarball, creates the annotated tag on the CURRENT (merged) commit, PUSHES the
# tag to origin BEFORE `gh release create` (fixes the "tag exists locally but not
# pushed" failure), publishes the GitHub Release, then pushes the wiki. NO_GITHUB
# without a ZBUILD_GIT_TAG_CMD seam skips tag+publish in minimal test contexts.
_release_publish() {
    local version="$1" tag="$2" notes="$3"

    # ── BUILD THE RELEASE TARBALL (REL-C #875) ────────────────────────────────
    local outdir
    if [[ -n "${ZBUILD_RELEASE_OUTDIR:-}" ]]; then
        outdir="$ZBUILD_RELEASE_OUTDIR"
    else
        outdir="$(mktemp -d)"
    fi
    local tarball
    tarball="$(build_release_tarball "$REPO_ROOT" "$version" "$outdir")" || {
        error "release: tarball build failed"
        exit 1
    }
    success "tarball built: $tarball"

    # ── CREATE + PUSH THE ANNOTATED GIT TAG (REL-D #877 / #1490) ──────────────
    # NO_GITHUB=true (set by setup_test_env) + no ZBUILD_GIT_TAG_CMD seam → skip
    # to prevent real git tag creation in minimal test contexts. Tests that DO
    # mock git tag set ZBUILD_GIT_TAG_CMD.
    local git_tag_cmd="${ZBUILD_GIT_TAG_CMD:-git}"
    local _skip_publish=false
    if [[ "${NO_GITHUB:-}" == "true" && -z "${ZBUILD_GIT_TAG_CMD:-}" ]]; then
        info "release: NO_GITHUB=true (no ZBUILD_GIT_TAG_CMD) — skipping git tag + publish"
        _skip_publish=true
    else
        # --force always re-tags: the merged commit is the release commit.
        if grep -qF "$tag" <<< "$($git_tag_cmd tag -l "$tag" 2>/dev/null)"; then
            info "release: tag $tag already exists — --force set, re-tagging"
            $git_tag_cmd tag -d "$tag" 2>/dev/null || true
        fi
        $git_tag_cmd tag -a "$tag" -m "Release $version" || {
            error "release: git tag $tag failed"
            exit 1
        }
        success "git tag created: $tag"
        # #1490: PUSH THE TAG TO ORIGIN *BEFORE* `gh release create`. gh refuses
        # to create a release for a tag that exists only locally — the root-cause
        # failure this issue fixes. --force overwrites a stale remote tag.
        $git_tag_cmd push --force origin "$tag" || {
            error "release: could not push tag $tag to origin"
            exit 1
        }
        success "git tag pushed to origin: $tag"
        if declare -F emit_event >/dev/null 2>&1; then
            emit_event "release.tagged" "tag=$tag" "version=$version" || true
        fi
        # ── DOC REGEN (build-content phase): regenerate wiki pages after VERSION stamp ──
        if [[ -n "${ZBUILD_DOC_PUBLISH_CMD:-}" ]]; then
            "$ZBUILD_DOC_PUBLISH_CMD" regen "$REPO_ROOT" || { error "release: doc_publish_regen failed"; exit 1; }
        else
            doc_publish_regen "$REPO_ROOT" || { error "release: doc_publish_regen failed"; exit 1; }
        fi
    fi

    # ── PUBLISH THE GITHUB RELEASE (REL-D #877) ───────────────────────────────
    local gh_cmd="${ZBUILD_GH_RELEASE_CMD:-gh}"
    if $_skip_publish; then
        : # gate-focused test context without a gh release mock — skip publish
    else
        local sums_file="$outdir/SHA256SUMS"
        local release_exists=false
        if $gh_cmd release view "$tag" >/dev/null 2>&1; then
            release_exists=true
        fi
        # Write notes to a temp file to avoid shell-quoting issues with multi-line content.
        local notes_file; notes_file="$(mktemp)"
        printf '%s\n' "$notes" > "$notes_file"
        # GitHub refuses a release body over 125000 characters: longer notes give way
        # to their heading and a link to their list in CHANGELOG.md at the tag. Bytes
        # are counted, never fewer than characters, whatever the locale.
        if (( $(wc -c < "$notes_file") > 125000 )); then
            printf '%s\n\n%s\n' "${notes%%$'\n'*}" "This release's issues and pull requests are listed in [CHANGELOG.md](https://github.com/$(_rn_repo_slug)/blob/${tag}/CHANGELOG.md): the list is longer than a GitHub release's notes may be." > "$notes_file"
        fi
        local -a gh_args=("$tag" "$tarball" "$sums_file"
            "--title" "zbuild $tag"
            "--notes-file" "$notes_file")
        # Attach any .asc or .sig signature file from the signing backend.
        local sig_file=""
        for sig_file in "$outdir/"*.asc "$outdir/"*.sig; do
            [[ -f "$sig_file" ]] && gh_args+=("$sig_file")
        done
        if $release_exists; then
            info "release: GitHub Release $tag already exists — --force set, deleting and recreating"
            $gh_cmd release delete "$tag" --yes 2>/dev/null || true
        fi
        $gh_cmd release create "${gh_args[@]}" || {
            rm -f "$notes_file"
            error "release: gh release create failed for $tag"
            exit 1
        }
        rm -f "$notes_file"
        success "GitHub Release published: $tag"
        # ── DOC WIKI (publish phase): push generated wiki pages to .wiki.git ──────
        if [[ -n "${ZBUILD_DOC_PUBLISH_CMD:-}" ]]; then
            "$ZBUILD_DOC_PUBLISH_CMD" wiki "$REPO_ROOT" "$version" || { error "release: doc_publish_wiki failed"; exit 1; }
        else
            doc_publish_wiki "$REPO_ROOT" "$version" "false" || { error "release: doc_publish_wiki failed"; exit 1; }
        fi
        if declare -F emit_event >/dev/null 2>&1; then
            emit_event "release.published" "tag=$tag" "version=$version" || true
        fi
    fi
}

# _release_ship_preflight — validate the starting state for --ship BEFORE any
# working-tree mutation: gh is authed, the tree is clean, and HEAD is on main.
# Runs from main() prior to the VERSION/CHANGELOG stamp (which dirties the tree by
# design). Uses ZBUILD_GH_CMD (the general gh seam) for auth — NOT ZBUILD_GH_PR_CMD,
# which is scoped to `gh pr` subcommands — and ZBUILD_GIT_CMD for the git checks.
_release_ship_preflight() {
    local gh_cmd="${ZBUILD_GH_CMD:-gh}"
    local git_cmd="${ZBUILD_GIT_CMD:-git}"
    if ! $gh_cmd auth status >/dev/null 2>&1; then
        error "release --ship: gh auth check failed — run 'gh auth login' first"
        exit 1
    fi
    if ! $git_cmd diff --quiet 2>/dev/null || ! $git_cmd diff --cached --quiet 2>/dev/null; then
        error "release --ship: working tree is dirty — commit or stash changes first"
        exit 1
    fi
    local current_branch
    current_branch="$($git_cmd rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")"
    if [[ "$current_branch" != "main" && "$current_branch" != release/* ]]; then
        error "release --ship: HEAD is on '${current_branch}', not 'main' (or a release/* branch) — switch to main first"
        exit 1
    fi
}

# _release_ship <version> <tag> <notes> <changelog> <version_file> [yes]
# The SHIP path (--ship): one-shot prepare→push→PR→checks-wait→confirm→merge→publish.
# All locals are pinned from main() — never recomputed here. Always gated (--force
# is disallowed at arg-parse). Preflight (auth/clean-tree/on-main) already ran in
# main() BEFORE the tree was mutated. Seams: ZBUILD_GH_PR_CMD (default: gh) for all
# gh pr subcommands; ZBUILD_GIT_CMD (default: git) for branch push + checkout/pull;
# ZBUILD_SHIP_CHECKS_TIMEOUT (default: 1800) bounds the checks-wait step;
# ZBUILD_SHIP_CONFIRM_ANSWER (when set) is used verbatim as the y/N answer instead
# of prompting /dev/tty (a plain string seam for non-interactive environments — it
# is NEVER executed, so it carries no command-exec surface).
_release_ship() {
    local version="$1" tag="$2" notes="$3" changelog="$4" version_file="$5" yes="${6:-false}"
    local gh_pr_cmd="${ZBUILD_GH_PR_CMD:-gh}"
    local git_cmd="${ZBUILD_GIT_CMD:-git}"
    local checks_timeout="${ZBUILD_SHIP_CHECKS_TIMEOUT:-1800}"
    [[ "$checks_timeout" =~ ^[0-9]+$ ]] || checks_timeout=1800

    local branch="${ZBUILD_RELEASE_BRANCH:-release/${version}}"
    local pr_ref=""

    # ── Resume detection: probe remote branch + open PR before step 1 ─────────
    # Three states: (a) open PR exists → resume from step 4; (b) branch at
    # origin but no PR → resume from step 3; (c) neither → normal flow (step 1).
    local _resume_from=1
    local _remote_ref
    _remote_ref="$($git_cmd ls-remote origin "refs/heads/${branch}")" || {
        error "release --ship: could not query remote branch state — check network and git auth"
        exit 1
    }
    if [[ -n "$_remote_ref" ]]; then
        local _pr_list_out _pr_number
        _pr_list_out="$($gh_pr_cmd pr list --head "$branch" --base main --state open \
            --json number,url)" || {
            error "release --ship: could not list open PRs — check gh auth and network"
            exit 1
        }
        if ! jq -e 'type == "array"' >/dev/null 2>&1 <<< "$_pr_list_out"; then
            error "release --ship: unexpected gh pr list response (not an array): ${_pr_list_out}"
            exit 1
        fi
        _pr_number="$(jq -r '.[0].number // empty' 2>/dev/null <<< "$_pr_list_out" || true)"
        if [[ -n "$_pr_number" && "$_pr_number" =~ ^[0-9]+$ ]]; then
            pr_ref="$_pr_number"
            _resume_from=4
            info "release --ship: resuming from step 4/7 (PR #${pr_ref} already open for ${branch})"
        else
            _resume_from=3
            info "release --ship: resuming from step 3/7 (branch ${branch} at origin, no open PR)"
        fi
    fi

    # ── Step 1/7: prepare (branch + commit) ───────────────────────────────────
    if (( _resume_from <= 1 )); then
        info "release --ship: [1/7] prepare: bump VERSION+CHANGELOG, create branch release/${version}"
        _release_prepare "$version" "$changelog" "$version_file"
        success "release --ship: [1/7] prepare done — branch release/${version} committed"
    fi

    # ── Step 2/7: push release branch to origin ───────────────────────────────
    if (( _resume_from <= 2 )); then
        info "release --ship: [2/7] push: release/${version} → origin"
        $git_cmd push origin "$branch" || {
            error "release --ship: could not push branch $branch to origin"
            exit 1
        }
        success "release --ship: [2/7] branch $branch pushed to origin"
    fi

    # ── Step 3/7: gh pr create — capture the PR ref so the checks-wait and
    #    merge steps target THIS PR explicitly, not gh's current-branch
    #    autodetection (never pass the branch name where a PR id is expected).
    if (( _resume_from <= 3 )); then
        info "release --ship: [3/7] PR create: chore: release ${tag}"
        local pr_url
        pr_url="$($gh_pr_cmd pr create \
            --title "chore: release ${tag}" \
            --body "$notes" \
            --base main \
            --head "$branch")" || {
            error "release --ship: gh pr create failed"
            exit 1
        }
        pr_ref="${pr_url##*/}"
        if [[ ! "$pr_ref" =~ ^[0-9]+$ ]]; then
            error "release --ship: could not determine PR number from 'gh pr create' output: ${pr_url}"
            exit 1
        fi
        success "release --ship: [3/7] PR #${pr_ref} created for ${tag}"
    fi

    # ── Step 4/7: checks-wait (bounded by ZBUILD_SHIP_CHECKS_TIMEOUT) ─────────
    # timeout strips the bound in the test mock; in production it kills the
    # gh process if checks don't complete within the deadline.
    info "release --ship: [4/7] checks-wait: PR #${pr_ref} (timeout ${checks_timeout}s)"
    # `--required` scopes the wait to the repo's REQUIRED status checks only
    # (branch protection), matching what actually blocks a merge. Without it,
    # an advisory-only check (e.g. an AI code-review job with no bearing on
    # mergeability) can abort ship on a flake even though a human merging the
    # same PR by hand would proceed — found live during #1501, PR #1510.
    #
    # `gh pr checks --watch --fail-fast` also treats ZERO checks reported as an
    # immediate hard failure — but GitHub Actions has not always registered the
    # PR's check runs yet at the instant the PR is created (a real race, also
    # found live during #1501). Grace-poll (no --watch) until at least one
    # required check is reported, THEN hand off to --watch --fail-fast for the
    # real wait. Bounded by ZBUILD_SHIP_CHECKS_REGISTER_GRACE (default 60s);
    # after it elapses with still no checks, fall through to --watch
    # --fail-fast, which fails exactly as before (no behavior change if checks
    # genuinely never register).
    local _register_grace="${ZBUILD_SHIP_CHECKS_REGISTER_GRACE:-60}"
    local _register_interval="${ZBUILD_SHIP_CHECKS_REGISTER_INTERVAL:-5}"
    local _waited=0 _probe
    while :; do
        _probe="$("$gh_pr_cmd" pr checks "$pr_ref" --required 2>&1 || true)"
        grep -q 'no checks reported' <<< "$_probe" || break
        (( _waited >= _register_grace )) && break
        sleep "$_register_interval"
        _waited=$(( _waited + _register_interval ))
    done
    # #1752 left this call as it is: release tooling (Initiative 1.1), and moving
    # it to the shared helper changes how --ship behaves on macOS — its own issue.
    if ! timeout "$checks_timeout" "$gh_pr_cmd" pr checks "$pr_ref" --watch --fail-fast --required; then # lint-bare-timeout:allow: release tooling; changing its behaviour is outside #1752
        error "release --ship: PR #${pr_ref} required checks failed or timed out (${checks_timeout}s) — NOT merging or publishing (PR left open)"
        exit 1
    fi
    success "release --ship: [4/7] PR #${pr_ref} checks passed"

    # ── Step 5/7: confirm gate (skipped when --yes / ZBUILD_SHIP_YES=1) ───────
    # Prompt goes to stderr so it appears even when stdout is piped.
    # ZBUILD_SHIP_CONFIRM_ANSWER seam: when set, its value IS the answer (a plain
    # string, never executed) — allows non-interactive tests without a real TTY.
    info "release --ship: [5/7] confirm: version ${version}, tag ${tag}, PR #${pr_ref}"
    if ! $yes; then
        printf 'Proceed with merge+publish? [y/N] ' >&2
        local _answer
        if [[ -n "${ZBUILD_SHIP_CONFIRM_ANSWER:-}" ]]; then
            _answer="${ZBUILD_SHIP_CONFIRM_ANSWER}"
        else
            read -r _answer < /dev/tty
        fi
        if [[ "$_answer" != "y" && "$_answer" != "Y" ]]; then
            error "release --ship: merge+publish aborted (confirm gate)"
            exit 1
        fi
    fi
    success "release --ship: [5/7] confirmed — proceeding with merge+publish"

    # ── Step 6/7: merge (squash + sync to merged HEAD) ────────────────────────
    # fast-forward only — never fabricate a merge commit on main, which would
    # make the release tag point at it.
    info "release --ship: [6/7] merge: PR #${pr_ref} --squash → main"
    $gh_pr_cmd pr merge "$pr_ref" --squash || {
        error "release --ship: gh pr merge --squash failed"
        exit 1
    }
    # #1601: main()'s pre-split body re-stamps CHANGELOG/VERSION on EVERY invocation,
    # including a resume. When the resume runs from main (where the section is not yet
    # present, so the idempotency guard cannot fire), those stamps sit uncommitted and
    # block the checkout/pull below — the same class of failure as the duplicate section.
    # The PR is merged at this point, so main carries the authoritative content and the
    # local stamps are redundant by definition. Preflight guaranteed a clean tree at
    # entry, so nothing discarded here can be user work. Tolerates failure: the paths
    # are test-overridable and may sit outside the repo; a genuinely dirty tree still
    # fails loudly at the checkout/pull below.
    $git_cmd checkout -- "$changelog" "$version_file" 2>/dev/null || true
    $git_cmd checkout main || {
        error "release --ship: could not switch to main after merge"
        exit 1
    }
    $git_cmd pull --ff-only || {
        error "release --ship: could not fast-forward main after merge"
        exit 1
    }
    success "release --ship: [6/7] PR #${pr_ref} merged, main updated to merged HEAD"

    # ── Step 7/7: publish (tag + push tag + gh release + wiki) ───────────────
    info "release --ship: [7/7] publish: git tag ${tag} → push → gh release create → wiki"
    _release_publish "$version" "$tag" "$notes"
    success "release --ship: [7/7] published ${tag}"
}
