#!/usr/bin/env bash
# tests/lib/test-helpers-mocks.sh — the reserved test identity and the mock helpers: a part of
# tests/lib/test-helpers.sh, which sources it (split to keep each file under 500
# lines, ADR-076). Not sourced on its own.

# ─── Reserved test identity (#1921 follow-up) ───────────────────────────────
# Tests used real issue numbers as identity fixtures — 25 of the 29 in use were
# live issues or PRs, and #42 is still OPEN. A run keyed to one of those writes
# fabricated prior work onto that issue's state branch; measured on this repo,
# zbuild/state/issue-999 held 68 commits of test payloads and issue-698 held 121.
# Now that CI chains and pushes (#1970, #2006), that reaches origin.
#
# 9_0000000+ is unreachable: this repo is ~2000 issues in. A stray
# zbuild/state/issue-9xxxxxxx ref is therefore unmistakably test residue, safe to
# reclaim, and can never be confused with someone's work.
# The floor of the reserved range. Read by lint-test-identity and the hygiene
# test; zb_test_issue composes its ids to always land at or above it.
ZB_TEST_ISSUE_FLOOR=90000000
export ZB_TEST_ISSUE_FLOOR

# Sequential within a test file: 90000001, 90000002, … Files repeat the same ids,
# which is safe because each runs in its own throwaway repo — and if one ever
# escapes, the number identifies it instantly.
# The counter lives in a FILE, not a shell variable: callers use $(zb_test_issue),
# which runs in a subshell, so an in-memory counter would never advance and every
# call would return the same id.
#
# The id is keyed on the PID so two test files running in PARALLEL never mint the
# same one. They otherwise all start at 90000001, and the teardown below deletes
# refs from the SHARED checkout — so one file's cleanup could delete a ref another
# file was still asserting on. The unit tier is parallel by default (#984), and
# more cores make that likelier, which is why it showed on Linux CI first.
#
# Shape: 9 + PID%1000 (3) + seq (4) — always 8 digits, always >= 90000000.
zb_test_issue() {
    local dir="${TEST_TEMP_DIR:-${TMPDIR:-/tmp}}"
    local f="$dir/.zb-test-issue-seq"
    local n=0
    [[ -r "$f" ]] && n="$(cat "$f" 2>/dev/null || printf '0')"
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    n=$(( n + 1 ))
    printf '%d' "$n" > "$f" 2>/dev/null || true
    local id
    id="$(printf '9%03d%04d' "$(( $$ % 1000 ))" "$n")"
    # Record it, so teardown removes exactly the refs THIS file minted rather
    # than every reserved ref it happens to find.
    printf '%s\n' "$id" >> "$dir/.zb-test-issue-minted" 2>/dev/null || true
    printf '%s' "$id"
}

# Goal fixtures get the same treatment: the marker makes zbuild/state/goal-<hash>
# traceable back to a test even though the hash itself is opaque.
#
# The hash is RECORDED as it is handed out, exactly as zb_test_issue records ids.
# Without that, goal refs had no teardown and no guard — which is precisely how
# the leak fixed in this branch survived a full identity sweep unnoticed. The
# derivation mirrors zbuild_goal_key: sha256 of the text with all whitespace
# stripped, truncated to 12 hex.
zb_test_goal() {
    local text; text="$(printf '[zb-test] %s' "${1:-fixture}")"
    local dir="${TEST_TEMP_DIR:-${TMPDIR:-/tmp}}"
    local h
    h="$(printf '%s' "$text" | tr -d '[:space:]' | shasum -a 256 | cut -c1-12)"
    printf '%s\n' "$h" >> "$dir/.zb-test-goal-minted" 2>/dev/null || true
    printf '%s' "$text"
}

