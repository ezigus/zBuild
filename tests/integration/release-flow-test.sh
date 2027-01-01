#!/usr/bin/env bash
# tests/integration/release-flow-test.sh — #1602: the release workflows' own
# steps, run on an offline GitHub: opening the Release PR and waiting for its
# merge. Sourced, it gives the other release tests that GitHub: sim_new makes a
# fresh world, sim_run runs a workflow's real steps in it, sim_hand runs
# release.sh as a person would, and the sim_* readers read what was recorded.
# The GitHub itself is written by release-sim-gh-test.sh and
# release-sim-runner-test.sh: only tagged test files reach the old code a SPEC's
# test must fail on, so the stand-ins live in test files.
set -euo pipefail

_FLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$_FLOW_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=./release-sim-gh-test.sh
source "$_FLOW_DIR/release-sim-gh-test.sh"
# shellcheck source=./release-sim-runner-test.sh
source "$_FLOW_DIR/release-sim-runner-test.sh"

# shellcheck disable=SC2034  # used by the files that source this one
{
    WF_TOKEN="ghs_workflowTOKENvalue0001"  # secret-scan:allow
    APP_TOKEN="ghs_appTOKENvalue0004"  # secret-scan:allow
    MODEL_TOKEN="sk-ant-oat-modelTOKENvalue0003"  # secret-scan:allow
    _wiki='.kind=="push" and (.url|contains(".wiki"))'
}

# sim_check <label> <command…> — the command's status is the assertion.
sim_check() {
    local label="$1"
    shift
    if "$@"; then
        assert_pass "$label"
    else
        assert_fail "$label" "$(sim_why)"
    fi
}


# The repository being released: this checkout's code, one mechanic to document,
# one initiative tag, and one commit merged since it.
_sim_template() {
    local t="$TEST_TEMP_DIR/sim-template" d
    _SIM_PY="$TEST_TEMP_DIR/sim-py/release_sim.py"
    [[ -d "$t" ]] && return 0
    mkdir -p "$TEST_TEMP_DIR/sim-py"
    sim_write_gh "$TEST_TEMP_DIR/sim-py"
    sim_write_runner "$TEST_TEMP_DIR/sim-py"
    mkdir -p "$t/src/docs/wiki" "$t/src/docs/templates" "$t/src/plugins" "$t/gh" "$t/bin" "$t/home" "$t/tmp" "$t/workflows"
    for d in scripts core config plugins; do
        mkdir -p "$t/src/$d" && cp -R "$REPO_ROOT/$d/." "$t/src/$d/"
    done
    find "$t/src/plugins" -name manifest.yaml -delete
    cp "$REPO_ROOT/docs/templates/doc-page.md" "$t/src/docs/templates/"
    cp "$REPO_ROOT/.github/workflows/release.yml" "$REPO_ROOT/.github/workflows/zbuild-release-scheduled.yml" "$t/workflows/"
    printf 'mechanics:\n  - name: gather\n    summary: collects things\n    defined_in: scripts/lib/helpers.sh\n' >"$t/src/config/mechanics.yaml"
    printf '#!/usr/bin/env bash\nexit 0\n' >"$t/src/install.sh"
    chmod +x "$t/src/install.sh"
    printf '1.0.0.0\n' >"$t/src/VERSION"
    printf '# Changelog\n\n## [1.0.0.0] - 2026-01-01\n- initial\n' >"$t/src/CHANGELOG.md"
    printf '# Target\n\nThis repository is what the release tests release.\n' >"$t/src/README.md"
    printf '# Home\n\nThis page opens with a plain sentence for a newcomer.\n' >"$t/src/docs/wiki/Home.md"
    (
        cd "$t/src" || exit 1
        export GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z"
        export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@x
        /usr/bin/git init -q -b main . && /usr/bin/git add -A && /usr/bin/git commit -qm initial
        /usr/bin/git tag v1.0.0.0
        /usr/bin/git init -q --bare -b main "$t/gh/zBuild.git"
        /usr/bin/git push -q "$t/gh/zBuild.git" main v1.0.0.0
        /usr/bin/git init -q --bare -b main "$t/gh/zBuild.wiki.git"
        /usr/bin/git push -q "$t/gh/zBuild.wiki.git" main
    ) >/dev/null 2>&1
}

