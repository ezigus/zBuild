#!/usr/bin/env bash
# tests/lib/stage-fixtures.sh — stage files for a test's own plugins (ADR-054).
#
# The engine reads what a stage is from its stage file, <stages root>/<stage>.yaml
# with `runs: <plugin>`, never from a plugin manifest. A test that makes its own
# plugins makes their stage files too: zb_test_stages writes one for each,
# beside the repository's own, in the test's stages root, and exports
# ZBUILD_STAGES_ROOT.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_TEST_STAGE_FIXTURES_LOADED:-}" ]] && return 0
_ZB_TEST_STAGE_FIXTURES_LOADED=1
_ZB_TSF_REPO="${BASH_SOURCE[0]%/*}/../.."
[[ "$_ZB_TSF_REPO" == /* ]] || _ZB_TSF_REPO="$PWD/$_ZB_TSF_REPO"

# _zb_test_stage_write <manifest> <stage> <plugin-id> <stages-root> — the stage
# file: the manifest's keys under the stage's own id, and `runs:` its plugin.
_zb_test_stage_write() {
    local _out="$4/$2.yaml" _l
    [[ -L "$_out" ]] && unlink "$_out"
    {
        printf 'id: %s\nruns: %s\n' "$2" "$3"
        # Only the stage's keys (ADR-054 §1): a code key (ADR-054 §2) copied
        # here would let the engine read the code from the stage file unseen.
        local _skip=0
        _ZB_TSF_PX=0
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ "$_l" == id_prefix:* ]] && _ZB_TSF_PX=1
            if [[ "$_l" =~ ^[A-Za-z_] ]]; then
                _skip=0
                [[ "$_l" =~ ^(id|runs|name|kind|version|hooks|requires|provides|capabilities|state|platform): ]] && _skip=1
            fi
            (( _skip )) || printf '%s\n' "$_l"
        done < "$1"
    } > "$_out"
    # Every stage declares its own prefix and the engine refuses a run without
    # one (ADR-054, always on since audit F25): a test's stage that declares
    # none gets one no other stage file here holds, the same for the same name.
    (( _ZB_TSF_PX )) || _zb_test_stage_prefix "$_out" "$2" "$4"
    _zb_test_stage_kinds "$_out" "$2"
}

# _zb_test_stage_kinds <stage file> <stage> — a test's stage standing for a
# shipped one keeps the kinds that stage defines (ADR-077 §2: each kind's rules
# are named by the stage file of the stage that makes it), the rules beside its
# stage file as shipped (zb_test_stages copies them); a rules line of its own
# stands.
_zb_test_stage_kinds() {
    local _ship="$_ZB_TSF_REPO/config/stages/$2.yaml" _k _add="" _l; local -A _sv=() _tv=()
    [[ -f "$_ship" ]] || return 0
    declare -F zb_manifest_records_decl_v >/dev/null 2>&1 || source "$_ZB_TSF_REPO/scripts/lib/manifest-records.sh"
    zb_manifest_records_decl_v _sv "$_ship" || return 0
    zb_manifest_records_decl_v _tv "$1" || true
    for _k in "${!_sv[@]}"; do
        [[ "$_k" =~ ^kind\.([a-z-]+)\.rules$ && -z "${_tv[$_k]:-}" ]] || continue
        _add+="    ${BASH_REMATCH[1]}:"$'\n'"      rules: ${_sv[$_k]}"$'\n'
    done
    [[ -n "$_add" ]] || return 0
    if grep -q '^records:' "$1"; then
        # Under its own kinds: when it has one, else a new one under records:.
        local _new="" _at="records:" _hd="  kinds:"$'\n'
        grep -q '^  kinds:' "$1" && { _at="  kinds:"; _hd=""; }
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            _new+="$_l"$'\n'
            [[ "$_l" == "$_at"* ]] && _new+="$_hd$_add"
        done < "$1"
        printf '%s' "$_new" > "$1"
    else
        printf 'records:\n  kinds:\n%s' "$_add" >> "$1"
    fi
}

# _zb_test_stage_prefix <file> <stage> <root> — add a free id prefix to <file>.
_zb_test_stage_prefix() {
    local _taken _i _h=0 _c _p _a=ABCDEFGHIJKLMNOPQRSTUVWXYZ
    _taken=" $(awk '/^id_prefix:/{printf "%s ", $2}' "$3"/*.yaml 2>/dev/null)"
    for (( _i = 0; _i < ${#2}; _i++ )); do printf -v _c '%d' "'${2:_i:1}"; _h=$(( (_h * 31 + _c) % 676 )); done
    for (( _i = 0; _i < 676; _i++ )); do
        _c=$(( (_h + _i) % 676 )); _p="${_a:_c / 26:1}${_a:_c % 26:1}"
        [[ "$_taken" == *" $_p "* ]] || { printf 'id_prefix: %s\n' "$_p" >> "$1"; return 0; }
    done
}

# _zb_test_is_stage_plugin <manifest> — rc 0 when the plugin can run a stage:
# kind agent or tool (none said: a test's stand-in). A backend is no stage.
_zb_test_is_stage_plugin() {
    local _k; _k="$(awk '/^kind:/{print $2; exit}' "$1")"; _k="${_k//[\"\']/}"
    [[ -z "$_k" || "$_k" == agent || "$_k" == tool ]]
}

# zb_test_stages_root — $TEST_TEMP_DIR/stages holding copies of the
# repository's stage files (copies: a test that writes one never reaches the
# repository's), exported as ZBUILD_STAGES_ROOT; one cp for all of them.
zb_test_stages_root() {
    local _sr="${TEST_TEMP_DIR:?}/stages"
    mkdir -p "$_sr"
    [[ -e "$_sr/.copied" ]] || { cp -R "$_ZB_TSF_REPO"/config/stages/. "$_sr/" 2>/dev/null; : > "$_sr/.copied"; }
    export ZBUILD_STAGES_ROOT="$_sr"
}

# zb_test_stages [plugins_root] — every plugin the test made under
# <plugins_root> (default $TEST_TEMP_DIR/plugins; a linked-in real plugin is
# left to its real stage file) is a stage of its own id, and a repository
# stage that runs a plugin the test stands in for takes the stand-in's outputs.
# No other name stands for a stage. Exports ZBUILD_STAGES_ROOT
# ($TEST_TEMP_DIR/stages).
zb_test_stages() {
    local _root="${1:-${ZBUILD_PLUGINS_ROOT:-${TEST_TEMP_DIR:?}/plugins}}" _sr="${TEST_TEMP_DIR:?}/stages" _m _d _id _f
    mkdir -p "$_sr"
    [[ -e "$_sr/.copied" ]] || { cp -R "$_ZB_TSF_REPO"/config/stages/. "$_sr/" 2>/dev/null; : > "$_sr/.copied"; }
    for _m in "$_root"/*/*/manifest.yaml; do
        [[ -f "$_m" ]] || continue
        _d="${_m%/manifest.yaml}"
        _id="$(awk '/^id:/{print $2; exit}' "$_m")"; _id="${_id//[\"\']/}"
        [[ -n "$_id" ]] || continue
        [[ "$_d" == "$_root"/persona/* ]] && continue   # a persona is no stage
        [[ -L "$_d" ]] && continue
        _zb_test_is_stage_plugin "$_m" || continue
        # A copy of a shipped plugin is that plugin: its stage file stands.
        cmp -s "$_m" "$_ZB_TSF_REPO/plugins/${_d#"$_root"/}/manifest.yaml" && continue
        _zb_test_stage_write "$_m" "$_id" "$_id" "$_sr"
    done
    # A stub plugin stands for every repository stage that runs it (the eight
    # lens-<lens> stages run review-lens): their files, as shipped, take the
    # stub's outputs, each under its own stage's name (its ids and files: the
    # stub writes <stage>-result.json), and keep their own id prefix: two
    # stages are two.
    local _sf _sr_runs _px _t
    for _sf in "$_sr"/*.yaml; do
        _sr_runs="$(awk '/^runs:/{print $2; exit}' "$_sf")"
        [[ -n "$_sr_runs" ]] || continue
        _m="$(compgen -G "$_root/*/$_sr_runs/manifest.yaml" || true)"; _m="${_m%%$'\n'*}"
        [[ -n "$_m" && ! -L "${_m%/manifest.yaml}" ]] || continue
        cmp -s "$_m" "$_ZB_TSF_REPO/plugins/${_m#"$_root"/}" && continue
        _f="${_sf##*/}"; _f="${_f%.yaml}"; [[ "$_f" == "$_sr_runs" ]] && continue
        cmp -s "$_sf" "$_ZB_TSF_REPO/config/stages/$_f.yaml" || continue   # a test's own stays
        _px="$(awk '/^id_prefix:/{print $2; exit}' "$_sf")"
        _zb_test_stage_write "$_m" "$_f" "$_sr_runs" "$_sr"
        _t="$(<"$_sf")"; _t="${_t//"\${artifact_dir}/$_sr_runs-"/"\${artifact_dir}/$_f-"}"; _t="${_t//"id: ${_sr_runs//-/_}_"/"id: ${_f//-/_}_"}"
        local _o="" _tl
        while IFS= read -r _tl; do
            [[ -n "$_px" && "$_tl" == id_prefix:* ]] && _tl="id_prefix: $_px"
            _o+="$_tl"$'\n'
        done <<< "$_t"
        printf '%s' "$_o" > "$_sf"
    done
    export ZBUILD_STAGES_ROOT="$_sr"
}

# zb_test_stage_of <manifest> [stage] — <manifest>'s plugin is also the stage
# <stage> (its id by default), its stage file made from the manifest, in the
# test's stages root. Exports ZBUILD_STAGES_ROOT.
zb_test_stage_of() {
    local _id; _id="$(awk '/^id:/{print $2; exit}' "$1")"; _id="${_id//[\"\']/}"
    [[ -n "$_id" ]] || return 0   # a manifest with no id is no stage
    zb_test_stages "${ZBUILD_PLUGINS_ROOT:-${TEST_TEMP_DIR:?}/plugins}"
    _zb_test_stage_write "$1" "${2:-$_id}" "$_id" "$ZBUILD_STAGES_ROOT"
}

# zb_test_summary_output <manifest>... — add the summary output every stage
# declares (ADR-067 §8) to each hand-written manifest; its outputs: list is last.
zb_test_summary_output() {
    local _m _id
    for _m in "$@"; do
        _id="$(awk '/^id:/{print $2; exit}' "$_m")"
        grep -q '^outputs:' "$_m" || printf 'outputs:\n' >> "$_m"
        # shellcheck disable=SC2016  # ${artifact_dir} is the manifest's
        printf '  - id: %s_summary\n    path: ${artifact_dir}/%s-summary.md\n    type: %s-summary.md@1\n    format: markdown\n    required: false\n    summary: true\n' "${_id//-/_}" "$_id" "$_id" >> "$_m"
    done
}

# zb_test_end_stages [plugins_root] — stand-ins for the plugins the
# always-run stages run (release, persist), so a test whose template extends
# simple can run: a stage that cannot run refuses the run (ADR-027 §2). Each
# writes what its shipped stage file declares, read at dispatch (ZBUILD_STAGE_FILE).
zb_test_end_stages() {
    local _root="${1:-${ZBUILD_PLUGINS_ROOT:-${TEST_TEMP_DIR:?}/plugins}}" _s _r _fn _srl
    _srl="$_ZB_TSF_REPO/scripts/lib/stage-result.sh"
    for _s in release persist; do
        _r="$(awk '/^runs:/{print $2; exit}' "$_ZB_TSF_REPO/config/stages/$_s.yaml")"; _fn="${_r//-/_}_standin_run"
        [[ -e "$_root/tool/$_r" && ! -L "$_root/tool/$_r" ]] && continue   # the test's own stands
        # Made outside the plugins root and linked in: a linked plugin is no
        # stage of the test's own, so the shipped stage file stands, prefix and all.
        local _d="${TEST_TEMP_DIR:?}/end-stages/$_r"; mkdir -p "$_d" "$_root/tool"
        printf 'id: %s\nname: %s stand-in\nkind: tool\nversion: 0.0.1\nhooks:\n  run: %s\n' "$_r" "$_r" "$_fn" > "$_d/manifest.yaml"
        ln -sfn "$_d" "$_root/tool/$_r"
        cat > "$_d/plugin.sh" <<P
$_fn() {
    local _art="\${ZBUILD_ARTIFACT_DIR:-\$(dirname "\$2")/artifacts}" _sd="\$(dirname "\$2")" _l _p
    mkdir -p "\$_art"; source "$_srl"
    while IFS= read -r _l; do
        [[ "\$_l" =~ path:[[:space:]]*\"?([^\"]+)\"? ]] || continue
        _p="\${BASH_REMATCH[1]//\\\${artifact_dir\}/\$_art}"; _p="\${_p//\\\${state_dir\}/\$_sd}"
        case "\$_p" in *-output.json) stage_result_write "\$_p" pass "stand-in \$1" ;; *) printf 'stand-in %s\\n' "\$1" > "\$_p" ;; esac
    done < "\${ZBUILD_STAGE_FILE:-/dev/null}"
    return 0
}
P
    done
    zb_test_stages "$_root"
}

# zb_test_dispatch <stage> <state_dir> <earlier-stage>… — the engine's dispatch
# of <stage>: the run's outputs in <state_dir>/artifacts as its inputs, by the
# engine's writer, then its blocks (zb_test_dispatch_blocks).
zb_test_dispatch() {
    declare -F zb_test_index_dir >/dev/null 2>&1 || source "$_ZB_TSF_REPO/tests/lib/record-fixtures.sh"
    zb_test_index_dir "${2%/}/artifacts" && zb_test_dispatch_blocks "$@"
}

# zb_test_dispatch_blocks <stage> <state_dir> <earlier-stage>… — the engine's
# blocks for <stage> as its dispatch writes them, over ZBUILD_STAGE_INPUTS: the
# run's template (simple, when none is loaded; a test's own stage is in none),
# the earlier stages marked complete by the engine's own writer, and
# ZBUILD_STAGE_BLOCKS pointed at them (ADR-067 §2). It runs in the test's
# shell, as dispatch runs in the stage's: a test that sets its own template
# values loads the template first.
zb_test_dispatch_blocks() {
    local _st="$1" _sd="$2" _s _b="" IFS=$' \t\n'; shift 2
    local _sf="${ZBUILD_STAGES_ROOT:-}/$_st.yaml"; [[ -f "$_sf" ]] || _sf="$_ZB_TSF_REPO/config/stages/$_st.yaml"
    declare -F _update_stage_status >/dev/null 2>&1 || source "$_ZB_TSF_REPO/core/pipeline/state_helpers.sh"
    declare -F stage_blocks_write_v >/dev/null 2>&1 || source "$_ZB_TSF_REPO/scripts/lib/stage-prompt.sh"
    if [[ -z "${_TPL_STAGES[0]+x}" && -f "$_ZB_TSF_REPO/config/stages/$_st.yaml" ]]; then
        declare -F load_template >/dev/null 2>&1 || source "$_ZB_TSF_REPO/core/pipeline/template.sh"
        load_template "$_ZB_TSF_REPO/config/templates/simple.yaml" >/dev/null 2>&1 || return 1
    fi
    [[ -s "$_sd/pipeline-state.json" ]] || printf '{}\n' > "$_sd/pipeline-state.json"
    for _s in "$@"; do _update_stage_status "$_sd/pipeline-state.json" "$_s" complete >/dev/null 2>&1 || return 1; done
    stage_blocks_write_v _b "$_st" "$_sd" "$_sf" "$_ZB_TSF_REPO/plugins" "${ZBUILD_STAGE_INPUTS:-}" "${ZBUILD_REPO_ROOT:-$_sd}" 2>/dev/null || return 1
    export ZBUILD_STAGE_BLOCKS="$_b"
}

# zb_test_marked_holds <prompt> <kind> [answer] — a check that finds nothing wrong:
# <answer> (holds) on each record of <kind> its Records marks answer this. A stand-in: it reads only the prompt.
zb_test_marked_holds() {
    awk -v k="### $2:" -v a="${3:-holds — it holds}" '/^### / { on = (index($0, k) == 1) } on && /^- [A-Z0-9]+-[0-9]+ \([^)]*answer this/ { print $2 ": " a "\n" }' <<< "$1"
}

# zb_test_seen_holds <prompt> [own prefix] — what a model that finds nothing
# against them answers: holds on each record its Records draws under a
# kind it answers holds on, none of its own. A stand-in: it reads only the prompt.
zb_test_seen_holds() {
    awk -v px="${2:-}" '/^### / { on = 0 } /^Answer each by its id: holds/ { on = 1; next }
        on && /^- [A-Z0-9]+-[0-9]+( \([^)]*\))?: / { id = $2; sub(/:$/, "", id); if (px == "" || index(id, px) != 1) print id ": holds — nothing found against it\n" }' <<< "${1:-}"
}

# zb_test_design_blocks <design records> <requirements> — design's blocks as
# its dispatch writes them: the requirements in its inputs, its own records in
# its artifacts folder (ADR-067 §2).
zb_test_design_blocks() {
    local _d="${1%/*}"
    zb_test_stage_index "$_d/ix.json" "intake_records=$2" || return 1
    ZBUILD_STAGE_INPUTS="$_d/ix.json" zb_test_dispatch_blocks design "$_d" hydrate intake || return 1
    export ZBUILD_ARTIFACT_DIR="$_d"
}