# zb_test_repo_spy <log> — git and grep run for real, each first writing a line
# "<working directory> :: <arguments>" to <log> (#2615, ADR-012): a test can then
# show the code under test never read the checkout the suite runs from.
zb_test_repo_spy() {
    local log="$1" bin="$TEST_TEMP_DIR/spy-bin" t real
    mkdir -p "$bin"; : > "$log"
    for t in git grep; do
        real="$(command -v "$t")"
        printf '#!/usr/bin/env bash\nprintf "%%s :: %%s\\n" "$PWD" "$*" >> "%s"\nexec "%s" "$@"\n' "$log" "$real" > "$bin/$t"
        chmod +x "$bin/$t"
    done
    export PATH="$bin:$PATH"
}

# zb_test_repo_spy_hits <log> <dir> — the logged calls that ran in <dir> or
# named it or a path under it. (A call by absolute path, /usr/bin/git, is not
# seen: the spy is on PATH.)
zb_test_repo_spy_hits() {
    local l
    while IFS= read -r l; do
        # Run in it, or naming it or a path under it (-C <dir>, an absolute path).
        [[ "${l%% :: *}" == "$2" || "${l%% :: *}" == "$2/"* || "${l#* :: }" == *"$2 "* || "${l#* :: }" == *"$2" || "${l#* :: }" == *"$2/"* ]] && printf '%s\n' "$l"
    done < "$1"
    return 0
}

# A throwaway repo WITH an origin. setup_git_temp_repo builds the working tree;
# this adds the bare remote a push needs. Promoted out of persist-stage-test.sh,
# where it lived as _mk_repo.
zb_test_repo() {
    local name="${1:-zbrepo}"
    local remote="$TEST_TEMP_DIR/$name-remote.git"
    local repo
    repo="$(setup_git_temp_repo "$name")" || return 1
    local real_git; real_git="$(command -v git 2>/dev/null || echo /usr/bin/git)"
    (
        "$real_git" init -q --bare "$remote"
        cd "$repo" || exit 1
        "$real_git" remote add origin "$remote"
        "$real_git" push -q -u origin main
    ) >/dev/null 2>&1 || return 1
    printf '%s\n' "$repo"
}

# Reserved-range state refs in a repo (default: the real checkout). Used by both
# the teardown below and the suite-wide hygiene guard.
# shellcheck disable=SC2120  # callers live in tests/, which CI's shellcheck step
# does not scan (it covers scripts core plugins), so the optional repo argument
# looks unpassed from inside this file alone.
zb_test_reserved_refs() {
    local repo="${1:-${REPO_ROOT:-$PWD}}"
    # Prefix glob, then a NUMERIC filter — not 'issue-9???????'. That counted
    # characters, so it covered 90000000-99999999 only, while lint-test-identity
    # and _cleanup_issue_ref_decision both gate on >= 90000000. An id above the
    # 8-digit range would have passed both and been invisible here.
    local _ref _n
    while IFS= read -r _ref; do
        [[ -n "$_ref" ]] || continue
        _n="${_ref##*/issue-}"
        [[ "$_n" =~ ^[0-9]+$ ]] || continue
        # An explicit if, not `[[ … ]] && printf`: the && form returns non-zero
        # when the test is false, and as the last command in the loop body that
        # aborts callers running under `set -e`.
        if [[ "$_n" -ge "${ZB_TEST_ISSUE_FLOOR:-90000000}" ]]; then
            printf '%s\n' "$_ref"
        fi
    done < <(git -C "$repo" for-each-ref --format='%(refname)' \
        'refs/heads/zbuild/state/issue-9*' 2>/dev/null || true)
}

