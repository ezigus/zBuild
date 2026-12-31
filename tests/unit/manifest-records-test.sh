#!/usr/bin/env bash
# tests/unit/manifest-records-test.sh — a stage says in its own manifest which
# record kinds it raises and which it is shown (#2677, ADR-077, ADR-054).
#
# Why: the engine's rules name no stage (config/records/<kind>.json), so what a
# stage does with records is said where the stage is: its manifest's
# `records:` block, `creates:` (the kinds it raises) and `sees:` (the kinds it
# is shown). A kind no rules file has, or a stage that raises records with
# nowhere to keep them, would fail only at run time.
#
# M1 [change] zb_manifest_records_v reads `records: creates: [...]` and
#             `sees: [...]`, with no process; none is an empty list;
#             zb_manifest_records_outputs_v names the outputs of type
#             stage-output.json@1
# M2 [change] npm run lint (lint-records-rules.sh) checks every manifest's
#             records: each kind is one of config/records; a stage that
#             creates records has an id_prefix and declares an output of
#             type stage-output.json@1, named <name>-records.json, and one that
#             declares such an output creates records; any other key or list
#             form is named
# M3 [change] `stops_run: true` (or false) says findings about the records the
#             stage creates stop the run (#2677 step 4); any other value, or
#             one on a stage that creates nothing, is named
# M4 [change] for each kind it creates, a stage declares a description and the
#             meaning of every word of the kind (each state and answer word);
#             and the types it creates, each with a description, when another
#             stage should raise a finding about it, and its fields (fields of
#             its kind) (#2677 step 5). zb_manifest_records_decl_v reads them
#             with no process; the lint names a created kind with no
#             description or a word missing, a word the kind lacks, a type of a
#             kind it does not create, a type with no description, raise_when
#             or fields, and a field its kind lacks
# M6 [change] `states_itself: [kind]` names a kind it answers whose status
#             its own code states, so its calls are not asked for it (#2800);
#             one it does not answer is named
# M7 [change] `answers: [...]` (the kinds it gives a status on) and `sees:
#             [...]` (the kinds it only reads) each name a kind once: a kind on
#             both lists is named
# M8 [change] (ADR-077 §9) a type that carries a quote lists the places its
#             quotes may name (quotes: [place, place.narrowing]), each a place of
#             the engine's closed list (config/quote-places.txt) and a narrowing
#             that place has; a stage's answers list theirs (answer_quotes:);
#             the lint names a type that carries a quote and lists none, and a
#             place or narrowing the engine does not have; a check of the
#             type may narrow them (check_quotes: <check>: [place, …]), each
#             place checked the same way
# M9 [change] (ADR-067 §5) a type may say which of the stage's calls write it;
#    handed is the engine's, and a stage file that declares it fails
#             (calls: [call, …], [] when only its code does; none, every call),
#             read by zb_manifest_records_decl_v; the lint names a call the
#             stage does not make
# M5 [change] (ADR-054 §1) the lint checks a stage file's records: the same
#             way, its reader a file of the plugin the stage runs
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"

print_test_header "a stage's records in its manifest (#2677, ADR-077)"
setup_test_env "manifest-records"
T="$(cd "$TEST_TEMP_DIR" && pwd)"
_has() { [[ "$1" == *"$2"* ]] && echo yes || echo no; }

# ── M1 ───────────────────────────────────────────────────────────────────────
_m="$T/m1.yaml"
printf '%s\n' 'id: x' 'id_prefix: XX' 'records:' '  creates: [finding, test]' '  sees: [finding]' 'outputs:' '  - id: a' > "$_m"
_c=""; _s=""
zb_manifest_records_v _c "$_m" creates; zb_manifest_records_v _s "$_m" sees
assert_eq "[M1] the kinds a stage creates and sees, space-separated" "finding test|finding" "$_c|$_s"
printf '%s\n' 'id: y' 'outputs:' '  - id: a' > "$_m"
zb_manifest_records_v _c "$_m" creates; _rc=$?
assert_eq "[M1] a manifest with no records: creates none" "0|" "$_rc|$_c"
printf '%s\n' 'id: x' 'records:' '  creates: [finding]' '  sees: [finding, test]' > "$T/m1b.yaml"
_n="$(cd "$REPO_ROOT" && bash -c 'source scripts/lib/manifest-records.sh; PATH=/nonexistent; zb_manifest_records_v v "'"$T"'/m1b.yaml" sees; zb_manifest_records_outputs_v o "'"$T"'/m1b.yaml"; printf "%s|%s" "$v" "$o"' 2>&1)"
assert_eq "[M1] read with no program (nothing on PATH)" "finding test|" "$_n"
printf '%s\n' 'id: z' 'outputs:' '  - id: z_result' '    type: z.json@1' '  - id: z_records' '    path: x' '    type: stage-output.json@1' '  - id: z_log' > "$_m"
_o=""; zb_manifest_records_outputs_v _o "$_m"
assert_eq "[M1] the outputs of type stage-output.json@1, by id" "z_records" "$_o"

