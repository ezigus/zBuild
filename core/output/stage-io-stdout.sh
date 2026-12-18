#!/usr/bin/env bash
# core/output/stage-io-stdout.sh — the stdout destination: the input and
# output banners.
#
# Split from stage-io.sh, which sources it, to keep each file under 500 lines
# (ADR-065); moved as it was. Sourced library: inherits the caller's shell
# options and stage-io.sh's globals.

[[ -n "${_ZBUILD_STAGE_IO_STDOUT_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_IO_STDOUT_LOADED=1

# ─── _stage_io_stdout_begin — #481 input-phase banner emitter ─────────────────
# Emits only the input section of the split banner:
#   ── stage-io: <stage> [<kind>] seq=N input ──
#   <input head>
# No "end stage-io:" trailer — that fires at end-time. Honors the consumer-side
# artifact renderer dispatch (#470) when metadata.artifact is in the begin args
# — but since this helper doesn't have the merged metadata yet, we accept an
# optional artifact_id argument for that dispatch.
_stage_io_stdout_begin() {
    # #785: artifact_id was previously used to dispatch render_artifact on
    # the input side; renderer dispatch is now output-only and this
    # parameter is no longer read. Kept for API stability with callers that
    # already pass it.
    # shellcheck disable=SC2034
    local stage="$1" kind="$2" seq="$3" input="$4" artifact_id="${5:-}"

    local tail_lines
    tail_lines="$(template_stage_io_tail_lines "$stage" 2>/dev/null || true)"
    [[ -z "$tail_lines" ]] && tail_lines=40

    # #506: operator-banner input override. When set, the on-screen banner
    # uses this value as .input INSTEAD of the (potentially huge) raw prompt.
    # The persisted artifact record still receives the full prompt — only the
    # rendered banner body is substituted. Used by the review stage to show
    # a numstat file-change summary while the LLM still gets the full diff.
    # #785: artifact_id is no longer read on the input side (renderer dispatch
    # is output-only). The override body is plain text so it just flows
    # through _stage_io_head; no need to clear artifact_id.
    if [[ -n "${ZBUILD_ROUTER_BANNER_INPUT_OVERRIDE:-}" ]]; then
        input="${ZBUILD_ROUTER_BANNER_INPUT_OVERRIDE}"
    fi

    input="$(_stage_io_strip_ansi "$input")"

    # #492 v5: build a colored heading with right-aligned HH:MM:SS UTC.
    # Color application is ONLY here (fd-2 path); _stage_io_to_stdout
    # (gh_comment body assembler) remains plain-text by construction.
    # When the banner fd isn't a tty (file/pipe — tests, CI logs), strip ANSI
    # so existing substring assertions (token order: <prefix> <pad> <ts>)
    # see the literal prefix without intervening escapes.
    local _color="" _bold="" _dim="" _reset="" _light_blue=""
    if _stage_io_banner_use_color; then
        _color="$(_stage_color "$stage")"
        _bold="${BOLD:-}"; _dim="${DIM:-}"; _reset="${RESET:-}"
        # #499: structural ═ dividers in medium-weight LIGHT_BLUE.
        _light_blue="${LIGHT_BLUE:-}"
    fi
    local _ts _prefix_v _prefix_a
    _ts="$(_stage_io_now_short)"
    # #523: drop literal "stage-io:" label from the heading. The bracketed
    # [kind] token remains — it is load-bearing (renderer dispatch + integration
    # test grep). End-trailer keeps its "end stage-io:" prefix (closer aids
    # scrollback search; minimizes golden churn).
    _prefix_v="${stage} [${kind}] seq=${seq} input"
    # Colored prefix: colored bold stage name, plain rest.
    _prefix_a="${_color}${_bold}${stage}${_reset} [${kind}] seq=${seq} input"

    # #491 §v4 layer-2 fd contract: route ALL banner writes from this helper to
    # ${ZBUILD_STAGE_IO_FD:-2}. The caller-level redirect in stage_io_begin is
    # belt; this is suspenders — a caller that wraps the action in $(...) cannot
    # capture the banner into a string even if the caller-level redirect is
    # bypassed, because every printf below lands on fd 2 directly.
    {
        _stage_io_compose_banner "$_prefix_v" "$_prefix_a" "$_ts" "$_light_blue"
        printf '\n'
        local _persona="${ZBUILD_STAGE_IO_PERSONA:-}"
        if [[ "$_persona" == *:fallback ]]; then
            printf 'persona: none (fallback)\n'
        elif [[ -n "$_persona" ]]; then
            printf 'persona: %s\n' "$_persona"
        fi
        case "$kind" in
            llm)
                # #785: artifact-id renderer dispatch is OUTPUT-side only.
                # The INPUT to an LLM stage is the prompt — a text artifact,
                # not the structured response shape the renderer expects.
                # Dispatching render_plan_md on a prompt
                # mis-renders the embedded JSON schema literal and shunts the
                # OUTPUT CONTRACT into a "── llm comment ──" block. Always
                # pretty-print the input as plain text.
                _stage_io_head_with_hint "$input" "$tail_lines" "$stage" "$seq"
                ;;
            cycle)
                # #833: cycle INPUT is a pre-formatted feedback-edge digest
                # (plain text). Render head-with-hint like llm, but no artifact
                # renderer — the digest is already operator-ready.
                _stage_io_head_with_hint "$input" "$tail_lines" "$stage" "$seq"
                ;;
            command)
                _stage_io_render_command_argv "$input"
                ;;
            computed)
                printf 'in: %s\n' "$input"
                ;;
        esac
    } >&"${ZBUILD_STAGE_IO_FD:-2}"
    return 0
}

