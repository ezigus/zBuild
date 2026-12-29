#!/usr/bin/env bash
# tests/lib/test-helpers-repos.sh — temporary git repositories, template overlays, mock cycle stages and run-state helpers: a part of
# tests/lib/test-helpers.sh, which sources it (split to keep each file under 500
# lines, ADR-065). Not sourced on its own.

# ─── setup_git_temp_repo ─────────────────────────────────────────────────────
# Creates a real, minimal git repo under $TEST_TEMP_DIR/<name> with one
# initial commit. Returns its absolute path on stdout. Used by integration
# tests that exercise real `git checkout`/`git symbolic-ref` against an
# isolated repo (issue #484).
#
# Usage:
#   repo="$(setup_git_temp_repo myrepo)"
#   (cd "$repo" && some_test)
setup_git_temp_repo() {
    local name="${1:-gitrepo}"
    local repo="$TEST_TEMP_DIR/$name"
    mkdir -p "$repo" 2>/dev/null || return 1
    (
        # #2103 / ADR-058: the cd MUST be fatal. `set -e` is inert inside this
        # subshell because its status is tested by `|| return 1` below, so a
        # failed cd would otherwise run every git command in the CALLER'S
        # checkout — which is exactly what committed seed.txt into a real
        # worktree and pushed a branch to the real origin on 2026-09-15.
        cd "$repo" || exit 1
        # Use the real git binary (not whatever PATH shim may be present).
        local real_git
        real_git="$(command -v git 2>/dev/null || true)"
        # If a shim like the parity-fixture mock is on PATH, fall back to
        # well-known absolute locations.
        if [[ -z "$real_git" ]]; then
            for c in /usr/bin/git /usr/local/bin/git /opt/homebrew/bin/git; do
                [[ -x "$c" ]] && real_git="$c" && break
            done
        fi
        [[ -z "$real_git" ]] && return 1
        "$real_git" init -q -b main 2>/dev/null || "$real_git" init -q
        "$real_git" config user.email "test@zbuild.local"
        "$real_git" config user.name "zbuild-test"
        "$real_git" config commit.gpgsign false
        echo "seed" > seed.txt
        "$real_git" add seed.txt
        "$real_git" commit -q -m "seed"
        # Normalize default branch name to 'main' for predictable tests.
        local cur
        cur="$("$real_git" symbolic-ref --short HEAD 2>/dev/null || echo main)"
        if [[ "$cur" != "main" ]]; then
            "$real_git" branch -m "$cur" main 2>/dev/null || true
        fi
    ) >/dev/null 2>&1 || return 1
    printf '%s\n' "$repo"
}

# ── setup_git_master_origin (#2103) ──────────────────────────────────────────
# A bare origin whose default branch is `master` (not `main`), seeded with one
# commit, plus a working clone of it whose origin/HEAD → origin/master. Prints
# the clone's path; prints nothing and returns 1 on any setup failure. Extracted
# from tests/integration/intake-branch-ahead-count-test.sh, where a failed seed
# clone let the seeding subshell run — and `git push origin HEAD:master` — in
# the caller's checkout against the caller's origin. Every cd here is fatal
# because each subshell's status is tested (see setup_git_temp_repo).
#
# Usage:
#   clone="$(setup_git_master_origin a)" || fail "setup"
setup_git_master_origin() {
    local label="${1:-m}"
    local bare="$TEST_TEMP_DIR/bare-${label}.git"
    local work="$TEST_TEMP_DIR/work-${label}"
    local tmp_init="$TEST_TEMP_DIR/init-${label}"

    git init --bare "$bare" >/dev/null 2>&1 || { printf ''; return 1; }
    git -C "$bare" symbolic-ref HEAD "refs/heads/master" 2>/dev/null || { printf ''; return 1; }

    # Seed via a throwaway clone. The clone's OWN rc is checked before the
    # subshell so a clone failure never reaches the cd; the cd is fatal anyway.
    git clone "$bare" "$tmp_init" >/dev/null 2>&1 || { printf ''; return 1; }
    (
        cd "$tmp_init" || exit 1
        git config user.email "test@zbuild.local" || exit 1
        git config user.name "zbuild-test" || exit 1
        git config commit.gpgsign false || exit 1
        # Unborn HEAD: -b names the branch regardless of init.defaultBranch.
        git checkout -q -b master 2>/dev/null || git symbolic-ref HEAD refs/heads/master || exit 1
        echo "seed" > seed.txt || exit 1
        git add seed.txt || exit 1
        git commit -q -m "seed" || exit 1
        git push -q origin HEAD:"refs/heads/master" || exit 1
    ) >/dev/null 2>&1 || { printf ''; return 1; }
    rm -rf "$tmp_init"

    # The bare repo MUST now carry master; a bare `.git` check downstream cannot
    # tell "seeded" from "empty", and an unborn HEAD makes `checkout master` a no-op.
    git -C "$bare" show-ref --verify --quiet refs/heads/master || { printf ''; return 1; }

    git clone "$bare" "$work" >/dev/null 2>&1 || { printf ''; return 1; }
    (
        cd "$work" || exit 1
        git config user.email "test@zbuild.local" || exit 1
        git config user.name "zbuild-test" || exit 1
        git config commit.gpgsign false || exit 1
    ) >/dev/null 2>&1 || { printf ''; return 1; }

    printf '%s\n' "$work"
}

