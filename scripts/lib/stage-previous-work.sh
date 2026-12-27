#!/usr/bin/env bash
# scripts/lib/stage-previous-work.sh — the Records block of the engine's
# prompt contract (ADR-067 §2).
#
# Every stage receives the latest output of every stage that has run, its own
# included, whichever try or run wrote it (ADR-067 §1, ADR-021). Sourced by
# scripts/lib/stage-prompt.sh, which defines the helpers used here
# (_sp_unit, stage_notes_path, the _ZB_SP_* bounds).
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZBUILD_STAGE_PREVIOUS_WORK_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_PREVIOUS_WORK_LOADED=1
# A stage's file and the plugin it runs (ADR-054).
# shellcheck source=/dev/null
declare -F _inputs_stage_manifest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../core/plugin-registry/manifest-index.sh"

# ─── What this issue's work has changed ─────────────────────────────────────
# shellcheck source=./merge-base.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/merge-base.sh"
# #2575: whether a stage's notes and output were written for what it is asked now.
# shellcheck source=./stage-notes-version.sh
source "${BASH_SOURCE[0]%/*}/stage-notes-version.sh"
# shellcheck source=./stage-previous-records.sh
source "${BASH_SOURCE[0]%/*}/stage-previous-records.sh"

# _sp_work_changed_line <repo_root> — one line naming the files this
# issue's work has changed, against where its branch left the default branch,
# so a rerun still lists what earlier runs committed. Said once, at the top: it
# is the same for every stage. No default branch, or no readable repository: no
# line.
_sp_work_changed_line() {
    local repo_root="$1" trunk="" c files="" line n=0 shown=""
    [[ -n "$repo_root" ]] || return 0; zbuild_resolve_default_branch_v trunk "$repo_root"; [[ -n "$trunk" ]] || return 0
    # One git, from where the branch left the remote's default branch, else the local one (ADR-065).
    for c in "origin/$trunk" "$trunk"; do files="$(git -C "$repo_root" diff --name-only --merge-base "$c" -- 2>/dev/null)" && break; done || return 0
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        n=$((n + 1))
        (( n <= 20 )) && shown+="${shown:+, }$line"
    done <<< "$files"
    if (( n == 0 )); then
        printf "Files this issue's work has changed so far: none.\n"
    else
        (( n > 20 )) && shown+=", … ($n in all)"
        printf "Files this issue's work has changed so far: %s\n" "$shown"
    fi
}

