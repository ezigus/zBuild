# route-loop-parts.sh — the loop's outcome, record, ledger, signals and stream helpers. Moved from route.sh (move only); sourced by it.

# ─── _route_emit_outcome <tier> <timeout_s> ──────────────────────────────────
_route_emit_outcome() {
    local tier="$1" secs="${2:-}"
    eb_emit_event "model.outcome" \
        "tier=$tier" \
        "model_id=$_ROUTE_MODEL_ID" \
        "provider=${_ROUTE_PROVIDER:-}" \
        "model_used=${_ROUTE_MODEL_USED:-}" \
        "cli_version=${_ROUTE_CLI_VERSION:-}" \
        "cost_usd=${_ROUTE_CALL_COST:-unknown}" \
        "cache_eligible=${_ROUTE_CACHE_ELIGIBLE}" \
        "input_tokens=$_ROUTE_INPUT_TOKENS" \
        "output_tokens=$_ROUTE_OUTPUT_TOKENS" \
        "cache_read_input_tokens=$_ROUTE_CACHE_READ" \
        "cache_creation_input_tokens=$_ROUTE_CACHE_CREATION" \
        "timeout_s=${secs}"
}

# ─── _route_report_masked_reads (#2660, ADR-004) ─────────────────────────────
# The run says when the call's mask hook redacted or withheld a read result; the
# hook has no run of its own, so it leaves a line in the log its command names.
_route_report_masked_reads() {
    local log="${_ROUTE_MASK_LOG:-}" line redacted=0 withheld=0
    [[ -n "$log" ]] || return 0
    # A record that was taken away says nothing, so it counts as a withheld read.
    if [[ -f "$log" && -w "$log" ]]; then
        [[ -s "$log" ]] || return 0
        while IFS= read -r line; do
            case "$line" in redacted) redacted=1 ;; withheld) withheld=1 ;; esac
        done < "$log"
        : > "$log"
    else
        withheld=1
    fi
    if (( redacted )); then
        warn "router: a read result held a secret value and was redacted before the model saw it" >&2
        eb_emit_event "router.read.redacted" "result=redacted" "stage=${ZBUILD_CURRENT_STAGE:-}" 2>/dev/null || true
    fi
    if (( withheld )); then
        warn "router: a read result was withheld: it could not be checked for secrets, or the record of redacted reads was lost" >&2
        eb_emit_event "router.read.redacted" "result=withheld" "stage=${ZBUILD_CURRENT_STAGE:-}" 2>/dev/null || true
    fi
    return "$withheld"
}

