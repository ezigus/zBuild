#!/usr/bin/env bash
# plugins/agent/test-author/lib/reply.sh — test-author's records, written by its
# calls in the one record reply form through the one take every stage uses
# (#2677, #2678, ADR-067 §5; decided with the user 2026-12-06: every rebuilt
# stage in the new shape).
#
# Its call writes, to a reply file as it goes, its answers to the findings
# other stages raised for it (fixed / wrong / not-mine with fix:), and a
# finding about each code SPEC the code from before this change already meets
# (check: already-done, quoting that code: design must change its status). Its
# test records are made by script from the tags in its test files (records.sh).
#
# Its check call (_ta_check) is its validator: shown its test records — each
# test file, the SPECs it proves, its tagged assertions and the checks that
# carry no tag — it states holds on each or raises a finding about it: an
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
declare -F zb_stage_msg_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"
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
no test can fail first: say so, as a finding about the SPEC, quoting the line of
the code from before this change that already does it:
${px}DONE: open — <the SPEC's id> is already met by the code from before this change: <how>
kind: finding
about: <the SPEC's id>
quote: <file> | <the line of the code from before this change that does it>
The quote is checked in that code. ${_rf}"
}

# _ta_msg_v <msg-var> <art> — the message test-author's take reads its reply
# against, made by the one router (zb_stage_msg_v): its records, the findings
# meant for it and the records it sees.
_ta_msg_v() {
    local -a _tmf=()
    zb_stage_msg_v "$1" _tmf "" "" "${2%/}/test-author-output.json"
}

