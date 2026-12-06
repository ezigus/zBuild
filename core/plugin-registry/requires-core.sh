#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  plugin-registry — requires.core vocabulary + resolution (#2065)           ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# `requires.core` used to be validated as TEXT and never resolved: the only
# checks were "a kind: agent list contains the literal string redaction" and
# "the block is a YAML list". Nothing mapped an entry to a module, so a plugin
# could declare the router and load nothing and still be dispatched — which is
# exactly what test-author, spec-coverage and spec-correspondence did for months
# (#2060/#2061/#2062), reporting the absence as a degraded verdict rather than
# as the contract violation it was.
#
# This file is the one place the vocabulary and its resolution rules live, so
# the validator, the guard test and any future linter cannot disagree about
# what a declaration means.
#
# Depends on `yaml_get` / `_yaml_get_requires_core_list` from manifest-validation.sh,
# which sources this file — the same facade arrangement lifecycle.sh uses. Both
# are called from function bodies only, never at source time, so the load order
# between the two files does not matter.
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.
#
# ─── Why resolution is STATIC and at LOAD, not a runtime marker assertion ────
# The obvious shape — `declare -F <marker>` inside plugin_hook_call right after
# `source "$plugin_sh"` — is a TAUTOLOGY for half the vocabulary on this engine.
# core/pipeline/runner.sh sources core/event-bus/event-bus.sh and all five
# core/state/*.sh into the ENGINE shell before any stage runs, and
# plugin_hook_call dispatches in a SUBSHELL of that shell, which inherits them.
# The assertion would pass whether or not the plugin loaded anything, and would
# additionally bless plugins that quietly depend on ambient engine functions.
# tests/unit/requires-core-resolution-test.sh SPEC-8 pins that measurement, so
# if the engine ever stops pre-loading them this reasoning fails loudly instead
# of rotting. Resolution therefore runs in validate_manifest — the gate
# discovery.sh:48 already applies to every plugin — where an unsatisfiable
# declaration stops the plugin registering.
#
# ─── The three classes, and why the vocabulary is not uniform ───────────────
#   plugin-loaded  The engine does NOT pre-load it; the plugin must source it.
#                  Falsifiable directly. Only `router`.
#   conditional    Required only on a model-reaching path. Only `redaction`:
#                  ADR-004 makes the DECLARATION mandatory for every kind:agent
#                  as a policy statement, while ADR-043 §Consequences says a new
#                  LLM stage sources route.sh and writes "no scope-redaction.sh
#                  source, no apply_scope_redaction call". ADR-004's own intake
#                  note records the same for a stage that emits no LLM-bound
#                  text. Demanding a literal load would force deploy and
#                  validate — plugins documented as making no LLM calls — to
#                  source a redactor they must never invoke.
#   engine-ambient The engine pre-loads it before dispatch, so the declaration
#                  is satisfied by construction and a plugin-side source line is
#                  optional. `event-bus` and `state`.
#
# ─── The recorded decision on `state` (#2065 DoD) ───────────────────────────
# `state` KEEPS its place in the vocabulary and is classed engine-ambient. It
# gets no marker function. The alternatives were both worse:
#   - Give it a marker. There is no single one: it is five files
#     (atomic/layout/resume/artifact-persist/issue-lock) exporting five
#     unrelated function families. Any single pick is arbitrary, and 24 of the
#     26 plugins declaring `state` source none of them — a marker rule reports
#     almost the whole tree broken while nothing is actually wrong.
#   - Drop it from the vocabulary. That edits 24 manifests to delete a true
#     statement: those plugins DO run against engine state.
# Classing it ambient keeps the declaration honest and moves the falsifiable
# part to where it actually lives — the ENGINE side. SPEC-8 asserts runner.sh
# sources all five; if one is dropped, the ambience claim is false and the test
# says so, instead of 24 manifests quietly becoming fiction.
# Known limit, deliberately not papered over: the `map:` work unit
# (core/pipeline/strategies/common.sh) sources event-bus but NOT core/state, so
# `state` ambience does not hold on that arm. No map-dispatched plugin calls a
# state function today, so this is a latent gap rather than a live defect; it is
# reported rather than fixed here because closing it means changing the map
# preamble, which is outside this issue.

