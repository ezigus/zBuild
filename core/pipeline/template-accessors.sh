#!/usr/bin/env bash
# core/pipeline/template-accessors.sh — what a template says about a stage, a map element and the run
# Part of: core/pipeline/template.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

template_stage_roles() {
    local stage_id="$1"
    local safe_id="${stage_id//-/_}"
    local var="_TPL_STAGE_ROLES_${safe_id}"
    local roles="${!var:-}"
    [[ -z "$roles" ]] && return 0
    printf '%s\n' "${roles//,/$'\n'}"
}

template_stage_strategy() {
    local stage_id="$1"
    local safe_id="${stage_id//-/_}"
    local var="_TPL_STAGE_STRATEGY_${safe_id}"
    local stage_strat="${!var:-}"
    if [[ -n "$stage_strat" ]]; then
        echo "$stage_strat"
    else
        echo "${_TPL_DEFAULT_STRATEGY:-fanout}"
    fi
}

# ADR-015 v1 (#438): newline-delimited list of io.destinations for the stage
# (empty when stage has no io.destinations configured — caller treats empty as
# "capture disabled" and no-ops without I/O).
template_stage_io_dests() {
    local stage_id="$1"
    local safe_id="${stage_id//-/_}"
    local var="_TPL_STAGE_IO_DESTS_${safe_id}"
    local dests="${!var:-}"
    [[ -z "$dests" ]] && return 0
    tr ',' '\n' <<< "$dests"
}

# ADR-015 v3 (#440): per-stage io.tail_lines (empty when unset → caller default 40)
template_stage_io_tail_lines() {
    local stage_id="$1"
    local safe_id="${stage_id//-/_}"
    local var="_TPL_STAGE_IO_TAIL_${safe_id}"
    echo "${!var:-}"
}

# ADR-015 v3 (#440): per-stage io.redact (empty/true/false; empty = default true).
# LLM kind ignores "false" (always redacts).
template_stage_io_redact() {
    local stage_id="$1"
    local safe_id="${stage_id//-/_}"
    local var="_TPL_STAGE_IO_REDACT_${safe_id}"
    echo "${!var:-}"
}

# ADR-017 (#455): per-stage router.timeout_s (empty when unset → caller default 300).
# Consumer chokepoint: _route_resolve_timeout in core/router/route.sh applies
# the precedence rule (per-stage > env > compile-time default).
template_stage_router_timeout() {
    local stage_id="$1"
    local safe_id="${stage_id//-/_}"
    local var="_TPL_STAGE_ROUTER_TIMEOUT_${safe_id}"
    echo "${!var:-}"
}

# ADR-018 (#466): per-stage router.max_turns (empty when unset → caller default 25).
# Consumer chokepoint: _route_resolve_max_turns in core/router/route.sh applies
# the precedence rule (per-stage > env > compile-time default).
template_stage_router_max_turns() {
    local stage_id="$1"
    local safe_id="${stage_id//-/_}"
    local var="_TPL_STAGE_ROUTER_MAX_TURNS_${safe_id}"
    echo "${!var:-}"
}

# ADR-013 (CQ-3 / issue #863): per-stage blocking attribute (true/empty).
# Returns "true" when the stage is declared blocking, "false" when it is declared
# advisory (#1798: a leaf's failing verdict then does not end the run), empty
# when the template says nothing.
template_stage_blocking() {
    local stage_id="$1"
    local safe_id="${stage_id//-/_}"
    local var="_TPL_STAGE_BLOCKING_${safe_id}"
    echo "${!var:-}"
}

# #2611 (ADR-068 §3): the earlier stages <stage> requires passed, space-separated.
template_stage_requires() {
    local var="_TPL_STAGE_REQUIRES_${1//-/_}"
    echo "${!var:-}"
}

# ADR-037 §4: resolved merge_policy for the loaded template.
# Returns one of: auto_unless_flagged | auto | manual
template_merge_policy() {
    echo "${_TPL_MERGE_POLICY:-auto_unless_flagged}"
}

# #2367: the loaded template's branch name pattern ({key} not yet filled in).
template_branch() {
    local d='zbuild/{key}'
    echo "${_TPL_BRANCH:-$d}"
}

