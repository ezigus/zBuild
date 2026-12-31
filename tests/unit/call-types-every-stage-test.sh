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
#     ...a type is checked against its own record's kind: a type of another
#     kind the call writes is refused on a finding; and no type is assumed:
#     a finding with none is refused, named with the types its call writes
# CT3 [change] the refusal is the take's own, every stage the same: a reply
#     whose finding has a type its call does not write costs only that line,
#     asked about with the types the call does write
# CT4 [change] every call a stage file lists names its hold (holds:), and that
#     real hold, handed what its stage hands it (a record it was shown, the
#     issue's text, a check it knows) and given a record of each type the call
#     is shown, with and without a quote, keeps some for every call, its
#     check's included, and never judges the type itself: what it keeps keeps the
#     type the reply wrote (or one only the stage's code writes), and nothing
#     it refuses says the record is of another type
# CT5 [change] every stage that raises findings raises a problem with a record
#     it was shown in one form the engine gives it: a finding of type handed,
#     shown to its main call and judged once by the shared reader, taken when
#     about a record the call was shown and naming a kind the stage does not
#     make, refused when about a record it was not shown, naming one it makes,
#     or about nothing; its own hold takes what the reader took
# CT6 [change] a stage's hold is named in one place, its stage file: the
#     library finds each call's hold from it (loading its file), and no
#     plugin's code names a stage's hold, so the hold a stage runs is the one
#     its stage file names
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
# Each kind's first state, from its rules, for a new record of it.
declare -A INIT=(); for _f in "${ZB_REC_RULES_FILES[@]}"; do INIT[$(basename "$_f" .json)]="$(jq -r '.initial // empty' "$_f")"; done
# _refused <stage> <call> <kind> [type] — the shared take's refusal of a new
# record of that type (none when not given) written by the call, read off the
# reply by the shared reader ("" when taken).
_refused() {
    local _p="" _n=0 _ops="" _rp="" _px _m _cr="" _rf="$TEST_TEMP_DIR/refused/$1-output.json" _msg
    _inputs_stage_manifest_v _m "$1" "$REPO_ROOT/plugins"; zb_manifest_records_v _cr "$_m" creates
    _px="$(awk '/^id_prefix:/ { gsub(/"/, "", $2); print $2; exit }' "$_m")"; _cr="${_cr// /\",\"}"
    mkdir -p "${_rf%/*}"; _msg="$(zb_rec_message engine "$1" "" "" "$_rf")"
    export ZBUILD_ROUTE_CALL="$2"
    zb_rec_reply_ops_v _ops _rp "$_rf" "$_msg" "{\"by\":\"$1\",\"prefix\":\"$_px\",\"creates\":[\"$_cr\"]}" \
        "${_px}TYPE: ${INIT[$3]:-open} — a claim"$'\n'"kind: $3${4:+$'\n'type: $4}" > /dev/null
    zb_rec_call_types_hold _p _n "$1"
    TAKEN_TYPE="$(jq -r '.[0].fields.type // ""' <<< "$_ops" 2>/dev/null)"
    printf '%s' "$_p"
}
# _taken_type <stage> <call> <kind> — the type the shared reader gives a new
# record of that kind that names none, and the refusal beside it.
_taken_type() { _refused "$@" > "$TEST_TEMP_DIR/refused.txt"; printf '%s|%s' "$(cat "$TEST_TEMP_DIR/refused.txt")" "$TAKEN_TYPE"; }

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
assert_eq "[CT2] a type of another kind the call writes is refused on a finding" "yes" \
    "$([[ "$(_refused build main finding step-work)" == *"is of type step-work, which you do not write here: a finding of yours here is of type handed"* ]] && echo yes || echo no)"
assert_contains "[CT2] a finding with no type is refused, with the types its call writes" "$(_refused intake main finding)" \
    "names no type: a finding of yours here is of type handed or question"
