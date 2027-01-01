#!/usr/bin/env bash
# tests/lib/test-helpers-run.sh — skip guards, output helpers, plugin and event fixtures, waits and process helpers: a part of
# tests/lib/test-helpers.sh, which sources it (split to keep each file under 500
# lines, ADR-065). Not sourced on its own.

# ─── Platform Skip Guards ─────────────────────────────────────────────────────

# Fail loudly on an unknown platform argument. A typo (e.g. `lniux`) must NOT
# silently skip a test forever while still reporting success — that would let CI
# mask a test that never runs. Exits non-zero so the mistake surfaces.
_require_known_platform() {
    case "$1" in
        linux|macos) return 0 ;;
        *)
            echo -e "  ${RED}ERROR${RESET}: unknown platform '$1' (expected: linux|macos)" >&2
            exit 2
            ;;
    esac
}

skip_unless_platform() {
    local required="$1"
    _require_known_platform "$required"
    local current
    current="$(uname -s 2>/dev/null)"
    case "$current" in
        Darwin) current="macos" ;;
        Linux)  current="linux" ;;
    esac
    [[ "$current" == "$required" ]] && return 0
    _zb_result_line skipped "requires '$required', running on '$current'"
    SKIP=$((SKIP + 1))
    echo -e "  ${YELLOW}SKIP${RESET}: requires '$required', running on '$current'" >&2
    print_test_results
}

skip_on_platform() {
    local excluded="$1"
    _require_known_platform "$excluded"
    local current
    current="$(uname -s 2>/dev/null)"
    case "$current" in
        Darwin) current="macos" ;;
        Linux)  current="linux" ;;
    esac
    [[ "$current" != "$excluded" ]] && return 0
    _zb_result_line skipped "excluded on '$excluded'"
    SKIP=$((SKIP + 1))
    echo -e "  ${YELLOW}SKIP${RESET}: excluded on '$excluded'" >&2
    print_test_results
}

# Capability gate: SKIP cleanly when the platform is right but a required tool is
# absent or lacks a needed feature, so an unexercisable contract is an honest
# SKIP instead of a confusing failure. Args: a human-readable label, then a probe
# command (+args) run with output suppressed — e.g.
#   skip_unless_capable "setsid -w unavailable" setsid -w true
#   skip_unless_capable "flock unavailable" command -v flock
skip_unless_capable() {
    local label="$1"; shift
    "$@" >/dev/null 2>&1 && return 0
    _zb_result_line skipped "$label"
    SKIP=$((SKIP + 1))
    echo -e "  ${YELLOW}SKIP${RESET}: $label" >&2
    print_test_results
}

# ─── Output Helpers ──────────────────────────────────────────────────────────

print_test_header() {
    local title="$1"
    echo ""
    echo -e "${CYAN}${BOLD}  ${title}${RESET}"
    echo -e "${DIM}  ══════════════════════════════════════════${RESET}"
    echo ""
}

print_test_section() {
    local title="$1"
    echo ""
    echo -e "  ${CYAN}${title}${RESET}"
}

print_test_results() {
    if [[ "${SKIP:-0}" -gt 0 ]]; then
        echo ""
        echo -e "  ${YELLOW}${BOLD}SKIP${RESET}"
        echo ""
        # #1063 follow-up: record this file as skipped so run-tests.sh can report
        # skips distinctly. A skipped file exits 0 and would otherwise tally as a
        # PASS, hiding platform gating (e.g. #996's skip_on_platform macos shows up
        # as a confusing "172/172 passed" with no indication 8 tests were skipped).
        [[ -n "${ZBUILD_TEST_SKIP_LOG:-}" ]] \
            && printf '%s\n' "${0##*/}" >> "$ZBUILD_TEST_SKIP_LOG" 2>/dev/null || true
        exit 0
    fi
    # #600: in quiet mode, emit a single-line compact summary FIRST so the
    # pipeline operator can scan a 30-line test-stage banner instead of ~150.
    # The full multi-line block follows unchanged (no info loss for humans
    # reviewing failures).
    if [[ "${ZBUILD_TEST_QUIET:-0}" == "1" ]]; then
        if [[ $FAIL -eq 0 ]]; then
            echo -e "  ${GREEN}${BOLD}✓ ${PASS}/${TOTAL} passed${RESET}"
        else
            echo -e "  ${RED}${BOLD}✗ ${PASS}/${TOTAL} passed (${FAIL} FAILED)${RESET}"
        fi
    fi
    echo ""
    echo -e "${DIM}  ──────────────────────────────────────────${RESET}"
    echo ""
    if [[ $FAIL -eq 0 ]]; then
        echo -e "  ${GREEN}${BOLD}All $TOTAL tests passed${RESET}"
    else
        echo -e "  ${RED}${BOLD}$FAIL of $TOTAL tests failed${RESET}"
        echo ""
        for f in "${FAILURES[@]}"; do
            echo -e "  ${RED}✗${RESET} $f"
        done
    fi
    echo ""
    exit "$FAIL"
}

