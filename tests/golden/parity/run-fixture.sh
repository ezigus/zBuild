#!/usr/bin/env bash
# Fixture helper for parity-local-vs-ci-test.sh
# NOT a test itself — runs runner.sh with mocked binaries and fixed env vars.
#
# Issue #359: drives a multi-stage pipeline (intake -> design -> build -> test -> pr;
# #2445 removed plan, so design, which build takes its scope from, runs instead)
# so the parity check exercises the same engine paths that run in production CI.
# (#979: the old `review` stage was retired with the compound-quality lattice.)
#
# Required env vars (set by parity-local-vs-ci-test.sh before invoking):
#   FIXTURE_STATE_DIR  — directory for state/events output
#   FIXTURE_BIN_DIR    — directory for mock binaries (prepended to PATH)
#
# Additional env vars may be set by the caller to simulate CI or local mode
# (e.g. GITHUB_ACTIONS=true, GITHUB_STEP_SUMMARY, etc.).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

# Require caller-supplied dirs
: "${FIXTURE_STATE_DIR:?FIXTURE_STATE_DIR must be set by the calling test}"
: "${FIXTURE_BIN_DIR:?FIXTURE_BIN_DIR must be set by the calling test}"

# ── Stage-aware mock claude binary ────────────────────────────────────────────
# route_to_model invokes: claude --print --model <id>, the prompt on stdin (#1849)
# The mock scans the prompt for stage-specific markers and returns a canned
# response. All responses are deterministic so the goldens are reproducible.
cat > "$FIXTURE_BIN_DIR/claude" <<'MOCK'
#!/usr/bin/env bash
# Extract the prompt: argv pattern is `-p <prompt> --print --model <id>`.
prompt=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -p) prompt="${2:-}"; shift 2 ;;
        *)  shift ;;
    esac
done
# The router sends the prompt on stdin (#1849: argv overflowed at 128 KiB).
[[ -n "$prompt" ]] || prompt="$(cat)"