assert_eq "[CT2] ...a record of a kind that takes no type from the reply is not" "" "$(_refused intake main requirement)"
assert_eq "[CT2] ...a finding with no type, on a call that writes one type of finding, is of that type" "|own-check" \
    "$(_taken_type build check finding)"

# ── CT3 ──────────────────────────────────────────────────────────────────────
print_test_section "CT3: the take refuses a type its call does not write, costing only its line"
F="$TEST_TEMP_DIR/ct3/intake-output.json"; mkdir -p "${F%/*}"
ASKS="$TEST_TEMP_DIR/ct3/asks"; : > "$ASKS"
_ask() { printf '%s\n\x1f\n' "$1" >> "$ASKS"; printf 'RQMISS: open — the list misses the log line\nkind: finding\ntype: missing\nabout: RQREQS-1\nfix: requirement\nquote: issue: the log line\n'; }
_msg="$(zb_rec_message engine intake "" "" "$F")"
_rc=0; ZBUILD_ROUTE_CALL=main zb_rec_reply_take "$F" "$_msg" '{"by":"intake","prefix":"RQ","creates":["requirement","finding"]}' _ask "write the requirements" "" > /dev/null 2>&1 || _rc=$?
_asked="$(< "$ASKS")"
assert_contains "[CT3] the writing call is asked again, told the type is not one it writes, and which it writes" "$_asked" \
    "is of type missing, which you do not write here: a finding of yours here is of type handed or question"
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
# Each call is handed what its hold reads, as its stage hands it: a record it
# was shown (XXREF-1, or intake's own requirement), the issue's text, and a
# check its stage knows.
declare -F zb_test_issue_texts >/dev/null 2>&1 || source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
D4="$TEST_TEMP_DIR/ct4"; mkdir -p "$D4"
zb_test_issue_texts "$D4" '{"number":1,"title":"a claim","body":"a claim"}' > /dev/null
_rqi=""; ZBUILD_CURRENT_STAGE=intake zb_rec_new_v _rqi "$D4/intake-output.json" intake requirement RQFLAG "a claim" '{"source": ["HYTEXT-1:2"]}' > /dev/null
declare -A CHK=([design]=contradicts [test-author]=corresponds)
_bad=""; _held=0; : > "$TEST_TEMP_DIR/kept"; : > "$TEST_TEMP_DIR/tried"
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
            export ZBUILD_ROUTE_CALL="$_c" ZBUILD_CURRENT_STAGE="$_s" _BSJ_IDS=" XXREF-1 " _TCK_IDS=" XXREF-1 " _DVAL_PARTS="XXREF-1" \
                _IREQ_FILE="$D4/intake-output.json" _IRC_REC="$D4/intake-output.json" _IRC_SHOWN="$_rqi" _IREQ_TEXTS="$D4/hydrate-output.json" _IRC_TEXTS="$D4/hydrate-output.json"
            _ab=XXREF-1; [[ "$_s" == intake ]] && _ab="$_rqi"; _ck="${CHK[$_s]:-$_c}"
            while IFS=. read -r _k _t; do
                [[ -n "$_t" ]] || continue
                _oth=""; for _key in "${!_d[@]}"; do [[ "$_key" =~ ^type\.$_k\.([a-z0-9-]+)\.description$ && "${BASH_REMATCH[1]}" != "$_t" ]] && _oth+="${_oth:+|}${BASH_REMATCH[1]}"; done
                for _q in ',"quote":"code: a.sh | x"' ',"quote":"issue: a claim"' ''; do
                    _a="$_ab"; [[ "$_t" == missing ]] && _a=""; echo "$_s $_c" >> "$TEST_TEMP_DIR/tried"
                    _ops="[{\"op\":\"new\",\"kind\":\"$_k\",\"code\":\"XXTYPE\",\"text\":\"one reading, or another; ASSUMED: one reading — ACCEPTED IF: it holds\",\"line\":4,\"fields\":{\"type\":\"$_t\"${_a:+,\"about\":\"$_a\"},\"fix\":\"$_fx\",\"severity\":\"high\",\"introduced\":true,\"outcome\":\"no case of it happens\",\"trigger\":\"a real run\",\"confirm_by\":\"run it\",\"check\":\"$_ck\",\"step\":\"DSSTEP-1\"$_q}}]"
                    _ZB_REC_HOLD_OPS="[]" _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT=""
                    "${_h#* }" "$_ops" > /dev/null 2>&1 || { echo "$_s $_c: $_k.$_t: its hold could not read it"; continue; }
                    _kt="$(jq -r '.[] | select(.line == 4 and .op == "new") | .fields.type // ""' <<< "$_ZB_REC_HOLD_OPS" 2>/dev/null)"
                    _code=1; while IFS=' ' read -r _cc _; do [[ -n "$_cc" ]] && zb_call_type_ok "$_s" "$_k" "$_kt" "$_cc" && _code=""; done <<< "$_cl"
                    [[ -n "$_kt" ]] && echo "$_s $_c $_k.$_t" >> "$TEST_TEMP_DIR/kept"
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
# A hold that refuses a record for another reason never shows what it does to
# the type: the records above, with what each call is handed, are whole enough
# that every call's hold keeps some, its check's included.
_unkept=""; while IFS= read -r _cc; do grep -q "^$_cc " "$TEST_TEMP_DIR/kept" 2>/dev/null || _unkept+=" $_cc"; done < <(sort -u "$TEST_TEMP_DIR/tried")
assert_eq "[CT4] ...each call's hold keeps records, its check's included, so what it does to their type is seen" "" "${_unkept# }"
assert_eq "[CT4] ...over every check call that is shown a type" "yes" "$( (( $(grep -cE ' (check|coverage|repo)$' < <(sort -u "$TEST_TEMP_DIR/tried")) >= 5 )) && echo yes || echo no)"

