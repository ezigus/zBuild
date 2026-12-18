# cli-cleanup.sh — zbuild cleanup. Moved from scripts/zbuild (move only); sourced by its
# case arm, so it shares the CLI's arguments, shift and exit.

        shift
        # #141: the layout resolver, so the CLI's own containment roots follow
        # the same definition the scanners and the writer use. cleanup.sh
        # sources it defensively for its internals, but `declare -F` guards HERE
        # need it in this shell too — without it the apply's second containment
        # root is silently skipped and nothing under the new layout is ever
        # removed, while the dry-run looks correct.
        # shellcheck source=../core/state/layout.sh
        source "$SCRIPT_DIR/../core/state/layout.sh"
        # shellcheck source=lib/cleanup.sh
        source "$SCRIPT_DIR/lib/cleanup.sh"
        cl_branches=false
        cl_state_dirs=false
        cl_stashes=false
        cl_tmpdirs=false
        cl_worktrees=false
        cl_scratch=false
        cl_state_branches=false
        cl_remote=false
        cl_rc=0
        cl_orch_pools=false
        cl_cache=false
        cl_pgroups=false
        cl_dry_run=""
        cl_force=false
        # 7, not 14 (#1632's already-decided state-branch retention, generalised).
        # NOTE: _cleanup_scan_worktrees carries its OWN `${1:-7}` default; the two
        # are independent and must be changed together or they silently disagree.
        cl_age_days=7
        cl_age_hours=1
        cl_quiet=false
        cl_restore_idx=""
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --branches)   cl_branches=true; shift ;;
                --state-dirs) cl_state_dirs=true; shift ;;
                --stashes)    cl_stashes=true; shift ;;
                --tmpdirs)    cl_tmpdirs=true; shift ;;
                --worktrees)  cl_worktrees=true; shift ;;
                --scratch)        cl_scratch=true;        shift ;;
                --state-branches) cl_state_branches=true; shift ;;
                --remote) cl_remote=true; shift ;;
                --orch-pools)     cl_orch_pools=true;     shift ;;
                --cache)          cl_cache=true;          shift ;;
                --pgroups)        cl_pgroups=true;        shift ;;
                --dry-run)    cl_dry_run=true; shift ;;
                --apply)      cl_dry_run=false; shift ;;
                --force)      cl_force=true; cl_dry_run="${cl_dry_run:-false}"; shift ;;
                --age-days)
                    [[ -z "${2:-}" ]] && { error "--age-days requires a value"; exit 2; }
                    case "$2" in
                        ''|*[!0-9]*) error "--age-days must be a non-negative integer, got: $2"; exit 2 ;;
                    esac
                    cl_age_days="$2"; shift 2 ;;
                --age-hours)
                    [[ -z "${2:-}" ]] && { error "--age-hours requires a value"; exit 2; }
                    case "$2" in
                        ''|*[!0-9]*) error "--age-hours must be a non-negative integer, got: $2"; exit 2 ;;
                    esac
                    cl_age_hours="$2"; shift 2 ;;
                --restore-stash)
                    [[ -z "${2:-}" ]] && { error "--restore-stash requires a stash index"; exit 2; }
                    case "$2" in
                        ''|*[!0-9]*) error "--restore-stash requires a non-negative integer, got: $2"; exit 2 ;;
                    esac
                    cl_restore_idx="$2"; shift 2 ;;
                --quiet) cl_quiet=true; shift ;;
                *)
                    error "Unknown cleanup flag: $1"
                    echo "Usage: zbuild cleanup [--branches] [--state-dirs] [--stashes] [--tmpdirs] [--worktrees]" >&2
                    echo "                       [--dry-run|--apply|--force]" >&2
                    echo "                       [--age-days N] [--age-hours N] [--quiet]" >&2
                    echo "                       [--restore-stash <index> --apply]" >&2
                    exit 2 ;;
            esac
        done
        # --restore-stash short-circuits: mutually exclusive with category/force.
        if [[ -n "$cl_restore_idx" ]]; then
            if $cl_force; then
                error "--restore-stash cannot be combined with --force"
                exit 2
            fi
            # Default to dry-run if neither --apply nor --dry-run set.
            [[ -z "$cl_dry_run" ]] && cl_dry_run=true
            if $cl_dry_run; then
                $cl_quiet || info "would restore stash@{$cl_restore_idx} (use --apply to act)"
                exit 0
            fi
            if _cleanup_restore_stash "$cl_restore_idx"; then
                $cl_quiet || info "restored stash@{$cl_restore_idx} to working tree"
                exit 0
            else
                exit 1
            fi
        fi
        # Default = dry-run when neither --apply nor --force specified.
        [[ -z "$cl_dry_run" ]] && cl_dry_run=true
        # Default categories: all when no category flag was set.
        # --worktrees is deliberately NOT in the default set: reclaiming a worktree
        # discards a whole checkout, a strictly larger blast radius than the other
        # categories, so it stays opt-in (design SPEC-5).
        if ! $cl_branches && ! $cl_state_dirs && ! $cl_stashes && ! $cl_tmpdirs \
           && ! $cl_worktrees && ! $cl_scratch && ! $cl_state_branches \
           && ! $cl_orch_pools && ! $cl_cache && ! $cl_pgroups; then
            cl_branches=true
            cl_state_dirs=true
            cl_stashes=true
            cl_tmpdirs=true
            # In the default set from the start. These four had NO reclaimer at
            # all before this change, and scratch alone is the largest consumer
            # on disk — leaving them opt-in would repeat the mistake --worktrees
            # made, where 24 stale trees accumulated because nothing reported
            # them unless you already knew to ask.
            cl_scratch=true
            cl_state_branches=true
            cl_orch_pools=true
            cl_cache=true
            cl_pgroups=true
        fi

        $cl_quiet || {
            if $cl_dry_run; then info "zbuild cleanup (dry-run; --apply or --force to act)"
            else info "zbuild cleanup (applying)"; fi
        }

        if $cl_state_dirs; then
            cl_state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
            # Two scanners, one category, disjoint targets: the legacy FLAT
            # state files at the root, then the per-run job folders under runs/.
            # Splitting them is what lets the second reclaim a whole directory
            # while the first keeps deleting single files (#1920).
            cl_state_candidates="$(_cleanup_scan_state_files "$cl_state_dir" "$cl_age_days" "$cl_force" || true)"
            _cleanup_render_plan "state files" "$cl_state_candidates" "$cl_dry_run" "$cl_quiet"
            _cleanup_apply_plan "$cl_state_candidates" "$cl_dry_run"

            cl_state_dir_plan="$(_cleanup_scan_state_dirs "$cl_state_dir" "$cl_age_days" "$cl_force" || true)"
            _cleanup_render_plan "state dirs" "$cl_state_dir_plan" "$cl_dry_run" "$cl_quiet"
            # #141: the plan can now name paths under TWO roots — the new
            # issue-keyed one under the data root, and the pre-switch flat one
            # under the state root. _cleanup_apply_dir_plan contains against a
            # SINGLE root and refuses anything outside it, so passing only the
            # old root made apply silently delete nothing while the dry-run
            # looked correct. That is the exact "correct dry-run, apply deletes
            # nothing" failure ADR-059 listed. Apply once per root; each call
            # ignores what it does not contain.
            _cleanup_apply_dir_plan "$cl_state_dir_plan" "$cl_dry_run" "$cl_state_dir/runs"
            # zbuild_layout_repo_root never returns empty — outside a git
            # context it falls back to `local/<basename>`, so this call always
            # gets a real containment root and rejects every target as "outside
            # root" rather than widening the blast radius. Emptiness is not a
            # case to defend against here; it cannot occur.
            if declare -F zbuild_layout_repo_root >/dev/null 2>&1 && [[ -z "${ZBUILD_STATE_DIR:-}" ]]; then
                _cleanup_apply_dir_plan "$cl_state_dir_plan" "$cl_dry_run" \
                    "$(zbuild_layout_repo_root)"
            fi
        fi

        if $cl_branches; then
            cl_branch_plan="$(_cleanup_scan_branches "$cl_force" "$cl_age_days" || true)"
            _cleanup_render_plan "branches" "$cl_branch_plan" "$cl_dry_run" "$cl_quiet"
            _cleanup_apply_branch_plan "$cl_branch_plan" "$cl_dry_run"
        fi

        if $cl_stashes; then
            # Note: only meaningful inside a git work tree.
            if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                cl_stash_plan="$(_cleanup_scan_stashes "$cl_force" "$cl_age_hours" || true)"
                _cleanup_render_plan "stashes" "$cl_stash_plan" "$cl_dry_run" "$cl_quiet"
                _cleanup_apply_stash_plan "$cl_stash_plan" "$cl_dry_run"
            fi
        fi

        if $cl_tmpdirs; then
            cl_tmp_plan="$(_cleanup_scan_zbuild_tmpdirs "$cl_age_hours" || true)"
            _cleanup_render_plan "tmpdirs" "$cl_tmp_plan" "$cl_dry_run" "$cl_quiet"
            # #752: apply lives in cleanup.sh next to the scanner so both
            # read ZBUILD_TMPDIR_PATTERNS — an inline whitelist here drifted
            # from the scanner twice (#628, #749).
            _cleanup_apply_tmpdir_plan "$cl_tmp_plan" "$cl_dry_run"
            # #2541 (ADR-059): the event bus's stale per-process folders.
            cl_eph_plan="$(_cleanup_scan_ephemeral_events "$cl_age_hours" || true)"
            _cleanup_render_plan "event-bus folders" "$cl_eph_plan" "$cl_dry_run" "$cl_quiet"
            _cleanup_apply_ephemeral_events_plan "$cl_eph_plan" "$cl_dry_run"
        fi

        if $cl_scratch; then
            cl_scratch_plan="$(_cleanup_scan_scratch "$cl_age_days" || true)"
            _cleanup_render_plan "scratch" "$cl_scratch_plan" "$cl_dry_run" "$cl_quiet"
            _cleanup_apply_dir_plan "$cl_scratch_plan" "$cl_dry_run" \
                "${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}/runs"
        fi

        if $cl_state_branches; then
            if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                if $cl_remote; then
                    # #1632: the scope that matters in CI. A fresh runner has no
                    # local state branches, so a local-only scan reports nothing
                    # and reads as "nothing to reclaim" rather than "wrong scope".
                    cl_sb_plan="$(_cleanup_scan_state_branches "$cl_age_days" remote || true)"
                    _cleanup_render_plan "state branches (origin)" "$cl_sb_plan" "$cl_dry_run" "$cl_quiet"
                    # Remember a delete failure and keep going: the remaining
                    # categories still deserve to run. Reported at the end, so
                    # the workflow's exit status carries it.
                    _cleanup_apply_remote_branch_plan "$cl_sb_plan" "$cl_dry_run" || cl_rc=1
                else
                    cl_sb_plan="$(_cleanup_scan_state_branches "$cl_age_days" || true)"
                    _cleanup_render_plan "state branches" "$cl_sb_plan" "$cl_dry_run" "$cl_quiet"
                    _cleanup_apply_branch_plan "$cl_sb_plan" "$cl_dry_run"
                fi
            fi
        fi

        if $cl_orch_pools; then
            cl_pool_plan="$(_cleanup_scan_orch_pools "$cl_age_hours" || true)"
            _cleanup_render_plan "orch pools" "$cl_pool_plan" "$cl_dry_run" "$cl_quiet"
            cl_pool_root="${TMPDIR:-/tmp}"; cl_pool_root="${cl_pool_root%/}/zbuild-runs"
            _cleanup_apply_dir_plan "$cl_pool_plan" "$cl_dry_run" "$cl_pool_root"
        fi

        if $cl_pgroups; then
            # #2018: the leaked-process-group sweep. Reads the ADR-054 §7
            # dispatch records that nothing read after a hard kill. In the
            # default set, not opt-in, for the reason above: a leak nobody is
            # told about is a leak nobody fixes, and this one holds real CPU.
            cl_pg_root="${ZBUILD_DATA_ROOT:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild}}"
            cl_pg_plan="$(_cleanup_scan_pgids "$cl_pg_root" || true)"
            _cleanup_render_plan "process groups" "$cl_pg_plan" "$cl_dry_run" "$cl_quiet"
            _cleanup_apply_pgid_plan "$cl_pg_plan" "$cl_dry_run" "$cl_pg_root"
        fi

        if $cl_cache; then
            cl_cache_plan="$(_cleanup_scan_cache "$cl_age_days" || true)"
            _cleanup_render_plan "cache" "$cl_cache_plan" "$cl_dry_run" "$cl_quiet"
            _cleanup_apply_dir_plan "$cl_cache_plan" "$cl_dry_run" \
                "${ZBUILD_CACHE_DIR:-$HOME/.zbuild/cache}"
        fi

        if $cl_worktrees; then
            if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
                # Unsuppressed, like every other lib source here: worktree.sh
                # supplies zbuild_worktree_root, and a silent failure would make
                # the scan skip override-root installs while reporting success.
                # shellcheck source=lib/worktree.sh
                source "$SCRIPT_DIR/lib/worktree.sh"
                cl_wt_plan="$(_cleanup_scan_worktrees "$cl_age_days" || true)"
                _cleanup_render_plan "worktrees" "$cl_wt_plan" "$cl_dry_run" "$cl_quiet"
                if [[ "$cl_dry_run" != "true" && -n "$cl_wt_plan" ]]; then
                    cl_wt_paths=()
                    cl_wt_line=""
                    cl_wt_decision=""
                    while IFS= read -r cl_wt_line; do
                        [[ -z "$cl_wt_line" ]] && continue
                        cl_wt_decision="${cl_wt_line#*$'\t'}"; cl_wt_decision="${cl_wt_decision%%$'\t'*}"
                        [[ "$cl_wt_decision" == "prune" ]] || continue
                        cl_wt_paths+=("${cl_wt_line%%$'\t'*}")
                    done <<< "$cl_wt_plan"
                    if [[ ${#cl_wt_paths[@]} -gt 0 ]]; then
                        _cleanup_apply_worktree_plan "${cl_wt_paths[@]}"
                    fi
                fi
            fi
        fi

        # Auto-prune worktree orphans (cheap, idempotent; only inside a repo).
        if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
            if [[ "$cl_dry_run" != "true" ]]; then
                git worktree prune >/dev/null 2>&1 || true
            fi
        fi
        # A reclaimer that could not do what it reported must not exit 0 — the
        # workflow's status is the only channel back to whoever dispatched it.
        exit "$cl_rc"
