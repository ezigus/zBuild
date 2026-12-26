#!/usr/bin/env bash
# tests/lib/stage-named.sh — zb_test_stage_named <text>: the stage names a
# prompt holds, one list, comma-separated (audit E, F28; ADR-067 §1: a stage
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

# zb_test_other_stage_words <repo-root> <text> — what in <text> refers to a
# stage (#2860, ADR-067 §3): a stage's name, even as an ordinary word ("the
# design"), and any stand-in for one ("another stage", "its raiser"), comma
# separated. A kind's name is a record's name, and is set aside first. A stage
# refers to itself as "this stage", "your stage" or "this lens" (#2870), never
# by name: those are set aside. A stage's name used as a verb is an action, not
# a stage: after to, not, never or a modal ("must not build") it is set aside,
# and its -s form counts only as a plural noun ("the designs", not "a later
# change builds"); a stand-in's plural always counts.
zb_test_other_stage_words() {
    local t w f id out="" p
    local -a ws=(stage stages raiser review reviewer lens lenses) ids=()
    for f in "$1"/config/stages/*.yaml; do
        id="${f##*/}"; id="${id%.yaml}"
        [[ "$id" == test || "$id" == pr || "$id" == lens-* ]] && continue
        ids+=("${id//-/ }")
    done
    # A file name, a path or an event name (hydrate-output.json, stage.cleanup.failed) is a name.
    t=" $(tr '[:upper:]' '[:lower:]' <<< "$2" | sed -E 's/[^[:space:]]*[[:alnum:]][./][[:alnum:]][^[:space:]]*/ /g' | tr -c 'a-z0-9\n' ' ' | tr -s ' \n' ' ') "
    t="${t// design parts / }"; t="${t// design part / }"; t="${t// issue texts / }"; t="${t// issue text / }"
    for p in "this stage" "your stage" "the whole stage" "this lens"; do t="${t// $p / }"; done
    local idre; idre="$(IFS='|'; printf '%s' "${ids[*]}")"
    local vre=" (to|not|never|must|can|will|would|should|could|may) ($idre) "
    while [[ "$t" =~ $vre ]]; do t="${t/"${BASH_REMATCH[0]}"/ ${BASH_REMATCH[1]} }"; done
    for w in "${ws[@]}"; do
        # ...or its plural ("its raisers").
        [[ ( "$t" == *" $w "* || "$t" == *" ${w}s "* ) && ", $out, " != *", $w, "* ]] && out+="${out:+, }$w"
    done
    local pre
    for w in "${ids[@]}"; do
        pre=" (the|its|their|other|all|both|these|those) ${w}s "
        [[ ( "$t" == *" $w "* || "$t" =~ $pre ) && ", $out, " != *", $w, "* ]] && out+="${out:+, }$w"
    done
    printf '%s' "$out"
}