cleanup_test_env() {
    # Remove state refs THIS FILE minted and may have written into the real
    # checkout. Deliberately not "every reserved ref present": the unit tier runs
    # in parallel, so deleting another file's in-flight ref would fail its
    # assertions. Reserved-range by construction, so a real issue's branch is
    # never touched — not even one already contaminated.
    local _minted="${TEST_TEMP_DIR:-}/.zb-test-issue-minted"
    if [[ -n "${TEST_TEMP_DIR:-}" && -r "$_minted" ]]; then
        local _id
        while IFS= read -r _id; do
            [[ "$_id" =~ ^9[0-9]{7}$ ]] || continue
            git -C "${REPO_ROOT:-$PWD}" update-ref -d \
                "refs/heads/zbuild/state/issue-$_id" 2>/dev/null || true
        done < "$_minted"
    fi
    local _gminted="${TEST_TEMP_DIR:-}/.zb-test-goal-minted"
    if [[ -n "${TEST_TEMP_DIR:-}" && -r "$_gminted" ]]; then
        local _h
        while IFS= read -r _h; do
            [[ "$_h" =~ ^[0-9a-f]{12}$ ]] || continue
            git -C "${REPO_ROOT:-$PWD}" update-ref -d \
                "refs/heads/zbuild/state/goal-$_h" 2>/dev/null || true
        done < "$_gminted"
    fi

    if [[ -n "$TEST_TEMP_DIR" && -d "$TEST_TEMP_DIR" ]]; then
        rm -rf "$TEST_TEMP_DIR" 2>/dev/null || true
    fi
    [[ -n "${ORIG_HOME:-}" ]] && export HOME="$ORIG_HOME" || true
    [[ -n "${ORIG_PATH:-}" ]] && export PATH="$ORIG_PATH" || true
    # Restore ZBUILD_STATE_DIR and ZBUILD_ARTIFACT_DIR to pre-setup values
    # (or unset them if they were not set before this test sourced the helpers).
    if [[ -n "${ORIG_STATE_DIR_SET:-}" ]]; then
        export ZBUILD_STATE_DIR="$ORIG_STATE_DIR"
    else
        unset ZBUILD_STATE_DIR
    fi
    if [[ -n "${ORIG_ARTIFACT_DIR_SET:-}" ]]; then
        export ZBUILD_ARTIFACT_DIR="$ORIG_ARTIFACT_DIR"
    else
        unset ZBUILD_ARTIFACT_DIR
    fi
}

# ─── Mock Helpers ────────────────────────────────────────────────────────────

mock_binary() {
    local name="$1"
    local script="${2:-exit 0}"
    cat > "$TEST_TEMP_DIR/bin/$name" <<MOCK
#!/usr/bin/env bash
$script
MOCK
    chmod +x "$TEST_TEMP_DIR/bin/$name"
}

mock_git() {
    mock_binary "git" 'case "${1:-}" in
    rev-parse)
        if [[ "${2:-}" == "--show-toplevel" ]]; then echo "/tmp/mock-repo"
        elif [[ "${2:-}" == "--abbrev-ref" ]]; then echo "main"
        else echo "/tmp/mock-repo"
        fi ;;
    remote) echo "https://github.com/testuser/testrepo.git" ;;
    branch) echo "" ;;
    log) echo "" ;;
    *) echo "" ;;
esac
exit 0'
}

mock_gh() {
    mock_binary "gh" 'case "${1:-}" in
    api) echo "{}" ;;
    issue) echo "[]" ;;
    pr) echo "[]" ;;
    *) echo "" ;;
esac
exit 0'
}

mock_claude() {
    mock_binary "claude" 'echo "Mock claude response"
exit 0'
}

