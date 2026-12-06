#!/usr/bin/env bash
# scripts/lib/helpers-json.sh — helpers.sh's JSON helpers: validate_json, and
# reading the JSON object out of a model's reply (extract_first_json_object,
# extract_json_and_surrounding_prose). Moved as they were from helpers.sh,
# which sources it, to keep that file under 500 lines (ADR-076).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_HELPERS_JSON_LOADED:-}" ]] && return 0
_ZBUILD_HELPERS_JSON_LOADED=1

# ─── JSON validation with .bak recovery ─────────────────────────────────────
# Usage: validate_json <path> — returns 0 if valid; on corruption, tries .bak;
# returns 0 if .bak was restored, 2 if both corrupt.
validate_json() {
    local path="$1"
    if [[ ! -f "$path" ]]; then
        return 1
    fi
    if jq empty "$path" >/dev/null 2>&1; then
        return 0
    fi
    warn "validate_json: $path is corrupt; attempting .bak recovery"
    # Restore atomically (#946): a concurrent reader of $path must never observe a
    # torn intermediate during recovery. A failed restore must NOT report success —
    # fall through to the fail-closed error (the bare `cp` here used to swallow it).
    if [[ -f "${path}.bak" ]] && jq empty "${path}.bak" >/dev/null 2>&1; then
        if atomic_replace "${path}.bak" "$path"; then
            success "validate_json: recovered $path from .bak"
            return 0
        fi
        # .bak is valid but the restore itself failed (disk full, permissions) —
        # fail closed with the accurate cause, not the misleading "both corrupt".
        error "validate_json: ${path}.bak is valid but restore failed (atomic_replace); $path left unrecovered"
        return 2
    fi
    error "validate_json: both $path and ${path}.bak are corrupt"
    return 2
}

