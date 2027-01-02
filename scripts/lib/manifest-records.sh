#!/usr/bin/env bash
# scripts/lib/manifest-records.sh — the record kinds a stage's manifest says it
# raises and is shown (#2677, ADR-077, ADR-054): its `records:` block,
#
#   records:
#     creates: [finding]
#     answers: [test]          # gives each a status; a record waits on it
#     sees: [issue-text]       # only reads
#
# A kind's rules name no stage (record-rules.sh lists where each is); what a
# stage does with records is said here. Read in bash, with no process: it is read on
# every dispatch. lint-records-rules.sh checks what it names.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_MANIFEST_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_MANIFEST_RECORDS_LOADED=1

# zb_manifest_records_v <var> <manifest> <creates|answers|sees> — the kinds, space-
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

# zb_manifest_kinds_v <var> <manifest> — "<answers>|<sees>": the kinds its
# calls give a status on, then those they only read, each space-separated;
# Records shows both (ADR-077 §2, ADR-067 §2). A kind whose status its own
# code states (states_itself) its calls only read. Rc 1 when the manifest
# cannot be read.
zb_manifest_kinds_v() {
    local -n _zmk="$1"; local _zmk_a="" _zmk_s="" _zmk_i="" _zmk_k _zmk_o=""
    _zmk=""
    zb_manifest_records_v _zmk_a "$2" answers || return 1
    zb_manifest_records_v _zmk_s "$2" sees
    zb_manifest_records_v _zmk_i "$2" states_itself
    for _zmk_k in $_zmk_a; do
        if [[ " $_zmk_i " == *" $_zmk_k "* ]]; then _zmk_s+="${_zmk_s:+ }$_zmk_k"; else _zmk_o+="${_zmk_o:+ }$_zmk_k"; fi
    done
    _zmk="$_zmk_o|$_zmk_s"
}

