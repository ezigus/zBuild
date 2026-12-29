#!/usr/bin/env bash
# tests/unit/record-declared-types-test.sh — the record library ties a records
# file to its stage's manifest, and checks each record against its type's
# declaration (audit 2026-12-10 F6, F16/D11; ADR-077).
#
# Why: the library took any prefix and any kind from any stage (design wrote an
# intake-prefixed requirement, rc 0), and a type was declared but never checked
# (a design-part of type nonsense-type was written). What a stage may write is
# what its manifest declares: its id prefix, the kinds it creates, and for each
# type its fields, each required or optional (`field?`).
#
# D1  [change] a record of the stage's prefix, of a kind it creates, of a
#              declared type with its required fields, is written
# D2  [change] another stage's prefix is refused
# D3  [change] a kind the stage does not create is refused
# D4  [change] a type the stage does not declare is refused
# D5  [change] a missing required field is refused
# D6  [change] a field the type does not list is refused
# D7  [change] an optional field may be given
# D9  [change] a stage no manifest declares writes nothing
# D10 [change] each stage a map lists writes under its own stage file's prefix
# D11 [change] setting a field its type does not list is refused
# D12 [change] a field the kind lets every type carry (every_type: judged,
#              answered, set by the shared check) is not refused
# D14 [change] (review on #2725) a write the declarations refuse names the
#             change it refuses (change N: ...), as every other refusal of a
#             change does, so a reply's take asks the model again
# D13 [change] an optional field is read as written, never as a file pattern:
#              run where a file matches quote? (quotes), it stays quote
# D15 [change] a field marked field! is required of every record made new, and
#              a record written before it was asked for still holds; the type's
#              field list a prompt shows names it required, never optional
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

print_test_header "the record library checks a record against its stage's manifest"
setup_test_env "record-declared-types"

P="$TEST_TEMP_DIR/plugins"; mkdir -p "$P/agent/maker" "$P/agent/grouper"
cat > "$P/agent/maker/manifest.yaml" <<'YAML'
id: maker
kind: agent
id_prefix: MK
records:
  creates: [finding, change]
  types:
    finding:
      checked:
        description: "a check of maker's found it wrong"
        raise_when: "never: maker raises it itself"
        fields: [about, fix, check, quote?]
YAML
zb_test_stage_of "$P/agent/maker/manifest.yaml"
cat > "$P/agent/grouper/manifest.yaml" <<'YAML'
id: grouper
kind: agent
id_prefix: GR
records:
  creates: [finding]
YAML
zb_test_stage_of "$P/agent/grouper/manifest.yaml"
# A map lists stages (ADR-054): two that run grouper, each with its own prefix.
sed 's/^id_prefix: GR/id_prefix: GA/' "$P/agent/grouper/manifest.yaml" > "$TEST_TEMP_DIR/grouper-one.yaml"
zb_test_stage_of "$TEST_TEMP_DIR/grouper-one.yaml" grouper-one
sed 's/^id_prefix: GR/id_prefix: GB/' "$P/agent/grouper/manifest.yaml" > "$TEST_TEMP_DIR/grouper-two.yaml"
zb_test_stage_of "$TEST_TEMP_DIR/grouper-two.yaml" grouper-two
export ZBUILD_PLUGINS_ROOT="$P"
A="$TEST_TEMP_DIR/art"; mkdir -p "$A"
K='"about":"MKWORK-1","fix":"change"'

_r=""   # set by _new_to
_new_to() {   # <var> <file> <by> <kind> <code> <fields-json> — <var> gets rc|id|why
    local -n _nt_out="$1"; local _id="" _rc=0
    zb_rec_new_v _id "$2" "$3" "$4" "$5" "a record" "$6" 2> "$TEST_TEMP_DIR/why" > /dev/null || _rc=$?
    _nt_out="$_rc|$_id|$(<"$TEST_TEMP_DIR/why")"
}

print_test_section "D1/D7: what the manifest declares is written"
_new_to _r "$A/maker-output.json" maker change MKWORK '{}'
assert_eq "[D1] a kind maker creates, under its prefix, is written" "0|MKWORK-1|" "$_r"
_new_to _r "$A/maker-output.json" maker finding MKCHCK "{\"type\":\"checked\",$K,\"check\":\"c\"}"
assert_eq "[D1] a declared type with its required fields is written" "0|MKCHCK-1|" "$_r"
_new_to _r "$A/maker-output.json" maker finding MKQUOT "{\"type\":\"checked\",$K,\"check\":\"c\",\"quote\":\"a | b\"}"
assert_eq "[D7] an optional field may be given" "0|MKQUOT-1|" "$_r"

print_test_section "D2-D6: what it does not declare is refused"
_new_to _r "$A/fresh/maker-output.json" maker change RQWORK '{}'
assert_eq "[D2] another stage's prefix is refused" "1" "${_r%%|*}"
assert_contains "[D2] ...saying whose prefix it is" "$_r" "MK"
_new_to _r "$A/maker-output.json" maker requirement MKREQT '{}'
assert_eq "[D3] a kind maker does not create is refused" "1" "${_r%%|*}"
assert_contains "[D3] ...naming the kind" "$_r" "requirement"
_new_to _r "$A/maker-output.json" maker finding MKNONS "{\"type\":\"nonsense-type\",$K,\"check\":\"c\"}"
assert_eq "[D4] a type maker does not declare is refused" "1" "${_r%%|*}"
assert_contains "[D4] ...naming the type" "$_r" "nonsense-type"
_new_to _r "$A/maker-output.json" maker finding MKMISS "{\"type\":\"checked\",$K}"
assert_eq "[D5] a missing required field is refused" "1" "${_r%%|*}"
assert_contains "[D5] ...naming the field" "$_r" "check"
_new_to _r "$A/maker-output.json" maker finding MKXTRA "{\"type\":\"checked\",$K,\"check\":\"c\",\"severity\":\"high\"}"
assert_eq "[D6] a field the type does not list is refused" "1" "${_r%%|*}"
assert_contains "[D6] ...naming the field" "$_r" "severity"