# ── install_template_overlay (#1270) ─────────────────────────────────────────
# Copy one or more template fixtures into a repo's per-repo override dir
# (<repo>/.zbuild/templates/<id>.yaml), the generic ADR-027 overlay seam. A test
# that then runs the engine with CWD = <repo> resolves the fixture WITHOUT any
# env var and WITHOUT writing into the tracked config/templates/ — the overlay
# lives entirely inside the test's temp repo (reaped by the master EXIT/INT/TERM
# trap). This replaces the #1268 ZBUILD_TEMPLATES_DIR seam (reverted in #1270):
# no ambient env, no global state; hermeticity comes from CWD isolation.
#
# Each fixture is a `.zbuild/templates/` overlay, so it MUST carry `extends: <id>`
# (ADR-027). The shipped base it extends (usually `simple`) is read from the
# engine tree unchanged — only the overlay id needs a fixture.
#
# Usage: install_template_overlay <repo> <id> [<id> ...]
# install_simple_loop_continue <repo> — overlay template `simple-loop-continue`:
# the shipped simple.yaml with delivery_loop set to on_max: continue, and without
# its stop_run_on_fail (which ends the run when the build loop does not pass).
# #2241: simple.yaml's outer loop is on_max: halt, and the runner honours it.
# Tests whose subject is the CONTINUE path past an exhausted loop (#766, #1217)
# drive this instead — generated from the real template at test time, so it
# never drifts from it. (#2369: the design loop it once also changed is retired.)
install_simple_loop_continue() {
    local _repo="${1:?install_simple_loop_continue: <repo> required}" _src_root
    _src_root="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)"
    mkdir -p "$_repo/.zbuild/templates"
    awk '
        /^id: simple$/ { print "id: simple-loop-continue"; print "extends: simple"; next }
        /^delivery_loop:/ { in_dl = 1; print; next }
        in_dl && /^[a-z_-]+:/ { in_dl = 0 }
        in_dl && /^  on_max: halt$/ { print "  on_max: continue"; next }
        in_dl && /^  stop_run_on_fail:/ { next }
        { print }
    ' "$_src_root/config/templates/simple.yaml" > "$_repo/.zbuild/templates/simple-loop-continue.yaml"
    grep -q '^id: simple-loop-continue$' "$_repo/.zbuild/templates/simple-loop-continue.yaml" || return 1
    # Committed, as install_template_overlay_committed does: an untracked
    # overlay leaves the tree dirty and intake refuses to start on it.
    local _git; _git="$(command -v git 2>/dev/null || echo /usr/bin/git)"
    "$_git" -C "$_repo" add .zbuild/templates >/dev/null 2>&1 || return 1
    "$_git" -C "$_repo" commit -q -m "add test template overlay" >/dev/null 2>&1 || return 1
}

