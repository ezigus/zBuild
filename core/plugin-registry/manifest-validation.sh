#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  plugin-registry — manifest YAML parsing + schema/identity/hook validation ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# Split from registry.sh (#364). Owns the manifest layer: minimal YAML readers
# (yaml_get / yaml_get_list in yaml-get.sh; _yaml_get_requires_core_list), the kind table
# (ZBUILD_PLUGIN_KINDS / _required_hooks_for_kind), and validate_manifest.
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZBUILD_REGISTRY_MANIFEST_LOADED:-}" ]] && return 0
_ZBUILD_REGISTRY_MANIFEST_LOADED=1

# The engine's declared result-contract range (#1824). Sourced, not duplicated —
# validate_manifest refuses a plugin whose declared contract falls outside it.
_ZBUILD_MANIFEST_VALIDATION_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=../contract/version.sh
source "$_ZBUILD_MANIFEST_VALIDATION_DIR/../contract/version.sh"
# ADR-017 §11 (#1816): the config.router.* reader + its ranges. Sourced here so
# every existing reader of this file — validate_manifest below, and route.sh,
# which loads this file to reach the reader — gets it unchanged.
# shellcheck source=./manifest-router-budget.sh
source "$_ZBUILD_MANIFEST_VALIDATION_DIR/manifest-router-budget.sh"
# shellcheck source=./manifest-topics.sh
source "$_ZBUILD_MANIFEST_VALIDATION_DIR/manifest-topics.sh"
# shellcheck source=./manifest-calls.sh
source "$_ZBUILD_MANIFEST_VALIDATION_DIR/manifest-calls.sh"
# ADR-001 §"Declared events" (#1717): the ONE reader for `provides.events` + its
# shape rule. The event-bus owns them (it composes the known set on a path that
# cannot call back into this registry); borrowing them here keeps a manifest from
# being validated by one parser and read by another.
# shellcheck source=../event-bus/known-types.sh
source "$_ZBUILD_MANIFEST_VALIDATION_DIR/../event-bus/known-types.sh"
# #2152 (ADR-065 §4): the one-pass reader the prewarm fills from.
# shellcheck source=./manifest-index.sh
source "$_ZBUILD_MANIFEST_VALIDATION_DIR/manifest-index.sh"
# #2065: the requires.core vocabulary and its resolution rules. Sourced here
# rather than inlined so validate_manifest, the guard test and any future linter
# read ONE table — the field having two readers that disagreed is what let three
# plugins declare the router and load nothing.
# shellcheck source=./requires-core.sh
source "$_ZBUILD_MANIFEST_VALIDATION_DIR/requires-core.sh"

# ─── Valid plugin kinds ─────────────────────────────────────────────────────
# `persona` (#1304) is a DATA-only kind: identity metadata (role + perspective),
# no plugin.sh and no hooks. See _required_hooks_for_kind (returns "" for it) and
# the persona.role requirement in validate_manifest.
# `recovery` was RETIRED (#1900) — superseded by `disposition` (ADR-054 §6);
# reasoning in ADR-001's 2026-08-20 amendment. Do not re-add.
ZBUILD_PLUGIN_KINDS=(agent tool orchestrator claim-coordinator daemon persona)

# ─── What an output is about, and what a stage takes (ADR-071) ──────────────
# Each output names one topic; a stage's `takes:` names the topics its prompt's
# Previous work holds. #2569: a findings topic is named by what must change —
# the design, a test, or the code — the same words as a lens's fix:.
# shellcheck disable=SC2034  # read by manifest-topics.sh and its callers
ZBUILD_STAGE_TOPICS=(ask tests change design-findings test-findings code-findings)

# The YAML readers (yaml_get, yaml_get_v, yaml_get_list and their cache); a
# part that does not load fails the load (ADR-076 split).
# shellcheck source=./yaml-get.sh
source "$_ZBUILD_MANIFEST_VALIDATION_DIR/yaml-get.sh" || return 1

