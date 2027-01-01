#!/usr/bin/env bash
# plugins/tool/test/lib/records.sh — test's failures as records in its own
# records file (#2677 R1/R3/R5, ADR-077): one finding per failing check, and
# one per finding of test's own checks. Test alone changes them: a check that
# passes again is closed, one that fails again is a new record (D-3).
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZBUILD_TEST_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_TEST_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-file.sh"
# shellcheck source=../../../../scripts/lib/record-render.sh
declare -F zb_rec_status_line >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
# shellcheck source=../../../../scripts/lib/stage-record-answers.sh
[[ -n "${_ZB_FIX_KINDS_JQ:-}" ]] || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"
# shellcheck source=../../../../scripts/lib/item-ids.sh
declare -F zb_id_prefix_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/item-ids.sh"
# build's change records and test-author's test records, read with their own
# readers (decided with the user 2026-12-07).
# shellcheck source=../../../../scripts/lib/stage-readers.sh
declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"
zb_reader_load change; zb_reader_load test; zb_reader_load issue-text

# _test_records_write <stage> <artifact_dir> <result_json> — the try's failures
# (the result's data.failures, and _TEST_FP_FINDINGS / _TEST_SLOW_FINDINGS
# with the file each is about in _TEST_FP_FILES / _TEST_SLOW_FILES) set against
# <artifact_dir>/test-output.json in one write. Each failure is one record,
# matched by its file (or id), its check and, for a check text a file prints more than
# once, which of them it is: one no record holds is new; one held keeps its id
# and its why (quote) is the current one; a closed one is raised anew. A record
# closes only when its check is seen to pass: its file ran to its end (printed
# its own tally) without it, or its file ran and passed (_TEST_PASSED) in
# any run, or did not fail in a run of the whole suite, with no group aborted; only a suite that ran to its end (pass or
# fail) closes any, and an own check's record only when that check measured its
# file (_TEST_FP_CHECKED, _TEST_SLOW_TIMED). A file failing with no failing check is one
# record (the check "the file"), whatever its reason says. Each names the
# kinds that may fix it (#2677 step 4; audit A2): a failing check and a far
# slower file test and change, so both creators are shown it; it is about one
# record, the test record of its file, else the change record of a file it
# points at, else none. Its files are the file and those it points at. Each
# problem the acceptance check reports (_TEST_AG: who fixes it, its id, its
# kind, why) is one record about that id (a file name: its change record),
# closed only on a try the check ran on (_TEST_AG_RAN=1). Rc of the write; a
# try with nothing to change writes nothing.
_test_records_write() {
    local stage="$1" art="$2" out="$3" rec="$2/test-output.json" ops _i
    local own="" fpchk="" slowtimed="" _f; local -a cur=(--arg cur '{}')
    # Its ids start with the prefix of the stage it writes for (ADR-054).
    local _tsf="" _tpx=""; zb_stage_file_of_v _tsf "$stage"; zb_id_prefix_v _tpx "$_tsf"
    # A records file test cannot read as one (a folder, unreadable, empty) is
    # the library's to name: given to the write as it is, which refuses it.
    if [[ -e "$rec" && ( ! -f "$rec" || ! -r "$rec" || ! -s "$rec" ) ]]; then
        zb_rec_apply "$rec" "$stage" "[]" > /dev/null; return
    fi
    # A group of tests that aborted (the runner says total: ABORTED, at the
    # end of the output, which the log keeps): its files never ran.
    local aborted=0 _ol="" _ab=$'\ntotal: ABORTED'
    [[ -r "$art/test-output.log" ]] && IFS= read -r -d '' _ol < "$art/test-output.log"
    [[ $'\n'"$_ol" == *"$_ab"* ]] && aborted=1
    local read=0
    [[ -s "$rec" ]] && { cur=(--rawfile cur "$rec"); read=1; }
    # The files each own check measured this try: only those close its records.
    for _f in ${_TEST_FP_CHECKED[@]+"${_TEST_FP_CHECKED[@]}"}; do fpchk+="$_f"$'\x1f'; done
    for _f in ${_TEST_SLOW_TIMED[@]+"${_TEST_SLOW_TIMED[@]}"}; do slowtimed+="$_f"$'\x1f'; done
    # The files that ran and passed this try (_TEST_PASSED): each closes its findings, in any run.
    local passedf=""; for _f in ${_TEST_PASSED[@]+"${_TEST_PASSED[@]}"}; do passedf+="$_f"$'\x1f'; done
    # The acceptance check's problems, one a line: <who fixes> US <id> US <kind> US <why>.
    local ag="" _a
    for _a in ${_TEST_AG[@]+"${_TEST_AG[@]}"}; do ag+="$_a"$'\n'; done
    local agskip=""; for _a in ${_TEST_AG_UNMEASURED[@]+"${_TEST_AG_UNMEASURED[@]}"}; do agskip+="$_a"$'\x1f'; done
    # The own checks' findings, one per line: <check-number> US <file> US <text>.
    for _i in "${!_TEST_FP_FINDINGS[@]}"; do
        own+="1"$'\x1f'"${_TEST_FP_FILES[$_i]:-${_TEST_FP_FINDINGS[$_i]%% *}}"$'\x1f'"${_TEST_FP_FINDINGS[$_i]}"$'\n'
    done
    for _i in "${!_TEST_SLOW_FINDINGS[@]}"; do
        own+="2"$'\x1f'"${_TEST_SLOW_FILES[$_i]:-${_TEST_SLOW_FINDINGS[$_i]%% *}}"$'\x1f'"${_TEST_SLOW_FINDINGS[$_i]}"$'\n'
    done
    # The other stages' records (test records name their file, change records
    # theirs): what a failure is about. Read by the same jq.
    # Only those the input index names (audit B: F29).
    # One that cannot be read stops the write, named (a file it cannot use,
    # rc 2): never read as no records, so a failure is never about nothing.
    local -a oth=() _ofs=(); local _o _n=0
    zb_stage_index_records_v _ofs "$art" || { printf 'record-file: %s\n' "$_ZB_ABOUT_WHY" >&2; return 2; }
    for _o in ${_ofs[@]+"${_ofs[@]}"}; do
        [[ "$_o" != "$rec" ]] || continue
        [[ -r "$_o" ]] || { printf 'record-file: the records file %s cannot be read\n' "$_o" >&2; return 2; }
        oth+=(--rawfile "o$_n" "$_o" --arg "p$_n" "$_o"); _n=$((_n + 1))
    done
    # #2677 R2: the kinds test states its status on (its manifest's answers:), and
    # their closed states, from the kinds' rules (named inputs, ZB_REC_RULES_ARGS).
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -nrc --argjson no "$_n" "${oth[@]+"${oth[@]}"}" --slurpfile res "$out" \
        --arg pre "$_tpx" --arg log "$art/test-output.log" \
        --arg own "$own" --arg fpchk "$fpchk" --arg slowtimed "$slowtimed" --arg passedf "$passedf" --arg read "$read" --arg aborted "$aborted" --arg ag "$ag" --arg agran "${_TEST_AG_RAN:-0}" --arg agskip "$agskip" "${cur[@]}" "$ZB_REC_JQ$_ZB_REC_JQ_BASE$_ZB_FIX_KINDS_JQ$ZB_CHANGE_JQ$ZB_TEST_JQ$ZB_ISSUE_TEXT_JQ"'
      ([range(0; $no) | . as $i | store($ARGS.named["o\($i)"])
        | if . != null then . else "record-file: the records file \($ARGS.named["p\($i)"]) cannot be read\n" | halt_error(7) end
        | (.records // [])[] | objects]) as $oth
      # The answers in the other files: a fixed one to a finding still found is judged here (ADR-077 §5.2).
      | ([range(0; $no) | store($ARGS.named["o\(.)"]) | (.answers // [])[] | objects]) as $othans
      # The one record a failure is about (audit A2): the id the acceptance
      # check names, else the test record of its file, else the change record
      # of what it points at, else the issue'"'"'s current text: never none (D-3,
      # decided with the user 2026-12-15). It names every
      # kind that may fix it (fix: test change for a failing check; decided
      # with the user 2026-12-11), so each kind'"'"'s creators are shown it.
      # A record not in its kind'"'"'s closed states first: a file'"'"'s live record, not one it once had.
      | def notclosed: . as $r | (($ARGS.named["zbr_\($r.kind)"][0].closed // []) | index($r.state)) == null;
        def aboutx($k; $fs): (if $k == "test" then [$oth[] | select(ts and ((.fields.file // "") as $f | $fs | index($f)))]
            else [$oth[] | select(ch and any((.fields.files // [])[]; . as $x | $fs | index($x)))] end)
            | [(.[] | select(notclosed)), (.[] | select(notclosed | not))] | map(.id);
        def isid: test("^[A-Z][A-Z0-9]{2,7}-[0-9]+$");
        # Its own file first, then what it points at (ADR-077 §6).
        def aboutof: ([(.ids // [])[] | select(isid)][0]) // aboutx("test"; [.file // empty])[0] // aboutx("test"; .files // [])[0] // aboutx("change"; .files // [])[0]
          // ([$oth[] | select(it_current) | .id] | last);
      def code: split("/") | last | sub("\\.[^.]*$"; "") | sub("-test$"; "") | ascii_upcase | gsub("[^A-Z0-9]"; "")
        | (if test("^[A-Z]") then . else "T" + . end) | length as $n | (. + "XX")[0:([$n, 3] | max | [., 4] | min)];
      ["an assertion file changed after its tests were written", "a test file far slower than the rest"] as $owncheck
      | ($res[0].data // {}) as $d
      # Only a suite that ran to its end shows a check passing.
      | (($res[0].outcome // "") | IN("pass", "fail")) as $done
      | ((($d.run_mode // "full") | IN("full", "targeted+full", "reused")) and $aborted != "1") as $whole
      | ($d.failures // []) as $fails
      | ($fails | map({key: .file, value: .}) | from_entries) as $failing
      # Each failure: {file, check, about, quote}; a check text printed again in
      # its file is told apart by its count ("<check> [2]").
      | [ ($fails[] | . as $x
           | if ((.checks // []) | length) > 0
             then reduce .checks[] as $c ({n: {}, l: []};
                    .n[$c.check] += 1 | .l += [{type: "failing-check", file: $x.file, files: ([$x.file] + ($x.points_at // [])), quote: ($c.detail // ""), fix: ["test", "code"],
                      check: (if .n[$c.check] > 1 then "\($c.check) [\(.n[$c.check])]" else $c.check end)}]) | .l[]
             else {type: "failing-check", file: .file, check: "the file", files: ([.file] + (.points_at // [])), quote: (.reason // ""), fix: ["test", "code"]} end),
          ($own | split("\n")[] | select(. != "") | split("\u001f")
           | {type: "own-check", file: .[1], check: $owncheck[(.[0] | tonumber) - 1], files: [.[1]], quote: .[2],
              fix: (if .[0] == "2" then ["test", "code"] else ["code"] end)}),
          ($ag | split("\n")[] | select(. != "") | split("\u001f")
           | {type: "acceptance", file: .[1], check: "acceptance: \(.[2])", text: "\(.[1]): \(.[2] | gsub("_"; " "))", ids: [.[1]],
              # A name that is no record id is a file: kept as its files.
              files: (if (.[1] | test("^[A-Z][A-Z0-9]{2,7}-[0-9]+$")) then null else [.[1]] end), quote: (.[3] // ""),
              fix: (.[0] | split(" ") | map(select(. != ""))), source: "acceptance"}) ] as $want0
      # One per claim: its file and check, their spaces aside (rec_qnorm, as f_claim reads a quote).
      | (reduce $want0[] as $w ({k: {}, l: []}; ("\($w.file) | \($w.check)" | rec_qnorm) as $k
          | if .k[$k] then . else .k[$k] = true | .l += [$w] end) | .l) as $want
      | [$want[] | . + {about: aboutof, fixk: (.fix | fixkinds | join(" "))}] as $wantx
      # A file that is not a records file is the library'"'"'s to name: read as
      # none here, the write then refuses it, saying why.
      | ($cur | fromjson? // null) as $doc
      # #2754: a file with only its verdict has no records part yet: none.
      | ($read == "1" and ($doc == null or ($doc | type) != "object" or (($doc.records // []) | type) != "array")) as $bad
      | (if $bad then [] else [($doc // {}).records // [] | .[] | objects] end) as $have
      | def fileof: ((.fields | objects | .files | arrays | .[0]) // (.fields | objects | .about)) // "";
        def checkof: (.fields | objects | .check) // "";
        # One finding per failure: its claim (audit A2, f_same: its type,
        # record, kinds and quote, the file and the check; never why it
        # failed) matched against its own findings, as every stage matches.
        def newop: {op: "new", kind: rec_findkind, code: ($pre + (.file | code)),
              text: (.text // "\(.file) fails\(if .check == "the file" then "" else ": \(.check)" end)"),
              fields: ({type: .type, check: .check, fix: .fixk, quote: "\(.file) | \(.check)", log: $log}
                       + (if .about then {about: .about} else {} end) + (if .files then {files: .files} else {} end)
                       + (if .quote != "" then {failure: .quote} else {} end) + (if .source then {source: .source} else {} end))};
      [$have[] | select(rec_isfinding)] as $mine
      | [$wantx[] | {w: ., n: newop} | . + {r: (.n | f_same($mine))}] as $match
      | [$match[] | .r.id // empty] as $kept
      # A live one whose quote (its file and check) a new claim now holds is
      # replaced by it: one finding per failure (as a repository check replaces).
      | [$match[] | select(.r == null) | .n.fields.quote] as $requoted
      | def seenpass: fileof as $f | checkof as $c | $failing[$f] as $x
          | if ((.fields | objects | .source) // "") == "acceptance"
            then $agran == "1" and (($agskip | split("\u001f")) as $sk | ($sk | index("*")) == null and ($sk | index($f)) == null)
            elif ($done | not) then false
            elif $c == $owncheck[0] then ($fpchk | split("\u001f") | index($f)) != null
            elif $c == $owncheck[1] then ($slowtimed | split("\u001f") | index($f)) != null
            elif $x == null then $whole or ($aborted != "1" and (($passedf | split("\u001f")) | index($f)) != null)
            else ($x.finished == true) end;
      [ ($match[] | .w as $w | .r as $r
          # A closed or overturned one is never matched: a new record (audit A2, D-3).
          | if $r == null then .n
            else (.n | rec_raise($mine)),
                 (if $w.quote != "" and ($r.fields.failure // "") != $w.quote then {op: "field", id: $r.id, field: "failure", value: $w.quote} else empty end),
                 # Still found though answered fixed: the answer is wrong, so it moves (voiding it) and waits on its fixer again.
                 ($r | rec_lastmove as $lm | select(any($othans[]; .id == $r.id and .of == $r.born and .state == "fixed" and rec_current($lm)))
                  | {op: "move", id: .id, to: (if .state == "open" then "confirmed" else "open" end), at: .state}) end),
        ($mine[] | select(rec_live) | . as $h | select($kept | index($h.id) | not)
          | select(seenpass or (($requoted | index($h | rec_quote)) != null))
          | {op: "move", id: .id, to: rec_closeto, at: .state}),
        # Its status on each open test and change once the suite ran to its
        # end: holds, unless a failing check of this try is about it — its
        # about names it, so that finding is its status (ADR-077 §6); once for
        # each move of it.
        (if $done and $whole and ($bad | not) then
           ({test: $zbr_test[0].closed, change: $zbr_change[0].closed}) as $closed
           | [$wantx[] | .about | strings] as $abouted
           | (($doc // {}).answers // []) as $ans
           | $oth[] | select(ts or ch) | . as $r
           | select(($closed[.kind] | index($r.state)) == null and ($abouted | index($r.id)) == null)
           | rec_lastmove as $lm
           | select(any($ans[]; .id == $r.id and .of == $r.born and rec_current($lm) and .state == "holds") | not)
           | {op: "answer", id: .id, kind: .kind, state: "holds", seen: .state, of: .born, after: ($lm | rec_at_commit),
              text: "the suite ran to its end and no check about it failed"}
         else empty end) ]
      # A file that is no records file is still given to the write, which
      # refuses it: never taken as nothing to change.
      | if $bad then "BAD \(tojson)" else tojson end')" || { _n=$?; (( _n == 7 )) && return 2
        # #2754: the result is the records file; one jq cannot read is the library's to refuse.
        [[ "$out" != "$rec" ]] || zb_rec_apply "$rec" "$stage" "[]" > /dev/null || return; return 3; }
    if [[ "$ops" == "BAD "* ]]; then ops="${ops#BAD }"
    elif [[ "$ops" == "[]" ]]; then return 0; fi
    zb_rec_apply "$rec" "$stage" "$ops" > /dev/null
}
