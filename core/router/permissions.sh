#!/usr/bin/env bash
# core/router/permissions.sh — ADR-027 (#1919 C10): acceptEdits + scoped grants.
# Replaces --dangerously-skip-permissions at both spawn sites.
#
# MEASURED on CLI 2.1.241 (#1919 P0-P5), not assumed — the ADR-027 claim this
# supersedes went stale precisely because nobody re-measured:
#   P0  --permission-mode acceptEdits ALONE writes fine. The blanket bypass was
#       never needed for headless Pattern 1.
#   P4  --add-dir IS the grant.
#   P2b `permissions.allowedDirectories` in a --settings file is NOT a grant. It
#       is silently ignored: the identical write is refused under that key and
#       succeeds under --add-dir. Do not re-add it believing it grants anything.
#   P5  `permissions.deny` IS honoured, but only in `Edit(...)` form — a
#       `Write(...)` rule silently matches nothing (the CLI warns).
#   P6  (#1961) a --add-dir path that does not exist yet is TOLERATED — rc=0, no
#       warning. The grant therefore never needs the directory pre-created, and
#       must not be made conditional on its existence: a stage whose artifact dir
#       is created lazily would silently lose its grant.
#
# MEASURED on CLI 2.1.278 (#2180), the reason the mode changed:
#   P7  acceptEdits refuses to RUN anything. `bash <script>` comes back
#       "required approval and was denied, so it never executed". Unattended
#       there is nobody to approve, so the ask IS the refusal. On #1841 run
#       35720879137 the builder asked to run one test 22 times and was refused
#       17; design was refused a `cat` of its own restored artifact; the build
#       burned 84 minutes reading files because reading was all it could do.
#   P8  bypassPermissions RUNS the command AND still honours `Edit(//abs)`:
#       the Edit tool is refused ("File is in a directory that is denied by
#       your permission settings") and the file is unchanged.
#   P9  …and so is a BASH write to the same path (`sed -i` refused, file
#       unchanged). The deny list is enforced below the tool boundary, so the
#       write ownership of #2174 is unaffected by the mode.
# The name is unfortunate — it bypasses the PROMPT, not the deny rules.
#
# MEASURED on CLI 2.1.296 (#2379), bypassPermissions:
#   P10 `Read(//abs/dir/**)` refuses the Read tool AND a Bash `cat` of a file
#       under it — reading is enforced as well as editing.
#   P11 `Read(//abs/**/*.pem)` matches a file in any folder below.
#   P12 denying `.git/**` leaves `git status` / `git diff` working: only direct
#       reads and edits of files under .git/ are refused.
#
# So: the SPAWN grants (--add-dir), and the settings file is the jq-validated
# policy seam the spawn refuses on (SPEC-3) and where the evidence-based deny
# list from the #1809 sweep will land.
# Sourced by route.sh after the env-scrub and base-include block.
#
# zbuild_engine_tmpdir is defined in scripts/lib/helpers.sh, which route.sh
# sources before loading this file.
# shellcheck source=../../scripts/lib/helpers.sh

[[ -n "${_ZBUILD_PERMISSIONS_LOADED:-}" ]] && return 0
_ZBUILD_PERMISSIONS_LOADED=1
# shellcheck source=../../scripts/lib/json-text.sh
source "${BASH_SOURCE[0]%/*}/../../scripts/lib/json-text.sh"

# _zbuild_build_permissions_settings
# Writes ${ZBUILD_STAGE_SCRATCH:-$(zbuild_engine_tmpdir)}/claude-settings.json and
# validates it with jq. Sets _ZBUILD_PERMISSIONS_SETTINGS_FILE to the written path
# and _ZBUILD_PERMISSIONS_DIRS to the roots the spawn will grant via --add-dir.
# Returns rc=1 on jq/write failure (caller must abort the spawn — SPEC-3).
#
# `deny` starts empty by design: the Ordering note on #1919 requires the deny list
# be written from real stage.write_boundary.violated records (#1809), not guessed.
# The file still earns its place — it is the refusal seam, it keeps policy out of
# `ps` and shell history, and it is a durable diffable record of the spawn.
_ZBUILD_PERMISSIONS_SETTINGS_FILE=""
_ZBUILD_PERMISSIONS_DIRS=()