# #476: plan, review, security-lens now ALL run in JSON envelope mode
# (ADR-027 Pattern 1 decision #8). Wrap every Pattern 1 response in the
# result envelope so the router's .result extraction finds the payload.
# Build (Pattern 2) already wraps, since route_to_model_loop drives it.
# _marked <kind> <answer> — <answer> on each record of <kind> its Records marks
# answer this, one block each; in bash alone (the process budget counts this file).
_marked() {
    local l on="" re='^- ([A-Z0-9]+-[0-9]+) \([^)]*answer this'; r=""
    while IFS= read -r l; do
        [[ "$l" == "### "* ]] && { [[ "$l" == "### $1:"* ]] && on=1 || on=""; continue; }
        [[ -n "$on" && "$l" =~ $re ]] && r+="${BASH_REMATCH[1]}: $2"$'\n\n'
    done <<< "$prompt"
}
if grep -q "whether a finished CHANGE does what an ISSUE asked" <<< "$prompt"; then
    # issue-acceptance (#1849): the fixture's one-file change meets its issue.
    # #2679: in the record form, each requirement answered by its id.
    jq -n --arg r $'RQPRTY-1: holds — the change adds the parity fixture' \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q "Your job: for each finding marked answer this under Records, try to show that it cannot happen" <<< "$prompt"; then
    # the check of a lens's findings, each marked under Records: each stands.
    _marked finding "confirmed — it can happen"
    jq -n --arg r "$r" \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q "Your job: for each answer to a step of the plan" <<< "$prompt"; then
    # the check of build's answers to the design's steps (#2565; #2678: each of
    # build's change records, marked under Records): the line build quoted does it.
    _marked change "holds — it holds"
    jq -n --arg r "$r" \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q 'A report, as this lens judges:' <<< "$prompt"; then
    # a review lens (#1842): a real lens result for the engine to hand on, as in
    # production. #2552: one low finding the code already had, so the check of
    # a lens's findings runs — and is counted by the process budget — while
    # nothing is sent to another stage.
    # #2679: in the record form, under the lens's own prefix (its prompt names it).
    px="LC"; [[ "$prompt" =~ ([A-Z]{2})CODE:\ open\ — ]] && px="${BASH_REMATCH[1]}"
    r="${px}FIXT: open — the fixture file holds one fixed line — ACCEPTED IF: the fixture file holds the line the issue names"$'\n'"type: finding"$'\n'"severity: low"$'\n'"category: logic"$'\n'"introduced: false"$'\n'"trigger: the build writes the fixture file"$'\n'"fix: change"$'\n'"outcome: the fixture file always holds the line the issue names"$'\n'"quote: fixtures/parity-fixture.txt | parity-fixture"
    jq -n --arg r "$r" \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q "You are checking whether a PLAN" <<< "$prompt"; then
    # design's validator (#2445: design is in the fixture now that plan is
    # gone — it is where build's scope comes from; #2678: in the record form):
    # the requirement is covered, and each part holds.
    jq -n --arg r $'RQPRTY-1: holds — covered by DSFIXT-1\n\nDSFIXT-1: holds — it holds\n\nDSSTEP-1: holds — it holds\n\nDSADDF-1: holds — it holds' \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q "Your job: write the plan" <<< "$prompt"; then
    # design (#2678): its records, in the record form, as its reply.
    jq -n --arg r $'DSADDF: proposed — Add the fixture file.\ntype: decision\n\nDSFIXT: proposed — the build adds the parity fixture\ntype: spec\ntag: no-code\nrequirements: RQPRTY-1\nparts: When: the build runs\nparts: Then: the parity fixture file is in fixtures\n\nDSSTEP: proposed — add the parity fixture file\ntype: step\nareas: fixtures/parity-fixture.txt\nserves: DSFIXT-1\nwork: the change — serves DSFIXT-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q "THE REPOSITORY —" <<< "$prompt"; then
    # intake's repository check (audit E): the requirement is still needed.
    jq -n --arg r 'RQPRTY-1: holds — the fixture file is not there yet' \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q "check the list of requirements" <<< "$prompt"; then
    # intake's check of its requirement list (#2445, audit E F15): it holds.
    jq -n --arg r 'RQPRTY-1: holds — the list has the one item' \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q "list every requirement this issue states" <<< "$prompt"; then
    # intake writes the issue's requirement list (#2445).
    jq -n --arg r $'RQPRTY: open — Add the parity fixture file.\nsource: HYTEXT-1:1' \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
elif grep -q "LOOP_COMPLETE" <<< "$prompt"; then
    # build stage (#467 Pattern 2) — edit the fixture file directly in $PWD
    # (route_to_model_loop runs claude with cwd=$ZBUILD_REPO_ROOT) and emit a
    # result envelope with .result containing the DONE sentinel as the
    # final line.
    # #2508: outside the test folders — build may change no file in them.
    mkdir -p "$PWD/fixtures"
    printf 'parity-fixture\n' > "$PWD/fixtures/parity-fixture.txt"
    # #2565: and answers the design's one step with the line it added (#2678:
    # its change record, written to the reply file its prompt names).
    rf="$(grep -m1 -oE '/[^ ]*/build-reply\.txt' <<< "$prompt")"
    # Audit C1: and states its status on each design part it is shown, as its
    # prompt asks (a record waits on each stage that sees its kind).
    [[ -n "$rf" ]] && printf 'BUSTEP: done — adds the parity fixture file\nstep: DSSTEP-1\nquote: fixtures/parity-fixture.txt | parity-fixture\n\nDSADDF-1: holds — the file is added\n\nDSFIXT-1: holds — the build adds it\n\nDSSTEP-1: holds — done\n\nDSWIRE-1: holds — nothing to wire\n' > "$rf"
    jq -n --arg r $'Created fixture file.\nLOOP_COMPLETE' \
       '{result:$r, total_cost_usd:0.001, usage:{input_tokens:5, output_tokens:3}}'
else
    # any other call: a short answer.
    jq -n --arg r 'done' \
       '{type:"result",subtype:"success",result:$r,total_cost_usd:0.001,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
fi
exit 0
MOCK
chmod +x "$FIXTURE_BIN_DIR/claude"