install_template_overlay() {
    local _repo="$1"; shift
    # Fail fast on an empty repo arg (e.g. an unset OVERLAY_REPO): otherwise we'd
    # mkdir/cp into /.zbuild/templates and fail later with a confusing error.
    if [[ -z "$_repo" ]]; then
        echo "install_template_overlay: <repo> argument required (got empty)" >&2
        return 1
    fi
    mkdir -p "$_repo/.zbuild/templates"
    # The overlay is test setup, not work: kept out of `git status` so the
    # engine's dirty-tree check (#2367) does not refuse the run.
    if [[ -d "$_repo/.git/info" ]] && ! grep -qxF '/.zbuild/' "$_repo/.git/info/exclude" 2>/dev/null; then
        printf '/.zbuild/\n' >> "$_repo/.git/info/exclude"
    fi
    # Repo root derived from THIS helper's location (…/tests/lib → repo root),
    # not the caller's cwd, so it resolves regardless of where the test runs.
    local _hdir _src_root
    _hdir="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
    _src_root="$(cd "$_hdir/../.." && pwd)"
    local _id _src
    for _id in "$@"; do
        _src="$_src_root/tests/fixtures/templates/${_id}.yaml"
        if [[ ! -f "$_src" ]]; then
            echo "install_template_overlay: fixture not found: $_src" >&2
            return 1
        fi
        cp "$_src" "$_repo/.zbuild/templates/${_id}.yaml"
    done
}

# install_template_overlay_committed <repo> <id> [<id> ...]
# Like install_template_overlay, but COMMITS the overlay into the repo's git
# HEAD. Needed when the runner (or a nested runner) rsyncs the repo and runs
# `git checkout HEAD -- . && git clean -fdq`, which would wipe an untracked
# overlay (state-root-isolation section F, SPEC-7).
install_template_overlay_committed() {
    local _repo="$1"
    install_template_overlay "$@" || return 1
    local real_git
    real_git="$(command -v git 2>/dev/null || true)"
    if [[ -z "$real_git" ]]; then
        for c in /usr/bin/git /usr/local/bin/git /opt/homebrew/bin/git; do
            [[ -x "$c" ]] && real_git="$c" && break
        done
    fi
    [[ -z "$real_git" ]] && { echo "install_template_overlay_committed: git not found" >&2; return 1; }
    "$real_git" -C "$_repo" add .zbuild/templates >/dev/null 2>&1 || return 1
    "$real_git" -C "$_repo" commit -q -m "add test template overlay" >/dev/null 2>&1 || return 1
}

