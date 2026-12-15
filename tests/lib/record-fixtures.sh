#!/usr/bin/env bash
# tests/lib/record-fixtures.sh — records a test needs, written by the records
# library itself, and the stages a library test writes as (sourced by
# test-helpers.sh).

# zb_test_change_record <artifact_dir> [file…] — a change record for <file>s
# (with none, the files <artifact_dir>/diff.patch changes) in the run, written
# by the records library as build writes one: what a finding about those files
# is about (audit D5/F22: a finding is about records, never none). Its id on
# stdout.
zb_test_change_record() {
    local _d="${1%/}" _id="" _l; shift
    if (( $# == 0 )) && [[ -s "$_d/diff.patch" ]]; then
        while IFS= read -r _l; do [[ "$_l" == "diff --git a/"* ]] && { _l="${_l#diff --git a/}"; set -- "$@" "${_l%% b/*}"; }; done < "$_d/diff.patch"
    fi
    (( $# )) || return 1
    declare -F zb_rec_new_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/record-file.sh"
    mkdir -p "$_d"
    zb_rec_new_v _id "$_d/build-records.json" build change BUWORK "the change to $*" \
        "$(jq -cn '{files: $ARGS.positional}' --args "$@")" > /dev/null 2>&1 || return 1
    # Handed on as the dispatch hands it: a stage reads records only through
    # its input index (D-3). In a command substitution the caller indexes.
    zb_test_index_dir "$_d" || return 1
    printf '%s\n' "$_id"
}

# zb_test_hold_loop <artifact_dir> <raiser> <fix-kind> <open|close> — the
# finding <raiser> keeps while a test holds its loop open: open, it waits on
# the run's stages that create <fix-kind> (change: build; design-part: design;
# test: test-author), so a loop holding one of them goes another round
# (audit C1); close, it is closed. Written by the records library, in the
# raiser's own records file, as a stage writes it.
zb_test_hold_loop() {
    local _f="${1%/}/$2-records.json" _id="" _px="" _m
    for _m in "${BASH_SOURCE[0]%/*}/../../config/stages/$2.yaml" ${ZBUILD_STAGES_ROOT:+"$ZBUILD_STAGES_ROOT/$2.yaml"}; do
        [[ -f "$_m" ]] && _px="$(awk '/^id_prefix:/{print $2; exit}' "$_m")"
    done
    declare -F zb_rec_new_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/record-file.sh"
    mkdir -p "${1%/}"
    [[ -s "$_f" ]] && _id="$(jq -r '[.records[]? | select(.kind == "finding" and .state == "open" and .text == "a test holds the loop open") | .id][0] // ""' "$_f")"
    if [[ "$4" == open ]]; then
        # Raised again when it is already open: it waits on the stages that fix
        # it once more, not on its raiser (an answer was given since).
        if [[ -n "$_id" ]]; then zb_rec_move "$_f" "$2" "$_id" closed > /dev/null; zb_rec_move "$_f" "$2" "$_id" open > /dev/null
        else zb_rec_new_v _id "$_f" "$2" finding "${_px}HOLD" "a test holds the loop open" "$(jq -cn --arg k "$3" '{fix: $k}')" > /dev/null; fi
    elif [[ -n "$_id" ]]; then
        zb_rec_move "$_f" "$2" "$_id" closed > /dev/null
    fi
}

# zb_test_answer_hold <artifact_dir> <answerer> <raiser> [word] — <answerer>
# answers <raiser>'s open test finding (zb_test_hold_loop's) in its own records
# file, as a stage the finding is meant for does (word: fixed by default); then
# the finding waits on its raiser. Nothing when none is open.
zb_test_answer_hold() {
    local _rf="${1%/}/$3-records.json" _af="${1%/}/$2-records.json" _id=""
    [[ -s "$_rf" ]] || return 0
    _id="$(jq -r '[.records[]? | select(.kind == "finding" and .state == "open" and .text == "a test holds the loop open") | .id][0] // ""' "$_rf")"
    [[ -n "$_id" ]] || return 0
    zb_rec_answer "$_af" "$2" "$(zb_rec_message engine "$2" "$_id" "$_id" "$_rf")" "$_id" "${4:-fixed}" "a test answers it" '{}' "$_rf" > /dev/null
}

# zb_test_turn <artifact_dir> <stage> [open <fix-kind>] [make <kind>] [answer wrong] — a
# stand-in stage's turn, as a real one's records would show it (D, #2738): what
# waits on <stage> (zb_loop_waits_v, the reader the engine skips by) is
# answered — another's finding fixed, any other record holds; its own answered
# finding is closed, or raised again under [open] (it still fails); [open]
# with none of its own raises one meant for <fix-kind>'s makers; [make] adds a
# record of <kind> under its prefix; [answer wrong] answers another's finding
# wrong — not reproduced, where it is fixed. All by the records library's writers.
zb_test_turn() {
    local _a="${1%/}" _s="$2" _w="" _l _id _f _rf _k _by _hold="" _make="" _new="" _px="" _fw=fixed _ft=checked
    shift 2
    while (( $# )); do case "$1" in open) _hold="$2"; shift 2 ;; make) _make="$2"; shift 2 ;; answer) _fw="$2" _ft="not reproduced: tests/unit/x-test.sh"; shift 2 ;; *) return 2 ;; esac; done
    declare -F zb_loop_waits_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/loop-waits.sh"
    mkdir -p "$_a"
    zb_loop_waits_v _w "${ZBUILD_PLUGINS_ROOT:-${BASH_SOURCE[0]%/*}/../../plugins}" "${_a%/*}" "$_s" || return 1
    while IFS= read -r _l; do
        _id="${_l%% *}"; [[ -n "$_id" ]] || continue
        _rf=""; for _f in "$_a"/*-records.json; do jq -e --arg i "$_id" 'any(.records[]?; .id == $i)' "$_f" >/dev/null 2>&1 && { _rf="$_f"; break; }; done
        [[ -n "$_rf" ]] || continue
        _k="$(jq -r --arg i "$_id" '.records[] | select(.id == $i) | .kind' "$_rf")"; _by="$(jq -r .by "$_rf")"
        if [[ "$_by" == "$_s" ]]; then
            zb_rec_move "$_rf" "$_s" "$_id" closed > /dev/null
            [[ -n "$_hold" ]] && { zb_rec_move "$_rf" "$_s" "$_id" open > /dev/null; _new=1; }
        else
            zb_rec_answer "$_a/$_s-records.json" "$_s" "$(zb_rec_message engine "$_s" "$_id" "$_id" "$_rf")" "$_id" \
                "$([[ "$_k" == finding ]] && echo "$_fw" || echo holds)" "$([[ "$_k" == finding ]] && echo "$_ft" || echo checked)" '{}' "$_rf" > /dev/null
        fi
    done <<< "$_w"
    [[ -n "$_hold" && -z "$_new" ]] && zb_test_hold_loop "$_a" "$_s" "$_hold" open
    if [[ -n "$_make" ]]; then
        for _f in "${BASH_SOURCE[0]%/*}/../../config/stages/$_s.yaml" ${ZBUILD_STAGES_ROOT:+"$ZBUILD_STAGES_ROOT/$_s.yaml"}; do
            [[ -f "$_f" ]] && _px="$(awk '/^id_prefix:/{print $2; exit}' "$_f")"
        done
        zb_rec_new_v _l "$_a/$_s-records.json" "$_s" "$_make" "${_px}WORK" "the work of a round" '{}' > /dev/null
    fi
    return 0
}

# zb_test_hold_stage <id>:<PX>:<kind,kind>[:<role>] … — test stages
# (zb_test_record_stages) that also declare their records file,
# <id>-records.json, so the engine reads it, and the role a template names
# them by: a stage of a test's loop that zb_test_hold_loop can hold open or
# wait on. Exports ZBUILD_PLUGINS_ROOT.
zb_test_hold_stage() {
    local _s _id _role _m
    local -a _st=()
    for _s in "$@"; do _st+=("$(cut -d: -f1-3 <<< "$_s")"); done
    zb_test_record_stages "${_st[@]}"
    for _s in "$@"; do
        _id="${_s%%:*}"; _role="$(cut -d: -f4 <<< "$_s")"; _m="$ZBUILD_PLUGINS_ROOT/fixture/$_id/manifest.yaml"
        [[ -n "$_role" ]] && printf 'provides:\n  role: %s\n' "$_role" >> "$_m"
        # shellcheck disable=SC2016  # ${artifact_dir} is the manifest's, filled at dispatch
        printf 'outputs:\n  - id: %s_records\n    path: "${artifact_dir}/%s-records.json"\n    type: records.json@2\n    format: json\n    required: false\n' \
            "${_id//-/_}" "$_id" >> "$_m"
    done
    zb_test_stages "$ZBUILD_PLUGINS_ROOT"
}

# _zb_test_rec_root — the test's plugins root for the records library: each
# real plugin linked in, one folder per category. Exports ZBUILD_PLUGINS_ROOT.
_zb_test_rec_root() {
    local _root="${TEST_TEMP_DIR:?}/rec-plugins" _real _p _c
    _real="$(cd "${BASH_SOURCE[0]%/*}/../../plugins" && pwd)"
    if [[ ! -d "$_root" ]]; then
        for _p in "$_real"/*/*/; do
            _p="${_p%/}"; _c="${_p%/*}"; _c="${_c##*/}"
            mkdir -p "$_root/$_c"; ln -s "$_p" "$_root/$_c/${_p##*/}"
        done
    fi
    export ZBUILD_PLUGINS_ROOT="$_root"
}

# zb_test_record_stages <id>:<PX>:<kind,kind> … — test stages the records
# library lets write (audit F6: a stage writes only what its manifest
# declares): each a manifest with its id prefix and the kinds it creates, beside
# every real plugin. Exports ZBUILD_PLUGINS_ROOT.
zb_test_record_stages() {
    local _s _id _px _k
    _zb_test_rec_root
    for _s in "$@"; do
        IFS=: read -r _id _px _k <<< "$_s"
        mkdir -p "$ZBUILD_PLUGINS_ROOT/fixture/$_id"
        printf 'id: %s\nkind: agent\nid_prefix: %s\nrecords:\n  creates: [%s]\n' "$_id" "$_px" "${_k//,/, }" > "$ZBUILD_PLUGINS_ROOT/fixture/$_id/manifest.yaml"
    done
    zb_test_stages "$ZBUILD_PLUGINS_ROOT"
}

# zb_test_stage_file <stage> <file> — <file> read as <stage>'s stage file (a
# test's copy that declares more), in the test's stages root (ADR-078).
# Exports ZBUILD_STAGES_ROOT.
zb_test_stage_file() {
    zb_test_stages "${ZBUILD_PLUGINS_ROOT:-${TEST_TEMP_DIR:?}/plugins}"
    [[ -L "$ZBUILD_STAGES_ROOT/$1.yaml" ]] && unlink "$ZBUILD_STAGES_ROOT/$1.yaml"
    cp "$2" "$ZBUILD_STAGES_ROOT/$1.yaml"
}

# zb_test_stage_index <index-file> <output-id>=<path>… — an input index as the
# dispatch hands it (core/pipeline/input-resolve.sh): each <output-id> one of
# the declared outputs of the stage files (an id given twice is a map group's
# members), and its records files those whose output its manifest declares
# records.json@2, read with the engine's own reader of a manifest's outputs
# (_registry_output_rows_v). Exports ZBUILD_STAGE_RECORDS and
# ZBUILD_STAGE_INPUT_PATHS, the lists the dispatch hands on with it; the caller sets ZBUILD_STAGE_INPUTS to the index
# where the stage runs (a stage reads the list only with an index). For a test
# whose inputs sit at paths no manifest names; stage-records-index-test.sh
# RI1–RI2 test the engine's own writer.
zb_test_stage_index() {
    local _ix="$1" _a _id _p _m _rows _oi _op _ot _recs=""; shift
    declare -F _registry_output_rows_v >/dev/null 2>&1 || source "$REPO_ROOT/core/plugin-registry/output-paths.sh"
    local -A _typ=()
    for _m in "${REPO_ROOT:?}"/config/stages/*.yaml ${ZBUILD_STAGES_ROOT:+"$ZBUILD_STAGES_ROOT"/*.yaml}; do
        _rows=""; _registry_output_rows_v _rows "$_m" 2>/dev/null || continue
        while IFS=$'\x1f' read -r _oi _op _ot _; do [[ -n "$_oi" ]] && _typ[$_oi]="$_ot"; done <<< "$_rows"
    done
    local -a _args=()
    for _a in "$@"; do
        _id="${_a%%=*}"; _p="${_a#*=}"
        [[ -n "${_typ[$_id]+x}" ]] || { echo "zb_test_stage_index: no manifest declares the output $_id" >&2; return 1; }
        _args+=("$_id" "$_p")
        # As the engine's writer: a records file that is there, empty or not.
        [[ "${_typ[$_id]}" == records.json@2 && -e "$_p" ]] && _recs+="${_recs:+$'\n'}$_p"
    done
    jq -n --arg recs "$_recs" '$ARGS.positional as $a | [range(0; ($a | length) - 1; 2) as $i | {key: $a[$i], value: $a[$i + 1]}]
        | group_by(.key) | map({key: .[0].key, value: (if length > 1 then map(.value) else .[0].value end)}) | from_entries
        | {schema_version: 2, inputs: ., records: ($recs | split("\n") | map(select(length > 0)))}' \
        --args ${_args[@]+"${_args[@]}"} > "$_ix" || return 1
    export ZBUILD_STAGE_RECORDS="$_recs"
    # The index's inputs, a path a line in its order, as the dispatch hands them on.
    ZBUILD_STAGE_INPUT_PATHS="$(jq -r '.inputs[] | if type == "array" then .[] else . end' "$_ix")"; export ZBUILD_STAGE_INPUT_PATHS
}

# zb_test_index_dir <artifacts dir> [stage] — the outputs in a run's artifacts
# folder (<state>/artifacts) handed on by the engine's own writer, as the
# dispatch hands them (a stage reads records only through its input index,
# D-3): _inputs_stage_env, with every stage file's stage in the flow (or the
# template's, when one is loaded). [stage] names the index (zb-test).
zb_test_index_dir() {
    local _d="${1%/}" _ixs="${2:-zb-test}" _m _id _flow=""
    local IFS=$' \t\n'   # the dispatch's: a caller's IFS never splits the flow
    [[ "${_d##*/}" == artifacts ]] || { echo "zb_test_index_dir: $_d is not a run's artifacts folder (<state>/artifacts), the only place the engine's writer reads" >&2; return 1; }
    declare -F _inputs_stage_env >/dev/null 2>&1 || source "$REPO_ROOT/core/pipeline/input-resolve.sh"
    for _m in "${REPO_ROOT:?}"/config/stages/*.yaml ${ZBUILD_STAGES_ROOT:+"$ZBUILD_STAGES_ROOT"/*.yaml}; do
        [[ -f "$_m" ]] || continue
        _id="${_m##*/}"; _flow+="${_id%.yaml} "
    done
    ZBUILD_INPUTS_FLOW="${ZBUILD_INPUTS_FLOW:-$_flow}" _inputs_stage_env "$_ixs" "${ZBUILD_PLUGINS_ROOT:-$REPO_ROOT/plugins}" "${_d%/*}" || return 1
    export ZBUILD_STAGE_INPUTS ZBUILD_STAGE_READERS ZBUILD_STAGE_RECORDS ZBUILD_STAGE_INPUT_PATHS
}