# Install an envelope-aware mock claude binary on PATH ($TEST_TEMP_DIR/bin).
# Branches on argv: when invoked with `--output-format json` (ADR-018 Pattern 1
# decision #8, #476), wraps the payload in a {type:result,result:...} envelope
# so the router's `.result` extraction finds it. Otherwise emits the payload
# as raw text (legacy text-mode callers).
#
# Usage:
#   install_envelope_mock_claude <payload>                        # payload is inline text
#   install_envelope_mock_claude --file <payload_file>            # payload comes from a file at call time
#   install_envelope_mock_claude --record-argv <path> <payload>   # also record argv to <path>
#   install_envelope_mock_claude --record-prompt <path> <payload> # also record `-p <prompt>` to <path>
#
# Flags may be combined (e.g. --file + --record-argv).
install_envelope_mock_claude() {
    local payload="" payload_file="" argv_record="" prompt_record=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --file)          payload_file="$2"; shift 2 ;;
            --record-argv)   argv_record="$2"; shift 2 ;;
            --record-prompt) prompt_record="$2"; shift 2 ;;
            *)               payload="$1"; shift ;;
        esac
    done
    mkdir -p "$TEST_TEMP_DIR/bin"
    local mock_bin="$TEST_TEMP_DIR/bin/claude"
    cat > "$mock_bin" <<MOCK
#!/usr/bin/env bash
# Auto-generated by install_envelope_mock_claude (#476).
if [[ -n "${argv_record:-}" ]]; then
    printf '%s\n' "\$@" > "$argv_record"
fi
envelope_mode=0
prompt_text=""
while [[ \$# -gt 0 ]]; do
    case "\$1" in
        --output-format|json) envelope_mode=1; shift ;;
        -p) prompt_text="\${2:-}"; shift 2 ;;
        *)  shift ;;
    esac
done
# The router sends the prompt on stdin (#1849: argv overflowed at 128 KiB).
[[ -n "\$prompt_text" ]] || prompt_text="\$(cat)"
if [[ -n "${prompt_record:-}" ]]; then
    printf '%s' "\$prompt_text" > "$prompt_record"
fi
if [[ -n "${payload_file:-}" ]]; then
    payload="\$(cat "$payload_file")"
else
    payload=$(printf '%q' "$payload")
fi
if [[ \$envelope_mode -eq 1 ]]; then
    jq -n --arg r "\$payload" '{type:"result",subtype:"success",result:\$r,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
else
    printf '%s\n' "\$payload"
fi
exit 0
MOCK
    chmod +x "$mock_bin"
}

# Install an envelope-aware ERROR mock claude binary on PATH ($TEST_TEMP_DIR/bin).
# Mirrors install_envelope_mock_claude but simulates a failed `claude` run that
# still prints a JSON result envelope to stdout and exits non-zero — the exact
# shape route.sh persists to its diagnostic sidecar
# (${ZBUILD_ARTIFACT_DIR:-…/artifacts}/stage-io/<stage>-sync-error.raw-claude-output.json).
#
# The default envelope simulates the #1052 dogfood failure: the planner burned
# all its turns exploring the repo and hit max_turns before emitting plan.json:
#   {"type":"result","subtype":"error_max_turns","is_error":true,
#    "num_turns":<N>,"result":"<partial reasoning text>",
#    "usage":{input_tokens:…,output_tokens:…}}
# then `exit 1`.
#
# Everything is tunable via env vars read AT MOCK-INVOCATION TIME (not install
# time), so a test can export a different value just before calling plan_run and
# the same installed binary honors it. This lets one installer cover three cases:
#   (a) max_turns exhaustion (defaults).
#   (b) a non-max_turns crash — set ZBUILD_MOCK_SUBTYPE to e.g. "error" and the
#       discriminator (subtype != error_max_turns) stays on the
#       claude_cli_failed path.
#   (c) a max_turns envelope whose .result IS a valid plan.json — set
#       ZBUILD_MOCK_RESULT to the plan JSON; recovery should salvage it.
#
# Env vars (all optional):
#   ZBUILD_MOCK_SUBTYPE    envelope .subtype     (default: error_max_turns)
#   ZBUILD_MOCK_NUM_TURNS  envelope .num_turns   (default: 25)
#   ZBUILD_MOCK_RESULT     envelope .result      (default: a partial-reasoning blurb)
#   ZBUILD_MOCK_RC         process exit code     (default: 1)
#   ZBUILD_MOCK_IS_ERROR   envelope .is_error    (default: true)
#
# Usage:
#   install_envelope_mock_claude_error                       # max_turns defaults
#   install_envelope_mock_claude_error --record-argv <path>  # also record argv
#   install_envelope_mock_claude_error --record-prompt <path> # also record -p prompt
#
# Flags may be combined. Mirrors install_envelope_mock_claude's recording hooks
# so resume/dogfood tests can assert the captured prompt across runs.
install_envelope_mock_claude_error() {
    local argv_record="" prompt_record=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --record-argv)   argv_record="$2"; shift 2 ;;
            --record-prompt) prompt_record="$2"; shift 2 ;;
            *)               shift ;;
        esac
    done
    mkdir -p "$TEST_TEMP_DIR/bin"
    local mock_bin="$TEST_TEMP_DIR/bin/claude"
    cat > "$mock_bin" <<MOCK
