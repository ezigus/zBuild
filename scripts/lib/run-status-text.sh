#!/usr/bin/env bash
# scripts/lib/run-status-text.sh — what a row of the run-status comment says
# (#2131, ADR-064 §4): a stage's findings and its summary's first line, as
# text. Sourced by run-status-render.sh; split from it (#2480) to keep each
# under 500 lines. Pure: reads files, writes nothing.

[[ -n "${_ZBUILD_RUN_STATUS_TEXT_LOADED:-}" ]] && return 0 2>/dev/null
_ZBUILD_RUN_STATUS_TEXT_LOADED=1

# rsc_row_findings_v <var> <state_dir> <stage> [result_path] — what a try that
# did not pass found (ADR-064 §4, #2476, #2480): "what failed: <the finding>",
# or the requirements and SPECs several are about ("what failed: `LOOP-1`,
# `GUAR-2`"), else "what failed: <n> findings", and what more there is folded
# under it; empty
# when its result holds none. The
# result is the stage's primary output (a map member's is named on its event),
# else `artifacts/<stage>-result.json`. A finding is its text, as
# stage_findings_json writes it, or a lens's severity, message and file.
# #2627 (ADR-064 §4): a stage with more than one result (the test stage: the
# suite's and the acceptance check's) shows every finding its try wrote —
# each of its other JSON outputs that this run of the stage wrote
# (stage_result_is_current) and that did not pass, as open_items_json reads a
# check's result. A finding's routed copies (outputs by topic) carry no outcome
# and are not read, so each is listed once; a result that does not parse is
# left out and the rest are read.
rsc_row_findings_v() {
    local _rfv_p="${4:-}" _rfv_m="" _rfv_raw="" _rfv_l _rfv_x _rfv_c _rfv_rec="" _rfv_n=0
    local -a _rfv_fs=() _rfv_out=()
    printf -v "$1" '%s' ""
    # #2677 R6: a stage that keeps records shows its open ones, drawn from the
    # saved copy (an id only once saved). A map member's row reads its result.
    if [[ -z "${4:-}" ]] && declare -F rsc_records_v >/dev/null 2>&1; then
        rsc_records_v _rfv_rec "$2" "$3" markdown
        if [[ -n "$_rfv_rec" ]]; then
            while IFS= read -r _rfv_l; do [[ "$_rfv_l" == "- **"* ]] && _rfv_n=$((_rfv_n + 1)); done <<< "$_rfv_rec"
            if (( _rfv_n == 1 )); then _rfv_l="${_rfv_rec%%$'\n'*}"; _rfv_l="what failed: ${_rfv_l#- }"
            else _rfv_l="what failed: $_rfv_n findings"; fi
            printf -v "$1" '%s\n<details><summary>what failed</summary>\n\n%s\n\n</details>' "$_rfv_l" "$_rfv_rec"
            return 0
        fi
    fi
    if [[ -z "$_rfv_p" ]] && declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
            && declare -F _verdict_primary_output_path_v >/dev/null 2>&1; then
        _inputs_stage_manifest_v _rfv_m "$3" "${ZBUILD_PLUGINS_ROOT:-$_RSC_ROOT/plugins}" 2>/dev/null || true
        [[ -n "$_rfv_m" && -f "$_rfv_m" ]] && _verdict_primary_output_path_v _rfv_raw "$_rfv_m"
        [[ -n "$_rfv_raw" ]] && _rfv_p="$(_inputs_output_paths "$3" "$_rfv_raw" "$2" 2>/dev/null || true)"
    fi
    [[ -n "$_rfv_p" && -s "$_rfv_p" ]] || _rfv_p="$2/artifacts/${3}-result.json"
    [[ -s "$_rfv_p" ]] && _rfv_fs=("$_rfv_p")
    # A map member's row reads its own result only; another stage's, each of
    # its results.
    if [[ -z "${4:-}" && -n "$_rfv_m" ]] && declare -F _verdict_resolve_path_v >/dev/null 2>&1; then
        _rsc_stage_json_outputs_v _rfv_out "$_rfv_m"
        for _rfv_x in ${_rfv_out[@]+"${_rfv_out[@]}"}; do
            _verdict_resolve_path_v _rfv_x "$_rfv_x" "$2"
            [[ "$_rfv_x" != "$_rfv_p" && "$_rfv_x" != *'${'* && -s "$_rfv_x" ]] || continue
            declare -F stage_result_is_current >/dev/null 2>&1 \
                && ! stage_result_is_current "$2" "$3" "$_rfv_x" && continue
            _rfv_fs+=("$_rfv_x")
        done
    fi
    [[ ${#_rfv_fs[@]} -gt 0 ]] || return 0
    # Read by the shell: the comment renders on every tick (ADR-065 §5).
    local _rfv_one=""; _rfv_c=""
    for _rfv_x in "${_rfv_fs[@]}"; do IFS= read -r -d '' _rfv_one < "$_rfv_x" || true; _rfv_c+="$_rfv_one"; done
    [[ "$_rfv_c" == *'"findings"'* ]] || return 0
    # #2480: one finding heads the row, the rest of its lines folded; several
    # are named by the id each is about, or counted (by severity when they
    # carry one), and each is listed once.
    local _rfv_jq="$_RSC_JQ_ESC${_OPEN_ITEMS_JQ_PASSED:-def passed: false;}"'[ inputs as $r | input_filename as $fn | $r
            | select(type == "object" and ($fn == $prim or (passed | not)))
            | ((.data.findings // .findings // [])[]? | select(type == "object")
            | {sev: (if (.severity | type) == "string" then (.severity | ascii_downcase) else null end),
               t: (if (.text | type) == "string" then .text
                   elif (.message | type) == "string" then
                       (if (.severity | type) == "string" then "\(.severity): " else "" end) + .message
                       + (if (.file // "unknown") != "unknown" then " (\(.file)\(if .line then ":\(.line)" else "" end))" else "" end)
                   else null end)}
            | select(.t != null) | .t |= (gsub("\r"; "") | gsub("\n+$"; "") | esc) | select(.t | test("[^[:space:]]"))) ] as $f
        | if ($f | length) == 0 then ""
          elif ($f | length) == 1 then
            ($f[0].t | split("\n")) as $ls
            | "what failed: " + ($ls[0] | gsub("\\|"; "\\|"))
              + (if ($ls | length) > 1 then
                  "\n<details><summary>what failed</summary>\n\n- " + ($ls[1:] | join("\n  ")) + "\n\n</details>"
                else "" end)
          else
            ([$f[] | .sev | select(. != null)]) as $sv
            | (["critical", "high", "medium", "low"]
               | map(. as $k | ([$sv[] | select(. == $k)] | length) as $c | select($c > 0) | "\($c) \($k)")) as $cnt
            # The requirement or SPEC each is about: the first id on its first
            # line. Named when every finding has one and none has a severity.
            | [$f[] | .t | split("\n")[0]
               | [match("(?<![A-Za-z0-9-])[A-Z][A-Z0-9]{2,5}-[0-9]+(?![0-9])"; "g").string][0]] as $ids
            | (if ($sv | length) == 0 and all($ids[]; . != null)
               then "what failed: " + ($ids | reduce .[] as $i ([]; if index([$i]) then . else . + [$i] end)
                                           | map("`" + . + "`") | join(", "))
               else "what failed: \($f | length) findings" + (if ($cnt | length) > 0 then ": " + ($cnt | join(", ")) else "" end) end)
              + "\n<details><summary>what failed</summary>\n\n"
              + ([$f[] | "- " + (.t | gsub("\n"; "\n  "))] | join("\n")) + "\n\n</details>"
          end'
    # A result that does not parse (one being written, cut short) is left out;
    # the rest are still read. Only then is each file read on its own.
    if ! _rfv_l="$(jq -rn --arg prim "$_rfv_p" "$_rfv_jq" "${_rfv_fs[@]}" 2>/dev/null)"; then
        local -a _rfv_ok=()
        for _rfv_x in "${_rfv_fs[@]}"; do jq -e . "$_rfv_x" >/dev/null 2>&1 && _rfv_ok+=("$_rfv_x"); done
        _rfv_l=""
        [[ ${#_rfv_ok[@]} -gt 0 ]] && { _rfv_l="$(jq -rn --arg prim "$_rfv_p" "$_rfv_jq" "${_rfv_ok[@]}" 2>/dev/null)" || _rfv_l=""; }
    fi
    [[ -n "$_rfv_l" ]] || return 0
    _rsc_code_labels_v _rfv_l "$_rfv_l"
    printf -v "$1" '%s' "$_rfv_l"
}

# _rsc_stage_json_outputs_v <array> <manifest> — the raw path of each JSON
# output the manifest declares, read by the shell.
_rsc_stage_json_outputs_v() {
    local -n _rsjo="$1"; local _rsj_l _rsj_in=0 _rsj_p
    _rsjo=()
    [[ -r "$2" ]] || return 0
    while IFS= read -r _rsj_l || [[ -n "$_rsj_l" ]]; do
        if [[ "$_rsj_l" =~ ^outputs:[[:space:]]*$ ]]; then _rsj_in=1; continue; fi
        (( _rsj_in )) || continue
        [[ "$_rsj_l" =~ ^[A-Za-z_] ]] && break
        [[ "$_rsj_l" =~ ^[[:space:]]+path:[[:space:]]*([^[:space:]#]+) ]] || continue
        _rsj_p="${BASH_REMATCH[1]}"; _rsj_p="${_rsj_p//\"/}"; _rsj_p="${_rsj_p//\'/}"
        [[ "$_rsj_p" == *.json ]] && _rsjo+=("$_rsj_p")
    done < "$2"
    return 0
}

# _rsc_first_line_v <var> <summary_file> — the first line with a non-blank
# character that is not a heading, `- ` stripped, `|` escaped, whole; the rest
# folded under it.
_rsc_first_line_v() {
    local _rsv_p="$2" _rsv_l=""
    printf -v "$1" '%s' ""
    [[ -s "$_rsv_p" ]] || return 0
    # The first line with a non-blank character that is not a heading, read by
    # the shell (it was an awk: `NF && $0 !~ /^#/`).
    local _rsv_found=0 _rsv_rest="" _rsv_x
    while IFS= read -r _rsv_x || [[ -n "$_rsv_x" ]]; do
        if (( _rsv_found )); then
            _rsv_rest+="${_rsv_x}"$'\n'
        elif [[ "$_rsv_x" =~ [^[:space:]] && "$_rsv_x" != \#* ]]; then
            _rsv_found=1; _rsv_l="$_rsv_x"
        fi
    done < "$_rsv_p"
    (( _rsv_found )) || return 0
    _rsv_l="${_rsv_l#- }"
    _rsc_text_v _rsv_l "$_rsv_l"
    _rsv_l="${_rsv_l//|/\\|}"
    # The rest, without its leading and trailing blank lines.
    while [[ "$_rsv_rest" == $'\n'* ]]; do _rsv_rest="${_rsv_rest#$'\n'}"; done
    while [[ "$_rsv_rest" == *$'\n' ]]; do _rsv_rest="${_rsv_rest%$'\n'}"; done
    _rsc_text_v _rsv_rest "$_rsv_rest"
    [[ "$_rsv_rest" =~ [^[:space:]] ]] \
        && _rsv_l+=$'\n'"<details><summary>the rest of what it reported</summary>"$'\n\n'"${_rsv_rest}"$'\n\n'"</details>"
    _rsc_code_labels_v _rsv_l "$_rsv_l"
    printf -v "$1" '%s' "$_rsv_l"
}

# _rsc_text_v <var> <text> — what a stage wrote, as text (#2480, ADR-064 §4):
# `<` and `>` outside a code span become &lt; and &gt;, so GitHub never takes
# `<s>` for a tag; inside one they stay. Read by the shell, appended piece by
# piece: a pattern replacement's `&` means the match in bash 5.2.
_rsc_text_v() {
    local -n _rtv="$1"; local _rt_in="$2" _rt_out="" _rt_seg _rt_code=0
    while [[ "$_rt_in" == *'`'* ]]; do
        _rt_seg="${_rt_in%%\`*}"; _rt_in="${_rt_in#*\`}"
        if (( _rt_code )); then _rt_out+="$_rt_seg"; else _rsc_text_plain "$_rt_seg"; fi
        _rt_out+='`'; _rt_code=$(( 1 - _rt_code ))
    done
    # A backtick with no partner opens no span (review on #2481): what follows
    # it is text.
    _rsc_text_plain "$_rt_in"
    _rtv="$_rt_out"
}
# _rsc_text_plain <text> — <text> outside a code span, escaped, appended to
# _rt_out, the local of its caller _rsc_text_v (bash's dynamic scope).
_rsc_text_plain() {
    local _rtp="$1"
    while [[ "$_rtp" == *[\<\>]* ]]; do
        _rt_out+="${_rtp%%[\<\>]*}"; _rtp="${_rtp#"${_rtp%%[\<\>]*}"}"
        if [[ "$_rtp" == \<* ]]; then _rt_out+='&lt;'; else _rt_out+='&gt;'; fi
        _rtp="${_rtp:1}"
    done
    _rt_out+="$_rtp"
}

# _rsc_code_labels_v <var> <text> — each requirement label, `[#1805/FSTG-1]`
# (#2462: any SPEC id, descriptive or the old SPEC-3; #2482: with its prefix),
# shown as code (#2460): GitHub links `#1805` and shows the issue's title in its
# place. One already between backticks is left as it is. Read by the shell.
_rsc_code_labels_v() {
    local -n _rcl="$1"; local _in="$2" _out="" _pre _lbl
    local _re='\[#[0-9]+/[A-Z][A-Z0-9]{2,5}-[0-9]+\]'
    while [[ "$_in" =~ $_re ]]; do
        _lbl="${BASH_REMATCH[0]}"; _pre="${_in%%"$_lbl"*}"
        if [[ "$_pre" == *'`' ]]; then _out+="$_pre$_lbl"; else _out+="$_pre\`$_lbl\`"; fi
        _in="${_in#*"$_lbl"}"
    done
    _rcl="$_out$_in"
}
