#!/usr/bin/env bash
# tests/lib/release-sim.sh — the release flow on an offline GitHub (release_sim.py).
# Needs REPO_ROOT and setup_test_env. sim_new gives a fresh world; sim_run runs a
# workflow's real steps in it; sim_hand runs release.sh as a person would.
# The sim_* helpers only read what the fake GitHub recorded.

_SIM_PY="$REPO_ROOT/tests/lib/release_sim.py"

# The repository being released: this checkout's code, one mechanic to document,
# one initiative tag, and one commit merged since it.
_sim_template() {
    local t="$TEST_TEMP_DIR/sim-template" d
    [[ -d "$t" ]] && return 0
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
    insteadOf = https://x-access-token:ghs_workflowTOKENvalue0001@github.com/ezigus/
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
    SIM_OUT="$(env -i SIM_DIR="$SIM_DIR" PATH=/usr/bin:/bin python3 -I "$_SIM_PY" run "$@" 2>&1)" || SIM_RC=$?
}
# sim_hand [release.sh flags] — sets SIM_RC and SIM_OUT.
# shellcheck disable=SC2034
sim_hand() {
    SIM_RC=0
    SIM_OUT="$(env -i SIM_DIR="$SIM_DIR" PATH=/usr/bin:/bin python3 -I "$_SIM_PY" hand "$@" 2>&1)" || SIM_RC=$?
}
# sim_person_merges <pr-number> — a person merges the PR by hand.
sim_person_merges() {
    env SIM_DIR="$SIM_DIR" GH_TOKEN=ghp_person python3 -I "$_SIM_PY" gh pr merge "$1" --squash
}

sim_conclusion() { sed -n 's/^conclusion=//p' <<<"$SIM_OUT"; }
# Everything every step printed, unmasked.
sim_step_output() { jq -r 'select(.kind=="step") | .output' "$SIM_DIR/calls.jsonl"; }
# sim_count <jq condition on a call record>
sim_count() { jq -s "[.[] | select($1)] | length" "$SIM_DIR/calls.jsonl"; }
# gh calls whose first two words are <a> <b>
sim_gh_count() { sim_count ".kind==\"gh\" and .args[0]==\"$1\" and .args[1]==\"$2\""; }
sim_branch_pushes() { sim_count '.kind=="push" and ([.args[] | select(contains("release/"))] | length > 0)'; }
sim_tags() { /usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" tag -l; }
sim_new_tags() { sim_tags | grep -cv '^v1\.0\.0\.0$' || true; }
# The end of what the steps printed, for a failure message.
sim_why() { printf '%s\n' "$SIM_OUT"; sim_step_output | tail -n 25; }
