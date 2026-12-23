# cli-pipeline.sh — zbuild pipeline. Moved from scripts/zbuild (move only); sourced by its
# case arm, so it shares the CLI's arguments, shift and exit.

        REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
        # _cli_engine_guards <dev> — the engine a pipeline runs from (sets
        # _engine_root, and _engine_rec to its install record or nothing): never inside the repository it works on, and installed by
        # install.sh (ADR-023 §1). --dev-engine / ZBUILD_DEV_ENGINE=1 lets either
        # through on purpose, with a warning. pipeline start and resume both ask.
        _cli_engine_guards() {
            local dev="$1" rec=""
            _engine_rec=""
            # ─── ADR-023 engine isolation (#1629) ────────────────────────
            # The engine must be STABLE for the whole run: a pipeline that
            # executes from the working tree it is editing changes the
            # machinery evaluating its own next stage. #1305 is the case
            # study — its build stage moved the same accessors four times
            # across 5 iterations and never converged.
            #
            # ADR-023 gives stability via install.sh + the shim, but item 5
            # carved out `bash scripts/zbuild` as "CI / dev mode" — and
            # dogfooding runs in CI, so the guarantee was absent exactly
            # where it mattered. This closes that carve-out for pipeline
            # runs while leaving it available deliberately via --dev-engine.
            #
            # Path-based, not $ZBUILD_FROM_INSTALL-based: running
            # `bash $ZBUILD_HOME/scripts/zbuild` directly is a legitimate
            # installed engine even though the shim did not export the flag.
            # `pwd -P` on BOTH sides (#1641): pwd is logical, git rev-parse is
            # physical, so the same directory under a symlink compared unequal and
            # this guard silently did not fire.
            _engine_root="$(cd "$SCRIPT_DIR/.." && pwd -P)"
            _target_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
            # Idempotent for git's output; load-bearing for the `|| pwd` fallback.
            _target_root="$(cd "$_target_root" 2>/dev/null && pwd -P || printf '%s' "$_target_root")"
            if [[ "$_engine_root" == "$_target_root" || "$_engine_root" == "$_target_root"/* ]]; then
                if [[ "$dev" == true || "${ZBUILD_DEV_ENGINE:-0}" == "1" ]]; then
                    warn "dev-engine: running the engine from the target working tree ($_engine_root)."
                    warn "dev-engine: edits to core/, scripts/lib/ or plugins/ during this run WILL affect later stages."
                else
                    error "engine isolation (ADR-023 / #1629): refusing to run the pipeline from inside the target repository."
                    error "  engine root: $_engine_root"
                    error "  target root: $_target_root"
                    error ""
                    error "  The engine must be installed and stable for the whole run. Use the installed shim:"
                    error "    ./install.sh && \"\$HOME/.local/bin/zbuild\" pipeline start ..."
                    error "  or point ZBUILD_HOME at an installed tree outside this repository."
                    error ""
                    error "  To override deliberately (local debugging only): --dev-engine, or ZBUILD_DEV_ENGINE=1."
                    exit 2
                fi
            fi
            # Installed: the root holds install.sh's version record. The record is
            # read, not just found: on a case-insensitive disk a checkout's VERSION
            # file answers to "version".
            [[ -f "$_engine_root/version" ]] && { IFS= read -r -d '' rec < "$_engine_root/version" || true; }
            [[ $'\n'"$rec" == *$'\n'installed_at=* ]] && { _engine_rec="$rec"; return 0; }
            if [[ "$dev" == true || "${ZBUILD_DEV_ENGINE:-0}" == "1" ]]; then
                warn "dev-engine: running an engine install.sh did not install ($_engine_root)."
                warn "dev-engine: it records no version, and edits to it during this run WILL affect later stages."
                return 0
            fi
            error "engine install (ADR-023 §1): refusing to run a pipeline from an engine install.sh did not install."
            error "  engine root: $_engine_root"
            error "  Install it, then use the installed command:"
            error "    ./install.sh && \"\$HOME/.local/bin/zbuild\" pipeline start ..."
            error "  To run this checkout deliberately (local debugging only): --dev-engine, or ZBUILD_DEV_ENGINE=1."
            exit 2
        }
        case "${2:-}" in
            start)
                shift 2
                # Pre-parse --platform-override and --mcp-* before forwarding to runner.
                # All other args are forwarded verbatim.
                platform_override=""
                mcp_servers=()
                mcp_transport=""
                mcp_timeout=""
                dev_engine=false
                runner_args=()
                while [[ $# -gt 0 ]]; do
                    case "$1" in
                        --platform-override)
                            [[ -z "${2:-}" ]] && { error "--platform-override requires a value"; usage; exit 2; }
                            platform_override="$2"; shift 2 ;;
                        --mcp-server)
                            [[ -z "${2:-}" ]] && { error "--mcp-server requires a value"; usage; exit 2; }
                            mcp_servers+=("$2"); shift 2 ;;
                        --mcp-transport)
                            [[ -z "${2:-}" ]] && { error "--mcp-transport requires a value"; usage; exit 2; }
                            case "$2" in
                                stdio|sse) mcp_transport="$2" ;;
                                *) error "--mcp-transport must be 'stdio' or 'sse', got: $2"; exit 1 ;;
                            esac
                            shift 2 ;;
                        --mcp-timeout)
                            [[ -z "${2:-}" ]] && { error "--mcp-timeout requires a value"; usage; exit 2; }
                            case "$2" in
                                ''|*[!0-9]*|0) error "--mcp-timeout must be a positive integer, got: $2"; exit 2 ;;
                            esac
                            mcp_timeout="$2"; shift 2 ;;
                        --dev-engine)
                            dev_engine=true; shift ;;
                        *)
                            runner_args+=("$1"); shift ;;
                    esac
                done
                _cli_engine_guards "$dev_engine"
                # Record which engine is executing, so a run is reproducible: the
                # one running, from the record the guard read.
                if [[ -n "$_engine_rec" ]]; then
                    info "engine: ${_engine_rec//$'\n'/ }"
                else
                    info "engine: $_engine_root (not installed by install.sh)"
                fi
                if [[ -n "$platform_override" ]]; then
                    export ZBUILD_PLATFORM_OVERRIDE="$platform_override"
                fi
                if [[ ${#mcp_servers[@]} -gt 0 ]]; then
                    export ZBUILD_MCP_SERVERS
                    ZBUILD_MCP_SERVERS="$(printf '%s\n' "${mcp_servers[@]}")"
                fi
                if [[ -n "$mcp_transport" ]]; then
                    export ZBUILD_MCP_TRANSPORT="$mcp_transport"
                fi
                if [[ -n "$mcp_timeout" ]]; then
                    export ZBUILD_MCP_TIMEOUT="$mcp_timeout"
                fi
                exec bash "$REPO_ROOT/core/pipeline/runner.sh" "${runner_args[@]+"${runner_args[@]}"}"
                ;;
            resume)
                shift 2
                run_id=""
                force=false
                dev_engine=false
                runner_args=(--resume)
                while [[ $# -gt 0 ]]; do
                    case "$1" in
                        --dev-engine)
                            dev_engine=true; shift ;;
                        --run-id)
                            [[ -z "${2:-}" ]] && { error "--run-id requires a value"; usage; exit 2; }
                            run_id="$2"; shift 2 ;;
                        --from-stage)
                            [[ -z "${2:-}" ]] && { error "--from-stage requires a value"; usage; exit 2; }
                            runner_args+=(--from-stage "$2"); shift 2 ;;
                        --force)
                            force=true; runner_args+=(--force); shift ;;
                        *)
                            runner_args+=("$1"); shift ;;
                    esac
                done
                _cli_engine_guards "$dev_engine"

                state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
                state_file="$(_find_state_file "$state_dir" "$run_id")"
                # Always export ZBUILD_STATE_FILE so runner.sh knows which file to use
                export ZBUILD_STATE_FILE="$state_file"

                if [[ ! -f "$state_file" ]]; then
                    error "No state file found at $state_file; nothing to resume"
                    exit 1
                fi

                # shellcheck source=../core/state/atomic.sh
                source "$REPO_ROOT/core/state/atomic.sh"
                # shellcheck source=../core/state/resume.sh
                source "$REPO_ROOT/core/state/resume.sh"

                cur_status="$(get_state_field "$state_file" '.status' '')"
                if [[ "$cur_status" == "aborted" ]] && ! $force; then
                    error "Pipeline status is 'aborted'; use --force to resume anyway"
                    exit 1
                fi
                if [[ "$cur_status" == "complete" ]]; then
                    warn "Pipeline status is 'complete'; nothing to resume (start a new run)"
                    exit 1
                fi

                saved_issue="$(get_state_field "$state_file" '.issue' '0')"
                saved_goal="$(get_state_field "$state_file" '.goal' '')"

                # Rebuild runner args: goal-based runs store goal in state (issue==0)
                if [[ "$saved_issue" == "0" && -n "$saved_goal" ]]; then
                    runner_args+=(--goal "$saved_goal")
                else
                    runner_args+=(--issue "$saved_issue")
                fi

                # The runner marks it in_progress once it runs; a refused resume leaves it as it was (#2748).
                export ZBUILD_STATE_DIR="$state_dir"
                exec bash "$REPO_ROOT/core/pipeline/runner.sh" "${runner_args[@]}"
                ;;
            status)
                shift 2
                run_id=""
                while [[ $# -gt 0 ]]; do
                    case "$1" in
                        --run-id)
                            [[ -z "${2:-}" ]] && { error "--run-id requires a value"; usage; exit 2; }
                            run_id="$2"; shift 2 ;;
                        *)
                            shift ;;
                    esac
                done

                state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
                state_file="$(_find_state_file "$state_dir" "$run_id")"

                if [[ ! -f "$state_file" ]]; then
                    info "No pipeline state found at $state_file"
                    echo '{"recommendation": "fresh_start", "reason": "no_state_file"}'
                    exit 0
                fi

                # shellcheck source=../core/state/atomic.sh
                source "$REPO_ROOT/core/state/atomic.sh"
                # shellcheck source=../core/state/resume.sh
                source "$REPO_ROOT/core/state/resume.sh"

                info "Pipeline state: $state_file"
                jq -n \
                    --arg run_id    "$(get_state_field "$state_file" '.run_id' '')" \
                    --arg status    "$(get_state_field "$state_file" '.status' '')" \
                    --arg updated_at "$(get_state_field "$state_file" '.updated_at' '')" \
                    --arg recommendation "$(get_resume_recommendation "$state_file")" \
                    '{run_id: $run_id, status: $status, updated_at: $updated_at, recommendation: $recommendation}'
                ;;
            *)
                error "Unknown pipeline subcommand: ${2:-}"
                echo "Available: start, resume, status" >&2
                exit 2
                ;;
        esac
