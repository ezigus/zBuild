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
  ZBUILD_SELF_HOST          Set to 1 to enable self-host mode (same as --self-host).
  ZBUILD_CONTRACT_LIB_DIR   Override dir contract-reader stages source grammar libs from.
EOF
}

# ─── _runner_validate_leaf_resolvability <stages_arr_name> <plugins_root> ─────
# ADR-027 §1: the manifest-derived membership fence — the sole membership
# enforcement (the old hardcoded-roster fence is deleted, #1299). Every leaf in the
# resolved template flow must resolve to a plugin via resolve_stage_plugin
# (role-then-id, ADR-054); an unresolved leaf names the id.
#
# Always on (audit F25): a run whose stage no plugin runs is refused at load.
# Takes the stage array BY NAME to avoid a subshell copy on read.
_runner_validate_leaf_resolvability() {
    local _arr_name="$1" plugins_root="$2"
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
    # event at the run's end, after nothing was released or saved (ADR-054).
    for _leaf in "${_stages[@]+"${_stages[@]}"}" ${_TPL_ALWAYS_RUN[@]+"${_TPL_ALWAYS_RUN[@]}"}; do
        [[ -z "$_leaf" ]] && continue
        # A loop or map is a mechanism, not a stage (ADR-054): a loop's members
        # are already in the list; a map's stages are checked by their names.
        local _t_var="_TPL_STAGE_TYPE_${_leaf//-/_}" _e_var="_TPL_MAP_ELEMENTS_${_leaf//-/_}" _pf_s
        local -a _pf_list=("$_leaf")
        case "${!_t_var:-leaf}" in
            cycle) continue ;;
            map) IFS=, read -r -a _pf_list <<< "${!_e_var:-}" ;;
        esac
        for _pf_s in "${_pf_list[@]+"${_pf_list[@]}"}"; do
            if ! zb_stage_plugin_dir_v _ZB_PF_DIR "$_pf_s" "$plugins_root"; then
                error "load_template: $_ZB_STAGE_WHY (ADR-054: every stage the template names has a stage file, config/stages/<stage>.yaml, whose runs: names a plugin)"
                _ok=0
            fi
        done
    done
    [[ $_ok -eq 1 ]]
}

# _runner_template_personas <template> — every persona the template names, one
# "<where>|<persona id>" per line: <where> is the section, or section/element
# for a map element's own persona (ADR-054 §8).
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

