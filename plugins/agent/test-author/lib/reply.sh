#!/usr/bin/env bash
# plugins/agent/test-author/lib/reply.sh — test-author's records, written by its
# calls in the one record reply form through the one take every stage uses
# (#2677, #2678, ADR-077 §8; decided with the user 2026-12-06: every rebuilt
# stage in the new shape).
#
# Its call writes, to a reply file as it goes, its answers to the findings
# other stages raised for it (fixed / wrong / not-mine with kinds:), and a
# finding about each code SPEC the code from before this change already meets
# (check: already-done, quoting that code: design must change its status). Its
# test records are made by script from the tags in its test files (records.sh).
#
# Its check call (_ta_check) is its validator: shown its test records — each
# test file, the SPECs it proves, its tagged assertions and the checks that
# carry no tag — it notes each (holds) or raises a finding about it: an
# assertion that does not test what its SPEC demands (corresponds), a check no
# SPEC and no step asks for (unasked), or, about a SPEC of design's, one no test
# can prove (untestable, for design). It judges a test record only when it has
# not since its latest change (its file's digest moves it); a finding of its it
# does not raise again is closed.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_TA_REPLY_LOADED:-}" ]] && return 0
_ZBUILD_TA_REPLY_LOADED=1
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"
# shellcheck source=../../../../scripts/lib/record-render.sh
declare -F zb_rec_render_prompt >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
# shellcheck source=../../../../scripts/lib/stage-record-answers.sh
declare -F zb_stage_routed_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"
# shellcheck source=../../../../scripts/lib/record-takes.sh
declare -F zb_rec_loop_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-takes.sh"

_ta_px() { printf '%s' "${_TA_PX:-TA}"; }

# _ta_records_instructions_v <var> <reply file> — what test-author's prompt
# says about its records.
_ta_records_instructions_v() {
    local -n _tri="$1"; local px _rf="" _tans=""; px="$(_ta_px)"; zb_record_form_v _rf
    zb_record_answer_form_v _tans "test finding"
    _tri="Write your records to this file as you go — a record line, its fields, a
blank line after each; it is your answer, and what it holds when your time
runs out still counts:
  $2

Answer each finding about your tests (under Previous work), by its id:
${_tans}

When a code SPEC is something the code from before this change already does,
no test can fail first: say so, as a finding for design, quoting the line of
the code from before this change that already does it:
${px}DONE: open — <the SPEC's id> is already met by the code from before this change: <how>
kind: finding
kinds: design-part <the SPEC's id> — <what design must change in it>
quote: <file> | <the line of the code from before this change that does it>
The quote is checked in that code. ${_rf}"
}