# ADR-036 #1188: per-stage `negctl_timeout_s:` knob (mechanical acceptance-gate).
# Read lazily from the loaded template source so it needs no row-shape change.
# Empty when unset → the acceptance-gate plugin applies its 60s default. Matches
# a scalar `negctl_timeout_s:` line directly under the `<stage_id>:` section of a
# new-shape template (top-level per-stage sections).
template_stage_negctl_timeout() {
    local stage_id="$1"
    [[ -n "${_TPL_SOURCE_FILE:-}" && -f "${_TPL_SOURCE_FILE}" ]] || return 0
    awk -v stage="$stage_id" '
        function indent(s,   i) { i = 0; while (substr(s, i+1, 1) == " ") i++; return i }
        $0 ~ "^"stage":[[:space:]]*$" { in_block = 1; block_ind = 0; in_defs = 0; next }
        /^stage_definitions:[[:space:]]*$/ { in_defs = 1; next }
        in_defs && /^[a-zA-Z_]/ { in_defs = 0 }
        in_defs && !in_block && $0 ~ "^  "stage":[[:space:]]*$" { in_block = 1; block_ind = 2; next }
        in_block {
            ind = indent($0)
            if ($0 ~ /[^[:space:]]/ && ind <= block_ind) { in_block = 0 }
        }
        in_block && $0 ~ "^[[:space:]]+negctl_timeout_s:" {
            sub(/^[[:space:]]+negctl_timeout_s:[[:space:]]*/, "")
            sub(/[[:space:]]*#.*/, ""); gsub(/[[:space:]]/, "")
            print; exit
        }
    ' "${_TPL_SOURCE_FILE}" 2>/dev/null
}

# ADR-017 §8 (#1252): per-stage `router.tier` OVERRIDE — pins a tier ORDINAL
# (T0-T4, ADR-003; never a model name) for one stage. Read LAZILY from the loaded
# template source (like template_stage_negctl_timeout), so it needs NO row-shape /
# parser-array change. Feeds resolve_tier BETWEEN the env override and the
# manifest config.tier_default:
#   env ZBUILD_<ID>_TIER  >  template router.tier  >  manifest config.tier_default.
# Matches the stage in BOTH template shapes — a top-level `<stage>:` section and
# an inline `- id: <stage>` list item — then descends into that stage's `router:`
# sub-block to read `tier:`. Validates ^T[0-4]$ at READ time (fail-loud on a bad
# value, e.g. T9 or a model name); prints nothing when unset.
template_stage_router_tier() {
    local stage_id="$1"
    [[ -n "${_TPL_SOURCE_FILE:-}" && -f "${_TPL_SOURCE_FILE}" ]] || return 0
    local tier
    tier="$(awk -v stage="$stage_id" '
        function indent(s,   i) { i = 0; while (substr(s, i+1, 1) == " ") i++; return i }
        # Shape 1: top-level `<stage>:` section (new-shape).
        $0 ~ "^"stage":[[:space:]]*$" { in_stage = 1; stage_ind = 0; in_router = 0; in_defs = 0; next }
        # Shape 2: inline `- id: <stage>` list item.
        $0 ~ "^[[:space:]]*-[[:space:]]+id:[[:space:]]*"stage"[[:space:]]*$" {
            in_stage = 1; stage_ind = indent($0); in_router = 0; in_defs = 0; next
        }
        # Shape 3: stage_definitions sub-entry (old-shape templates).
        /^stage_definitions:[[:space:]]*$/ { in_defs = 1; next }
        in_defs && /^[a-zA-Z_]/ { in_defs = 0 }
        in_defs && !in_stage && $0 ~ "^  "stage":[[:space:]]*$" {
            in_stage = 1; stage_ind = 2; in_router = 0; next
        }
        in_stage {
            ind = indent($0)
            # A line at or below the stage-key indent (that is not blank) ends the block.
            if ($0 ~ /[^[:space:]]/ && ind <= stage_ind && $0 !~ "^"stage":") {
                # For the list-item shape the next `- id:` or a shallower key closes it.
                if (ind <= stage_ind) { in_stage = 0; in_router = 0 }
            }
        }
        in_stage && $0 ~ "^[[:space:]]+router:[[:space:]]*$" { in_router = 1; router_ind = indent($0); next }
        in_router {
            ind = indent($0)
            if ($0 ~ /[^[:space:]]/ && ind <= router_ind) { in_router = 0 }
        }
        in_router && $0 ~ "^[[:space:]]+tier:" {
            sub(/^[[:space:]]+tier:[[:space:]]*/, "")
            sub(/[[:space:]]*#.*/, ""); gsub(/[[:space:]]/, "")
            print; exit
        }
    ' "${_TPL_SOURCE_FILE}" 2>/dev/null)"
    [[ -z "$tier" ]] && return 0
    if [[ ! "$tier" =~ ^T[0-4]$ ]]; then
        error "template_stage_router_tier: invalid router.tier '$tier' for stage '$stage_id' — must be a tier ordinal T0-T4 (ADR-003: not a model name)"
        return 1
    fi
    printf '%s\n' "$tier"
    return 0
}

# ADR-051 §4 (#1305): per-stage `persona:` binding — read LAZILY from
# _TPL_SOURCE_FILE. Mirrors template_stage_router_tier but reads the `persona:`
# scalar directly under the stage block (not nested under `router:`). Supports
# all three template shapes (top-level section, inline list item, stage_definitions
# sub-entry). Returns empty when unset; no validation (persona id is opaque).
template_stage_router_persona() {
    local stage_id="$1"
    [[ -n "${_TPL_SOURCE_FILE:-}" && -f "${_TPL_SOURCE_FILE}" ]] || return 0
    awk -v stage="$stage_id" '
        function indent(s,   i) { i = 0; while (substr(s, i+1, 1) == " ") i++; return i }
        $0 ~ "^"stage":[[:space:]]*$" { in_block = 1; block_ind = 0; in_defs = 0; next }
        $0 ~ "^[[:space:]]*-[[:space:]]+id:[[:space:]]*"stage"[[:space:]]*$" {
            in_block = 1; block_ind = indent($0); in_defs = 0; next
        }
        /^stage_definitions:[[:space:]]*$/ { in_defs = 1; next }
        in_defs && /^[a-zA-Z_]/ { in_defs = 0 }
        in_defs && !in_block && $0 ~ "^  "stage":[[:space:]]*$" {
            in_block = 1; block_ind = 2; in_defs = 0; next
        }
        in_block {
            ind = indent($0)
            if ($0 ~ /[^[:space:]]/ && ind <= block_ind && $0 !~ "^"stage":") {
                in_block = 0
            }
        }
        in_block && $0 ~ "^[[:space:]]+persona:[[:space:]]" && indent($0) == block_ind + 2 {
            sub(/^[[:space:]]+persona:[[:space:]]*/, "")
            sub(/[[:space:]]*#.*/, ""); gsub(/[[:space:]]/, "")
            print; exit
        }
    ' "${_TPL_SOURCE_FILE}" 2>/dev/null
}

# ADR-051 §2 (amended 2026-10-12): the `persona:` a map group's element names
# for itself (`elements: - id: <element>` / `persona: <id>`). Empty when the
# element names none, or is a plain name. Never inferred from the element's name.
template_map_element_persona() {
    local group="$1" element="$2"
    [[ -n "${_TPL_SOURCE_FILE:-}" && -f "${_TPL_SOURCE_FILE}" ]] || return 0
    awk -v group="$group" -v element="$element" '
        function indent(s,   i) { i = 0; while (substr(s, i+1, 1) == " ") i++; return i }
        $0 ~ "^"group":[[:space:]]*$" { in_group = 1; next }
        in_group && /^[^[:space:]#]/ { exit }
        in_group && /^[[:space:]]+elements:[[:space:]]*$/ { in_els = 1; els_ind = indent($0); next }
        in_els && /[^[:space:]]/ && indent($0) <= els_ind { exit }
        in_els && /^[[:space:]]+-[[:space:]]/ {
            item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); sub(/^id:[[:space:]]*/, "", item)
            sub(/[[:space:]]*#.*/, "", item); gsub(/[[:space:]]/, "", item)
            mine = (item == element); next
        }
        in_els && mine && /^[[:space:]]+persona:[[:space:]]/ {
            sub(/^[[:space:]]+persona:[[:space:]]*/, ""); sub(/[[:space:]]*#.*/, ""); gsub(/[[:space:]]/, "")
            print; exit
        }
    ' "${_TPL_SOURCE_FILE}" 2>/dev/null
}

# ADR-051 §4 (#1305): top-level `config.persona` — global template default
# persona id. Read LAZILY from _TPL_SOURCE_FILE. Returns empty when unset.
# ADR-023 / #888: top-level `config.worktree_root` — where per-run worktrees live.
# Same shape as template_config_persona; env ZBUILD_WORKTREE_ROOT overrides it.
template_config_worktree_root() {
    [[ -n "${_TPL_SOURCE_FILE:-}" && -f "${_TPL_SOURCE_FILE}" ]] || return 0
    awk '
        /^config:[[:space:]]*$/ { in_config = 1; next }
        in_config && /^[a-zA-Z_]/ { in_config = 0 }
        in_config && /^[[:space:]]+worktree_root:[[:space:]]/ {
            sub(/^[[:space:]]+worktree_root:[[:space:]]*/, "")
            sub(/[[:space:]]*#.*/, ""); gsub(/^["'"'"']|["'"'"']$/, "")
            print; exit
        }
    ' "${_TPL_SOURCE_FILE}" 2>/dev/null
}

template_config_persona() {
    [[ -n "${_TPL_SOURCE_FILE:-}" && -f "${_TPL_SOURCE_FILE}" ]] || return 0
    awk '
        /^config:[[:space:]]*$/ { in_config = 1; next }
        in_config && /^[a-zA-Z_]/ { in_config = 0 }
        in_config && /^[[:space:]]+persona:[[:space:]]/ {
            sub(/^[[:space:]]+persona:[[:space:]]*/, "")
            sub(/[[:space:]]*#.*/, ""); gsub(/[[:space:]]/, "")
            print; exit
        }
    ' "${_TPL_SOURCE_FILE}" 2>/dev/null
}

# ADR-054 §11 (#1944): top-level run wall-clock limit. Reads `max_run_s:` from
# the loaded template source file. Returns empty when the key is absent so the
# caller can detect no-override. Follows the same pattern as other scalar knobs
# (template_stage_negctl_timeout) that read lazily from _TPL_SOURCE_FILE.
template_max_run_s() {
    [[ -n "${_TPL_SOURCE_FILE:-}" && -f "${_TPL_SOURCE_FILE}" ]] || return 0
    awk '
        /^max_run_s:[[:space:]]/ {
            sub(/^max_run_s:[[:space:]]*/, "")
            sub(/[[:space:]]*#.*/, ""); gsub(/[[:space:]]/, "")
            print; exit
        }
    ' "${_TPL_SOURCE_FILE}" 2>/dev/null
}
