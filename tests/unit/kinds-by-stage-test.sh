#!/usr/bin/env bash
# tests/unit/kinds-by-stage-test.sh — each record kind is defined by the stage
# that makes it; the engine keeps only finding (ADR-077 §2, §8).
#
# KS1 the tree: config/records holds finding.json alone; each other kind's
#     rules sit beside the one stage file that creates it, which names them
#     (records: kinds: <kind>: rules: <stage>/<kind>.json), and are JSON
# KS2 the record library reads the kinds from the stage files: a kind a stage
#     file names is read from the file it names, in its own folder; a file
#     beside it that no stage file names is not read, nor rules named by a stage
#     file that does not create the kind
# KS3 the record writer obeys the rules the stage file names, and a change to
#     that file alone
# KS4 the stage-file check fails a created kind with no rules, rules outside
#     the stage's own folder, rules that are missing, rules not named for
#     their kind, rules not JSON, rules for a kind the stage does not create,
#     and a kind whose rules two stage files name
# KS5 the self-grading snapshot holds every kind's rules, and its record
#     library reads them there
# KS6 a snapshot below another config/records folder still reads its own records/
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "each record kind is defined by the stage that makes it (ADR-077 §2)"
setup_test_env "kinds-by-stage"
T="$TEST_TEMP_DIR"
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
_yes() { "$@" && echo yes || echo no; }

# ── KS1 ──────────────────────────────────────────────────────────────────────
_left=""
for _f in "$REPO_ROOT"/config/records/*.json; do [[ -f "$_f" ]] && _left+="${_left:+ }${_f##*/}"; done
assert_eq "[#2852/KS1] config/records holds the engine's one kind, finding" "finding.json" "$_left"
for _p in issue-text:hydrate requirement:intake design-part:design test:test-author change:build; do
    _k="${_p%%:*}"; _s="${_p#*:}"; _makers=""
    for _m in "$REPO_ROOT"/config/stages/*.yaml; do
        declare -A _dv=(); zb_manifest_records_decl_v _dv "$_m"
        [[ -n "${_dv[kind.$_k.rules]:-}" ]] && _makers+="${_makers:+ }${_m##*/}=${_dv[kind.$_k.rules]}"
        unset _dv
    done
    assert_eq "[#2852/KS1] $_k: one stage file names its rules, beside it" "$_s.yaml=$_s/$_k.json" "$_makers"
    _ok=no; jq -e 'type == "object" and has("initial")' "$REPO_ROOT/config/stages/$_s/$_k.json" >/dev/null 2>&1 && _ok=yes
    assert_eq "[#2852/KS1] $_k: its rules file is there, and JSON" "yes" "$_ok"
done

# A stages root of the tree's own stage files, and one more stage that makes a
# kind of its own: widget, whose first state is drafted.
SR="$T/stages"; mkdir -p "$SR"
cp -R "$REPO_ROOT"/config/stages/. "$SR/"
mkdir -p "$SR/widget-maker/v2" "$SR/aa-other"
cat > "$SR/widget-maker.yaml" <<'YAML'
id: widget-maker
runs: hydrate
id_prefix: WM
description: "a test's stage that makes widgets"
records:
  creates: [widget]
  kinds:
    widget:
      description: "a test's kind"
      rules: widget-maker/v2/widget.json
      words:
        drafted: "first"
        proposed: "first, later"
        done: "done"
        holds: "checked"
outputs:
  - id: widget_output
    description: "its one output file"
    path: "${artifact_dir}/widget-maker-output.json"
    type: stage-output.json@1
    primary: true
YAML
_widget() {
    jq -n --arg i "$1" '{initial: $i, states: [$i, "done"], closed: ["done"], gone: [],
        moves: [{from: [$i], to: "done"}], answers: ["holds"], fields: {type: {type: "string"}}}' > "$2"
}
_widget drafted "$SR/widget-maker/v2/widget.json"
# Decoys: the file a guess at <stage>/<kind>.json would read, one no stage file
# names, and one a stage that does not create widgets names (it sorts first).
_widget decoy "$SR/widget-maker/widget.json"
_widget drafted "$SR/widget-maker/ghost.json"
_widget decoy "$SR/aa-other/widget.json"
printf 'id: aa-other\nruns: hydrate\nrecords:\n  kinds:\n    widget:\n      rules: aa-other/widget.json\n' > "$SR/aa-other.yaml"