# ── CT5 ──────────────────────────────────────────────────────────────────────
print_test_section "CT5: one form for a problem with a record shown"
D5="$TEST_TEMP_DIR/ct5"; mkdir -p "$D5"
_dp="" _rq=""
zb_rec_new_v _dp "$D5/design-output.json" design design-part DSFLAG "read the flag once" '{"type": "decision"}' > /dev/null
zb_rec_new_v _rq "$D5/intake-output.json" intake requirement RQFLAG "add a --flag option" '{"source": ["HYTEXT-1:2"]}' > /dev/null
_got="" _want="" _n5=0
for _s in "${STAGES[@]}"; do
    _m=""; _inputs_stage_manifest_v _m "$_s" "$REPO_ROOT/plugins"
    _cl=""; manifest_calls_v _cl "$_m"; _cr=""; zb_manifest_records_v _cr "$_m" creates
    [[ -n "$_cl" && " $_cr " == *" finding "* ]] || continue
    (( ++_n5 ))
    _hl=""; _holds_v _hl "$_m"; _h="$(awk '$1 == "main" { print $2, $3 }' <<< "$_hl")"
    _px="$(awk '/^id_prefix:/ { gsub(/"/, "", $2); print $2; exit }' "$_m")"
    _fx=""; for _k in design-part requirement change test; do [[ " $_cr " == *" $_k "* ]] || { _fx="$_k"; break; }; done
    _id="$_dp"; _of="$D5/design-output.json"; [[ "$_s" == design ]] && { _id="$_rq"; _of="$D5/intake-output.json"; }
    _own="$D5/$_s/$_s-output.json"; mkdir -p "${_own%/*}"
    _msg="$(zb_rec_message engine "$_s" "$_id" "" "$_own" "$_of")"
    _st="{\"by\":\"$_s\",\"prefix\":\"$_px\",\"creates\":[\"${_cr// /\",\"}\"]}"
    _sh="$(_shown "$_s" main)"
    _row="$_s:$([[ $'\n'"$_sh"$'\n' == *$'\n'finding.handed$'\n'* ]] && printf shown || printf hidden)"
    _row+="$(
        set +u; cd "$TEST_TEMP_DIR" || exit 1
        # shellcheck disable=SC1090
        source "$REPO_ROOT/${_h% *}"; export ZBUILD_ROUTE_CALL=main ZBUILD_CURRENT_STAGE="$_s"
        for _f in "about: $_id"$'\n'"fix: $_fx" "about: ZZNOPE-99"$'\n'"fix: $_fx" "about: $_id"$'\n'"fix: ${_cr%% *}" "fix: $_fx"; do
            _o="" _p=""
            zb_rec_reply_ops_v _o _p "$_own" "$_msg" "$_st" "${_px}HAND: open — it is wrong — ACCEPTED IF: it is right"$'\n'"kind: finding"$'\n'"type: handed"$'\n'"$_f"
            if [[ "$_p" == *"line "* ]]; then printf '|refused'; continue; fi
            _ZB_REC_HOLD_OPS="[]" _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT=""
            "${_h#* }" "$_o" > /dev/null 2>&1
            printf '|%s' "$(jq -r '[.[] | select(.op == "new") | .fields.type] | first // "refused by its hold"' <<< "$_ZB_REC_HOLD_OPS" 2>/dev/null)"
        done
    )"
    _got+="$_row "; _want+="$_s:shown|handed|refused|refused|refused "
