#!/usr/bin/env bash
# core/output/stage-io-dest.sh — the file and GitHub-comment destinations,
# and the outbound redaction a comment goes through.
#
# Split from stage-io.sh, which sources it, to keep each file under 500 lines
# (ADR-076); moved as it was. Sourced library: inherits the caller's shell
# options and stage-io.sh's globals.

[[ -n "${_ZBUILD_STAGE_IO_DEST_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_IO_DEST_LOADED=1
# zbuild_engine_tmpdir (the comment's body file) is helpers.sh's; stage-io.sh
# has loaded it, and a file that calls it says where it comes from.
# shellcheck source=../../scripts/lib/helpers.sh
[[ -n "${_ZBUILD_HELPERS_LOADED:-}" ]] || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/helpers.sh"

# ─── _stage_io_to_file <stage> <seq> <record_json> ───────────────────────────
# Writes the record to ${ZBUILD_STATE_DIR}/artifacts/stage-io/<stage>-<seq>.json
# atomically. Prints the resulting path on stdout so the caller can include it
# in the stage.io.captured event payload.
_stage_io_to_file() {
    local stage="$1" seq="$2" record="$3"
    local state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
    local io_dir="$state_dir/artifacts/stage-io"
    mkdir -p "$io_dir" || { error "_stage_io_to_file: cannot create $io_dir"; return 1; }
    local path="$io_dir/${stage}-${seq}.json"
    if ! printf '%s\n' "$record" | atomic_write "$path"; then
        error "_stage_io_to_file: atomic_write failed for $path"
        return 1
    fi
    printf '%s' "$path"
    return 0
}

# ─── _stage_io_byte_len <string> — byte length (UTF-8 safe) ──────────────────
# Char count via ${#s} is multi-byte aware under UTF-8 locales; the GitHub
# comment limit (65_536) is in BYTES. Force LC_ALL=C so ${#s} counts bytes.
_stage_io_byte_len() {
    local LC_ALL=C
    local s="$1"
    printf '%s' "${#s}"
}

# ─── _stage_io_redact_outbound <content> ─────────────────────────────────────
# Outputs redacted content to stdout, returns 0 on success, 1 on redactor failure.
# Pass-through when no scope manifest is present (e.g. intake before scope bound).
_stage_io_redact_outbound() {
    local content="$1"
    local state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
    local manifest="$state_dir/scope-manifest.md"
    if [[ ! -s "$manifest" ]]; then
        printf '%s' "$content"
        return 0
    fi
    local tmp_in tmp_out
    tmp_in="$(mktemp "$(zbuild_engine_tmpdir)/zbio-in.XXXXXX" 2>/dev/null)" || { return 1; }
    tmp_out="$(mktemp "$(zbuild_engine_tmpdir)/zbio-out.XXXXXX" 2>/dev/null)" || { rm -f "$tmp_in"; return 1; }
    # Cleanup on every return path including SIGPIPE, with the paths expanded now
    # (the locals are gone when it fires); it clears itself so it fires only here.
    # shellcheck disable=SC2064
    trap "rm -f '$tmp_in' '$tmp_out'; trap - RETURN" RETURN
    printf '%s' "$content" > "$tmp_in"
    if apply_scope_redaction "$tmp_in" "$tmp_out" "$manifest" "" "0" >/dev/null 2>&1; then
        cat "$tmp_out"
        return 0
    fi
    return 1
}

# ─── _stage_io_to_gh_comment <record_json> ───────────────────────────────────
# #492 v5 color-asymmetry note: color escapes are emitted only in
# `_stage_io_stdout_begin` / `_stage_io_stdout_end` (fd-2 path). The
# `_stage_io_to_stdout` renderer (used here to assemble the gh_comment body)
# remains plain-text by construction so the comment posted to GitHub never
# contains ANSI escapes. Do not add color to `_stage_io_to_stdout` without
# stripping it back out here.
#
# #491 §v4 fd-asymmetry note: the stdout-destination banner writes to fd
# ${ZBUILD_STAGE_IO_FD:-2} (stderr by default — never captured by $()), but the
# gh_comment renderer builds its body via $() capture of _stage_io_to_stdout
# (fd 1). This is intentional: the gh_comment body is *content* that must be
# assembled as a string for the GitHub API call, whereas the stdout-banner is
# *operator-visible logging* that must survive callers wrapping the action in
# $(). Do not collapse this asymmetry — moving the gh_comment renderer to fd 2
# would make the body unavailable for the gh CLI invocation. See ADR-015 §v4.
_stage_io_to_gh_comment() {
    local record="$1"

    # Silent skips — mirror destinations.sh
    if [[ -z "${ZBUILD_ISSUE:-}" || "${ZBUILD_ISSUE}" == "0" ]]; then
        return 0
    fi
    local toggle="${ZBUILD_OUTPUT_GH_COMMENT:-1}"
    [[ "$toggle" == "0" ]] && return 0

    local stage kind seq input output exit_code duration_ms metadata
    stage="$(printf '%s' "$record" | jq -r '.stage')"
    kind="$(printf '%s' "$record" | jq -r '.kind')"
    seq="$(printf '%s' "$record" | jq -r '.seq')"
    input="$(printf '%s' "$record" | jq -r '.input')"
    output="$(printf '%s' "$record" | jq -r '.output')"
    exit_code="$(printf '%s' "$record" | jq -r '.exit_code // ""')"
    duration_ms="$(printf '%s' "$record" | jq -r '.duration_ms // ""')"
    metadata="$(printf '%s' "$record" | jq -c '.metadata // {}')"

    local status; status="$(_stage_io_render_status "$kind" "$exit_code" "$metadata")"
    local dur; dur="$(_stage_io_render_duration "$duration_ms")"

    # Apply outbound redaction (output first, then input) — BEFORE truncate.
    # LLM kind always redacts; command/computed honor template_stage_io_redact.
    local skip_redact=0
    if [[ "$kind" != "llm" ]]; then
        local redact_pref
        redact_pref="$(template_stage_io_redact "$stage" 2>/dev/null || true)"
        [[ "$redact_pref" == "false" ]] && skip_redact=1
    fi

    local r_output="$output" r_input="$input"
    if [[ "$skip_redact" -eq 0 ]]; then
        if ! r_output="$(_stage_io_redact_outbound "$output")"; then
            eb_emit_event "stage.io.error" "stage=$stage" "reason=redaction_failed" 2>/dev/null || true
            return 0
        fi
        if ! r_input="$(_stage_io_redact_outbound "$input")"; then
            eb_emit_event "stage.io.error" "stage=$stage" "reason=redaction_failed" 2>/dev/null || true
            return 0
        fi
    fi

    # Build inner rendered text — reuse stdout renderer shape, but using
    # the already-redacted input/output. Construct a synthetic record that
    # carries the redacted strings.
    # #2592 (ADR-054): the input carries the whole prompt, so the strings reach
    # jq through files, never as arguments — as stage_io_end does (#1801).
    local rendered_record _rr_in _rr_out _rr_d
    zbuild_engine_tmpdir_v _rr_d 2>/dev/null || _rr_d="${TMPDIR:-/tmp}"
    _rr_in="$(mktemp "$_rr_d/zbuild-ghc-in.XXXXXX")" && _rr_out="$(mktemp "$_rr_d/zbuild-ghc-out.XXXXXX")" || return 0
    printf '%s' "$r_input" > "$_rr_in"; printf '%s' "$r_output" > "$_rr_out"
    rendered_record="$(jq -c --rawfile i "$_rr_in" --rawfile o "$_rr_out" '.input = $i | .output = $o' <<< "$record")"
    rm -f "$_rr_in" "$_rr_out"
    local rendered_body
    rendered_body="$(_stage_io_to_stdout "$rendered_record" 2>/dev/null)"

    # Build the comment body:
    # <details><summary>OK stage: <id> (<kind>, <dur>)</summary>
    # ```
    # <rendered_body>
    # ```
    # </details>
    local summary_status=""
    [[ -n "$status" ]] && summary_status="${status} "
    local artifact_path
    artifact_path="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}/artifacts/stage-io/${stage}-${seq}.json"

    # Compose initial body
    local body
    body="$(printf '<details><summary>%sstage: %s (%s, %s)</summary>\n\n```\n%s\n```\n</details>\n' \
        "$summary_status" "$stage" "$kind" "$dur" "$rendered_body")"

    # Truncate if > 60_000 bytes by trimming the rendered output portion.
    # GitHub's hard limit is 65_536 BYTES (not chars); use byte-length helper so
    # multi-byte UTF-8 content is sized correctly under any locale.
    local max=60000
    if [[ $(_stage_io_byte_len "$body") -gt $max ]]; then
        local orig_bytes
        orig_bytes="$(_stage_io_byte_len "$output")"
        local trunc_marker
        trunc_marker="$(printf '\n[truncated — see %s for full %d-byte capture]' "$artifact_path" "$orig_bytes")"
        # Conservative: keep the header/input intact; shrink the rendered body's tail.
        # Strategy: rebuild with progressively shorter trailing slice of rendered_body
        # until under cap, then re-wrap.
        local overhead_template
        overhead_template="$(printf '<details><summary>%sstage: %s (%s, %s)</summary>\n\n```\n\n```\n</details>\n' \
            "$summary_status" "$stage" "$kind" "$dur")"
        local overhead_len marker_len
        overhead_len="$(_stage_io_byte_len "$overhead_template")"
        marker_len="$(_stage_io_byte_len "$trunc_marker")"
        local room=$(( max - overhead_len - marker_len ))
        [[ $room -lt 0 ]] && room=0
        # Byte-accurate slice (head -c counts bytes regardless of locale).
        # iconv -c strips invalid UTF-8 sequences that would result from cutting
        # mid-codepoint, ensuring GitHub API accepts the body. If iconv is
        # unavailable (empty result), fall back to the raw bytewise slice.
        local trimmed_rendered raw_slice
        raw_slice="${rendered_body:0:$room}"
        trimmed_rendered="$(printf '%s' "$raw_slice" | iconv -c -f UTF-8 -t UTF-8 2>/dev/null)"
        if [[ -z "$trimmed_rendered" && -n "$raw_slice" ]]; then
            trimmed_rendered="$raw_slice"
        fi
        body="$(printf '<details><summary>%sstage: %s (%s, %s)</summary>\n\n```\n%s%s\n```\n</details>\n' \
            "$summary_status" "$stage" "$kind" "$dur" "$trimmed_rendered" "$trunc_marker")"
    fi

    # #2592: the body on stdin, never one argument.
    if ! gh issue comment "$ZBUILD_ISSUE" --body-file - <<< "$body" >/dev/null 2>&1; then
        eb_emit_event "stage.io.error" "stage=$stage" "reason=gh_comment_post_failed" 2>/dev/null || true
        return 0
    fi
    return 0
}