# sim_new — a fresh world: required checks on main, one closed issue, one merged
# commit since the last tag, a model CLI already on the runner.
sim_new() {
    _sim_template
    SIM_DIR="$(mktemp -d "$TEST_TEMP_DIR/sim.XXXXXX")"
    export SIM_DIR
    cp -R "$TEST_TEMP_DIR/sim-template/." "$SIM_DIR/"
    local n
    for n in gh git npm sleep; do
        python3 -I "$_SIM_PY" wrap "$SIM_DIR/bin/$n" "$n"
    done
    cat >"$SIM_DIR/home/.gitconfig" <<EOF
[user]
    name = t
    email = t@x
[url "file://$SIM_DIR/gh/"]
    insteadOf = https://github.com/ezigus/
    insteadOf = https://x-access-token:$WF_TOKEN@github.com/ezigus/
[protocol "file"]
    allow = always
EOF
    # The doc-style gate: fails on the calls named in lint_fail, and notes
    # whether the release lock was held at each call.
    cat >"$SIM_DIR/lint.sh" <<'EOF'
n=$(( $(cat "$SIM_DIR/lint.count" 2>/dev/null || echo 0) + 1 ))
echo "$n" >"$SIM_DIR/lint.count"
jq -r '.refs | length' "$SIM_DIR/state.json" >>"$SIM_DIR/lint.locks"
[[ " $(cat "$SIM_DIR/lint_fail" 2>/dev/null) " != *" $n "* ]]
EOF
    jq -n '{clock:0, prs:[], releases:[], refs:{}, hooks:{}, required_checks:true,
        claude_preinstalled:true,
        issues:[{number:101,title:"add a thing",labels:[{name:"enhancement"}],closedAt:"2026-02-01T00:00:00Z"}]}' \
        >"$SIM_DIR/state.json"
    : >"$SIM_DIR/calls.jsonl"
    sim_commit "merged work"
}

# sim_commit <message> — work merged into main.
sim_commit() {
    local w="$SIM_DIR/commit"
    rm -rf "$w"
    (
        /usr/bin/git clone -q "$SIM_DIR/gh/zBuild.git" "$w" && cd "$w" || exit 1
        printf '%s\n' "$1" >>NOTES
        /usr/bin/git add NOTES
        GIT_COMMITTER_DATE="2026-02-02T00:00:00Z" /usr/bin/git -c user.name=t -c user.email=t@x \
            commit -q --date="2026-02-02T00:00:00Z" -m "$1"
        /usr/bin/git push -q origin main
    ) >/dev/null 2>&1
}

# sim_set <jq filter> — change what the fake GitHub holds or how it behaves.
sim_set() {
    jq "$1" "$SIM_DIR/state.json" >"$SIM_DIR/state.new"
    mv "$SIM_DIR/state.new" "$SIM_DIR/state.json"
}
sim_get() { jq -r "$1" "$SIM_DIR/state.json"; }

# sim_run <dispatch|weekly|merged> [args] — sets SIM_RC and SIM_OUT.
# shellcheck disable=SC2034  # SIM_RC is read by the sourcing test
sim_run() {
    SIM_RC=0
    SIM_OUT="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" SIM_DIR="$SIM_DIR" PATH=/usr/bin:/bin python3 -I "$_SIM_PY" run "$@" 2>&1)" || SIM_RC=$?
}
# sim_hand [release.sh flags] — sets SIM_RC and SIM_OUT.
# shellcheck disable=SC2034
sim_hand() {
    SIM_RC=0
    SIM_OUT="$(env -i _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" SIM_DIR="$SIM_DIR" PATH=/usr/bin:/bin python3 -I "$_SIM_PY" hand "$@" 2>&1)" || SIM_RC=$?
}
# sim_person_releases <tag> — a person publishes a GitHub release by hand.
sim_person_releases() {
    env SIM_DIR="$SIM_DIR" GH_TOKEN=ghp_person python3 -I "$_SIM_PY" gh release create "$1"  # secret-scan:allow
}
# sim_person_merges <pr-number> — a person merges the PR by hand.
sim_person_merges() {
    env SIM_DIR="$SIM_DIR" GH_TOKEN=ghp_person python3 -I "$_SIM_PY" gh pr merge "$1" --squash  # secret-scan:allow
}