# ── KS2 ──────────────────────────────────────────────────────────────────────
_args="$(cd "$T" && env -u ZBUILD_RECORD_RULES ZBUILD_STAGES_ROOT="$SR" bash -c 'source "$1/scripts/lib/record-jq.sh"
    for ((i = 0; i < ${#ZB_REC_RULES_ARGS[@]}; i += 3)); do printf "%s=%s\n" "${ZB_REC_RULES_ARGS[i+1]#zbr_}" "${ZB_REC_RULES_ARGS[i+2]}"; done' _ "$REPO_ROOT" | sort)"
assert_contains "[#2852/KS2] a kind a stage file names is read from the file it names" "$_args" "widget=$SR/widget-maker/v2/widget.json"
assert_contains "[#2852/KS2] so is each of the tree's kinds, beside its stage file" "$_args" "design-part=$SR/design/design-part.json"
assert_contains "[#2852/KS2] and the engine's finding, from config/records" "$_args" "finding=$REPO_ROOT/scripts/lib/../../config/records/finding.json"
assert_eq "[#2852/KS2] a file beside a stage file that no stage file names is not read" "no" "$([[ "$_args" == *ghost* ]] && echo yes || echo no)"

# ── KS3 ──────────────────────────────────────────────────────────────────────
_write() {
    ( cd "$T" && env -u ZBUILD_RECORD_RULES ZBUILD_STAGES_ROOT="$SR" "$@" bash -c 'source "$1/scripts/lib/record-file.sh"
        zb_rec_new_v _id "$2" widget-maker widget WMPART "a widget" && jq -r ".records[-1].state" "$2"' _ "$REPO_ROOT" "$_out" 2>&1 )
}
_out="$T/w1.json"
_ctl="$T/rules-folder"; mkdir -p "$_ctl"; cp "$REPO_ROOT/config/records/finding.json" "$SR/widget-maker/v2/widget.json" "$_ctl/"
_out="$T/w0.json"
assert_eq "[#2852/KS3] control: the stage writes a widget under rules handed as a folder" "drafted" "$(_write ZBUILD_RECORD_RULES="$_ctl")"
_out="$T/w1.json"
assert_eq "[#2852/KS3] the writer takes the widget's rules from the file its stage file names" "drafted" "$(_write)"
_widget proposed "$SR/widget-maker/v2/widget.json"
_out="$T/w2.json"
assert_eq "[#2852/KS3] a change to that file alone is obeyed" "proposed" "$(_write)"

# ── KS4 ──────────────────────────────────────────────────────────────────────
# A root as the check reads one: its stage files, its plugins, the engine's finding.
R="$T/root"; mkdir -p "$R/config/records"
cp -R "$REPO_ROOT"/config/stages "$R/config/"
cp "$REPO_ROOT/config/records/finding.json" "$R/config/records/"
ln -s "$REPO_ROOT/plugins" "$R/plugins"
_kcheck() { zb_manifest_records_check "$R" > "$T/check.out" 2>&1; echo "$?"; }
assert_eq "[#2852/KS4] control: the tree's stage files pass, the kinds beside them" "0" "$(_kcheck)"
_m="$R/config/stages/design.yaml"; cp "$_m" "$T/design.yaml.keep"
_set_rules() { cp "$T/design.yaml.keep" "$_m"; sed -i.bak "s#^\\(      rules:\\).*#\\1 $1#" "$_m"; }
grep -v '^      rules:' "$T/design.yaml.keep" > "$_m"
assert_eq "[#2852/KS4] a created kind with no rules fails, named" "1|yes" "$(_kcheck)|$(_yes grep -q 'design.yaml: records: design-part has no rules file' "$T/check.out")"
_set_rules ../records/finding.json
assert_eq "[#2852/KS4] rules outside the stage's own folder fail" "1|yes" "$(_kcheck)|$(_yes grep -q "design.yaml: records: design-part's rules ../records/finding.json are outside the stage's own folder (design/)" "$T/check.out")"
_set_rules /etc/hosts
assert_eq "[#2852/KS4] so do rules given as an absolute path" "1|yes" "$(_kcheck)|$(_yes grep -q "design-part's rules /etc/hosts are outside the stage's own folder (design/)" "$T/check.out")"
_set_rules design/missing.json
assert_eq "[#2852/KS4] rules that are not there fail" "1|yes" "$(_kcheck)|$(_yes grep -q "design-part's rules design/missing.json are not a file beside the stage file" "$T/check.out")"
cp "$REPO_ROOT/config/stages/design/design-part.json" "$R/config/stages/design/part.json"; _set_rules design/part.json
assert_eq "[#2852/KS4] rules not named for their kind fail (a reader takes the kind from the name)" "1|yes" "$(_kcheck)|$(_yes grep -q "design-part's rules design/part.json are not named design-part.json" "$T/check.out")"
mkdir -p "$R/config/stages/design/broken"; printf '{not json' > "$R/config/stages/design/broken/design-part.json"; _set_rules design/broken/design-part.json
assert_eq "[#2852/KS4] rules that are not JSON fail" "1|yes" "$(_kcheck)|$(_yes grep -q "design-part's rules design/broken/design-part.json are not JSON" "$T/check.out")"
cp "$R/config/stages/design/design-part.json" "$R/config/stages/build/design-part.json"; _set_rules build/design-part.json
assert_eq "[#2852/KS4] rules in another stage's folder fail" "1|yes" "$(_kcheck)|$(_yes grep -q "design-part's rules build/design-part.json are outside the stage's own folder (design/)" "$T/check.out")"
cp "$T/design.yaml.keep" "$_m"
# A stage file that names rules for a kind it does not create.
mkdir -p "$R/config/stages/zz"; cp "$R/config/stages/build/change.json" "$R/config/stages/zz/"
printf 'id: zz\nruns: hydrate\nrecords:\n  kinds:\n    change:\n      rules: zz/change.json\n' > "$R/config/stages/zz.yaml"
assert_eq "[#2852/KS4] rules for a kind the stage does not create fail" "1|yes" "$(_kcheck)|$(_yes grep -q "zz.yaml: records: rules for change, which it does not create" "$T/check.out")"
mv "$R/config/stages/zz.yaml" "$T/zz.yaml.aside"
# A second stage file that creates change and names its own rules for it.
mkdir -p "$R/config/stages/zz2"; cp "$R/config/stages/build/change.json" "$R/config/stages/zz2/"
sed -e 's/^id: build$/id: zz2/' -e 's/^id_prefix: .*/id_prefix: ZT/' -e 's#build/change.json#zz2/change.json#' -e 's#build-output.json#zz2-output.json#' \
    "$R/config/stages/build.yaml" > "$R/config/stages/zz2.yaml"
assert_eq "[#2852/KS4] a kind whose rules two stage files name fails, naming both" "1|yes" "$(_kcheck)|$(_yes grep -q "records: change's rules are named by build.yaml and zz2.yaml: a kind has one maker" "$T/check.out")"
mv "$R/config/stages/zz2.yaml" "$T/zz2.yaml.aside"

# ── KS5 ──────────────────────────────────────────────────────────────────────
_snap="$T/snapshot"
( source "$REPO_ROOT/core/pipeline/runner-self-grade.sh" 2>/dev/null; _runner_snapshot_contract_libs "$REPO_ROOT/scripts/lib" "$_snap" ) || true
_same=""
for _p in issue-text:hydrate requirement:intake design-part:design test:test-author change:build; do
    cmp -s "$_snap/records/${_p%%:*}.json" "$REPO_ROOT/config/stages/${_p#*:}/${_p%%:*}.json" && _same+="${_same:+ }${_p%%:*}"
done
cmp -s "$_snap/records/finding.json" "$REPO_ROOT/config/records/finding.json" && _same+=" finding"
assert_eq "[#2852/KS5] the snapshot holds each kind's rules, as the tree has them" "issue-text requirement design-part test change finding" "$_same"
_sk="$(cd "$T" && env -u ZBUILD_RECORD_RULES bash -c 'source "$1/record-jq.sh"
    for ((i = 1; i < ${#ZB_REC_RULES_ARGS[@]}; i += 3)); do printf "%s " "${ZB_REC_RULES_ARGS[i]#zbr_}"; done' _ "$_snap")"
assert_eq "[#2852/KS5] the snapshot's record library reads the six kinds there" "change design-part finding issue-text requirement test " "$_sk"
# KS6: a snapshot two folders below a config/records of something else (a temp
# folder another test left) still reads its own records/, never that folder.
_deep="$T/deep/x/snapshot"
( source "$REPO_ROOT/core/pipeline/runner-self-grade.sh" 2>/dev/null; _runner_snapshot_contract_libs "$REPO_ROOT/scripts/lib" "$_deep" ) || true
mkdir -p "$T/deep/config/records"; jq '.initial = "decoy"' "$REPO_ROOT/config/records/finding.json" > "$T/deep/config/records/finding.json"
_dk="$(cd "$T" && env -u ZBUILD_RECORD_RULES bash -c 'source "$1/record-jq.sh"
    for ((i = 1; i < ${#ZB_REC_RULES_ARGS[@]}; i += 3)); do printf "%s=%s " "${ZB_REC_RULES_ARGS[i]#zbr_}" "$(jq -r .initial "${ZB_REC_RULES_ARGS[i+1]}")"; done' _ "$_deep")"
assert_eq "[#2852/KS6] a snapshot below another config/records reads its own six kinds, never that folder" \
    "change=open design-part=proposed finding=$(jq -r .initial "$REPO_ROOT/config/records/finding.json") issue-text=current requirement=$(jq -r .initial "$(zb_test_rule_file requirement)") test=$(jq -r .initial "$(zb_test_rule_file test)") " "$_dk"

print_test_results