[[ -n "${_ZBUILD_REQUIRES_CORE_LOADED:-}" ]] && return 0
_ZBUILD_REQUIRES_CORE_LOADED=1

# ─── The table ──────────────────────────────────────────────────────────────
# One row per entry: <entry>|<class>|<marker>|<provider>[,<provider>...]
# Providers are repo-relative. Sourcing ANY of them satisfies the entry, which
# is how the transitive case is expressed: route.sh sources scope-redaction.sh
# by construction (ADR-043), so it PROVIDES `redaction` as well as `router`.
# That edge is not taken on trust — SPEC-7 asserts route.sh really does source
# it, because the leniency is only sound while it holds.
_ZBUILD_REQUIRES_CORE_TABLE=(
    "router|plugin-loaded|route_to_model|core/router/route.sh"
    "redaction|conditional|apply_scope_redaction|core/router/route.sh,core/redaction/scope-redaction.sh"
    "event-bus|engine-ambient|eb_emit_event|core/event-bus/event-bus.sh"
    "state|engine-ambient||core/state/atomic.sh,core/state/layout.sh,core/state/resume.sh,core/state/artifact-persist.sh,core/state/issue-lock.sh"
)

_requires_core_row() { local _rcr; _requires_core_row_v _rcr "${1:-}" || return 1; printf '%s' "$_rcr"; }
_requires_core_row_v() {
    local -n _rcro="$1"
    local _rcr_row
    _rcro=""
    for _rcr_row in "${_ZBUILD_REQUIRES_CORE_TABLE[@]}"; do
        [[ "${_rcr_row%%|*}" == "${2:-}" ]] && { _rcro="$_rcr_row"; return 0; }
    done
    return 1
}

# requires_core_vocabulary — the accepted entries, one per line.
requires_core_vocabulary() {
    local row
    for row in "${_ZBUILD_REQUIRES_CORE_TABLE[@]}"; do printf '%s\n' "${row%%|*}"; done
}

# requires_core_class <entry> — plugin-loaded | conditional | engine-ambient.
# Empty output + rc 1 for an entry outside the vocabulary.
requires_core_class() {
    local row; row="$(_requires_core_row "${1:-}")" || return 1
    row="${row#*|}"; printf '%s\n' "${row%%|*}"
}

# requires_core_marker <entry> — the function whose presence proves the module
# loaded. Empty for `state`, which is five files with no single marker.
requires_core_marker() {
    local row; row="$(_requires_core_row "${1:-}")" || return 1
    row="${row#*|}"; row="${row#*|}"; printf '%s\n' "${row%%|*}"
}

# requires_core_providers <entry> — repo-relative paths, one per line.
requires_core_providers() {
    local row; row="$(_requires_core_row "${1:-}")" || return 1
    local -a provs=()
    IFS=, read -ra provs <<< "${row##*|}"
    printf '%s\n' "${provs[@]}"
}

# ─── _requires_core_code_v <var> <file> — the file with comments removed ────
# Two cuts a line, not a character walk: drop a trailing comment introduced by
# whitespace, then a line that is a comment (an indented one leaves blanks).
# Anchoring on whitespace is what keeps `$#` and `${#arr[@]}` — where `#`
# follows `$` or `{` — out of it. Known limit, shared with the #2063 guard: a `#` inside a quoted string truncates the line
# early, which can only ever HIDE a call, never invent one. Read by the shell,
# not a sed in a `$( )` a plugin: it runs for every manifest at load (ADR-065 §5).
_requires_core_code_v() {
    local -n _rccv="$1"
    local -a _rcc_a=()
    local _rcc_t
    mapfile -t _rcc_a 2>/dev/null < "$2" || true
    # Whole-array expansions, not a loop: under xtrace a loop would trace each
    # line of the file, and the fork census would read its words as commands.
    printf -v _rcc_t '%s\n' "${_rcc_a[@]%%[[:space:]]#*}"
    mapfile -t _rcc_a <<< "$_rcc_t"
    printf -v _rccv '%s\n' "${_rcc_a[@]/#\#*/}"
    _rccv="${_rccv%$'\n'}"
}