# ── M2 ───────────────────────────────────────────────────────────────────────
_lint="$REPO_ROOT/scripts/lib/lint-records-rules.sh"
_fx="$T/fixture"; mkdir -p "$_fx/config" "$_fx/plugins/tool/s"
zb_test_record_rules "$_fx/config/records"
_lintm() {   # <manifest lines…> — the lint over one stage's manifest
    printf '%s\n' "$@" > "$_fx/plugins/tool/s/manifest.yaml"
    _o="$(bash "$_lint" "$_fx" 2>&1)"; _rc=$?
}
# finding is described by its rules file (#2860): a stage declares only its
# own types of it. A kind its stage file describes (test, here) has its
# description and a meaning for each word there.
_decl=(
  '  types:'
  '    finding:'
  '      slow-file:'
  '        description: "a test file far slower than the rest"'
  '        raise_when: "never"'
  '        fields: [check, files, quote]'
  '        quotes: [code, test]'
)
_kdecl=(
  '  kinds:'
  '    test:'
  '      description: "a test file s writes"'
  '      words:'
  '        written: "the test is written"' '        removed: "the test was taken out"' '        holds: "checked and found right"'
)
# #2754: a stage's records are in its one output file, its primary.
_out='  - id: s_records' ;_typ=$'    type: stage-output.json@1\n    primary: true'; _pth='    path: "${artifact_dir}/s-output.json"'
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' '  sees: [test]' "${_decl[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M2] a stage creating findings, with a prefix and a records output, passes" "0|" "$_rc|$_o"
_lintm 'id: s' 'records:' '  sees: [test]' 'outputs:' '  - id: s_result'
assert_eq "[M2] a stage that only sees needs neither" "0|" "$_rc|$_o"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [findng]' 'outputs:' "$_out" "$_typ"
assert_eq "[M2] a kind no rules file has fails, named" "1|yes" "$_rc|$(_has "$_o" "plugins/tool/s/manifest.yaml: records: findng is not a kind: config/records has no rules for it, and no stage file names any")"
_lintm 'id: s' 'records:' '  creates: [finding]' 'outputs:' "$_out" "$_typ"
assert_eq "[M2] creating with no id_prefix fails, named" "1|yes" "$_rc|$(_has "$_o" "creates records but has no id_prefix")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' 'outputs:' '  - id: s_result'
assert_eq "[M2] creating with no records output fails, named" "1|yes" "$_rc|$(_has "$_o" "creates records but its primary output is not of type stage-output.json@1")"
_lintm 'id: s' 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M2] a stage that creates nothing writes the one output file too: it passes (#2754)" "0|" "$_rc|$_o"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' 'outputs:' "$_out" '    path: "${artifact_dir}/s-recs.json"' "$_typ"
assert_eq "[M2] a records output not named <name>-output.json fails, named (its saved copy is found by that name)" "1|yes" "$_rc|$(_has "$_o" "s_records is a stage's output file: name it <name>-output.json")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' 'outputs:' "$_out" '    path: "${artifact_dir}/sub/s-output.json"' "$_typ"
assert_eq "[M2] a records output in a subfolder fails (the saved copy takes the artifact folder's own files)" "1|yes" "$_rc|$(_has "$_o" "s_records is a stage's output file: name it <name>-output.json")"
# #2754 (ADR-054): a stage file's one output file is named by the stage itself.
mkdir -p "$_fx/config/stages"
printf '%s\n' 'id: t' 'runs: s' 'outputs:' '  - id: t_output' '    path: "${artifact_dir}/other-output.json"' '    type: stage-output.json@1' '    primary: true' > "$_fx/config/stages/t.yaml"
_lintm 'id: s' 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M2] a stage file whose output file another stage's name names fails (#2754)" "1|yes" "$_rc|$(_has "$_o" "config/stages/t.yaml: t_output is the stage's output file: name it t-output.json")"
sed -i.bak 's#other-output#t-output#' "$_fx/config/stages/t.yaml"
_lintm 'id: s' 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M2] (guard) ...named by its own name, it passes" "0|" "$_rc|$_o"
rm -f "$_fx/config/stages/t.yaml" "$_fx/config/stages/t.yaml.bak"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]}" 'outputs:' "$_out" '    path: ${artifact_dir}/s-output.json   # its records' "$_typ"
assert_eq "[M2] an unquoted path with a comment after it passes" "0|" "$_rc|$_o"
_lintm 'id: s' 'records:' '  makes: [finding]'
assert_eq "[M2] another key under records: fails, named" "1|yes" "$_rc|$(_has "$_o" "records: makes is not creates, answers, sees, states_itself, stops_run, checks_every_finding, kinds, types, reader or answer_quotes")"
_lintm 'id: s' 'records:' '  sees:' '    - finding'
assert_eq "[M2] a list not written [a, b] fails, named" "1|yes" "$_rc|$(_has "$_o" "records: sees is written [kind, kind]")"