# ── Mock gh binary — returns a fixed PR URL on `gh pr create` ────────────────
# FIXTURE_GH_PR_CREATE_FAIL=1 makes `gh pr create` refuse, as it did in #1844
# run 37066147994 — the run's last stage then fails (#2265).
cat > "$FIXTURE_BIN_DIR/gh" <<'MOCK'
#!/usr/bin/env bash
case "${1:-}" in
    pr)
        case "${2:-}" in
            create)
                if [[ "${FIXTURE_GH_PR_CREATE_FAIL:-}" == "1" ]]; then
                    echo "aborted: you must first push the current branch to a remote, or use the --head flag" >&2
                    exit 1
                fi
                echo "https://github.com/testuser/testrepo/pull/90000359" ;;
            *)      echo "" ;;
        esac
        ;;
    *) echo "" ;;
esac
exit 0
MOCK
chmod +x "$FIXTURE_BIN_DIR/gh"

# ── Mock git binary — accepts all operations; returns deterministic values ───
# pr-open needs: rev-parse --abbrev-ref HEAD (current branch), checkout, push.
# build/test stages need: apply / -C <dir> apply.
cat > "$FIXTURE_BIN_DIR/git" <<'MOCK'
#!/usr/bin/env bash
# Real git binary for delegation (#467 needs git diff/add/init to work).
_real_git=""
for _candidate in /usr/bin/git /usr/local/bin/git /opt/homebrew/bin/git; do
    [[ -x "$_candidate" ]] && _real_git="$_candidate" && break
done
case "${1:-}" in
    rev-parse)
        # The branch name is pinned; everything else is the real answer from the
        # mock repo (#1842). A made-up toplevel/HEAD left intake with no baseline
        # and build's cumulative diff empty, so no stage downstream of build ever
        # saw the change.
        if [[ "${2:-}" == "--abbrev-ref" ]]; then
            echo "zbuild/issue-90000359"
        elif [[ -n "$_real_git" && -n "${ZBUILD_REPO_ROOT:-}" ]]; then
            exec "$_real_git" -C "$ZBUILD_REPO_ROOT" "$@"
        else
            echo "/tmp/mock-repo"
        fi
        ;;
    remote)   echo "https://github.com/testuser/testrepo.git" ;;
    config)
        # The repo's identity (zbuild_repo_id) is its origin URL — the same fixed
        # one `remote` reports — never its run-specific path (#1842).
        if [[ "${2:-}" == "--get" && "${3:-}" == "remote.origin.url" ]]; then
            echo "https://github.com/testuser/testrepo.git"
        else
            [[ -n "$_real_git" ]] && exec "$_real_git" "$@"
        fi
        ;;
    # #2249: local object/index/ref plumbing goes to real git — persist builds
    # its snapshot with it (GIT_DIR=…, no -C). Answering "" made every mocked
    # snapshot fail, so the run's persist cost was the mock's, not the engine's.
    # Network commands (push, fetch, ls-remote) stay mocked.
    hash-object|update-index|write-tree|commit-tree|update-ref|ls-tree|cat-file|show-ref|for-each-ref|rev-list|merge-base|read-tree|grep)
        [[ -n "$_real_git" ]] && exec "$_real_git" "$@"
        exit 1 ;;
    apply)    exit 0 ;;
    push)     exit 0 ;;
    checkout) exit 0 ;;
    -C)
        # #467 Pattern 2: delegate diff / add / status to real git inside the
        # build's repo; intercept apply/push/checkout as before.
        _subcmd="${3:-}"
        case "$_subcmd" in
            diff|add|status|init|config|commit|log|rev-parse|symbolic-ref|checkout|show-ref|ls-files|hash-object)
                [[ -n "$_real_git" ]] && exec "$_real_git" "$@"
                exit 0
                ;;
            *)
                shift; shift; exit 0
                ;;
        esac
        ;;
    *) echo "" ;;
esac
exit 0
MOCK
chmod +x "$FIXTURE_BIN_DIR/git"

# ── Mock rsync — delegates to cp so the test stage's repo-copy path works ────
cat > "$FIXTURE_BIN_DIR/rsync" <<'MOCK'
#!/usr/bin/env bash
src="${@: -2:1}"
dst="${@: -1}"
cp -r "$src/." "$dst/" 2>/dev/null || true
exit 0
MOCK
chmod +x "$FIXTURE_BIN_DIR/rsync"