# ─── extract_first_json_object (#478) ───────────────────────────────────────
# Durable safety net for ADR-018 Pattern 1: the JSON envelope (#476) separates
# reasoning *turns* from the final turn, but the model can still emit prose
# inside the final assistant message before/after its JSON. Slice the LAST
# top-level balanced JSON object out of stdin.
#
# "LAST wins" — despite the name "first" (kept for the #478 issue thread), the
# algorithm returns the LAST balanced top-level object. Models typically emit
# reasoning/examples first and the real answer last (e.g. "Here's an example
# {a:1}. Real plan: {...}"). The caller's strict schema check (jq -e) provides
# the layered defense for cases where the LAST object is itself inline noise.
#
# Markdown ```json … ``` fence stripping is folded into a pre-pass so callers
# can drop their ad-hoc sed pipelines.
#
# Contract: stdin -> stdout, rc=0 always. No JSON validation here; if no
# balanced object is found the input passes through verbatim so the caller's
# downstream diagnostics (e.g. #476 reason=schema_violation /
# empty_result_envelope) still see the prose and can classify it correctly.
extract_first_json_object() {
    awk '
        BEGIN { buf = "" }
        { buf = buf $0 "\n" }
        END {
            # Strip a UTF-8 BOM and surrounding markdown json fences if present
            # (pre-pass; idempotent — no-op if no fence).
            sub(/^\xef\xbb\xbf/, "", buf)
            sub(/^[[:space:]]*```json[[:space:]]*\n?/, "", buf)
            sub(/^[[:space:]]*```[[:space:]]*\n?/, "", buf)
            sub(/\n?[[:space:]]*```[[:space:]]*$/, "", buf)

            n = length(buf)
            depth = 0       # brace nesting depth
            arr_depth = 0   # bracket nesting depth (object-only contract:
                            # skip `{` while inside `[...]`)
            in_string = 0
            escape = 0
            start = -1
            last_start = -1
            last_end = -1
            for (i = 1; i <= n; i++) {
                c = substr(buf, i, 1)
                if (escape) { escape = 0; continue }
                if (in_string) {
                    if (c == "\\") { escape = 1; continue }
                    if (c == "\"") { in_string = 0 }
                    continue
                }
                if (c == "\"") { in_string = 1; continue }
                if (c == "[") {
                    if (depth == 0) { arr_depth++ }
                    continue
                }
                if (c == "]") {
                    if (depth == 0 && arr_depth > 0) { arr_depth-- }
                    continue
                }
                if (c == "{") {
                    if (depth == 0 && arr_depth > 0) { continue }
                    if (depth == 0) { start = i }
                    depth++
                    continue
                }
                if (c == "}") {
                    if (depth > 0) {
                        depth--
                        if (depth == 0 && start > 0) {
                            last_start = start
                            last_end = i
                            start = -1
                        }
                    }
                }
            }
            if (last_start > 0 && last_end >= last_start) {
                printf "%s", substr(buf, last_start, last_end - last_start + 1)
            } else {
                # Passthrough: restore the original (sans fence pre-pass) so
                # #476 diagnostics see the prose verbatim. Strip the trailing
                # newline we appended while accumulating.
                sub(/\n$/, "", buf)
                printf "%s", buf
            }
        }
    '
}

# ─── extract_json_and_surrounding_prose (#510) ──────────────────────────────
# Sibling of extract_first_json_object that ALSO returns the surrounding prose
# so renderers can present both the structured artifact AND any free-text
# commentary the model emitted in the same assistant turn (envelope mode
# separates turns but not in-turn prose).
#
# Mirrors the LAST-balanced-object algorithm of extract_first_json_object so
# both helpers agree on which slice is "the" JSON. extract_first_json_object
# itself is unchanged for parser back-compat (e.g. plan plugin schema check).
#
# Output contract: stdout, two lines, prefixed with sentinels so the slices can
# carry embedded newlines without colliding with the field separator. rc=0
# always (no-match → empty slices).
#
#   __PROSE__
#   <prose bytes — pre-object concat post-object, single blank line between
#                  when both non-empty; markdown ```json fences stripped BEFORE
#                  slicing so fenced JSON does not pollute prose>
#   __JSON__
#   <json bytes — empty if no balanced object found>
#
# Consumers parse via awk on the sentinels (see render_plan_md).
extract_json_and_surrounding_prose() {
    awk '
        BEGIN { buf = "" }
        { buf = buf $0 "\n" }
        END {
            # Pre-pass identical to extract_first_json_object so slicing math
            # operates on the same buffer the LAST-wins parser saw.
            sub(/^\xef\xbb\xbf/, "", buf)
            sub(/^[[:space:]]*```json[[:space:]]*\n?/, "", buf)
            sub(/^[[:space:]]*```[[:space:]]*\n?/, "", buf)
            sub(/\n?[[:space:]]*```[[:space:]]*$/, "", buf)
            # Strip the trailing newline we appended while accumulating so
            # prose slices do not carry phantom blank lines.
            sub(/\n$/, "", buf)

            n = length(buf)
            depth = 0
            arr_depth = 0
            in_string = 0
            escape = 0
            start = -1
            last_start = -1
            last_end = -1
            for (i = 1; i <= n; i++) {
                c = substr(buf, i, 1)
                if (escape) { escape = 0; continue }
                if (in_string) {
                    if (c == "\\") { escape = 1; continue }
                    if (c == "\"") { in_string = 0 }
                    continue
                }
                if (c == "\"") { in_string = 1; continue }
                if (c == "[") {
                    if (depth == 0) { arr_depth++ }
                    continue
                }
                if (c == "]") {
                    if (depth == 0 && arr_depth > 0) { arr_depth-- }
                    continue
                }
                if (c == "{") {
                    if (depth == 0 && arr_depth > 0) { continue }
                    if (depth == 0) { start = i }
                    depth++
                    continue
                }
                if (c == "}") {
                    if (depth > 0) {
                        depth--
                        if (depth == 0 && start > 0) {
                            last_start = start
                            last_end = i
                            start = -1
                        }
                    }
                }
            }

            prose = ""
            json = ""
            if (last_start > 0 && last_end >= last_start) {
                json = substr(buf, last_start, last_end - last_start + 1)
                pre  = (last_start > 1) ? substr(buf, 1, last_start - 1) : ""
                post = (last_end < n)   ? substr(buf, last_end + 1)       : ""
                # Trim surrounding whitespace on each prose slice so a typical
                # "Here is the plan.\n\n{...}\n\nLet me know..." input does
                # not yield empty-looking-but-whitespace prose blocks.
                sub(/^[[:space:]]+/, "", pre);  sub(/[[:space:]]+$/, "", pre)
                sub(/^[[:space:]]+/, "", post); sub(/[[:space:]]+$/, "", post)
                if (pre != "" && post != "") {
                    prose = pre "\n\n" post
                } else if (pre != "") {
                    prose = pre
                } else if (post != "") {
                    prose = post
                }
            } else {
                # No balanced JSON object found: the entire buffer is prose.
                # Strip surrounding whitespace for the same reason as above.
                prose = buf
                sub(/^[[:space:]]+/, "", prose); sub(/[[:space:]]+$/, "", prose)
            }

            printf "__PROSE__\n"
            printf "%s", prose
            printf "\n__JSON__\n"
            printf "%s", json
        }
    '
}
