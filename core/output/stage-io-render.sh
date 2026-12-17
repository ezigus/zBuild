#!/usr/bin/env bash
# core/output/stage-io-render.sh — how a capture is rendered: its status,
# duration and argv, ANSI stripped, JSON pretty-printed, head and tail with a
# hint, and the banner's pieces.
#
# Split from stage-io.sh, which sources it, to keep each file under 500 lines
# (ADR-076); moved as it was. Sourced library: inherits the caller's shell
# options and stage-io.sh's globals.

[[ -n "${_ZBUILD_STAGE_IO_RENDER_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_IO_RENDER_LOADED=1

# ─── _stage_io_render_status — derive OK/FAIL/empty indicator ────────────────
# Args: <kind> <exit_code> <metadata_json>
# Prints "OK" or "FAIL". LLM kind defaults to OK; only renders FAIL when
# metadata.error is set.
_stage_io_render_status() {
    local kind="$1" exit_code="$2" metadata_json="$3"
    case "$kind" in
        command)
            if [[ "$exit_code" == "0" ]]; then printf 'OK'
            else printf 'FAIL'
            fi
            ;;
        llm)
            local has_err
            has_err="$(printf '%s' "$metadata_json" | jq -r 'if has("error") then "1" else "0" end' 2>/dev/null || printf '0')"
            if [[ "$has_err" == "1" ]]; then printf 'FAIL'
            else printf 'OK'
            fi
            ;;
        computed)
            printf 'OK'
            ;;
        cycle)
            # #833: cycle boundary banners have no exit-code / error semantics
            # at the banner layer — termination evidence lives in the OUTPUT
            # body. Status icon is always OK.
            printf 'OK'
            ;;
    esac
}

# ─── _stage_io_render_duration — duration_ms → "N.Ns" or "-" ─────────────────
_stage_io_render_duration() {
    local ms="$1"
    if [[ -z "$ms" || "$ms" == "null" ]]; then printf -- '-'; return; fi
    awk -v m="$ms" 'BEGIN{printf "%.1fs", m/1000}'
}

# ─── _stage_io_render_command_argv — human-readable argv for command-kind ────
# Input: the .input field of a command-kind record (printf '%q '-encoded argv
# emitted by run_captured_command). The %q encoding round-trips through the
# shell but surfaces ugly $'...' ANSI-C quoting and \-escapes when shown raw.
# This helper decodes back to argv and re-renders with shell-friendly but
# human-readable quoting: simple identifiers bare, anything with whitespace or
# shell metacharacters single-quoted with embedded newlines kept as real
# newlines (so multi-line --jq filters render readably). For multi-line args,
# subsequent lines get a 2-space hanging indent so the structure is visually
# clear even when the prompt and arg blur together.
#
# Safety note: `eval "set -- $input"` is safe because $input came from our
# own run_captured_command's printf '%q' — that produces shell-literal
# escapes, not interpretable expressions. We are NOT eval'ing user input.
# Falls back to printing the raw input if decoding fails for any reason.
_stage_io_render_command_argv() {
    local input="$1"
    # Decode in a subshell so a malformed input can't corrupt the caller's
    # positional parameters or environment.
    local decoded_argv_count=0
    if ! eval "set -- $input" 2>/dev/null; then
        printf '$ %s\n' "$input"
        return 0
    fi
    decoded_argv_count=$#
    if [[ $decoded_argv_count -eq 0 ]]; then
        printf '$ %s\n' "$input"
        return 0
    fi

    printf '$ '
    local i=0 arg
    for arg in "$@"; do
        i=$((i + 1))
        # Separator (space after first arg)
        [[ $i -gt 1 ]] && printf ' '
        # Render rule:
        #   - empty string -> ''
        #   - plain word (alphanumeric, ., /, -, _, =, :, ,, @, +, %) -> bare
        #   - everything else -> single-quoted; embedded single quotes
        #     become '\'' (close, escape, reopen). Real newlines inside the
        #     single quotes stay as real newlines for visual readability;
        #     continuation lines get a 2-space hang indent.
        if [[ -z "$arg" ]]; then
            printf "''"
        elif [[ "$arg" =~ ^[A-Za-z0-9._/@:,=+%-]+$ ]]; then
            printf '%s' "$arg"
        else
            # Single-quote with embedded-quote escape and hang indent for
            # any continuation lines.
            local quoted="${arg//\'/\'\\\'\'}"
            # Hang indent: every \n in the value gets a 2-space prefix after.
            quoted="${quoted//$'\n'/$'\n'  }"
            printf "'%s'" "$quoted"
        fi
    done
    printf '\n'
}

