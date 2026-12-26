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

# zb_test_other_stage_words <repo-root> <text> [own stage] — what in <text>
# refers to a stage (#2860, ADR-067 §3): a stage's name, even as an ordinary
# word ("the design"), and any stand-in for one ("another stage", "its raiser"),
# comma separated, each also in its plural. A kind's name is a record's name,
# and is set aside first. A stage may name itself: "this stage", "your stage",
# "the whole stage", and, in its own text (the own stage given), its own name
# ("lens" for a lens).
# Another stage it never names: "another stage", "other lenses" still count.
zb_test_other_stage_words() {
    local t w f id out="" own="${3:-}"
    local -a ws=(stage stages raiser review reviewer lens lenses)
    for f in "$1"/config/stages/*.yaml; do
        id="${f##*/}"; id="${id%.yaml}"
        [[ "$id" == test || "$id" == pr || "$id" == lens-* ]] && continue
        ws+=("${id//-/ }")
    done
    t=" $(tr '[:upper:]' '[:lower:]' <<< "$2" | tr -c 'a-z0-9\n' ' ' | tr -s ' \n' ' ') "
    t="${t// design parts / }"; t="${t// design part / }"; t="${t// issue texts / }"; t="${t// issue text / }"
    t="${t// this stage / }"; t="${t// your stage / }"; t="${t// the whole stage / }"; t="${t// this lens / }"
    if [[ -n "$own" ]]; then
        [[ "$own" == lens-* ]] && own=lens
        own="${own//-/ }"
        local o=" $own " ; local x
        # another or other one of its own kind still names another stage
        for x in "another $own" "other ${own}s" "other ${own}es" "other $own"; do
            [[ "$t" == *" $x "* ]] && { out="$own"; break; }
        done
        [[ -n "$out" ]] || { t="${t//$o/ }"; t="${t//" ${own}'s "/ }"; }
    fi
    for w in "${ws[@]}"; do
        # ...or its plural ("the designs", "its raisers").
        [[ ( "$t" == *" $w "* || "$t" == *" ${w}s "* ) && ", $out, " != *", $w, "* ]] && out+="${out:+, }$w"
    done
    printf '%s' "$out"
}
