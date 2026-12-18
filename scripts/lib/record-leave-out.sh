#!/usr/bin/env bash
# Part of: scripts/lib/record-reply.sh
# The one rule for an item a stage cannot keep — a quote that is not there —
# for every stage (audit E, F14; decided with the user 2026-12-15; ADR-067 §6,
# ADR-077): a stage's hook leaves that one item out, saying why, and keeps the
# rest. The why is a soft problem: the take asks again once, naming it; still
# wrong, the rest is written and the why becomes a note (_ZB_REC_TAKE_NOTES).
# What the item was about stays unjudged, so it is still owed: it never passes.

# zb_rec_hold_leave <line> <why> — leave the change on <line> out; no process.
zb_rec_hold_leave() {
    _ZB_REC_HOLD_LEFT+=" $1"
    _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$2"
}

# zb_rec_hold_leave_apply — the changes without those left out (one jq, only
# when one is); _ZB_REC_HOLD_LEFT keeps their lines for the stage's own lists.
zb_rec_hold_leave_apply() {
    [[ -n "${_ZB_REC_HOLD_LEFT:-}" ]] || return 0
    _ZB_REC_HOLD_OPS="$(jq -c --arg b "$_ZB_REC_HOLD_LEFT " '[.[] | (" \(.line // "x") ") as $l | select($b | contains($l) | not)]' <<< "$_ZB_REC_HOLD_OPS")"
}