# zb_manifest_records_reader_v <var> <manifest> — the reader of its records it
# declares (records: reader: <a file in its plugin>), as written; empty when it
# declares none. Read with no process (decided with the user 2026-12-07).
zb_manifest_records_reader_v() {
    local -n _zmrr="$1"; local _f="$2" _l _in=0
    _zmrr=""
    [[ -r "$_f" ]] || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "records:"* ]]; then _in=1; continue; fi
        [[ "$_in" == 1 ]] || continue
        [[ "$_l" =~ ^[[:space:]] || -z "$_l" ]] || break
        if [[ "$_l" =~ ^[[:space:]]{2}reader:[[:space:]]*\"?([^\"[:space:]]+)\"?[[:space:]]*$ ]]; then
            _zmrr="${BASH_REMATCH[1]}"; return 0
        fi
    done < "$_f"
    return 0
}

# The results it provides, by name, or their reader, as written (results:
# provides: [name, ...], reader: <file>); read with no process (ADR-077).
zb_manifest_results_v() {
    local -n _zmrs="$1"; local _f="$2" _key="$3" _l _in=0; local -a _zmrs_w=()
    _zmrs=""
    [[ -r "$_f" ]] || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "results:"* ]]; then _in=1; continue; fi
        [[ "$_in" == 1 ]] || continue
        [[ "$_l" =~ ^[[:space:]] || -z "$_l" ]] || break
        if [[ "$_key" == provides && "$_l" =~ ^[[:space:]]{2}provides:[[:space:]]*\[([^]]*)\] ]]; then
            read -r -a _zmrs_w <<< "${BASH_REMATCH[1]//,/ }"; _zmrs="${_zmrs_w[*]}"; return 0
        elif [[ "$_key" == reader && "$_l" =~ ^[[:space:]]{2}reader:[[:space:]]*\"?([^\"[:space:]]+)\"?[[:space:]]*$ ]]; then
            _zmrs="${BASH_REMATCH[1]}"; return 0
        fi
    done < "$_f"
    return 0
}

# zb_manifest_readers_v <var> <stage file> [plugins_root] — every reader it
# declares, "kind|result <key> <abs path>" a line; none for a
# reader outside its plugin or missing. The engine, loader and lint read this.
zb_manifest_readers_v() {
    local -n _zmrd="$1"; local _f="$2" _d _rr="" _cr="" _sr="" _tp="" _k
    _zmrd=""
    # ADR-054: a reader is a file of the plugin the stage runs.
    declare -F zb_manifest_code_dir_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stages-root.sh"
    zb_manifest_code_dir_v _d "$_f" "${3:-}" || _d=""
    zb_manifest_records_reader_v _rr "$_f" || return 1
    if [[ -n "$_rr" && "$_rr" != /* && "/$_rr/" != *"/../"* && -f "$_d/$_rr" ]]; then
        zb_manifest_records_v _cr "$_f" creates
        for _k in $_cr; do [[ "$_k" == finding ]] || _zmrd+="kind $_k $_d/$_rr"$'\n'; done
    fi
    zb_manifest_results_v _sr "$_f" reader
    if [[ -n "$_sr" && "$_sr" != /* && "/$_sr/" != *"/../"* && -f "$_d/$_sr" ]]; then
        zb_manifest_results_v _tp "$_f" provides
        for _k in $_tp; do _zmrd+="result $_k $_d/$_sr"$'\n'; done
    fi
    return 0
}

# zb_manifest_records_check <root> — every manifest's records: block against the
# kinds (ADR-077 §2): finding in <root>/config/records, each other kind beside the
# stage file of <root>/config/stages that names it. Each kind it lists
# is one of them; each kind it creates but the engine's names its rules, a
# file beside it, named for the kind, that is JSON; a stage that
# creates records has an id_prefix and its primary output is its one output file,
# of type stage-output.json@1, named <name>-output.json (its saved copy is found
# by that name; #2754); no output is of a type the one file replaced; no key
# but creates, answers (kinds it gives a status on), sees (kinds it only
# reads; none on both lists) and states_itself (kinds it answers whose status
# its own code states, #2800), each written [kind, kind], and stops_run (true or false; true only on a stage that
# creates records: findings about them stop the run, #2677 step 4) and checks_every_finding (true or false). Prints each problem, naming the manifest; rc 1 when
# there is one.
zb_manifest_records_check() {
    local _root="$1" _m _rel _l _in _k _w _bad=0 _cr _se _pre _rout _oid _opath _otype _oprim _sid _stop _kf _words _fields _t _f _qp _calls _cl; local -a _fs=()
    local -A _dv=() _kfs=() _eng=() _namer=()
    declare -F zb_quote_place_problem_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/quote-places.sh"
    # A stage's records are in its stage file (ADR-054 §1); a plugin no stage
    # runs keeps its own in its manifest.
    declare -F zb_manifest_code_dir_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stages-root.sh"
    declare -F zb_record_rules_files_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-rules.sh"
    local -a _rfl=(); zb_record_rules_files_v _rfl "$_root/config/stages" "$_root/config/records"
    for _kf in ${_rfl[@]+"${_rfl[@]}"}; do _k="${_kf##*/}"; _kfs[${_k%.json}]="$_kf"; done
    for _kf in "$_root"/config/records/*.json; do [[ -f "$_kf" ]] || continue; _k="${_kf##*/}"; _eng[${_k%.json}]=1; done
    # A kind whose rules file describes it (finding, the engine's) is described
    # there alone (#2860): one read of them all.
    local -A _ownd=()
    while IFS= read -r _kf; do [[ -n "$_kf" ]] && { _k="${_kf##*/}"; _ownd[${_k%.json}]=1; }; done \
        < <(jq -r 'select(.description) | input_filename' ${_rfl[@]+"${_rfl[@]}"} 2>/dev/null)
    local _cd
    for _m in "$_root"/config/stages/*.yaml "$_root"/plugins/*/*/manifest.yaml; do
        [[ -f "$_m" ]] || continue
        _cd=""; zb_manifest_code_dir_v _cd "$_m" "$_root/plugins" || _cd=""
        _rel="${_m#"$_root"/}"; _in=0; _pre=0; _rout=0; _oid=""; _opath=""; _stop=""; _otype=""; _oprim=""; _sid=""
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ "$_l" =~ ^id_prefix:[[:space:]]*[A-Z] ]] && _pre=1
            # A stage file's own name (ADR-054): it names the stage's one output file.
            [[ "$_rel" == config/stages/* && "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && _sid="${BASH_REMATCH[1]}"
            [[ "$_l" =~ ^[[:space:]]+-[[:space:]]+id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _oid="${BASH_REMATCH[1]}"; _opath=""; }
            [[ "$_l" =~ ^[[:space:]]+path:[[:space:]]*\"?([^\"[:space:]]*) ]] && _opath="${BASH_REMATCH[1]}"
            # #2754 (ADR-054 §5, ADR-054): a stage's verdict and its records are
            # its one output file, its primary; the two old files are refused.
            if [[ "$_l" =~ ^[[:space:]]+type:[[:space:]]*(records|result)\.json@2[[:space:]]*$ ]]; then
                printf '%s: %s is of type %s: a stage'"'"'s verdict and records are its one output file (stage-output.json@1)\n' "$_rel" "${_oid:-an output}" "${BASH_REMATCH[1]}.json@2"; _bad=1
            fi
            if [[ "$_l" =~ ^[[:space:]]+type:[[:space:]]*stage-output\.json@1[[:space:]]*$ ]]; then
                _rout=1; _otype="$_oid"
                # Its saved copy takes the artifact folder's own files by
                # their name (artifact-persist.sh).
                [[ "$_opath" =~ ^\$\{artifact_dir\}/[^/]+-output\.json$ ]] \
                    || { printf '%s: %s is a stage'"'"'s output file: name it <name>-output.json\n' "$_rel" "${_oid:-an output}"; _bad=1; }
                [[ -z "$_sid" || "$_opath" == "\${artifact_dir}/$_sid-output.json" ]] \
                    || { printf '%s: %s is the stage'"'"'s output file: name it %s-output.json\n' "$_rel" "${_oid:-an output}" "$_sid"; _bad=1; }
            fi
            [[ "$_l" =~ ^[[:space:]]+primary:[[:space:]]*true ]] && _oprim="$_oid"
            if [[ "$_l" == "records:"* ]]; then _in=1; continue; fi
            [[ "$_in" == 1 ]] || continue
            if [[ -n "$_l" && ! "$_l" =~ ^[[:space:]] ]]; then _in=0; continue; fi
            [[ "$_l" =~ ^[[:space:]]*(#.*)?$ ]] && continue
            if [[ "$_l" =~ ^[[:space:]]{2}([a-z_]+): ]]; then
                _k="${BASH_REMATCH[1]}"
                if [[ "$_k" == stops_run || "$_k" == checks_every_finding ]]; then
                    # #2677 step 4: findings about its records stop the run. checks_every_finding:
                    # its check judges every not-required answer to a finding of its own (ADR-068 §4).
                    if [[ "$_l" =~ ^[[:space:]]{2}$_k:[[:space:]]*(true|false)[[:space:]]*$ ]]; then [[ "$_k" == stops_run ]] && _stop="${BASH_REMATCH[1]}"
                    else printf '%s: records: %s is true or false\n' "$_rel" "$_k"; _bad=1; fi
                elif [[ "$_k" == kinds || "$_k" == types ]]; then
                    :   # #2677 step 5: read below (zb_manifest_records_decl_v)
                elif [[ "$_k" == reader ]]; then
                    :   # read below (zb_manifest_records_reader_v)
                elif [[ "$_k" != creates && "$_k" != answers && "$_k" != sees && "$_k" != states_itself && "$_k" != answer_quotes ]]; then
                    printf '%s: records: %s is not creates, answers, sees, states_itself, stops_run, checks_every_finding, kinds, types, reader or answer_quotes\n' "$_rel" "$_k"; _bad=1
                elif [[ ! "$_l" =~ ^[[:space:]]{2}[a-z_]+:[[:space:]]*\[[^]]*\][[:space:]]*$ ]]; then
                    printf '%s: records: %s is written [kind, kind]\n' "$_rel" "$_k"; _bad=1
                fi
            elif [[ "$_l" =~ ^[[:space:]]{3,} && "$_k" != kinds && "$_k" != types ]]; then
                printf '%s: records: %s is written [kind, kind]\n' "$_rel" "${_k:-a list}"; _bad=1
            fi
        done < "$_m"
        # Its results: provides [name, ...] and a reader (decided 2026-12-07).
        local _rsl _rin=0
        while IFS= read -r _rsl || [[ -n "$_rsl" ]]; do
            if [[ "$_rsl" == "results:"* ]]; then _rin=1; continue; fi
            [[ "$_rin" == 1 ]] || continue
            [[ -z "$_rsl" || "$_rsl" =~ ^[[:space:]]*(#.*)?$ ]] && continue
            [[ "$_rsl" =~ ^[[:space:]] ]] || break
            [[ "$_rsl" =~ ^[[:space:]]{2}provides:[[:space:]]*\[[a-z0-9,[:space:]-]*\][[:space:]]*$ \
                || "$_rsl" =~ ^[[:space:]]{2}reader:[[:space:]]*[^[:space:]]+[[:space:]]*$ ]] \
                || { printf '%s: results: is provides: [name, name] and reader: <file>\n' "$_rel"; _bad=1; }
        done < "$_m"
        local _srd="" _stp=""; zb_manifest_results_v _srd "$_m" reader; zb_manifest_results_v _stp "$_m" provides
        if [[ -n "$_srd" ]]; then
            if [[ "$_srd" == /* || "/$_srd/" == *"/../"* ]]; then printf '%s: results: reader %s is outside its plugin\n' "$_rel" "$_srd"; _bad=1
            elif [[ ! -f "$_cd/$_srd" ]]; then printf '%s: results: reader %s is not a file of the plugin\n' "$_rel" "$_srd"; _bad=1; fi
        fi
        [[ -n "$_stp" && -z "$_srd" ]] && { printf '%s: results: provides names with no reader\n' "$_rel"; _bad=1; }
        # Its reader is a file of its own plugin, there (decided 2026-12-07).
        local _rd=""; zb_manifest_records_reader_v _rd "$_m"
        if [[ -n "$_rd" ]]; then
            if [[ "$_rd" == /* || "/$_rd/" == *"/../"* ]]; then printf '%s: records: reader %s is outside its plugin\n' "$_rel" "$_rd"; _bad=1
            elif [[ ! -f "$_cd/$_rd" ]]; then printf '%s: records: reader %s is not a file of the plugin\n' "$_rel" "$_rd"; _bad=1; fi
        fi
        local _an=""; zb_manifest_records_v _cr "$_m" creates; zb_manifest_records_v _an "$_m" answers; zb_manifest_records_v _se "$_m" sees
        # #2800: a kind whose status the stage's own code states is one it answers.
        local _si=""; zb_manifest_records_v _si "$_m" states_itself
        for _w in $_si; do
            [[ " $_an " == *" $_w "* ]] || { printf '%s: records: states_itself %s is not a kind it answers\n' "$_rel" "$_w"; _bad=1; }
        done
        # Each kind on one list: a kind it answers it sees (ADR-077 §2).
        for _w in $_se; do
            [[ " $_an " == *" $_w "* ]] && { printf '%s: records: %s is on answers and on sees: a kind it answers it sees\n' "$_rel" "$_w"; _bad=1; }
        done
        _dv=(); zb_manifest_records_decl_v _dv "$_m"
        # A kind it creates but the engine's is defined in its own folder,
        # beside its stage file; only its maker names its rules.
        local _rp _stem="${_m##*/}"; _stem="${_stem%.yaml}"
        for _k in "${!_dv[@]}"; do
            [[ "$_k" =~ ^kind\.([a-z-]+)\.rules$ ]] || continue
            _w="${BASH_REMATCH[1]}"
            [[ " $_cr " == *" $_w "* ]] || { printf '%s: records: rules for %s, which it does not create\n' "$_rel" "$_w"; _bad=1; continue; }
            if [[ -n "${_namer[$_w]:-}" ]]; then
                printf "%s: records: %s's rules are named by %s and %s: a kind has one maker\n" "$_rel" "$_w" "${_namer[$_w]}" "${_m##*/}"; _bad=1
            else _namer[$_w]="${_m##*/}"; fi
        done
        for _w in $_cr; do
            [[ -n "${_eng[$_w]:-}" ]] && continue
            _rp="${_dv[kind.$_w.rules]:-}"
            if [[ -z "$_rp" ]]; then printf '%s: records: %s has no rules file (kinds: %s: rules:)\n' "$_rel" "$_w" "$_w"; _bad=1
            elif [[ "$_rp" != "$_stem/"* || "/$_rp/" == *"/../"* ]]; then printf "%s: records: %s's rules %s are outside the stage's own folder (%s/)\n" "$_rel" "$_w" "$_rp" "$_stem"; _bad=1
            elif [[ ! -f "${_m%/*}/$_rp" ]]; then printf "%s: records: %s's rules %s are not a file beside the stage file\n" "$_rel" "$_w" "$_rp"; _bad=1
            elif [[ "${_rp##*/}" != "$_w.json" ]]; then printf "%s: records: %s's rules %s are not named %s.json\n" "$_rel" "$_w" "$_rp" "$_w"; _bad=1
            elif ! jq -e 'type == "object"' "${_m%/*}/$_rp" >/dev/null 2>&1; then printf "%s: records: %s's rules %s are not JSON\n" "$_rel" "$_w" "$_rp"; _bad=1
            fi
        done
        for _w in $_cr $_an $_se; do
            [[ -n "${_kfs[$_w]:-}" ]] && continue
            printf '%s: records: %s is not a kind: config/records has no rules for it, and no stage file names any\n' "$_rel" "$_w"; _bad=1
        done
        # A finding is never answered or seen by kind (ADR-077 amended, #2737):
        # it reaches the stages it is meant for, and its raiser.
        for _w in $_an $_se; do
            [[ -n "${_kfs[$_w]:-}" && "$(jq -r '.fields.about.holds // ""' "${_kfs[$_w]}" 2>/dev/null)" == id ]] || continue
            printf '%s: records: lists %s, whose records are about another record: they reach the stages they are meant for, never by kind\n' "$_rel" "$_w"; _bad=1
        done
        if [[ -n "$_cr" ]]; then
            [[ "$_pre" == 1 ]] || { printf '%s: creates records but has no id_prefix\n' "$_rel"; _bad=1; }
            [[ "$_rout" == 1 && -n "$_oprim" && "$_oprim" == "$_otype" ]] \
                || { printf '%s: creates records but its primary output is not of type stage-output.json@1\n' "$_rel"; _bad=1; }
        fi
        [[ "$_stop" == true && -z "$_cr" ]] && { printf '%s: records: stops_run is for a stage that creates records\n' "$_rel"; _bad=1; }
        # #2677 step 5: each kind it creates described, every word of it given
        # a meaning; each type of a kind it creates, described, with when to
        # raise a finding about it and fields of its kind.
        for _w in $_cr; do
            _kf="${_kfs[$_w]:-}"; [[ -n "$_kf" ]] || continue
            # A kind its rules file describes is described there once (#2860).
            if [[ -n "${_ownd[$_w]:-}" ]]; then
                [[ -z "${_dv[kind.$_w.description]:-}" ]] || { printf '%s: records: %s is described by its rules file, never by a stage\n' "$_rel" "$_w"; _bad=1; }
                continue
            fi
            [[ -n "${_dv[kind.$_w.description]:-}" ]] || { printf '%s: records: %s has no description\n' "$_rel" "$_w"; _bad=1; }
            _words="$(jq -r '[.states[], .answers[]] | unique | join(" ")' "$_kf" 2>/dev/null)"
            for _t in $_words; do
                [[ -n "${_dv[kind.$_w.word.$_t]:-}" ]] || { printf '%s: records: %s: the word %s has no meaning\n' "$_rel" "$_w" "$_t"; _bad=1; }
            done
        done
        for _k in "${!_dv[@]}"; do
            if [[ "$_k" =~ ^kind\.([a-z-]+)\.word\.([a-z-]+)$ ]]; then
                _w="${BASH_REMATCH[1]}"; _t="${BASH_REMATCH[2]}"; _kf="${_kfs[$_w]:-}"
                [[ " $_cr " == *" $_w "* && -n "$_kf" ]] || { printf '%s: records: words for %s, which it does not create\n' "$_rel" "$_w"; _bad=1; continue; }
                [[ -z "${_ownd[$_w]:-}" ]] || { printf '%s: records: words for %s, which its rules file gives\n' "$_rel" "$_w"; _bad=1; continue; }
                jq -e --arg t "$_t" '[.states[], .answers[]] | index($t)' "$_kf" >/dev/null 2>&1 \
                    || { printf '%s: records: %s: %s is not a word of the kind\n' "$_rel" "$_w" "$_t"; _bad=1; }
            elif [[ "$_k" =~ ^type\.([a-z-]+)\.([a-z0-9-]+)\.description$ ]]; then
                _w="${BASH_REMATCH[1]}"; _t="${BASH_REMATCH[2]}"; _kf="${_kfs[$_w]:-}"
                [[ "$_t" == handed ]] && grep -qE '^ {6}handed:' "$_m" && { printf '%s: records: type handed is the engine'"'"'s: a stage file never declares it\n' "$_rel"; _bad=1; continue; }
                [[ " $_cr " == *" $_w "* && -n "$_kf" ]] || { printf '%s: records: type %s is of %s, which it does not create\n' "$_rel" "$_t" "$_w"; _bad=1; continue; }
                [[ -n "${_dv[type.$_w.$_t.raise_when]:-}" ]] || { printf '%s: records: type %s has no raise_when\n' "$_rel" "$_t"; _bad=1; }
                [[ -n "${_dv[type.$_w.$_t.fields]+x}" ]] || { printf '%s: records: type %s has no fields\n' "$_rel" "$_t"; _bad=1; }
                _fields="$(jq -r '.fields | keys | join(" ")' "$_kf" 2>/dev/null)"
                read -r -a _fs <<< "${_dv[type.$_w.$_t.fields]:-}"
                for _f in ${_fs[@]+"${_fs[@]}"}; do
                    _f="${_f%\?}"; _f="${_f%!}"   # field? is optional (audit F16/D11); field! required of new records
                    [[ " $_fields " == *" $_f "* ]] || { printf '%s: records: type %s: %s is not a field of %s\n' "$_rel" "$_t" "$_f" "$_w"; _bad=1; }
                done
                # A type that carries a quote lists the places it may name (ADR-077 §9).
                if [[ " ${_dv[type.$_w.$_t.fields]:-} " =~ \ quote[?!]?\  && -z "${_dv[type.$_w.$_t.quotes]:-}" ]]; then
                    zb_quote_places_load; printf '%s: records: type %s carries a quote and lists no place it may name: quotes: [place, …], of %s\n' "$_rel" "$_t" "${_ZB_QP_ALL// /, }"; _bad=1
                fi
                # The calls that write it are calls the stage makes (ADR-067 §5).
                if [[ -n "${_dv[type.$_w.$_t.calls]:-}" ]]; then
                    declare -F manifest_calls_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../core/plugin-registry/manifest-calls.sh"
                    _calls="main"; manifest_calls_v _cl "$_m"
                    while IFS=' ' read -r _f _; do [[ -n "$_f" && "$_f" != main ]] && _calls+=", $_f"; done <<< "$_cl"
                    for _f in ${_dv[type.$_w.$_t.calls]}; do
                        [[ ", $_calls, " == *", $_f, "* ]] || { printf '%s: records: type %s: %s is no call of the stage; its calls are %s\n' "$_rel" "$_t" "$_f" "$_calls"; _bad=1; }
                    done
                fi
                for _f in ${_dv[type.$_w.$_t.quotes]:-}; do
                    zb_quote_place_problem_v _qp "$_f"; [[ -z "$_qp" ]] || { printf '%s: records: type %s: %s\n' "$_rel" "$_t" "$_qp"; _bad=1; }
                done
            elif [[ "$_k" =~ ^type\.[a-z-]+\.([a-z0-9-]+)\.check_quotes\.([a-z0-9-]+)$ ]]; then
                _t="${BASH_REMATCH[1]}"; _w="${BASH_REMATCH[2]}"
                for _f in ${_dv[$_k]}; do
                    zb_quote_place_problem_v _qp "$_f"; [[ -z "$_qp" ]] || { printf '%s: records: type %s: check %s: %s\n' "$_rel" "$_t" "$_w" "$_qp"; _bad=1; }
                done
            elif [[ "$_k" =~ ^type\.([a-z-]+)\.([a-z0-9-]+)\.(raise_when|fields)$ && -z "${_dv[type.${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.description]:-}" ]]; then
                printf '%s: records: type %s has no description\n' "$_rel" "${BASH_REMATCH[2]}"; _bad=1
            fi
        done
        for _f in ${_dv[answer_quotes]:-}; do
            zb_quote_place_problem_v _qp "$_f"; [[ -z "$_qp" ]] || { printf '%s: records: answer_quotes: %s\n' "$_rel" "$_qp"; _bad=1; }
        done
    done
    return "$_bad"
}