# _zbuild_permissions_artifact_dir
# The run's artifact dir — where EVERY model-written stage output lands (#1961).
#
# The fallback chain is copied verbatim from core/router/route.sh (two sites,
# ~962 and ~1773), and must stay identical to them: those sites decide where the
# stage-io diagnostics are WRITTEN, this one decides where the model is ALLOWED
# to write, and a grant that resolves somewhere other than the write target is
# the exact failure #1961 records. Kept as a function so the divergence is one
# edit away from being caught, not three.
_zbuild_permissions_artifact_dir() {
    printf '%s' "${ZBUILD_ARTIFACT_DIR:-${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}/artifacts}"
}

# _zbuild_tool_hook_cmd_v <var> <secs> — the command of the call's PreToolUse
# hook (core/router/tool-hook.sh): the guards its tools need (#2507, ADR-003
# §4: _ROUTE_HOOK_FLAGS, from core/router/call-tools.sh), then its deadline —
# its time limit itself (#2517, ADR-021: the kill comes a grace later) — and the
# stage's notes file. Empty when a call has no limit and no tools. Everything rides in the command: the spawn scrubs
# ZBUILD_*. #2543: a loop call's done word (_ROUTE_DONE_WORD) rides too.
_zbuild_tool_hook_cmd_v() {
    local -n _tuh="$1"; local secs="${2:-}" now notes="" deadline=0 f
    _tuh=""
    if [[ "$secs" =~ ^[0-9]+$ ]] && (( secs > 0 )); then
        printf -v now '%(%s)T' -1
        deadline=$(( now + secs ))
    fi
    (( deadline > 0 )) || [[ -n "${_ROUTE_CALL_WORDS:-}" ]] || return 0
    [[ -n "${ZBUILD_STATE_DIR:-}" && -n "${ZBUILD_CURRENT_STAGE:-}" ]] && declare -F stage_notes_path_v >/dev/null 2>&1 \
        && stage_notes_path_v notes "$ZBUILD_STATE_DIR" "$ZBUILD_CURRENT_STAGE"
    printf -v _tuh 'bash %q' "${_ROUTER_DIR:-${BASH_SOURCE[0]%/*}}/tool-hook.sh"
    for f in ${_ROUTE_HOOK_FLAGS[@]+"${_ROUTE_HOOK_FLAGS[@]}"}; do printf -v _tuh '%s %q' "$_tuh" "$f"; done
    [[ -n "${_ROUTE_DONE_WORD:-}" ]] && printf -v _tuh '%s --done-word %q' "$_tuh" "$_ROUTE_DONE_WORD"
    # #2584 (ADR-027): the limits the call runs under, for the time-up warning to state.
    [[ "$secs" =~ ^[0-9]+$ ]] && printf -v _tuh '%s --time-limit %q --turn-limit %q' "$_tuh" "$secs" "${_ROUTE_CALL_TURNS:-0}"
    printf -v _tuh '%s %q %q' "$_tuh" "$deadline" "$notes"
}