# ── M6 ───────────────────────────────────────────────────────────────────────
_lintm 'id: s' 'records:' '  answers: [test]' '  states_itself: [test]' 'outputs:' '  - id: s_result'
assert_eq "[M6] states_itself, of a kind it answers, passes (#2800)" "0|" "$_rc|$_o"
_lintm 'id: s' 'records:' '  answers: [change]' '  sees: [test]' '  states_itself: [test]' 'outputs:' '  - id: s_result'
assert_eq "[M6] states_itself of a kind it only sees fails, named" "1|yes" "$_rc|$(_has "$_o" "records: states_itself test is not a kind it answers")"

# ── M7 ───────────────────────────────────────────────────────────────────────
_lintm 'id: s' 'records:' '  answers: [test]' '  sees: [requirement]' 'outputs:' '  - id: s_result'
assert_eq "[M7] a kind it answers and another it only sees pass" "0|" "$_rc|$_o"
_lintm 'id: s' 'records:' '  answers: [test, change]' '  sees: [requirement, test]' 'outputs:' '  - id: s_result'
assert_eq "[M7] a kind on both lists fails, named" "1|yes" "$_rc|$(_has "$_o" "records: test is on answers and on sees: a kind it answers it sees")"
_lintm 'id: s' 'records:' '  answers: [nokind]' 'outputs:' '  - id: s_result'
assert_eq "[M7] a kind it answers is one of config/records" "1|yes" "$_rc|$(_has "$_o" "records: nokind is not a kind")"

# ── M5 ───────────────────────────────────────────────────────────────────────
mkdir -p "$_fx/config/stages" "$_fx/plugins/tool/s/lib"; : > "$_fx/plugins/tool/s/lib/r.sh"
_lints() {   # <stage file lines…> — the lint over one stage file running s
    printf 'id: s\nkind: tool\n' > "$_fx/plugins/tool/s/manifest.yaml"
    printf '%s\n' 'id: st' 'runs: s' "$@" > "$_fx/config/stages/st.yaml"
    _o="$(bash "$_lint" "$_fx" 2>&1)"; _rc=$?
}
_lints 'id_prefix: SS' 'records:' '  creates: [findng]' 'outputs:' "$_out" "$_typ"
assert_eq "[M5] a stage file's kind no rules file has fails, named" "1|yes" "$_rc|$(_has "$_o" "config/stages/st.yaml: records: findng is not a kind: config/records has no rules for it, and no stage file names any")"
_lints 'records:' '  sees: [test]' '  reader: lib/r.sh' 'outputs:' '  - id: s_result'
assert_eq "[M5] its reader is a file of the plugin it runs" "0|" "$_rc|$_o"
_lints 'records:' '  sees: [test]' '  reader: lib/missing.sh' 'outputs:' '  - id: s_result'
assert_eq "[M5] ...and one that is not is named" "1|yes" "$_rc|$(_has "$_o" "config/stages/st.yaml: records: reader lib/missing.sh is not a file of the plugin")"
unlink "$_fx/config/stages/st.yaml"

