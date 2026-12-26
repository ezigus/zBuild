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
# separated, each also in its plural. A kind's name is a record's name, and is
# set aside first. So are the words a stage's own instructions address it by
# (#2870: a stage knows its own rules and what stage it is): "Rules for this
# stage", "What this lens looks for"... Anything else counts, a reason or a
# summary saying "this lens" included: other stages read those.
zb_test_other_stage_words() {
    local t w f id out="" p
    local -a ws=(stage stages raiser review reviewer lens lenses)
    for f in "$1"/config/stages/*.yaml; do
        id="${f##*/}"; id="${id%.yaml}"
        [[ "$id" == test || "$id" == pr || "$id" == lens-* ]] && continue
        ws+=("${id//-/ }")
    done
    t=" $(tr '[:upper:]' '[:lower:]' <<< "$2" | tr -c 'a-z0-9\n' ' ' | tr -s ' \n' ' ') "
    t="${t// design parts / }"; t="${t// design part / }"; t="${t// issue texts / }"; t="${t// issue text / }"
    for p in "rules for this stage" "guidance for this stage" "the whole stage has" "only your stage" \
        "what this lens looks for" "as this lens judges" "the rule this lens judges by" "for this lens" "as this lens wrote"; do
        t="${t// $p / }"
    done
    for w in "${ws[@]}"; do
        # ...or its plural ("the designs", "its raisers").
        [[ ( "$t" == *" $w "* || "$t" == *" ${w}s "* ) && ", $out, " != *", $w, "* ]] && out+="${out:+, }$w"
    done
    printf '%s' "$out"
}