sim_conclusion() { sed -n 's/^conclusion=//p' <<<"$SIM_OUT"; }
# Everything every step printed, unmasked.
sim_step_output() { jq -r 'select(.kind=="step") | .output' "$SIM_DIR/calls.jsonl"; }
# sim_count <jq condition on a call record>
sim_count() { jq -s "[.[] | select($1)] | length" "$SIM_DIR/calls.jsonl"; }
# The wiki is edited by someone else after each push.
sim_wiki_keeps_changing() {
    local w="$SIM_DIR/gh/zBuild.wiki.git"
    printf '#!/bin/sh\nexec /usr/bin/git update-ref refs/heads/main %s\n' \
        "$(/usr/bin/git --git-dir "$w" rev-parse main)" >"$w/hooks/post-receive"
    chmod +x "$w/hooks/post-receive"
}
# Every push to the wiki is rejected by the server.
sim_wiki_rejects_push() {
    local h="$SIM_DIR/gh/zBuild.wiki.git/hooks/pre-receive"
    printf '#!/bin/sh\nexit 1\n' >"$h"
    chmod +x "$h"
}
sim_wiki_head() { /usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.wiki.git" rev-parse main; }
# What the steps that failed printed, without list items: the release notes a
# step prints list PRs too, and they are no error message.
sim_refusal() {
    jq -r 'select(.kind=="step" and .outcome=="failure") | .output' "$SIM_DIR/calls.jsonl" |
        grep -vE '^[[:space:]]*[-*] ' || true
}
# gh calls whose first two words are <a> <b>
# How many times the run asked GitHub to auto-merge the PR.
sim_auto_asked() { sim_count '.kind=="gh" and .args[0]=="pr" and .args[1]=="merge" and (.args | index("--auto"))'; }
sim_gh_count() { sim_count ".kind==\"gh\" and .args[0]==\"$1\" and .args[1]==\"$2\""; }
sim_branch_pushes() { sim_count '.kind=="push" and ([.args[] | select(contains("release/"))] | length > 0)'; }
sim_tags() { /usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" tag -l; }
sim_new_tags() { sim_tags | grep -cv '^v1\.0\.0\.0$' || true; }
# The end of what the steps printed, for a failure message.
sim_why() { printf '%s\n' "$SIM_OUT"; sim_step_output | tail -n 25; }

[[ ${#BASH_SOURCE[@]} -eq 1 ]] || return 0

print_test_header "release PR on an offline GitHub (#1602)"
setup_test_env "release-flow"

# ── DSREVW-1 ── the App that opens the Release PR is a bot the review allows,
# so the Release PR is reviewed like any other.
_rv_bots="$(sed -n "s/^[[:space:]]*allowed_bots:[[:space:]]*'\(.*\)'[[:space:]]*$/\1/p" "$REPO_ROOT/.github/workflows/claude-code-review.yml")"
assert_contains "[DSREVW-1] claude-review allows the zbuild-bot App that opens the Release PR" ",${_rv_bots// /}," ",zbuild-bot-ezigus[bot],"

# The offline GitHub stands in for an Ubuntu runner: its Python YAML, Bash 5,
# flock and timeout in /usr/bin.
skip_unless_platform linux

# ── DSTOKN-1 ──
# Given
sim_new
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSTOKN-1] the Release PR is created with the zbuild-bot App token" "$APP_TOKEN" \
    "$(jq -r 'select(.kind=="gh" and .args[0]=="pr" and .args[1]=="create") | .token' "$SIM_DIR/calls.jsonl")"
assert_eq "[#1602/DSTOKN-1] auto-merge is requested with the workflow token" "$WF_TOKEN" \
    "$(jq -r 'select(.kind=="gh" and .args[1]=="merge" and (.args|index("--auto"))) | .token' "$SIM_DIR/calls.jsonl")"

# ── DSSEEN-1 ──
# Given: closed issues and nothing merged since the last tag, so only the
# closed issues keep the week from being empty
sim_new
sim_set '.merge_after=600'
/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" update-ref refs/heads/main "refs/tags/v1.0.0.0"
# When
sim_run weekly
# Then
assert_eq "[#1602/DSSEEN-1] a week with closed issues gets a Release PR" "1" "$(sim_gh_count pr create)"
sim_check "[#1602/DSSEEN-1] the closed issues were looked up" test "$(sim_gh_count issue list)" -ge 1
assert_eq "[#1602/DSSEEN-1] the closed-issue lookups are all authenticated" "0" \
    "$(sim_count '.kind=="gh" and .args[0]=="issue" and .token==""')"

# ── DSMRGD-1 ──
# Given: merged commits, no closed issue
sim_new
sim_set '.issues=[] | .merge_after=600'
# When
sim_run weekly
# Then
assert_eq "[#1602/DSMRGD-1] merged changes with no closed issue get a Release PR" "1" "$(sim_gh_count pr create)"
# Given: nothing merged and nothing closed since the tag
sim_new
sim_set '.issues=[]'
/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" update-ref refs/heads/main "refs/tags/v1.0.0.0"
# When
sim_run weekly
# Then
assert_eq "[#1602/DSMRGD-1] a week with nothing merged opens no PR and does not fail" "0 success" \
    "$(sim_gh_count pr create) $(sim_conclusion)"

# ── DSDOCS-1 ──
# Given: no model CLI on the runner, a docs page never generated
sim_new
sim_set '.claude_preinstalled=false'
# When
sim_run dispatch
# Then
sim_check "[#1602/DSDOCS-1] the docs step finds claude and has the model token" \
    test "$(sim_count ".kind==\"claude\" and .token==\"$MODEL_TOKEN\"")" -ge 1
assert_eq "[#1602/DSDOCS-1] the Open Release PR job gets through to its PR" "1" "$(sim_gh_count pr create)"

# ── DSWAIT-1 ──
# Given: a PR that merges two hours after it is opened
sim_new
sim_set '.merge_after=7200'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSWAIT-1] the wait sees the merge two hours later and ends successfully" "MERGED success" \
    "$(sim_get '.prs[0].state') $(sim_conclusion)"

# ── DSCLSD-1 ──
# Given
sim_new
sim_set '.close_after=60'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSCLSD-1] the one Release PR, with auto-merge asked for, was closed unmerged" "1 true CLOSED null" \
    "$(sim_get '"\(.prs|length) \(.prs[0].auto) \(.prs[0].state) \(.prs[0].mergedAt)"')"
assert_eq "[#1602/DSCLSD-1] a PR closed unmerged fails the run" "failure" "$(sim_conclusion)"
sim_check "[#1602/DSCLSD-1] the run does not wait out its limit" test "$(sim_get '.clock')" -lt 1800
assert_eq "[#1602/DSCLSD-1] nothing is published" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"

# ── DSTIMO-1 ──
# Given: a PR that stays open
sim_new
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSTIMO-1] the one Release PR, with auto-merge asked for, is still open" "1 1 OPEN null" \
    "$(sim_auto_asked) $(sim_get '"\(.prs|length) \(.prs[0].state) \(.prs[0].mergedAt)"')"