# _requires_core_sources <code> <provider> — rc 0 when <code> (a plugin.sh as
# _requires_core_code_v reads it) has a real source line naming <provider>. The
# caller strips the file once for every entry and provider it asks about
# (ADR-065). Comment-stripped first, so a bare `# shellcheck
# source=` directive never counts as the real thing (the exact false accept the
# #2063 guard's SPEC-6 fixture exists to rule out).
#
# The provider is interpolated into an ERE with only `.` escaped. Every other
# metacharacter would be interpreted — harmless for the four plain
# `core/<dir>/<file>.sh` paths in the table, and wrong the moment one contains
# `+ ? * [ ] ( ) { } | ^ $ \`. The input is GUARDED rather than the pattern
# escaped, and that is a choice, not an oversight: a correct escape needs a
# `sed` subshell per provider per plugin on the discovery hot path (the path
# yaml_get is memoised to keep cheap — 6,338 spawns cost 12.97s of a 27s run),
# or a pipe, which is the SIGPIPE-under-pipefail shape that already bit this
# repo (#1015), or a dozen lines of parameter-expansion chaining. The table is
# engine-internal and only we edit it, so requires-core-resolution-test.sh
# SPEC-9 asserts every provider path matches ^[A-Za-z0-9_/.-]+$ instead. If a
# future provider needs a metacharacter, that assertion fails loudly and the
# escaping gets written then.
# The whole text at once, by the shell (#2482, ADR-065: it was a grep a
# provider a plugin): a line is a newline and what follows, up to the next.
_requires_core_sources() {
    local nl=$'\n' re
    re="${nl}[[:blank:]]*(source|\.)[[:blank:]]+[^${nl}]*${2//./\\.}([\"'[:blank:]]|${nl}|\$)"
    [[ "${nl}$1${nl}" =~ $re ]]
}

# _requires_core_reaches_model <code> — rc 0 when route_to_model survives
# comment stripping. Substring, not whole word: route_to_model_loop is the same
# function from the same file, and build/design reach the model only through it.
_requires_core_reaches_model() {
    [[ "$1" == *route_to_model* ]]
}