done
assert_eq "[CT5] every stage that raises findings: handed shown, taken about a record shown, refused otherwise" "$_want" "$_got"
assert_eq "[CT5] ...over every such stage (the lenses, issue-acceptance, intake, design, build, test-author)" "yes" "$( (( _n5 >= 13 )) && echo yes || echo no)"

# ── CT6 ──────────────────────────────────────────────────────────────────────
print_test_section "CT6: a stage's hold is named only by its stage file"
_found=""; _named=""; _defs=""
for _s in "${STAGES[@]}"; do
    _m=""; _inputs_stage_manifest_v _m "$_s" "$REPO_ROOT/plugins"; _hl=""; _holds_v _hl "$_m"
    while IFS=' ' read -r _c _f _fn; do
        [[ -n "$_fn" ]] || continue
        [[ "$_f" == plugins/* ]] && _defs+=" $_fn"
        _got="$( (cd "$TEST_TEMP_DIR" || exit 1; _h=""; zb_stage_hold_v _h "$_s" "$_c" 2>/dev/null; declare -F "$_h" > /dev/null && printf '%s' "$_h") )"
        [[ "$_got" == "$_fn" ]] || _found+=" $_s/$_c:${_got:-none}"
    done <<< "$_hl"
done
assert_eq "[CT6] each call's hold is found from its stage file, loaded" "" "${_found# }"
for _fn in $(tr ' ' '\n' <<< "$_defs" | sort -u); do
    while IFS= read -r _l; do
        [[ -n "$_l" ]] || continue
        _code="${_l#*:*:}"; [[ "$_code" =~ ^[[:space:]]*# || "$_code" =~ ^[[:space:]]*$_fn\(\) ]] && continue
        _named+=" ${_l%%:*}:$_fn"
    done <<< "$(grep -rnw --include='*.sh' -e "$_fn" "$REPO_ROOT/plugins" | grep -v '/tests/')"
done
_hx=""; zb_stage_hold_v _hx build "ma.n" 2>/dev/null; _hxr=$?
assert_eq "[CT6] ...a call is found by its own name only: one written with a pattern's signs finds no hold" "1|" "$_hxr|$_hx"
assert_eq "[CT6] ...and no plugin's code names a stage's hold" "" "${_named# }"

# ── CT7 ──────────────────────────────────────────────────────────────────────
# CT7 every list field of every kind a stage writes, as the shared renderer
#     shows its record in Records, written back in a reply is read as the same
#     list, for every stage.
print_test_section "CT7: a list field shown is read back as the same list, every stage"
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "$REPO_ROOT/scripts/lib/record-render.sh"
D7="$TEST_TEMP_DIR/ct7"; mkdir -p "$D7"; _bad7="" _n7=0
for _s in "${STAGES[@]}"; do
    _m=""; _inputs_stage_manifest_v _m "$_s" "$REPO_ROOT/plugins"
    _cl=""; manifest_calls_v _cl "$_m"; [[ -n "$_cl" ]] || continue
    _cr=""; zb_manifest_records_v _cr "$_m" creates
    _px="$(awk '/^id_prefix:/ { gsub(/"/, "", $2); print $2; exit }' "$_m")"
    for _k in $_cr; do
        _rf="$(zb_test_rule_file "$_k")" || continue
        for _f in $(jq -r '.fields // {} | to_entries[] | select(.value.type == "array") | .key' "$_rf" 2>/dev/null); do
            (( ++_n7 ))
            _of="$D7/$_s-$_k-$_f/$_s-output.json"; mkdir -p "${_of%/*}"
            # A list of pieces (within) holds pieces, each serving ids its record holds (ADR-077 §2).
            _fj="$(jq -c --arg f "$_f" '.fields as $fs | ($fs[$f].within // null) as $w
                | if $w == null then {($f): ["XXREF-1", "XXREF-2:3"]}
                  else {($f): ["add A — serves XXREF-1", "add B — serves XXREF-2"], ($w): (if $fs[$w].type == "array" then ["XXREF-1", "XXREF-2"] else "XXREF-1 XXREF-2" end)} end' "$_rf")"
            _id=""; ZBUILD_CURRENT_STAGE="$_s" zb_rec_new_v _id "$_of" "$_s" "$_k" "${_px}LIST" "a claim" "$_fj" > /dev/null 2>&1
            _shown="$(zb_rec_render_prompt "$(zb_rec_message engine "$_s" "$_id" "" "$_of")" "$_of" 2>/dev/null)"
            # Its field as each view shows it: the record in reply form, and in
            # full under its kind, written back under a new code.
            _full=""; ZBUILD_CALL_ANSWERS="$_id" zb_rec_render_sections_v _full viewer "$_k|" "" "" "" viewer "$_of" 2>/dev/null
            _fv="${_full#*"; $_f: "}"; _fv="${_fv%%;*}"; [[ "$_full" == *"; $_f: "* ]] || _fv="(not drawn)"
            for _v in "$(awk -v id="$_id" -v f="$_f" '$0 ~ "^" id ":" { on = 1; next } on && /^$/ { exit } on && index($0, f ": ") == 1' <<< "$_shown")" "$_f: ${_fv%%$'\n'*}"; do
                _msg="$(zb_rec_message engine "$_s" "" "" "$D7/$_s-reply-output.json")"
                _ops="" _rp=""
                ZBUILD_ROUTE_CALL=main zb_rec_reply_ops_v _ops _rp "$D7/$_s-reply-output.json" "$_msg" "{\"by\":\"$_s\",\"prefix\":\"$_px\",\"creates\":[\"${_cr// /\",\"}\"]}" \
                    "${_px}BACK: ${INIT[$_k]:-open} — a claim"$'\n'"kind: $_k"$'\n'"$_v" > /dev/null 2>&1
                _got="$(jq -c --arg f "$_f" '.[0].fields[$f] // null' <<< "$_ops" 2>/dev/null)"
                [[ "$_got" == "$(jq -c --arg f "$_f" '.[$f]' <<< "$_fj")" ]] || _bad7+="$_s $_k.$_f: shown \"${_v//$'\n'/ | }\", read back $_got"$'\n'
            done
        done
    done
done
assert_eq "[CT7] every list field shown is read back as the same list" "" "${_bad7%$'\n'}"
assert_eq "[CT7] ...over the list fields of every kind a stage writes" "yes" "$( (( _n7 >= 8 )) && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