assert_eq "[#2847/DSAOFF-1] the run that gives up at its limit turns the PR's auto-merge off" "false" "$(sim_get '.prs[0].auto')"
sim_check "[#1602/DSTIMO-1] the run waited four hours for the merge" \
    test "$(sim_get '.clock - .prs[0].opened')" -ge 14400
assert_eq "[#1602/DSTIMO-1] the run fails when the wait reaches its limit" "failure" "$(sim_conclusion)"
assert_eq "[#1602/DSTIMO-1] the limit is the release's own, inside the job's six hours" "false" \
    "$(sim_get '.job_limit_hit // false')"
assert_eq "[#1602/DSTIMO-1] nothing is published" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"

# ── DSFAIL-1 ──
# Given: a PR whose required check fails, so it never merges
sim_new
sim_set '.check_runs=[{"name": "smoke-check", "bucket": "fail", "state": "FAILURE",
    "link": "https://github.com/ezigus/zBuild/actions/runs/555/job/1"}]'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSFAIL-1] a failed required check fails the run" "failure" "$(sim_conclusion)"
sim_check "[#1602/DSFAIL-1] the run does not wait out its limit for a check that failed" test "$(sim_get '.clock')" -lt 1800
sim_check "[#1602/DSFAIL-1] the error names the failed check" grep -q 'smoke-check' <<<"$(sim_refusal)"
assert_eq "[#1602/DSFAIL-1] nothing is published after a failed check" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"
assert_eq "[#2847/DSAOFF-1] the run that gives up on a failed check turns the PR's auto-merge off" "false" "$(sim_get '.prs[0].auto')"
assert_eq "[#2847/DSCANC-2] a failed check is not rerun" "0" "$(sim_gh_count run rerun)"

# ── DSAOFF-1 ──
# Given: a failed required check, and GitHub failing to say what state the PR is in
sim_new
sim_set '.check_runs=[{"name": "smoke-check", "bucket": "fail", "state": "FAILURE",
    "link": "https://github.com/ezigus/zBuild/actions/runs/555/job/1"}] | .pr_view_fails=true'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#2847/DSAOFF-1] a PR whose state GitHub did not give fails the run" "failure" "$(sim_conclusion)"
assert_eq "[#2847/DSAOFF-1] a PR whose state GitHub did not give still has its auto-merge turned off" "false" "$(sim_get '.prs[0].auto')"

# ── DSAOFF-2 ──
# Given: the job's earlier work took long, so GitHub's six-hour limit cancels the job mid-wait
sim_new
sim_set '.job_time_used=21000'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#2847/DSAOFF-2] the job reached GitHub's limit" "true" "$(sim_get '.job_limit_hit // false')"
assert_eq "[#2847/DSAOFF-2] a job GitHub cancelled still turns the PR's auto-merge off" "false" "$(sim_get '.prs[0].auto')"
assert_eq "[#2847/DSAOFF-2] nothing is published" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"

