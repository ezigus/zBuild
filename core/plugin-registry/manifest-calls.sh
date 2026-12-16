#!/usr/bin/env bash
# core/plugin-registry/manifest-calls.sh — every model call a stage makes, by
# name, with its tools in zbuild's words (#2507, ADR-017 §12).
#
#   calls:
#     main: [read-files, edit-files, run-commands, web-search, subagents, todo-list]
#     coverage: [read-files, read-git, web-search, subagents]
#
#   personas:
#     main: architect
#     coverage: quality-assurance
#
# `main` is the stage's own call; a check inside the stage names its call with
# ZBUILD_ROUTE_CALL. `personas:` names the persona each call runs as (ADR-051
# §2, §5): a judging call is not run as the persona of the work it judges. A call that lists no words (`[]`) has no tools. The words
# are zbuild's: each provider module turns them into its own
# (provider_<name>_tool_args, ADR-003).
#
# Two readers, one parse: validate_manifest (the loud gate, at load) and the
# router (core/router/call-tools.sh, on every call). Read by the shell: no
# program on either path (ADR-065 §5). Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_MANIFEST_CALLS_LOADED:-}" ]] && return 0
_ZBUILD_MANIFEST_CALLS_LOADED=1

# The words a call's tools are named in. mcp is a word no call is given yet:
# how a manifest names the servers a call may use is a later decision.
# read-github (#2584): zbuild-gh-get, a GET of GitHub's REST API, so a judge can
# look GitHub up (core/router/gh-get.sh).
_ZB_TOOL_WORDS="read-files edit-files run-commands read-git read-github web-search subagents todo-list mcp"