_zbuild_build_permissions_settings() {
    local _secs="${1:-}" _scratch_dir
    if [[ -n "${ZBUILD_STAGE_SCRATCH:-}" ]]; then
        _scratch_dir="$ZBUILD_STAGE_SCRATCH"
    else
        _scratch_dir="$(zbuild_engine_tmpdir)"
        warn "router: permissions: ZBUILD_STAGE_SCRATCH unset, using engine tmpdir: $_scratch_dir"
        # Use a variable so the literal is invisible to the event-schema
        # string-literal coverage grep (ADR-069 note on dynamic calls).
        local _fb_evt="router.permissions.scratch_fallback"
        eb_emit_event "$_fb_evt" "scratch_dir=$_scratch_dir" 2>/dev/null || true
    fi

    local _repo_root="${ZBUILD_REPO_ROOT:-}"
    if [[ -z "$_repo_root" ]]; then
        _repo_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
        [[ -z "$_repo_root" ]] && _repo_root="$(pwd)"
    fi

    local _settings_file="${_scratch_dir}/claude-settings.json"
    local _json
    # #2022: the deny list's first occupant. #1919 P5 measured that
    # permissions.deny is honoured only in Edit(...) form, and the Ordering note
    # reserved this list for evidence-based rules rather than guesses. The
    # acceptance test files belong to the stage that AUTHORS them, so every other
    # spawn is denied Edit on them — otherwise build can rewrite an assertion to
    # agree with its own implementation, which is the defect #2022 exists for.
    #
    # WHICH paths is the engine's decision and arrives via the environment; this
    # renders them. Same discipline as the ADR-059 note on the grants below: a
    # permission decision spelled out in two places drifts in one of them.
    # Built by the shell, each rule a JSON string (#2507, ADR-065 §5: no
    # program per rule on every model call); `jq empty` below still validates
    # the file the spawn refuses on.
    local _rules="" _r _j
    if [[ -n "${ZBUILD_PERMISSION_DENY_EDIT:-}" ]]; then
        # #2163: Claude Code's permission syntax reads a single leading `/` as
        # PROJECT-relative and `//` as absolute. Rendered as `Edit(/abs/…)` the
        # rule matched nothing — the builder edited the testfile on every #1840
        # run while the prompt said "the spawn denies it". Render `//`.
        while IFS= read -r _r; do
            [[ -n "$_r" ]] || continue
            [[ "$_r" == /* ]] && _r="/$_r"
            zb_json_str_v _j "Edit($_r)"; _rules+="${_rules:+,}$_j"
        done <<< "$ZBUILD_PERMISSION_DENY_EDIT"
    fi
    # #2379: no stage reads or edits a private path (the engine's list plus the
    # template's and the repository's) — P10–P12 above.
    declare -F private_paths_deny_rules_v >/dev/null 2>&1 \
        || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/private-paths.sh"
    local _priv
    private_paths_deny_rules_v _priv "$_repo_root"
    while IFS= read -r _r; do
        [[ -n "$_r" ]] || continue
        zb_json_str_v _j "$_r"; _rules+="${_rules:+,}$_j"
    done <<< "$_priv"
    # ADR-058 §3 (#2788): under bypassPermissions --add-dir limits nothing, so
    # what the engine reads to judge a call is denied by rule (P9). The call's
    # own grants (artifacts, scratch) live in the state folder and a deny rule
    # beats a grant, so: patterns for what the engine writes there later (every
    # hidden or dotted entry, its folders, each folder itself so rm/mv is
    # covered too), every entry already there that holds no grant, the cost
    # ledger and the issue's other runs.
    local _sd="${ZBUILD_STATE_DIR:-}" _e _g _held
    local -a _granted=("${_repo_root%/}" "${_scratch_dir%/}" \
        "${ZBUILD_ARTIFACT_DIR:-${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}/artifacts}")   # _zbuild_permissions_artifact_dir, without a subshell
    local -a _deny=("${ZBUILD_COST_LEDGER:-$HOME/.zbuild/cost-ledger.jsonl}")
    if [[ "$_sd" == /* && -d "$_sd" ]]; then
        _sd="${_sd%/}"
        _deny+=("$_sd/.*" "$_sd/*.*" "$_sd/runtime" "$_sd/runtime/**" "$_sd/saved" "$_sd/saved/**"
                "$_sd/stage-inputs" "$_sd/stage-inputs/**" "$_sd/cycle-*" "$_sd/cycle-*/**")
        local -a _others=()
        [[ "${_sd%/*}" == */runs ]] && _others=("${_sd%/*}"/*)
        for _e in "$_sd"/* "$_sd"/scratch/* "${_others[@]+"${_others[@]}"}"; do
            [[ "$_e" == *'*' || "$_e" == "$_sd" ]] && continue
            _held=0
            for _g in "${_granted[@]}"; do
                [[ "$_g" == "$_e" || "$_g" == "$_e"/* ]] && { _held=1; break; }
            done
            (( _held )) && continue
            _deny+=("$_e")
            [[ -d "$_e" ]] && _deny+=("$_e/**")
        done
    fi
    for _e in "${_deny[@]}"; do
        [[ "$_e" == /* ]] || continue
        zb_json_str_v _j "Edit(/$_e)"
        [[ ",$_rules," == *",$_j,"* ]] || _rules+="${_rules:+,}$_j"
    done
    local _hook_cmd; _zbuild_tool_hook_cmd_v _hook_cmd "$_secs"
    _json="{\"permissions\":{\"deny\":[$_rules]}"
    if [[ -n "$_hook_cmd" ]]; then
        zb_json_str_v _j "$_hook_cmd"
        _json+=",\"hooks\":{\"PreToolUse\":[{\"matcher\":\"*\",\"hooks\":[{\"type\":\"command\",\"command\":$_j}]}]}"
    fi
    _json+="}"

    printf '%s\n' "$_json" > "$_settings_file" \
        || { error "router: permissions: failed to write $_settings_file"; return 1; }

    # Validate the written file is parseable JSON.
    if ! jq empty "$_settings_file" 2>/dev/null; then
        error "router: permissions: settings file failed jq validation: $_settings_file"
        return 1
    fi

    _ZBUILD_PERMISSIONS_SETTINGS_FILE="$_settings_file"
    # ADR-059: derive the granted roots from the exported env, never from a path
    # literal — six existing call sites already fail silently when the layout
    # moves, and a permission grant that silently widens would be a worse seventh.
    #
    # #1961: THE ARTIFACT DIR IS A GRANT, NOT AN EXTRA. This list answers "where
    # is the model allowed to write", and the only correct source for that answer
    # is "where does the engine TELL stages to write". Two directories are told
    # to models as literal paths: the design prompt's `$output_design_md` and
    # every stage's notes file (scripts/lib/stage-prompt.sh puts the resolved
    # path in the stage's rules, because env-scrub means a model cannot read an
    # exported one). Both resolve under ${artifact_dir}. Omitting it made every
    # design stage die on a refused write while the grant looked deliberate.
    #
    # The run STATE dir is deliberately NOT granted. artifacts/ is the model's
    # output surface; pipeline-state.json and events.jsonl are the engine's
    # ledger, and a model that can rewrite its own run state can rewrite its own
    # verdict. Granting the parent to save one flag would hand it exactly that.
    _ZBUILD_PERMISSIONS_DIRS=("$_repo_root" "$_scratch_dir" "$(_zbuild_permissions_artifact_dir)")
    return 0
}

# _zbuild_permission_args
# Emits --permission-mode acceptEdits --settings <file> tokens for inline expansion.
# Caller must invoke _zbuild_build_permissions_settings first.
_zbuild_permission_args() {
    if [[ -z "${_ZBUILD_PERMISSIONS_SETTINGS_FILE:-}" ]]; then
        error "router: permissions: _zbuild_build_permissions_settings not called"
        return 1
    fi
    # #2180: the mode must be one that CANNOT ask. acceptEdits pre-approves the
    # Edit tool and nothing else, so every Bash command fell through to "ask a
    # human" — and unattended, an ask is a silent refusal. The deny rules are
    # what bound the spawn, and they hold under this mode (P8/P9 below).
    printf '%s\n' "--permission-mode" "bypassPermissions"
    # P4: --add-dir is the grant. One flag per root; the CLI accepts repeats.
    local _d
    for _d in "${_ZBUILD_PERMISSIONS_DIRS[@]+"${_ZBUILD_PERMISSIONS_DIRS[@]}"}"; do
        [[ -n "$_d" ]] && printf '%s\n' "--add-dir" "$_d"
    done
    printf '%s\n' "--settings" "$_ZBUILD_PERMISSIONS_SETTINGS_FILE"
}
