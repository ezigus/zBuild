# route-prepare.sh — what a call needs first: redaction, provider, model lookup and budget. Moved from route.sh (move only); sourced by it.
# Its callers see zbuild_engine_tmpdir and the rest of helpers.sh: route.sh sources it first.

# ─── _route_redact_prompt <input_file> <output_file> [cycle_id] [allowlist] ──
# Shared redaction step for BOTH single-shot route_to_model and route_to_model_loop
# (ADR-004). When ZBUILD_SCOPE_MANIFEST names a readable manifest, delegate to
# apply_scope_redaction (which emits the canonical redaction.applied on success,
# or redaction.refused fail-closed on a missing/empty manifest). When no manifest
# is configured (unit-test / bootstrap mode) fall back to a passthrough copy plus
# a redaction.applied stub, so the by-construction invariant still holds. The
# allowlist defaults to ZBUILD_SCOPE_ALLOWLIST (no longer exported by the runner, #2508)
# and is ADDITIVE to the manifest's own `+ path` allowlist.
# Returns apply_scope_redaction's rc (0 ok / 1 fail-closed refusal / 2 io) in the
# manifest path, or 0 in the passthrough-stub path.
_route_redact_prompt() {
    local input="$1" output="$2" cycle_id="${3:-0}"
    local allowlist="${4:-${ZBUILD_SCOPE_ALLOWLIST:-}}"
    local manifest="${ZBUILD_SCOPE_MANIFEST:-}"

    # ADR-067 §2 (amended): a stage composes its whole prompt — its own three
    # parts and the engine's three blocks — with stage_prompt_compose. The
    # router adds nothing and edits nothing; for a model call a dispatched stage
    # makes, it only checks the contract order and refuses a prompt that breaks
    # it, rather than send a stage a prompt without its repository, its previous
    # work or its rules. A call outside any stage (no ZBUILD_PLUGIN_DIR) is not
    # a stage prompt and is not held to it.
    _ROUTE_PROMPT_REFUSED=0
    if [[ -n "${ZBUILD_PLUGIN_DIR:-}" ]]; then
        declare -F stage_prompt_check >/dev/null 2>&1 \
            || source "$_ZBUILD_ROOT/scripts/lib/stage-prompt.sh" 2>/dev/null || true
        if ! stage_prompt_check "$input"; then
            _ROUTE_PROMPT_REFUSED=1
            eb_emit_event "router.prompt.refused" "stage=${ZBUILD_CURRENT_STAGE:-}" \
                "reason=not_in_contract_order" 2>/dev/null || true
            printf 'router: refusing the %s prompt — it is not in the contract order (ADR-067 §2): compose it with stage_prompt_compose\n' \
                "${ZBUILD_CURRENT_STAGE:-stage}" >&2
            return 1
        fi
        # ADR-054: a provider that cannot take an agent gets the persona as the
        # prompt's first section — here, so it rides the redaction below.
        _route_persona_prepare
        _route_persona_into_prompt "$input"
        _route_persona_redact "$manifest" "$allowlist" "$cycle_id"
    fi

    # #2379 (ADR-004): every prompt is redacted — private paths are taken out —
    # whether or not the run has a scope manifest; the scope no longer decides
    # what a stage sees.
    declare -F apply_scope_redaction >/dev/null 2>&1 \
        || source "$_ZBUILD_ROOT/core/redaction/scope-redaction.sh" 2>/dev/null || true
    local _rc=0
    apply_scope_redaction "$input" "$output" "$manifest" "$allowlist" "$cycle_id" \
        >/dev/null 2>&1 || _rc=$?
    return "$_rc"
}

