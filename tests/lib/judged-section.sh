#!/usr/bin/env bash
# tests/lib/judged-section.sh — the section a stage's writing call and its own
# check are both given the rules the check judges by under (ADR-067 §7).
#
# Sourced library: no set -euo pipefail.

ZB_JUDGED_HEADING="### The rules each record is judged by"

# zb_test_judged_section <prompt file> — the section's text, up to its first
# blank line or the next heading, its whitespace made single spaces; empty when
# the prompt has none.
zb_test_judged_section() {
    local t="" line out=""
    [[ -s "$1" ]] && IFS= read -r -d '' t < "$1"
    [[ "$t" == *"$ZB_JUDGED_HEADING"* ]] || return 0
    t="${t#*"$ZB_JUDGED_HEADING"$'\n'}"
    while IFS= read -r line; do
        [[ -z "${line// }" || "$line" == '#'* ]] && break
        out+="$line "
    done <<< "$t"
    tr -s '[:space:]' ' ' <<< "$out"
}

# zb_test_judged_repeats <prompt file> — each run of five words of that section
# the prompt holds outside it, one a line: a rule the check judges by is said
# only in the section, in either call's prompt. Words are compared lowercased,
# without punctuation; a rewording sharing no five-word run is not seen.
zb_test_judged_repeats() {
    local sec out i run hits="" w=()
    sec="$(_zb_test_words "$(zb_test_judged_section "$1")")"
    out=" $(_zb_test_words "$(zb_test_outside_judged "$1")") "
    read -r -a w <<< "$sec"
    for (( i = 0; i + 5 <= ${#w[@]}; i++ )); do
        run="${w[*]:i:5}"
        [[ "$out" == *" $run "* && $'\n'"$hits" != *$'\n'"$run"$'\n'* ]] && hits+="$run"$'\n'
    done
    printf '%s' "$hits"
}

# _zb_test_words <text> — its words lowercased, without punctuation, one space apart.
_zb_test_words() {
    local t="${1,,}"
    t="${t//[^a-z0-9\']/ }"
    tr -s ' ' <<< "$t"
}

# zb_test_outside_judged <prompt file> — the prompt without that section.
zb_test_outside_judged() {
    local t="" sec
    [[ -s "$1" ]] && IFS= read -r -d '' t < "$1"
    t="$(tr -s '[:space:]' ' ' <<< "$t")"
    sec="$(zb_test_judged_section "$1")"
    [[ -n "${sec// }" ]] && t="${t/"$sec"/}"
    printf '%s' "$t"
}
