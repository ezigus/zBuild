#!/usr/bin/env bash
# tests/unit/traced-pieces-test.sh — each piece of work a record names serves a
# record it points at, and every check judges each piece (ADR-077, ADR-069 §3).
#
# TP1 [change] a step whose pieces each serve SPECs the step serves is written
# TP2 [change] a piece that names nothing it serves is refused, naming the piece
# TP3 [change] a piece that serves a record the step does not serve is refused,
#     naming the piece and that record
# TP5 [change] a change's pieces each name the step it answers: one naming another
#     record is refused, naming the piece
# TP6 [change] ids are read from a piece and from what the record serves alike, however
#     written ("[DSOPEN-1] and DSLIST-1"; "DSOPEN-1 (the open)")
# TP7 [change] build is asked to name each piece of code it wrote for a step, serving
#     that step, and to write no piece the step does not ask for
# TP8 [change] a record's serves and its pieces changed together in one write are held
#     as the write leaves them, not line by line; pieces left unserved are still refused
# TP9 [change] a piece takes any dash the reply form takes, and "serves:" with a colon
# TP11 [change] a record of a kind that holds pieces, written with none, is drawn with
#     the same rule: its words are judged piece by piece
# TP12 [change] a step written before its pieces were asked for still holds: later
#     writes to its file go through; a step made new without pieces is refused
# TP13 [change] a piece names an id as the record serves it, or the code of one it
#     serves; a numbered id the record holds only as a code is refused
# TP14 [change] a reply that leaves an existing record's pieces unserved is asked
#     again, as any refused change is, never taken as the records file's own fault
# TP4 [change] wherever a step is drawn, to another stage or to its own check, it
#     says to judge each piece against what it serves and to name the piece nothing needs,
#     once for its kind, never again on each record
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "each piece of work serves a record it points at (ADR-077)"
setup_test_env "traced-pieces"
export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

A="$TEST_TEMP_DIR/a"; mkdir -p "$A"; DS="$A/design-output.json"
_s1="" _s2=""
zb_rec_new_v _s1 "$DS" design design-part DSOPEN "a release opens its own issue" '{"type": "spec", "tag": "code", "requirements": ["RQISS-1"]}' > /dev/null
zb_rec_new_v _s2 "$DS" design design-part DSLIST "the issue lists the issues closed since the last release" '{"type": "spec", "tag": "code", "requirements": ["RQISS-2"]}' > /dev/null

# _step <code> <work json array> — writes a step serving both SPECs; rc and stderr kept.
_step() {
    local _id="" _rc=0
    zb_rec_new_v _id "$DS" design design-part "$1" "the release notes library" \
        "$(jq -cn --arg a "$_s1" --arg b "$_s2" --argjson w "$2" '{type: "step", areas: ["scripts/lib/release-notes.sh"], serves: [$a, $b], work: $w}')" \
        > /dev/null 2> "$TEST_TEMP_DIR/$1.err" || _rc=$?
    printf '%s' "$_rc"
}

# ── TP1 ──────────────────────────────────────────────────────────────────────
_rc="$(_step DSSTPA "$(jq -cn --arg a "$_s1" --arg b "$_s2" '["add release_name — serves \($a)", "leave releases out of the issue fetch — serves \($a), \($b)"]')")"
assert_eq "[TP1] pieces each serving a SPEC the step serves: written" "0" "$_rc"

# ── TP2 ──────────────────────────────────────────────────────────────────────
_rc="$(_step DSSTPB "$(jq -cn --arg a "$_s1" '["add release_name — serves \($a)", "time-limit the gh list calls"]')")"
assert_eq "[TP2] a piece naming nothing it serves: refused, naming it" "1|yes" \
    "$_rc|$(grep -qF "piece 2 (time-limit the gh list calls) serves nothing" "$TEST_TEMP_DIR/DSSTPB.err" && echo yes || echo no)"

# ── TP3 ──────────────────────────────────────────────────────────────────────
_rc="$(_step DSSTPC "$(jq -cn --arg a "$_s1" '["add release_name — serves \($a)", "time-limit the gh list calls — serves DSDECI-7"]')")"
assert_eq "[TP3] a piece serving a record the step does not serve: refused, naming both" "1|yes" \
    "$_rc|$(grep -qF "piece 2 (time-limit the gh list calls) serves DSDECI-7, which the record does not serve" "$TEST_TEMP_DIR/DSSTPC.err" && echo yes || echo no)"