# ─── _stage_io_stdout_end <record_json> — #481 output-phase banner emitter ────
# Emits the output section + closing trailer of the split banner:
#   ── stage-io: <stage> [<kind>] seq=N output STATUS DUR ──
#   <output tail>
#   ── end stage-io: <stage> ──
_stage_io_stdout_end() {
    local record="$1"
    # #682: optional display label (e.g. "1.2"). When non-empty, replaces the
    # cardinal `seq=N` token on the banner heading. The artifact record's
    # `.seq` (and pairing logic) stays cardinal integer.
    local seq_label="${2:-}"
    local stage kind seq output exit_code duration_ms metadata
    stage="$(printf '%s' "$record" | jq -r '.stage')"
    kind="$(printf '%s' "$record" | jq -r '.kind')"
    seq="$(printf '%s' "$record" | jq -r '.seq')"
    # Use label for on-screen rendering; fall back to cardinal seq.
    local display_seq="${seq_label:-$seq}"
    output="$(printf '%s' "$record" | jq -r '.output')"
    exit_code="$(printf '%s' "$record" | jq -r '.exit_code // ""')"
    duration_ms="$(printf '%s' "$record" | jq -r '.duration_ms // ""')"
    metadata="$(printf '%s' "$record" | jq -c '.metadata // {}')"

    local tail_lines
    tail_lines="$(template_stage_io_tail_lines "$stage" 2>/dev/null || true)"
    [[ -z "$tail_lines" ]] && tail_lines=40

    local status; status="$(_stage_io_render_status "$kind" "$exit_code" "$metadata")"
    local dur;    dur="$(_stage_io_render_duration "$duration_ms")"

    output="$(_stage_io_strip_ansi "$output")"

    local _artifact_id
    _artifact_id="$(printf '%s' "$metadata" | jq -r '.artifact // empty' 2>/dev/null || true)"

    # #492 v5: color the status icon (✓/✗) and right-align ts + dur on heading.
    # #499: structural ═ dividers in LIGHT_BLUE on the output-heading line; the
    # end-trailer keeps the lighter ── (rc-colored per #492).
    local _color="" _bold="" _dim="" _reset="" _green="" _red="" _light_blue=""
    if _stage_io_banner_use_color; then
        _color="$(_stage_color "$stage")"
        _bold="${BOLD:-}"; _dim="${DIM:-}"; _reset="${RESET:-}"
        _green="${GREEN:-}"; _red="${RED:-}"
        _light_blue="${LIGHT_BLUE:-}"
    fi
    local _ts _prefix_v _prefix_a _icon _icon_color _end_color _status_color
    _ts="$(_stage_io_now_short)"
    # Status colorization: OK=green, FAIL=red. Icon (✓/✗) is placed on the
    # end-trailer line, NOT on the output heading — that keeps the legacy
    # substring "seq=N output OK <dur>" intact for existing assertions.
    if [[ "$status" == "OK" ]]; then
        _icon='✓'; _icon_color="$_green"; _status_color="$_green"
    else
        _icon='✗'; _icon_color="$_red"; _status_color="$_red"
    fi
    # rc-colored end trailer: green when no exit_code or exit_code==0 (LLM kind
    # has no exit_code — treat as OK); red otherwise. Mirrors status above.
    if [[ -z "$exit_code" || "$exit_code" == "0" ]]; then
        [[ "$status" == "OK" ]] && _end_color="$_green" || _end_color="$_red"
    else
        _end_color="$_red"
    fi
    # #523: drop literal "stage-io:" label from the heading (see input-banner
    # comment above). End-trailer prefix retained at L1049.
    _prefix_v="${stage} [${kind}] seq=${display_seq} output ${status} ${dur}"
    _prefix_a="${_color}${_bold}${stage}${_reset} [${kind}] seq=${display_seq} output ${_status_color}${status}${_reset} ${dur}"

    # #491 §v4 layer-2 fd contract: route ALL banner writes from this helper to
    # ${ZBUILD_STAGE_IO_FD:-2}. Mirrors _stage_io_stdout_begin; see comment there.
    {
        _stage_io_compose_banner "$_prefix_v" "$_prefix_a" "$_ts" "$_light_blue"
        printf '\n'
        case "$kind" in
            llm)
                if [[ -n "$_artifact_id" ]]; then
                    local _rendered_output
                    _rendered_output="$(render_artifact "$_artifact_id" "$output" 2>/dev/null)"
                    _stage_io_tail_with_hint "$_rendered_output" "$tail_lines" "$stage" "$seq"
                else
                    local _pretty_out
                    _pretty_out="$(_stage_io_pretty_print "$output")"
                    _stage_io_tail_with_hint "$_pretty_out" "$tail_lines" "$stage" "$seq"
                fi
                ;;
            command)
                local _pretty_cmd_out
                _pretty_cmd_out="$(_stage_io_pretty_print "$output")"
                _stage_io_tail_with_hint "$_pretty_cmd_out" "$tail_lines" "$stage" "$seq"
                printf '── exit: %s ──\n' "${exit_code:-?}"
                ;;
            computed)
                printf 'out: %s\n' "$output"
                ;;
            cycle)
                # #833: cycle OUTPUT is the termination-predicate eval +
                # health score (pre-formatted plain text). Reuse the llm
                # no-artifact body; NO `── exit: ──` line (cycles have no
                # command-style exit code).
                local _pretty_cyc_out
                _pretty_cyc_out="$(_stage_io_pretty_print "$output")"
                _stage_io_tail_with_hint "$_pretty_cyc_out" "$tail_lines" "$stage" "$seq"
                ;;
        esac
        # #499: end-trailer keeps the lighter ── close (rc-colored per #492).
        printf '%b── end stage-io: %s %s ──%b\n' "$_end_color" "$stage" "$_icon" "$_reset"
    } >&"${ZBUILD_STAGE_IO_FD:-2}"
    return 0
}