# ── DSCANC-1 ──
# Given: a required check GitHub cancelled while the rest of its run goes on for
# five more minutes; the check passes when rerun
sim_new
sim_set '.check_runs=[{"name": "Unit tests (macos-latest)", "bucket": "cancel", "state": "CANCELLED",
    "link": "https://github.com/ezigus/zBuild/actions/runs/777/job/9"}] | .run_completes_after=300
    | .rerun_result=[{"name": "Unit tests (macos-latest)", "bucket": "pass", "state": "SUCCESS"}] | .merge_after=600'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#2847/DSCANC-1] the cancelled check's run is rerun, once" "777" "$(sim_get '.reruns // [] | join(" ")')"
assert_eq "[#2847/DSCANC-1] the release goes on when the rerun passes" "MERGED success" \
    "$(sim_get '.prs[0].state') $(sim_conclusion)"
assert_eq "[#2847/DSCANC-1] the release is published" "1" "$(sim_gh_count release create)"

# ── DSCANC-2 ──
# Given: a required check GitHub cancels again when rerun
sim_new
sim_set '.check_runs=[{"name": "Unit tests (macos-latest)", "bucket": "cancel", "state": "CANCELLED",
    "link": "https://github.com/ezigus/zBuild/actions/runs/777/job/9"}] | .merge_after=600'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#2847/DSCANC-2] a check cancelled again after its rerun fails the run" "failure" "$(sim_conclusion)"
assert_eq "[#2847/DSCANC-2] the check is rerun only once" "777" "$(sim_get '.reruns // [] | join(" ")')"
sim_check "[#2847/DSCANC-2] the error names the check" grep -q 'Unit tests (macos-latest)' <<<"$(sim_refusal)"
sim_check "[#2847/DSCANC-2] the run does not wait out its limit" test "$(sim_get '.clock')" -lt 1800
assert_eq "[#2847/DSAOFF-1] the run that gives up on a twice-cancelled check turns the PR's auto-merge off" "false" \
    "$(sim_get '.prs[0].auto')"
assert_eq "[#2847/DSCANC-2] nothing is published" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"

# ── DSHANG-1 ──
# Given: GitHub stops answering while the run waits for the merge
sim_new
sim_set '.gh_hangs=true'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#2847/DSHANG-1] the run fails" "failure" "$(sim_conclusion)"
assert_eq "[#2847/DSHANG-1] the run ends at the wait's own limit, inside the job's six hours" "false" \
    "$(sim_get '.job_limit_hit // false')"
assert_eq "[#2847/DSHANG-1] nothing is published" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"

# ── DSREQ-1 ──
# Given
sim_new
sim_set '.required_checks=false'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSREQ-1] with no required checks the run fails" "failure" "$(sim_conclusion)"
sim_check "[#1602/DSREQ-1] the error names the missing required checks" \
    grep -qiE 'required.*check' <<<"$(sim_refusal)"
assert_eq "[#1602/DSREQ-1] no auto-merge is requested" "0" "$(sim_gh_count pr merge)"

# ── DSAUTO-1 ──
# Given: required checks on main
sim_new
sim_set '.merge_after=60'
# When
sim_run dispatch auto_merge=true
# Then
sim_check "[#1602/DSAUTO-1] auto-merge is asked for" \
    test "$(sim_count '.kind=="gh" and .args[1]=="merge" and (.args|index("--auto"))')" -ge 1
assert_eq "[#1602/DSAUTO-1] no immediate or admin merge is ever asked for" "0" \
    "$(sim_count '.kind=="gh" and .args[1]=="merge" and ((.args|index("--auto")|not) or (.args|index("--admin")))')"

# ── DSWKRN-1 ──
# Given: the weekly run on the canonical repository, nothing wrong
sim_new
sim_set '.merge_after=600'
# When
sim_run weekly
# Then
assert_eq "[#1602/DSWKRN-1] the weekly run itself releases, and succeeds" "success 1" \
    "$(sim_conclusion) $(sim_get '.prs | length')"
# Given: a release job that will fail
sim_new
sim_set '.issues_fail=true'
# When
sim_run weekly
# Then
assert_eq "[#1602/DSWKRN-1] a failing release job ends the weekly run as failed" "failure" "$(sim_conclusion)"

# Cleanup
unset SIM_DIR
cleanup_test_env
print_test_results
exit $((FAIL > 0))