# ── install_cycle_mock_stages (ADR-021, #512) ─────────────────────────────────
# Generate plugins for a cycle whose per-stage verdict depends on ZBUILD_CYCLE_ITER.
#
# Usage:
#   install_cycle_mock_stages <plugins_root> <cycle_id> <stage_id> <iter1:iter2:...>
#
# Each stage emits the verdict declared at index (iter-1). Trailing iters reuse
# the last declared verdict. The plugin also writes the primary artifact to
# state/artifacts/<stage>/primary.txt so feedback wiring has something to copy.
install_cycle_mock_stages() {
    # shellcheck disable=SC2034
    local plugins_root="$1" cycle_id="$2" stage_id="$3" verdicts="$4"
    local dir="$plugins_root/agent/$stage_id"
    mkdir -p "$dir"
    local fn="${stage_id//-/_}_run"
    local _px; _px="$(zb_test_id_prefix "$plugins_root")"
    cat > "$dir/manifest.yaml" <<EOF
id: $stage_id
name: Cycle Mock $stage_id
kind: agent
id_prefix: $_px
version: 0.0.1
hooks:
  run: $fn
provides:
  artifact_type: primary.txt
outputs:
  - path: $stage_id/primary.txt
requires:
  core:
    - redaction
EOF
    cat > "$dir/plugin.sh" <<PLUGIN
${fn}() {
    local stage_id="\$1" state_file="\$2"
    local iter="\${ZBUILD_CYCLE_ITER:-1}"
    local verdicts="$verdicts"
    local IFS_save="\$IFS"; IFS=':'
    # shellcheck disable=SC2206
    local -a vs=(\$verdicts)
    IFS="\$IFS_save"
    local idx=\$(( iter - 1 ))
    [[ \$idx -ge \${#vs[@]} ]] && idx=\$(( \${#vs[@]} - 1 ))
    local v="\${vs[\$idx]:-pass}"
    local sdir="\${ZBUILD_STATE_DIR:-\${ZBUILD_STATE_ROOT:-\$HOME/.zbuild/state}}"
    mkdir -p "\$sdir/artifacts/$stage_id"
    printf 'iter=%s verdict=%s\n' "\$iter" "\$v" > "\$sdir/artifacts/$stage_id/primary.txt"
    # Persist verdict where runner_read_stage_verdict can find it. The simplest
    # path: write to state via jq inline (we lack the verdict.sh API surface in
    # this stub). cycle_dispatch_stage reads _CYCLE_DISPATCH_VERDICT, so set it
    # via the state file mechanism the orchestrator scrapes.
    export _CYCLE_DISPATCH_VERDICT="\$v"
    export _CYCLE_DISPATCH_STATUS="complete"
    [[ "\$v" == "fail" ]] && return 1
    return 0
}
PLUGIN
    zb_test_stages "$plugins_root"
    printf '%s\n' "$dir"
}

# Assert no direct anthropic API calls were made (chokepoint enforcement)
mock_anthropic_api() {
  local mock_dir="${ZBUILD_TEST_TMP:-/tmp}/mocks/$$"
  mkdir -p "$mock_dir"
  cat > "$mock_dir/curl" <<'MOCKEOF'
#!/usr/bin/env bash
if grep -q 'anthropic' <<< "$(printf '%s\n' "$@")"; then
  echo "[mock] ERROR: direct anthropic API call detected — must go through core/redaction" >&2
  exit 1
fi
exec /usr/bin/curl "$@"
MOCKEOF
  chmod +x "$mock_dir/curl"
  export PATH="$mock_dir:$PATH"
}

# ─── zb_expected_run_state_dir <repo_dir> <issue> <goal> <run_id> ────────────
# The state dir a run WILL use, derived from the SAME resolver the writer uses
# (#141, ADR-059 §1) rather than by hardcoding a layout shape.
#
# Six integration tests pinned `<state_root>/runs/<run_id>` as a literal. That
# made them assertions about the SHAPE of the layout rather than about the
# isolation property each was actually written to prove — so the #141 move broke
# all six at once while none of them was testing the thing that moved. Deriving
# the path keeps each test pinned to its own property and lets the layout change
# again without a six-file sweep.
#
# Honours the caller's HOME / ZBUILD_*_ROOT, and runs with cwd = <repo_dir>
# because the repo segment comes from that repo's git remote.
zb_expected_run_state_dir() {
    local repo="${1:-}" issue="${2:-}" goal="${3:-}" rid="${4:-}"
    local root; root="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)"
    (
        cd "$repo" 2>/dev/null || exit 1
        # shellcheck source=../../core/state/layout.sh
        source "$root/core/state/layout.sh" || exit 1
        # shellcheck source=../../scripts/lib/identity.sh
        source "$root/scripts/lib/identity.sh" || exit 1
        local key=""
        key="$(zbuild_run_key "$issue" "$goal" 2>/dev/null || true)"
        zbuild_layout_run_state_dir "$key" "$rid"
    )
}

# zb_test_issue_output <dir> <issue text> — the issue as hydrate keeps it: its
# issue-text records, written by hydrate's own writer (_hydrate_texts_write, a
# run's text: no title), so a stage finds the issue by what the records hold
# (#2680: no stage keeps a copy of it). Prints the file's path.
zb_test_issue_output() {
    local dir="$1" text="$2"
    mkdir -p "$dir"
    ( declare -F _hydrate_texts_write >/dev/null 2>&1 \
        || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/plugins/tool/hydrate/lib/texts.sh"
      ZBUILD_CURRENT_STAGE=hydrate _hydrate_texts_write "$dir/hydrate-output.json" "$(jq -nc --arg t "$text" '{body: $t}')" goal
    ) >/dev/null 2>&1 && [[ -s "$dir/hydrate-output.json" ]] \
        || { printf 'zb_test_issue_output: hydrate kept no issue text in %s\n' "$dir" >&2; return 1; }
    printf '%s\n' "$dir/hydrate-output.json"
}

# zb_test_test_run_output <dir> <pass|fail> [passed] [failed] — a test run's
# result written by the test stage's own writer (_test_write_result), in a
# subshell. Prints its path.
zb_test_test_run_output() {
    local dir="$1" v="$2" p="${3:-1}" f="${4:-0}" ec=0 d=complete
    [[ "$v" == pass ]] || { ec=1; }
    mkdir -p "$dir"
    ( unset ZBUILD_STAGE_FILE; export ZBUILD_CURRENT_STAGE=test   # as test runs
        source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/plugins/tool/test/plugin.sh" >/dev/null 2>&1
        _test_write_result "$dir/test-output.json" "$v" "$d" "$ec" "$p" "$f" \
            "unit: $p/$((p + f)) passed" "false" "npm test" "" "full"
    ) >/dev/null 2>&1 && [[ -s "$dir/test-output.json" ]] \
        || { printf 'zb_test_test_run_output: test wrote no result in %s\n' "$dir" >&2; return 1; }
    printf '%s\n' "$dir/test-output.json"
}

# zb_test_coverage_ok <prompt> — design's coverage check answering that it
# finds nothing (#2464, ADR-067 §6): every requirement it is asked about
# covered, and every SPEC it is shown in full ok — one line each (#2470) —
# read off the prompt it was asked, as the real judge reads them.
zb_test_coverage_ok() {
    local l sec=""
    while IFS= read -r l; do
        case "$l" in
            REQUIREMENTS:) sec=r; continue ;;
            ACCEPTANCE:)   sec=a; continue ;;
            "OTHER SPECS —"*|TESTFILES:) sec=""; continue ;;
        esac
        if [[ "$sec" == r && "$l" =~ ^-[[:space:]]+([A-Za-z0-9]+-[0-9]+): ]]; then
            printf '%s: covered\n' "${BASH_REMATCH[1]}"
        elif [[ "$sec" == a && "$l" =~ ^([A-Z][A-Z0-9][A-Z0-9][A-Z0-9]?[A-Z0-9]?[A-Z0-9]?-[0-9]+)(\[[a-z-]+\])?: ]]; then
            printf '%s: ok\n' "${BASH_REMATCH[1]}"
        fi
    done <<< "$1"
}