# ─── _stage_io_to_stdout <record_json> — renders stage-io capture to stdout ──
_stage_io_to_stdout() {
    local record="$1"
    local stage kind seq input output exit_code duration_ms metadata
    stage="$(printf '%s' "$record" | jq -r '.stage')"
    kind="$(printf '%s' "$record" | jq -r '.kind')"
    seq="$(printf '%s' "$record" | jq -r '.seq')"
    input="$(printf '%s' "$record" | jq -r '.input')"
    output="$(printf '%s' "$record" | jq -r '.output')"
    exit_code="$(printf '%s' "$record" | jq -r '.exit_code // ""')"
    duration_ms="$(printf '%s' "$record" | jq -r '.duration_ms // ""')"
    metadata="$(printf '%s' "$record" | jq -c '.metadata // {}')"

    local tail_lines
    tail_lines="$(template_stage_io_tail_lines "$stage" 2>/dev/null || true)"
    [[ -z "$tail_lines" ]] && tail_lines=40

    local status; status="$(_stage_io_render_status "$kind" "$exit_code" "$metadata")"
    local dur; dur="$(_stage_io_render_duration "$duration_ms")"

    # Header
    local status_field=""
    [[ -n "$status" ]] && status_field=" ${status}"
    # #523: drop "stage-io:" prefix from gh_comment renderer header for
    # banner/comment schema symmetry (the bracketed [kind] token + stage are
    # the load-bearing pieces; closer trailer at L1144 unchanged).
    printf '── %s [%s] seq=%s%s %s ──\n' "$stage" "$kind" "$seq" "$status_field" "$dur"

    # Sanitize input/output: strip ANSI/CSI escape sequences before they
    # reach the operator's terminal. Captured LLM responses and command
    # output can contain xterm control codes (notably bracketed-paste-mode
    # \e[200~/\e[201~) that hose the shell prompt and can cause subsequent
    # terminal content to be interpreted as pasted-and-executed commands.
    # Strip before everything else so pretty-print's JSON sniffer can't be
    # fooled by leading escapes either.
    input="$(_stage_io_strip_ansi "$input")"
    output="$(_stage_io_strip_ansi "$output")"

    case "$kind" in
        llm)
            printf '── input ──\n'
            # #785: artifact-id renderer dispatch is OUTPUT-side only. The
            # INPUT to an LLM stage is the prompt — a text artifact, not the
            # structured response shape the renderer expects. Pretty-print
            # input as text so the operator sees the prompt verbatim, not a
            # mis-rendered JSON-schema split. Output-side reads metadata.artifact
            # below.
            _stage_io_head "$input" "$tail_lines"
            printf '\n── output ──\n'
            local _artifact_id
            _artifact_id="$(printf '%s' "$metadata" | jq -r '.artifact // empty' 2>/dev/null || true)"
            # ADR-027 (#483): symmetric output-side dispatch. When the producer
            # plugin tagged the capture with metadata.artifact (e.g. plan,
            # review), route the output through the renderer registry so the
            # producer's OWN banner shows markdown instead of raw JSON. The
            # #470 wave only handled the input side (consumer-facing). Falls
            # through to the pretty-print branch on unknown id (render_artifact
            # passthrough + stage.io.render.fallback event).
            if [[ -n "$_artifact_id" ]]; then
                local _rendered_output
                _rendered_output="$(render_artifact "$_artifact_id" "$output" 2>/dev/null)"
                _stage_io_tail "$_rendered_output" "$tail_lines"
            else
                # Pretty-print JSON outputs so a 4KB minified response renders as
                # a readable indented block instead of one giant line. Falls back
                # to the raw text when the content isn't JSON.
                local _pretty_out
                _pretty_out="$(_stage_io_pretty_print "$output")"
                _stage_io_tail "$_pretty_out" "$tail_lines"
            fi
            printf '\n'
            ;;
        command)
            printf '── input ──\n'
            _stage_io_render_command_argv "$input"
            printf '── output ──\n'
            # Command output is typically free-form text (gh issue body, git
            # output) but occasionally JSON (gh ... --json). Pretty-print
            # opportunistically.
            local _pretty_cmd_out
            _pretty_cmd_out="$(_stage_io_pretty_print "$output")"
            _stage_io_tail "$_pretty_cmd_out" "$tail_lines"
            printf '\n── exit: %s ──\n' "${exit_code:-?}"
            ;;
        computed)
            printf 'in: %s\nout: %s\n' "$input" "$output"
            ;;
        cycle)
            # #833: cycle banners route to fd-2 only (never gh_comment), so
            # this renderer is never reached for kind=cycle in production.
            # Provide a plain input/output symmetry arm for completeness so a
            # direct caller (or future dest) renders the digest + predicate
            # text verbatim.
            printf '── input ──\n'
            _stage_io_head "$input" "$tail_lines"
            printf '\n── output ──\n'
            _stage_io_tail "$output" "$tail_lines"
            printf '\n'
            ;;
    esac

    printf '── end stage-io: %s ──\n' "$stage"
    return 0
}