# ─── _stage_io_strip_ansi — remove ANSI/CSI escape sequences ────────────────
# Captured LLM responses and command outputs (gh, git, anything that detects
# a tty) can contain ANSI escape sequences that hose the operator's terminal
# when echoed back through the banner. The xterm bracketed-paste-mode-start
# code (`\e[200~`) is particularly nasty: once received, the terminal treats
# everything after as pasted-input until it sees the matching end code,
# which corrupts the shell prompt and may execute lines as commands.
#
# Strips:
#   - CSI: ESC [ <params> <final>, where params is [0-9;?]* and final is a
#     letter or `~` (covers the BPM markers \e[200~ / \e[201~).
#   - Bare ESC followed by a single character (OSC, single-shift, etc.).
# Leaves real newlines, tabs, and other printable content alone.
#
# Always emits content on stdout; never errors. Safe to use on any captured
# string field.
_stage_io_strip_ansi() {
    local content="$1"
    # Use sed with the GNU/BSD-common ERE form. \x1b is the ESC character.
    # Two passes: first strip CSI (ESC [ ... <letter|~>), then strip any
    # remaining bare-ESC sequences (ESC <char>).
    # #830: LC_ALL=C so sed processes raw bytes. Without it, BSD sed aborts
    # with "RE error: illegal byte sequence" on any non-UTF-8 byte (binary
    # fragments embedded in captured LLM/command output). Helper is called
    # from multiple paths so inline prefix is safer than caller-side env.
    printf '%s' "$content" | LC_ALL=C sed -E $'s/\x1b\\[[0-9;?]*[a-zA-Z~]//g; s/\x1b.//g'
}

