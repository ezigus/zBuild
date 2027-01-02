#!/usr/bin/env bash
# Part of: core/pipeline/runner.sh
# core/pipeline/runner-main-start.sh — runner main's steps, each a function of its own (#2743,
# ADR-065 §6). They run in main's scope and use its locals. Each returns 0
# and is called bare, so errexit acts inside it as it did inline; what main
# does next is in _rn_next. Sourced library: do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # main's locals, set and read across its steps

# _runner_main_args — the command line and the run's paths.
_runner_main_args() {
    issue="" goal="" dry_run=false template="simple"
    resume_mode=false from_stage="" no_resume=false force=false
    # #963: self-host mode — redirect read-only contract-grammar libs to a
    # working-tree snapshot. Honors ZBUILD_SELF_HOST=1 (resolved after parse).
    self_host=false

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --issue)
                [[ -z "${2:-}" ]] && { error "--issue requires a value"; _usage; _rn_next="return:1"; return 0; }
                issue="$2"; shift 2 ;;
            --goal)
                [[ -z "${2:-}" ]] && { error "--goal requires a value"; _usage; _rn_next="return:1"; return 0; }
                goal="$2"; shift 2 ;;
            --template)
                [[ -z "${2:-}" ]] && { error "--template requires a value"; _usage; _rn_next="return:1"; return 0; }
                template="$2"; shift 2 ;;
            --dry-run)    dry_run=true;    shift ;;
            --resume)     resume_mode=true; shift ;;
            --no-resume)  no_resume=true;  shift ;;
            --force)      force=true;      shift ;;
            --self-host)  self_host=true;  shift ;;
            --from-stage)
                [[ -z "${2:-}" ]] && { error "--from-stage requires a value"; _usage; _rn_next="return:1"; return 0; }
                from_stage="$2"; shift 2 ;;
            --help|-h)  _usage; _rn_next="return:0"; return 0 ;;
            *) error "Unknown argument: $1"; _usage; _rn_next="return:1"; return 0 ;;
        esac
    done

    # #963: ZBUILD_SELF_HOST=1 is equivalent to the --self-host flag.
    [[ "${ZBUILD_SELF_HOST:-0}" == "1" ]] && self_host=true
    # #2225: the run's resume intent reaches every stage as ZBUILD_RESUME —
    # 1 (reuse prior work) unless --no-resume, and ZBUILD_RESUME=0 in the
    # environment is the same as the flag. Each stage decides what reuse means
    # for it; under 0, hydrate puts back only each stage's record numbering.
    ZBUILD_RESUME="$(_runner_resume_intent "$no_resume")"
    export ZBUILD_RESUME
    [[ "$ZBUILD_RESUME" == "0" ]] && no_resume=true

    # If no --issue/--goal but ZBUILD_STATE_FILE is set, read issue from state
    # so that auto-resume can proceed without an explicit --issue flag (#1805).
    if [[ -z "$issue" && -z "$goal" && -n "${ZBUILD_STATE_FILE:-}" && -f "${ZBUILD_STATE_FILE}" ]]; then
        _sf_issue="$(jq -r '.issue // ""' "${ZBUILD_STATE_FILE}" 2>/dev/null || true)"
        if [[ "$_sf_issue" =~ ^[0-9]+$ && "$_sf_issue" != "0" ]]; then
            issue="$_sf_issue"
        fi
    fi
    # Also try the latest link for the per-run layout when ZBUILD_STATE_FILE is
    # unset (ADR-059 §1 / #1805 DSENTR-2): state lives at runs/<run_id>/.
    if [[ -z "$issue" && -z "$goal" && -z "${ZBUILD_STATE_FILE:-}" ]]; then
        _runner_latest_run_dir_v _ls_dir "${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
        if [[ -n "$_ls_dir" ]]; then
            _ls_issue="$(jq -r '.issue // ""' "$_ls_dir/pipeline-state.json" 2>/dev/null || true)"
            [[ "$_ls_issue" =~ ^[0-9]+$ && "$_ls_issue" != "0" ]] && issue="$_ls_issue"
        fi
    fi
    if [[ -z "$issue" && -z "$goal" ]]; then
        error "Must specify --issue <N> or --goal \"<text>\""
        _usage
        _rn_next="return:1"; return 0
    fi

    plugins_root="${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}"
    # #1614: fill the manifest cache HERE, in main()'s own shell. yaml_get was
    # 6,338 awk spawns per run (~13s of 27s); most call sites read it inside $( ),
    # and a cache written in a command substitution dies with that subshell — so
    # the fill has to happen in a shell that every later subshell descends from.
    # Cheap no-op when the cache is disabled or the root does not exist.
    if declare -F yaml_cache_prewarm >/dev/null 2>&1; then
        yaml_cache_prewarm "$plugins_root"
    fi
    state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
    # #887: when neither ZBUILD_STATE_DIR nor ZBUILD_STATE_FILE is set, a fresh
    # run roots its state under runs/<run_id>/ so concurrent runs never share a
    # state dir / artifacts. Explicit overrides (tests, CLI resume) win and skip
    # the re-root. Resolved here; applied once run_id is known (fresh-start block).
    _state_is_default=false
    [[ -z "${ZBUILD_STATE_DIR:-}" && -z "${ZBUILD_STATE_FILE:-}" ]] && _state_is_default=true
    # Per-repo overrides live under the target repo's working tree (#653/#724
    # Copilot finding): use $PWD, not $_ZBUILD_ROOT (the install tree).
    if ! template_file="$(resolve_template_file "$template" "$PWD" 2>&1)"; then
        error "$template_file"
        _rn_next="return:1"; return 0
    fi

    # Cross-check: ZBUILD_STATE_FILE vs --issue (issue #296 Δ-4)
    # Placed before --dry-run so dry-run also surfaces mismatches.
    # Fail-closed on corrupt state files (rather than letting get_state_field
    # silently return its default and skip the check).
    if [[ -n "${ZBUILD_STATE_FILE:-}" && -n "$issue" && "$issue" != "0" \
          && -f "${ZBUILD_STATE_FILE}" ]]; then
        if ! jq empty "${ZBUILD_STATE_FILE}" >/dev/null 2>&1; then
            error "ZBUILD_STATE_FILE='${ZBUILD_STATE_FILE}' is not valid JSON; refusing to honor it alongside --issue $issue (fail-closed)"
            _rn_next="return:1"; return 0
        fi
        _existing_issue="$(jq -r '.issue // ""' "${ZBUILD_STATE_FILE}" 2>/dev/null || true)"
        if [[ -n "$_existing_issue" && "$_existing_issue" != "null" \
              && "$_existing_issue" != "0" && "$_existing_issue" != "$issue" ]]; then
            error "ZBUILD_STATE_FILE points at run for issue $_existing_issue but --issue is $issue (mismatch); aborting to avoid silent override"
            _rn_next="return:1"; return 0
        fi
    fi
    return 0
}