#!/usr/bin/env bash
# Auto-generated by install_envelope_mock_claude_error (#1052).
if [[ -n "${argv_record:-}" ]]; then
    printf '%s\n' "\$@" > "$argv_record"
fi
prompt_text=""
while [[ \$# -gt 0 ]]; do
    case "\$1" in
        -p) prompt_text="\${2:-}"; shift 2 ;;
        *)  shift ;;
    esac
done
# The router sends the prompt on stdin (#1849: argv overflowed at 128 KiB).
[[ -n "\$prompt_text" ]] || prompt_text="\$(cat)"
if [[ -n "${prompt_record:-}" ]]; then
    printf '%s' "\$prompt_text" > "$prompt_record"
fi
# Tunable envelope fields — read at invocation time so a test can vary the
# shape per call without reinstalling the mock.
_subtype="\${ZBUILD_MOCK_SUBTYPE:-error_max_turns}"
_num_turns="\${ZBUILD_MOCK_NUM_TURNS:-25}"
_is_error="\${ZBUILD_MOCK_IS_ERROR:-true}"
_rc="\${ZBUILD_MOCK_RC:-1}"
_result="\${ZBUILD_MOCK_RESULT:-Explored core/ and plugins/ but ran out of turns before emitting a complete plan. Partial findings: the change touches the router and the plan plugin.}"
jq -n \\
    --arg st "\$_subtype" \\
    --argjson nt "\$_num_turns" \\
    --argjson ie "\$_is_error" \\
    --arg r "\$_result" \\
    '{type:"result",subtype:\$st,is_error:\$ie,num_turns:\$nt,result:\$r,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
exit "\$_rc"
MOCK
    chmod +x "$mock_bin"
}


# install_loop_mock_claude <hook> — a claude binary on PATH that the router's
# real loop (route_to_model_loop) can drive (#2678): each run reads the prompt
# from stdin into $MOCK_CLAUDE_PROMPT (when set), runs <hook> (a bash file; it
# does what the model would — writes the reply file, say — with the test's
# exported variables), then ends the stream with its result line, LOOP_COMPLETE.
# The model is faked as the outside program it is, under all our own code.
install_loop_mock_claude() {
    local hook="$1"
    mkdir -p "$TEST_TEMP_DIR/bin"
    cat > "$TEST_TEMP_DIR/bin/claude" <<MOCK
#!/usr/bin/env bash
# Auto-generated by install_loop_mock_claude (#2678).
if [[ -n "\${MOCK_CLAUDE_PROMPT:-}" ]]; then cat > "\$MOCK_CLAUDE_PROMPT"; else cat > /dev/null; fi
bash "$hook"
printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"LOOP_COMPLETE","num_turns":1,"usage":{"input_tokens":1,"output_tokens":1},"total_cost_usd":0}'
MOCK
    chmod +x "$TEST_TEMP_DIR/bin/claude"
    case ":$PATH:" in *":$TEST_TEMP_DIR/bin:"*) ;; *) export PATH="$TEST_TEMP_DIR/bin:$PATH" ;; esac
}