# ─── _stage_io_pretty_print — pretty-print JSON, pass through otherwise ─────
# LLM outputs and some command outputs (gh --json) are JSON; minified, they
# render as one ~4KB line that scrolls off-screen and is unreadable. When the
# content parses as JSON (after stripping optional ```json … ``` fences),
# reformat through `jq .` for indented multi-line output. Otherwise return
# the original text unchanged. Always returns content on stdout; jq's
# "couldn't parse" error and the fallback are silenced.
_stage_io_pretty_print() {
    local content="$1"
    # Cheap precheck — only attempt jq on content that starts with { or [
    # (post leading whitespace). Avoids the cost of jq -e for plain prose.
    local trimmed="${content#"${content%%[![:space:]]*}"}"
    [[ "$trimmed" != \{* && "$trimmed" != \[* ]] && {
        # Strip a ```json … ``` wrapper if that's the only thing keeping it
        # from parsing (the plan plugin's response sometimes has these).
        if [[ "$trimmed" == '```json'* || "$trimmed" == '```'* ]]; then
            content="$(printf '%s' "$content" \
                | sed 's/^[[:space:]]*```json[[:space:]]*//' \
                | sed 's/^[[:space:]]*```[[:space:]]*//' \
                | sed 's/[[:space:]]*```[[:space:]]*$//')"
            trimmed="${content#"${content%%[![:space:]]*}"}"
            [[ "$trimmed" != \{* && "$trimmed" != \[* ]] && { printf '%s' "$content"; return 0; }
        else
            printf '%s' "$content"; return 0
        fi
    }
    # Try to pretty-print. On failure (invalid JSON despite starting with
    # {/[) fall back to the original text.
    local pretty
    if pretty="$(printf '%s' "$content" | jq . 2>/dev/null)"; then
        printf '%s' "$pretty"
    else
        printf '%s' "$content"
    fi
}

# ─── _stage_io_tail — last N lines of input string ───────────────────────────
# Appends trailing newline so the next section divider (── … ──) starts on its
# own line, even when the original content lacked a final newline.
_stage_io_tail() {
    local content="$1" n="$2"
    printf '%s\n' "$content" | tail -n "$n"
}

# ─── _stage_io_head — first N lines of input string ──────────────────────────
# Appends trailing newline so the next section divider (── … ──) starts on its
# own line, even when the original content lacked a final newline.
_stage_io_head() {
    local content="$1" n="$2"
    # mapfile, not `| head -n`: head exits at line n while printf is still
    # writing, and this lib inherits the caller's `set -euo pipefail`
    # (runner.sh:5 -> cycle-orchestrator.sh:53 -> here), so the SIGPIPE would
    # abort the run mid-banner (#1886).
    local -a _lines=()
    mapfile -t -n "$n" _lines <<< "$content"
    # `if`, not `(( )) &&`: the arithmetic form's exit status is the last command
    # in the && list, so an empty array makes the whole line non-zero and leans on
    # version-specific `set -e` behaviour. (Measured: it does not abort on bash 5.3,
    # and mapfile <<< always yields >=1 element so the branch is unreachable — this
    # is for clarity and portability, not a live bug.)
    if (( ${#_lines[@]} )); then
        printf '%s\n' "${_lines[@]}"
    fi
}

# ─── _stage_io_truncation_hint <total> <shown> <stage> <seq> ─────────────────
# (#492) Emit "↪ [<remaining> more lines · full at <path>]" when content was
# truncated. When stage/seq omitted (no deterministic path), skips path portion.
# Always prints with a leading newline so it visually separates from content.
_stage_io_truncation_hint() {
    local total="$1" shown="$2" stage="${3:-}" seq="${4:-}"
    [[ "$total" -le "$shown" ]] && return 0
    local remaining=$(( total - shown ))
    local state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
    if [[ -n "$stage" && -n "$seq" ]]; then
        local path="$state_dir/artifacts/stage-io/${stage}-${seq}.json"
        printf '↪ [%d more lines · full at %s]\n' "$remaining" "$path"
    else
        printf '↪ [%d more lines]\n' "$remaining"
    fi
}

# ─── _stage_io_head_with_hint <content> <n> [<stage> <seq>] ──────────────────
# Like _stage_io_head, plus a truncation hint when wc -l > n.
_stage_io_head_with_hint() {
    local content="$1" n="$2" stage="${3:-}" seq="${4:-}"
    local -a _all=()
    mapfile -t _all <<< "$content"
    local total="${#_all[@]}"
    # Slice the array we already built rather than re-reading $content in
    # _stage_io_head — one pass over a banner that can be large.
    if (( total )); then
        printf '%s\n' "${_all[@]:0:$n}"
    fi
    _stage_io_truncation_hint "$total" "$n" "$stage" "$seq"
}

# ─── _stage_io_tail_with_hint <content> <n> [<stage> <seq>] ──────────────────
# Like _stage_io_tail, plus a truncation hint when wc -l > n.
_stage_io_tail_with_hint() {
    local content="$1" n="$2" stage="${3:-}" seq="${4:-}"
    local -a _all=()
    mapfile -t _all <<< "$content"
    local total="${#_all[@]}"
    # tail reads all input, so it never signals the writer — the pipe is safe
    # here; only the head side of this pair was the hazard (#1886).
    printf '%s\n' "$content" | tail -n "$n"
    _stage_io_truncation_hint "$total" "$n" "$stage" "$seq"
}

# ─── _stage_io_banner_use_color (#492) ───────────────────────────────────────
# Decide whether to emit ANSI color in banner output. Returns 0 (true) when
# colors should render, 1 (false) when they should be stripped. Used by
# _stage_io_stdout_begin/_end so a banner being captured to a non-tty fd
# (file, pipe — common in tests and CI logs) renders as plain text without
# ANSI escapes interleaving with substring assertions.
#
# Rules (in order):
#   - NO_COLOR set                                 → no color
#   - FORCE_COLOR=1                                → color (overrides tty)
#   - ZBUILD_STAGE_IO_FORCE_COLOR=1                → color (test/golden pin)
#   - banner fd (ZBUILD_STAGE_IO_FD, default 2) is a tty → color
#   - otherwise                                    → no color
_stage_io_banner_use_color() {
    [[ -n "${NO_COLOR:-}" ]] && return 1
    # ZBUILD_STAGE_IO_FORCE_COLOR is the banner-specific opt-in (test/golden
    # pin). FORCE_COLOR alone is NOT enough — it only populates the helpers
    # palette; the banner fd's tty-ness still gates whether colors interleave
    # with the operator-visible stream, since callers commonly capture banners
    # to files for grep-based assertions.
    [[ "${ZBUILD_STAGE_IO_FORCE_COLOR:-0}" == "1" ]] && return 0
    local fd="${ZBUILD_STAGE_IO_FD:-2}"
    if [[ -t "$fd" ]] 2>/dev/null; then
        return 0
    fi
    return 1
}

# ─── _stage_io_dashes <n> — emit n × ─ (horizontal-bar U+2500) ───────────────
# Empty when n <= 0. Light divider — used by the end-trailer ("── end stage-io
# ──") for a softer close than the heavy I/O banner header.
_stage_io_dashes() {
    local n="${1:-0}"
    [[ "$n" -le 0 ]] && return 0
    local dashes
    printf -v dashes '%*s' "$n" ''
    printf '%s' "${dashes// /─}"
}

# ─── _stage_io_heavy_dashes <n> — emit n × ═ (double-bar U+2550, #499) ───────
# Medium-weight divider used in the I/O banner header (begin + end output line
# headings). The three-tier visual hierarchy is: ═ LIGHT_BLUE structural / ─
# rc-colored closer / stage-name BLUE+BOLD identity (ADR-015 §v5 / #499).
_stage_io_heavy_dashes() {
    local n="${1:-0}"
    [[ "$n" -le 0 ]] && return 0
    local dashes
    printf -v dashes '%*s' "$n" ''
    printf '%s' "${dashes// /═}"
}

# ─── _stage_io_compose_banner — assemble heading with right-aligned timestamp ─
# Args: <prefix_visible> <prefix_with_ansi> <timestamp_str> [<divider_color>]
# Strategy:
#   visible_text = "═══ <prefix_visible> ═══ ... ═══ HH:MM:SS UTC ═══"
#   width        = _term_width
#   pad          = width - len(prefix) - len(ts) - bookend chars
# When pad <= 2 (terminal < 70 cols), degrade to the legacy format: just emit
# the prefix without timestamp / right-alignment.
#
# #499: I/O banner header dividers use the medium-weight ═ (U+2550) glyph,
# wrapped in LIGHT_BLUE when colored. Bookends and the right-pad run use the
# same glyph for visual consistency. Each ═ run is wrapped individually so
# the COLOR escape goes around the divider, never inside the asserted prefix
# substring ("<stage> [...] seq=N <input|output>"; #523 dropped the "stage-io:"
# prefix that previously preceded the stage name). The end-trailer
# (── end stage-io ──) keeps the lighter ─ via a separate emitter — see
# _stage_io_stdout_end's printf.
#
# Prints the assembled line (no trailing newline) on stdout. Color escapes
# pass through unchanged via the *_with_ansi* prefix.
_stage_io_compose_banner() {
    local prefix_visible="$1" prefix_ansi="$2" ts="$3" divider_color="${4:-}"
    local width
    width="$(_term_width)"
    # Bookend layout: `══ <prefix> ` + dashes + ` <ts> ══`
    # Fixed glyph cost: "══ " (3) + " " (1) + " " (1) + " ══" (3) = 8 visible cols.
    local fixed=8
    local pad=$(( width - ${#prefix_visible} - ${#ts} - fixed ))
    local _reset=""
    [[ -n "$divider_color" ]] && _reset="${RESET:-}"
    if [[ "$pad" -le 2 ]]; then
        # Degraded: heavy bookends only, no timestamp / right-alignment.
        printf '%b══%b %b %b══%b' "$divider_color" "$_reset" "$prefix_ansi" "$divider_color" "$_reset"
        return 0
    fi
    local dashes
    dashes="$(_stage_io_heavy_dashes "$pad")"
    # Each ═ run wrapped in (divider_color … reset). Prefix carries its own
    # color escapes via prefix_ansi. Substring invariant: tokens inside
    # prefix_visible remain byte-identical to v4.
    printf '%b══%b %b %b%s%b %s %b══%b' \
        "$divider_color" "$_reset" \
        "$prefix_ansi" \
        "$divider_color" "$dashes" "$_reset" \
        "$ts" \
        "$divider_color" "$_reset"
}
