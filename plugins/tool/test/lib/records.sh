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
# shellcheck source=../../../../scripts/lib/item-ids.sh
declare -F zb_id_prefix_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/item-ids.sh"
[[ -n "${_TEST_ID_PREFIX:-}" ]] || { _TEST_ID_PREFIX=""; zb_id_prefix_v _TEST_ID_PREFIX "${BASH_SOURCE[0]%/*}/../manifest.yaml"; }

# _test_records_write <stage> <artifact_dir> <result_json> — the try's failures
# (the result's data.failures, and _TEST_FP_FINDINGS / _TEST_SLOW_FINDINGS
# with the file each is about in _TEST_FP_FILES / _TEST_SLOW_FILES) set against
# <artifact_dir>/test-records.json in one write. Each failure is one record,
# matched by its file, its check and, for a check text a file prints more than
# once, which of them it is: one no record holds is new; one held keeps its id
# and its why (quote) is the current one; a closed one is reopened. A record
# closes only when its check is seen to pass: its file ran to its end without
# it (a file that timed out keeps its checks' records), or its file did not
# fail in a run of the whole suite; only a suite that ran to its end (pass or
# fail) closes any, and an own check's record only when that check measured
# something (_TEST_FP_FOUND, _TEST_SLOW_MEASURED). A file failing with no failing check is one
# record (the check "the file"), whatever its reason says. Rc of the write; a
# try with nothing to change writes nothing.
_test_records_write() {
    local stage="$1" art="$2" out="$3" rec="$2/test-records.json" ops _i
    local own=""; local -a cur=(--arg cur '{}')
    [[ -s "$rec" ]] && cur=(--rawfile cur "$rec")
    # The own checks' findings, one per line: <check-number> US <file> US <text>.
    for _i in "${!_TEST_FP_FINDINGS[@]}"; do
        own+="1"$'\x1f'"${_TEST_FP_FILES[$_i]:-${_TEST_FP_FINDINGS[$_i]%% *}}"$'\x1f'"${_TEST_FP_FINDINGS[$_i]}"$'\n'
    done
    for _i in "${!_TEST_SLOW_FINDINGS[@]}"; do
        own+="2"$'\x1f'"${_TEST_SLOW_FILES[$_i]:-${_TEST_SLOW_FINDINGS[$_i]%% *}}"$'\x1f'"${_TEST_SLOW_FINDINGS[$_i]}"$'\n'
    done
    ops="$(jq -nrc --slurpfile res "$out" --arg pre "$_TEST_ID_PREFIX" --arg log "$art/test-output.log" \
        --arg own "$own" --arg fpran "${_TEST_FP_FOUND:-0}" --arg slowran "${_TEST_SLOW_MEASURED:-0}" "${cur[@]}" '
      def code: split("/") | last | sub("\\.[^.]*$"; "") | sub("-test$"; "") | ascii_upcase | gsub("[^A-Z0-9]"; "")
        | (if test("^[A-Z]") then . else "T" + . end) | length as $n | (. + "XX")[0:([$n, 3] | max | [., 4] | min)];
      ["an assertion file changed after its tests were written", "a test file far slower than the rest"] as $owncheck
      | ($res[0].data // {}) as $d
      # Only a suite that ran to its end shows a check passing.
      | (($res[0].outcome // "") | IN("pass", "fail")) as $done
      | (($d.run_mode // "full") | IN("full", "targeted+full")) as $whole
      | ($d.failures // []) as $fails
      | ($fails | map({key: .file, value: .}) | from_entries) as $failing
      # Each failure: {file, check, about, quote}; a check text printed again in
      # its file is told apart by its count ("<check> [2]").
      | [ ($fails[] | . as $x
           | if ((.checks // []) | length) > 0
             then reduce .checks[] as $c ({n: {}, l: []};
                    .n[$c.check] += 1 | .l += [{file: $x.file, about: ([$x.file] + ($x.points_at // [])), quote: ($c.detail // ""),
                      check: (if .n[$c.check] > 1 then "\($c.check) [\(.n[$c.check])]" else $c.check end)}]) | .l[]
             else {file: .file, check: "the file", about: ([.file] + (.points_at // [])), quote: (.reason // "")} end),
          ($own | split("\n")[] | select(. != "") | split("\u001f")
           | {file: .[1], check: $owncheck[(.[0] | tonumber) - 1], about: [.[1]], quote: .[2]}) ] as $want0
      | (reduce $want0[] as $w ({k: {}, l: []}; ([$w.file, $w.check] | tojson) as $k
          | if .k[$k] then . else .k[$k] = true | .l += [$w] end) | .l) as $want
      | ($want | map({key: ([.file, .check] | tojson), value: true}) | from_entries) as $wanted
      # A file that is not a records file is the library'"'"'s to name: read as
      # none here, the write then refuses it, saying why.
      | ($cur | fromjson? // null) as $doc
      | ($doc != null and ($cur | length) > 2 and (($doc | type) != "object" or ($doc.records | type) != "array")) as $bad
      | (if $bad then [] else [($doc // {}).records // [] | .[] | objects] end) as $have
      | def fileof: (.fields | objects | .about | arrays | .[0]) // "";
        def checkof: (.fields | objects | .check) // "";
        def key: [fileof, checkof] | tojson;
      ($have | map({key: key, value: .}) | from_entries) as $by
      | def seenpass: fileof as $f | checkof as $c | $failing[$f] as $x
          | if ($done | not) then false
            elif $c == $owncheck[0] then $fpran == "1"
            elif $c == $owncheck[1] then $slowran == "1"
            elif $x == null then $whole
            elif $c == "the file" then ((($x.checks // []) | length) > 0)
            else ($x.timed_out != true) end;
      [ ($want[] | . as $w | $by[[.file, .check] | tojson] as $r
          | if $r == null then {op: "new", kind: "finding", code: ($pre + (.file | code)),
                                 text: "\(.file) fails\(if .check == "the file" then "" else ": \(.check)" end)",
                                 fields: ({check: .check, about: .about, log: $log} + (if .quote != "" then {quote: .quote} else {} end))}
            else (if $r.state == "closed" then {op: "move", id: $r.id, to: "open", at: "closed"} else empty end),
                 (if ($r.fields.quote // "") != $w.quote then {op: "field", id: $r.id, field: "quote", value: $w.quote} else empty end) end),
        ($have[] | select(.state != "closed" and .state != "overturned") | select($wanted[key] | not) | select(seenpass)
          | {op: "move", id: .id, to: "closed", at: .state}) ]
      # A file that is no records file is still given to the write, which
      # refuses it: never taken as nothing to change.
      | if $bad then "BAD \(tojson)" else tojson end')" || return 3
    if [[ "$ops" == "BAD "* ]]; then ops="${ops#BAD }"
    elif [[ "$ops" == "[]" ]]; then return 0; fi
    zb_rec_apply "$rec" "$stage" "$ops" > /dev/null
}