# ─── _route_ensure_redaction <tier> <skip:bool> <prompt> ─────────────────────
# ADR-004 (redaction by construction). Supersedes the former C6 precondition
# (_route_check_precondition): instead of REFUSING when the prompt was not
# already redacted, the router REDACTS it now. Backward-compatible with the ~8
# plugins that still self-redact — when the most-recent event for this
# (run_id, stage) is already redaction.applied we proceed unchanged (no double
# redaction / double emit). Sets _ROUTE_REDACTED_PROMPT to the text the router
# should send. Returns 0 to proceed, 2 to refuse (fail-closed).
#
# Fail-closed is preserved: a configured-but-missing/empty manifest makes
# apply_scope_redaction emit redaction.refused (rc1) and we refuse the call —
# exactly as C6 did. Degenerate environments (no run_id / no events log) also
# stay fail-closed, since we cannot scope or emit reliably there.
#
# ADR-021 §1: the "already redacted" check is scoped per-stage so concurrent
# parallel-group members each dedup on THEIR OWN redaction.applied rather than a
# sibling's interleaved event. The static lint (scripts/lib/lint-stage-io.sh) +
# the fact that route_to_model[_loop] is the ONLY model path remain the real
# anti-bypass guarantee (ADR-004 §Enforcement).
_ROUTE_REDACTED_PROMPT=""
_route_ensure_redaction() {
    local tier="$1" skip_precondition="$2" prompt="$3"
    _ROUTE_REDACTED_PROMPT="$prompt"

    # Operator override (--skip-precondition): audited bypass, no redaction.
    if $skip_precondition; then
        local override_token="${HOME}/.zbuild/scope-override-token"
        local override_ok=false
        if [[ "${ZBUILD_SCOPE_OVERRIDE:-0}" == "1" && -f "$override_token" ]]; then
            local token_run_id; token_run_id="$(cat "$override_token" 2>/dev/null || echo "")"
            local rid="${ZBUILD_RUN_ID:-bootstrap}"
            [[ "$token_run_id" == "$rid" ]] && override_ok=true
        fi
        if ! $override_ok; then
            error "router redaction refused: --skip-precondition requires ZBUILD_SCOPE_OVERRIDE=1 + ~/.zbuild/scope-override-token containing run_id (or 'bootstrap' if RUN_ID unset)"
            eb_emit_event "router.precondition.refused" \
                "tier=$tier" "reason=skip_without_override" \
                "run_id_state=${ZBUILD_RUN_ID:+set}${ZBUILD_RUN_ID:-unset}" 2>/dev/null || true
            return 2
        fi
        eb_emit_event "router.precondition.skipped" \
            "tier=$tier" "reason=skip_precondition_flag" \
            "run_id_state=${ZBUILD_RUN_ID:+set}${ZBUILD_RUN_ID:-unset}" 2>/dev/null || true
        return 0
    fi

    local run_id="${ZBUILD_RUN_ID:-}" events_log="${ZBUILD_EVENTS_JSONL:-}"
    local stage="${ZBUILD_CURRENT_STAGE:-}"

    # Degenerate environments: cannot scope/emit reliably → fail-closed
    # (unchanged from C6). In production the runner always sets both.
    if [[ -z "$run_id" ]]; then
        error "router redaction refused: ZBUILD_RUN_ID is unset; cannot scope/emit redaction"
        eb_emit_event "router.precondition.refused" "tier=$tier" "reason=no_run_id" 2>/dev/null || true
        return 2
    fi
    if [[ -z "$events_log" || ! -f "$events_log" ]]; then
        error "router redaction refused: ZBUILD_EVENTS_JSONL='${events_log}' missing; cannot emit redaction for run_id=$run_id"
        eb_emit_event "router.precondition.refused" "tier=$tier" "reason=no_events_log" 2>/dev/null || true
        return 2
    fi

    # Already redacted by the caller? (per-stage dedup — see ADR-021 §1 note above.)
    local last_event_type
    if [[ -n "$stage" ]]; then
        last_event_type="$(jq -r --arg rid "$run_id" --arg st "$stage" \
            'select(.run_id == $rid and (.stage // "") == $st) | .type' "$events_log" 2>/dev/null | tail -1 || true)"
    else
        last_event_type="$(jq -r --arg rid "$run_id" \
            'select(.run_id == $rid) | .type' "$events_log" 2>/dev/null | tail -1 || true)"
    fi
    if [[ "$last_event_type" == "redaction.applied" ]]; then
        # Caller already redacted — proceed with the caller's (redacted) prompt.
        return 0
    fi

    # ── Router redacts by construction now. ──
    local _tmp_in _tmp_out _rc=0
    if ! _tmp_in="$(mktemp "$(zbuild_engine_tmpdir)/zb-route-redact-in.XXXXXX" 2>/dev/null)"; then
        error "router redaction refused: mktemp failed"
        eb_emit_event "router.precondition.refused" "tier=$tier" "reason=mktemp_failed" 2>/dev/null || true
        return 2
    fi
    if ! _tmp_out="$(mktemp "$(zbuild_engine_tmpdir)/zb-route-redact-out.XXXXXX" 2>/dev/null)"; then
        rm -f "$_tmp_in"
        error "router redaction refused: mktemp failed"
        eb_emit_event "router.precondition.refused" "tier=$tier" "reason=mktemp_failed" 2>/dev/null || true
        return 2
    fi
    printf '%s' "$prompt" > "$_tmp_in"
    _route_redact_prompt "$_tmp_in" "$_tmp_out" 0 "${ZBUILD_SCOPE_ALLOWLIST:-}" || _rc=$?
    if [[ "$_rc" -eq 0 ]]; then
        _ROUTE_REDACTED_PROMPT="$(cat "$_tmp_out" 2>/dev/null || printf '%s' "$prompt")"
        rm -f "$_tmp_in" "$_tmp_out"
        return 0
    fi
    rm -f "$_tmp_in" "$_tmp_out"
    # A stage prompt out of the contract order was refused and said so
    # (router.prompt.refused); the manifest is not the cause.
    [[ "${_ROUTE_PROMPT_REFUSED:-0}" == "1" ]] && return 2
    # Fail-closed: apply_scope_redaction refused (missing/empty manifest, no
    # override) or hit an I/O error. redaction.refused was already emitted there.
    error "router redaction refused (fail-closed) — scope manifest missing/empty for run_id=$run_id stage=${stage:-<none>}"
    return 2
}