# ── M3 ───────────────────────────────────────────────────────────────────────
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' '  stops_run: true' "${_decl[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M3] stops_run: true on a stage that creates records passes" "0|" "$_rc|$_o"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' '  stops_run: false' "${_decl[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M3] ...and false" "0|" "$_rc|$_o"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' '  stops_run: yes' 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M3] any other value fails, named" "1|yes" "$_rc|$(_has "$_o" "records: stops_run is true or false")"
_lintm 'id: s' 'records:' '  sees: [test]' '  stops_run: true'
assert_eq "[M3] on a stage that creates nothing it fails, named" "1|yes" "$_rc|$(_has "$_o" "records: stops_run is for a stage that creates records")"

# ── M4 ───────────────────────────────────────────────────────────────────────
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding, test]' "${_kdecl[@]}" "${_decl[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] a stage that declares its kind's description, every word and its types passes" "0|" "$_rc|$_o"
declare -A _dv=(); zb_manifest_records_decl_v _dv "$_fx/plugins/tool/s/manifest.yaml"; _rc=$?
assert_eq "[M4] zb_manifest_records_decl_v reads each kind's description and words, and each type's" \
    "0|a test file s writes|the test was taken out|a test file far slower than the rest|never|check files quote" \
    "$_rc|${_dv[kind.test.description]:-}|${_dv[kind.test.word.removed]:-}|${_dv[type.finding.slow-file.description]:-}|${_dv[type.finding.slow-file.raise_when]:-}|${_dv[type.finding.slow-file.fields]:-}"
_n="$(cd "$REPO_ROOT" && bash -c 'source scripts/lib/manifest-records.sh; PATH=/nonexistent; declare -A d=(); zb_manifest_records_decl_v d "'"$_fx"'/plugins/tool/s/manifest.yaml"; printf "%s" "${d[kind.test.description]:-}"' 2>&1)"
assert_eq "[M4] read with no program" "a test file s writes" "$_n"
assert_eq "[M4] it leaves nothing behind in the caller's shell" "unset" "${_zmd_f+set}${_zmd_f-unset}"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding, test]' "${_decl[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] a created kind with no description fails, named" "1|yes" "$_rc|$(_has "$_o" "records: test has no description")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding, test]' "${_kdecl[@]:0:4}" '        written: "w"' '        holds: "h"' "${_decl[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] a word of the kind left out fails, named" "1|yes" "$_rc|$(_has "$_o" "records: test: the word removed has no meaning")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding, test]' "${_kdecl[@]}" '        shut: "x"' "${_decl[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] a word the kind lacks fails, named" "1|yes" "$_rc|$(_has "$_o" "records: test: shut is not a word of the kind")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]}" '    change:' '      t1:' '        description: "x"' '        raise_when: "x"' '        fields: [file]' 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] a type of a kind it does not create fails, named" "1|yes" "$_rc|$(_has "$_o" "records: type t1 is of change, which it does not create")"
# #2860 (ADR-077 §2): the finding is described by its rules file alone.
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' '  kinds:' '    finding:' '      description: "x"' '      words:' '        open: "x"' "${_decl[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[#2860/SN2] a stage file describing finding fails, named" "1|yes|yes" \
    "$_rc|$(_has "$_o" "records: finding is described by its rules file, never by a stage")|$(_has "$_o" "records: words for finding, which its rules file gives")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]/#        raise_when:*/}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] a type with no raise_when fails, named" "1|yes" "$_rc|$(_has "$_o" "records: type slow-file has no raise_when")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]/#        fields:*/        fields: [check, colour]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] a type field its kind lacks fails, named" "1|yes" "$_rc|$(_has "$_o" "records: type slow-file: colour is not a field of finding")"
# Audit F16/D11: a field ending in ? is optional, and is still a field of its kind.
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]/#        fields:*/        fields: [check, quote?]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] an optional field (quote?) of its kind passes" "0" "$_rc"
# (review on #2725) ...run where a file the name would match is (quotes): a
# field name is never a file pattern.
mkdir -p "$TEST_TEMP_DIR/glob4"; : > "$TEST_TEMP_DIR/glob4/quotes"
_rc4=0; (cd "$TEST_TEMP_DIR/glob4" && _lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]/#        fields:*/        fields: [check, quote?]}" 'outputs:' "$_out" "$_pth" "$_typ"; exit "$_rc") || _rc4=$?
assert_eq "[M4] ...and where a file the name would match is" "0" "$_rc4"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]/#        fields:*/        fields: [check, colour?]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M4] an optional field its kind lacks fails, named" "1|yes" "$_rc|$(_has "$_o" "records: type slow-file: colour is not a field of finding")"