# zb_manifest_records_decl_v <assoc-var> <manifest> — what the stage declares
# about the kinds and types it creates (#2677 step 5), read in bash with no
# process: kind.<k>.description, kind.<k>.word.<w> (each word's meaning),
# kind.<k>.words (the words, in the manifest's order),
# type.<k>.<t>.description, type.<k>.<t>.raise_when and type.<k>.<t>.fields
# (space-separated). Its `records:` block:
#
#   kinds:
#     <kind>:
#       description: "…"
#       words:
#         <word>: "…"
#   types:
#     <kind>:
#       <type>:
#         description: "…"
#         raise_when: "…"
#         fields: [field, field]
#         quotes: [place, place]
#         calls: [call, call]   # the calls that write it; [] only its code; none, every call
#         check_quotes:
#           <check>: [place, place]
zb_manifest_records_decl_v() {
    local -n _zmd="$1"; local _l _in=0 _sec="" _k="" _t="" _sub="" _key _v _hf=""; local -a _zmd_f=()
    local _zmd_p="$2"; [[ "$_zmd_p" == /* ]] || _zmd_p="$PWD/$_zmd_p"
    _zb_decl_memo_take "$1" "$_zmd_p" && return 0
    [[ -r "$2" ]] || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "records:"* ]]; then _in=1; continue; fi
        [[ "$_in" == 1 ]] || continue
        [[ -z "$_l" || "$_l" =~ ^[[:space:]]*# ]] && continue
        [[ "$_l" =~ ^[[:space:]] ]] || break
        if [[ "$_l" =~ ^\ {2}([a-z_]+):[[:space:]]*$ ]]; then _sec="${BASH_REMATCH[1]}"; _k=""; _t=""; _sub=""; continue; fi
        if [[ "$_l" =~ ^\ {2}answer_quotes:[[:space:]]*\[([^]]*)\] ]]; then _v="${BASH_REMATCH[1]//,/ }"; read -r -a _zmd_f <<< "$_v"; _zmd[answer_quotes]="${_zmd_f[*]}"; _sec=""; continue; fi
        [[ "$_l" =~ ^\ {2}[a-z_]+: ]] && { _sec=""; continue; }
        [[ "$_sec" == kinds || "$_sec" == types ]] || continue
        if [[ "$_l" =~ ^\ {4}([a-z-]+):[[:space:]]*$ ]]; then _k="${BASH_REMATCH[1]}"; _t=""; _sub=""; continue; fi
        if [[ "$_l" =~ ^\ {6}([a-z0-9_-]+):[[:space:]]*(.*)$ ]]; then
            _key="${BASH_REMATCH[1]}"; _v="${BASH_REMATCH[2]}"
            if [[ "$_sec" == kinds ]]; then
                _sub=""
                [[ "$_key" == words && -z "$_v" ]] && { _sub=words; continue; }
                _v="${_v#\"}"; _v="${_v%\"}"; _zmd[kind.$_k.$_key]="$_v"
            else
                _t="$_key"; _sub=""; [[ "$_k" == finding ]] && _hf=1
            fi
            continue
        fi
        # A check of the type may narrow its places: check_quotes: <check>: [place, …].
        if [[ "$_sec" == types && "$_sub" == check_quotes && "$_l" =~ ^\ {10}([a-z0-9-]+):[[:space:]]*\[([^]]*)\] ]]; then
            _v="${BASH_REMATCH[2]//,/ }"; read -r -a _zmd_f <<< "$_v"; _zmd[type.$_k.$_t.check_quotes.${BASH_REMATCH[1]}]="${_zmd_f[*]}"; continue
        fi
        if [[ "$_l" =~ ^\ {8}([a-z0-9_-]+):[[:space:]]*(.*)$ ]]; then
            _key="${BASH_REMATCH[1]}"; _v="${BASH_REMATCH[2]}"
            [[ "$_sec" == types ]] && { _sub=""; [[ "$_key" == check_quotes && -z "$_v" ]] && { _sub=check_quotes; continue; }; }
            if [[ "$_sec" == kinds && "$_sub" == words ]]; then
                _v="${_v#\"}"; _v="${_v%\"}"; _zmd[kind.$_k.word.$_key]="$_v"; _zmd[kind.$_k.words]+="${_zmd[kind.$_k.words]:+ }$_key"
            elif [[ "$_sec" == types && -n "$_t" ]]; then
                if [[ "$_key" == fields || "$_key" == quotes || "$_key" == calls ]]; then _v="${_v#[}"; _v="${_v%]}"; _v="${_v//,/ }"; read -r -a _zmd_f <<< "$_v"; _v="${_zmd_f[*]}"
                else _v="${_v#\"}"; _v="${_v%\"}"; fi
                _zmd[type.$_k.$_t.$_key]="$_v"
            fi
        fi
    done < "$2"
    # Every stage that raises findings raises a problem with a record it was
    # shown in one form, given here, not by its file (ADR-067 §5; rec_handed_bad).
    if [[ -n "$_hf" ]]; then
        _zmd[type.finding.handed.description]="a record you were shown that is wrong for what you make of it, and the kind that must change for it"
        _zmd[type.finding.handed.raise_when]="never" _zmd[type.finding.handed.fields]="about fix" _zmd[type.finding.handed.calls]="main"
    fi
    _zb_decl_memo_keep "$1" "$_zmd_p"
    return 0
}

# The declarations as read, kept in a file for the shells after this one (each
# model call runs in a fresh one; ADR-065 §5): named by a checksum of the stage
# file's path, the engine root and the run (an install keeps each file's time),
# its first line that key and the length of the rest (a memo cut short is never
# taken), taken while it is newer than the stage file and this file's code.
# Read and written by the shell, with no process. Data only.
_zb_decl_memo_v() {   # <var> <stage file> — the memo's file; rc 1 when there is no memo folder
    local -n _zdm="$1"; local _zdm_d="${ZBUILD_DISCOVERY_MEMO_DIR:-${ZBUILD_STATE_DIR:+$ZBUILD_STATE_DIR/runtime/discovery-memo}}" _zdm_n
    [[ -n "$_zdm_d" ]] || return 1
    declare -F zb_digest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/digest.sh"
    zb_digest_v _zdm_n "decl"$'\034'"$2"$'\034'"${BASH_SOURCE[0]%/*}"$'\034'"${ZBUILD_RUN_ID:-}"   # <stage file> is absolute here
    _zdm="$_zdm_d/decl-$_zdm_n"
}
_zb_decl_memo_take() {   # <array> <stage file>
    local -n _zdt="$1"; local LC_ALL=C _zdt_f _zdt_b _zdt_r _zdt_k _zdt_v
    _zb_decl_memo_v _zdt_f "$2" && [[ -s "$_zdt_f" && -f "$2" && "$_zdt_f" -nt "$2" && "$_zdt_f" -nt "${BASH_SOURCE[0]}" ]] || return 1
    IFS= read -r -d '' _zdt_b < "$_zdt_f" || true
    _zdt_r="${_zdt_b#*$'\n'}"
    [[ "${_zdt_b%%$'\n'*}" == "decl"$'\034'"$2"$'\034'"${BASH_SOURCE[0]%/*}"$'\034'"${ZBUILD_RUN_ID:-}"$'\034'"${#_zdt_r}" && "$_zdt_b" == *$'\n'* ]] || return 1
    while IFS=$'\x1f' read -r _zdt_k _zdt_v; do [[ -n "$_zdt_k" ]] && _zdt["$_zdt_k"]="$_zdt_v"; done <<< "${_zdt_b#*$'\n'}"
    return 0
}
_zb_decl_memo_keep() {   # <array> <stage file> — a value holding a newline or the separator is never kept
    local -n _zdk="$1"; local LC_ALL=C _zdk_f _zdk_o="" _zdk_k
    _zb_decl_memo_v _zdk_f "$2" || return 0
    for _zdk_k in "${!_zdk[@]}"; do
        [[ "$_zdk_k${_zdk[$_zdk_k]}" != *[$'\n\x1f']* ]] || return 0
        _zdk_o+="$_zdk_k"$'\x1f'"${_zdk[$_zdk_k]}"$'\n'
    done
    [[ -d "${_zdk_f%/*}" ]] || mkdir -p "${_zdk_f%/*}" 2>/dev/null || return 0
    { printf '%s\n%s' "decl"$'\034'"$2"$'\034'"${BASH_SOURCE[0]%/*}"$'\034'"${ZBUILD_RUN_ID:-}"$'\034'"${#_zdk_o}" "$_zdk_o" > "$_zdk_f"; } 2>/dev/null
    return 0
}

# zb_manifest_records_outputs_v <var> <manifest> — the ids of the outputs whose
# type is stage-output.json@1 (a stage's one output file, its records after its
# verdict; #2754), space-separated; no process.
zb_manifest_records_outputs_v() {
    local -n _zmo="$1"; local _l _id="" _in=0
    _zmo=""
    [[ -r "$2" ]] || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "outputs:"* ]]; then _in=1; continue; fi
        [[ "$_in" == 1 ]] || continue
        [[ -z "$_l" || "$_l" =~ ^[[:space:]] ]] || { _in=0; continue; }
        [[ "$_l" =~ ^[[:space:]]+-[[:space:]]+id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _id="${BASH_REMATCH[1]}"; continue; }
        [[ -n "$_id" && "$_l" =~ ^[[:space:]]+type:[[:space:]]*stage-output\.json@1[[:space:]]*$ ]] && _zmo+="${_zmo:+ }$_id"
    done < "$2"
    return 0
}

# _zb_output_verdict_only_text <text> — rc 0 when a stage's one output file's
# text is its verdict alone, as its writer makes it (#2754): one line, opening
# with the writer's version and outcome, its last byte `}`, no key of a records
# part in any spacing, and no escape (\u) that could spell one. A quote inside a
# string is escaped, so the text is a key's. Anything else, cut short or damaged
# included, is a records file its reader judges. No process.
_zb_output_verdict_only_text() {
    local _t="${1%"${1##*[![:space:]]}"}"
    [[ "$_t" == '{"output":1,"outcome":"'*'}' && "$_t" != *$'\n'* && "$_t" != *'\u'* \
        && "$_t" != *'"by"'* && "$_t" != *'"records"'* && "$_t" != *'"next"'* && "$_t" != *'"answers"'* ]]
}

# _inputs_verdict_only <file> — the same, read from the file.
_inputs_verdict_only() {
    local _ivo=""; IFS= read -r -d '' _ivo < "$1" || true
    _zb_output_verdict_only_text "$_ivo"
}

# zb_output_records_part_v <var> <text> — a stage's one output file's records
# part, from `"by":"<stage>","next":{` on; "" when it holds its verdict alone
# (#2754). Found a piece at a time: one pattern over the whole text costs the
# square of the verdict's size, which a test log makes tens of kilobytes.
zb_output_records_part_v() {
    local -n _orp="$1"; local _ot="$2" _ok=',"by":"' _oo=0 _oc
    _orp=""
    while (( _oo < ${#_ot} )); do
        _oc="${_ot:_oo:4103}"
        if [[ "$_oc" != *"$_ok"* ]]; then (( _oo += 4096 )); continue; fi
        _oc="${_oc%%"$_ok"*}"; _oo=$(( _oo + ${#_oc} + 1 ))
        if [[ "${_ot:_oo:140}" =~ ^\"by\":\"[a-z][a-z0-9_-]*\",\"next\":\{ ]]; then
            _orp="${_ot:_oo}"; return 0
        fi
        (( _oo += 1 ))
    done
    return 0
}