# _sp_no_output <result-text> — rc 0 when the result says the stage produced no
# output: a contract-2 `verdict: error`, or a contract-3 outcome that is neither
# pass nor fail (#2366: the stage did not finish).
_sp_no_output() {
    local c="${1-}"
    [[ "$c" =~ \"verdict\"[[:space:]]*:[[:space:]]*\"error\" ]] && return 0
    if [[ "$c" =~ \"outcome\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]]; then
        [[ "${BASH_REMATCH[1]}" != pass && "${BASH_REMATCH[1]}" != fail ]] && return 0
    fi
    return 1
}

# _sp_last_good_attempt <state_dir> <stage> <primary-basename> [<required-basenames>]
# — the newest archived attempt of <stage> whose primary result is not an error
# and that wrote every output the stage marks `required: true` (one basename per
# line), i.e. the last attempt that produced its output
# (core/plugin-registry/attempt-archive.sh keeps a copy of every dispatch's
# outputs). Prints its directory; nothing when there is none.
# Newest is by the time the archive recorded (attempt.json `generated_at`), then
# by iteration and attempt number (#2569, ADR-067 §1): an earlier run's round 3
# is older than this run's round 2, and a restored file's mtime is when it was
# restored. #1764 run 44530053809 named iter-3-attempt-1 (11-17) over
# iter-2-attempt-9 (11-19).
_sp_last_good_attempt() {
    local base="$1/artifacts/attempts/${2//[^A-Za-z0-9_-]/_}" name="$3" req="${4:-}" d best="" bestkey="" key at it n content r ok
    [[ -d "$base" && -n "$name" ]] || return 0
    for d in "$base"/iter-*-attempt-*; do
        [[ -d "$d" && -s "$d/$name" ]] || continue
        n="${d##*/iter-}"; it="${n%%-attempt-*}"; n="${n##*-attempt-}"
        [[ "$it" =~ ^[0-9]+$ && "$n" =~ ^[0-9]+$ ]] || continue
        at=""
        if [[ -s "$d/attempt.json" ]]; then
            IFS= read -r -d '' content < "$d/attempt.json" || true
            [[ "$content" =~ \"generated_at\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]] && at="${BASH_REMATCH[1]}"
        fi
        printf -v key '%-20s %09d %09d' "$at" "$((10#$it))" "$((10#$n))"
        [[ -z "$bestkey" || "$key" > "$bestkey" ]] || continue
        IFS= read -r -d '' content < "$d/$name" || true
        _sp_no_output "$content" && continue
        ok=1
        while IFS= read -r r; do
            [[ -z "$r" || -s "$d/$r" ]] || { ok=0; break; }
        done <<< "$req"
        (( ok )) || continue
        best="$d"; bestkey="$key"
    done
    [[ -n "$best" ]] && printf '%s' "$best"
    return 0
}

# _sp_last_good_put <attempt dir> <summary path> <result path> — the last good
# output of a stage whose latest try produced none: its summary, or with none
# its result's verdict and reason, read in bash (ADR-065: no process).
_sp_last_good_put() {
    local good="$1" summ="$2" res="$3" _gc="" _gv=unknown _gr=""
    if [[ -n "$summ" && -s "$good/${summ##*/}" ]]; then
        _sp_unheaded_v _gc "$(_sp_read "$good/${summ##*/}" "$_ZB_SP_SUMMARY_MAX_BYTES")"
        _sp_put '\nSummary of its last good output, from an earlier attempt:\n%s\n' "$_gc"
        return 0
    fi
    [[ -s "$good/${res##*/}" ]] || return 0
    IFS= read -r -d '' _gc < "$good/${res##*/}" || true
    [[ "$_gc" =~ \"(outcome|verdict)\":\ *\"([a-z_]+)\" ]] && _gv="${BASH_REMATCH[2]}"
    declare -F zb_json_unescape_v > /dev/null || source "${BASH_SOURCE[0]%/*}/json-text.sh"
    [[ "$_gc" =~ \"reason\":\ *\"${ZB_JSON_STR_RE}\" ]] && zb_json_unescape_v _gr "${BASH_REMATCH[1]}"
    _gr="${_gr//[$'\x01'-$'\x1f'$'\x7f']/ }"
    _sp_put '\nIts last good output, from an earlier attempt (verdict: %s — %s)\n' "$_gv" "${_gr:0:$_ZB_SP_SUMMARY_MAX_BYTES}"
}

# ─── Records ───────────────────────────────────────────────────────────
# _sp_manifest_roles <manifest> <state_dir> — one line per output that plays a
# role: "S<TAB>path" (summary: true), "E<TAB>path" (errors: true), "P<TAB>path"
# (primary: true), "R<TAB>path" (required: true), for every output that
# names a topic (ADR-067 §1) "T<TAB>topic<TAB>id<TAB>path". Read once per manifest per run and kept under the run's
# runtime/ folder: the block is written at every dispatch, each dispatch is its
# own subshell, and the fork budget (ADR-065) counts every read.
_sp_manifest_roles() { local _smr; _sp_manifest_roles_v _smr "$1" "$2"; printf '%s' "$_smr"; }
# _sp_manifest_roles_v <var> <manifest> <state_dir> — the same lines into <var>,
# read in this shell: the block asks once for every earlier stage.
_sp_manifest_roles_v() {
    local -n _smrv="$1"
    local m="$2" state_dir="$3" c
    _smrv=""
    c="$state_dir/runtime/manifest-roles/${m//[^A-Za-z0-9._-]/_}"
    if [[ ! -e "$c" ]]; then
        [[ -d "${c%/*}" ]] || mkdir -p "${c%/*}" 2>/dev/null
        awk '
            function flush() {
                if (path != "") {
                    if (summ) print "S\t" path
                    if (err)  print "E\t" path
                    if (prim) print "P\t" path
                    if (req)  print "R\t" path
                    if (topic != "") print "T\t" topic "\t" id "\t" path
                }
                path = ""; id = ""; topic = ""; summ = 0; err = 0; prim = 0; req = 0
            }
            /^outputs:[[:space:]]*$/ { inb = 1; next }
            inb && /^[a-zA-Z_]/ { flush(); inb = 0 }
            inb && /^[[:space:]]*-[[:space:]]/ {
                flush(); i = $0; sub(/^[[:space:]]*-[[:space:]]*id:[[:space:]]*/, "", i)
                if (i != $0) { sub(/[[:space:]]*#.*/, "", i); gsub(/^["\047]|["\047]$/, "", i); id = i } }
            inb && /^[[:space:]]+path:[[:space:]]*/ {
                p = $0; sub(/^[[:space:]]+path:[[:space:]]*/, "", p); sub(/[[:space:]]*#.*/, "", p)
                gsub(/^["\047]|["\047]$/, "", p); path = p }
            inb && /^[[:space:]]+summary:[[:space:]]*true/ { summ = 1 }
            inb && /^[[:space:]]+errors:[[:space:]]*true/  { err = 1 }
            inb && /^[[:space:]]+primary:[[:space:]]*true/ { prim = 1 }
            inb && /^[[:space:]]+required:[[:space:]]*true/ { req = 1 }
            inb && /^[[:space:]]+id:[[:space:]]*/ {
                i = $0; sub(/^[[:space:]]+id:[[:space:]]*/, "", i); sub(/[[:space:]]*#.*/, "", i)
                gsub(/^["\047]|["\047]$/, "", i); id = i }
            inb && /^[[:space:]]+topic:[[:space:]]*/ {
                t = $0; sub(/^[[:space:]]+topic:[[:space:]]*/, "", t); sub(/[[:space:]]*#.*/, "", t)
                gsub(/^["\047]|["\047]$/, "", t); topic = t }
            END { flush() }' "$m" > "$c.$$" 2>/dev/null && mv -f "$c.$$" "$c" 2>/dev/null \
            || { rm -f "$c.$$" 2>/dev/null; return 0; }
    fi
    # As `$(<"$c")` gave it: the whole file, less its trailing newlines.
    IFS= read -r -d '' _smrv < "$c" || true
    while [[ "$_smrv" == *$'\n' ]]; do _smrv="${_smrv%$'\n'}"; done
}

# _sp_takes_v <var> <manifest> — the topics the stage's `takes:` names, as
# " ask change " (spaces around each), or "" when it declares none: a stage
# with no takes: is shown every stage's output (ADR-067 §1). Each take is
# `- topic: <word>` with its `for:` (#2428); only the topic is read here.
_sp_takes_v() {
    local -n _stv="$1"
    local line in=0
    _stv=""
    [[ -n "${2:-}" && -r "$2" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" =~ ^takes:[[:space:]]*$ ]]; then in=1; continue; fi
        (( in )) || continue
        [[ "$line" =~ ^[a-zA-Z_] ]] && break
        [[ "$line" =~ ^[[:space:]]*-[[:space:]]+topic:[[:space:]]*([^[:space:]#]+) ]] && _stv+=" ${BASH_REMATCH[1]}"
    done < "$2"
    [[ -n "$_stv" ]] && _stv+=" "
    return 0
}

# _sp_output_paths_v <array-var> <stage> <raw> <state_dir> — the path an
# output resolves to, in this shell (#2470, ADR-065 §5).
_sp_output_paths_v() {
    local -n _sop="$1"; local _sop_p
    _verdict_resolve_path_v _sop_p "$3" "$4"; _sop=("$_sop_p")
}

# _sp_read <file> <max> — the first <max> bytes of a file, without a fork.
_sp_read() { local c; [[ -r "$1" ]] || return 0; c="$(<"$1")"; printf '%s' "${c:0:$2}"; }
# _sp_unheaded_v <var> <summary text> — a summary without its opening "## …"
# heading, which names the stage, loop or group that wrote it (ADR-067 §2).
_sp_unheaded_v() { local -n _zsu="$1"; local c="$2"
    [[ "$c" == "## "* ]] && { [[ "$c" == *$'\n'* ]] && { c="${c#*$'\n'}"; c="${c#$'\n'}"; } || c=""; }
    _zsu="$c"
}

# _stage_block_previous_work <stage> <state_dir> <plugins_root> <index> <repo_root> [<manifest>]
# <manifest> is the stage's own (its takes:); without it, it is looked up.
_stage_block_previous_work() {
    local stage="$1" state_dir="$2" plugins_root="$3" index="$4" repo_root="$5" self_manifest="${6:-}"
    local state_file="$state_dir/pipeline-state.json"
    declare -F _inputs_build_producer_index >/dev/null 2>&1 \
        || source "$_ZBUILD_SP_ROOT/core/pipeline/input-resolve.sh"
    declare -F _zbuild_sanitize_for_llm >/dev/null 2>&1 \
        || source "$_ZBUILD_SP_ROOT/scripts/lib/test-output-sanitize.sh" 2>/dev/null || true
    _inputs_build_producer_index "$plugins_root" "$state_dir"
    # ADR-067 §1: what the stage takes. Each output's topic is checked against it.
    local takes=""
    [[ -n "$self_manifest" ]] || _inputs_stage_manifest_v self_manifest "$stage" "$plugins_root" 2>/dev/null || true
    _sp_takes_v takes "$self_manifest"

    if [[ -n "$takes" ]]; then
        printf 'What has been done before you, by kind, as far as it is about what your\n'
        printf 'job takes (%s). Use what your job needs.\n' "$(_sp_list_words "$takes")"
    else
        printf 'What has been done before you, by kind. Use what your job needs.\n'
    fi
    if [[ -z "$takes" || "$takes" == *" change "* ]]; then
        [[ -n "${_ZB_SP_REDRAW-}" && "${_ZB_SP_CHANGED_FOR-}" == "$repo_root" ]] || { _ZB_SP_CHANGED="$(_sp_work_changed_line "$repo_root")"; _ZB_SP_CHANGED_FOR="$repo_root"; }
        [[ -n "${_ZB_SP_CHANGED-}" ]] && printf '\n%s\n' "$_ZB_SP_CHANGED"
    fi

    # Everything read once, in one jq (#2491, ADR-065 §5): the stages in the
    # order they first completed with their verdicts, then every output in the
    # index, by id.
    local -a order=() _pw_ins=()
    local -A verdicts=() outs=() seen=() outtext=() outpath=()
    local line k v id _pw_t
    local -a _pw_args=(--argjson st '[]')
    [[ -s "$state_file" ]] && _pw_args=(--slurpfile st "$state_file")
    if [[ -n "$index" && -s "$index" ]]; then _pw_args+=(--slurpfile ix "$index"); else _pw_args+=(--argjson ix '[]'); fi
    # A redraw reuses its dispatch's first reads: the state, the index, the changed files (ADR-065).
    [[ -n "${_ZB_SP_REDRAW-}" && "${_ZB_SP_READ_FOR-}" == "$state_file|$index" ]] || { _ZB_SP_READ="$(jq -rn "${_pw_args[@]}" '(($st[0] // {}) as $r | ($r.stage_statuses // {}) | keys_unsorted[]
                    | "S\t\(.)\t\($r.stage_verdicts[.] // "")"),
                    (($ix[0].inputs // {}) | to_entries | sort_by(.key)[]
                    | "I\t\(.key)\t\(if (.value|type) == "array" then (.value | join("\u001f")) + "\u001f" else .value end)")' 2>/dev/null || true)"; _ZB_SP_READ_FOR="$state_file|$index"; }
    while IFS=$'\t' read -r _pw_t k v; do
        if [[ "$_pw_t" == I ]]; then _pw_ins+=("$k"$'\t'"$v"); continue; fi
        [[ -n "$k" && -z "${seen[$k]:-}" ]] || continue
        seen[$k]=1; order+=("$k"); verdicts[$k]="$v"
    done <<< "${_ZB_SP_READ-}"
    while IFS= read -r k; do
        [[ -n "$k" && -z "${seen[$k]:-}" ]] || continue
        seen[$k]=1; order+=("$k")
    done < <(_inputs_flow_stages 2>/dev/null)
    if [[ ${#_pw_ins[@]} -gt 0 ]]; then
        local _pw_in
        for _pw_in in "${_pw_ins[@]}"; do
            id="${_pw_in%%$'\t'*}"; v="${_pw_in#*$'\t'}"
            [[ -n "$id" ]] || continue
            k="${_IR_PRODUCER[$id]:-}"; [[ -n "$k" ]] || continue
            outs[$k]+="$id "
            if [[ "$v" == *$'\x1f'* ]]; then
                # #2480: a map group's output, one file a member — each is
                # read for findings as a single file is (ADR-067 §1).
                outtext[$id]="- $id:"$'\n'; outpath[$id]=""
                local m; while IFS= read -r m; do
                    [[ -n "$m" ]] || continue
                    outtext[$id]+="    - $m"$'\n'; outpath[$id]+="$m"$'\n'
                done <<< "${v//$'\x1f'/$'\n'}"
            else
                outtext[$id]="- $id: $v"$'\n'
                outpath[$id]="$v"
            fi
        done
    fi

    # #2677 (ADR-077): the records of the kinds this stage's manifest sees.
    # #2677 steps 5–6, R1: every stage is shown the run's kinds; a stage that
    # keeps or sees records, then its records, one section a kind (ADR-067 §2).
    local _pw_rec=""; _sp_records_v _pw_rec "$self_manifest" "$plugins_root" "$state_dir" order outs outpath "$stage"
    # The run's kinds are no stage's work: every call is shown those that are
    # the stage's own (ADR-067 §2).
    local _pw_kt="" _pw_kall=""; zb_records_kinds_text_run_v _pw_kall || _pw_kall=""
    _sp_kinds_own_v _pw_kt "$_pw_kall" "$self_manifest" "$_pw_rec"
    [[ -n "$_pw_kt" ]] && printf '%s\n' "$_pw_kt"
    # Each earlier output is shown in the section of the kind its stage makes:
    # a kind but finding first, else finding (ADR-067 §2); one that makes none,
    # under other work.
    local _pw_mk="" _pw_w; local -A _pw_kof=() _pw_part=(); local -a _pw_kord=()
    zb_records_makers_run_v _pw_mk 2>/dev/null || _pw_mk=""
    for _pw_w in $_pw_mk; do
        [[ "$_pw_w" == [a-z]*:* ]] || continue
        k="${_pw_w%%:*}"
        v="${_pw_w#*:}"; for v in ${v//,/ }; do
            [[ "$k" == finding && -n "${_pw_kof[$v]:-}" ]] && continue
            [[ "${_pw_kof[$v]:-finding}" == finding ]] && _pw_kof[$v]="$k"
        done
    done

    # #2575 (ADR-067 §1): what the stage is asked now, against what its notes
    # and its last output were written for.
    local _pw_sig="" _pw_np=""
    stage_notes_path_v _pw_np "$state_dir" "$stage"
    # A stage that makes no model call has no notes and reads no prompt:
    # nothing to compare, and no record (its calls: list, ADR-003 §3).
    local _pw_calls=""
    declare -F manifest_calls_v >/dev/null 2>&1 \
        || source "$_ZBUILD_SP_ROOT/core/plugin-registry/manifest-calls.sh" 2>/dev/null || true
    declare -F manifest_calls_v >/dev/null 2>&1 && manifest_calls_v _pw_calls "$self_manifest"
    [[ -n "$_pw_calls" ]] && _sp_asked_sig_v _pw_sig "$stage" "$state_dir" "$plugins_root" "$takes" _pw_ins
    # Compared below, once the stage's own result is found (its roles are read
    # there anyway); a stage with no section of its own, after the loop.
    local _pw_nv=0; _SP_NOTES_OLD=""; _SP_OUTPUT_OLD=""

    local s manifest roles summ errp res req notes cutoff verdict own body any=0 raw content _pw_own="" _SP_PW=""
    local -a summs=() prims=()
    local listed t_topic t_id t_path
    local -A topic_of=()
    for s in "${order[@]}"; do
        # Only a stage's own notes come back to it (ADR-067 §2); another
        # stage's notes are its working file, not its output.
        notes=""; cutoff=""
        if [[ "$s" == "$stage" ]]; then
            stage_notes_path_v notes "$state_dir" "$s"
            # #2443: the steps of its last call, if that call was cut off.
            stage_cutoff_path_v cutoff "$state_dir" "$s" 2>/dev/null || cutoff=""
        fi
        [[ -n "$notes" && -s "$notes" ]] || notes=""
        [[ -n "$cutoff" && -s "$cutoff" ]] || cutoff=""
        [[ -n "${outs[$s]:-}" || -n "$notes" || -n "$cutoff" ]] || continue
        _inputs_stage_manifest_v manifest "$s" "$plugins_root" 2>/dev/null || true
        summ=""; errp=""; res=""; req=""; roles=""; summs=(); prims=()
        topic_of=()
        [[ -n "$manifest" ]] && _sp_manifest_roles_v roles "$manifest" "$state_dir"
        # ADR-067 §1: an output is shown when the stage takes its topic (by id
        # for the listed paths, by manifest path for the summary, the errors
        # and the result). With no takes:, everything is; a stage's own
        # output always is (#2681: no findings topic carries it back).
        local sees_all=""; [[ -z "$takes" || "$s" == "$stage" ]] && sees_all=1
        while IFS=$'\t' read -r k t_topic t_id t_path; do
            [[ "$k" == T ]] && { topic_of["id:$t_id"]="$t_topic"; topic_of["path:$t_path"]="$t_topic"; }
        done <<< "$roles"
        local res_any=""
        while IFS=$'\t' read -r k raw; do
            [[ "$k" == [SEP] ]] || { [[ "$k" == R ]] && req+="${raw##*/}"$'\n'; continue; }
            # #2480: a map group's primary result is one file a member, each
            # read. #2556 (ADR-067 §1): its findings go by its own topic.
            if [[ "$k" == P && -z "$res_any" ]]; then
                _sp_output_paths_v prims "$s" "$raw" "$state_dir"; res_any="${prims[0]:-}"
            fi
            [[ -n "$sees_all" || "$takes" == *" ${topic_of["path:$raw"]:-none} "* ]] || continue
            case "$k" in
                # #2681: a stage's own summary only repeats its own records
                # and result, so it is not shown back to it.
                S) [[ -z "$summ" && "$s" != "$stage" ]] && { _sp_output_paths_v summs "$s" "$raw" "$state_dir"; summ="${summs[0]:-}"; } ;;
                E) [[ -z "$errp" ]] && _verdict_resolve_path_v errp "$raw" "$state_dir" ;;
                P) [[ -z "$res" ]] && _verdict_resolve_path_v res "$raw" "$state_dir" ;;
            esac
        done <<< "$roles"
        listed=""
        for id in ${outs[$s]:-}; do
            [[ -n "$sees_all" || "$takes" == *" ${topic_of["id:$id"]:-none} "* ]] || continue
            listed+="${outtext[$id]}"
        done
        [[ "$res" == *.json && -s "$res" ]] || res=""
        [[ "$s" == "$stage" ]] && { _sp_notes_version "$_pw_np" "$_pw_sig" "$res_any"; _pw_nv=1; }
        [[ "$res_any" == *.json && -s "$res_any" ]] || res_any=""

        # Findings are records, shown from the records (#2679): a result's own
        # data.findings is not read (audit C8).
        [[ -n "$listed" || -n "$summ" || -n "$errp" || -n "$res" || ( "$s" == "$stage" && -n "$notes$cutoff" ) ]] || continue
        any=1
        verdict="${verdicts[$s]:-}"
        content=""; [[ -n "$res_any" && -r "$res_any" ]] && content="$(<"$res_any")"
        # #2627 (ADR-067 §1): a stage run again reads its own latest try's
        # outcome — the engine records a stage's verdict only when its last try
        # ends, so until then it is the one from the stage's earlier run.
        if [[ ( -z "$verdict" || ( "$s" == "$stage" && "${ZBUILD_STAGE_TRY:-1}" -gt 1 ) ) \
              && -n "$content" && "$content" =~ \"(outcome|verdict)\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]]; then
            verdict="${BASH_REMATCH[2]}"
        fi
        own=""; [[ "$s" == "$stage" ]] && own=1
        _SP_PW=""
        # #2470: the stage's own section, between marks the blocks writer takes
        # out for a judging call — a judge never sees its stage's earlier output.
        [[ -n "$own" && -n "${_ZB_SP_MARK_OWN:-}" ]] && _sp_put '%s' "$_ZB_SP_SECT_BEGIN"
        if [[ -n "$own" ]]; then
            _sp_put '\n### Your last output (verdict: %s)\n' "${verdict:-unknown}"
        else
            _sp_put '\nAn earlier output (verdict: %s)\n' "${verdict:-unknown}"
        fi
        [[ -n "$own" && -n "$_SP_OUTPUT_OLD" ]] \
            && _sp_put 'Your output below was written for an earlier version of %s — check it against the current one.\n' "$_SP_OUTPUT_OLD"
        # #2773 (ADR-067 §1): a stage run again after an unusable try is told
        # why, so it does not repeat the mistake; one jq, on this path only.
        if [[ -n "$own" && "$verdict" == unusable && -n "$content" ]]; then
            body="$(jq -r '.reason // empty' <<< "$content" 2>/dev/null)"
            [[ -n "$body" ]] && _sp_put '\nWhy your last try could not be used:\n%s\n' "${body:0:$_ZB_SP_ERRORS_MAX_BYTES}"
        fi
        # #2480: every member's summary, each as a stage's is.
        local _sf
        for _sf in ${summs[@]+"${summs[@]}"}; do
            [[ -s "$_sf" ]] || continue
            body="$(<"$_sf")"; _sp_unheaded_v body "$body"
            local full=${#body}
            body="${body:0:$_ZB_SP_SUMMARY_MAX_BYTES}"
            # The sanitizer forks twice; run it only on text it would change.
            if [[ "$body" == *$'\e'* || "$body" == *"══"* || "$body" == *"──"* || "$body" == *"<out-of-scope-context>"* ]] \
                    && declare -F _zbuild_sanitize_for_llm >/dev/null 2>&1; then
                body="$(printf '%s' "$body" | _zbuild_sanitize_for_llm 2>/dev/null || printf '%s' "$body")"
            fi
            _sp_put '\nSummary:\n%s\n' "$body"
            (( full > _ZB_SP_SUMMARY_MAX_BYTES )) && _sp_put '[… cut at %sB]\n' "$_ZB_SP_SUMMARY_MAX_BYTES"
        done
        case "$verdict" in
            fail|failed|error|broken|partial|mismatch)
                if [[ -n "$errp" && -s "$errp" ]]; then
                    body="$(<"$errp")"
                    (( ${#body} > _ZB_SP_ERRORS_MAX_BYTES )) && body="${body: -$_ZB_SP_ERRORS_MAX_BYTES}"
                    _sp_put '\nErrors it hit (the last %sB):\n%s\n' "$_ZB_SP_ERRORS_MAX_BYTES" "$body"
                fi ;;
        esac
        # An attempt that ended in error produced no output: show the last
        # output it did produce, from the attempt that wrote it — its summary,
        # or with none its result's words.
        if [[ -n "$res" ]] && _sp_no_output "$content"; then
            local good
            good="$(_sp_last_good_attempt "$state_dir" "$s" "${res##*/}" "$req")"
            [[ -n "$good" ]] && _sp_last_good_put "$good" "$summ" "$res"
        fi
        # #2458: the stage's own notes and cut-off list, between marks the
        # blocks writer takes out — kept for a building call, dropped for a
        # fresh one (a judging call, a stage with no tools).
        [[ -n "$own" && -n "${_ZB_SP_MARK_OWN:-}" ]] && _sp_put '%s' "$_ZB_SP_OWN_BEGIN"
        if [[ -n "$own" && -n "$notes" ]]; then
            local _nv=""
            [[ -n "$_SP_NOTES_OLD" ]] && _nv=", written for an earlier version of $_SP_NOTES_OLD — check them against the current one"
            _sp_put '\nYour notes so far%s (where they disagree with a list or a result elsewhere in this prompt, the list or the result is right):\n%s\n' "$_nv" "$(_sp_read "$notes" "$_ZB_SP_NOTES_MAX_BYTES")"
        fi
        if [[ -n "$own" && -n "$cutoff" ]]; then
            _sp_put '\nYour last call was cut off at its time limit before it finished. What it did, step by step, up to the cut-off:\n%s\n' \
                "$(_sp_read "$cutoff" "$_ZB_SP_NOTES_MAX_BYTES")"
        fi
        [[ -n "$own" && -n "${_ZB_SP_MARK_OWN:-}" ]] && _sp_put '%s%s' "$_ZB_SP_OWN_END" "$_ZB_SP_SECT_END"
        if [[ -n "$own" ]]; then _pw_own="$_SP_PW"
        else
            k="${_pw_kof[$s]:--}"
            [[ -n "${_pw_part[$k]:-}" ]] || _pw_kord+=("$k")
            _pw_part[$k]+="$_SP_PW"
        fi
    done
    (( _pw_nv )) || _sp_notes_version "$_pw_np" "$_pw_sig" ""
    _sp_kind_sections "$_pw_rec" "$_pw_kall" _pw_part _pw_kord
    printf '%s' "$_pw_own"
    [[ "$any" -eq 1 || -n "$_pw_rec" ]] || printf '\nNothing has been done before you.\n'
    return 0
}

# _sp_put <format> [arg…] — printf onto the section being built (_SP_PW).
_sp_put() { local _x; printf -v _x -- "$@"; _SP_PW+="$_x"; }  # onto the caller's local _SP_PW

# _sp_kind_sections <records> <kinds-text> <parts-var> <order-var> — one
# section a kind (ADR-067 §2): its records, then what earlier outputs of that
# kind say; a kind with outputs and no records after, then other work. Every
# call is shown the records, a judging call too: no stage draws them (ADR-067 §2).
_sp_kind_sections() {
    local _r="$1" _kt=$'\n'"$2" _sec _head _body _k LC_ALL=C   # bytes: each section cut by its length
    local -n _skp="$3" _sko="$4"; local -A _done=()
    if [[ -n "$_r" && "$_r" != "### "* ]]; then printf '\n%s\n' "$_r"; _r=""; fi
    [[ -n "$_r" ]] && printf '\nAnswer each record shown in full by its id, with an answer word its section names (each word'"'"'s meaning is under its kind above), giving your evidence for any answer that disputes it.\n'
    while [[ -n "$_r" ]]; do
        if [[ "$_r" == *$'\n\n### '* ]]; then _sec="${_r%%$'\n\n### '*}"; _r="${_r:${#_sec}+2}"; else _sec="$_r"; _r=""; fi
        _head="${_sec%%$'\n'*}"; _body=""; [[ "$_sec" == *$'\n'* ]] && _body="${_sec#*$'\n'}"
        _k="${_head#'### '}"; _k="${_k%%:*}"
        printf '\n%s\n' "$_head"
        [[ -n "$_body" ]] && printf '%s\n' "$_body"
        printf '%s' "${_skp[$_k]:-}"; _done[$_k]=1
    done
    for _k in ${_sko[@]+"${_sko[@]}"}; do
        [[ -n "${_done[$_k]:-}" ]] && continue
        if [[ "$_k" == - ]]; then printf '\n### Other earlier work\n'
        else
            _head=""; [[ "$_kt" == *$'\n- '"$_k"': '* ]] && { _head="${_kt#*$'\n- '"$_k"': '}"; _head="${_head%%$'\n'*}"; }
            printf '\n### %s: %s\n' "$_k" "$_head"
        fi
        printf '%s' "${_skp[$_k]:-}"
    done
}

# _sp_list_words " a b c " — "a, b and c".
_sp_list_words() {
    local -a w; read -ra w <<< "$1"
    local n=${#w[@]}
    (( n <= 1 )) && { printf '%s' "${w[*]}"; return 0; }
    local IFS=','; local head="${w[*]:0:n-1}"
    printf '%s and %s' "${head//,/, }" "${w[n-1]}"
}
