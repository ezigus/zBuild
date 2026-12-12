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
    printf '%s\n' "$_id"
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
}

# zb_test_plugin_manifest <category/id> <manifest> — the records library reads
# <manifest> as that plugin's (a test's copy that declares more, such as made-up
# lenses); its other files stay the real ones. Exports ZBUILD_PLUGINS_ROOT.
zb_test_plugin_manifest() {
    local _d _f
    _zb_test_rec_root
    _d="$ZBUILD_PLUGINS_ROOT/$1"
    if [[ -L "$_d" ]]; then
        _f="$(cd "$_d" && pwd -P)"; unlink "$_d"; mkdir -p "$_d"
        for _f in "$_f"/*; do [[ "${_f##*/}" == manifest.yaml ]] || ln -s "$_f" "$_d/${_f##*/}"; done
    fi
    cp "$2" "$_d/manifest.yaml"
}

# zb_test_stage_index <index-file> <output-id>=<path>… — an input index as the
# dispatch hands it (core/pipeline/input-resolve.sh): each <output-id> one of
# the repository's declared outputs (an id given twice is a map group's
# members), and its records files those whose output its manifest declares
# records.json@2, read with the engine's own reader of a manifest's outputs
# (_registry_output_rows_v). Exports ZBUILD_STAGE_RECORDS, the list the
# dispatch hands on with it; the caller sets ZBUILD_STAGE_INPUTS to the index
# where the stage runs (a stage reads the list only with an index). For a test
# whose inputs sit at paths no manifest names; stage-records-index-test.sh
# RI1–RI2 test the engine's own writer.
zb_test_stage_index() {
    local _ix="$1" _a _id _p _m _rows _oi _op _ot _recs="" _root="${REPO_ROOT:?}/plugins"; shift
    declare -F _registry_output_rows_v >/dev/null 2>&1 || source "$REPO_ROOT/core/plugin-registry/output-paths.sh"
    local -A _typ=()
    for _m in "$_root"/*/*/manifest.yaml; do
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
}