# ── M8 ───────────────────────────────────────────────────────────────────────
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' '  answer_quotes: [code.added]' "${_decl[@]/#        quotes:*/        quotes: [code.added, code-before, issue, record]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M8] places of the engine's list, and a narrowing code has, pass" "0|" "$_rc|$_o"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]/#        quotes:*/}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M8] a type that carries a quote and lists no place fails, named" "1|yes" \
    "$_rc|$(_has "$_o" "records: type slow-file carries a quote and lists no place it may name: quotes: [place, …], of code, code-before, test, issue, record")"
_d8=("${_decl[@]/#        fields:*/        fields: [check, quote?]}"); _d8=("${_d8[@]/#        quotes:*/}")
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_d8[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M8] ...an optional quote too" "1|yes" \
    "$_rc|$(_has "$_o" "records: type slow-file carries a quote and lists no place it may name")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]/#        quotes:*/        quotes: [code, nowhere]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M8] a place the engine does not have fails, named" "1|yes" \
    "$_rc|$(_has "$_o" "records: type slow-file: nowhere is no place a quote may name; the places are code, code-before, test, issue, record")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]/#        quotes:*/        quotes: [issue.added]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M8] a narrowing its place does not have fails, named" "1|yes" \
    "$_rc|$(_has "$_o" "records: type slow-file: issue has no narrowing added")"
_lintm 'id: s' 'records:' '  answers: [test]' '  answer_quotes: [nowhere]' 'outputs:' '  - id: s_result'
assert_eq "[M8] an answer place the engine does not have fails, named" "1|yes" \
    "$_rc|$(_has "$_o" "records: answer_quotes: nowhere is no place a quote may name")"
_d9=("${_decl[@]}" '        check_quotes:' '          new-owner: [code-before]' '          status: [code, nowhere]')
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_d9[@]}" 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M8] a check's places are checked the same way: one the engine does not have fails, named" "1|yes" \
    "$_rc|$(_has "$_o" "records: type slow-file: check status: nowhere is no place a quote may name")"

# ── M9 ───────────────────────────────────────────────────────────────────────
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]}" '        calls: [main, check]' 'outputs:' "$_out" "$_pth" "$_typ" 'calls:' '  main: []' '  check: []'
assert_eq "[M9] a type written by calls the stage makes passes" "0|" "$_rc|$_o"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]}" '        calls: []' 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M9] ...and one no call writes" "0|" "$_rc|$_o"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]}" '        calls: [main, repo]' 'outputs:' "$_out" "$_pth" "$_typ" 'calls:' '  main: []' '  check: []'
assert_eq "[M9] a call the stage does not make fails, named" "1|yes" \
    "$_rc|$(_has "$_o" "records: type slow-file: repo is no call of the stage; its calls are main, check")"
_lintm 'id: s' 'id_prefix: SS' 'records:' '  creates: [finding]' "${_decl[@]}" '      handed:' '        description: "x"' '        raise_when: "never"' '        fields: [about]' 'outputs:' "$_out" "$_pth" "$_typ"
assert_eq "[M9] a stage file that declares handed fails, named: the engine gives it, in one form" "1|yes" \
    "$_rc|$(_has "$_o" "records: type handed is the engine's: a stage file never declares it")"
_m9="$T/m9.yaml"; printf '%s\n' 'id: s' 'records:' '  creates: [finding]' "${_decl[@]}" '        calls: [check]' '    test:' '      t2:' '        description: "x"' '        raise_when: "never"' '        fields: []' '        calls: []' > "$_m9"
declare -A _d9v=(); zb_manifest_records_decl_v _d9v "$_m9"
assert_eq "[M9] the calls are read; [] is none, and no list is every call" "check|set:|unset" \
    "${_d9v[type.finding.slow-file.calls]}|${_d9v[type.test.t2.calls]+set}:${_d9v[type.test.t2.calls]:-}|${_d9v[type.finding.no.calls]+set}${_d9v[type.finding.no.calls]-unset}"

print_test_results
exit $((FAIL > 0))