# manifest_calls_v <var> <manifest> — each call the manifest lists, one
# "<name> <word>..." line (a call with no words is its name alone); a line the
# shell cannot read as a list is "<name> !<value as written>". Empty when the
# manifest lists none.
manifest_calls_v() {
    local -n _mco="$1"; local _mc_mf="${2:-}"
    _mco=""
    [[ -n "$_mc_mf" && -f "$_mc_mf" ]] || return 0
    local _mc_l _mc_in=0 _mc_k _mc_v _mc_w _mc_out=""
    local -a _mc_ws=()
    while IFS= read -r _mc_l || [[ -n "$_mc_l" ]]; do
        if [[ "$_mc_l" =~ ^calls:[[:space:]]*(#.*)?$ ]]; then _mc_in=1; continue; fi
        (( _mc_in )) || continue
        [[ "$_mc_l" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        [[ "$_mc_l" =~ ^[^[:space:]] ]] && break
        [[ "$_mc_l" =~ ^[[:space:]]+([A-Za-z0-9_-]+):[[:space:]]*(.*)$ ]] || continue
        _mc_k="${BASH_REMATCH[1]}"; _mc_v="${BASH_REMATCH[2]}"
        [[ "$_mc_v" == *'#'* ]] && _mc_v="${_mc_v%%#*}"
        _mc_v="${_mc_v%"${_mc_v##*[![:space:]]}"}"
        if [[ ! "$_mc_v" =~ ^\[(.*)\]$ ]]; then _mc_out+="$_mc_k !${_mc_v}"$'\n'; continue; fi
        _mc_v="${BASH_REMATCH[1]//,/ }"
        read -ra _mc_ws <<< "$_mc_v"
        _mc_out+="$_mc_k"
        for _mc_w in ${_mc_ws[@]+"${_mc_ws[@]}"}; do _mc_w="${_mc_w#[\"\']}"; _mc_out+=" ${_mc_w%[\"\']}"; done
        _mc_out+=$'\n'
    done < "$_mc_mf"
    _mco="$_mc_out"
}

# manifest_call_words_v <var> <manifest> <call> — the call's words, space
# separated (empty for a call that lists none). rc 1 when the manifest does not
# list the call.
manifest_call_words_v() {
    local -n _mcw="$1"; local _mcw_all _mcw_l
    _mcw=""
    manifest_calls_v _mcw_all "$2"
    while IFS= read -r _mcw_l; do
        [[ -n "$_mcw_l" ]] || continue
        if [[ "$_mcw_l" == "$3" ]]; then return 0; fi
        if [[ "$_mcw_l" == "$3 "* ]]; then _mcw="${_mcw_l#"$3 "}"; return 0; fi
    done <<< "$_mcw_all"
    return 1
}

# _manifest_validate_calls <manifest> — validate_manifest's check of the block:
# each call a list of known words. Prints each problem with `error`; returns
# the number found.
_manifest_validate_calls() {
    local _vc_mf="$1" _vc_all _vc_l _vc_k _vc_w _vc_n=0
    local -a _vc_ws=()
    manifest_calls_v _vc_all "$_vc_mf"
    while IFS= read -r _vc_l; do
        [[ -n "$_vc_l" ]] || continue
        _vc_k="${_vc_l%% *}"
        if [[ "$_vc_l" == "$_vc_k !"* ]]; then
            error "validate_manifest($_vc_mf): calls.$_vc_k must be a list of tool words, e.g. [read-files, read-git], or [] for none — got: ${_vc_l#"$_vc_k !"}"
            _vc_n=$((_vc_n + 1)); continue
        fi
        [[ "$_vc_l" == *" "* ]] || continue
        read -ra _vc_ws <<< "${_vc_l#"$_vc_k "}"
        for _vc_w in "${_vc_ws[@]}"; do
            [[ " $_ZB_TOOL_WORDS " == *" $_vc_w "* ]] && continue
            error "validate_manifest($_vc_mf): calls.$_vc_k names '$_vc_w', which is not a tool word (valid: $_ZB_TOOL_WORDS)"
            _vc_n=$((_vc_n + 1))
        done
    done <<< "$_vc_all"
    return "$_vc_n"
}

# manifest_call_persona_v <var> <manifest> <call> — the persona the manifest's
# `personas:` block names for <call>; empty when it names none.
manifest_call_persona_v() {
    local -n _mcp="$1"; local _mcp_mf="${2:-}" _mcp_l _mcp_in=0
    _mcp=""
    [[ -n "$_mcp_mf" && -f "$_mcp_mf" ]] || return 0
    while IFS= read -r _mcp_l || [[ -n "$_mcp_l" ]]; do
        if [[ "$_mcp_l" =~ ^personas:[[:space:]]*(#.*)?$ ]]; then _mcp_in=1; continue; fi
        (( _mcp_in )) || continue
        [[ "$_mcp_l" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        [[ "$_mcp_l" =~ ^[^[:space:]] ]] && break
        if [[ "$_mcp_l" =~ ^[[:space:]]+([A-Za-z0-9_-]+):[[:space:]]*([^#]*) ]] && [[ "${BASH_REMATCH[1]}" == "$3" ]]; then
            _mcp="${BASH_REMATCH[2]%"${BASH_REMATCH[2]##*[![:space:]]}"}"
            return 0
        fi
    done < "$_mcp_mf"
    return 0
}

# _manifest_validate_personas <manifest> — validate_manifest's check of the
# `personas:` block: each entry is a call the manifest lists under `calls:`,
# naming a persona id. Prints each problem with `error`; returns the number found.
_manifest_validate_personas() {
    local _vp_mf="$1" _vp_l _vp_in=0 _vp_k _vp_v _vp_n=0 _vp_w
    while IFS= read -r _vp_l || [[ -n "$_vp_l" ]]; do
        if [[ "$_vp_l" =~ ^personas:[[:space:]]*(#.*)?$ ]]; then _vp_in=1; continue; fi
        (( _vp_in )) || continue
        [[ "$_vp_l" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        [[ "$_vp_l" =~ ^[^[:space:]] ]] && break
        [[ "$_vp_l" =~ ^[[:space:]]+([A-Za-z0-9_-]+):[[:space:]]*([^#]*) ]] || continue
        _vp_k="${BASH_REMATCH[1]}"; _vp_v="${BASH_REMATCH[2]%"${BASH_REMATCH[2]##*[![:space:]]}"}"
        if ! manifest_call_words_v _vp_w "$_vp_mf" "$_vp_k"; then
            error "validate_manifest($_vp_mf): personas.$_vp_k names a call the manifest does not list under calls:"
            _vp_n=$((_vp_n + 1))
        fi
        if [[ ! "$_vp_v" =~ ^[a-z][a-z0-9-]*$ ]]; then
            error "validate_manifest($_vp_mf): personas.$_vp_k must be a persona id (lower-case letters, digits and dashes), got: ${_vp_v:-<empty>}"
            _vp_n=$((_vp_n + 1))
        fi
    done < "$_vp_mf"
    # Audit E: a call's own tier and limits, checked with its persona.
    local _vp_s=0; _manifest_validate_call_settings "$_vp_mf" || _vp_s=$?
    return "$((_vp_n + _vp_s))"
}

# manifest_personas_v <var> <manifest> — every persona id the `personas:` block
# names, one per line (the startup preflight checks each exists).
manifest_personas_v() {
    local -n _mpo="$1"; local _mpo_mf="${2:-}" _mpo_l _mpo_in=0
    _mpo=""
    [[ -n "$_mpo_mf" && -f "$_mpo_mf" ]] || return 0
    while IFS= read -r _mpo_l || [[ -n "$_mpo_l" ]]; do
        if [[ "$_mpo_l" =~ ^personas:[[:space:]]*(#.*)?$ ]]; then _mpo_in=1; continue; fi
        (( _mpo_in )) || continue
        [[ "$_mpo_l" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        [[ "$_mpo_l" =~ ^[^[:space:]] ]] && break
        # Every value as written, a malformed one too: the preflight reports it.
        if [[ "$_mpo_l" =~ ^[[:space:]]+[A-Za-z0-9_-]+:[[:space:]]*([^#[:space:]][^#]*) ]]; then
            _mpo+="${BASH_REMATCH[1]%"${BASH_REMATCH[1]##*[![:space:]]}"}"$'\n'
        fi
    done < "$_mpo_mf"
    return 0
}

# manifest_call_value_v <var> <manifest> <block> <call> — the value <block>
# (tiers: or limits:) gives <call>, as written; empty when it gives none (audit
# E: a call's own tier, `tiers: {repo: T2}`, and its own limits, `limits:
# {repo: {timeout_s: 600, max_turns: 0}}`, beside its tools and persona).
manifest_call_value_v() {
    local -n _mcv="$1"; local _mcv_mf="${2:-}" _mcv_l _mcv_in=0
    _mcv=""
    [[ -n "$_mcv_mf" && -f "$_mcv_mf" ]] || return 0
    while IFS= read -r _mcv_l || [[ -n "$_mcv_l" ]]; do
        if [[ "$_mcv_l" =~ ^$3:[[:space:]]*(#.*)?$ ]]; then _mcv_in=1; continue; fi
        (( _mcv_in )) || continue
        [[ "$_mcv_l" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        [[ "$_mcv_l" =~ ^[^[:space:]] ]] && break
        if [[ "$_mcv_l" =~ ^[[:space:]]+([A-Za-z0-9_-]+):[[:space:]]*([^#]*) ]] && [[ "${BASH_REMATCH[1]}" == "$4" ]]; then
            _mcv="${BASH_REMATCH[2]%"${BASH_REMATCH[2]##*[![:space:]]}"}"
            return 0
        fi
    done < "$_mcv_mf"
    return 0
}

# manifest_call_limits_v <secs-var> <turns-var> <manifest> <call> — the limits
# the manifest's limits: block gives <call>; rc 1 when it gives none, or they
# are not whole numbers.
manifest_call_limits_v() {
    local -n _mcls="$1" _mclt="$2"; local _mcl_v=""
    manifest_call_value_v _mcl_v "$3" limits "$4"
    [[ "$_mcl_v" =~ ^\{[[:space:]]*timeout_s:[[:space:]]*([0-9]+)[[:space:]]*,[[:space:]]*max_turns:[[:space:]]*([0-9]+)[[:space:]]*\}$ ]] || return 1
    _mcls="${BASH_REMATCH[1]}" _mclt="${BASH_REMATCH[2]}"
}

# _manifest_validate_call_settings <manifest> — validate_manifest's check of
# the tiers: and limits: blocks: each entry a call calls: lists, a tier T0–T4,
# limits two whole numbers. Prints each problem with `error`; returns the number.
_manifest_validate_call_settings() {
    local _vs_mf="$1" _vs_b _vs_l _vs_in _vs_k _vs_v _vs_n=0 _vs_w _vs_s _vs_t
    for _vs_b in tiers limits; do
        _vs_in=0
        while IFS= read -r _vs_l || [[ -n "$_vs_l" ]]; do
            if [[ "$_vs_l" =~ ^$_vs_b:[[:space:]]*(#.*)?$ ]]; then _vs_in=1; continue; fi
            (( _vs_in )) || continue
            [[ "$_vs_l" =~ ^[[:space:]]*(#.*)?$ ]] && continue
            [[ "$_vs_l" =~ ^[^[:space:]] ]] && break
            [[ "$_vs_l" =~ ^[[:space:]]+([A-Za-z0-9_-]+):[[:space:]]*([^#]*) ]] || continue
            _vs_k="${BASH_REMATCH[1]}"; _vs_v="${BASH_REMATCH[2]%"${BASH_REMATCH[2]##*[![:space:]]}"}"
            if ! manifest_call_words_v _vs_w "$_vs_mf" "$_vs_k"; then
                error "validate_manifest($_vs_mf): $_vs_b.$_vs_k names a call the manifest does not list under calls:"
                _vs_n=$((_vs_n + 1))
            fi
            if [[ "$_vs_b" == tiers && ! "$_vs_v" =~ ^T[0-4]$ ]]; then
                error "validate_manifest($_vs_mf): tiers.$_vs_k must be a tier T0–T4, got: ${_vs_v:-<empty>}"
                _vs_n=$((_vs_n + 1))
            elif [[ "$_vs_b" == limits ]] && ! manifest_call_limits_v _vs_s _vs_t "$_vs_mf" "$_vs_k"; then
                error "validate_manifest($_vs_mf): limits.$_vs_k must be {timeout_s: <seconds>, max_turns: <turns, 0 for none>}, got: ${_vs_v:-<empty>}"
                _vs_n=$((_vs_n + 1))
            fi
        done < "$_vs_mf"
    done
    return "$_vs_n"
}