# zb_test_acceptance_ok <prompt> — issue-acceptance answering that every
# requirement the prompt lists under ISSUE REQUIREMENTS is met (#2464).
zb_test_acceptance_ok() {
    local l sec=""
    while IFS= read -r l; do
        case "$l" in
            "ISSUE REQUIREMENTS:") sec=r; continue ;;
            REQUIREMENTS:|DIFF:) sec=""; continue ;;
        esac
        [[ "$sec" == r && "$l" =~ ^-[[:space:]]+([A-Za-z0-9]+-[0-9]+): ]] && printf 'MET: %s\n' "${BASH_REMATCH[1]}"
    done <<< "$1"
    return 0
}

# zb_test_author_holds <prompt> — test-author's model finding nothing wrong: holds
# on each record its Records asks it to answer, in the reply file its prompt names.
zb_test_author_holds() {
    declare -F zb_test_seen_holds >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-fixtures.sh"
    local rf; rf="$(grep -m1 -oE '/[^ ]*/test-author-reply\.txt' <<< "$1")"
    [[ -z "$rf" ]] || zb_test_seen_holds "$1" TA >> "$rf"
}

# zb_test_check_ok <prompt> — test-author's check answering that every test
# holds: in the record form (#2678), a holds note on each test record the
# prompt shows; in the older forms, one ok line per SPEC (#2470), and each
# untagged line no assertion (#2575). rc 1 when <prompt> is not that check's.
zb_test_check_ok() {
    local l
    # #2678: test-author's check in the record form — each test record its
    # Records marks answer this holds.
    if [[ "$1" == *"Your job: judge each test record"* ]]; then
        declare -F zb_test_marked_holds >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-fixtures.sh"
        zb_test_marked_holds "$1" test
        return 0
    fi
    if [[ "$1" == *"carry no requirement's tag"* ]]; then
        while IFS= read -r l; do
            [[ "$l" =~ ^-\ (.+\ line\ [0-9]+):\  ]] && printf -- '- %s: not an assertion\n' "${BASH_REMATCH[1]}"
        done <<< "$1"
        return 0
    fi
    [[ "$1" == *"judge every part of it against its test"* ]] || return 1
    while IFS= read -r l; do
        [[ "$l" =~ ^\#\#\#\ ([A-Z][A-Z0-9_]*-[0-9]+)$ ]] && printf '%s: ok\n' "${BASH_REMATCH[1]}"
    done <<< "$1"
    return 0
}

# zb_test_prompt_write_path <prompt text> — the file a stage's prompt tells its
# model to write: the path on the line after "EXACT absolute path:". A fake
# model writes there, as the real one does, so a test never assumes which file
# the stage hands its model (ADR-067 §1: design's is its working copy).
zb_test_prompt_write_path() {
    awk '/EXACT absolute path:/ { getline; sub(/^[[:space:]]+/, ""); print; exit }' <<< "${1-}"
}

# zb_test_lens_jobs <lens>... — a job text and a lens stage for each made-up
# lens a test runs, beside the shipped ones (#2548: a lens with no job reviews
# nothing; #2679: nor one with no prefix; ADR-054: each lens is a stage,
# lens-<lens>, in the test's stages root). Points the review-lens job folder at
# a copy in the test's temp dir.
zb_test_lens_jobs() {
    local _d="${TEST_TEMP_DIR:?}/lens-jobs" _id _n=0 _px _sr _tpl
    local _src="${BASH_SOURCE[0]%/*}/../../plugins/agent/review-lens"
    _tpl="${BASH_SOURCE[0]%/*}/../../config/stages/lens-security.yaml"
    mkdir -p "$_d"
    cp "$_src"/lenses/*.md "$_d/" 2>/dev/null || true
    zb_test_stages "${ZBUILD_PLUGINS_ROOT:-$TEST_TEMP_DIR/plugins}"
    _sr="$ZBUILD_STAGES_ROOT"
    for _id in "$@"; do
        printf 'What this lens looks for: anything the change gets wrong (the %s test lens).\n' "$_id" > "$_d/$_id.md"
        # Q then a letter: no shipped stage's prefix starts with Q.
        _px="Q$(printf "\\$(printf '%03o' $((65 + _n)))")"; _n=$((_n + 1))
        sed -e "s/^id: .*/id: lens-$_id/" -e "s/^id_prefix: .*/id_prefix: $_px/" \
            -e "s/lens-security/lens-$_id/g" -e "s/lens_security_/lens_${_id//-/_}_/g" \
            -e "s/^  lens: .*/  lens: $_id/" "$_tpl" > "$_sr/lens-$_id.yaml"
    done
    _RL_LENSES_DIR="$_d"
}

# zb_test_lens_lines <answer> [prompt] — a lens answer written as the JSON object
# the lens used to give, as the records it gives now (#2679): each finding a
# record of type finding (severity, category, introduced — true unless it says
# false —, trigger, its kind to fix from its fix word, quote), each suspicion one of type
# suspicion; under the lens's prefix, read from [prompt] (its "<P>CODE: open —"
# line); one with nothing, LOOP_COMPLETE. An answer that is not a JSON object is printed as it is, so a test of a
# bad answer stays one.
zb_test_lens_lines() {
    local _j="${1:-}" _px="LC"
    jq -e 'type == "object"' <<< "$_j" >/dev/null 2>&1 || { printf '%s' "$_j"; return 0; }
    [[ "${2:-}" =~ ([A-Z]{2})CODE:\ open\ — ]] && _px="${BASH_REMATCH[1]}"
    # Nothing found: holds on each record it sees (#2737), else the word for none.
    if jq -e '((.findings // []) + (.unclear // []) + (.unclear_answers // [])) | length == 0' <<< "$_j" >/dev/null 2>&1; then
        local _seen; _seen="$(zb_test_seen_holds "${2:-}" "$_px")"
        if [[ -n "$_seen" ]]; then printf '%s\n' "$_seen"; else printf 'LOOP_COMPLETE\n'; fi
        return 0
    fi
    jq -r --arg px "$_px" 'def q: (if (.file // "") != "" then "\(.file) | " else "" end) + ((.quote // "") | tostring | gsub("\n"; "\n| "));
        def fixkind: {"code": "change", "test": "test", "design": "design-part", "issue": "issue-text"}[. // "code"] // .;
        def acc: if (.accepted_if // "") != "" then " — ACCEPTED IF: \(.accepted_if)" else "" end;
        ((.findings // []) | to_entries[] | .key as $i | .value | if type == "object" then
            "\($px)F\(1000 + $i | tostring | .[1:]): open — \(.message // "")\((.also_at // []) | map(" — also at: " + .) | join(""))\(acc)",
            "type: finding",
            (if .severity then "severity: \(.severity)" else empty end),
            (if .category then "category: \(.category)" else empty end),
            "introduced: \(if .introduced == false then "false" else "true" end)",
            (if .trigger then "trigger: \(.trigger)" else empty end),
            "fix: \(.fix | fixkind)",
            "outcome: \(.outcome // "no case of it happens: \(.message // "")")",
            (if (.quote // "") != "" or (.file // "") != "" then "quote: \(q)" else empty end),
            ""
          else "\($px)F\(1000 + $i | tostring | .[1:]): open — \(.)", "type: finding", "" end),
        ((.unclear // []) | to_entries[] | .key as $i | .value | if type == "object" then
            "\($px)S\(1000 + $i | tostring | .[1:]): open — \(.suspicion // "")\(if (.accepted_if // "") != "" then acc else " — ACCEPTED IF: it is shown not to happen" end)",
            "type: suspicion",
            "severity: \(.severity // "medium")",
            "introduced: true",
            "trigger: \(.suspicion // "")",
            "fix: \(.fix | fixkind)",
            "outcome: \(.outcome // "no case of it happens: \(.suspicion // "")")",
            (if .confirm_by then "confirm_by: \(.confirm_by)" else empty end),
            (if (.quote // "") != "" or (.file // "") != "" then "quote: \(q)" else empty end),
            ""
          else tostring end),
        ((.unclear_answers // [])[] | tostring)' <<< "$_j"
}

# zb_test_lens_check_answer <prompt> — when <prompt> is a lens's check call
# (#2552), print ZB_TEST_LENS_CHECK_REPLY's file when a test gives one, else
# "<id>: confirmed — …" per finding its Records marks answer this; rc 1 for any other prompt.
zb_test_lens_check_answer() {
    [[ "${1:-}" == *"Your job: for each finding marked answer this under Records, try to show that it cannot happen"* ]] || return 1
    [[ -s "${ZB_TEST_LENS_CHECK_REPLY:-}" ]] && { cat "$ZB_TEST_LENS_CHECK_REPLY"; return 0; }
    declare -F zb_test_marked_holds >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-fixtures.sh"
    zb_test_marked_holds "$1" finding "confirmed — it can happen"
}

# zb_test_repo_commands <repo> <run> [result lines] — the repository's test
# commands (ADR-078 §1), committed: build empty, run and run_some <run> (several
# lines run from .zb-run.sh), results printing [result lines] (default: one passed).
zb_test_repo_commands() {
    local r="$1" run="$2" lines="${3-$'passed\tt/a-test.sh\tt/a-test.sh'}"
    mkdir -p "$r/.zbuild"; printf '%s\n' "$lines" > "$r/.zb-results"
    [[ "$run" != *$'\n'* ]] || { printf '%s\n' "$run" > "$r/.zb-run.sh"; run="bash .zb-run.sh"; }
    printf 'test:\n  build: ""\n  run: %s\n  run_some: %s\n  results: cat .zb-results\n' "$run" "$run" > "$r/.zbuild/config.yaml"
    git -C "$r" add -Af .zbuild/config.yaml '.zb-r*' >/dev/null 2>&1   # .zb-results, and .zb-run.sh when written
    git -C "$r" -c user.name=zbuild-test -c user.email=test@zbuild.local -c commit.gpgsign=false commit -q -m "test commands" >/dev/null 2>&1 || true
}