# _runner_main_template — the template: found, loaded and checked; the stages it runs.
_runner_main_template() {
    # Load template. All three failure modes fail closed (#1283, ADR-067 §3 — the
    # mechanic no longer carries a hardcoded built-in stage roster):
    #   - template FILE missing (resolve_template_file returns a non-existent
    #     path) → error, abort (rc=2).
    #   - file EXISTS but load_template fails → a genuine config error, e.g. an
    #     invalid merge_policy enum (#1057 review): surface its stderr (no
    #     2>/dev/null) and abort.
    #   - loads cleanly but defines no stages → malformed template, abort.
    active_stages=()
    if [[ ! -f "$template_file" ]]; then
        # ADR-067 §3: fail-closed. The old built-in fallback list hardcoded stage
        # names (intake security-lens output — `output` was never a real stage) in
        # the mechanic. A run/preview needs a valid template; a missing one is a
        # config error, not a silent bogus roster. (No --template defaults to the
        # shipped `simple` template, which resolves; this branch fires only on an
        # explicitly-named template whose file is absent.)
        error "Template '$template' not found (no file at '$template_file'); cannot run without a valid template — check the --template name or install the template"
        _rn_next="return:1"; return 0
    elif ! load_template "$template_file"; then
        error "Failed to load template '$template' (see error above); aborting"
        _rn_next="return:1"; return 0
    elif [[ ${#_TPL_STAGES[@]} -gt 0 ]]; then
        active_stages=("${_TPL_STAGES[@]}")
        # #1826: _TPL_STAGES is an ARRAY and so cannot be exported, but the `map:`
        # arm dispatches through a generated standalone script that inherits only
        # the environment. This scalar is the resolved flow that script needs to
        # build the producer index. A map stands for its stages (ADR-021 §1).
        _rn_flow=(); template_flow_stages_v _rn_flow
        export ZBUILD_INPUTS_FLOW="${_rn_flow[*]}"
        info "merge_policy: ${_TPL_MERGE_POLICY:-auto_unless_flagged}"
        # ADR-027 §1: resolvability preflight — the sole membership fence (the old
        # hardcoded-roster fence is deleted, #1299). Every leaf in the resolved
        # template flow MUST resolve to a plugin via resolve_stage_plugin
        # (role-then-id, ADR-054). An unresolved leaf ERRORS at load — fail-closed,
        # matching the strictness of the membership check it replaces. Runs HERE
        # (not in template.sh) because template.sh has no plugin resolver when
        # sourced standalone; dispatch.sh (resolve_stage_plugin) + ZBUILD_PLUGINS_ROOT
        # are both available in the runner.
        # NOT in --dry-run: dry-run is a plan PREVIEW that deliberately tolerates
        # unregistered plugins and reports each as "(no plugin registered)" — it
        # must not fail-closed on the very condition it exists to surface.
        # A resumed run is checked too (#2748): a plugin gone since is refused
        # here, by name, before any stage runs.
        if ! $dry_run && ! _runner_validate_leaf_resolvability active_stages "$plugins_root"; then
            _runner_preflight_refuse unresolved_stage "Failed to load template '$template' — a stage resolves to no plugin (see above); aborting"
            _rn_next="return:1"; return 0
        fi
        # #2482 (ADR-054): every stage declares its own id prefix, checked before
        # any stage runs — a resumed run too (its stages write ids), not --dry-run.
        if ! $dry_run && ! zb_id_prefixes_check; then
            _runner_preflight_refuse id_prefix "Failed to load template '$template' — a stage's id prefix is missing or shared (see above); aborting"
            _rn_next="return:1"; return 0
        fi
    else
        # ADR-067 §3: fail-closed (was a hardcoded built-in roster). A template that
        # loads but declares zero stages is malformed — an empty pipeline can't run.
        error "Template '$template' defines no stages; cannot run an empty pipeline (the template is malformed)"
        _rn_next="return:1"; return 0
    fi

    # ADR-077 (#496) pre-flight inter-stage data contract validator, always on
    # (audit F25). Runs BEFORE the --dry-run branch so dry-run also surfaces
    # contract violations; a violation writes a state stub with status:
    # preflight_failed (ADR-021 amendment).
    {
        _cv_stages_nl=""; _runner_preflight_state_file _cv_sf
        printf -v _cv_stages_nl '%s\n' ${_rn_flow[@]+"${_rn_flow[@]}"}
        if ! _contract_validate_pipeline "$_cv_stages_nl" "$plugins_root" "$_cv_sf"; then
            _runner_preflight_refuse "" "Pre-flight contract validation failed. See above."
            _rn_next="return:1"; return 0
        fi
    }

    # R4a (#1805): --from-stage needs an explicit --resume; an automatic
    # resume does not count. Checked before the persona preflight, so its
    # reason is the one shown.
    if [[ -n "$from_stage" ]] && ! $resume_mode; then
        error "--from-stage is only valid with --resume"
        _usage
        _rn_next="return:1"; return 0
    fi
    # ADR-054 (#1318): startup preflight — persona bindings + requires.plugins; always refuses (audit F25).
    # Every run but a --dry-run preview, a resumed one too (#2748).
    if ! _runner_startup_preflight_gate "$dry_run"; then
        _runner_preflight_refuse startup_preflight "Startup preflight validation failed. See above."
        _rn_next="return:1"; return 0
    fi

    # ADR-049 §Phase-1.1 (#1360): vision-document admission gate.
    # Runs BEFORE the --dry-run branch so dry-run also enforces vision conformance.
    # Mode resolves via vision_gate_mode: ZBUILD_VISION_GATE env > .zbuild/config.yaml
    # vision.gate > built-in default (enforce). Set either to `off` to skip the gate
    # entirely ("just run" without a vision document).
    {
        _vg_mode="$(vision_gate_mode)"
        if [[ "$_vg_mode" != "off" ]]; then
            _vg_path=""
            _vg_path="$(load_vision_doc "$PWD" 2>/dev/null)" || true
            if [[ -z "$_vg_path" ]]; then
                _vg_search_hint=".zbuild/vision.md"
                if [[ "$_vg_mode" == "enforce" ]]; then
                    _runner_preflight_refuse vision_missing "Vision document not found (searched: $_vg_search_hint). Run: zbuild vision init"
                    _rn_next="return:1"; return 0
                else
                    warn "Vision document not found (searched: $_vg_search_hint). Run: zbuild vision init"
                fi
            else
                _vg_diag=""
                if ! _vg_diag="$(validate_vision_doc "$_vg_path" 2>&1)"; then
                    [[ -n "$_vg_diag" ]] && printf '%s\n' "$_vg_diag" >&2
                    if [[ "$_vg_mode" == "enforce" ]]; then
                        _runner_preflight_refuse vision_invalid "Vision document validation failed. Fix the issues above or run: zbuild vision init --condense"
                        _rn_next="return:1"; return 0
                    else
                        warn "Vision document validation failed. Fix the issues above or run: zbuild vision init --condense"
                    fi
                fi
            fi
        fi
    }

    if $dry_run; then
        info "Pipeline plan (dry-run, template=$template) — issue=${issue:-} goal=${goal:-}"
        for stage in ${_rn_flow[@]+"${_rn_flow[@]}"}; do   # the plugin its stage file names
            if zb_stage_plugin_dir_v plugin_dir "$stage" "$plugins_root"; then
                printf "  stage: %-20s → plugin: %s\n" "$stage" "${plugin_dir##*/}"
            else
                printf "  stage: %-20s → (%s)\n" "$stage" "$_ZB_STAGE_WHY"
            fi
        done
        _rn_next="return:0"; return 0
    fi

    # ADR-021 §5 (#1944): resolve the per-run wall-clock limit BEFORE creating
    # the state file so a misconfigured value aborts with no state artifact.
    # template_max_run_s() is available because load_template() ran above.
    if ! _runner_resolve_run_limit_s; then
        error "run limit is misconfigured — see above; aborting before any stage runs"
        _rn_next="return:1"; return 0
    fi

    mkdir -p "$state_dir"
    # Honor ZBUILD_STATE_FILE when set (e.g. by `pipeline resume --run-id`)
    # Cross-check vs --issue happened earlier (before --dry-run); see #296 Δ-4.
    if [[ -n "${ZBUILD_STATE_FILE:-}" ]]; then
        state_file="$ZBUILD_STATE_FILE"
        state_dir="$(dirname "$state_file")"
    else
        state_file="$state_dir/pipeline-state.json"
    fi
    _runner_state_file="$state_file"

    # Validate --from-stage against active_stages now that we have the stage list.
    # Cycle IDs (from _TPL_CYCLES) are also valid targets: --from-stage <cycle-id>
    # skips all stages before the cycle and dispatches the cycle as the first unit.
    if [[ -n "$from_stage" ]]; then
        _fs_valid=false
        for _fs_s in "${active_stages[@]}"; do
            [[ "$_fs_s" == "$from_stage" ]] && { _fs_valid=true; break; }
        done
        # Also accept cycle IDs — cycles appear in _TPL_CYCLES, not _TPL_STAGES.
        if ! $_fs_valid && declare -p _TPL_CYCLES >/dev/null 2>&1; then
            for _fv_cyc in "${_TPL_CYCLES[@]}"; do
                [[ "$_fv_cyc" == "$from_stage" ]] && { _fs_valid=true; break; }
            done
        fi
        if ! $_fs_valid; then
            error "--from-stage '$from_stage' is not a known stage (active stages: ${active_stages[*]})"
            _rn_next="return:1"; return 0
        fi
    fi
    return 0
}