# ─── _route_provider_load <provider> ─────────────────────────────────────────
# Sources core/router/providers/<provider>.sh (ADR-003 amendment). The name is
# validated so a models.json value cannot climb out of providers/.
_route_provider_load() {
    local p="${1:-}" f
    [[ "$p" =~ ^[a-z][a-z0-9_-]*$ ]] || return 1
    f="$_ZBUILD_ROOT/core/router/providers/$p.sh"
    [[ -f "$f" ]] || return 1
    # shellcheck source=providers/anthropic.sh
    source "$f"
    declare -F "provider_${p//-/_}_resolve" >/dev/null 2>&1
}

# ─── _route_lookup_model <tier> <model_override> ─────────────────────────────
# Resolves the model for a tier. A candidate names {provider, family}; the
# provider module turns the family into the model to request — for anthropic,
# the CLI alias that always means the newest model of that family. A pinned
# `id` wins. Cost never comes from here: it is the provider's to report per call.
# Sets _ROUTE_MODEL_ID, _ROUTE_PROVIDER, _ROUTE_FAMILY, _ROUTE_CACHE_ELIGIBLE,
# _ROUTE_OVERRIDE_SOURCE.
_route_lookup_model() {
    local tier="$1" model_override="$2"

    local models_file="${ZBUILD_MODELS_FILE:-$_ZBUILD_ROOT/config/models.json}"
    if [[ ! -f "$models_file" ]]; then
        error "models.json not found: $models_file"; return 2
    fi

    # One jq reads the tier (#2565, ADR-065): its class, whether it has a first
    # candidate, and that candidate's fields, unit-separated (\x1f, not a tab:
    # `read` collapses runs of whitespace IFS characters, so an empty field
    # would shift every field after it).
    local class _tier_line _has_cand _pin
    # A candidate list that is not an array of objects reads as none, so an
    # override or ZBUILD_PLUGIN_MODEL still routes, as when candidates were
    # read only without one.
    _tier_line="$(jq -r --arg t "$tier" '.tiers[$t] as $x
        | (if ($x.candidates | type) == "array" then ($x.candidates[0] | objects) // null else null end) as $c
        | [($x.class // ""), (if $c == null then "0" else "1" end),
           ($c.provider // ""), ($c.family // ""), ($c.id // ""),
           (($c.cache_eligible // false) | tostring)] | join("\u001f")' "$models_file" 2>/dev/null)" \
        || { error "failed to parse models.json for tier $tier"; return 2; }
    IFS=$'\x1f' read -r class _has_cand _ROUTE_PROVIDER _ROUTE_FAMILY _pin _ROUTE_CACHE_ELIGIBLE <<< "$_tier_line"
    if [[ -z "$class" ]]; then
        error "tier $tier not found in models.json"; return 2
    fi

    if [[ -n "$model_override" ]]; then
        _ROUTE_MODEL_ID="$model_override"
        _ROUTE_OVERRIDE_SOURCE="flag"
        _ROUTE_PROVIDER="anthropic" _ROUTE_FAMILY="" _ROUTE_CACHE_ELIGIBLE="false"
        _route_provider_load anthropic || true
    elif [[ -n "${ZBUILD_PLUGIN_MODEL:-}" ]]; then
        _ROUTE_MODEL_ID="$ZBUILD_PLUGIN_MODEL"
        _ROUTE_OVERRIDE_SOURCE="env"
        _ROUTE_PROVIDER="anthropic" _ROUTE_FAMILY="" _ROUTE_CACHE_ELIGIBLE="false"
        _route_provider_load anthropic || true
    else
        if [[ "$_has_cand" != 1 ]]; then
            error "no candidates for tier $tier"; return 1
        fi
        _ROUTE_PROVIDER="${_ROUTE_PROVIDER:-anthropic}"
        if ! _route_provider_load "$_ROUTE_PROVIDER"; then
            error "tier $tier names provider '$_ROUTE_PROVIDER', which has no module (core/router/providers/$_ROUTE_PROVIDER.sh)"
            return 2
        fi
        if [[ -n "$_pin" ]]; then
            _ROUTE_MODEL_ID="$_pin"; _ROUTE_OVERRIDE_SOURCE="candidates[0].id"
        elif ! _ROUTE_MODEL_ID="$("provider_${_ROUTE_PROVIDER//-/_}_resolve" "$_ROUTE_FAMILY")" || [[ -z "$_ROUTE_MODEL_ID" ]]; then
            error "provider '$_ROUTE_PROVIDER' cannot resolve family '${_ROUTE_FAMILY:-<none>}' for tier $tier"
            return 2
        else
            _ROUTE_OVERRIDE_SOURCE="provider:${_ROUTE_PROVIDER}/${_ROUTE_FAMILY}"
        fi
    fi
    return 0
}

# The limits a stage's model calls run under (_route_manifest_knob,
# _route_resolve_knob, _route_resolve_timeout, _route_resolve_max_turns) live in
# scripts/lib/stage-limits.sh, sourced above, so the engine states to every
# stage the same numbers this router enforces (ADR-067 §2).

# ─── _route_emit_model_route <tier> <timeout_s> ──────────────────────────────
_route_emit_model_route() {
    local tier="$1" secs="${2:-}"
    eb_emit_event "model.route" \
        "tier=$tier" \
        "model_id=$_ROUTE_MODEL_ID" \
        "provider=${_ROUTE_PROVIDER:-}" \
        "recommended=$_ROUTE_MODEL_ID" \
        "applied=$_ROUTE_MODEL_ID" \
        "selector=${_ROUTE_OVERRIDE_SOURCE}" \
        "override_source=${_ROUTE_OVERRIDE_SOURCE}" \
        "family=${_ROUTE_FAMILY:-}" \
        "cache_eligible=${_ROUTE_CACHE_ELIGIBLE}" \
        "timeout_s=${secs}"
}

# ─── _route_check_budget <tier> ──────────────────────────────────────────────
# Returns 1 (recoverable) if ZBUILD_BUDGET_USD is set and exceeded.
_route_check_budget() {
    local tier="$1"
    local _budget_usd="${ZBUILD_BUDGET_USD:-}"
    [[ -z "$_budget_usd" ]] && return 0
    # A call in this run whose cost the provider could not report means the
    # ledger cannot prove the run is under the cap — refuse rather than guess.
    if [[ -n "${ZBUILD_STATE_DIR:-}" && -f "$ZBUILD_STATE_DIR/runtime/cost-unknown" ]]; then
        error "router: a call's cost could not be determined this run — refusing model call for tier=$tier under budget ${_budget_usd}"
        eb_emit_event "cost.budget_exceeded" "tier=$tier" \
            "model_id=$_ROUTE_MODEL_ID" "spent=unknown" "budget=${_budget_usd}" 2>/dev/null || true
        return 1
    fi

    local _ledger_file="${ZBUILD_COST_LEDGER:-${HOME}/.zbuild/cost-ledger.jsonl}"
    local _total_cost=0
    [[ -f "$_ledger_file" ]] && \
        _total_cost="$(awk '{s+=$1} END{printf "%.6f", s+0}' "$_ledger_file" 2>/dev/null || echo 0)"

    local _over_budget
    _over_budget="$(awk -v tot="$_total_cost" -v bud="$_budget_usd" \
        'BEGIN{print (tot+0 >= bud+0) ? "1" : "0"}')"
    if [[ "$_over_budget" == "1" ]]; then
        error "router: token budget exceeded (spent=${_total_cost} budget=${_budget_usd}) — refusing model call for tier=$tier"
        eb_emit_event "cost.budget_exceeded" "tier=$tier" \
            "model_id=$_ROUTE_MODEL_ID" "spent=${_total_cost}" "budget=${_budget_usd}" 2>/dev/null || true
        return 1
    fi
    return 0
}
