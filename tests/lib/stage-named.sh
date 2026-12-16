#!/usr/bin/env bash
# tests/lib/stage-named.sh — zb_test_stage_named <text>: the stage names a
# prompt holds, one list, comma-separated (audit E, F28; ADR-055 §1: a stage
# never names another stage). Case and punctuation are set aside: "For design,"
# names design as much as "for design ".
zb_test_stage_named() {
    local t w out=""
    t=" $(tr '[:upper:]' '[:lower:]' <<< "$1" | tr -c 'a-z0-9\n' ' ' | tr -s ' \n' ' ') "
    t="${t// the design must / }"   # the design, its output, may be what must change
    for w in "test author" "intake" "issue check" "issue acceptance" "design must" "for design" \
        "build changes" "build follows" "build answered" "build found" "waits on design" "the stage that writes"; do
        [[ "$t" == *" $w "* ]] && out+="${out:+, }$w"
    done
    printf '%s' "$out"
}