# ── Write fixture template (Wave B full pipeline) ────────────────────────────
# The runner resolves per-repo template overrides from $PWD/.zbuild/templates/<id>.yaml
# (ADR-027; runner.sh passes $PWD). #1270: stage this fixture-specific template as
# a per-repo overlay in a private throwaway temp repo and run the runner with CWD
# there — instead of writing into the tracked config/templates/ (which leaked the
# fixture into the repo on an interrupted parity run). The repo is OUTSIDE
# FIXTURE_STATE_DIR so it never enters the artifact-path golden snapshot; an EXIT
# trap reaps it (the repo is never touched regardless). extends: simple → merged
# over the shipped base, the loader treats it as old-shape and honors only these
# stages. (No roles → runner resolves by stage id via _find_plugin_for_stage,
# matching the plugin manifest id field.)
_FIXTURE_TPL_REPO="$(mktemp -d "${TMPDIR:-/tmp}/zbuild-parity-tpl.XXXXXX")"
trap 'rm -rf "$_FIXTURE_TPL_REPO"' EXIT
mkdir -p "$_FIXTURE_TPL_REPO/.zbuild/templates"
FIXTURE_TEMPLATE="$_FIXTURE_TPL_REPO/.zbuild/templates/wave-b-parity-fixture.yaml"
cat > "$FIXTURE_TEMPLATE" <<'TPL'
id: wave-b-parity-fixture
name: Wave B Parity Fixture Pipeline
extends: simple
defaults:
  strategy: fanout

# #1842: `flow:` (not the old `stages:` list) so the review family can run as in
# production: review_lenses (a map group, one lens to keep the run small) -> pr.
# pr-open fails closed unless the stages pr requires passed (#2611: pr
# requires review_lenses; the engine says so with ZBUILD_STAGE_REQUIRES_MET).
flow:
  - hydrate
  - intake
  - design
  - build
  - test
  - review_lenses
  - pr

# A `flow:` override is a FULL replace (ADR-027 lock 1, template-resolver.sh):
# nothing is inherited from simple.yaml, so every section this run needs is here
# — simple.yaml's always-run stages. Each stage runs by its stage file
# (ADR-054).
always_run:
  - release
  - persist

hydrate:

pr:
  requires: all

release:
  router:
    timeout_s: 30
  io:
    destinations: [file]
    tail_lines: 50

persist:
  router:
    timeout_s: 120
  io:
    destinations: [file]
    tail_lines: 50

review_lenses:
  type: map
  elements:
    - lens-correctness
  max_parallel: 1
  on_member_error: continue
  aggregate: advisory
  io:
    destinations: [file]
TPL
# FIXTURE_LENSES (#2472): the review lenses to run, one dispatch each; the
# fork-budget test runs it with more to measure what one more dispatch costs.
# Unset, the template is as above, so the goldens do not change.
if [[ -n "${FIXTURE_LENSES:-}" ]]; then
    _fx_tpl="$(<"$FIXTURE_TEMPLATE")"; _fx_els=""
    for _fx_l in $FIXTURE_LENSES; do _fx_els+="    - lens-$_fx_l"$'\n'; done
    printf '%s\n' "${_fx_tpl/"    - lens-correctness"$'\n'/$_fx_els}" > "$FIXTURE_TEMPLATE"
fi

# ── Mock repo for the test stage to copy and apply diffs against ─────────────
# #467: build now needs a real git repo so `git diff HEAD` works (not just a
# bare .git dir). Use the system git binary BEFORE we shadow it on PATH below.
# #1842: `/usr/bin/env git` resolves through PATH, and the calling test has
# already put FIXTURE_BIN_DIR (the mock git) on it — the mock answers `init`
# with nothing, so the "repo" had no .git and every build diffed a non-repo
# (loop.git_diff_failed, an empty diff.patch). Name the real binary.
_FIXTURE_REAL_GIT=""
for _candidate in /usr/bin/git /usr/local/bin/git /opt/homebrew/bin/git; do
    [[ -x "$_candidate" ]] && { _FIXTURE_REAL_GIT="$_candidate"; break; }
