# route-entry.sh — route_to_model, its CLI form, redaction, provider, model lookup and budget. Moved from route.sh (move only); sourced by it.

# route_to_model <tier> <prompt> [--skip-precondition] [--model <id>]
# Exit codes: 0=success, 1=recoverable, 2=fatal
#
# C6 precondition: most-recent event for the current (run_id, stage) must be
# `redaction.applied` — scoped per-stage so concurrent parallel-group members
# each enforce their own redaction (ADR-021 §1). See ARCHITECTURE.md §3 /
# ADR-004. `--skip-precondition` requires operator override
# (ZBUILD_SCOPE_OVERRIDE=1 + token file). ADR-054.
route_to_model() {
    _ROUTE_LAST_BUDGET_EXHAUSTED=0   # #2187: set by the call path on a turn-budget hit
    declare -F _router_clear_budget_marker >/dev/null 2>&1 && _router_clear_budget_marker
    # #2582: the failed-call mark describes the last call too.
    declare -F _router_clear_call_failed_marker >/dev/null 2>&1 && _router_clear_call_failed_marker
    if [[ $# -lt 2 ]]; then
        error "route_to_model requires <tier> <prompt>"
        return 2
    fi
    local tier="$1" prompt="$2"
    local skip_precondition=false model_override="" _prev_arg=""
    for arg in "${@:3}"; do
        [[ "$arg" == "--skip-precondition" ]] && skip_precondition=true
        [[ "${_prev_arg}" == "--model" ]] && model_override="$arg"
        _prev_arg="$arg"
    done

    if [[ ! "$tier" =~ ^T[0-4]$ ]]; then
        error "invalid tier '$tier' — must be T0-T4"; return 2
    fi
    if [[ "$tier" == "T0" ]]; then
        error "T0 (WASM) not implemented in Phase 0.5"; return 2
    fi

    # ADR-004 (redaction by construction): ensure the prompt is redacted BEFORE
    # the model call. If a plugin already redacted (its redaction.applied is the
    # most-recent event for this run/stage) we proceed unchanged; otherwise the
    # router redacts now and hands _route_call_claude the redacted text. On a
    # fail-closed refusal (missing/empty manifest, no override) this returns 2.
    # The model is looked up first: the provider it names decides how the
    # stage's persona reaches the model, which redaction must know (ADR-054).
    _route_lookup_model "$tier" "$model_override"          || return $?
    _route_call_tools_prepare                              || return $?
    _route_ensure_redaction "$tier" "$skip_precondition" "$prompt" || return $?
    prompt="$_ROUTE_REDACTED_PROMPT"

    # ADR-003 (#455): precedence-aware timeout resolution.
    # per-stage template router.timeout_s > ZBUILD_ROUTER_TIMEOUT env > 300s default.
    # #2584 (ADR-027): the dispatch's one record of both limits (zb_call_limits_v).
    local secs _ROUTE_CALL_TURNS=""; zb_call_limits_v secs _ROUTE_CALL_TURNS
    if [[ ! "$secs" =~ ^[0-9]+$ ]] || [[ "$secs" -eq 0 ]]; then
        error "ZBUILD_ROUTER_TIMEOUT must be a positive integer (>=1), got: $secs"; return 2
    fi

    _route_emit_model_route "$tier" "$secs"
    _route_check_budget "$tier" || return $?

    # #481: split LLM-kind stage I/O so input banner emits BEFORE the LLM call
    # and output banner emits AFTER. The two halves are paired by reserved seq.
    # Capture failure must not fail the router — best-effort throughout.
    local _stage_io_seq=""
    local -a _capture_meta_extra=()
    if [[ -n "${ZBUILD_CURRENT_STAGE:-}" ]]; then
        if [[ -n "${ZBUILD_ROUTER_ARTIFACT_ID:-}" ]]; then
            _capture_meta_extra+=( --metadata "artifact=$ZBUILD_ROUTER_ARTIFACT_ID" )
        fi
        # Direct call (not $()) so begin's assoc-array state survives in
        # the caller's shell — $() in a subshell would lose the pending map.
        stage_io_begin \
            --stage "$ZBUILD_CURRENT_STAGE" \
            --kind llm \
            --input "$prompt" \
            --metadata "tier=$tier" \
            "${_capture_meta_extra[@]}" >/dev/null 2>&1 || true
        _stage_io_seq="$_STAGE_IO_LAST_SEQ"
    fi

    _ROUTE_RESPONSE=""
    local _call_rc=0
    _route_call_claude "$tier" "$prompt" "$secs" || _call_rc=$?
    if [[ "$_call_rc" -ne 0 ]]; then
        # #2582 (ADR-054 §5): the model call failed, however it failed (no
        # binary, a failed run, an empty or unreadable reply) — one mark, here.
        _router_arm_call_failed_marker
        # On error, close the begin so it doesn't orphan into the EXIT trap.
        if [[ -n "$_stage_io_seq" ]]; then
            stage_io_end \
                --stage "$ZBUILD_CURRENT_STAGE" \
                --kind llm \
                --seq "$_stage_io_seq" \
                --output "${_ROUTE_RESPONSE:-}" \
                --metadata "model_id=$_ROUTE_MODEL_ID" \
                --metadata "error=true" \
                >/dev/null 2>&1 || true
        fi
        return "$_call_rc"
    fi

    _route_emit_outcome "$tier" "$secs"
    _route_update_ledger

    if [[ -n "$_stage_io_seq" ]]; then
        stage_io_end \
            --stage "$ZBUILD_CURRENT_STAGE" \
            --kind llm \
            --seq "$_stage_io_seq" \
            --output "$_ROUTE_RESPONSE" \
            --metadata "model_id=$_ROUTE_MODEL_ID" \
            --metadata "input_tokens=${_ROUTE_INPUT_TOKENS:-0}" \
            --metadata "output_tokens=${_ROUTE_OUTPUT_TOKENS:-0}" \
            --metadata "cache_read=${_ROUTE_CACHE_READ:-0}" \
            --metadata "cache_creation=${_ROUTE_CACHE_CREATION:-0}" \
            >/dev/null || true
    fi

    printf '%s\n' "$_ROUTE_RESPONSE"
    return 0
}

# route_to_model_cli <tier> <prompt> [extra route_to_model args...]
# Invoke the router from a STANDALONE CLI command (outside a pipeline run) with
# redaction-BY-CONSTRUCTION — never --skip-precondition, never a scope-override
# token. When already inside a run, pass through unchanged. Otherwise provision an
# EPHEMERAL run context (temp events log + a concrete-dirs scope manifest) so
# route_to_model's normal _route_ensure_redaction/_route_redact_prompt path does
# REAL redaction instead of the no-manifest passthrough, then tear it down.
route_to_model_cli() {
    if [[ $# -lt 2 ]]; then
        error "route_to_model_cli requires <tier> <prompt>"
        return 2
    fi
    local tier="$1" prompt="$2"
    shift 2

    # Already in a run → the runner has set the manifest/events; do not disturb.
    if [[ -n "${ZBUILD_RUN_ID:-}" && -n "${ZBUILD_EVENTS_JSONL:-}" ]]; then
        route_to_model "$tier" "$prompt" "$@"
        return $?
    fi

    # Standalone: build an ephemeral context. The concrete top-level dirs (NOT the
    # universal-allow `+ ./`) make apply_scope_redaction wrap out-of-scope paths
    # (e.g. /etc/passwd, absolute $HOME paths) while in-repo paths pass through.
    local _ev _man _rc=0
    _ev="$(mktemp "$(zbuild_engine_tmpdir)/zb-cli-events.XXXXXX")" || { error "route_to_model_cli: mktemp events failed"; return 2; }
    _man="$(mktemp "$(zbuild_engine_tmpdir)/zb-cli-scope.XXXXXX")" || { rm -f "$_ev"; error "route_to_model_cli: mktemp manifest failed"; return 2; }
    printf '+ core/\n+ scripts/\n+ plugins/\n+ tests/\n+ docs/\n+ config/\n' > "$_man"

    ZBUILD_RUN_ID="cli-$$" \
    ZBUILD_EVENTS_JSONL="$_ev" \
    ZBUILD_SCOPE_MANIFEST="$_man" \
        route_to_model "$tier" "$prompt" "$@" || _rc=$?

    rm -f "$_ev" "$_man"
    return "$_rc"
}

# ── Shared state set by helpers ──────────────────────────────────────────────
_ROUTE_MODEL_ID="" _ROUTE_PROVIDER="" _ROUTE_FAMILY="" _ROUTE_MODEL_USED="" _ROUTE_CALL_COST="" _ROUTE_CLI_VERSION=""
_ROUTE_CACHE_ELIGIBLE="false" _ROUTE_OVERRIDE_SOURCE="" _ROUTE_RESPONSE=""
_ROUTE_INPUT_TOKENS=0 _ROUTE_OUTPUT_TOKENS=0
_ROUTE_CACHE_READ=0 _ROUTE_CACHE_CREATION=0

# Wave 15-G (#687): claude is spawned in its own process group so the loop
# signal handler can TERM/KILL the entire tree (claude + any helpers it
# spawns) — not just the top-level PID. The narrow per-PID kill from Wave
# 8 (#612) leaves trap-ignoring or fork-spawning children alive, so SIGINT
# can take many seconds to unwind. With a PG kill we can guarantee a
# bounded grace window. The group comes from `set -m` at the spawn (#2056):
# bash job control makes a backgrounded job a process-group leader, which is
# POSIX and behaves the same on macOS and Linux. It replaced `setsid -w`, which
# does not exist on macOS — there the guarantee silently degraded to a per-PID
# kill and every descendant survived an abort.
# ADR-027 (#469): captured tool_uses[] envelope when JSON output mode is active.
# Empty when JSON mode off or envelope lacked the field. Consumers (review
# audit) read this AFTER route_to_model returns. Not exported to subshells —
# valid only within the parent shell that sourced route.sh.
_ROUTE_TOOL_USES_JSON="[]"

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