# _manifest_scalar_checks_v <var> <manifest> — `core=bad` when requires.core is
# a scalar, and `summary=OK|EMPTY` / `usage=OK|EMPTY` for the first top-level
# declaration of each, one per line (#287/#294, #1414). Read by the shell
# (#2466, ADR-065 §5: it was one awk a manifest).
_manifest_scalar_checks_v() {
    local -n _msc="$1"; local _msc_l _msc_in=0 _msc_bad=0 _msc_k _msc_v _msc_s=0 _msc_u=0
    _msc=""
    [[ -f "$2" ]] || return 0
    while IFS= read -r _msc_l || [[ -n "$_msc_l" ]]; do
        if [[ "$_msc_l" =~ ^requires:[[:space:]]*$ ]]; then _msc_in=1; continue; fi
        (( _msc_in )) && [[ "$_msc_l" =~ ^[a-zA-Z_] ]] && _msc_in=0
        if (( _msc_in && ! _msc_bad )) && [[ "$_msc_l" =~ ^[[:space:]]+core:[[:space:]]*[^[[:space:]] && ! "$_msc_l" =~ ^[[:space:]]+core:[[:space:]]*\[ ]]; then
            _msc+="core=bad"$'\n'; _msc_bad=1
        fi
        for _msc_k in summary usage; do
            [[ "$_msc_l" == "$_msc_k:"* ]] || continue
            if [[ "$_msc_k" == summary ]]; then (( _msc_s )) && continue; _msc_s=1; else (( _msc_u )) && continue; _msc_u=1; fi
            _msc_v="${_msc_l#*:}"; _msc_v="${_msc_v#"${_msc_v%%[![:space:]]*}"}"
            _msc_v="${_msc_v%%#*}"; _msc_v="${_msc_v%"${_msc_v##*[![:space:]]}"}"
            _msc_v="${_msc_v#[\"\']}"; _msc_v="${_msc_v%[\"\']}"
            if [[ -z "$_msc_v" ]]; then _msc+="$_msc_k=EMPTY"$'\n'; else _msc+="$_msc_k=OK"$'\n'; fi
        done
    done < "$2"
    return 0
}

# ─── _yaml_get_requires_core_list — parse requires: → core: list ────────────
# Emits one core item per line. Structurally parses ONLY the `requires:` →
# `core:` sub-block — so a stray `- redaction` outside that block does NOT
# satisfy the membership check (closes the #294 bypass surface).
# Handles both inline `core: [a, b]` and multi-line, and (since #2083) blank
# lines and comments interleaved anywhere in the list — leading, trailing or
# between items — without truncating it:
#   requires:
#     core:
#       - a
#       # why b is needed
#
#       - b
# The block still ends at the first line that is neither an item nor a
# comment/blank, so a sibling key (`plugins:`) or the next top-level section
# terminates it and a later `- ` list is never swept in.
_yaml_get_requires_core_list() {
    local -a _ygrc=()
    _yaml_get_requires_core_list_v _ygrc "$1"
    [[ ${#_ygrc[@]} -gt 0 ]] && printf '%s\n' "${_ygrc[@]}"
    return 0
}

# _yaml_get_requires_core_list_v <array_var> <manifest> — the same, into an
# array, read by the shell (#2466, ADR-065 §5: it runs for every manifest on
# every discovery walk; it was one awk each).
_yaml_get_requires_core_list_v() {
    local -n _ygr="$1"; local _ygr_f="$2" _ygr_l _ygr_it _ygr_in=0 _ygr_core=0 _ygr_ind=0
    local -a _ygr_items=()
    _ygr=()
    [[ -f "$_ygr_f" ]] || return 0
    while IFS= read -r _ygr_l || [[ -n "$_ygr_l" ]]; do
        if (( _ygr_core )); then
            if [[ "$_ygr_l" =~ ^([[:space:]]+)-[[:space:]]+(.*)$ ]]; then
                # An item deeper than `core:` itself.
                if (( ${#BASH_REMATCH[1]} > _ygr_ind )); then
                    _ygr_it="${BASH_REMATCH[2]}"; _ygr_it="${_ygr_it%%#*}"
                    _ygr_it="${_ygr_it%"${_ygr_it##*[![:space:]]}"}"
                    _ygr_it="${_ygr_it#[\"\']}"; _ygr_it="${_ygr_it%[\"\']}"
                    [[ -n "$_ygr_it" ]] && _ygr+=("$_ygr_it")
                fi
                continue
            fi
            # #2083: a blank or comment-only line is not the end of the list.
            [[ "$_ygr_l" =~ ^[[:space:]]*$ || "$_ygr_l" =~ ^[[:space:]]*# ]] && continue
            return 0
        fi
        if [[ "$_ygr_l" =~ ^requires:[[:space:]]*$ ]]; then _ygr_in=1; continue; fi
        (( _ygr_in )) || continue
        [[ "$_ygr_l" =~ ^[a-zA-Z_] ]] && { _ygr_in=0; continue; }
        if [[ "$_ygr_l" =~ ^[[:space:]]+core:[[:space:]]*\[([^]]*) ]]; then
            # Inline list: core: [a, b, c]
            IFS=',' read -r -a _ygr_items <<< "${BASH_REMATCH[1]}"
            for _ygr_it in ${_ygr_items[@]+"${_ygr_items[@]}"}; do
                _ygr_it="${_ygr_it#"${_ygr_it%%[![:space:]\"\']*}"}"; _ygr_it="${_ygr_it%"${_ygr_it##*[![:space:]\"\']}"}"
                [[ -n "$_ygr_it" ]] && _ygr+=("$_ygr_it")
            done
            return 0
        fi
        if [[ "$_ygr_l" =~ ^([[:space:]]+)core:[[:space:]]*$ ]]; then
            _ygr_core=1; _ygr_ind=${#BASH_REMATCH[1]}
        fi
    done < "$_ygr_f"
    return 0
}

# ─── _required_hooks_for_kind — ADR-001 §"Required hooks per kind" ──────────
# Returns space-separated required hook names for the given plugin kind.
# Empty output = "no specifically required hooks" (still allow cleanup).
_required_hooks_for_kind() { local _rhk; _required_hooks_for_kind_v _rhk "$1"; echo "$_rhk"; }
_required_hooks_for_kind_v() {
    local -n _rhko="$1"
    case "$2" in
        agent|tool|orchestrator) _rhko="run" ;;
        claim-coordinator)       _rhko="claim release heartbeat list_claims" ;;
        daemon)                  _rhko="tick" ;;
        *)                       _rhko="" ;;
    esac
}

# ─── validate_manifest ──────────────────────────────────────────────────────
# Checks required fields, kind validity, kind-specific hook presence, and the
# ADR-004 redaction requirement for agent plugins. Returns 0 if valid, 1 if not.
# Issues #287, #294: expands beyond the original 4-field check.
validate_manifest() {
    local manifest="$1"
    local errors=0

    if [[ ! -f "$manifest" ]]; then
        error "validate_manifest: file not found: $manifest"
        return 1
    fi

    for field in id name kind version; do
        local val; yaml_get_v val "$manifest" "$field"
        if [[ -z "$val" ]]; then
            error "validate_manifest($manifest): missing required field: $field"
            errors=$((errors + 1))
        fi
    done

    local kind; yaml_get_v kind "$manifest" "kind"
    if [[ -n "$kind" ]]; then
        local valid=0
        for k in "${ZBUILD_PLUGIN_KINDS[@]}"; do
            [[ "$k" == "$kind" ]] && valid=1
        done
        if [[ "$valid" -eq 0 ]]; then
            error "validate_manifest($manifest): invalid kind: $kind (expected one of: ${ZBUILD_PLUGIN_KINDS[*]})"
            errors=$((errors + 1))
        fi
    fi

    # ─── #2065: requires.core is RESOLVED, not just read ────────────────────
    # This one call replaces the hardcoded "the list contains the string
    # redaction" check that used to live here (ADR-004, hardened in #294). That
    # rule is not weakened — requires_core_check still refuses a kind: agent
    # that omits `redaction`, still reads the list with
    # _yaml_get_requires_core_list so a `- redaction` outside the requires.core
    # block does not satisfy it (the #294 bypass stays closed), and CLAUDE.md's
    # "all LLM-bound text passes through apply_scope_redaction, no exceptions"
    # stands. It is SUBSUMED by a stronger rule: naming an entry is no longer
    # enough, the entry has to resolve to a module the plugin can actually
    # reach. Keeping both here would have been two sites disagreeing about what
    # one field means, which is the shape #2060/#2061/#2062 shipped through.
    local _rc_entry _rc_reason _rc_lines
    requires_core_check_v _rc_lines "$manifest" || true
    while IFS=$'\t' read -r _rc_entry _rc_reason; do
        [[ -n "$_rc_entry" ]] || continue
        error "validate_manifest($manifest): requires.core '$_rc_entry' $_rc_reason"
        errors=$((errors + 1))
    done <<< "$_rc_lines"

    # kind: persona plugins (#1304) are DATA — a professional identity, no
    # plugin.sh and no hooks. They MUST declare a non-empty persona.role: the
    # noun phrase that slots into the stage/lens framing ("You are {role} …").
    # kind:persona is intentionally exempt from the kind:agent redaction check
    # above — persona text is redaction-covered at injection by the router
    # (ADR-043), not by the plugin declaring requires.core.redaction.
    if [[ "$kind" == "persona" ]]; then
        local _block_scalar_re='^[>|][-+]?$'
        local persona_role; yaml_get_v persona_role "$manifest" "persona.role"
        if [[ -z "$persona_role" ]]; then
            error "validate_manifest($manifest): kind: persona requires a non-empty 'persona.role' (the noun phrase for 'You are {role} for the target project.')"
            errors=$((errors + 1))
        elif [[ "$persona_role" =~ $_block_scalar_re ]]; then
            error "validate_manifest($manifest): 'persona.role' must be a single-line string, not a block scalar ('$persona_role'); use a plain value on the same line as the key"
            errors=$((errors + 1))
        fi
        local persona_perspective; yaml_get_v persona_perspective "$manifest" "persona.perspective"
        if [[ -z "$persona_perspective" ]]; then
            error "validate_manifest($manifest): kind: persona requires a non-empty 'persona.perspective' (#1569 — the behavior injected into the stage prompt). A persona with a role but no perspective is indistinguishable from an absent persona at the seam, so it is rejected loudly here."
            errors=$((errors + 1))
        elif [[ "$persona_perspective" =~ $_block_scalar_re ]]; then
            error "validate_manifest($manifest): 'persona.perspective' must be a single-line string, not a block scalar ('$persona_perspective'); use a plain value on the same line as the key"
            errors=$((errors + 1))
        fi
    fi

    # ─── #1824: result-contract version negotiation ─────────────────────────
    # A plugin declares which result contract it writes; the engine declares the
    # range it can read (core/contract/version.sh). Refused HERE, at load, so an
    # unreadable plugin cannot register — not at dispatch, where the run has
    # already paid for the stage and the misread looks like a bad result rather
    # than an unspeakable one. Never a warning: a version the engine cannot read
    # means every verdict it produces is uninterpretable.
    #
    # NB `provides.result_contract`, NOT `provides.schema_version`. The latter is
    # gone as of #1827: it versioned the ARTIFACT's own schema, but per-MANIFEST
    # while artifacts are per-OUTPUT, and it drifted unnoticed because nothing
    # read it — build declared 1 while summary.sh:193 wrote 4 (#602). That version
    # now lives where the artifact does, in `outputs[].type: <schema-id>@<n>`.
    # Same distinction verdict.sh:209 draws for the result file's own key.
    # #1850: checked for every plugin that writes a STAGE RESULT — one that
    # declares a `primary: true` output, which is the declaration "my result is
    # here" (ADR-054 §5). For such a plugin an absent declaration is v1, travels
    # the same path as a stated one, and is refused now that v1 is out of the
    # range: an absent version is a structural failure, never an implied v1.
    # A plugin with no primary output (a persona, an orch/memory/cache backend,
    # a helper the engine calls itself) writes no stage result, so it has no
    # result contract to declare; dispatched-stage-plugins-v2-test.sh checks
    # that no template dispatches one as a stage. Plain bash, no fork (ADR-065).
    local _decl_contract
    yaml_get_v _decl_contract "$manifest" "provides.result_contract" 2>/dev/null || true
    local _pid_c; yaml_get_v _pid_c "$manifest" "id" 2>/dev/null || true
    local _msg _has_prim=0 _hp_line
    while IFS= read -r _hp_line || [[ -n "$_hp_line" ]]; do
        [[ "$_hp_line" =~ ^[[:space:]]+primary:[[:space:]]*true ]] && { _has_prim=1; break; }
    done < "$manifest"
    # contract_version_check, in this shell: its message only on a refusal.
    if [[ $_has_prim -eq 1 || -n "$_decl_contract" ]] \
            && ! contract_version_supported "${_decl_contract:-$_ZBUILD_CONTRACT_DEFAULT}"; then
        _msg="$(contract_version_check "$_decl_contract" "plugin '${_pid_c:-unknown}'")"
        error "validate_manifest($manifest): $_msg"
        errors=$((errors + 1))
    fi
    # ADR-054 §5 (#1844): a v2 stage's result file IS its primary output. A
    # non-JSON primary (design.md, pr-url.txt) makes the engine read the stage
    # as v1 — its disposition and reason are never seen. (ADR-047 §3's
    # `<stage>-verdict.json` sidecar was v1's channel; #1850 retired it.)
    if [[ "$_decl_contract" =~ ^[0-9]+$ && "$_decl_contract" -ge "$_ZBUILD_CONTRACT_V2" ]]; then
        # Plain bash, no fork: this runs for every plugin at load (ADR-065).
        local _prim_c="" _pc_line _pc_in=0 _pc_path="" _pc_prim=0
        while IFS= read -r _pc_line || [[ -n "$_pc_line" ]]; do
            if [[ "$_pc_line" == outputs:* ]]; then _pc_in=1; continue; fi
            [[ $_pc_in -eq 1 ]] || continue
            [[ "$_pc_line" =~ ^[a-zA-Z_] ]] && break
            if [[ "$_pc_line" =~ ^[[:space:]]*-[[:space:]]*id: ]]; then
                [[ $_pc_prim -eq 1 && -n "$_pc_path" ]] && { _prim_c="$_pc_path"; break; }
                _pc_path=""; _pc_prim=0
            elif [[ "$_pc_line" =~ ^[[:space:]]+path:[[:space:]]*(.*)$ ]]; then
                _pc_path="${BASH_REMATCH[1]}"
                # Like the engine's reader: drop a trailing comment and quotes.
                [[ "$_pc_path" =~ ^(.*[^[:space:]])[[:space:]]+#.*$ ]] && _pc_path="${BASH_REMATCH[1]}"
                _pc_path="${_pc_path//\'/}"
            elif [[ "$_pc_line" =~ ^[[:space:]]+primary:[[:space:]]*true ]]; then
                _pc_prim=1
            fi
        done < "$manifest"
        [[ -z "$_prim_c" && $_pc_prim -eq 1 ]] && _prim_c="$_pc_path"
        _prim_c="${_prim_c//\"/}"
        if [[ -n "$_prim_c" && "$_prim_c" != *.json ]]; then
            error "validate_manifest($manifest): plugin '${_pid_c:-unknown}' declares result_contract ${_decl_contract} but its primary output is ${_prim_c} — a v2 stage's primary output must be its v2 result JSON (ADR-054 §5); make the result file primary and keep ${_prim_c##*/} as an ordinary output"
            errors=$((errors + 1))
        fi
    fi

    # ─── #287/#294: hooks per kind ──────────────────────────────────────────
    # Every kind-required hook must be declared in the manifest's hooks: block.
    # Backend plugins (those declaring `provides.role`) are invoked through
    # contract layers (cache_pull, memory_put, etc.) — not plugin_hook_call —
    # so they don't need lifecycle hooks. The check skips when role is set.
    if [[ -n "$kind" ]]; then
        local provides_role; yaml_get_v provides_role "$manifest" "provides.role" 2>/dev/null || true
        if [[ -z "$provides_role" ]]; then
            local required_hooks; _required_hooks_for_kind_v required_hooks "$kind"
            if [[ -n "$required_hooks" ]]; then
                local plugin_id_for_err; yaml_get_v plugin_id_for_err "$manifest" "id" 2>/dev/null || true
                local h
                for h in $required_hooks; do
                    local fn; yaml_get_v fn "$manifest" "hooks.$h" 2>/dev/null || true
                    if [[ -z "$fn" ]]; then
                        error "validate_manifest: plugin '${plugin_id_for_err:-unknown}' (kind: $kind) requires hook '$h' (declare under hooks: in the manifest)"
                        errors=$((errors + 1))
                    fi
                done
            fi
        fi
    fi

    # ─── #287/#294 requires.core is a list; #1414 summary/usage non-empty ────
    # One awk for all three (ADR-065 §5: this runs for every manifest on every
    # discovery walk). It prints `core=bad` and `summary=…` / `usage=…` lines.
    #
    # requires.core: a malformed `requires.core: redaction` (scalar instead of
    # list) is rejected. Scoped to the requires: block so an unrelated `core:`
    # line elsewhere in the manifest doesn't falsely trigger; an inline list is
    # OK (handled by _yaml_get_requires_core_list).
    #
    # summary + usage: if declared, each must be a non-empty string. Absent =
    # fine; present-but-empty = misconfiguration. The match is LITERAL and
    # TOP-LEVEL: `index($0, key":")==1` is true only when the line begins with
    # the exact key at column 0 — so it never matches an indented/nested key or
    # a line inside a block scalar, and (being index(), not a regex) the field
    # name is never interpreted as a pattern. The first declaration decides.
    local _chk
    _manifest_scalar_checks_v _chk "$manifest"
    if [[ $'\n'"$_chk"$'\n' == *$'\n'core=bad$'\n'* ]]; then
        error "validate_manifest($manifest): requires.core must be a YAML list (use 'core: [redaction, ...]' or '  - redaction')"
        errors=$((errors + 1))
    fi
    local doc_field
    for doc_field in summary usage; do
        if [[ $'\n'"$_chk"$'\n' == *$'\n'"$doc_field"=EMPTY$'\n'* ]]; then
            error "validate_manifest($manifest): '$doc_field' is declared but empty (must be a non-empty string)"
            errors=$((errors + 1))
        fi
    done

    # ─── Optional provides.events — ADR-001 §"Declared events" (#1717) ──────
    # A declared event stops the event-bus warning on every firing, so a malformed entry is a load-time failure, not a name that never matches an emit.
    local _ev _evs
    eb_manifest_events_invalid_v _evs "$manifest"
    while IFS= read -r _ev; do
        [[ -n "$_ev" ]] || continue
        error "validate_manifest($manifest): provides.events entry '$_ev' is not a valid event name (lowercase, dot-separated, e.g. 'acceptance.gate.pass')"
        errors=$((errors + 1))
    done <<< "$_evs"

    # ─── Optional config.router budget block — ADR-017 §11 (#1816) ──────────
    # A declared budget is load-bearing at dispatch, so it is checked here
    # rather than at read time: the resolver ignores anything it cannot use,
    # and an ignored budget is a stage silently running on the wrong one.
    local _rk _rv _rrange _rblock
    _manifest_router_block_v _rblock "$manifest"
    while read -r _rk _rv; do
        [[ -n "$_rk" ]] || continue
        local _rwords; _manifest_router_words_v _rwords "$_rk"
        if [[ -n "$_rwords" ]]; then
            [[ " $_rwords " == *" $_rv "* ]] && continue
            error "validate_manifest($manifest): config.router.$_rk must be one of: $_rwords, got: ${_rv:-<empty>}"
            errors=$((errors + 1))
            continue
        fi
        _manifest_router_range_v _rrange "$_rk"
        if [[ -z "$_rrange" ]]; then
            error "validate_manifest($manifest): unknown key '$_rk' under config.router (valid: $_ZBUILD_MANIFEST_ROUTER_KNOBS)"
            errors=$((errors + 1))
            continue
        fi
        local _min="${_rrange% *}" _max="${_rrange#* }"
        if ! [[ "$_rv" =~ ^[0-9]+$ ]] || [[ "$_rv" -lt "$_min" ]] || [[ "$_rv" -gt "$_max" ]]; then
            error "validate_manifest($manifest): config.router.$_rk must be an integer in $_min..$_max, got: ${_rv:-<empty>}"
            errors=$((errors + 1))
        fi
    done <<< "$_rblock"

    # ─── ADR-017 §12 (#2507): each model call, by name, with its tool words ─
    local _cerr=0
    _manifest_validate_calls "$manifest" || _cerr=$?
    errors=$((errors + _cerr))
    # ADR-051 §2: the persona each call runs as.
    local _perr=0
    _manifest_validate_personas "$manifest" || _perr=$?
    errors=$((errors + _perr))

    # ─── ADR-071: topics, takes: and finding_topics (manifest-topics.sh) ────
    local _terr=0
    _manifest_validate_topics "$manifest" || _terr=$?
    errors=$((errors + _terr))

    return $((errors > 0))
}