# _ta_msg_v <msg-var> <art> — the message test-author's take reads its reply
# against: its records and the findings other stages raised for it.
_ta_msg_v() {
    local -n _tvm="$1"; local art="${2%/}" rec="${2%/}/test-author-records.json" own="" other="" owed=""
    local -a files=()
    _tvm=""
    [[ -s "$rec" ]] && { own="$(jq -r '[.records[]? | select(.kind == "test" or (.kind == "finding" and (.state == "open" or .state == "confirmed"))) | .id] | join(" ")' "$rec" 2>/dev/null)" || return 1; files+=("$rec"); }
    zb_stage_routed_v other files "$art" test-author "test finding" "$(_ta_px)" owed || other=""
    (( ${#files[@]} )) || files=("$rec")
    # ADR-068 §6: each finding raised for test-author with no current answer is owed one.
    _tvm="$(zb_rec_message engine test-author "$own${other:+ $other}" "$owed" "${files[@]}" 2>/dev/null)" || return 1
}

# _ta_hold <ops> — test-author's rules on its call's reply (the take's hook): its
# answers stand; a finding of its is about a SPEC of the contract that the code
# from before this change already meets — a [code] one: only its test must fail
# first — quoting that code (checked there); it makes no other record. Reads
# _TA_SPEC_IDS and _TA_CODE_IDS (" <ids> ") and _TA_BASE.
_ta_hold() {
    local out k q w
    # One jq (ADR-065): its ops and problems, then each quote, a line each.
    out="$(jq -r --arg ids "${_TA_SPEC_IDS:- }" --arg code "${_TA_CODE_IDS:-${_TA_SPEC_IDS:- }}" "$_ZB_REC_HOLD_JQ"'
        reduce .[] as $o ({ops: [], hard: [], quotes: []};
          if $o.op == "new" and $o.kind == "finding" then
            ([($o.fields.kinds // [])[]?.about[]?][0] // "") as $a
            | if ($ids | contains(" \($a) ") | not) then .hard += ["line \($o.line): \($o.code) is about \($a | if . == "" then "nothing" else . end): a finding of yours is about a SPEC of the contract: kinds: design-part <its id> — <what design must change>"]
              elif ($code | contains(" \($a) ") | not) then .hard += ["line \($o.line): \($o.code) is about \($a), which is no [code] SPEC: only a [code] SPEC'"'"'s test must fail on the code from before this change, so only it can be already met — write its test"]
              elif ($o.fields.quote // "") == "" then .hard += ["line \($o.line): \($o.code) quotes nothing: quote: <file> | <the line of the code from before this change that does it>"]
              else .ops += [$o | .fields = (.fields + {type: "own-check", check: "already-done", kinds: [.fields.kinds[] | .kind = "design-part"]})] | .quotes += [{code: $o.code, q: $o.fields.quote}] end
          elif $o.op == "new" then .hard += ["line \($o.line): your test records are made from your tests: write answers, and findings about a SPEC already met"]
          else .ops += [$o] end)
        | holdout([([.quotes[] | "\(.code)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n"))])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    # #2543 (ADR-069): the quote is checked in the code from before this change.
    while IFS=$'\x1f' read -r k q; do
        [[ -n "$k" ]] || continue
        judge_quote_check_v w "$q" "" "${_TA_BASE:-${ZBUILD_REPO_ROOT:-$PWD}}" && continue
        _ZB_REC_HOLD_HARD+="${_ZB_REC_HOLD_HARD:+$'\n'}$k's quote $w (in the code from before this change)"
    done <<< "${_ZB_REC_HOLD_X[0]:-}"
    return 0
}

# _ta_take <repo> <art> <prompt_file> <tier> — the call's reply, held to its
# rules and written. rc 1 with _TA_TAKE_FAIL its outcome and _TA_TAKE_WHY.
_ta_take() {
    local repo="$1" art="${2%/}" msg
    _TA_TAKE_FAIL="" _TA_TAKE_WHY=""
    _ta_msg_v msg "$art" || { _TA_TAKE_FAIL=broken; _TA_TAKE_WHY="test-author could not read its records"; return 1; }
    zb_rec_loop_take "$art/test-author-records.json" "$msg" "{\"by\":\"test-author\",\"prefix\":\"$(_ta_px)\",\"creates\":[\"finding\",\"test\"]}" \
        _ta_hold "$repo" "$art" "$3" "$4" "$_TA_REPLY_FILE" && return 0
    _TA_TAKE_FAIL="$_ZB_LOOP_TAKE_FAIL" _TA_TAKE_WHY="$_ZB_LOOP_TAKE_WHY"
    return 1
}

# _ta_done_open_v <var> <art> — the SPECs its open already-done findings are
# about, space separated.
_ta_done_open_v() {
    local -n _tdo="$1"; _tdo=""
    [[ -s "${2%/}/test-author-records.json" ]] || return 0
    _tdo="$(jq -r '[.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and .fields.check == "already-done") | [(.fields.kinds // [])[]?.about[]?][0] // empty] | unique | join(" ")' "${2%/}/test-author-records.json" 2>/dev/null)"
}

# _ta_check <design> <repo> <tier> <art> — the validator above. Sets
# _TA_CHECK_OUTCOME when it could not judge (the call's disposition, unusable,
# broken); _TA_CHECK_UNTESTABLE to the SPECs it says no test can prove; and
# _TA_CHECK_OPEN to how many of its findings are open.
_ta_check() {
    local design="$1" repo="$2" tier="$3" art="${4%/}" rec="${4%/}/test-author-records.json" ids="" vids="" view="" specs="" lines="" msg framed rc=0 t f
    _TA_CHECK_OUTCOME="" _TA_CHECK_UNTESTABLE="" _TA_CHECK_OPEN=0 _TA_CHECK_RAISED="[]"
    [[ -s "$rec" ]] || return 0
    # The test records it has not judged since their latest change.
    # An answer to one of its findings it has not seen brings it back too, though
    # no test changed (an untestable finding is about a SPEC, ADR-072 §5).
    local _ua=""
    { IFS= read -r ids; IFS= read -r _ua; } < <(jq -r "$ZB_REC_JQ"'. as $d
        | ([.records[]? | select(.kind == "test" and .state == "written" and (rec_held($d; "validator:") | not)) | .id] | join(" ")),
          (rec_unseen_about($d; "validator:") | join(" "))' "$rec" 2>/dev/null)
    [[ -n "$ids" || -n "$_ua" ]] || { _ta_check_count "$rec"; return 0; }
    vids="$(jq -r '[.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and ((.fields.check // "") | startswith("validator:"))) | .id] | join(" ")' "$rec" 2>/dev/null)"
    # The check owes a status on each record it judges (as build's: owed, shown in any state).
    # Its own open findings come too, each with test-author's answer to it: the
    # check says whether the answer settles it (ADR-072 §5).
    view="$(zb_rec_render_prompt "$(zb_rec_message engine test-author "$ids${vids:+ $vids}" "$ids" "$rec" 2>/dev/null)" "$rec" 2>/dev/null)"
    zb_design_load "$design" || true
    local sid; for sid in ${_ZBD_SPECS[@]+"${_ZBD_SPECS[@]}"}; do
        t=""; acceptance_spec_render_v t "$design" "$sid"
        specs+="- $sid [${_ZBD_TAG[$sid]}]: $t"$'\n'
    done
    # Each file's lines: its tagged assertions and its checks with no tag.
    local -a _ul=()
    _ta_unasked_lines_v _ul "$design" "$repo" 2>/dev/null || _ul=()
    for t in $ids; do
        f="$(jq -r --arg i "$t" '.records[] | select(.id == $i) | .fields.file' "$rec" 2>/dev/null)"
        lines+="$t ($f):"$'\n'
        local _l; for _l in ${_ul[@]+"${_ul[@]}"}; do [[ "$_l" == "$f line "* ]] && lines+="  $_l"$'\n'; done
    done
    msg="$(zb_rec_message engine test-author "$ids${vids:+ $vids}" "" "$rec" "$design" 2>/dev/null)" || { _TA_CHECK_OUTCOME=broken; return 0; }
    framed="$(stage_prompt_compose_text --fresh "$(_ta_check_own)" \
        "THE SPECS (design's):"$'\n'"${specs:-(none)}"$'\n'"THE DESIGN'S STEPS:"$'\n'"$(_ta_steps_text "$design")"$'\n\n'"YOUR TEST RECORDS:"$'\n'"$view"$'\n\n'"THEIR CHECKS WITH NO TAG:"$'\n'"${lines:-(none)}" \
        "- Do not change any file: you read only."$'\n'"- Answer only, in the form above.")" || { _TA_CHECK_OUTCOME=misconfigured; return 0; }
    _TCK_IDS=" $ids " _TCK_SPECS=" ${_ZBD_SPECS[*]-} " _TCK_TIER="$tier" _TCK_REPO="$repo" _TCK_LEFT="" _TCK_REC="$rec"
    local -x ZBUILD_ROUTE_CALL=check
    zb_rec_call_take "$rec" "$msg" "{\"by\":\"test-author\",\"prefix\":\"$(_ta_px)\",\"creates\":[\"finding\",\"test\"],\"closes\":true}" \
        _tck_hold "$framed" "$tier" > /dev/null 2>&1 || rc=$?
    case "$rc" in
        0) { zb_stage_validator_close "$rec" test-author "validator:" "$_TA_CHECK_RAISED" "$ids ${_ZBD_SPECS[*]-}" \
                && zb_stage_validator_judged "$rec" test-author "validator:" "$_TA_CHECK_RAISED" "$design"; } || _TA_CHECK_OUTCOME=broken
           # Its good verdicts are kept; a test record still unjudged makes the
           # check unusable, and the next check asks for it (ADR-072 §3).
           [[ -z "${_TCK_LEFT:-}" || -n "$_TA_CHECK_OUTCOME" ]] || _TA_CHECK_OUTCOME=unusable ;;
        4) local _rv _rr; _router_rc_classify "$_ZB_REC_TAKE_ASK_RC" _rv _rr 2>/dev/null || true
           _TA_CHECK_OUTCOME="$(router_reason_disposition "${_rr:-router_rc_nonzero}" 2>/dev/null)"; [[ -n "$_TA_CHECK_OUTCOME" ]] || _TA_CHECK_OUTCOME=unavailable ;;
        2) _TA_CHECK_OUTCOME=unusable ;;
        *) _TA_CHECK_OUTCOME=broken ;;
    esac
    _ta_check_count "$rec"
}

# _ta_check_count <records> — _TA_CHECK_OPEN and _TA_CHECK_UNTESTABLE from its
# open validator findings.
_ta_check_count() {
    local o; o="$(jq -r '[.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and ((.fields.check // "") | startswith("validator:")))]
        | "\(length)\u001f\([.[] | select(.fields.check == "validator:untestable") | [(.fields.kinds // [])[]?.about[]?][0] // empty] | join(" "))"' "$1" 2>/dev/null)"
    _TA_CHECK_OPEN="${o%%$'\x1f'*}"; _TA_CHECK_UNTESTABLE="${o#*$'\x1f'}"
    [[ "$_TA_CHECK_OPEN" =~ ^[0-9]+$ ]] || _TA_CHECK_OPEN=0
}

# _ta_steps_text <design> — design's steps, by their ids.
_ta_steps_text() {
    zb_design_load "$1" || { printf '(none)'; return 0; }
    local i; for i in "${!_ZBD_STEP_ID[@]}"; do printf '%s: %s (areas: %s)\n' "${_ZBD_STEP_ID[i]}" "${_ZBD_STEP_TEXT[i]}" "${_ZBD_STEP_AREAS[i]}"; done
    [[ ${#_ZBD_STEP_ID[@]} -gt 0 ]] || printf '(none)'
}


# _tck_hold <ops> — the check call's rules (the take's hook).
_tck_hold() {
    local out k q w
    # One jq (ADR-065): its ops and problems, then what it raised (JSON), each
    # quote and what it leaves unanswered; a second jq only when a quote is bad.
    local _tf=/dev/null; [[ -s "${_TCK_REC:-}" ]] && _tf="$_TCK_REC"
    out="$(jq -r --arg ids "$_TCK_IDS" --arg specs "$_TCK_SPECS" --slurpfile f "$_tf" "$_ZB_REC_HOLD_JQ"'
        # A finding it raised before, raised again, stays that one finding (review on #2718).
        ([($f[0] // {}).records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and ((.fields.check // "") | startswith("validator:")))
          | {key: "\([(.fields.kinds // [])[]?.about[]?][0] // "")|\(.fields.check)", value: .id}] | from_entries) as $have
        | reduce .[] as $o ({ops: [], hard: [], soft: [], raised: [], quotes: []};
          if $o.op == "note" and ($ids | contains(" \($o.id) ")) then
            if ($o.note.text // "" | test("^\\s*holds"; "i")) then .ops += [$o] else .soft += ["line \($o.line): \($o.id): a note says holds — or raise a finding about it"] end
          elif $o.op == "new" and $o.kind == "finding" then
            ($o.fields.check // "") as $c | ([($o.fields.kinds // [])[]?.about[]?][0] // "") as $a
            | if ($c | IN("corresponds", "unasked", "untestable", "sections", "cleanup") | not) then .soft += ["line \($o.line): \($o.code) names no problem the check knows: check: corresponds, unasked, sections, cleanup or untestable"]
              elif $c == "untestable" and ($specs | contains(" \($a) ") | not) then .soft += ["line \($o.line): \($o.code) is untestable: about the SPEC no test can prove: kinds: design-part <its id> — <what the SPEC must say>"]
              elif $c != "untestable" and ($ids | contains(" \($a) ") | not) then .soft += ["line \($o.line): \($o.code) is about \($a): a finding is about one of the test records shown: kinds: test <its id> — <what must change in it>"]
              elif ($o.text | test("ACCEPTED IF:"; "i") | not) then .soft += ["line \($o.line): \($o.code) says no ACCEPTED IF: say what must be true for it to be accepted"]
              elif $c != "untestable" and (($o.fields.quote // "") == "") then .soft += ["line \($o.line): \($o.code) quotes nothing: quote: <file> | <the line>"]
              elif $have["\($a)|validator:\($c)"] != null then .raised += [{about: $a, check: "validator:\($c)", line: $o.line}]
                | if $c != "untestable" then .quotes += [{code: $o.code, q: $o.fields.quote, line: $o.line}] else . end
              else .ops += [$o | (if $c == "untestable" then "design-part" else "test" end) as $kk
                  | .fields = (.fields + {type: "own-check", check: "validator:\($c)", kinds: [.fields.kinds[] | .kind = $kk]})]
                | .raised += [{about: $a, check: "validator:\($c)", line: $o.line}]
                | if $c != "untestable" then .quotes += [{code: $o.code, q: $o.fields.quote, line: $o.line}] else . end end
          else .hard += ["line \($o.line): the check notes a test record it finds right (holds) or raises a finding about one; nothing else"] end)
        | def left($ops; $rz): [$ids | split(" ")[] | select(. != "") | select(. as $i | (($ops | any(.id == $i or [(.fields.kinds // [])[]?.about[]?][0] == $i)) or ($rz | any(.about == $i))) | not)] | join(" ");
        holdout([([.raised[] | del(.line)] | tojson),
            ([.quotes[] | "\(.code)\u001f\(.line)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n")), left(.ops; .raised), (. | tojson)])
        ' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    _TA_CHECK_RAISED="${_ZB_REC_HOLD_X[0]:-[]}" _TCK_LEFT="${_ZB_REC_HOLD_X[2]:-}"
    # ADR-072 §3: a finding whose quote is not there is left out; it costs only its own item.
    local _badl="" ln
    while IFS=$'\x1f' read -r k ln q; do
        [[ -n "$k" ]] || continue
        judge_quote_check_v w "$q" "" "$_TCK_REPO" && continue
        _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k's quote $w"; _badl+=" $ln"
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    if [[ -n "$_badl" ]]; then
        local _f; _f="$(jq -r --arg b " $_badl " --arg ids "$_TCK_IDS" '
            [.ops[] | (" \(.line // "x") ") as $l | select($b | contains($l) | not)] as $ops
            | [.raised[] | (" \(.line) ") as $l | select($b | contains($l) | not) | del(.line)] as $rz
            | ($ops | tojson), ($rz | tojson),
              ([$ids | split(" ")[] | select(. != "") | select(. as $i | (($ops | any(.id == $i or [(.fields.kinds // [])[]?.about[]?][0] == $i)) or ($rz | any(.about == $i))) | not)] | join(" "))' \
            <<< "${_ZB_REC_HOLD_X[3]}" 2>/dev/null)" || return 2
        { IFS= read -r _ZB_REC_HOLD_OPS; IFS= read -r _TA_CHECK_RAISED; IFS= read -r _TCK_LEFT; } <<< "$_f"
    fi
    [[ -z "$_TCK_LEFT" ]] || _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$_TCK_LEFT: no answer — holds, or a finding about it"
    return 0
}

# _ta_check_own — the check call's own part, with the shared trace rule (ADR-075).
_ta_check_own() {
    local _tr="" _rf=""; zb_record_form_v _rf
    declare -F zb_trace_rule_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh" 2>/dev/null
    zb_trace_rule_v _tr "a SPEC or a design step's change" "design"
    cat <<'EOF'
Your job: judge each of test-author's test records — a test file and the SPECs
it proves. Open the file. Each assertion tagged with a SPEC must test what that
SPEC demands: its When, and each of its Thens, a check that fails when the code
does not do it — never one that passes whatever the code does, and never one
that tests something else. A check with no tag must test what a SPEC or a design
step asks for (a line changed for what a step changes is asked for by that step;
a line that only checks a tagged test's own setup happened is part of that test).
A line in a helper that a tagged assertion calls traces to that assertion's SPEC.
A test aimed at the right thing but narrower than the part — fewer of its
cases, a weaker check — does not do that part: it does not correspond, and the
finding says what it leaves out.

Answer each test record, by its id, one block each, a blank line after each:
<its id>: written — holds
or, for each thing wrong with it, a finding about it:
TACHCK: open — <what is wrong> — ACCEPTED IF: <what must be true for it to be accepted>
check: <corresponds for an assertion that does not test what its SPEC demands, unasked for a check no SPEC and no step asks for, sections for a test not laid out in its sections (# Given, # When, # Then), cleanup for a test that changes something outside its own sandbox and does not put it back>
kinds: test <its id> — <what must change in it>
quote: <the file> | <the line, copied as it is>

When a SPEC is something no test could prove — no test could observe it — it is
design's to rewrite:
TACHCK: open — <the SPEC's id> cannot be proven by a test: <why> — ACCEPTED IF: <what the SPEC must say for a test to observe it>
check: untestable
kinds: design-part <the SPEC's id> — <what the SPEC must say>
EOF
    printf '\n%s\n\n%s\n' "$_rf" "$_tr"
}