print_test_section "D9/D10: the stage is one a manifest declares"
_new_to _r "$A/ghost-output.json" ghost finding GHFIND "{$K}"
assert_eq "[D9] a stage no manifest declares writes nothing" "1" "${_r%%|*}"
assert_eq "[D9] ...and no file is made" "no" "$([[ -e "$A/ghost-output.json" ]] && echo yes || echo no)"
_new_to _r "$A/grouper-one-output.json" grouper-one finding GAFIND "{$K}"
assert_eq "[D10] a stage a map lists writes under its own prefix" "0|GAFIND-1|" "$_r"
_new_to _r "$A/grouper-two-output.json" grouper-two finding GAFIND "{$K}"
assert_eq "[D10] ...never another stage's" "1" "${_r%%|*}"

print_test_section "D11: a field change is checked as a new record is"
_rc=0; _why="$(zb_rec_field "$A/maker-output.json" maker MKCHCK-1 severity '"high"' 2>&1)" || _rc=$?
assert_eq "[D11] setting a field the type does not list is refused" "1" "$_rc"
assert_contains "[D11] ...naming the field" "$_why" "severity"

print_test_section "D12: a field every type of the kind may carry"
_rc=0; _why="$(zb_rec_field "$A/maker-output.json" maker MKCHCK-1 judged '"r1.1"' 2>&1)" || _rc=$?
assert_eq "[D12] judged, which every finding may carry, is set on a typed finding" "0|" "$_rc|$_why"

print_test_section "D14: a refused change is named by its place"
_ops14="$(jq -cn '[{op: "new", kind: "finding", code: "MKOKAY", text: "fine", fields: {type: "checked", about: "MKWORK-1", fix: "change", check: "c"}},
    {op: "new", kind: "finding", code: "MKXTRA", text: "an extra field", fields: {type: "checked", about: "MKWORK-1", fix: "change", check: "c", files: ["a"]}}]')"
_o14="$(zb_rec_apply "$A/maker14-output.json" maker "$_ops14" 2>&1)"; _rc14=$?
assert_eq "[D14] a field its type does not list is refused as the change that wrote it" "1|yes" \
    "$_rc14|$([[ "$_o14" == *"change 2: MKXTRA-1: a checked has no field files"* ]] && echo yes || echo "no: $_o14")"
_o14="$(zb_rec_apply "$A/maker14-output.json" maker "$(jq -cn '[{op: "new", kind: "finding", code: "MKMISS", text: "no check", fields: {type: "checked", about: "MKWORK-1", fix: "change"}}]')" 2>&1)"; _rc14=$?
assert_eq "[D14] ...and a missing required field too" "1|yes" \
    "$_rc14|$([[ "$_o14" == *"change 1: MKMISS-1: a checked needs check"* ]] && echo yes || echo "no: $_o14")"

print_test_section "D13: field names are never file patterns"
mkdir -p "$TEST_TEMP_DIR/globdir"; : > "$TEST_TEMP_DIR/globdir/quotes"
_r13="$(cd "$TEST_TEMP_DIR/globdir" && _ZB_REC_DECLS=() && _new_to _r "$A/maker-output.json" maker finding MKGLOB "{\"type\":\"checked\",$K,\"check\":\"c\",\"quote\":\"a | b\"}" && printf '%s' "$_r")"
assert_eq "[D13] quote? stays the field quote where a file named quotes is" "0|MKGLOB-1|" "$_r13"

print_test_section "D15: field! is required of new records, and old ones hold"
mkdir -p "$P/agent/keeper"
_keeper() {   # <check field as declared> — keeper's stage file, declarations read again
    printf 'id: keeper\nkind: agent\nid_prefix: KP\nrecords:\n  creates: [finding]\n  types:\n    finding:\n      marked:\n        description: "a finding of keeper'"'"'s"\n        raise_when: "never"\n        fields: [about, fix, %s]\n' "$1" > "$P/agent/keeper/manifest.yaml"
    zb_test_stage_of "$P/agent/keeper/manifest.yaml"; _ZB_REC_DECLS=()
}
_keeper 'check?'
_new_to _r "$A/keeper-output.json" keeper finding KPOLDS "{\"type\":\"marked\",$K}"
assert_eq "[D15] written before the field was asked for: no check" "0|KPOLDS-1|" "$_r"
_keeper 'check!'
_new_to _r "$A/keeper-output.json" keeper finding KPNEWS "{\"type\":\"marked\",$K}"
assert_eq "[D15] a record made new without a field marked ! is refused" "1" "${_r%%|*}"
assert_contains "[D15] ...naming the field" "$_r" "needs check"
_new_to _r "$A/keeper-output.json" keeper finding KPNEWS "{\"type\":\"marked\",$K,\"check\":\"c\"}"
assert_eq "[D15] ...with it, written, the old record beside it still holding" "0|KPNEWS-1|" "$_r"
declare -F _zb_records_types_v >/dev/null 2>&1 || source "$REPO_ROOT/scripts/lib/records-seen.sh"
declare -A _d15=(); zb_manifest_records_decl_v _d15 "$ZBUILD_STAGES_ROOT/keeper.yaml"
_t15=""; _zb_records_types_v _t15 _d15 finding any
assert_contains "[D15] the field list a prompt shows names it required" "$_t15" "Fields: about, fix, check."

cleanup_test_env
print_test_results
