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
# (the result's data.failures, _TEST_FP_FINDINGS, _TEST_SLOW_FINDINGS) set
# against <artifact_dir>/test-records.json in one write: a failure no record
# holds is new, an open record no failure holds is closed, a closed one that
# fails again is reopened. A record is matched by its file and check. Rc of the
# write; a passing try with no records file writes none.
_test_records_write() {
    local stage="$1" art="$2" out="$3" rec="$2/test-records.json" ops _l
    local fp="" slow=""; local -a cur=(--arg cur '{}')
    [[ -s "$rec" ]] && cur=(--rawfile cur "$rec")
    for _l in ${_TEST_FP_FINDINGS[@]+"${_TEST_FP_FINDINGS[@]}"}; do fp+="$_l"$'\n'; done
    for _l in ${_TEST_SLOW_FINDINGS[@]+"${_TEST_SLOW_FINDINGS[@]}"}; do slow+="$_l"$'\n'; done
    ops="$(jq -nc --slurpfile res "$out" --arg pre "$_TEST_ID_PREFIX" --arg log "$art/test-output.log" \
        --arg fp "$fp" --arg slow "$slow" "${cur[@]}" '
      def code: split("/") | last | sub("\\.[^.]*$"; "") | sub("-test$"; "") | ascii_upcase | gsub("[^A-Z0-9]"; "")
        | (if test("^[A-Z]") then . else "T" + . end) | length as $n | (. + "XX")[0:([$n, 3] | max | [., 4] | min)];
      def own($t; $check): $t | split("\n")[] | select(. != "") | (split(" ")[0]) as $f
        | {file: $f, check: $check, text: ., about: [$f]};
      [[($res[0].data.failures // [])[]
         | . as $x
         | if ((.checks // []) | length) > 0
           then .checks[] | {file: $x.file, check: .check, about: ([$x.file] + ($x.points_at // [])),
                text: "\($x.file) fails: \(.check)\(if (.detail // "") != "" then " — \(.detail)" else "" end)"}
           else {file: .file, check: .reason, about: ([.file] + (.points_at // [])), text: "\(.file) fails: \(.reason)"} end],
       [own($fp; "an assertion file changed after its tests were written")],
       [own($slow; "a test file far slower than the rest")]] as [$suite, $fps, $slows]
      | (reduce ($suite + $fps + $slows)[] as $w ({k: {}, l: []};
          "\($w.file)|\($w.check)" as $k | if .k[$k] then . else .k[$k] = true | .l += [$w] end) | .l) as $want
      # A file that is not a records file is the library'"'"'s to name: read
      # as none here, the write then refuses it, saying why.
      | (($cur | fromjson? // {}) | if type == "object" and (.records | type) == "array" then [.records[] | objects] else [] end) as $have
      | def key: "\((.fields | objects | .about | arrays | .[0]) // "")|\((.fields | objects | .check) // "")";
      ($have | map({key: key, value: .}) | from_entries) as $by
      | ($want | map("\(.file)|\(.check)") ) as $keys
      | [ ($want[] | "\(.file)|\(.check)" as $k | $by[$k] as $r
            | if $r == null then {op: "new", kind: "finding", code: ($pre + (.file | code)), text: .text,
                                   fields: {check: .check, about: .about, log: $log}}
              elif $r.state == "closed" then {op: "move", id: $r.id, to: "open", at: "closed"}
              else empty end),
          ($have[] | select(.state != "closed" and .state != "overturned")
            | select(key as $k | $keys | index($k) | not)
            | {op: "move", id: .id, to: "closed", at: .state}) ]')" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" "$stage" "$ops" > /dev/null
}