# _runner_validate_startup_preflight [violation_fixture] (ADR-054) — every
# persona the template and the stages' calls name exists, and every call's tools
# are ones its provider supplies. Any problem refuses the run (no switch, audit
# F25); --dry-run does not run it, a resumed run does (#2748;
# _runner_startup_preflight_gate, ADR-054). A non-empty argument adds one made-up problem, for tests.
# shellcheck disable=SC2120  # $1 is used by unit tests; runtime call sites pass no arg
_runner_validate_startup_preflight() {
    local _violation_fixture="${1:-}"
    local -a violations=()
    local fail_count=0

    # Synthetic violation fixture for unit tests — non-empty arg injects one violation.
    if [[ -n "$_violation_fixture" ]]; then
        violations+=("${_violation_fixture}|SYNTHETIC|fixture|synthetic violation injected by test fixture")
        fail_count=$((fail_count + 1))
    fi

    # ADR-054 §8 (amended 2026-10-12): every persona the template names — a
    # stage's pin, a map element's, the config default — exists in the target
    # repository's .zbuild/plugins/persona or the install. A misspelt persona
    # must not quietly run as generic.
    # #2538 (amended 2026-11-14): and every persona a manifest names for a call
    # — the plugins this run dispatches (its plugins root) and the repository's.
    # Each id is looked up once, in this shell.
    local _pw _pid _pdir _pmf _plist _prr="${ZBUILD_REPO_ROOT:-}"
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
        fail_count=$((fail_count + 1))
    }
    # The stage files of the stages this run runs (ADR-054), each once.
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
        # ADR-054 §8: a stage's ZBUILD_<STAGE>_PERSONA wins over both; a misspelt
        # one would otherwise send no persona at all (resolve_persona's name).
        local _pf_v
        for _pf_s in "${_pf_st[@]+"${_pf_st[@]}"}"; do
            _pf_v="${_pf_s//-/_}"; _pf_v="ZBUILD_${_pf_v^^}_PERSONA"
            _runner_persona_check "$_pf_v" "${!_pf_v:-}" "$_pf_v"
        done
        if declare -F manifest_personas_v >/dev/null 2>&1; then
            # ADR-054: the personas a stage's calls run as are in its stage file.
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

    # ADR-003 §3 (#2507): every tool word of every stage's calls — the
    # install's and the repository's — is one its provider can supply. A call
    # that would run without a tool it needs refuses the run.
    local _tw _tl
    declare -F route_calls_unsupported_v >/dev/null 2>&1 \
        || source "$_ZBUILD_ROOT/core/router/call-tools.sh" 2>/dev/null || true
    if declare -F route_calls_unsupported_v >/dev/null 2>&1; then
        # ADR-054: a stage's calls are in its stage file.
        route_calls_unsupported_v _tw "${ZBUILD_MODELS_FILE:-$_ZBUILD_ROOT/config/models.json}" "${_pf_sfs[@]+"${_pf_sfs[@]}"}"
        while IFS= read -r _tl; do
            [[ -n "$_tl" ]] || continue
            local _tr="${_tl#* call }"
            violations+=("${_tl%% *}|TOOLS_UNSUPPORTED|${_tr%%:*}|${_tl//|//}")
            fail_count=$((fail_count + 1))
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
     See docs/adr/ADR-054-stages-and-plugins.md." \
        "${violations[@]}"

    return 1
}

# _runner_preflight_refuse <reason> <message> — every start-up refusal ends here
# (#2748): the message on stderr, the refusal's record (zb_preflight_record; an
# empty reason when the check wrote it itself), pipeline.end and the end banner.
_runner_preflight_refuse() {
    error "$2"
    local _sf; _runner_preflight_state_file _sf
    # A refused resume is checked before its run's id is read: its end names
    # that run, from the state file that holds it (a fresh run, never).
    [[ -n "${_runner_run_id:-}" || "${resume_mode:-false}" != true || ! -s "$_sf" ]] \
        || _runner_run_id="$(jq -r '.run_id // empty' "$_sf" 2>/dev/null || true)"
    _runner_run_id="${_runner_run_id:-${ZBUILD_RUN_ID:-preflight}}"
    _runner_issue="${_runner_issue:-${issue:-0}}"
    : "${_RUNNER_PIPELINE_START_MS:=$(_runner_now_ms)}"
    [[ -z "$1" ]] || zb_preflight_record "$_sf" "$1"
    eb_emit_event "pipeline.end" "status=preflight_failed" \
        "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
    _render_pipeline_end "preflight_failed"
    return 1
}

# _runner_preflight_state_file <var> — the state file a refusal's stub goes to,
# set into <var> (no subshell). Empty in the default layout (neither
# ZBUILD_STATE_FILE nor ZBUILD_STATE_DIR set): there the root's
# pipeline-state.json is read before <root>/latest, so a stub would hide the
# run to resume (#2748); the events say why instead.
_runner_preflight_state_file() {
    local _f="${ZBUILD_STATE_FILE:-}"
    [[ -n "$_f" || -z "${ZBUILD_STATE_DIR:-}" ]] || _f="$ZBUILD_STATE_DIR/pipeline-state.json"
    printf -v "$1" '%s' "$_f"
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

# _runner_startup_preflight_gate <dry_run> (ADR-054, #1318): runs the startup
# preflight on every run, a resumed one too (#2748), but not a --dry-run preview.
_runner_startup_preflight_gate() {
    local dry_run="${1:-false}"
    if ! $dry_run; then
        _runner_validate_startup_preflight || return $?
    fi
    return 0
}