# Mock route_to_model with parameterizable rc, stdout, and optional delay
# Usage: mock_route_to_model <rc> <stdout_content> [delay_seconds]
mock_route_to_model() {
  local rc="$1"
  local stdout_content="$2"
  local delay="${3:-0}"
  local mock_dir="${ZBUILD_TEST_TMP:-/tmp}/mocks/$$"
  mkdir -p "$mock_dir"
  # Write stdout content to a file so single-quotes in content don't break the script
  printf '%s' "$stdout_content" > "$mock_dir/claude-stdout"
  cat > "$mock_dir/claude" <<MOCKEOF
#!/usr/bin/env bash
[[ "$delay" -gt 0 ]] && sleep "$delay"
cat "$(printf '%s' "$mock_dir")/claude-stdout"
exit $rc
MOCKEOF
  chmod +x "$mock_dir/claude"
  export PATH="$mock_dir:$PATH"
  export ZBUILD_MOCK_CLAUDE_RC="$rc"
}

# fixture_link_personas [plugins_root] — a fixture install that runs a template
# naming personas carries them, as a real install does: the runner refuses a run
# whose template names a persona that exists nowhere (ADR-054 §8).
fixture_link_personas() {
    local root="${1:-$TEST_TEMP_DIR/plugins}" src
    src="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/plugins/persona"
    mkdir -p "$root"
    [[ -e "$root/persona" ]] || ln -s "$src" "$root/persona"
}

# zb_test_id_prefix [plugins_root] — a two-letter id prefix no stage under
# <plugins_root> declares yet (#2482, ADR-054: every stage declares its own, and
# the engine refuses a root where one has none or two share one). Fixture
# prefixes start with X, Y or Z, which no shipped stage uses.
zb_test_id_prefix() {
    local root="${1:-$TEST_TEMP_DIR/plugins}" m l a b used=" "
    for m in "$root"/*/*/manifest.yaml; do
        [[ -f "$m" ]] || continue
        while IFS= read -r l; do
            [[ "$l" =~ ^id_prefix:[[:space:]]*([A-Z][A-Z]) ]] && { used+="${BASH_REMATCH[1]} "; break; }
        done < "$m"
    done
    for a in Z Y X; do
        for b in A B C D E F G H I J K L M N O P Q R S T U V W X Y Z; do
            [[ "$used" == *" $a$b "* ]] || { printf '%s' "$a$b"; return 0; }
        done
    done
    return 1
}