# ─── _route_loop_report_call <tier> <timeout_s> <envelope> ───────────────────
# #1730: every loop call the provider billed gets a ledger row AND a
# model.outcome, so the two always count the same — success, failure, or a
# timeout after LOOP_COMPLETE alike.
_route_loop_report_call() {
    local tier="$1" secs="$2" envelope="${3:-}" usage
    _route_record_call "$envelope"
    _route_update_ledger
    usage="$(jq -r '.usage // {} | "\(.input_tokens // 0) \(.output_tokens // 0) \(.cache_read_input_tokens // 0) \(.cache_creation_input_tokens // 0)"' <<< "$envelope" 2>/dev/null || true)"
    [[ -n "$usage" ]] || usage="0 0 0 0"
    read -r _ROUTE_INPUT_TOKENS _ROUTE_OUTPUT_TOKENS _ROUTE_CACHE_READ _ROUTE_CACHE_CREATION <<< "$usage"
    _route_emit_outcome "$tier" "$secs"
}

# ─── _route_record_call <raw_response> ───────────────────────────────────────
# Asks the call's provider what it cost and which model answered (ADR-003
# amendment). Sets _ROUTE_CALL_COST (empty = the provider could not say),
# _ROUTE_MODEL_USED and _ROUTE_CLI_VERSION: the CLI is installed unpinned
# (#2639), so each call names the version that ran it, read from the envelope
# with no process.
_route_record_call() {
    local raw="${1:-}" p="${_ROUTE_PROVIDER:-anthropic}"
    p="${p//-/_}"
    _ROUTE_CALL_COST="" _ROUTE_MODEL_USED="" _ROUTE_CLI_VERSION=""
    declare -F "provider_${p}_call_cost" >/dev/null 2>&1 \
        && _ROUTE_CALL_COST="$("provider_${p}_call_cost" "$raw")"
    declare -F "provider_${p}_model_used" >/dev/null 2>&1 \
        && _ROUTE_MODEL_USED="$("provider_${p}_model_used" "$raw")"
    [[ "$raw" =~ \"cli_version\":\"${ZB_JSON_STR_RE}\" ]] \
        && zb_json_unescape_v _ROUTE_CLI_VERSION "${BASH_REMATCH[1]}"
    return 0
}

# ─── _route_update_ledger ─────────────────────────────────────────────────────
# Appends the call's provider-reported cost to the cost ledger. The ledger path
# resolves via ZBUILD_COST_LEDGER (default ~/.zbuild/cost-ledger.jsonl) so a
# nested run can be fenced to its own ledger (#1214). A cost the provider could
# not report is never written as 0: it is evented and marked on the run, and
# _route_check_budget refuses further calls under a cap. Non-fatal on failure.
_route_update_ledger() {
    if [[ -z "${_ROUTE_CALL_COST:-}" ]]; then
        eb_emit_event "router.cost.unknown" "provider=${_ROUTE_PROVIDER:-}" \
            "model_id=$_ROUTE_MODEL_ID" "stage=${ZBUILD_CURRENT_STAGE:-unknown}" 2>/dev/null || true
        if [[ -n "${ZBUILD_STATE_DIR:-}" ]]; then
            mkdir -p "$ZBUILD_STATE_DIR/runtime" 2>/dev/null \
                && : > "$ZBUILD_STATE_DIR/runtime/cost-unknown" 2>/dev/null || true
        fi
        return 0
    fi
    local _call_cost_usd
    # bash's printf formats it (#2565); what is not a number is 0, as awk's c+0.
    _call_cost_usd="0.000000"
    if [[ "$_ROUTE_CALL_COST" =~ ^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?$ ]]; then
        LC_ALL=C printf -v _call_cost_usd '%.6f' "$_ROUTE_CALL_COST" 2>/dev/null || _call_cost_usd="0.000000"
    fi
    [[ "$_call_cost_usd" == "0.000000" ]] && return 0

    local _ledger_file="${ZBUILD_COST_LEDGER:-${HOME}/.zbuild/cost-ledger.jsonl}"
    local _ledger_dir="."; [[ "$_ledger_file" == */* ]] && _ledger_dir="${_ledger_file%/*}"
    mkdir -p "$_ledger_dir" 2>/dev/null || true
    (
        flock -w 5 9 || exit 1
        printf '%s\n' "$_call_cost_usd" >> "$_ledger_file"
    ) 9>"${_ledger_file}.lock" 2>/dev/null || true
}

# ─── route_to_model_loop — ADR-027 Pattern 2 (Issue #467) ────────────────────
# One agentic model call in $cwd: the model edits the working tree itself, and
# says `LOOP_COMPLETE` in its .result when the work is done. The LLM never
# emits a diff string; the caller reads `git diff HEAD` after the call returns.
# #2439 (ADR-021 §4): ONE call per try. A call that does not finish ends the
# try with its reason; the engine runs the stage again (stage_retry_next).
#
# Usage:
#   route_to_model_loop <tier> <prompt_file> <cwd> \
#       [--max-turns-per-call N] [--done-sentinel TOKEN] \
#       [--inter-turn-hook FN] [--model ID] [--scope-allowlist CSV] \
#       [--defer-final-banner-close]
#
# Globals set:
#   _ROUTE_LOOP_ITERATIONS         — 1 once the call is made
#   _ROUTE_LOOP_TERMINATED_REASON  — done_sentinel | no_done_sentinel |
#                                    router_timeout | router_rate_limited |
#                                    router_out_of_turns | router_oom_kill |
#                                    router_rc_nonzero | router_config_error |
#                                    router_budget_exceeded | signal
#   _ROUTE_LOOP_INPUT_TOKENS       — .usage.input_tokens
#   _ROUTE_LOOP_OUTPUT_TOKENS      — .usage.output_tokens
#   _ROUTE_LOOP_LAST_RESPONSE      — (#608) the call's result_text; the
#                                    FALLBACK for the build commit parser.
#   _ROUTE_LOOP_ITER_SUMMARIES     — (#1329) the call's COMMIT_SUMMARY value,
#                                    parsed + sanitized AT THE SOURCE. Storing
#                                    only the parsed one-line summary (not raw
#                                    result_text) prevents adversarial control
#                                    bytes in the LLM output from being read as
#                                    record boundaries (#1329 review).
#
# Returns: 0 on DONE-sentinel or a timeout (non-fatal, #1208), 1 when the call
# did not finish otherwise, 2 on a setup error, 130 on a signal.
_ROUTE_LOOP_ITERATIONS=0
_ROUTE_LOOP_TERMINATED_REASON=""
# #2111: the operator line the rate limit produced ("resets 3pm (UTC)"), for
# the stage to carry in its result — the engine ends the run on it.
_ROUTE_LOOP_RATE_LIMIT_MESSAGE=""
_ROUTE_LOOP_INPUT_TOKENS=0
_ROUTE_LOOP_OUTPUT_TOKENS=0
_ROUTE_LOOP_LAST_RESPONSE=""
_ROUTE_LOOP_ITER_SUMMARIES=""
_ROUTE_LOOP_CHILD_PID=""
# Wave 15-G (#687): PGID of the in-flight claude spawn (when known).
# Set alongside _ROUTE_LOOP_CHILD_PID at the spawn site, cleared after wait.
# Signal handler kills the whole group; falls back to the PID when empty.
_ROUTE_LOOP_CHILD_PGID=""
# #646: deferred-final-banner-close handshake. Only populated when the
# caller passed --defer-final-banner-close AND the call reached the
# DONE-sentinel exit path (other exit reasons — no_done_sentinel, a failed
# call, signal — keep the legacy immediate
# stage_io_end behavior and leave these globals empty). Caller MUST invoke
# _route_loop_close_final_banner after emitting any post-loop operator
# output that needs to land inside the iter banner pair; it is a safe
# no-op when nothing was deferred.
_ROUTE_LOOP_FINAL_STAGE_ID=""
_ROUTE_LOOP_FINAL_KIND=""
_ROUTE_LOOP_FINAL_SEQ=""
_ROUTE_LOOP_FINAL_OUTPUT=""
_ROUTE_LOOP_FINAL_EXIT_CODE=""
_ROUTE_LOOP_FINAL_ITER=""
_ROUTE_LOOP_FINAL_TOKENS_IN=""
_ROUTE_LOOP_FINAL_TOKENS_OUT=""
_ROUTE_LOOP_FINAL_PENDING="false"

# Default no-op inter-turn hook — overridden via --inter-turn-hook FN
_route_loop_default_hook() { :; }

# Signal trap installer — kills child claude, emits terminated.signal event.
_route_loop_install_traps() {
    trap '_route_loop_on_signal SIGINT' INT
    trap '_route_loop_on_signal SIGTERM' TERM
}
_route_loop_clear_traps() {
    trap - INT TERM
}
_route_loop_on_signal() {
    # ADR-054 §7 (#2493): a repeat signal is ignored while this runs, never
    # handled inside it (on bash 5.2 that broke this handler off part-way).
    trap '' INT TERM
    local sig="$1"
    # Wave 15-G (#687): TERM the whole process group, then SIGKILL after a 1s
    # grace. The grace covers claude's normal cleanup; the KILL covers
    # trap-ignoring or wedged children. Falls back to the per-PID kill from
    # Wave 8 (#612) when the PGID is unknown (setsid unavailable AND the spawn
    # subshell did not capture a distinct PGID). Negative arg targets the
    # process group: `kill -- -PGID`.
    #
    # #905: the abort is SYNCHRONOUS — this handler does not return until the
    # child tree has actually been signalled-to-death. The previous design
    # detached the SIGKILL as `{ sleep 1 && kill -KILL; } &` and returned
    # immediately; route_to_model_loop (and its caller/driver) could then
    # unwind and exit while a TERM-ignoring claude was still alive, the backstop
    # KILL landing up to a second later — or never, if that orphaned backstop
    # was lost to the caller's own teardown. The result was orphaned claude
    # processes surviving an abort (the route-fast-abort-test leak, flaky under
    # load). Here the SIGKILL escalation runs in a *local* watchdog that we
    # reap, and we sweep the whole group before returning, so by the time the
    # loop returns 130 no process from this spawn is still running. Graceful
    # children still abort fast — they exit on TERM and `wait` returns before
    # the watchdog fires; only trap-ignoring children pay the full 1s grace.
    local _pid="${_ROUTE_LOOP_CHILD_PID:-}"
    local _pgid="${_ROUTE_LOOP_CHILD_PGID:-}"
    if [[ -n "$_pid" || -n "$_pgid" ]]; then
        local _wd=""
        if [[ -n "$_pgid" ]]; then
            kill -TERM -- "-$_pgid" 2>/dev/null || true
            { sleep 1 && kill -KILL -- "-$_pgid" 2>/dev/null || true; } &
            _wd=$!
        else
            kill -TERM "$_pid" 2>/dev/null || true
            { sleep 1 && kill -KILL "$_pid" 2>/dev/null || true; } &
            _wd=$!
        fi
        # Wait for the group leader: graceful children exit on TERM (fast);
        # trap-ignoring children are SIGKILLed by the watchdog at the grace.
        # Either way `wait` returns only once the leader has been reaped.
        [[ -n "$_pid" ]] && { wait "$_pid" 2>/dev/null || true; }
        # The leader exiting does NOT imply the group drained — claude may have
        # spawned children, or a `gtimeout`/`setsid` wrapper may outlive or
        # predecease it. Sweep the WHOLE group with a final synchronous SIGKILL
        # so no member survives (and so a leader that exited gracefully before
        # the watchdog fired doesn't leave siblings behind — the watchdog is
        # torn down next, so this sweep is the only guaranteed group kill in
        # that case). Then stand down + reap the watchdog so we never leave a
        # detached `sleep`/kill orphan behind.
        [[ -n "$_pgid" ]] && { kill -KILL -- "-$_pgid" 2>/dev/null || true; }
        [[ -n "$_pid" ]] && { kill -KILL "$_pid" 2>/dev/null || true; }
        if [[ -n "$_wd" ]]; then
            kill -KILL "$_wd" 2>/dev/null || true
            wait "$_wd" 2>/dev/null || true
        fi
    fi
    _ROUTE_LOOP_TERMINATED_REASON="signal"
    # #2029: record whether the abort could target a process GROUP or had to fall
    # back to the single PID. The two paths reach different processes — a group
    # kill sweeps the child's descendants, a PID kill does not — so which one ran
    # is the first thing anyone investigating a surviving child needs to know, and
    # nothing recorded it. Operationally useful in its own right: an abort that
    # could not isolate a group is weaker than the contract assumes.
    eb_emit_event "loop.terminated.signal" \
        "signal=$sig" \
        "pg_kill=$([[ -n "$_pgid" ]] && printf 'group' || printf 'pid_only')" \
        "iterations=${_ROUTE_LOOP_ITERATIONS}" 2>/dev/null || true
    return 130
}

# #1329: extract + sanitize the LAST COMMIT_SUMMARY marker from ONE iteration's
# result text. Returns a single control-char-free line (≤72 chars), or empty when
# the iteration emitted no marker. Parsing at the source (not accumulating raw
# result_text) is what makes _ROUTE_LOOP_ITER_SUMMARIES bounded and injection-safe.
_route_parse_commit_summary_line() {
    local text="${1:-}" out
    [[ -z "$text" ]] && { printf ''; return 0; }
    # #2460: a marker whose text is on the next line is read whole. #2649: by
    # the one reader build uses too (zb_commit_summary_v), its formatting aside.
    declare -F zb_commit_summary_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/reply-units.sh" 2>/dev/null || true
    out=""; declare -F zb_commit_summary_v >/dev/null 2>&1 && zb_commit_summary_v out "$text"
    [[ -z "$out" ]] && { printf ''; return 0; }
    out="$(printf '%s' "$out" \
        | LC_ALL=C tr -d '\000-\037\177' \
        | sed -E 's/^[[:space:]]*//; s/[[:space:]]*$//' \
        | cut -c1-72 || true)"
    printf '%s' "$out"
    return 0
}

# ─── #2139: the model call's step stream ──────────────────────────────────────
# The loop asks the CLI for `stream-json`: one JSON line per step, written as it
# happens. A call killed at its wall clock used to leave nothing — the `json`
# format prints its one envelope only at the end — so a timeout could not say
# what the model had been doing (#1844 run 36969128968: 12 empty captures).

# _route_stream_envelope_text — stdin: what the CLI printed; stdout: the call's
# final envelope. One jq pass reads JSON lines and pretty-printed JSON alike:
# the last `"type":"result"` object when the output is a step stream; the whole
# output when it is no stream (a plain envelope or text, as stubs and older CLIs
# print); nothing when the stream ended before a result (a killed call). The
# stream's init line names the CLI's version; it rides on the envelope as
# `cli_version` (#2639), in the same pass.
_route_stream_envelope_text() {
    local raw; raw="$(cat)"
    [[ -n "$raw" ]] || return 0
    local env
    if env="$(jq -sc '([.[] | objects | select(.type == "system" and .subtype == "init")
                        | .claude_code_version // empty | strings] | first) as $v
                      | if ([.[] | objects | select(has("type"))] | length) == 0 then "__PLAIN__"
                        else ([.[] | objects | select(.type == "result")] | last // "__NONE__")
                             | if type == "object" and $v != null then . + {cli_version: $v} else . end end' \
                <<< "$raw" 2>/dev/null)"; then
        case "$env" in
            '"__PLAIN__"') printf '%s' "$raw" ;;
            '"__NONE__"')  ;;
            *)             printf '%s\n' "$env" ;;
        esac
    else
        printf '%s' "$raw"   # not JSON at all: hand it on unchanged
    fi
}

# _route_stream_envelope <stream_file> <envelope_out> — the same, file to file.
_route_stream_envelope() {
    _route_stream_envelope_text 2>/dev/null < "$1" > "$2" || : > "$2"
}

# _route_stream_opened — stdin: a call's step stream; stdout: each path it read
# (Read) or searched (Grep's path — a file or a directory), one per line (#2464).
_route_stream_opened() {
    jq -Rr 'fromjson? | select(type == "object" and .type == "assistant")
        | .message.content[]? | select(.type == "tool_use")
        | if .name == "Read" then .input.file_path elif .name == "Grep" then .input.path else empty end
        | strings' 2>/dev/null || true
}

# _route_stream_progress <stream_file> — "<turns> <last_tool>" read from the
# stream: assistant messages so far, and the last tool the model called.
_route_stream_progress() {
    local stream="$1"
    [[ -s "$stream" ]] || { printf '0 '; return 0; }
    jq -rs '
        [ .[] | select(type == "object" and .type == "assistant") ] as $a
        | ([ $a[] | .message.content[]? | select(.type == "tool_use") | .name ] | last // "") as $t
        | "\($a | length) \($t)"
    ' "$stream" 2>/dev/null || printf '0 '
}

# route_to_model_loop <tier> <prompt_file> <cwd> ... — the loop below, and
# #2582 (ADR-054 §5): a loop that decided to call the model and then failed
# marks the failed call, however it failed — one mark, here.
route_to_model_loop() {
    _ROUTE_LOOP_CALLING=0
    declare -F _router_clear_call_failed_marker >/dev/null 2>&1 && _router_clear_call_failed_marker
    local _rtml_rc=0
    _route_to_model_loop_run "$@" || _rtml_rc=$?
    (( _rtml_rc != 0 && _ROUTE_LOOP_CALLING )) && _router_arm_call_failed_marker
    return "$_rtml_rc"
}