# ── TP5 ──────────────────────────────────────────────────────────────────────
BU="$A/build-output.json"
_c5() { local _id="" _rc=0
    zb_rec_new_v _id "$BU" build change "$1" "the change for the notes library" \
        "$(jq -cn --argjson w "$2" '{type: "step-work", step: "DSSTPA-1", work: $w}')" > /dev/null 2> "$TEST_TEMP_DIR/$1.err" || _rc=$?
    printf '%s' "$_rc"; }
_rc5a="$(_c5 BUNOTE '["release_name reads the version — serves DSSTPA-1"]')"
_rc5b="$(_c5 BULIMT '["release_name reads the version — serves DSSTPA-1", "a four-minute limit on the PR list — serves DSDECI-7"]')"
assert_eq "[TP5] change pieces naming its step: written; one naming another record: refused, naming it" "0|1|yes" \
    "$_rc5a|$_rc5b|$(grep -qF "piece 2 (a four-minute limit on the PR list) serves DSDECI-7, which the record does not serve" "$TEST_TEMP_DIR/BULIMT.err" && echo yes || echo no)"

# ── TP6 ──────────────────────────────────────────────────────────────────────
_c6() { local _id="" _rc=0
    zb_rec_new_v _id "$DS" design design-part "$1" "the notes library, its serves in words" \
        "$(jq -cn --arg s "[$_s1] and $_s2" --argjson w "$2" '{type: "step", areas: ["scripts/lib/release-notes.sh"], serves: [$s], work: $w}')" \
        > /dev/null 2> "$TEST_TEMP_DIR/$1.err" || _rc=$?
    printf '%s' "$_rc"; }
_rc6a="$(_c6 DSLOSE "$(jq -cn --arg a "$_s1" --arg b "$_s2" '["add release_name — serves \($b) (the listing)", "leave releases out — serves [\($a)] and \($b)"]')")"
_rc6b="$(_c6 DSLOSX "$(jq -cn '["add release_name — serves DSDECI-7 (the limit)"]')")"
assert_eq "[TP6] ids read alike however written: in the record's serves, written; another, refused naming it" "0|1|yes" \
    "$_rc6a|$_rc6b|$(grep -qF "piece 1 (add release_name) serves DSDECI-7, which the record does not serve" "$TEST_TEMP_DIR/DSLOSX.err" && echo yes || echo no)"

# ── TP7 ──────────────────────────────────────────────────────────────────────
_i7="$( source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1; _BUILD_STEP_DESC=("DSSTPA-1 the notes library"); _v=""; _build_records_instructions_v _v "$TEST_TEMP_DIR/reply7.txt"; printf '%s' "$_v" )"
assert_contains "[TP7] build is asked for each piece of code it wrote, serving the step" "$_i7" "work: <one piece of code you wrote for it> — serves <the step's id>"
assert_contains "[TP7] ...and to write none the step's pieces do not ask for" "$_i7" "Write only the pieces the step names"

# ── TP8 ──────────────────────────────────────────────────────────────────────
_rc8a=0 _rc8b=0
_f8=""; zb_rec_new_v _f8 "$DS" design design-part DSMOVE "the step that moves" \
    "$(jq -cn --arg a "$_s1" '{type: "step", areas: ["scripts/lib/release-notes.sh"], serves: [$a], work: ["add A — serves \($a)"]}')" > /dev/null || _rc8a=1
zb_rec_apply "$DS" design "$(jq -cn --arg i "$_f8" --arg b "$_s2" '[{op: "field", id: $i, field: "serves", value: [$b]}, {op: "field", id: $i, field: "work", value: ["add B — serves \($b)"]}]')" > /dev/null 2> "$TEST_TEMP_DIR/tp8a.err" || _rc8a=1
zb_rec_apply "$DS" design "$(jq -cn --arg i "$_f8" --arg a "$_s1" '[{op: "field", id: $i, field: "serves", value: [$a]}]')" > /dev/null 2> "$TEST_TEMP_DIR/tp8b.err" || _rc8b=1
assert_eq "[TP8] serves and pieces moved together: written; serves moved alone, leaving a piece unserved: refused, naming it" "0|$_s2|1|yes" \
    "$_rc8a|$(jq -r --arg i "$_f8" '.records[] | select(.id == $i) | .fields.serves | join(",")' "$DS")|$_rc8b|$(grep -qF "piece 1 (add B) serves $_s2, which the record does not serve" "$TEST_TEMP_DIR/tp8b.err" && echo yes || echo no)"