# ── mock_plugin_factory ───────────────────────────────────────────────────────
# Creates a minimal valid stage plugin directory under $TEST_TEMP_DIR/plugins/,
# with stand-ins for the always-run stages' plugins (zb_test_end_stages).
# Prints the directory path to stdout.
#
# #1850/#2366: a stage that leaves no readable result has failed. So the mock
# declares result_contract 3 and a JSON primary, and writes its result with the
# engine's writer (stage_result_write) before returning <exit_code>: `pass` on 0,
# `broken` otherwise (a stage that fails still says so).
#
# Usage: mock_plugin_factory <id> [kind=agent] [exit_code=0] [platform=] [version=0.0.1]
mock_plugin_factory() {
    local id="$1" kind="${2:-agent}" exit_code="${3:-0}" platform="${4:-}" version="${5:-0.0.1}"
    local dir="$TEST_TEMP_DIR/plugins/$kind/$id"
    [[ -L "$dir" ]] && unlink "$dir"   # a stand-in (zb_test_end_stages) gives way to the test's own
    mkdir -p "$dir"
    fixture_link_personas "$TEST_TEMP_DIR/plugins"
    local fn; fn="${id//-/_}_run"
    local _px; _px="$(zb_test_id_prefix "$TEST_TEMP_DIR/plugins")"
    cat > "$dir/manifest.yaml" <<EOF
id: $id
name: Test $id
kind: $kind
id_prefix: $_px
version: $version
hooks:
  run: $fn
requires:
  core:
    - redaction
EOF
    [[ -n "$platform" ]] && printf 'platform: %s\n' "$platform" >> "$dir/manifest.yaml"
    printf 'provides:\n  output: 1\n' >> "$dir/manifest.yaml"
    # #2507 (ADR-003 §3): an agent's model call is listed, or the router refuses it.
    [[ "$kind" == agent ]] && printf 'calls:\n  main: [read-files, edit-files, run-commands]\n' >> "$dir/manifest.yaml"
    cat >> "$dir/manifest.yaml" <<EOF
outputs:
  - id: ${id//-/_}_result
    path: \${artifact_dir}/${id}-output.json
    type: ${id}-output.json@1
    format: json
    required: true
    primary: true
  - id: ${id//-/_}_summary
    path: \${artifact_dir}/${id}-summary.md
    type: ${id}-summary.md@1
    format: markdown
    required: false
    summary: true
EOF
    local _outcome=pass _srl
    [[ "$exit_code" -ne 0 ]] && _outcome=broken
    _srl="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-result.sh"
    cat > "$dir/plugin.sh" <<EOF
${fn}() {
    local _art; _art="\${ZBUILD_ARTIFACT_DIR:-\$(dirname "\$2")/artifacts}"
    mkdir -p "\$_art"
    source "$_srl"
    stage_result_write "\$_art/\${ZBUILD_CURRENT_STAGE:-$id}-output.json" "$_outcome" "mock $id"
    return $exit_code
}
EOF
    # The always-run stages' plugins (persist, release): the engine refuses a
    # run whose stage no plugin runs (always on since audit F25). Making them
    # writes every stage file too (zb_test_stages), so it is done once.
    if [[ -e "$TEST_TEMP_DIR/plugins/tool/persist" ]]; then zb_test_stages "$TEST_TEMP_DIR/plugins"
    else zb_test_end_stages "$TEST_TEMP_DIR/plugins" >/dev/null; fi
    printf '%s\n' "$dir"
}

# ── zb_engine_loop_state ──────────────────────────────────────────────────────
# Writes one loop's record into a pipeline-state.json with the ENGINE's own
# writers (_cycle_state_init / _cycle_state_write_iter_atomic,
# core/pipeline/cycle-orchestrator.sh): <rounds> rounds, then <final status>.
# #1799: a hand-written `cycle_iterations` holds whatever its author assumed —
# a field the engine never writes passed a test that wrote it itself.
# scripts/lib/lint-test-engine-state.sh refuses a hand-written one.
#
# Usage: zb_engine_loop_state <state_file> <loop id> <rounds> <limit> <final status>
zb_engine_loop_state() {
    local sf="$1" id="$2" rounds="$3" limit="$4" final="$5" root
    root="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)"
    ( source "$root/core/pipeline/cycle-orchestrator.sh" >/dev/null 2>&1
      _cycle_state_init "$sf" "$id" "$(dirname "$sf")/$id-history.jsonl" "$limit" || exit 1
      local n
      for (( n = 1; n <= rounds; n++ )); do
          _cycle_state_write_iter_atomic "$sf" "$id" "$n" fail failed 1 in_progress || exit 1
      done
      _cycle_state_write_iter_atomic "$sf" "$id" "$rounds" fail failed 1 "$final" )
}

# ── mock_result_line ──────────────────────────────────────────────────────────
# Prints one shell line that writes the result mock_plugin_factory's manifest
# declares (`${artifact_dir}/<id>-result.json`), with the engine's own writer
# (stage_result_write, contract 3). For a test that replaces the factory's
# plugin.sh with its own body: embed `$(mock_result_line <id>)` in the unquoted
# heredoc, or the stage exits 0 with no readable result — which #1850 makes a
# failure.
#
# Usage: mock_result_line <id> [outcome=pass]
mock_result_line() {
    local id="$1" outcome="${2:-pass}" srl
    srl="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-result.sh"
    # shellcheck disable=SC2016  # the $-expressions are for the stub, not here
    printf '%s' 'local _art; _art="${ZBUILD_ARTIFACT_DIR:-$(dirname "$2")/artifacts}"; mkdir -p "$_art"; '
    printf 'source "%s"; stage_result_write "$_art/%s-output.json" %s "mock %s"' "$srl" "$id" "$outcome" "$id"
}

# ── Standard-pipeline roster: REMOVED (#979, EPIC #1277) ──────────────────────
# The _ZBUILD_STANDARD_ROSTER array + standard_stage_ids / standard_stage_count /
# register_standard_pipeline_stubs helpers were deleted when standard.yaml (the
# compound-quality lattice) was retired. They enumerated the now-deleted roster
# (test_assessment, cq-preflight/-audit-plan/-cycle/-backtrack, the old `review`
# stage) and had no remaining callers — the last one (runner-exports-state-dir-test)
# migrated to a minimal owned fixture in #1097. Tests that need a multi-stage stub
# set now build their own stubs inline or install a tests/fixtures/templates/*.yaml
# overlay (the #978/#1270 pattern).

# ── wait_for_event ────────────────────────────────────────────────────────────
# ─── zb_test_readers_through_stubs <reader>... ───────────────────────────────
# A test that replaces runner_read_stage_<reader> to steer a dispatch must also
# steer the runner's in-shell reads (ADR-065 §5, round 9): this makes each named
# reader's _v form ask the test's stub. Only stubbed readers: the real printing
# form calls its _v form, so routing an unstubbed one would loop.
zb_test_readers_through_stubs() {
    local r
    for r; do
        eval "runner_read_stage_${r}_v() { local -n _zbt_o=\"\$1\"; shift; _zbt_o=\"\$(runner_read_stage_${r} \"\$@\")\"; }"
    done
}

# ─── zb_test_work <trace_file> <cmd...> ──────────────────────────────────────
# Runs <cmd> in THIS shell with every shell command it runs traced into
# <trace_file> (ADR-065 §5: work the shell itself does, which a count of the
# programs started does not see). Then:
#   zb_test_work_cmds <trace_file>   the shell commands it ran
#   zb_test_work_procs <trace_file>  the subshells it ran in besides this one
# <cmd>'s output is discarded; run it again for its answer.
zb_test_work() {
    local _zw_f="$1" _zw_ps4="${PS4-}" _zw_fd; shift
    printf 'shell %s\n' "$BASHPID" > "$_zw_f"
    exec {_zw_fd}>>"$_zw_f"
    BASH_XTRACEFD=$_zw_fd; PS4='+#${BASHPID}# '
    set -x
    "$@" >/dev/null 2>&1
    { set +x; } 2>/dev/null
    unset BASH_XTRACEFD; PS4="$_zw_ps4"
    exec {_zw_fd}>&-
    return 0
}
# The closing `set +x` is traced too, and is not <cmd>'s.
zb_test_work_cmds()  { local n; n="$(grep -c '^+*#[0-9]*# ' "$1" 2>/dev/null)"; printf '%s' "$(( ${n:-1} - 1 ))"; }
zb_test_work_procs() {
    local me n; me="$(sed -n '1s/^shell //p' "$1" 2>/dev/null)"
    n="$(sed -n 's/^+*#\([0-9]*\)# .*/\1/p' "$1" 2>/dev/null | sort -u | grep -vxc "${me:-x}")"
    printf '%s' "${n:-0}"
}

# ─── zb_test_kill_tree <pid> ─────────────────────────────────────────────────
# KILL <pid> and every process under it. KILL cannot be caught, so a runner
# killed alone cleans up nothing: its forked stage and the stage's time-limit
# watchdog (copies of its shell, so they show as runner.sh) ran on, the watchdog
# for up to the stage's limit.
#
# Deepest first, so no parent dies before its children (a child whose parent is
# gone is re-parented away and can no longer be found), and read again until
# nothing is left, for a child forked while the tree was being read. Nothing is
# STOPped on the way: a stopped process whose parent dies leaves an orphaned
# process group with a stopped member, and the kernel hangs up that whole group
# — on macOS CI, the test's own. A process already gone is no error, under
# set -e too: an abort test's runner has usually exited on its TERM by then.
_zb_test_tree() { local c; printf '%s\n' "$1"; for c in $(pgrep -P "$1" 2>/dev/null || true); do _zb_test_tree "$c"; done; }
zb_test_kill_tree() {
    local -a t
    local i r
    for (( r = 0; r < 5; r++ )); do
        mapfile -t t < <(_zb_test_tree "$1")
        for (( i = ${#t[@]} - 1; i >= 0; i-- )); do kill -KILL "${t[i]}" 2>/dev/null || true; done
        kill -0 "$1" 2>/dev/null || (( ${#t[@]} > 1 )) || break
    done
    return 0
}

# zb_test_clip <n> <text> — the first <n> characters of <text>, for a failure
# message. `… | head -c <n>` exits before its writer finishes, and the writer
# takes SIGPIPE (#2639: no `| head` in any .sh file).
zb_test_clip() { printf '%s' "${2:0:$1}"; }

# wait_for_exit <pid> [max_iters=600] [interval=0.05] — waits for a run a test
# started (and usually signalled), with a limit (#2639): its exit status once it
# is gone; 124 once the limit passes, when it and everything under it are
# killed; 2 at once for a value that names no child.
# A run started under `set -m` leads a process group of its own, and the
# run is the whole group: a member still cleaning up after the leader has
# exited is waited for too. A <pid> that leads no group names no group, so only
# it is waited for. A bare `wait` on a process that ignores its signal hangs the
# test until CI kills the job, with nothing saying why. Call it from the shell
# that started the process: `wait` knows only its own children (127 for any other).
# _zb_test_report_running <pid> — to stderr, every process still running under
# <pid> (its tree and its group) when wait_for_exit reaches its limit: its id,
# parent, state, processor use and command, and on Linux the signals it ignores
# and blocks, so a run that would not stop says what held it.
_zb_test_report_running() {
    local -a t; local p l g
    mapfile -t t < <(_zb_test_tree "$1")
    printf 'wait_for_exit: still running under %s at the limit (pid ppid pgid state cpu command):\n' "$1" >&2
    while IFS= read -r l; do
        read -r p _ g _ <<< "$l"
        [[ " ${t[*]} " == *" $p "* || "$g" == "$1" ]] || continue
        printf '  %s\n' "$l" >&2
        [[ -r "/proc/$p/status" ]] && printf '    %s\n' "$(grep -E '^Sig(Ign|Blk):' "/proc/$p/status" | tr '\n' ' ')" >&2
    done < <(ps -A -o pid=,ppid=,pgid=,stat=,pcpu=,command= 2>/dev/null)
    return 0
}
_zb_test_running() { kill -0 "$1" 2>/dev/null || kill -0 -- -"$1" 2>/dev/null; }
wait_for_exit() {
    local pid="$1" max_iters="${2:-600}" interval="${3:-0.05}" i rc=0
    # 0, 1 or no number names no child: as a group, 0 is the caller's own, -1 every process.
    [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 1 )) || return 2
    for (( i = 0; i < max_iters; i++ )); do
        if ! _zb_test_running "$pid"; then
            wait "$pid" 2>/dev/null || rc=$?
            return "$rc"
        fi
        sleep "$interval"
    done
    _zb_test_report_running "$pid"
    zb_test_kill_tree "$pid"
    kill -KILL -- -"$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    for (( i = 0; i < max_iters; i++ )); do _zb_test_running "$pid" || break; sleep "$interval"; done
    return 124
}

# Bounded poll for a grep pattern to appear in an events/state file (#619's
# "wait-for-event-content" pattern; reused by #887/#1127/#1149). Replaces the
# anti-pattern of a fixed `sleep N` followed by a single-shot read of an
# event/state file — that races a slow CI box (the writer may not have flushed
# the line yet). This polls the file until the content appears, bounded by a
# generous timeout so a genuinely-never-emitted event still fails fast-enough
# instead of hanging.
#
# Usage: wait_for_event <file> <grep_pattern> [max_iters=600] [interval=0.1]
#   - <grep_pattern> is a basic-regex passed to `grep -q` (quote JSON fragments,
#     e.g. '"pipeline.start"').
#   - Default bound: 600 × 0.1s = 60s — generous enough for a loaded shared CI
#     runner, short enough to never wedge the suite.
# Returns 0 as soon as the pattern is present; 1 if the bound elapses first.
# Does NOT assert — callers decide whether a timeout is fatal so the failure
# message stays test-specific.
wait_for_event() {
    local file="$1" pattern="$2" max_iters="${3:-600}" interval="${4:-0.1}" i
    for (( i = 0; i < max_iters; i++ )); do
        if [[ -f "$file" ]] && grep -q "$pattern" "$file" 2>/dev/null; then
            return 0
        fi
        sleep "$interval"
    done
    return 1
}

# ── assert_event_emitted ──────────────────────────────────────────────────────
# Asserts that an event of the given type appears in the JSONL events log.
#
# Usage: assert_event_emitted <desc> <events_jsonl_path> <event_type>
assert_event_emitted() {
    local desc="$1" events_file="$2" event_type="$3"
    if [[ ! -f "$events_file" ]]; then
        assert_fail "$desc" "events file not found: $events_file"
        return
    fi
    local found
    if found="$(jq -r --arg t "$event_type" 'select(.type == $t) | .type' "$events_file" 2>/dev/null)"; then
        found="${found%%$'\n'*}"
    else
        found=""
    fi
    if [[ "$found" == "$event_type" ]]; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "event '$event_type' not found in $events_file"
    fi
}


# zb_test_stage_shown <build|test-author|design> <art> — the records the stage's
# take is shown (#2679): its own and the findings other stages raised for it,
# drawn as its prompt draws them, by the stage's own message builder. The
# caller sources the stage's plugin first.
zb_test_stage_shown() {
    local m="" art="${2%/}"; local -a fs=("$art"/*-output.json)
    # As the engine runs it: that stage is the one being run (ADR-054).
    local -x ZBUILD_CURRENT_STAGE="$1" ZBUILD_STAGE_FILE=""
    # The folder's records files handed on as the dispatch hands them (D-3).
    declare -F zb_test_index_dir >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-fixtures.sh"
    zb_test_index_dir "$art" || return 1
    case "$1" in
        build) _build_msg_v m "$art" ;;
        test-author) _ta_msg_v m "$art" ;;
        # Design draws no records: the engine's Records shows them (ADR-067 §2),
        # each stage with an output here run before it.
        design) local f _s; local -a _done=(); local -x ZBUILD_STAGE_BLOCKS=""
            for f in "${fs[@]}"; do _s="${f##*/}"; _s="${_s%-output.json}"; [[ -e "$f" && "$_s" != design ]] && _done+=("$_s"); done
            zb_test_dispatch_blocks design "${art%/artifacts}" ${_done[@]+"${_done[@]}"} || return 1
            cat "$ZBUILD_STAGE_BLOCKS/previous-work.md"; return 0 ;;
    esac || return 1
    [[ -e "${fs[0]}" ]] || return 0
    zb_rec_render_prompt "$m" "${fs[@]}" 2>/dev/null
}

# zb_test_model <fn> — the model, faked at the router's own wrapper
# (_route_call_claude, config/test-fake-wrappers.txt) so the router runs for
# real: each call's reply is what <fn> prints, given <tier> <prompt> as
# route_to_model is; <fn>'s rc is the call's. The router's redaction check
# reads the run's events, so a test with none is given its own.
zb_test_model() {
    _ZB_TEST_MODEL_FN="$1"
    if [[ -z "${ZBUILD_EVENTS_JSONL:-}" ]]; then
        export ZBUILD_EVENTS_DIR="${TEST_TEMP_DIR:?}/model-events"
        export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
    fi
    export ZBUILD_EVENT_SCHEMA="${ZBUILD_EVENT_SCHEMA:-$REPO_ROOT/config/event-schema.json}"
    mkdir -p "${ZBUILD_EVENTS_JSONL%/*}"; [[ -e "$ZBUILD_EVENTS_JSONL" ]] || : > "$ZBUILD_EVENTS_JSONL"
    export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-test-run}" ZBUILD_STAGE_TRY="${ZBUILD_STAGE_TRY:-1}"
    _route_call_claude() { local _r _rc=0; _r="$("$_ZB_TEST_MODEL_FN" "$@")" || _rc=$?; _ROUTE_RESPONSE="$_r"; return "$_rc"; }
}
