#!/usr/bin/env bash
# plugins/tool/test/lib/records.sh — test's failures as records in its own
# records file (#2677 R1/R3/R5, ADR-077): one finding per failing check, and
# one per finding of test's own checks. Test alone changes them: a check that
# passes again is closed, one that fails again is reopened under its id.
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
[[ -n "${_TEST_ID_PREFIX:-}" ]] || { _TEST_ID_PREFIX=""; zb_id_prefix_v _TEST_ID_PREFIX "${BASH_SOURCE[0]%/*}/../manifest.yaml"; }
# build's change records and test-author's test records, read with their own
# readers (decided with the user 2026-12-07).
# shellcheck source=../../../../scripts/lib/stage-readers.sh
declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"
zb_reader_load change; zb_reader_load test

# _test_records_write <stage> <artifact_dir> <result_json> — the try's failures
# (the result's data.failures, and _TEST_FP_FINDINGS / _TEST_SLOW_FINDINGS
# with the file each is about in _TEST_FP_FILES / _TEST_SLOW_FILES) set against
# <artifact_dir>/test-records.json in one write. Each failure is one record,
# matched by its file (or id), its check and, for a check text a file prints more than
# once, which of them it is: one no record holds is new; one held keeps its id
# and its why (quote) is the current one; a closed one is reopened. A record
# closes only when its check is seen to pass: its file ran to its end (printed
# its own tally) without it, or its file did not
# fail in a run of the whole suite with no group aborted; only a suite that ran to its end (pass or
# fail) closes any, and an own check's record only when that check measured its
# file (_TEST_FP_CHECKED, _TEST_SLOW_TIMED). A file failing with no failing check is one
# record (the check "the file"), whatever its reason says. Each names the
# kinds that must change and the records it is about (#2677 step 4): a failing
# check is about the test (the test records of its file) and the change (the
# change records of the files it points at), so their creators are shown it; a
# far slower file the test or the change; its files are the file and those it
# points at. Each problem the acceptance check reports (_TEST_AG: who fixes it,
# its id, its kind, why) is one record about that id,
# closed only on a try the check ran on (_TEST_AG_RAN=1). Rc of the write; a
# try with nothing to change writes nothing.
_test_records_write() {
    local stage="$1" art="$2" out="$3" rec="$2/test-records.json" ops _i
    local own="" fpchk="" slowtimed="" _f; local -a cur=(--arg cur '{}')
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
    local -a oth=(); local _o _n=0
    for _o in "$art"/*-records.json; do
        [[ -f "$_o" && -r "$_o" && -s "$_o" && "$_o" != "$rec" ]] || continue
        oth+=(--rawfile "o$_n" "$_o"); _n=$((_n + 1))
    done
    # #2677 R2: the kinds test states its status on (its manifest's sees:), and
    # their closed states, from the kinds' rules.
    ops="$(jq -nrc --argjson no "$_n" "${oth[@]+"${oth[@]}"}" --slurpfile res "$out" \
        --slurpfile kt "$_ZB_REC_RULES/test.json" --slurpfile kc "$_ZB_REC_RULES/change.json" --arg pre "$_TEST_ID_PREFIX" --arg log "$art/test-output.log" \
        --arg own "$own" --arg fpchk "$fpchk" --arg slowtimed "$slowtimed" --arg read "$read" --arg aborted "$aborted" --arg ag "$ag" --arg agran "${_TEST_AG_RAN:-0}" --arg agskip "$agskip" "${cur[@]}" "$ZB_REC_LASTMOVE_JQ$_ZB_FIX_KINDS_JQ$ZB_CHANGE_JQ$ZB_TEST_JQ"'
      ([range(0; $no) | $ARGS.named["o\(.)"] | fromjson? // empty | objects | (.records // [])[] | objects]) as $oth
      # The records a failure is about (audit D5/F22, A2: one finding each,
      # never none): for each kind that may fix it, the records of that kind
      # for its files, else the first live one of the run of that kind, else
      # the first live record of the run, that kind still the one to fix
      # (#2677 step 4: every kind that may fix it is shown it). With none at
      # all, the write is refused: a failure is never dropped.
      | def aboutx($k; $fs): if $k == "test" then [$oth[] | select(ts and ((.fields.file // "") as $f | $fs | index($f))) | .id]
            else [$oth[] | select(ch and any((.fields.files // [])[]; . as $x | $fs | index($x))) | .id] end;
        # A name that is a record id (the acceptance check names design
        # parts) is itself; a file, its records.
        def entries($ks; $fs):
          [$oth[] | select((ts or ch) and (.state | IN("removed", "done") | not)) | {about: .id, fix: (if ts then "test" else "change" end)}] as $live
          | [$fs[] | select(test("^[A-Z][A-Z0-9]{2,7}-[0-9]+$"))] as $ids
          | reduce ($ks[] as $k | ($ids + aboutx($k; $fs)) as $a
                | if ($a | length) > 0 then $a[] | {about: ., fix: $k}
                  else {about: (([$live[] | select(.fix == $k)][0] // $live[0]).about), fix: $k} end) as $e
              ([]; if index([$e]) then . else . + [$e] end);
      def code: split("/") | last | sub("\\.[^.]*$"; "") | sub("-test$"; "") | ascii_upcase | gsub("[^A-Z0-9]"; "")
        | (if test("^[A-Z]") then . else "T" + . end) | length as $n | (. + "XX")[0:([$n, 3] | max | [., 4] | min)];
      ["an assertion file changed after its tests were written", "a test file far slower than the rest"] as $owncheck
      | ($res[0].data // {}) as $d
      # Only a suite that ran to its end shows a check passing.
      | (($res[0].outcome // "") | IN("pass", "fail")) as $done
      | ((($d.run_mode // "full") | IN("full", "targeted+full")) and $aborted != "1") as $whole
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
              fix: (if .[0] == "2" then ["code", "test"] else ["code"] end)}),
          ($ag | split("\n")[] | select(. != "") | split("\u001f")
           | {type: "acceptance", file: .[1], check: "acceptance: \(.[2])", text: "\(.[1]): \(.[2] | gsub("_"; " "))", ids: [.[1]], quote: (.[3] // ""),
              fix: (.[0] | split(" ") | map(select(. != ""))), source: "acceptance"}) ] as $want0
      | (reduce $want0[] as $w ({k: {}, l: []}; ([$w.file, $w.check] | tojson) as $k
          | if .k[$k] then . else .k[$k] = true | .l += [$w] end) | .l) as $want
      # One finding for each record a failure is about: its claim, the file,
      # the check, the record and the kind to fix (never why it failed).
      | [$want[] | . as $w | entries(.fix | fixkinds; .files // .ids // [])[] | $w + {about, fixk: .fix}] as $wantx
      | ($wantx | map({key: ([.file, .check, .about, .fixk] | tojson), value: true}) | from_entries) as $wanted
      # A file that is not a records file is the library'"'"'s to name: read as
      # none here, the write then refuses it, saying why.
      | ($cur | fromjson? // null) as $doc
      | ($read == "1" and ($doc == null or ($doc | type) != "object" or ($doc.records | type) != "array")) as $bad
      | (if $bad then [] else [($doc // {}).records // [] | .[] | objects] end) as $have
      | def fileof: ((.fields | objects | .files | arrays | .[0]) // (.fields | objects | .about)) // "";
        def checkof: (.fields | objects | .check) // "";
        def key: [fileof, checkof, ((.fields | objects | .about) // null), ((.fields | objects | .fix) // null)] | tojson;
      ([$have[] | select(.state != "overturned")] | map({key: key, value: .}) | from_entries) as $by
      | def seenpass: fileof as $f | checkof as $c | $failing[$f] as $x
          | if ((.fields | objects | .source) // "") == "acceptance"
            then $agran == "1" and (($agskip | split("\u001f")) as $sk | ($sk | index("*")) == null and ($sk | index($f)) == null)
            elif ($done | not) then false
            elif $c == $owncheck[0] then ($fpchk | split("\u001f") | index($f)) != null
            elif $c == $owncheck[1] then ($slowtimed | split("\u001f") | index($f)) != null
            elif $x == null then $whole
            else ($x.finished == true) end;
      [ ($wantx[] | . as $w | $by[[.file, .check, .about, .fixk] | tojson] as $r
          | (.text // "\(.file) fails\(if .check == "the file" then "" else ": \(.check)" end)") as $tx
          # Its quote is the file and the check; why it failed is its failure.
          | if $r == null then {op: "new", kind: "finding", code: ($pre + (.file | code)), text: $tx,
                                 fields: ({type: .type, check: .check, fix: .fixk, quote: "\(.file) | \(.check)", log: $log}
                                          + (if .about then {about: .about} else {} end) + (if .files then {files: .files} else {} end)
                                          + (if .quote != "" then {failure: .quote} else {} end) + (if .source then {source: .source} else {} end))}
            # A closed one reopens; one overturned is never raised again under its id (audit A2).
            else (if $r.state == "closed" then {op: "move", id: $r.id, to: "open", at: "closed"} else empty end),
                 (if $w.quote != "" and ($r.fields.failure // "") != $w.quote then {op: "field", id: $r.id, field: "failure", value: $w.quote} else empty end) end),
        ($have[] | select(.state != "closed" and .state != "overturned") | select($wanted[key] | not) | select(seenpass)
          | {op: "move", id: .id, to: "closed", at: .state}),
        # Its status on each open test and change once the suite ran to its
        # end: holds, unless a failing check of this try is about it (that
        # finding is its status); once for each move of it.
        (if $done and $whole and ($bad | not) then
           ({test: $kt[0].closed, change: $kc[0].closed}) as $closed
           | [$want[] | (.files // .ids // []) as $fs | (aboutx("test"; $fs) + aboutx("change"; $fs))[]] as $abouted
           | (($doc // {}).answers // []) as $ans
           | $oth[] | select(ts or ch) | . as $r
           | select(($closed[.kind] | index($r.state)) == null and ($abouted | index($r.id)) == null)
           | rec_lastmove as $lm
           | select(any($ans[]; .id == $r.id and .of == $r.born and .after == $lm and .state == "holds") | not)
           | {op: "answer", id: .id, kind: .kind, state: "holds", seen: .state, of: .born, after: $lm,
              text: "the suite ran to its end and no check about it failed"}
         else empty end) ]
      # A file that is no records file is still given to the write, which
      # refuses it: never taken as nothing to change.
      | if $bad then "BAD \(tojson)" else tojson end')" || return 3
    if [[ "$ops" == "BAD "* ]]; then ops="${ops#BAD }"
    elif [[ "$ops" == "[]" ]]; then return 0; fi
    zb_rec_apply "$rec" "$stage" "$ops" > /dev/null
}