# ── TP9 ──────────────────────────────────────────────────────────────────────
_got9=""
for _w in "add A – serves $_s1" "add A - serves $_s1" "add A -- serves $_s1" "add A —serves $_s1" "add A — Serves $_s1" "add A — serves: $_s1"; do
    _id9=""
    zb_rec_new_v _id9 "$DS" design design-part "DSDSH" "a dash form" \
        "$(jq -cn --arg a "$_s1" --arg w "$_w" '{type: "step", areas: ["scripts/lib/release-notes.sh"], serves: [$a], work: [$w]}')" > /dev/null 2>&1 && _got9+="y" || _got9+="n"
done
assert_eq "[TP9] every dash the reply form takes, any case, and serves: with a colon, are read" "yyyyyy" "$_got9"

# ── TP11 ─────────────────────────────────────────────────────────────────────
_rule="Judge each piece of work each of these names (its work lines, or its words when it has none) against the records it names; a piece, or any part of one, that none of them needs is a finding naming that piece"
BU11="$TEST_TEMP_DIR/bu11.json"; _f11=""
zb_rec_new_v _f11 "$BU11" build change BUBARE "the notes library, and a limit on the PR list" '{"type": "step-work", "step": "DSSTPA-1"}' > /dev/null
_mk11=""; zb_records_makers_v _mk11 "$REPO_ROOT/plugins" build lens-scope
_v11=""; ZBUILD_CALL_ANSWERS="$_f11" zb_rec_render_sections_v _v11 lens-scope "change|" "$_mk11" "" "" lens-scope "$BU11" 2>/dev/null
_f11b=""; zb_rec_new_v _f11b "$BU11" build finding BUASKS "the step is unclear" '{"type": "handed", "about": "DSSTPA-1", "fix": "design-part"}' > /dev/null
_v11b=""; ZBUILD_CALL_ANSWERS="$_f11b" zb_rec_render_sections_v _v11b lens-scope "finding|" "$_mk11" "" "" lens-scope "$BU11" 2>/dev/null
_l11b=""; while IFS= read -r _l; do [[ "$_l" == "- $_f11b"* ]] && _l11b+="$_l"; done <<< "$_v11b"
assert_eq "[TP11] a change written with no pieces: drawn, with the rule to judge its words piece by piece; a finding, no such rule" "yes|yes|yes|no" \
    "$([[ "$_v11" == *"$_f11"* ]] && echo yes || echo no)|$([[ "$_v11" == *"$_rule"* ]] && echo yes || echo no)|$([[ -n "$_l11b" ]] && echo yes || echo no)|$([[ "$_v11b" == *"$_rule"* ]] && echo yes || echo no)"

# ── TP12 ─────────────────────────────────────────────────────────────────────
# The stage files as they were before work was asked for: a step written then.
_old="$TEST_TEMP_DIR/stages-old"; cp -R "$REPO_ROOT/config/stages" "$_old"
sed -i.bak 's/fields: \[areas, serves, work[!]*\]/fields: [areas, serves]/' "$_old/design.yaml"
DS12="$TEST_TEMP_DIR/ds12.json"; _o12="" _n12="" _rc12a=0 _rc12b=0 _rc12c=0
zb_rec_new_v _sp12 "$DS12" design design-part DSSPEC "a spec" '{"type": "spec", "tag": "code", "requirements": ["RQISS-1"]}' > /dev/null
( export ZBUILD_STAGES_ROOT="$_old"; _ZB_REC_DECLS=(); zb_rec_new_v _o12 "$DS12" design design-part DSOLDS "an old step" '{"type": "step", "areas": ["a.sh"], "serves": ["DSSPEC-1"]}' > /dev/null ) || _rc12a=1
zb_rec_new_v _n12 "$DS12" design design-part DSNEWS "a new spec" '{"type": "spec", "tag": "code", "requirements": ["RQISS-2"]}' > /dev/null 2>&1 || _rc12b=1
zb_rec_new_v _n12 "$DS12" design design-part DSNEWP "a new step" '{"type": "step", "areas": ["a.sh"], "serves": ["DSSPEC-1"]}' > /dev/null 2>&1 || _rc12c=1
assert_eq "[TP12] an old step with no pieces: written then; later writes go through; a new step with none: refused" "0|0|1" "$_rc12a|$_rc12b|$_rc12c"