done
: "${_FIXTURE_REAL_GIT:?run-fixture: no real git binary found}"
# Pinned identity and clock: the repo's commits (the seed, and build's) get the
# same SHA in every run, so the local and CI runs stay byte-comparable.
export GIT_AUTHOR_NAME=parity-fixture GIT_AUTHOR_EMAIL=parity@zbuild
export GIT_COMMITTER_NAME=parity-fixture GIT_COMMITTER_EMAIL=parity@zbuild
export GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z"
MOCK_REPO="$FIXTURE_STATE_DIR/mock-repo"
mkdir -p "$MOCK_REPO/.zbuild"
(
    cd "$MOCK_REPO"
    "$_FIXTURE_REAL_GIT" init -q
    "$_FIXTURE_REAL_GIT" config user.email parity@zbuild
    "$_FIXTURE_REAL_GIT" config user.name parity-fixture
    echo seed > seed.txt
    # The repository's test commands (ADR-078 §1): the run prints nothing, its
    # result is one passed test (#1798: never a run with no result).
    printf 'test:\n  build: ""\n  run: "true"\n  run_some: "true"\n  results: printf \x27passed\\tt/a-test.sh\\tseed\\n\x27\n' > .zbuild/config.yaml
    "$_FIXTURE_REAL_GIT" add seed.txt .zbuild/config.yaml
    "$_FIXTURE_REAL_GIT" commit -q -m "parity seed"
    # #2249: the trunk the run branched from, as a real clone has it. With git
    # plumbing real, pr-open's "anything to ship?" check measures commits ahead
    # of the merge-base — without a trunk ref that base is HEAD itself and the
    # build's commit reads as nothing to ship.
    "$_FIXTURE_REAL_GIT" update-ref refs/remotes/origin/main HEAD
) >/dev/null 2>&1

# ── Wire up environment ───────────────────────────────────────────────────────
export PATH="$FIXTURE_BIN_DIR:$PATH"
export ZBUILD_STATE_DIR="$FIXTURE_STATE_DIR"
export ZBUILD_EVENTS_DIR="$FIXTURE_STATE_DIR/events"
export ZBUILD_EVENTS_JSONL="$FIXTURE_STATE_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_RUN_ID="parity-fixture-run-001"  # fixed run_id — prevents non-determinism
export NO_GITHUB=true
export ZBUILD_OUTPUT_GH_COMMENT=0
export ZBUILD_OUTPUT_GH_CHECK_RUN=0
export ZBUILD_PLATFORM_OVERRIDE=generic       # prevent platform-detection divergence

# Wave B inputs
export ZBUILD_GOAL="parity fixture goal"
# #1804: this fixture runs OFFLINE with no gh, and the runner clears
# ZBUILD_GOAL in --issue mode, so intake reaches the fetch and fails closed.
# That is the change working: a real run must not proceed on a fabricated goal.
# A smoke fixture is the legitimate exception, and now it says so explicitly.
export ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1
export ZBUILD_REPO_ROOT="$MOCK_REPO"
# ADR-059 (#1640): same reasoning one step earlier. The engine acquires a per-run
# worktree before the first stage, and `git worktree add` cannot work against the
# PATH shim above — it exits 0 without creating anything. This fixture asserts the
# engine is environmentally agnostic, not that worktrees work, so opt out the way
# an operator would. Worktree behavior is covered by worktree-run-isolation-test.sh.
export ZBUILD_NO_WORKTREE=1
# #2131: the mock gh answers `auth status` 0 — without this pin a direct
# `bash tests/e2e/parity-local-vs-ci-test.sh` would spawn the sidecar and
# status-comment.* would land in the golden's file listing.
export ZBUILD_STATUS_COMMENT=0

mkdir -p "$ZBUILD_EVENTS_DIR"

# #1270: CWD = the overlay repo so the resolver finds the fixture template.
( cd "$_FIXTURE_TPL_REPO" && bash "$REPO_ROOT/core/pipeline/runner.sh" \
    --issue 90000359 \
    --template wave-b-parity-fixture )
