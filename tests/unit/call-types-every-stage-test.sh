#!/usr/bin/env bash
# tests/unit/call-types-every-stage-test.sh — each call of each stage is shown
# the record types it may write, and the shared take refuses any other, both
# read from one list in the stage file (`calls:` on a type; ADR-067 §5).
#
# Why: intake's writing call was shown its check's finding types, and its own
# reader refused them, so a reply written as its prompt showed cost a try; each
# stage kept its own refusal of a type in the wrong call. One list now says
# which call writes each type: the prompt shows a call only those, and the one
# take every stage goes through refuses the rest, in one refusal.
#
# CT1 [change] for every stage file and every call it makes, a type of a kind
#     it creates that the call's prompt shows is taken by the shared take, and
#     one it does not show is refused, a type it never declares among them
# CT2 [change] the list says what each call writes: intake's writing call is
#     not shown, and may not write, a check's or the repository check's types,
#     nor one only its code writes; its check writes missing; its repository
#     check already-true; a lens never writes a note (its code makes one)
# CT3 [change] the refusal is the take's own, every stage the same: a reply
#     whose finding has a type its call does not write costs only that line,
#     asked about with the types the call does write
# CT4 [change] every call a stage file lists names its hold (holds:), and that
#     real hold, given a record of each type the call is shown, with and
#     without a quote, never judges the type itself: what it keeps keeps the
#     type the reply wrote (or one only the stage's code writes), and nothing
#     it refuses says the record is of another type
# CT5 [change] design, build and test-author raise a problem with a record they
#     were shown in one form: a finding of type handed, shown to their main
#     call, taken by its real hold when it is about a record and names a kind
#     the stage does not make, and refused when about nothing or naming one
#     it makes
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../scripts/lib/stage-previous-records.sh
source "$REPO_ROOT/scripts/lib/stage-previous-records.sh"
# shellcheck source=../../core/plugin-registry/manifest-calls.sh
source "$REPO_ROOT/core/plugin-registry/manifest-calls.sh"
print_test_header "each call is shown the types it writes, and the take refuses the rest (ADR-067 §5)"
setup_test_env "call-types-every-stage"
export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" ZBUILD_RUN_ID="cts" ZBUILD_STAGE_TRY=1