# ── TP13 ─────────────────────────────────────────────────────────────────────
_c13() { local _id="" _rc=0
    zb_rec_new_v _id "$TEST_TEMP_DIR/ds13.json" design design-part "$1" "a step" \
        "$(jq -cn --arg s "$2" --arg w "$3" '{type: "step", areas: ["a.sh"], serves: [$s], work: [$w]}')" > /dev/null 2>&1 || _rc=1
    printf '%s' "$_rc"; }
assert_eq "[TP13] code to code, code to its id, id to id: written; an id the record holds only as a code: refused" "0|0|0|1" \
    "$(_c13 DSCDCD DSOPEN "add A — serves DSOPEN")|$(_c13 DSCDID DSOPEN-1 "add A — serves DSOPEN")|$(_c13 DSIDID DSOPEN-1 "add A — serves DSOPEN-1")|$(_c13 DSIDCD DSOPEN "add A — serves DSOPEN-9")"

# ── TP14 ─────────────────────────────────────────────────────────────────────
DS14="$TEST_TEMP_DIR/ds14.json"; _sp14="" _sl14="" _st14=""
zb_rec_new_v _sp14 "$DS14" design design-part DSOPEN "a spec" '{"type": "spec", "tag": "code", "requirements": ["RQISS-1"]}' > /dev/null
zb_rec_new_v _sl14 "$DS14" design design-part DSLIST "a spec" '{"type": "spec", "tag": "code", "requirements": ["RQISS-2"]}' > /dev/null
zb_rec_new_v _st14 "$DS14" design design-part DSSTEP "a step" "$(jq -cn --arg a "$_sp14" '{type: "step", areas: ["a.sh"], serves: [$a], work: ["add A — serves \($a)"]}')" > /dev/null
_ask14() { printf x >> "$TEST_TEMP_DIR/calls14"; printf '%s: proposed — the step now serves the list\nserves: %s' "$_st14" "$_sl14"; }
: > "$TEST_TEMP_DIR/calls14"; _rc14=0
zb_rec_reply_take "$DS14" "$(zb_rec_message engine design "$_st14" "" "$DS14")" '{"by":"design","prefix":"DS","creates":["design-part","finding"],"edits":true}' _ask14 "the prompt" "" > /dev/null 2>&1 || _rc14=$?
assert_eq "[TP14] serves moved alone, leaving a piece unserved: asked again, then unusable, naming the piece" "2|2|yes" \
    "$_rc14|$(wc -c < "$TEST_TEMP_DIR/calls14" | tr -d ' ')|$([[ "${_ZB_REC_TAKE_WHY:-}" == *"piece 1 (add A)"* ]] && echo yes || echo no)"

# ── TP4 ──────────────────────────────────────────────────────────────────────
_rule="Judge each piece of work each of these names (its work lines, or its words when it has none) against the records it names; a piece, or any part of one, that none of them needs is a finding naming that piece"
_mk=""; zb_records_makers_v _mk "$REPO_ROOT/plugins" design lens-scope
_other=""; ZBUILD_CALL_ANSWERS="DSSTPA-1 $_f8" zb_rec_render_sections_v _other lens-scope "design-part|" "$_mk" "" "" lens-scope "$DS" 2>/dev/null
_own=""; ZBUILD_CALL_ANSWERS="DSSTPA-1" zb_rec_render_sections_v _own design "" "$_mk" "" "" design "$DS" 2>/dev/null
_once="${_other//"$_rule"/}"
assert_eq "[TP4] a step drawn for another stage, and for its own check: its pieces, and the rule to judge each, said once for its kind" "yes|yes|yes|1" \
    "$([[ "$_other" == *"add release_name — serves"* ]] && echo yes || echo no)|$([[ "$_other" == *"$_rule"* ]] && echo yes || echo no)|$([[ "$_own" == *"$_rule"* ]] && echo yes || echo no)|$(( (${#_other} - ${#_once}) / ${#_rule} ))"

cleanup_test_env
print_test_results
