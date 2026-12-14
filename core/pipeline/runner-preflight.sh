#!/usr/bin/env bash
# core/pipeline/runner-preflight.sh — usage and the checks before a run starts
# Part of: core/pipeline/runner.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

_usage() {
    # Usage shown on error or --help. Unix convention: stderr (#619).
    cat >&2 <<EOF
Usage: runner.sh --issue <N>|--goal "<text>" [--dry-run] [--template <id>]
                 [--resume] [--from-stage <stage>] [--no-resume] [--force]
  --issue <N>       GitHub issue number to work
  --goal "<text>"   Pipeline goal description (alternative to --issue)
  --dry-run         Print the stage plan without executing anything
  --template <id>   Pipeline template to use (default: simple)
  --resume          Resume an existing run (skip completed stages)
  --from-stage <s>  Skip ahead to stage <s> when resuming (emits warning)
  --no-resume       Recreate: start fresh even if a state exists and restore no
                    prior-run work (default: resume, reusing prior work;
                    ZBUILD_RESUME=0 is the same, #2225)
  --force           Resume even if status=aborted
  --self-host       Dogfood zBuild's own engine: redirect read-only contract-
                    grammar libs to a working-tree snapshot (#963, ADR-023)

Environment:
  ZBUILD_PLATFORM_OVERRIDE  Force a single platform; detection short-circuits.
  ZBUILD_SCOPE_PATHS        Newline-delimited scope paths; written as '+ <path>' entries.
  ZBUILD_SELF_HOST          Set to 1 to enable self-host mode (same as --self-host).
  ZBUILD_CONTRACT_LIB_DIR   Override dir contract-reader stages source grammar libs from.
EOF
}

# ─── _runner_validate_leaf_resolvability <stages_arr_name> <plugins_root> ─────
# ADR-047 §5: the manifest-derived membership fence — the sole membership
# enforcement (the old hardcoded-roster fence is deleted, #1299). Every leaf in the
# resolved template flow must resolve to a plugin via resolve_stage_plugin
# (role-then-id, ADR-042); an unresolved leaf names the id.
#
# It is a CONTRACT check, so it is gated by the SAME ZBUILD_CONTRACT_VALIDATOR mode
# the inter-stage contract-validator uses (they must agree). Load-time membership
# enforcement is the ENFORCE-mode job; the opt-out modes (warn/off) skip it — so
# this preflight is a TRUE NO-OP whenever enforcement is off and never perturbs the
# mock-roster suites that drive runner.sh under warn (they resolve their leaves at
# dispatch via mocked plugin_hook_call, not through a real registry):
#   - enforce (default, real runs) / unset → ERROR fail-closed (rc=2). This is the
#     load-time guarantee that replaces the old canonical membership gate.
#   - warn / off (or any unknown mode)     → skip. Dispatch-time resolution
#     (resolve_stage_plugin in the stage loop) still fails a genuinely-missing
#     plugin mid-run — the backstop for opt-out runs.
# Takes the stage array BY NAME to avoid a subshell copy on read.
_runner_validate_leaf_resolvability() {
    local _arr_name="$1" plugins_root="$2"
    # Only enforce gates at load; warn/off/unknown are opt-outs → no-op. (The
    # default is enforce, matching contract-validator's default; unknown modes
    # degrade to non-enforce, exactly as contract-validator degrades them to warn.)
    [[ "${ZBUILD_CONTRACT_VALIDATOR:-enforce}" == "enforce" ]] || return 0
    # Validate the array name is a plain identifier before binding the nameref
    # below — never bind a name assembled from unvalidated input (Copilot #1290:
    # injection footgun). Callers pass a literal ("active_stages"), so a
    # non-identifier is a programming error, not runtime data.
    if [[ ! "$_arr_name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        error "_runner_validate_leaf_resolvability: invalid array name '${_arr_name}'"
        return 1
    fi
    # bash errors on a nameref that resolves to itself; reject it with our own
    # message rather than a raw "circular name reference" from the shell.
    if [[ "$_arr_name" == "_stages" ]]; then
        error "_runner_validate_leaf_resolvability: array name '_stages' collides with the nameref"
        return 1
    fi
    # Warm the manifest cache in THIS shell before resolving anything. Every
    # resolution below reads manifests through `$( )`, and an associative-array
    # write inside a command substitution dies with that subshell — so a lazily
    # filled cache is never inherited (#1614, the reason yaml_cache_prewarm
    # exists and main() calls it at line ~1370).
    #
    # main() is not the only entry point. Tests source this file and call helpers
    # directly, never reaching that prewarm, and then every lookup forks awk:
    # template-resolvability-preflight-test.sh made 28,068 yaml_get calls with
    # ZERO cache hits, at real 150s / user 52s / sys 81s — kernel time 1.55x
    # user, which is process creation, not computation. Prewarming here took it
    # to 82.75s with sys 81s -> 45s.
    #
    # Here and not in setup_test_env: the prewarm costs 1.32s, and 570 test
    # files would pay ~747s for it to benefit the few that resolve plugins.
    # Measured before choosing the seam.
    #
    # Idempotent: a second call re-reads the same keys, which are now cache
    # hits. Cheap no-op in production, where main() has already warmed it.
    if declare -F yaml_cache_prewarm >/dev/null 2>&1; then
        yaml_cache_prewarm "$plugins_root"
    fi
    # Discovery too, for the same reason and in the same shell: it validates
    # every manifest on every call (~1.47s even with the yaml cache warm) and
    # runs once per leaf. 19 leaves x 2 templates was 38 full re-validations of
    # an unchanged tree.
    if declare -F discover_plugins >/dev/null 2>&1; then
        discover_plugins "$plugins_root" >/dev/null 2>&1 || true
    fi
    local -n _stages="${_arr_name}"
    local _leaf _ok=1
    # The always-run stages too: one that cannot run would surface only as an
    # event at the run's end, after nothing was released or saved (ADR-078).
    for _leaf in "${_stages[@]+"${_stages[@]}"}" ${_TPL_ALWAYS_RUN[@]+"${_TPL_ALWAYS_RUN[@]}"}; do
        [[ -z "$_leaf" ]] && continue
        # A loop or map is a mechanism, not a stage (ADR-078): a loop's members
        # are already in the list; a map's stages are checked by their names.
        local _t_var="_TPL_STAGE_TYPE_${_leaf//-/_}" _e_var="_TPL_MAP_ELEMENTS_${_leaf//-/_}" _pf_s
        local -a _pf_list=("$_leaf")
        case "${!_t_var:-leaf}" in
            cycle|parallel) continue ;;
            map) IFS=, read -r -a _pf_list <<< "${!_e_var:-}" ;;
        esac
        for _pf_s in "${_pf_list[@]+"${_pf_list[@]}"}"; do
            if ! zb_stage_plugin_dir_v _ZB_PF_DIR "$_pf_s" "$plugins_root"; then
                error "load_template: $_ZB_STAGE_WHY (ADR-078: every stage the template names has a stage file, config/stages/<stage>.yaml, whose runs: names a plugin)"
                _ok=0
            fi
        done
    done
    [[ $_ok -eq 1 ]]
}

# ─── _runner_validate_startup_preflight [violation_fixture] (ADR-051 §warn-first) ──
# Aggregation SKELETON (#1318 / D1): owns the violations[]/fail_count collection,
# the render-all-at-once block (same pattern as _contract_validate_pipeline) and the
# warn/enforce/off mode dispatch. Separate gate from _runner_validate_leaf_
# resolvability — it covers non-contract elements the DAG validator does not address.
#
# It deliberately contributes NO checks of its own yet. The concrete producers land
# downstream, each against the discriminating fixtures #1605 pre-stages:
#   - persona-binding existence (PERSONA_MISSING) → #1320 (D3)
#   - requires.plugins resolution (PLUGIN_MISSING) → #1321 (D4)
# An earlier draft carried both checks here, untested; the requires.plugins one was
# an acknowledged approximation that raised spurious PLUGIN_MISSING for any entry
# naming an ordinary plugin. Shipping checks no test discriminates is the green-but-
# inert shape #1605 exists to prevent, so they were removed rather than carried.
#
# Deliberate divergence from _runner_validate_leaf_resolvability: the DEFAULT mode
# here is WARN (not enforce). This lands warn-first so operators see failures before
# enforcement is mandatory. Set ZBUILD_CONTRACT_VALIDATOR=enforce to fail-closed.
# ZBUILD_CONTRACT_VALIDATOR=off is a full no-op (skips all checks, emits nothing).
#
# The optional first argument is a synthetic violation fixture: it injects one
# pre-formed violation so the aggregation, rendering and mode dispatch are testable
# before any real producer exists. A non-empty string yields exactly one violation;
# empty (or omitted) yields none. Runtime call sites in runner.sh pass no argument,
# so until D3/D4 land the live path always renders nothing and returns 0.
# _runner_template_personas <template> — every persona the template names, one
# "<where>|<persona id>" per line: <where> is the section, or section/element
# for a map element's own persona (ADR-051 §2).
_runner_template_personas() {
    awk '
        function indent(s,   i) { i = 0; while (substr(s, i+1, 1) == " ") i++; return i }
        /^[[:space:]]*#/ { next }
        /^[A-Za-z_][A-Za-z0-9_-]*:/ { sec = $0; sub(/:.*/, "", sec); el = ""; els_ind = -1; next }
        /^[[:space:]]+elements:[[:space:]]*$/ { els_ind = indent($0); next }
        els_ind >= 0 && /[^[:space:]]/ && indent($0) <= els_ind { els_ind = -1; el = "" }
        els_ind >= 0 && /^[[:space:]]+-[[:space:]]/ {
            el = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", el); sub(/^id:[[:space:]]*/, "", el)
            sub(/[[:space:]]*#.*/, "", el); gsub(/[[:space:]]/, "", el); next
        }
        /^[[:space:]]+persona:[[:space:]]*[^[:space:]#]/ {
            id = $0; sub(/^[[:space:]]+persona:[[:space:]]*/, "", id); sub(/[[:space:]]*#.*/, "", id)
            gsub(/[[:space:]"\047]/, "", id)
            print (el != "" ? sec "/" el : sec) "|" id
        }
    ' "$1" 2>/dev/null
}

# shellcheck disable=SC2120  # $1 is used by unit tests; runtime call sites pass no arg
_runner_validate_startup_preflight() {
    local _violation_fixture="${1:-}"
    local mode="${ZBUILD_CONTRACT_VALIDATOR:-warn}"
    case "$mode" in
        warn|enforce|off) ;;
        *) mode="warn" ;;
    esac

    # off = complete no-op, no output
    [[ "$mode" == "off" ]] && return 0

    local -a violations=()
    local fail_count=0

    # Synthetic violation fixture for unit tests — non-empty arg injects one violation.
    if [[ -n "$_violation_fixture" ]]; then
        violations+=("${_violation_fixture}|SYNTHETIC|fixture|synthetic violation injected by test fixture")
        fail_count=$((fail_count + 1))
    fi

    # ADR-051 §2 (amended 2026-10-12): every persona the template names — a
    # stage's pin, a map element's, the config default — exists in the target
    # repository's .zbuild/plugins/persona or the install. A misspelt persona
    # must not quietly run as generic, so this refuses in warn mode too.
    # #2538 (amended 2026-11-14): and every persona a manifest names for a call
    # — the plugins this run dispatches (its plugins root) and the repository's.
    # Each id is looked up once, in this shell.
    local _persona_missing=0 _pw _pid _pdir _pmf _plist _prr="${ZBUILD_REPO_ROOT:-}"
    local -A _pseen=()
    # shellcheck source=/dev/null  # followed, it re-reads runner.sh's own includes
    declare -F persona_find_dir_v >/dev/null 2>&1 \
        || source "$_ZBUILD_ROOT/scripts/lib/persona-resolve.sh" 2>/dev/null || true
    # shellcheck source=/dev/null  # followed, it re-reads runner.sh's own includes
    declare -F manifest_personas_v >/dev/null 2>&1 \
        || source "$_ZBUILD_ROOT/core/plugin-registry/manifest-calls.sh" 2>/dev/null || true
    _runner_persona_check() {   # <where> <id> <who names it>
        [[ -n "$2" && -z "${_pseen[$2]:-}" ]] || return 0
        _pseen[$2]=1
        persona_find_dir_v _pdir "$2" "$_prr" && return 0
        violations+=("${1}|PERSONA_MISSING|${2}|${3} names persona '${2}', which is in neither the repository's .zbuild/plugins/persona nor the install")
        fail_count=$((fail_count + 1)); _persona_missing=1
    }
    # The stage files of the stages this run runs (ADR-078), each once.
    local -a _pf_sfs=() _pf_st=(); local _pf_s _pf_f
    template_flow_stages_v _pf_st; _pf_st+=(${_TPL_ALWAYS_RUN[@]+"${_TPL_ALWAYS_RUN[@]}"})
    for _pf_s in "${_pf_st[@]+"${_pf_st[@]}"}"; do
        _inputs_stage_manifest_v _pf_f "$_pf_s" 2>/dev/null || continue
        [[ " ${_pf_sfs[*]+"${_pf_sfs[*]}"} " == *" $_pf_f "* ]] || _pf_sfs+=("$_pf_f")
    done
    if declare -F persona_find_dir_v >/dev/null 2>&1; then
        if [[ -n "${_TPL_SOURCE_FILE:-}" && -f "$_TPL_SOURCE_FILE" ]]; then
            while IFS='|' read -r _pw _pid; do
                _runner_persona_check "$_pw" "$_pid" "the template"
            done < <(_runner_template_personas "$_TPL_SOURCE_FILE")
        fi
        if declare -F manifest_personas_v >/dev/null 2>&1; then
            # ADR-078: the personas a stage's calls run as are in its stage file.
            for _pmf in "${_pf_sfs[@]+"${_pf_sfs[@]}"}"; do
                [[ -f "$_pmf" ]] || continue
                manifest_personas_v _plist "$_pmf"
                while IFS= read -r _pid; do
                    _runner_persona_check "$_pmf" "$_pid" "the manifest, for a call,"
                done <<< "$_plist"
            done
        fi
    fi
    unset -f _runner_persona_check

    # ADR-017 §12 (#2507): every tool word of every stage's calls — the
    # install's and the repository's — is one its provider can supply. A call
    # that would run without a tool it needs refuses the run, in warn mode too.
    local _tools_bad=0 _tw _tl
    declare -F route_calls_unsupported_v >/dev/null 2>&1 \
        || source "$_ZBUILD_ROOT/core/router/call-tools.sh" 2>/dev/null || true
    if declare -F route_calls_unsupported_v >/dev/null 2>&1; then
        # ADR-078: a stage's calls are in its stage file.
        route_calls_unsupported_v _tw "${ZBUILD_MODELS_FILE:-$_ZBUILD_ROOT/config/models.json}" "${_pf_sfs[@]+"${_pf_sfs[@]}"}"
        while IFS= read -r _tl; do
            [[ -n "$_tl" ]] || continue
            local _tr="${_tl#* call }"
            violations+=("${_tl%% *}|TOOLS_UNSUPPORTED|${_tr%%:*}|${_tl//|//}")
            fail_count=$((fail_count + 1)); _tools_bad=1
        done <<< "$_tw"
    fi

    # No violations → clean
    [[ $fail_count -eq 0 ]] && return 0

    # Render all violations in a single block (render-all-at-once pattern).
    # #1826 moved the loop itself into _inputs_render_violations so the
    # pre-dispatch input presence check reuses it instead of being a third
    # aggregation loop; the rendered bytes are unchanged.
    _inputs_render_violations \
        "Startup preflight: persona bindings, required plugins or call tools are unresolvable:" \
        "Fix: ensure the declared persona id exists under plugins/persona/<id>/manifest.yaml,
     that each requires.plugins entry names an installable plugin, and that each
     call's tools (calls: in its manifest) are words its provider can supply.
     See docs/adr/ADR-051-engine-owned-stage-keyed-data-provision.md." \
        "${violations[@]}"

    # Emit event (best-effort)
    if declare -F eb_emit_event >/dev/null 2>&1; then
        eb_emit_event "pipeline.preflight.fail" \
            "reason=startup_preflight" \
            "violation_count=$fail_count" \
            "mode=$mode" 2>/dev/null || true
    fi

    if [[ "$mode" == "warn" && "$_persona_missing" -eq 0 && "$_tools_bad" -eq 0 ]]; then
        printf '  ZBUILD_CONTRACT_VALIDATOR=warn — continuing despite startup preflight violations. Set =enforce to fail-fast.\n\n' >&2
        return 0
    fi

    # enforce: fail-closed
    return 1
}

# _runner_resume_intent <no_resume:true|false> — 1 (resume: reuse prior work)
# or 0 (recreate). The default is to resume (#2225); --no-resume, or
# ZBUILD_RESUME=0 already in the environment, recreates.
_runner_resume_intent() {
    if [[ "${1:-false}" == "true" || "${ZBUILD_RESUME:-1}" == "0" ]]; then
        printf '0'
    else
        printf '1'
    fi
}

# _runner_startup_preflight_gate <dry_run> <resume_mode> (ADR-051 §warn-first, #1318)
# Testable gateway: calls _runner_validate_startup_preflight only when neither
# --dry-run nor --resume is active, matching the leaf_resolvability exemption.
# Extracted so the call-site condition is independently unit-testable (SPEC-5).
_runner_startup_preflight_gate() {
    local dry_run="${1:-false}" resume_mode="${2:-false}"
    if ! $dry_run && ! $resume_mode; then
        _runner_validate_startup_preflight || return $?
    fi
    return 0
}