# The engine's blocks a prompt is composed from; Records holds the run's kinds
# text as the stage is shown it (_sp_kinds_own_v, as the dispatch draws it).
B="$TEST_TEMP_DIR/blocks"; mkdir -p "$B"; export ZBUILD_STAGE_BLOCKS="$B"
printf 'the repository\n' > "$B/from-repo.md"
for _r in rules rules-fresh rules-check; do printf 'the rules\n' > "$B/$_r.md"; done
STAGES=()
for _f in "$REPO_ROOT"/config/stages/*.yaml; do
    _c=""; zb_manifest_records_v _c "$_f" creates 2>/dev/null; [[ -n "$_c" ]] && STAGES+=("$(basename "$_f" .yaml)")
done
KT=""; zb_records_kinds_text_v KT "$REPO_ROOT/plugins" "${STAGES[@]}"

# _shown <stage> <call> — "<kind>.<type>" for each type of a kind the stage
# creates that its composed prompt shows the call, one a line.
_shown() {
    local _shm _sht="" _p _l _k="" _cr=""
    _inputs_stage_manifest_v _shm "$1" "$REPO_ROOT/plugins"
    zb_manifest_records_v _cr "$_shm" creates
    _sp_kinds_own_v _sht "$KT" "$_shm" ""
    printf '%s\n' "$_sht" > "$B/previous-work.md"; cp "$B/previous-work.md" "$B/previous-work-fresh.md"
    _p="$(ZBUILD_CURRENT_STAGE="$1" ZBUILD_ROUTE_CALL="$2" stage_prompt_compose_text --fresh "own" "judge" "limits")"
    while IFS= read -r _l; do
        if [[ "$_l" =~ ^-\ ([a-z-]+):\  ]]; then _k="${BASH_REMATCH[1]}"
        elif [[ "$_l" =~ ^\ \ -\ type\ ([a-z0-9-]+): && " $_cr " == *" $_k "* ]]; then printf '%s.%s\n' "$_k" "${BASH_REMATCH[1]}"; fi
    done <<< "$_p"
}
# _refused <stage> <call> <kind> <type> — the shared take's refusal of a new
# record of that type written by the call ("" when taken).
_refused() {
    local _p="" _n=0 _ops
    _ops="[{\"op\":\"new\",\"kind\":\"$3\",\"code\":\"XXTYPE\",\"text\":\"a claim\",\"line\":4,\"fields\":{\"type\":\"$4\"}}]"
    ZBUILD_ROUTE_CALL="$2" zb_rec_call_types_hold _p _n "$_ops" "$1"
    printf '%s' "$_p"
}

# ── CT1 ──────────────────────────────────────────────────────────────────────
print_test_section "CT1: every stage, every call: a type shown is taken, one not shown refused"
_bad=""; _rows=0; _hidden=0
for _s in "${STAGES[@]}"; do
    _m=""; _inputs_stage_manifest_v _m "$_s" "$REPO_ROOT/plugins"
    _calls="main"; _cl=""; manifest_calls_v _cl "$_m"
    while IFS=' ' read -r _c _; do [[ -n "$_c" && "$_c" != main ]] && _calls+=" $_c"; done <<< "$_cl"
    declare -A _d=(); zb_manifest_records_decl_v _d "$_m"
    _cr=""; zb_manifest_records_v _cr "$_m" creates
    for _c in $_calls; do
        _sh="$(_shown "$_s" "$_c")"
        for _k in $_cr; do
            for _key in "${!_d[@]}" "type.$_k.no-such-type.description"; do
                [[ "$_key" =~ ^type\.$_k\.([a-z0-9-]+)\.description$ ]] || continue
                _t="${BASH_REMATCH[1]}"; _r="$(_refused "$_s" "$_c" "$_k" "$_t")"; (( ++_rows ))
                if [[ $'\n'"$_sh"$'\n' == *$'\n'"$_k.$_t"$'\n'* ]]; then
                    [[ -z "$_r" ]] || _bad+="$_s $_c: $_k.$_t is shown and refused: $_r"$'\n'
                else
                    (( ++_hidden ))
                    [[ -n "$_r" ]] || _bad+="$_s $_c: $_k.$_t is not shown and is taken"$'\n'
                fi
            done
        done
    done
    unset _d
done
assert_eq "[CT1] shown is taken, not shown is refused, for every stage and call" "" "$_bad"
assert_eq "[CT1] ...over the stages that create records, each call and type" "yes" "$( (( _rows > 100 && _hidden > ${#STAGES[@]} )) && echo yes || echo no)"

# ── CT2 ──────────────────────────────────────────────────────────────────────
print_test_section "CT2: the list says which call writes each type"
_w="$(_shown intake main)"; _k="$(_shown intake check)"; _rp="$(_shown intake repo)"
assert_eq "[CT2] intake's writing call is shown its question, never a check's types or names-item" "yes|no|no|no|no" \
    "$(for _t in question missing not-asked already-true names-item; do [[ $'\n'"$_w"$'\n' == *$'\n'"finding.$_t"$'\n'* ]] && printf yes || printf no; printf '|'; done | sed 's/|$//')"
assert_eq "[CT2] ...and writing one is refused by the take" "yes|yes" \
    "$([[ -n "$(_refused intake main finding missing)" ]] && echo yes || echo no)|$([[ -n "$(_refused intake main finding names-item)" ]] && echo yes || echo no)"
assert_eq "[CT2] intake's check writes missing, its repository check already-true, neither the other's" "yes|no|yes|no" \
    "$([[ $'\n'"$_k"$'\n' == *$'\n'finding.missing$'\n'* ]] && echo yes || echo no)|$([[ $'\n'"$_k"$'\n' == *$'\n'finding.already-true$'\n'* ]] && echo yes || echo no)|$([[ $'\n'"$_rp"$'\n' == *$'\n'finding.already-true$'\n'* ]] && echo yes || echo no)|$([[ $'\n'"$_rp"$'\n' == *$'\n'finding.missing$'\n'* ]] && echo yes || echo no)"
assert_eq "[CT2] a lens writes a finding, never a note" "|yes" \
    "$(_refused lens-correctness main finding finding)|$([[ -n "$(_refused lens-correctness main finding note)" ]] && echo yes || echo no)"

# ── CT3 ──────────────────────────────────────────────────────────────────────
print_test_section "CT3: the take refuses a type its call does not write, costing only its line"
F="$TEST_TEMP_DIR/ct3/intake-output.json"; mkdir -p "${F%/*}"
ASKS="$TEST_TEMP_DIR/ct3/asks"; : > "$ASKS"
_ask() { printf '%s\n\x1f\n' "$1" >> "$ASKS"; printf 'RQMISS: open — the list misses the log line\nkind: finding\ntype: missing\nabout: RQREQS-1\nfix: requirement\nquote: issue: the log line\n'; }
_msg="$(zb_rec_message engine intake "" "" "$F")"
_rc=0; ZBUILD_ROUTE_CALL=main zb_rec_reply_take "$F" "$_msg" '{"by":"intake","prefix":"RQ","creates":["requirement","finding"]}' _ask "write the requirements" "" > /dev/null 2>&1 || _rc=$?
_asked="$(< "$ASKS")"
assert_contains "[CT3] the writing call is asked again, told the type is not one it writes, and which it writes" "$_asked" \
    "is of type missing, which you do not write here: a finding of yours here is of type question"
assert_eq "[CT3] ...and no finding of type missing is written" "0" \
    "$( [[ -s "$F" ]] && jq '[.records[]? | select(.fields.type == "missing")] | length' "$F" || echo 0)"

# ── CT4 ──────────────────────────────────────────────────────────────────────
print_test_section "CT4: every call's real hold takes the type the reply wrote"
# _holds_v <var> <stage file> — "<call> <file> <function>" a line, from holds:.
_holds_v() {
    local -n _hv="$1"; local _l _in=""; _hv=""
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "holds:" ]]; then _in=1
        elif [[ -n "$_in" && "$_l" =~ ^\ \ ([a-z-]+):\ +([^ ]+)\ +([A-Za-z_]+) ]]; then _hv+="${BASH_REMATCH[1]} ${BASH_REMATCH[2]} ${BASH_REMATCH[3]}"$'\n'
        elif [[ -n "$_in" && "$_l" =~ ^[^\ #] ]]; then _in=""; fi
    done < "$2"
}
_bad=""; _held=0
for _s in "${STAGES[@]}"; do
    _m=""; _inputs_stage_manifest_v _m "$_s" "$REPO_ROOT/plugins"
    _cl=""; manifest_calls_v _cl "$_m"; [[ -n "$_cl" ]] || continue
    _hl=""; _holds_v _hl "$_m"
    declare -A _d=(); zb_manifest_records_decl_v _d "$_m"
    _cr=""; zb_manifest_records_v _cr "$_m" creates
    _fx=""; for _k in design-part requirement change test; do [[ " $_cr " == *" $_k "* ]] || { _fx="$_k"; break; }; done
    while IFS=' ' read -r _c _; do
        [[ -n "$_c" ]] || continue
        _h="$(awk -v c="$_c" '$1 == c { print $2, $3 }' <<< "$_hl")"
        [[ -n "$_h" ]] || { _bad+="$_s $_c: names no hold"$'\n'; continue; }
        _sh="$(_shown "$_s" "$_c")"
        _bad+="$(
            set +u; cd "$TEST_TEMP_DIR" || exit 1
            # shellcheck disable=SC1090
            source "$REPO_ROOT/${_h% *}" || { echo "$_s $_c: ${_h% *} does not load"; exit 0; }
            export ZBUILD_ROUTE_CALL="$_c" ZBUILD_CURRENT_STAGE="$_s"
            while IFS=. read -r _k _t; do
                [[ -n "$_t" ]] || continue
                _oth=""; for _key in "${!_d[@]}"; do [[ "$_key" =~ ^type\.$_k\.([a-z0-9-]+)\.description$ && "${BASH_REMATCH[1]}" != "$_t" ]] && _oth+="${_oth:+|}${BASH_REMATCH[1]}"; done
                for _q in ',"quote":"code: a.sh | x"' ''; do
                    _ops="[{\"op\":\"new\",\"kind\":\"$_k\",\"code\":\"XXTYPE\",\"text\":\"a claim — ACCEPTED IF: it holds\",\"line\":4,\"fields\":{\"type\":\"$_t\",\"about\":\"XXREF-1\",\"fix\":\"$_fx\"$_q}}]"
                    _ZB_REC_HOLD_OPS="[]" _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT=""
                    "${_h#* }" "$_ops" > /dev/null 2>&1 || { echo "$_s $_c: $_k.$_t: its hold could not read it"; continue; }
                    _kt="$(jq -r '.[] | select(.line == 4 and .op == "new") | .fields.type // ""' <<< "$_ZB_REC_HOLD_OPS" 2>/dev/null)"
                    _code=1; while IFS=' ' read -r _cc _; do zb_call_type_ok "$_s" "$_k" "$_kt" "$_cc" && _code=""; done <<< "$_cl"
                    [[ -z "$_kt" || "$_kt" == "$_t" || -n "$_code" ]] || echo "$_s $_c: $_k.$_t${_q:+ quoted} is kept as $_kt"
                    [[ -n "$_oth" ]] && grep -E "(line 4|XXTYPE).* is (a |an |of type )?($_oth)([^a-z-]|\$)" <<< "$_ZB_REC_HOLD_HARD"$'\n'"$_ZB_REC_HOLD_SOFT" | sed "s/^/$_s $_c: $_k.$_t: /"
                done
            done <<< "$_sh"
            exit 0
        )"$'\n'
        (( ++_held ))
    done <<< "$_cl"
    unset _d
done
assert_eq "[CT4] every call names its hold, and none judges the type the reply wrote" "" "$(grep -v '^$' <<< "$_bad")"
assert_eq "[CT4] ...over every call of every stage that makes model calls" "yes" "$( (( _held >= 20 )) && echo yes || echo no)"

# ── CT5 ──────────────────────────────────────────────────────────────────────
print_test_section "CT5: one form for a problem with a record shown"
_got=""
for _s in design build test-author; do
    _m=""; _inputs_stage_manifest_v _m "$_s" "$REPO_ROOT/plugins"
    _hl=""; _holds_v _hl "$_m"; _h="$(awk '$1 == "main" { print $2, $3 }' <<< "$_hl")"
    _cr=""; zb_manifest_records_v _cr "$_m" creates
    _fx=""; for _k in design-part requirement change test; do [[ " $_cr " == *" $_k "* ]] || { _fx="$_k"; break; }; done
    _sh="$(_shown "$_s" main)"
    _got+="$_s:$([[ $'\n'"$_sh"$'\n' == *$'\n'finding.handed$'\n'* ]] && printf shown || printf hidden)"
    _got+="$(
        set +u; cd "$TEST_TEMP_DIR" || exit 1
        # shellcheck disable=SC1090
        source "$REPO_ROOT/${_h% *}"; export ZBUILD_ROUTE_CALL=main ZBUILD_CURRENT_STAGE="$_s"
        for _f in "\"about\":\"XXREF-1\",\"fix\":\"$_fx\"" "\"about\":\"XXREF-1\",\"fix\":\"${_cr%% *}\"" "\"fix\":\"$_fx\""; do
            _ZB_REC_HOLD_OPS="[]" _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT=""
            "${_h#* }" "[{\"op\":\"new\",\"kind\":\"finding\",\"code\":\"XXHAND\",\"text\":\"it is wrong — ACCEPTED IF: it is right\",\"line\":4,\"fields\":{\"type\":\"handed\",$_f}}]" > /dev/null 2>&1
            printf '|%s' "$(jq -r '[.[] | select(.line == 4) | .fields.type] | first // "refused"' <<< "$_ZB_REC_HOLD_OPS" 2>/dev/null)"
        done
    ) "
done
assert_eq "[CT5] handed is shown; about a record naming another's kind is taken; its own kind or no about refused" \
    "design:shown|handed|refused|refused build:shown|handed|refused|refused test-author:shown|handed|refused|refused " "$_got"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
