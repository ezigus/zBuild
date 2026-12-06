#!/usr/bin/env bash
# scripts/lib/manifest-records.sh — the record kinds a stage's manifest says it
# raises and is shown (#2677, ADR-077, ADR-001): its `records:` block,
#
#   records:
#     creates: [finding]
#     sees: [finding, test]
#
# The engine's rules name no stage (config/records/<kind>.json); what a stage
# does with records is said here. Read in bash, with no process: it is read on
# every dispatch. lint-records-rules.sh checks what it names.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_MANIFEST_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_MANIFEST_RECORDS_LOADED=1

# zb_manifest_records_v <var> <manifest> <creates|sees> — the kinds, space-
# separated; empty when the manifest has no records: block or names none. Rc 1
# when the manifest cannot be read.
zb_manifest_records_v() {
    local -n _zmr="$1"; local _f="$2" _key="$3" _l _in=0 _v; local -a _zmr_w=()
    _zmr=""
    [[ -r "$_f" ]] || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "records:"* ]]; then _in=1; continue; fi
        [[ "$_in" == 1 ]] || continue
        [[ "$_l" =~ ^[[:space:]] || -z "$_l" ]] || break
        if [[ "$_l" =~ ^[[:space:]]+${_key}:[[:space:]]*\[([^]]*)\] ]]; then
            _v="${BASH_REMATCH[1]//,/ }"
            read -r -a _zmr_w <<< "$_v"
            _zmr="${_zmr_w[*]}"
            return 0
        fi
    done < "$_f"
    return 0
}

# zb_manifest_records_check <root> — every manifest's records: block against the
# kinds in <root>/config/records (ADR-077): each kind one of them; a stage that
# creates records has an id_prefix and an output of type records.json@2 named
# <name>-records.json (its saved copy is found by that name), and
# one with such an output creates records; no key but creates and sees, each
# written [kind, kind], and stops_run (true or false; true only on a stage that
# creates records: findings about them stop the run, #2677 step 4). Prints each problem, naming the manifest; rc 1 when
# there is one.
zb_manifest_records_check() {
    local _root="$1" _m _rel _l _in _k _w _bad=0 _cr _se _pre _rout _oid _opath _stop
    for _m in "$_root"/plugins/*/*/manifest.yaml; do
        [[ -f "$_m" ]] || continue
        _rel="${_m#"$_root"/}"; _in=0; _pre=0; _rout=0; _oid=""; _opath=""; _stop=""
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ "$_l" =~ ^id_prefix:[[:space:]]*[A-Z] ]] && _pre=1
            [[ "$_l" =~ ^[[:space:]]+-[[:space:]]+id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _oid="${BASH_REMATCH[1]}"; _opath=""; }
            [[ "$_l" =~ ^[[:space:]]+path:[[:space:]]*\"?([^\"[:space:]]*) ]] && _opath="${BASH_REMATCH[1]}"
            if [[ "$_l" =~ ^[[:space:]]+type:[[:space:]]*records\.json@2[[:space:]]*$ ]]; then
                _rout=1
                # Its saved copy takes the artifact folder's own files by
                # their name (artifact-persist.sh).
                [[ "$_opath" =~ ^\$\{artifact_dir\}/[^/]+-records\.json$ ]] \
                    || { printf '%s: %s is a records file: name it <name>-records.json\n' "$_rel" "${_oid:-an output}"; _bad=1; }
            fi
            if [[ "$_l" == "records:"* ]]; then _in=1; continue; fi
            [[ "$_in" == 1 ]] || continue
            if [[ -n "$_l" && ! "$_l" =~ ^[[:space:]] ]]; then _in=0; continue; fi
            [[ "$_l" =~ ^[[:space:]]*(#.*)?$ ]] && continue
            if [[ "$_l" =~ ^[[:space:]]{2}([a-z_]+): ]]; then
                _k="${BASH_REMATCH[1]}"
                if [[ "$_k" == stops_run ]]; then
                    # #2677 step 4: findings about its records stop the run.
                    [[ "$_l" =~ ^[[:space:]]{2}stops_run:[[:space:]]*(true|false)[[:space:]]*$ ]] && _stop="${BASH_REMATCH[1]}" \
                        || { printf '%s: records: stops_run is true or false\n' "$_rel"; _bad=1; }
                elif [[ "$_k" != creates && "$_k" != sees ]]; then
                    printf '%s: records: %s is not creates, sees or stops_run\n' "$_rel" "$_k"; _bad=1
                elif [[ ! "$_l" =~ ^[[:space:]]{2}[a-z]+:[[:space:]]*\[[^]]*\][[:space:]]*$ ]]; then
                    printf '%s: records: %s is written [kind, kind]\n' "$_rel" "$_k"; _bad=1
                fi
            elif [[ "$_l" =~ ^[[:space:]]{3,} ]]; then
                printf '%s: records: %s is written [kind, kind]\n' "$_rel" "${_k:-a list}"; _bad=1
            fi
        done < "$_m"
        zb_manifest_records_v _cr "$_m" creates; zb_manifest_records_v _se "$_m" sees
        for _w in $_cr $_se; do
            [[ -f "$_root/config/records/$_w.json" ]] && continue
            printf '%s: records: %s is not a kind of config/records\n' "$_rel" "$_w"; _bad=1
        done
        if [[ -n "$_cr" ]]; then
            [[ "$_pre" == 1 ]] || { printf '%s: creates records but has no id_prefix\n' "$_rel"; _bad=1; }
            [[ "$_rout" == 1 ]] || { printf '%s: creates records but declares no output of type records.json@2\n' "$_rel"; _bad=1; }
        elif [[ "$_rout" == 1 ]]; then
            printf '%s: declares a records output but creates no kind\n' "$_rel"; _bad=1
        fi
        [[ "$_stop" == true && -z "$_cr" ]] && { printf '%s: records: stops_run is for a stage that creates records\n' "$_rel"; _bad=1; }
    done
    return "$_bad"
}

# zb_manifest_records_outputs_v <var> <manifest> — the ids of the outputs whose
# type is records.json@2 (a stage's records file), space-separated; no process.
zb_manifest_records_outputs_v() {
    local -n _zmo="$1"; local _l _id="" _in=0
    _zmo=""
    [[ -r "$2" ]] || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "outputs:"* ]]; then _in=1; continue; fi
        [[ "$_in" == 1 ]] || continue
        [[ -z "$_l" || "$_l" =~ ^[[:space:]] ]] || { _in=0; continue; }
        [[ "$_l" =~ ^[[:space:]]+-[[:space:]]+id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _id="${BASH_REMATCH[1]}"; continue; }
        [[ -n "$_id" && "$_l" =~ ^[[:space:]]+type:[[:space:]]*records\.json@2[[:space:]]*$ ]] && _zmo+="${_zmo:+ }$_id"
    done < "$2"
    return 0
}