# _ta_hold <ops> — test-author's rules on its call's reply (the take's hook): its
# answers stand; a finding of its is about a SPEC of the contract that the code
# from before this change already meets — a [code] one: only its test must fail
# first — quoting that code (checked there); it makes no other record. Reads
# _TA_SPEC_IDS and _TA_CODE_IDS (" <ids> "), _TA_BASE and _TA_HOLD_REC (its
# records file: a finding raised again is the same claim, rec_raise; audit A2).
_ta_hold() {
    local out l k q w
    # One jq (ADR-065): its ops and problems, then each quote, a line each.
    local _own=/dev/null; [[ -s "${_TA_HOLD_REC:-}" ]] && _own="$_TA_HOLD_REC"
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg ids "${_TA_SPEC_IDS:- }" --arg code "${_TA_CODE_IDS:-${_TA_SPEC_IDS:- }}" --slurpfile own "$_own" "$ZB_REC_JQ$_ZB_REC_HOLD_JQ"'
        [($own[0] // {}).records[]? | objects | select(rec_isfinding)] as $mine
        | reduce .[] as $o ({ops: [], hard: [], quotes: []};
          if $o.op == "new" and ($o | rec_isfinding) then
            ($o | f_about[0] // "") as $a
            | if ($ids | contains(" \($a) ") | not) then .hard += ["line \($o.line): \($o.code) is about \($a | if . == "" then "nothing" else . end): a finding of yours is about a SPEC of the contract: about: <its id>"]
              elif ($code | contains(" \($a) ") | not) then .hard += ["line \($o.line): \($o.code) is about \($a), which is no [code] SPEC: only a [code] SPEC'"'"'s test must fail on the code from before this change, so only it can be already met — write its test"]
              elif ($o.fields.quote // "") == "" then .hard += ["line \($o.line): \($o.code) quotes nothing: quote: <file> | <the line of the code from before this change that does it>"]
              else .ops += [$o | .fields = (.fields + {type: "already-done", fix: "design-part"}) | .line as $l | rec_raise($mine) | . + {line: $l}]
                | .quotes += [{line: $o.line, code: $o.code, q: $o.fields.quote}] end
          elif $o.op == "new" then .hard += ["line \($o.line): your test records are made from your tests: write answers, and findings about a SPEC already met"]
          else .ops += [$o] end)
        | holdout([([.quotes[] | "\(.line)\u001f\(.code)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n"))])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    # #2543 (ADR-069): the quote is checked in the code from before this change.
    # One that is not there: that finding is left out with a note, the rest
    # kept (audit E, F14); its SPEC's test is still owed.
    while IFS=$'\x1f' read -r l k q; do
        [[ -n "$k" ]] || continue
        judge_quote_check_v w "$q" "" "${_TA_BASE:-${ZBUILD_REPO_ROOT:-$PWD}}" && continue
        zb_rec_hold_leave "$l" "$k's quote $w (in the code from before this change) — left out"
    done <<< "${_ZB_REC_HOLD_X[0]:-}"
    zb_rec_hold_leave_apply
    return 0
}

# _ta_take <repo> <art> <prompt_file> <tier> — the call's reply, held to its
# rules and written. rc 1 with _TA_TAKE_FAIL its outcome and _TA_TAKE_WHY.
_ta_take() {
    local repo="$1" art="${2%/}" msg
    _TA_TAKE_FAIL="" _TA_TAKE_WHY="" _TA_TAKE_NOTES=""
    _ZB_ABOUT_WHY=""
    _ta_msg_v msg "$art" || { _TA_TAKE_FAIL=broken; _TA_TAKE_WHY="test-author could not read the records it is shown: ${_ZB_ABOUT_WHY:-$art/test-author-output.json}"; return 1; }
    _TA_HOLD_REC="$art/test-author-output.json"
    zb_rec_loop_take "$art/test-author-output.json" "$msg" "{\"by\":\"test-author\",\"prefix\":\"$(_ta_px)\",\"creates\":[\"finding\",\"test\"]}" \
        _ta_hold "$repo" "$art" "$3" "$4" "$_TA_REPLY_FILE" && { _TA_TAKE_NOTES="${_ZB_REC_TAKE_NOTES%$'\n'}"; return 0; }
    _TA_TAKE_FAIL="$_ZB_LOOP_TAKE_FAIL" _TA_TAKE_WHY="$_ZB_LOOP_TAKE_WHY"
    return 1
}

# _ta_done_open_v <var> <art> — the SPECs its open already-done findings are
# about, space separated.
_ta_done_open_v() {
    local -n _tdo="$1"; _tdo=""
    [[ -s "${2%/}/test-author-output.json" ]] || return 0
    _tdo="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and rec_live and .fields.type == "already-done") | .fields.about // empty] | unique | join(" ")' "${2%/}/test-author-output.json" 2>/dev/null)"
}

# _ta_check <design> <repo> <tier> <art> — the validator above. Sets
# _TA_CHECK_OUTCOME when it could not judge (the call's disposition, unusable,
# broken); _TA_CHECK_UNTESTABLE to the SPECs it says no test can prove; and
# _TA_CHECK_OPEN to how many of its findings are open.
_ta_check() {
    local design="$1" repo="$2" tier="$3" art="${4%/}" rec="${4%/}/test-author-output.json" ids="" vids="" view="" specs="" lines="" msg framed rc=0 t f
    _TA_CHECK_OUTCOME="" _TA_CHECK_UNTESTABLE="" _TA_CHECK_NOTDOC="" _TA_CHECK_OPEN=0 _TA_CHECK_RAISED="[]"
    [[ -s "$rec" ]] || return 0
    # The test records it has not judged since their latest change.
    # An answer to one of its findings it has not seen brings it back too, though
    # no test changed (an untestable finding is about a SPEC, ADR-067 §7).
    # A removed test, and a SPEC design removed, that one of its open findings
    # is about are judged too: it closes the finding or raises it again (#2775).
    # A SPEC is asked about when an answer to its finding is unseen, or when
    # design removed it and the check has not judged it since (rec_held, with
    # the part's latest move from design's records). Only those are judged.
    local _ua="" gspecs="" _rm="" gtests="" aspecs=""
    zb_design_load "$design" && _rm="${_ZBD_REMOVED[*]%%$'\t'*}"
    { IFS= read -r ids; IFS= read -r aspecs; IFS= read -r gspecs; IFS= read -r gtests; } < <(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg rm "$_rm" \
        --arg sp " ${_ZBD_SPECS[*]-} " --slurpfile ds "$design" "$ZB_REC_JQ"'. as $d
        | [.records[]? | select(.kind == "test" and (.state == "written" or rec_found_by($d; "validator:")) and (rec_held($d; "validator:") | not))] as $t
        | rec_unseen_about($d; "validator:") as $ua
        | [$rm | split(" ")[] | select(. != "") | . as $i
            | ([$ds[0].records[]? | select(.id == $i)][0] // {id: $i}) | select(rec_found_by($d; "validator:"))
            | select(($ua | index($i)) or (rec_held($d; "validator:") | not)) | $i] as $g
        | ($t | map(.id) | join(" ")),
          ([$ua[] | . as $i | select($sp | contains(" \($i) "))] + $g | join(" ")),
          ($g | join(" ")),
          ([$t[] | select(.state != "written") | .id] | join(" "))' "$rec" 2>/dev/null)
    [[ -n "$ids" || -n "$aspecs" ]] || { _ta_check_count "$rec"; return 0; }
    vids="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and rec_live and ((.fields.check // "") | startswith("validator:"))) | .id] | join(" ")' "$rec" 2>/dev/null)"
    # The check owes a status on each record it judges (as build's: owed, shown in any state).
    # Its own open findings come too, each with test-author's answer to it: the
    # check says whether the answer settles it (ADR-067 §7).
    view="$(zb_rec_render_prompt "$(zb_rec_message engine test-author "$ids${vids:+ $vids}" "$ids" "$rec" 2>/dev/null)" "$rec" 2>/dev/null)"
    zb_design_load "$design" || true
    local sid docs=" "; for sid in ${_ZBD_SPECS[@]+"${_ZBD_SPECS[@]}"}; do
        t=""; acceptance_spec_render_v t "$design" "$sid"
        specs+="- $sid [${_ZBD_TAG[$sid]}]: $t"$'\n'
        [[ "${_ZBD_TAG[$sid]}" == doc ]] && docs+="$sid "
    done
    for sid in $gspecs; do specs+="- $sid: removed from the design"$'\n'; done
    [[ -n "$gspecs$gtests" ]] && specs+=$'\n'"$ZB_CHECK_GONE_RULE"$'\n'
    # Each file's lines: its tagged assertions and its checks with no tag.
    local -a _ul=()
    _ta_unasked_lines_v _ul "$design" "$repo" 2>/dev/null || _ul=()
    for t in $ids; do
        f="$(jq -r --arg i "$t" '.records[] | select(.id == $i) | .fields.file' "$rec" 2>/dev/null)"
        lines+="$t ($f):"$'\n'
        local _l; for _l in ${_ul[@]+"${_ul[@]}"}; do [[ "$_l" == "$f line "* ]] && lines+="  $_l"$'\n'; done
    done
    msg="$(zb_rec_message engine test-author "$ids${vids:+ $vids}${aspecs:+ $aspecs}" "" "$rec" "$design" 2>/dev/null)" || { _TA_CHECK_OUTCOME=broken; return 0; }
    framed="$(stage_prompt_compose_text --fresh "$(_ta_check_own)" \
        "THE SPECS (design's):"$'\n'"${specs:-(none)}"$'\n'"THE DESIGN'S STEPS:"$'\n'"$(_ta_steps_text "$design")"$'\n\n'"YOUR TEST RECORDS:"$'\n'"$view"$'\n\n'"THEIR CHECKS WITH NO TAG:"$'\n'"${lines:-(none)}" \
        "- Do not change any file: you read only."$'\n'"- Answer only, in the form above.")" || { _TA_CHECK_OUTCOME=misconfigured; return 0; }
    _TCK_IDS=" $ids${aspecs:+ $aspecs} " _TCK_SPECS=" ${_ZBD_SPECS[*]-}${gspecs:+ $gspecs} " _TCK_DOCS="$docs" _TCK_TIER="$tier" _TCK_REPO="$repo" _TCK_LEFT="" _TCK_REC="$rec"
    local -x ZBUILD_ROUTE_CALL=check
    zb_rec_call_take "$rec" "$msg" "{\"by\":\"test-author\",\"prefix\":\"$(_ta_px)\",\"creates\":[\"finding\",\"test\"],\"closes\":true}" \
        _tck_hold "$framed" "$tier" > /dev/null 2>&1 || rc=$?
    # What the kept reply raised and left unanswered (#2775).
    _TA_CHECK_RAISED="$_ZB_REC_HOLD_RAISED" _TCK_LEFT="$_ZB_REC_HOLD_UNSAID"
    case "$rc" in
        0) { zb_stage_validator_close "$rec" test-author "validator:" "$_TA_CHECK_RAISED" "$ids $aspecs" "${_TCK_LEFT:-}" \
                && zb_stage_validator_judged "$rec" test-author "validator:" "$_TA_CHECK_RAISED" "$design"; } || _TA_CHECK_OUTCOME=broken
           # Its good verdicts are kept; a test record still unjudged makes the
           # check unusable, and the next check asks for it (ADR-067 §6).
           [[ -z "${_TCK_LEFT:-}" || -n "$_TA_CHECK_OUTCOME" ]] || _TA_CHECK_OUTCOME=unusable ;;
        4) local _rv _rr; _router_rc_classify "$_ZB_REC_TAKE_ASK_RC" _rv _rr 2>/dev/null || true
           _TA_CHECK_OUTCOME="$(router_reason_disposition "${_rr:-router_rc_nonzero}" 2>/dev/null)"; [[ -n "$_TA_CHECK_OUTCOME" ]] || _TA_CHECK_OUTCOME=unavailable ;;
        2) _TA_CHECK_OUTCOME=unusable ;;
        *) _TA_CHECK_OUTCOME=broken ;;
    esac
    _ta_check_count "$rec"
}

# _ta_check_count <records> — _TA_CHECK_OPEN, _TA_CHECK_UNTESTABLE and
# _TA_CHECK_NOTDOC (design's to settle) from its open validator findings, and
# _TA_CHECK_WHY, the reason a round they end gives.
_ta_check_count() {
    local o; o="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and rec_live and ((.fields.check // "") | startswith("validator:")))]
        | def about($c): [.[] | select(.fields.check == $c) | .fields.about // empty] | join(" ");
        "\(length)\u001f\(about("validator:untestable"))\u001f\(about("validator:not-doc"))"' "$1" 2>/dev/null)"
    _TA_CHECK_OPEN="${o%%$'\x1f'*}"; o="${o#*$'\x1f'}"; _TA_CHECK_UNTESTABLE="${o%%$'\x1f'*}"; _TA_CHECK_NOTDOC="${o#*$'\x1f'}"
    [[ "$o" == *$'\x1f'* ]] || _TA_CHECK_NOTDOC=""
    _TA_CHECK_WHY="${_TA_CHECK_NOTDOC%% *} is tagged [doc] but asks for behaviour a test can check — design must settle it"
    [[ -z "$_TA_CHECK_UNTESTABLE" ]] || _TA_CHECK_WHY="${_TA_CHECK_UNTESTABLE%% *} cannot be proven by any test — design must rewrite it"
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
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg ids "$_TCK_IDS" --arg specs "$_TCK_SPECS" --arg docs "${_TCK_DOCS:- }" --slurpfile f "$_tf" "$ZB_REC_JQ$_ZB_REC_HOLD_JQ"'
        # The same claim raised again (audit A2): it stands; a closed
        # or overturned one is never raised again under its id (D-3).
        ([($f[0] // {}).records[]? | select(rec_isfinding and ((.fields.check // "") | startswith("validator:")))]) as $mine
        | reduce .[] as $o ({ops: [], hard: [], soft: [], raised: [], quotes: []};
          # Its status on a test record it finds right (audit A2: no notes).
          if $o.op == "answer" and $o.state == "holds" and ($ids | contains(" \($o.id) ")) then .ops += [$o]
          elif $o.op == "new" and ($o | rec_isfinding) then
            ($o.fields.check // "") as $c | ($o | f_about[0] // "") as $a
            | ($c | IN("untestable", "not-doc")) as $sp
            | if ($c | IN("corresponds", "unasked", "untestable", "not-doc", "sections", "cleanup") | not) then .soft += ["line \($o.line): \($o.code) names no problem the check knows: check: corresponds, unasked, sections, cleanup, untestable or not-doc"]
              elif $c != "not-doc" and ($docs | contains(" \($a) ")) then .soft += ["line \($o.line): \($o.code): \($a) is a doc: it has no test; when it asks for behaviour a test can check, say so: check: not-doc"]
              elif $c == "not-doc" and ($docs | contains(" \($a) ") | not) then .soft += ["line \($o.line): \($o.code) is not-doc: about a SPEC tagged [doc]: about: <its id>"]
              elif $c == "untestable" and ($specs | contains(" \($a) ") | not) then .soft += ["line \($o.line): \($o.code) is untestable: about the SPEC no test can prove: about: <its id>"]
              elif ($sp | not) and ($ids | contains(" \($a) ") | not) then .soft += ["line \($o.line): \($o.code) is about \($a): a finding is about one of the test records shown: about: <its id>"]
              elif ($o.text | test("ACCEPTED IF:"; "i") | not) then .soft += ["line \($o.line): \($o.code) says no ACCEPTED IF: say what must be true for it to be accepted"]
              elif ($sp | not) and (($o.fields.quote // "") == "") then .soft += ["line \($o.line): \($o.code) quotes nothing: quote: <file> | <the line>"]
              # The kind to fix: design for a SPEC no test can prove or no doc, else the test.
              else ($o | .fields = (.fields + {type: "own-check", check: "validator:\($c)", fix: (if $sp then "design-part" else "test" end)})) as $n
                | .ops += [$n | rec_raise($mine) | . + {line: $o.line}]
                | .raised += [{about: $a, check: "validator:\($c)", claim: ($n | f_claim), line: $o.line}]
                | if ($sp | not) then .quotes += [{code: $o.code, q: $o.fields.quote, line: $o.line}] else . end end
          else .hard += ["line \($o.line): the check states holds on a test record it finds right or raises a finding about one; nothing else"] end)
        | def left($ops; $rz): [$ids | split(" ")[] | select(. != "") | select(. as $i | (($ops | any(.id == $i)) or ($rz | any(.about == $i))) | not)] | join(" ");
        holdout([([.raised[] | del(.line)] | tojson),
            ([.quotes[] | "\(.code)\u001f\(.line)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n")), left(.ops; .raised), (. | tojson)])
        ' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    _ZB_REC_HOLD_RAISED="${_ZB_REC_HOLD_X[0]:-[]}" _ZB_REC_HOLD_UNSAID="${_ZB_REC_HOLD_X[2]:-}"
    # ADR-067 §6: a finding whose quote is not there is left out; it costs only its own item.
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
              ([$ids | split(" ")[] | select(. != "") | select(. as $i | (($ops | any(.id == $i)) or ($rz | any(.about == $i))) | not)] | join(" "))' \
            <<< "${_ZB_REC_HOLD_X[3]}" 2>/dev/null)" || return 2
        { IFS= read -r _ZB_REC_HOLD_OPS; IFS= read -r _ZB_REC_HOLD_RAISED; IFS= read -r _ZB_REC_HOLD_UNSAID; } <<< "$_f"
    fi
    [[ -z "$_ZB_REC_HOLD_UNSAID" ]] || _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$_ZB_REC_HOLD_UNSAID: no answer — holds, or a finding about it"
    return 0
}

# _ta_check_own — the check call's own part, with the shared trace rule (ADR-069).
_ta_check_own() {
    local _tr="" _rf=""; zb_record_form_v _rf
    declare -F zb_trace_rule_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh" 2>/dev/null
    zb_trace_rule_v _tr "a SPEC or a design step's change" "a design part"
    cat <<'EOF'
Your job: judge each test record — a test file and the SPECs
it proves. Open the file. Each assertion tagged with a SPEC must test what that
SPEC demands: its When, and each of its Thens, a check that fails when the code
does not do it — never one that passes whatever the code does, and never one
that tests something else. A check with no tag must test what a SPEC or a design
step asks for (a line changed for what a step changes is asked for by that step;
a line that only checks a tagged test's own setup happened is part of that test).
A line in a helper that a tagged assertion calls traces to that assertion's SPEC.
A test aimed at the right thing but narrower than the part — fewer of its
cases, a weaker check — does not do that part: it does not correspond, and the
finding says what it leaves out. One that checks more than its SPEC's parts
does not correspond either, and the finding says what it checks beyond them;
the case where its condition is false and the values at its boundaries are part of it.

Answer each test record, by its id, one block each, a blank line after each:
<its id>: holds — <why it holds>
or, for each thing wrong with it, a finding about it:
TACHCK: open — <what is wrong> — ACCEPTED IF: <what must be true for it to be accepted>
check: <corresponds for an assertion that does not test what its SPEC demands, unasked for a check no SPEC and no step asks for, sections for a test not laid out in its sections (# Given, # When, # Then), cleanup for a test that changes something outside its own sandbox and does not put it back>
about: <its id>
quote: <the file> | <the line, copied as it is>

When a SPEC is something no test could prove — no test could observe it — it is
design's to rewrite:
TACHCK: open — <the SPEC's id> cannot be proven by a test: <why> — ACCEPTED IF: <what the SPEC must say for a test to observe it>
check: untestable
about: <the SPEC's id>

A SPEC tagged [doc] is a change to a doc: it has no test, and no finding asks for one. Judge whether it is a doc: one that asks for behaviour a test can check is design's to settle:
TACHCK: open — <the SPEC's id> is not a doc: <the behaviour a test can check> — ACCEPTED IF: <what the SPEC must say>
check: not-doc
about: <the SPEC's id>
EOF
    printf '\n%s\n\n%s\n' "$_rf" "$_tr"
}
