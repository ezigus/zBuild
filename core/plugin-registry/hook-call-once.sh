#!/usr/bin/env bash
# core/plugin-registry/hook-call-once.sh — one dispatch of a plugin hook (plugin_hook_call runs it).
# Moved from lifecycle.sh unchanged (ADR-065: under 500 lines); lifecycle.sh
# sources it where this code stood.
#
# Sourced library: no set -euo pipefail.
# shellcheck source=../../scripts/lib/timeout-cmd.sh
declare -F zb_timer_start >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/timeout-cmd.sh"
declare -F zb_stage_file_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/item-ids.sh"
declare -F manifest_calls_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/manifest-calls.sh"

_plugin_hook_call_once() {
    local plugin_dir="$1"
    local hook_name="$2"   # run | cleanup (or kind-specific)
    shift 2
    local manifest="$plugin_dir/manifest.yaml"
    local plugin_sh="$plugin_dir/plugin.sh"
    local stage_file=""   # ADR-054: the stage is its stage file; the manifest, its code
    [[ "$hook_name" == run || "$hook_name" == cleanup ]] && { _inputs_stage_manifest_v stage_file "${1:-}" || stage_file=""; }

    # ADR-067 §1: mark when this run of the stage started, FIRST — before any
    # refusal below can return — so a run that writes no result, refused or
    # not, is never credited with the previous run's (stage_result_is_current).
    [[ "$hook_name" == "run" ]] && stage_dispatch_mark "${2:-}" "${1:-}"

    if [[ ! -f "$plugin_sh" ]]; then
        error "plugin_hook_call: plugin.sh missing: $plugin_sh"
        return 1
    fi

    local plugin_id; yaml_get_v plugin_id "$manifest" "id"
    local kind; yaml_get_v kind "$manifest" "kind"

    # ADR-054 §3 (#1862): the engine states, for exactly the span of one
    # dispatch, which stage this is and which plugin serves it.
    #
    # A plugin IS self-defining about what it is — plugin-bootstrap.sh resolves
    # _ZBUILD_PLUGIN_DIR from its own BASH_SOURCE, and 18 plugins do. It can
    # never be self-defining about which STAGE it is: `review_lenses`
    # (simple.yaml) is served by plugin `review-lens` via role `review_lens` —
    # three namespaces the template alone maps, and under `map:` all six lens
    # members receive that one stage name. Everything keyed to the flow (the
    # timeline, stage_statuses, the per-stage router knobs) needs the stage
    # name; introspection can only ever yield the plugin id.
    #
    # `local -x`, not `export`, for three reasons: it reaches the emit_event
    # calls below, which fire OUTSIDE the plugin subshell (the blank envelope
    # .plugin/.kind of #1705); it reaches the subshell and anything it spawns;
    # and it unsets on return, so stage N's identity cannot bleed into stage
    # N+1 — a plain export would trade a blank field for a stale one.
    #
    # This is the only site that reaches all four dispatch arms. The `map:` arm
    # runs a generated standalone script (strategies/common.sh) the runner
    # cannot export into — but plugin_hook_call is its last line.
    #
    # ZBUILD_PLUGINS_ROOT is deliberately NOT set: it is an operator override
    # every reader spells `${ZBUILD_PLUGINS_ROOT:-<default>}`, and ADR-058 /
    # persona-resolve.sh forbid relying on it as a root. Derive from
    # ZBUILD_PLUGIN_DIR instead.
    #
    # Stage id is $1 post-shift for both hooks — run(stage_id, state_file, ...)
    # and cleanup(stage_id, state_file, scope), ADR-054 §3. Same assumption
    # scan_plugin_outputs already makes below.
    #
    # `:-` is deliberate and deliberately unlike `stage_arg="${1:-}"` below: an
    # empty $1 keeps the ambient stage rather than blanking it. A caller with no
    # stage to name must not erase the one its own caller established — the
    # throttle marker's path is keyed on this value and is written inside the
    # dispatch but read outside it (router-rc-classify.sh:154), so a blank here
    # would split the key across the boundary. scan_plugin_outputs has no such
    # cross-boundary reader and wants the literal argument.
    local -x ZBUILD_CURRENT_STAGE="${1:-${ZBUILD_CURRENT_STAGE:-}}"
    # A hook other than run/cleanup (the claim coordinator's claim, release) is
    # no stage's: its first argument is an issue, and the run's stage is not its.
    [[ "$hook_name" == run || "$hook_name" == cleanup ]] || ZBUILD_CURRENT_STAGE=""
    # #1706 (ADR-054 §3.1): the unit's own name — the stage, or <stage>.<element>
    # for a map member — for this dispatch only. The element is consumed here, so
    # a stage dispatched from inside the member is named by its own stage.
    local -x ZBUILD_UNIT="${ZBUILD_CURRENT_STAGE}${ZBUILD_UNIT_ELEMENT:+.${ZBUILD_UNIT_ELEMENT}}"
    local -x ZBUILD_UNIT_ELEMENT=""
    local -x ZBUILD_PLUGIN="$plugin_id"
    local -x ZBUILD_PLUGIN_KIND="$kind"
    local -x ZBUILD_PLUGIN_DIR="$plugin_dir"
    local -x ZBUILD_STAGE_FILE="$stage_file"

    # ADR-058 §2 (#1918): the engine states WHERE this stage may write, for
    # exactly the span of one dispatch. #1809 makes a declared output a write
    # boundary; a boundary cannot be enforced until the permitted areas are
    # defined, and the per-stage scratch area did not exist at all.
    #
    # Same site and same `local -x` as the identity block above, for the same
    # reasons: it is the only site reaching all four dispatch arms (the `map:`
    # arm runs a generated standalone script the runner cannot export into, and
    # this call is that script's last line), and `local -x` restores the prior
    # value AND the prior export attribute on return, so stage N's scratch
    # cannot bleed into stage N+1 and the test harness's sandboxed
    # ZBUILD_ARTIFACT_DIR (tests/lib/test-helpers.sh) comes back intact.
    #
    # Guarded on `$2` being an ABSOLUTE path — the state_file, post-shift, per
    # ADR-054 §3, the same argument scan_plugin_outputs reads below.
    #
    # Absolute, not merely non-empty, and the difference is load-bearing.
    # `dirname` of a bare relative name is `.`, and by the time a stage
    # dispatches, the runner has cd'd into the RUN'S WORKTREE (ADR-059) — so a
    # relative state_file would put `scratch/` and `artifacts/` inside the
    # repository under change. That is the exact leak this block exists to close,
    # reintroduced by the block itself.
    #
    # It cannot happen from the engine: runner.sh absolutizes state_dir "BEFORE
    # anything derives a path from state_dir" precisely so no caller has to think
    # about this (ADR-059, #1640). A relative or empty `$2` therefore means an
    # ad-hoc caller — the `plugin_hook_call … ""` of
    # tests/unit/plugin-lifecycle-event-balance-test.sh, or the positional
    # `… "arg1" "arg2"` of tests/integration/core-plugin-registry-test.sh — which
    # has no job folder to be inside and must reach the plugin with the
    # environment it has today.
    #
    # Setting TMPDIR is the load-bearing part. scripts/lib/env-scrub.sh
    # wildcard-unsets every ZBUILD_* before each model spawn — with the
    # unset-until-gone loop #1873 added specifically to defeat `local -x`
    # layering at this seam — while TMPDIR is explicitly PRESERVED. It is
    # therefore the only channel that reaches the model. Redirecting it puts the
    # model's own temp writes in bounds and relocates every `${TMPDIR:-/tmp}`
    # consumer in the engine and the plugins with zero plugin edits.
    #
    # ZBUILD_ARTIFACT_DIR is a definition, not a leak fix: the gate plugins test
    # for a live state file first and only fall back to temp when invoked
    # ad-hoc, so their outputs land correctly today. What changes is that the
    # plugin's own fallback and scan_plugin_outputs' `${artifact_dir}`
    # substitution below become the same directory BY CONSTRUCTION, instead of
    # two independent derivations that a caller can silently split.
    if [[ "${2:-}" == /* ]]; then
        local _ws_state_dir; zb_dirname_v _ws_state_dir "$2"
        local -x ZBUILD_ARTIFACT_DIR="${_ws_state_dir}/artifacts"
        [[ "$hook_name" == "run" ]] && stage_errors_clear "${1:-}"

        # #2022: the acceptance test files belong to the stage that AUTHORS them
        # (#2508: found by tag in the test folders, which are that stage's).
        # Every other spawn is denied Edit() on them, so build cannot rewrite an
        # assertion to agree with its own implementation. Derived from the role
        # the plugin declares, never from a stage id: naming `build` here would
        # be a stage naming a stage, the shape #1767 removed from routing.
        # core/router/permissions.sh renders the rules; the decision is here.
        local -x ZBUILD_PERMISSION_DENY_EDIT=""
        # #2170: `$1` here is the STAGE ID — the function `shift 2`s its
        # plugin_dir/hook_name arguments away above. Looked up on the stage id
        # the role was always empty, so the author was denied its own testfiles
        # (invisible while the rule rendered as `Edit(/abs)`, #2163).
        # #2189: files ANOTHER stage reported owning (test-author reports the
        # testfiles it authored) — from the run's stage-reports record, never
        # design.md by path and never a role name. The owner is not denied.
        local _lc_owned; _lc_owned_by_others_deny_v _lc_owned "$_ws_state_dir" "${1:-}"
        ZBUILD_PERMISSION_DENY_EDIT+="$_lc_owned"
        [[ -n "$ZBUILD_PERMISSION_DENY_EDIT" ]] && ZBUILD_PERMISSION_DENY_EDIT+=$'\n'

        # #2174: write ownership from the manifests (write-ownership.sh) —
        # other plugins' declared outputs, and the repo unless declared.
        _lc_other_outputs_deny "$stage_file" "$_ws_state_dir"   # parent shell: fills the memo
        ZBUILD_PERMISSION_DENY_EDIT+="$_LC_DENY_OUT"
        # #2379: and whatever else is already in the artifact dir that is not
        # this stage's own — other stages' notes, attempts, the stage reports.
        _lc_artifacts_left_deny "$stage_file" "$_ws_state_dir" "${1:-}"
        ZBUILD_PERMISSION_DENY_EDIT+="$_LC_DENY_OUT"
        local _lc_wr; manifest_index_get_v _lc_wr "$manifest" capabilities.writes_repository 2>/dev/null \
            || yaml_get_v _lc_wr "$manifest" "capabilities.writes_repository" 2>/dev/null || true
        if [[ "${_lc_wr%$'\n'}" != "true" ]]; then
            _lc_repo_entries_deny "${ZBUILD_REPO_ROOT:-.}"
            ZBUILD_PERMISSION_DENY_EDIT+="$_LC_DENY_OUT"
        fi

        if ! declare -F stage_scratch_ensure_v >/dev/null 2>&1; then
            # shellcheck source=../pipeline/stage-scratch.sh
            source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../pipeline" && pwd)/stage-scratch.sh" 2>/dev/null || true
        fi
        if declare -F stage_scratch_ensure_v >/dev/null 2>&1; then
            local _ws_scratch
            # Fail-open: an unnameable stage or an uncreatable directory leaves
            # both vars unset and every consumer on the fallback it has today.
            # A stage must not be refused dispatch because scratch was
            # unavailable — that would make a diagnostic convenience a new way
            # for a run to die.
            if stage_scratch_ensure_v _ws_scratch "$_ws_state_dir" "${ZBUILD_CURRENT_STAGE:-}" 2>/dev/null \
               && [[ -n "$_ws_scratch" ]]; then
                local -x ZBUILD_STAGE_SCRATCH="$_ws_scratch"
                local -x TMPDIR="$_ws_scratch"
            fi
        fi

        # #2024: this seam records that a stage STARTED. It does not record a
        # process group, and the distinction is the whole point.
        #
        # It used to write `<stage>.pgid` from `$$`, which conflated two jobs.
        # As a process handle it was inert: a stage is a bash function call, so
        # no group exists at this seam and `$$` names the ENGINE's group, which
        # teardown then skipped — correctly, since signalling your own group
        # takes the runner down. But as a STARTED MARKER it was load-bearing:
        # `stage_statuses` is written only when a stage completes, so a stage
        # killed mid-flight is known to teardown by this file alone.
        #
        # One file could not honestly be both. Groups are registered by whoever
        # creates one (zbuild_pg_register); this writes `<stage>.started`, and
        # nothing reads it as a pgid. Do not reinstate a `.pgid` write here: any
        # pgid observable at dispatch cannot be signalled from inside the run.
        if [[ "$hook_name" == "run" && -n "${ZBUILD_CURRENT_STAGE:-}" ]]; then
            local _st_dir="${_ws_state_dir}/runtime/stages"
            if [[ -d "$_st_dir" ]] || mkdir -p "$_st_dir" 2>/dev/null; then
                # One path component, so no stage name can climb out of runtime/.
                local _st_key="${ZBUILD_CURRENT_STAGE//[^A-Za-z0-9_-]/_}"
                # Fail-open: a stage is never refused dispatch over bookkeeping.
                : > "${_st_dir}/${_st_key}.started" 2>/dev/null || true
            fi
        fi

        # #1809 (ADR-058 C9): load the write-boundary enforcer lazily, same
        # pattern as stage-scratch.sh above. Fail-open: an unloadable module
        # leaves the mark unset and write_boundary_check returns 0 immediately.
        if ! declare -F write_boundary_mark >/dev/null 2>&1; then
            # shellcheck source=../pipeline/write-boundary.sh
            source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../pipeline" && pwd)/write-boundary.sh" 2>/dev/null || true
        fi
    fi

    # ADR-067 / ADR-067 §2 (amended): every stage gets the same three blocks —
    # what comes from the repository, the records, and the rules for the
    # stage — and the index of every stage's latest output, its own included.
    # Nothing is checked against what a stage "needs": there is no such list, and
    # a stage that finds something it needs missing says so in its own result.
    #
    # The only site reaching all four dispatch arms (a `map:` arm's generated
    # script ends with this call); `local -x` unsets on return, so stage N's
    # blocks cannot bleed into N+1. plugins_root comes from plugin_dir, never
    # ZBUILD_PLUGINS_ROOT (ADR-058). Records are read at the branch's commit
    # (ADR-077 §5): as the stage starts, and again as it ends.
    if [[ "$hook_name" == "run" ]]; then
        zb_branch_commit_export
        if ! declare -F _inputs_resolve_stage_v >/dev/null 2>&1; then
            # shellcheck source=../pipeline/input-resolve.sh
            source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../pipeline" && pwd)/input-resolve.sh" 2>/dev/null || true
        fi
        if ! declare -F stage_blocks_write_v >/dev/null 2>&1; then
            # shellcheck source=../../scripts/lib/stage-prompt.sh
            source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-prompt.sh" 2>/dev/null || true
        fi
        local _ir_proot; _ir_proot="$(cd "$plugin_dir/../.." 2>/dev/null && pwd)"
        local _ir_state="${ZBUILD_STATE_DIR:-}"
        if [[ -n "$_ir_state" && -n "${ZBUILD_CURRENT_STAGE:-}" ]] && declare -F _inputs_stage_env >/dev/null 2>&1; then
            local -x ZBUILD_STAGE_INPUTS="" ZBUILD_STAGE_BLOCKS="" ZBUILD_STAGE_READERS="" ZBUILD_STAGE_RECORDS="" ZBUILD_STAGE_INPUT_PATHS=""
            # #2584 (ADR-027): the limits of this dispatch's model calls, resolved
            # once — the call, the prompt's budget line and the time-up warning read
            # this one record.
            local -x ZBUILD_CALL_LIMITS=""
            if declare -F zb_call_limits_v >/dev/null 2>&1; then
                local _cl_s="" _cl_t=""; zb_call_limits_v _cl_s _cl_t "$ZBUILD_CURRENT_STAGE" 2>/dev/null
                [[ "$_cl_s" =~ ^[0-9]+$ && "$_cl_t" =~ ^[0-9]+$ ]] && ZBUILD_CALL_LIMITS="$ZBUILD_CURRENT_STAGE $_cl_s $_cl_t"
            fi
            # The index, each kind's reader and the index's records files, in
            # this shell from one producer index (ADR-065 §5; audit B: F29).
            _inputs_stage_env "$ZBUILD_CURRENT_STAGE" "$_ir_proot" "$_ir_state" 2>/dev/null || true
            if declare -F stage_blocks_write_v >/dev/null 2>&1; then
                local _sb_repo="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
                stage_blocks_write_v ZBUILD_STAGE_BLOCKS "$ZBUILD_CURRENT_STAGE" "$_ir_state" "$stage_file" \
                    "$_ir_proot" "$ZBUILD_STAGE_INPUTS" "$_sb_repo" 2>/dev/null || true
                # What Records carried, so a run's record says what each
                # stage was given (#2124).
                if [[ -s "${ZBUILD_STAGE_BLOCKS:-}/previous-work.md" ]]; then
                    local _pw_n=0 _pw_l
                    while IFS= read -r _pw_l; do
                        [[ "$_pw_l" == "An earlier output (verdict: "* || "$_pw_l" == "### Your last output (verdict: "* ]] && _pw_n=$((_pw_n + 1))
                    done < "$ZBUILD_STAGE_BLOCKS/previous-work.md"
                    emit_event "stage.previous_work.written" "stage=$ZBUILD_CURRENT_STAGE" \
                        "stages=$_pw_n" 2>/dev/null || true
                fi
            fi
        fi
    fi

    local hook_fn; yaml_get_v hook_fn "$manifest" "hooks.$hook_name"
    if [[ -z "$hook_fn" ]]; then
        if [[ "$hook_name" == "cleanup" ]]; then
            # #1823 (ADR-054 §4): an absent OPTIONAL hook had nothing to do and
            # did it — rc 0. The absence is not lost: it rides
            # `plugin.cleanup.absent`, a declared channel, which is what #1828's
            # own acceptance asked for ("distinguishable in the engine's
            # RECORDS"). ADR-054 additionally returned rc=3 for this, justified
            # against ADR-054's "0=ok, 1=recoverable, 2=fatal" — the very table
            # ADR-054 §4 supersedes. Nothing in the engine ever read it.
            #
            # Consumers that need to tell "skipped" from "ran cleanly" — #1829's
            # teardown dispatch and #1830's teardown stage — read the event.
            # Two channels carrying one fact is the defect this contract exists
            # to end, and the rc is the one that cannot be enforced.
            emit_event "plugin.$hook_name.absent" "plugin=$plugin_id" "kind=$kind"
            return 0
        fi
        # Absent required hook: emit refused event and fail.
        emit_event "plugin.$hook_name.refused" "plugin=$plugin_id" "kind=$kind" "reason=hook-not-declared"
        return 1
    fi

    # Pre-source tamper check (#290). Honors ZBUILD_STRICT_PLUGIN_LOCK.
    if ! verify_plugin_for_source "$manifest"; then
        emit_event "plugin.$hook_name.refused" "plugin=$plugin_id" "kind=$kind" "reason=lockfile-mismatch"
        return 1
    fi

    # #1809 (ADR-058 C9): mark the dispatch start so write_boundary_check can
    # find files written during this dispatch. Fail-open: missing function = no-op.
    if declare -F write_boundary_mark >/dev/null 2>&1; then
        # Keyed on the stage (a map member is one, ADR-054): dispatches against
        # one state file never share (and re-stamp) one window.
        write_boundary_mark "${2:-}" "${1:-}" || true
    fi

    # #2186: what the declared outputs were before this run, so the attempt
    # record can say which ones the run actually changed. Fail-open.
    local _lc_outputs_before=""
    if [[ "$hook_name" == "run" ]] && declare -F attempt_outputs_fingerprint >/dev/null 2>&1; then
        attempt_outputs_fingerprint_v _lc_outputs_before "$plugin_dir" "${2:-}" "" "${1:-}" 2>/dev/null || true
    fi

    emit_event "plugin.$hook_name.start" "plugin=$plugin_id" "kind=$kind"

    # The engine bounds the WHOLE stage (the template's per-stage `timeout_s:`,
    # 15 minutes by default): it cannot trust a stage to stop itself. Only a
    # flow stage's run — one with a stage name and a job folder — is bounded.
    local _tl_marker="" _tl_secs="" _tl_t0="$EPOCHSECONDS" _tl_times=""
    if [[ "$hook_name" == "run" && -n "${ZBUILD_CURRENT_STAGE:-}" && "${2:-}" == /* ]]; then
        # No 2>/dev/null here: this runs in the runner's own shell, and a
        # signal trap that fires inside a redirected call writes its output
        # (the abort banner) to the redirect. It prints nothing anyway.
        _tl_times="${2%/*}/artifacts/stage-times"; stage_time_needed_v _tl_secs "$ZBUILD_CURRENT_STAGE" "$_tl_times" || true
        # #2517 (ADR-021): a call may finish in its grace past its own limit; the
        # stage's limit gains the same grace, or it would stop that call first.
        # A stage whose stage file lists no model calls makes none: no grace.
        local _tl_grace="${ZBUILD_CALL_GRACE_S:-300}" _tl_sf="" _tl_calls=""
        [[ "$_tl_grace" =~ ^[0-9]+$ ]] || _tl_grace=300
        zb_stage_file_v _tl_sf; manifest_calls_v _tl_calls "$_tl_sf"
        [[ -n "$_tl_calls" ]] || _tl_grace=0
        _tl_secs=$(( _tl_secs + _tl_grace ))
        stage_time_fits "$_tl_secs" || { emit_event "plugin.$hook_name.error" "plugin=$plugin_id" "kind=$kind" "rc=1" "reason=no_time_left"; return 1; }
        # #2611: a map element's limit is its own (stage_time_limit_marker_path).
        zb_dirname_v _tl_marker "$2"
        _tl_marker+="/runtime/stage-time-limit.${ZBUILD_CURRENT_STAGE//[^A-Za-z0-9._-]/_}"
        [[ -d "${_tl_marker%/*}" ]] || mkdir -p "${_tl_marker%/*}" 2>/dev/null || true
        [[ -e "$_tl_marker" ]] && rm -f "$_tl_marker" 2>/dev/null
    fi

    # Run in a subshell to isolate plugin's variables/functions. It runs in the
    # background and is waited on (ADR-054 §7): bash runs a trap only once the
    # foreground command returns, so a stage in the foreground kept a SIGTERM to
    # the runner waiting until the stage chose to end.
    local _tl_wd="" _tl_pidf=""
    if [[ -n "$_tl_marker" ]]; then
        # The watchdog: when the time is up it records the limit, says so, and
        # stops the stage and everything it started — TERM, then KILL. The
        # stage's subshell names itself in a file, as its first act.
        _tl_pidf="${_tl_marker}.pid"; [[ -e "$_tl_pidf" ]] && rm -f "$_tl_pidf" 2>/dev/null
        (
            # The trap is set BEFORE the timer starts, and names it by $!,
            # which bash sets as the timer starts: a TERM that lands at once
            # (a stage that ends at once) cannot orphan the timer. $! before
            # that is the parent's last job, which is not the watchdog's. KILL,
            # not TERM: a TERM that reaches the timer between its fork and its
            # exec is caught by the copy of this shell's handler and lost.
            _tl_b0="${!:-}"
            trap '[[ "${!:-}" != "$_tl_b0" ]] && kill -KILL "$!" 2>/dev/null; exit 0' TERM
            _tl_t=""; zb_timer_start _tl_t "$_tl_secs" time-limit
            wait "$_tl_t" 2>/dev/null || exit 0
            _tl_p="$(cat "$_tl_pidf" 2>/dev/null)"
            [[ -n "$_tl_p" ]] && kill -0 "$_tl_p" 2>/dev/null || exit 0
            : > "$_tl_marker" 2>/dev/null
            emit_event "stage.time_limit.reached" "stage=${ZBUILD_CURRENT_STAGE}" "seconds=$_tl_secs" "loop=${ZBUILD_CYCLE_ID:-}" "round=${ZBUILD_CYCLE_ITER:-}" "try=${ZBUILD_STAGE_TRY:-}" 2>/dev/null || true
            warn "${ZBUILD_CURRENT_STAGE} ran out of time (${_tl_secs}s)${ZBUILD_CYCLE_ID:+ in loop $ZBUILD_CYCLE_ID, round ${ZBUILD_CYCLE_ITER:-?}}${ZBUILD_STAGE_TRY:+, try $ZBUILD_STAGE_TRY}: stopped"
            _lc_kill_tree "$_tl_p" TERM; zb_timer_wait 2 grace; _lc_kill_tree "$_tl_p" KILL
        ) &
        _tl_wd=$!
    fi
    local _lc_wd_prev="${_ZB_LC_WATCHDOG_PID:-}"
    [[ -n "$_tl_wd" ]] && _ZB_LC_WATCHDOG_PID="$_tl_wd"
    local rc=0 _lc_pid _lc_prev="${_ZB_LC_STAGE_PID:-}"
    _lc_dispatch_starting
    (
        [[ -n "$_tl_pidf" ]] && printf '%s' "$BASHPID" > "$_tl_pidf"
        # shellcheck disable=SC1090
        source "$plugin_sh"
        [[ -z "${_ZB_READER_ERRORS:-}" || -z "${_ZB_READER_ERRORS// }" ]] || { echo "plugin_hook_call: $plugin_id could not load the reader of:$_ZB_READER_ERRORS" >&2; exit 1; }
        if declare -F "$hook_fn" >/dev/null 2>&1; then
            "$hook_fn" "$@"
        else
            echo "plugin_hook_call: function $hook_fn not defined in $plugin_sh" >&2
            exit 1
        fi
    ) 0<&0 &
    _lc_pid=$!
    _lc_stage_started "$_lc_pid"
    # A trap cuts `wait` short; whether that stops the stage is the trap's
    # call (plugin_stop_running). Until the stage has ended, keep waiting.
    while :; do
        rc=0; wait "$_lc_pid" || rc=$?
        [[ -z "$_ZB_LC_STAGE_PID" ]] && { rc=$_ZB_LC_STAGE_RC; break; }
        kill -0 "$_lc_pid" 2>/dev/null && continue
        # Gone: a trap that cut the wait short (rc > 128) and outlived the stage
        # may have left its status unread. A second wait returns the status bash
        # kept (or 127 if it kept none). Not redirected: a trap that fires inside
        # a redirected call writes its banner into the redirect.
        if (( rc > 128 )); then
            local _lc_rc2=0; wait "$_lc_pid" || _lc_rc2=$?
            (( _lc_rc2 != 127 )) && rc=$_lc_rc2
        fi
        break
    done
    _ZB_LC_STAGE_PID="$_lc_prev"; _ZB_LC_WATCHDOG_PID="$_lc_wd_prev"
    [[ "$hook_name" != run ]] || zb_branch_commit_export
    if [[ -n "$_tl_wd" ]]; then
        kill -TERM "$_tl_wd" 2>/dev/null; wait "$_tl_wd" 2>/dev/null || true
        rm -f "$_tl_pidf" 2>/dev/null || true
        [[ -f "$_tl_marker" && $rc -eq 0 ]] && rc=1
        [[ -f "$_tl_marker" || $rc -ne 0 ]] || stage_time_record "$ZBUILD_CURRENT_STAGE" $(( EPOCHSECONDS - _tl_t0 )) "$_tl_times"
    fi

    [[ "$hook_name" != run ]] || zb_records_guard "$plugin_dir" "${2:-}" "${1:-}" || rc=1   # audit C3: every try
    # ADR-058 §3: where a run wrote is checked after every dispatch, a failed one
    # too; a finding fails a try that exited 0 (its event closes the start/end
    # pair), and a failed try's own error stands. Unloaded module: no check.
    if [[ "$hook_name" == run ]] && declare -F write_boundary_check >/dev/null 2>&1; then
        _ZBUILD_WB_ACTION=""
        if ! write_boundary_check "$plugin_dir" "${2:-}" "${1:-}" "$rc" && (( rc == 0 )); then
            local _wb_reason="write-boundary-violation"
            [[ "${_ZBUILD_WB_ACTION:-}" == "reverted" ]] && _wb_reason="write-boundary-reverted"
            emit_event "plugin.$hook_name.error" "plugin=$plugin_id" "kind=$kind" "rc=1" "reason=$_wb_reason"
            return 1
        fi
    fi
    if [[ $rc -eq 0 ]]; then
        # #288: after a successful `run`, verify the plugin actually produced
        # the artifacts it declared. Absent evidence IS blocking evidence —
        # emit synthetic findings for each missing output and surface the
        # failure as a non-zero hook exit so the caller can react.
        if [[ "$hook_name" == "run" ]]; then
            # Per ADR-054 hook signature: $@ after shift 2 is (stage_id, state_file, ...).
            local stage_arg="${1:-}"
            local state_file_arg="${2:-}"
            # #2252: a stage that SAYS it did not finish (timed_out, out_of_turns,
            # interrupted) is expected to be missing outputs — failing it for them
            # overwrote its retryable word with `broken` and halted the run
            # (#1844: design timed out, and the run ended instead of retrying).
            # Its own word stands; the retry rule decides what happens next.
            # Read the stage's word only when an output IS missing (a quiet
            # probe first): the read costs several jq calls per dispatch, and a
            # probe that passes means there is nothing for the full check to say.
            local _lcr_state="" _lcr_contract="" _lcr_verdict="" _lcr_disp="" _lcr_reason="" \
                  _lcr_viol="" _lcr_path="" _lcr_present="" _lcr_kind="" _lc_unfinished="" _lc_missing=0
            scan_plugin_outputs "$plugin_dir" "$state_file_arg" "$stage_arg" probe 2>/dev/null || _lc_missing=1
            if (( _lc_missing )) && declare -F _verdict_read_result >/dev/null 2>&1 \
                    && declare -F disposition_unfinished >/dev/null 2>&1 \
                    && [[ -n "$state_file_arg" ]]; then
                local _lcr_sd; zb_dirname_v _lcr_sd "$state_file_arg"
                _verdict_read_result "$_lcr_sd" "$stage_file" "$stage_arg" 0 _lcr 2>/dev/null || true
                disposition_unfinished "${_lcr_disp:-}" && _lc_unfinished="$_lcr_disp"
            fi
            if [[ -n "$_lc_unfinished" ]]; then
                emit_event "plugin.$hook_name.artifact_check_skipped" "plugin=$plugin_id" \
                    "kind=$kind" "disposition=$_lc_unfinished"
            elif (( _lc_missing )) && ! scan_plugin_outputs "$plugin_dir" "$state_file_arg" "$stage_arg"; then
                emit_event "plugin.$hook_name.artifact_check_failed" \
                    "plugin=$plugin_id" "kind=$kind"
                # A dispatch that STARTED must also END. This arm (like the
                # write-boundary check above) `return 1`s from inside the rc=0
                # branch, so it reaches neither the `complete` emit nor the `else`
                # arm's `error` emit — the start was left without a partner and
                # the run's own log could not say which stage died (run
                # 33899683569: 54 start, 48 complete, 5 error). `reason=` is a
                # data field on an already-declared event name, so the event-NAME
                # set is unchanged and the sequence goldens are untouched.
                emit_event "plugin.$hook_name.error" "plugin=$plugin_id" \
                    "kind=$kind" "rc=1" "reason=artifact-check-failed"
                return 1
            fi
        fi
        emit_event "plugin.$hook_name.complete" "plugin=$plugin_id" "kind=$kind"
    else
        emit_event "plugin.$hook_name.error" "plugin=$plugin_id" "kind=$kind" "rc=$rc"
    fi

    # #2183: keep THIS attempt's declared outputs before the next dispatch can
    # overwrite them. After the rc branches, so a FAILED attempt — the one whose
    # record matters most — is archived too. Fail-open by construction.
    if [[ "$hook_name" == "run" ]] && declare -F attempt_archive_outputs >/dev/null 2>&1; then
        attempt_archive_outputs "$plugin_dir" "${2:-}" "${1:-}" "$rc" "$_lc_outputs_before" 2>/dev/null || true
    fi

    # #1823 (ADR-054 §4): the plugin's raw status passes through UNCHANGED, and
    # deliberately so during versioned coexistence. A v1 plugin has no result
    # field in which to say what its rc says — `plan`'s rc=10 IS its only way to
    # report `scope_too_large` — so narrowing here would destroy the meaning of
    # every unmigrated plugin at once. The narrowing is gated on the result
    # contract at the dispatch boundary instead (see cycle_dispatch_stage), and
    # becomes unconditional in #1850 when the last v1 reader is dropped.
    return "$rc"
}