# ─── requires_core_unresolved <plugin_dir> [entries] ────────────────────────
# The resolver. Prints one `<entry><TAB><reason>` line per declared entry that
# cannot be satisfied, and returns 1 if there were any.
#
# A plugin with no plugin.sh is not skipped: kind:persona manifests are DATA,
# and one declaring `router` would be a manifest bug worth naming rather than
# waving through. Ambient entries still resolve for them.
requires_core_unresolved() { local _rcu _rcu_rc=0; requires_core_unresolved_v _rcu "$@" || _rcu_rc=$?; printf '%s' "$_rcu"; return "$_rcu_rc"; }
# requires_core_unresolved_v <var> <plugin_dir> [entries] — the same lines into
# <var>, worked out in this shell: it runs for every manifest at load (ADR-065
# §5, round 9). Its locals are its own, so no <var> is hidden by one.
requires_core_unresolved_v() {
    local -n _rcuo="$1"; shift
    _rcuo=""
    local plugin_dir="${1:-}"
    local manifest="$plugin_dir/manifest.yaml"
    [[ -f "$manifest" ]] || return 0

    # [entries]: the requires.core list, when the caller has already parsed it.
    local entries
    if [[ $# -ge 2 ]]; then entries="$2"; else entries="$(_yaml_get_requires_core_list "$manifest")"; fi
    [[ -n "$entries" ]] || return 0

    # Providers are stated repo-relative and matched against the TEXT of the
    # source line, so this never resolves a repo root — a plugin's source line
    # names the path however its own root variable spells it. Whether that path
    # resolves to a real file on disk is #2063's SPEC-5, deliberately not
    # re-asked here; the table's own paths are checked by this file's SPEC-9.
    local plugin_sh="$plugin_dir/plugin.sh"

    # plugin.sh with comments stripped, read once on first need (ADR-065).
    local code="" code_read=""
    local found=0 entry class prov satisfied prov_list row
    local -a provs
    while IFS= read -r entry; do
        [[ -n "$entry" ]] || continue

        # requires_core_class and requires_core_providers, from the row.
        if ! _requires_core_row_v row "$entry"; then
            _rcuo+="$(printf '%s\tis not a core module (accepted: %s)' \
                "$entry" "$(requires_core_vocabulary | tr '\n' ' ' | sed 's/ $//')")"$'\n'
            found=1
            continue
        fi
        class="${row#*|}"; class="${class%%|*}"

        # The engine pre-loads it; the declaration is true without a source line.
        [[ "$class" == "engine-ambient" ]] && continue

        # `redaction` binds only on a path that actually reaches a model.
        if [[ "$class" == "conditional" ]]; then
            [[ -f "$plugin_sh" ]] || continue
            [[ -n "$code_read" ]] || { _requires_core_code_v code "$plugin_sh"; code_read=1; }
            _requires_core_reaches_model "$code" || continue
        fi

        satisfied=0
        prov_list=""
        IFS=, read -ra provs <<< "${row##*|}"
        for prov in "${provs[@]}"; do
            [[ -n "$prov" ]] || continue
            prov_list="${prov_list:+$prov_list or }$prov"
            [[ -f "$plugin_sh" ]] || continue
            [[ -n "$code_read" ]] || { _requires_core_code_v code "$plugin_sh"; code_read=1; }
            _requires_core_sources "$code" "$prov" && satisfied=1
        done

        if [[ "$satisfied" -eq 0 ]]; then
            if [[ ! -f "$plugin_sh" ]]; then
                _rcuo+="$entry"$'\t'"is declared but the plugin has no plugin.sh to load it from"$'\n'
            else
                _rcuo+="$entry"$'\t'"is declared but plugin.sh never sources $prov_list"$'\n'
            fi
            found=1
        fi
    done <<< "$entries"

    return "$found"
}

# ─── requires_core_check <manifest> ─────────────────────────────────────────
# The single entry point validate_manifest calls. Prints one
# `<entry><TAB><reason>` line per problem; rc 1 if there were any.
#
# It carries the ADR-004 declaration requirement as well as resolution, so
# there is ONE requires.core site in the validator rather than a hardcoded
# string grep alongside a resolver that disagrees with it. The declaration rule
# is unchanged and deliberately unweakened — every kind:agent still MUST name
# `redaction`, and CLAUDE.md's "no exceptions" stands. What is new is that
# naming it is no longer sufficient: if the plugin reaches a model, a redactor
# must be on its source path (directly, or via route.sh per ADR-043).
requires_core_check() { local _rcc _rcc_rc=0; requires_core_check_v _rcc "$@" || _rcc_rc=$?; printf '%s' "$_rcc"; return "$_rcc_rc"; }
# requires_core_check_v <var> <manifest> — the same lines into <var>, in this
# shell (validate_manifest, for every manifest at load).
requires_core_check_v() {
    local -n _rcco="$1"; shift
    _rcco=""
    local manifest="${1:-}"
    [[ -f "$manifest" ]] || return 0
    # The manifest's own directory, without a dirname process (ADR-065).
    local plugin_dir="."
    [[ "$manifest" == */* ]] && plugin_dir="${manifest%/*}"
    local found=0

    local kind; yaml_get_v kind "$manifest" "kind" 2>/dev/null || true
    # Parsed once, here, and handed to the resolver (ADR-065) — and only when
    # something reads it: the redaction rule (agents), or the resolver, which
    # reads <dir>/manifest.yaml.
    local declared=""
    if [[ "$kind" == "agent" || -f "$plugin_dir/manifest.yaml" ]]; then
        # Read into an array in this shell, joined one a line: no subshell.
        local -a _rc_dcl=(); _yaml_get_requires_core_list_v _rc_dcl "$manifest"
        printf -v declared '%s\n' ${_rc_dcl[@]+"${_rc_dcl[@]}"}; declared="${declared%$'\n'}"
    fi
    if [[ "$kind" == "agent" ]]; then
        # A whole line `redaction`, as `grep -Fx` matched it.
        if [[ $'\n'"$declared"$'\n' != *$'\n'redaction$'\n'* ]]; then
            _rcco+="$(printf 'redaction\tis MUST for kind: agent and is not declared inside requires.core (ADR-004; got: %s)' \
                "$(echo "$declared" | tr '\n' ',' | sed 's/,$//')")"$'\n'
            found=1
        fi
    fi

    local line unresolved=""
    requires_core_unresolved_v unresolved "$plugin_dir" "$declared" || true
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        _rcco+="$line"$'\n'
        found=1
    done <<< "$unresolved"

    return "$found"
}
