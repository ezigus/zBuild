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

# zb_test_judged_words_outside <prompt file> <word>... — the words the prompt
# holds outside that section, space separated: a rule the check judges by is
# said only in the section, in either call's prompt.
zb_test_judged_words_outside() {
    local f="$1" out w hit=""; shift
    out="$(zb_test_outside_judged "$f")"
    for w in "$@"; do [[ "$out" == *"$w"* ]] && hit+="${hit:+ }$w"; done
    printf '%s' "$hit"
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
