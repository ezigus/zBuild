#!/usr/bin/env bash
# tests/unit/lint-record-readers-test.sh — a stage's records are read with that
# stage's own reader, never a copy elsewhere (decided with the user 2026-12-07;
# ADR-077 amendment). scripts/lib/lint-record-readers.sh, in npm run lint.
#
# RR1 [change] a file outside a stage's plugin that selects one of the kinds the
#             stage declares a reader for (.kind == "<kind>") fails, naming the
#             file and the kind
# RR2 [change] the stage's own plugin may (its reader, its own code), and the
#             shared finding is read anywhere
# RR4 [change] any spelling of the comparison on a line (the kind quoted, on a
#             line naming kind) and any folder; two stages that create one kind
#             fail, named
# RR5 [change] a function a reader defines is defined nowhere outside its
#             plugin, but as the stand-in that loads the reader (_eo_reader)
# RR5 also: a results reader's functions, in any spelling (name(), name (),
#             function name); only the exact stand-in passes, never a comment
# RR6 [change] kinds and result names are one key space: one declares each
# RR7 [change] a stand-in names a key whose reader defines its function
# RR8 [change] (audit D5/F22, A2) a finding's fix naming a kind reads no
#             record: built (fix: "<kind>"), set (.fields.fix = "<kind>") or
#             compared by its words passes; a record selected by its kind
#             still fails
# NK4 (#2858, ADR-068 §4) a fix compared whole (.fix == / != "<word>") fails:
#             a fix names kinds as words
# RR9 [change] (audit A2, ADR-077: names from the kinds' definitions) a line
#             that names the finding kind (read from config/records: the kind
#             whose about holds an id) fails, saying rec_isfinding; tests aside
# RR10 [change] (ADR-054 §1) a stage's reader is declared in its stage file,
#             owned by the plugin the stage runs: a copy outside that plugin fails
# RR3 [change] npm run lint runs it (over the tree)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage's records are read with its own reader (#2678)"
setup_test_env "lint-record-readers"
LINT="$REPO_ROOT/scripts/lib/lint-record-readers.sh"

R="$TEST_TEMP_DIR/r"; mkdir -p "$R/plugins/agent/maker/lib" "$R/plugins/agent/user/lib" "$R/scripts/lib" "$R/core"
printf 'id: maker\nid_prefix: MK\nrecords:\n  creates: [thing, finding]\n  reader: lib/reader.sh\n' > "$R/plugins/agent/maker/manifest.yaml"
printf 'id: user\n' > "$R/plugins/agent/user/manifest.yaml"
printf 'jq %s\n' "'.records[] | select(.kind == \"thing\")'" > "$R/plugins/agent/maker/lib/reader.sh"
printf 'jq %s\n' "'.records[] | select(.kind == \"thing\")'" > "$R/plugins/agent/maker/lib/other.sh"
mkdir -p "$R/config/records"; cp "$REPO_ROOT/config/records/finding.json" "$R/config/records/"
printf 'jq %s\n' "'.records[] | select(rec_isfinding)'" > "$R/plugins/agent/user/lib/ok.sh"
_lint() { _o="$(bash "$LINT" "$R" 2>&1)"; _rc=$?; }

print_test_section "RR1–RR2"
_lint
assert_eq "[RR2] its own plugin may, and a finding is read anywhere (rec_isfinding): pass" "0" "$_rc"
printf 'jq %s\n' "'.records[] | select(.kind == \"thing\") | .fields.x'" > "$R/plugins/agent/user/lib/copy.sh"
printf 'x="$(jq %s f)"\n' "'[.records[] | select(.kind==\"thing\")]'" > "$R/scripts/lib/shared.sh"
_lint
assert_eq "[RR1] a copy of the reader elsewhere fails" "1" "$_rc"
assert_contains "[RR1] ...naming the file and the kind" "$_o" "plugins/agent/user/lib/copy.sh reads thing records"
assert_contains "[RR1] ...a shared library too" "$_o" "scripts/lib/shared.sh reads thing records"
printf 'grep -q %s f\n' "'\"kind\":\"thing\"'" > "$R/core/finder.sh"; mkdir -p "$R/core/x"; mv "$R/core/finder.sh" "$R/core/x/finder.sh"
_lint
assert_contains "[RR1] ...a file found by its compact form (\"kind\":\"<kind>\") too" "$_o" "core/x/finder.sh reads thing records"

print_test_section "RR4: any spelling, any folder; one creator a kind"
_one() {   # <relative file> <line> — a tree with only that copy
    rm -rf "$R/scripts/lib/shared.sh" "$R/plugins/agent/user/lib/copy.sh" "$R/core/x" "$R/deep"
    mkdir -p "$R/${1%/*}"; printf '%s\n' "$2" > "$R/$1"; _lint; rm -f "$R/$1"
}
_one "scripts/lib/a.sh" 'jq '"'"'select(.kind != "thing")'"'"''; assert_eq "[RR4] a != comparison fails" "1" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'select("thing" == .kind)'"'"''; assert_eq "[RR4] the kind first fails" "1" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'.kind | IN("thing")'"'"''; assert_eq "[RR4] IN(...) fails" "1" "$_rc"
_one "scripts/lib/a.sh" '{"kind": "thing"}'; assert_eq "[RR4] a space after the colon fails" "1" "$_rc"
_one "core/pipeline/sub/a.sh" 'jq '"'"'select(.kind == "thing")'"'"''; assert_eq "[RR4] a file in a deeper folder fails" "1" "$_rc"
_one "plugins/agent/user/lib/deep/a.sh" 'jq '"'"'select(.kind == "thing")'"'"''; assert_eq "[RR4] ...in a plugin's deeper folder too" "1" "$_rc"
_one "scripts/lib/a.sh" 'printf "thing done\n"; kind=x'; assert_eq "[RR4] the word alone, unquoted, passes" "0" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'.fields += {about: $id, fix: "thing"} | .kind = rec_findkind'"'"''; assert_eq "[RR8] a finding's fix built naming the kind passes" "0" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'.fields.fix = "thing" | .kind'"'"''; assert_eq "[RR8] ...or set to it passes" "0" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'select(any(.fields.fix | splits(" +"); . == "thing")) | .kind'"'"''; assert_eq "[RR8] ...or compared with it, by its words, passes" "0" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'select(.fields.fix == "thing")'"'"''; assert_eq "[#2858/NK4] a fix compared whole, as one word, fails" "1" "$_rc"
assert_contains "[#2858/NK4] ...saying a fix is compared by its words" "$_o" "scripts/lib/a.sh compares a fix as one word: a fix names kinds as words, so compare each"
_one "plugins/agent/user/lib/a.sh" 'jq '"'"'if .fix != "thing" then 1 else 2 end'"'"''; assert_eq "[#2858/NK4] ...!= too, in any folder" "1" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'select((.fields.fix // "") == "thing")'"'"''; assert_eq "[#2858/NK4] ...its null-safe spelling too" "1" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'select("thing" == .fields.fix)'"'"''; assert_eq "[#2858/NK4] ...the word first too" "1" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'select(.fields.fix != "")'"'"''; assert_eq "[#2858/NK4] a check that a fix is there compares no word: passes" "0" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'select(.kind and any(.fields.fix // "" | splits(" +") | select(. != ""); . == "thing"))'"'"''; assert_eq "[#2858/NK4] a fix compared by its words, empty words dropped, beside kind: passes" "0" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'select(.kind) | {prefix: "thing"}'"'"''; assert_eq "[RR8] a word ending in fix is no fix: a kind quoted in it still fails" "1" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'.fields += {about: $id, fix: "thing thing"} | .kind = rec_findkind'"'"''; assert_eq "[RR8] a fix naming kinds as words passes" "0" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'.kind as $fix | select($fix == "thing")'"'"''; assert_eq "[RR8] a variable named fix is no fix: a kind read through it fails" "1" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'def fix: .kind; select(fix == "thing")'"'"''; assert_eq "[RR8] ...nor a function named fix" "1" "$_rc"
_one "scripts/lib/a.sh" 'jq '"'"'[.records[] | select(.kind == "thing")] | .fields.fix = "thing"'"'"''; assert_eq "[RR8] a record selected by its kind beside a fix still fails" "1" "$_rc"
_one "plugins/agent/user/lib/a.sh" 'jq '"'"'select(.kind == "finding" and rec_live)'"'"''; assert_eq "[RR9] the finding kind named fails" "1" "$_rc"
assert_contains "[RR9] ...saying what to use" "$_o" "plugins/agent/user/lib/a.sh names the finding kind: read it with rec_isfinding"
_one "plugins/agent/maker/lib/a.sh" 'jq '"'"'select($o.kind != "finding")'"'"''; assert_eq "[RR9] ...in any spelling, even in the plugin that creates it" "1" "$_rc"
_one "core/a.sh" '{"kind": "finding"}'; assert_eq "[RR9] ...a JSON form too" "1" "$_rc"
_one "plugins/agent/user/lib/a.sh" 'jq '"'"'select(.kind | IN("finding", "test"))'"'"''; assert_eq "[RR9] ...IN(...)" "1" "$_rc"
_one "plugins/agent/user/lib/a.sh" 'jq '"'"'select(."kind" == ("finding"))'"'"''; assert_eq "[RR9] ...a quoted key, a bracketed name" "1" "$_rc"
_one "plugins/agent/user/lib/a.sh" 'jq '"'"'.kind as $k | select($k == "finding")'"'"''; assert_eq "[RR9] ...through a variable" "1" "$_rc"
_one "plugins/agent/user/lib/a.sh" 'jq '"'"'select(.fields.type == "finding")'"'"''; assert_eq "[RR9] a finding type is no kind: passes" "0" "$_rc"
_one "plugins/agent/user/lib/a.sh" 'jq '"'"'select(.kind == "test" or .fields.type == "finding")'"'"''; assert_eq "[RR9] ...on a line that also says kind" "0" "$_rc"
R0="$TEST_TEMP_DIR/r0"; mkdir -p "$R0/config/records" "$R0/plugins/agent/u/lib" "$R0/scripts/lib" "$R0/core"
cp "$REPO_ROOT/config/records/finding.json" "$R0/config/records/"; printf 'id: u\n' > "$R0/plugins/agent/u/manifest.yaml"
printf 'jq %s\n' "'select(.kind == \"finding\")'" > "$R0/plugins/agent/u/lib/a.sh"
bash "$LINT" "$R0" >/dev/null 2>&1; assert_eq "[RR9] ...in a tree where no stage declares a reader too" "1" "$?"
mkdir -p "$R/plugins/agent/maker2/lib"; printf 'id: maker2\nrecords:\n  creates: [thing]\n  reader: lib/reader.sh\n' > "$R/plugins/agent/maker2/manifest.yaml"
: > "$R/plugins/agent/maker2/lib/reader.sh"; _lint
assert_eq "[RR4] two stages that create one kind fail" "1" "$_rc"
assert_contains "[RR4] ...named" "$_o" "thing is created by plugins/agent/maker and plugins/agent/maker2"
rm -rf "$R/plugins/agent/maker2"

print_test_section "RR5: a reader's functions are defined only in its plugin"
printf 'maker_find() { :; }\n' >> "$R/plugins/agent/maker/lib/reader.sh"
printf 'maker_find() { echo copy; }\n' > "$R/scripts/lib/again.sh"; _lint; rm -f "$R/scripts/lib/again.sh"
assert_eq "[RR5] a reader's function defined again outside its plugin fails" "1" "$_rc"
assert_contains "[RR5] ...named" "$_o" "scripts/lib/again.sh defines maker_find, which plugins/agent/maker's reader defines"
printf 'maker_find() { _eo_reader thing maker_find "$@"; }\n' > "$R/scripts/lib/stub.sh"; _lint; rm -f "$R/scripts/lib/stub.sh"
assert_eq "[RR5] ...its one-line stand-in that loads the reader passes" "0" "$_rc"

print_test_section "RR5b–RR7: results readers, spellings, stand-ins, one key space"
mkdir -p "$R/plugins/tool/runner/lib"; printf 'id: runner\nresults:\n  provides: [run-log]\n  reader: lib/reader.sh\n' > "$R/plugins/tool/runner/manifest.yaml"
printf 'runner_find() { :; }\n' > "$R/plugins/tool/runner/lib/reader.sh"
_one "scripts/lib/a.sh" 'runner_find() { echo copy; }'; assert_eq "[RR5] a results reader's function copied fails" "1" "$_rc"
_one "scripts/lib/a.sh" 'function runner_find { echo copy; }'; assert_eq "[RR5] ...written function name {" "1" "$_rc"
_one "scripts/lib/a.sh" 'runner_find () { echo copy; }'; assert_eq "[RR5] ...written name ()" "1" "$_rc"
_one "scripts/lib/a.sh" 'runner_find() { echo copy; } # was _eo_reader run-log runner_find'; assert_eq "[RR5] ...a comment naming _eo_reader is no stand-in" "1" "$_rc"
_one "scripts/lib/a.sh" 'runner_find() { _eo_reader run-log runner_find "$@"; }'; assert_eq "[RR5] ...its exact stand-in passes" "0" "$_rc"
_one "scripts/lib/a.sh" 'other_find() { _eo_reader run-log other_find "$@"; }'
assert_eq "[RR7] a stand-in whose reader does not define its function fails" "1" "$_rc"
assert_contains "[RR7] ...named" "$_o" "other_find stands in for run-log, whose reader defines no other_find"
printf 'id: runner\nresults:\n  provides: [thing]\n  reader: lib/reader.sh\n' > "$R/plugins/tool/runner/manifest.yaml"; _lint
assert_eq "[RR6] a result named like a kind fails (one key space)" "1" "$_rc"
assert_contains "[RR6] ...named" "$_o" "thing is declared by plugins/agent/maker and plugins/tool/runner"
rm -rf "$R/plugins/tool/runner"

print_test_section "RR10: a reader in a stage file"
R10="$TEST_TEMP_DIR/r10"; mkdir -p "$R10/config/records" "$R10/config/stages" "$R10/plugins/agent/mk/lib" "$R10/scripts/lib" "$R10/core"
cp "$REPO_ROOT/config/records/finding.json" "$R10/config/records/"; printf 'id: mk\nkind: agent\n' > "$R10/plugins/agent/mk/manifest.yaml"
printf 'id: mk-stage\nruns: mk\nid_prefix: MK\nrecords:\n  creates: [gadget]\n  reader: lib/reader.sh\n' > "$R10/config/stages/mk-stage.yaml"
printf 'jq %s\n' "'select(.kind == \"gadget\")'" > "$R10/plugins/agent/mk/lib/reader.sh"
bash "$LINT" "$R10" >/dev/null 2>&1; assert_eq "[RR10] the plugin the stage runs reads its kind: pass" "0" "$?"
printf 'jq %s\n' "'select(.kind == \"gadget\")'" > "$R10/scripts/lib/c.sh"
_o="$(bash "$LINT" "$R10" 2>&1)"; assert_contains "[RR10] a copy elsewhere fails, named" "$_o" "scripts/lib/c.sh reads gadget records"

print_test_section "RR3: in npm run lint"
assert_contains "[RR3] npm run lint runs it" "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "lint-record-readers.sh"
assert_contains "[RR3] ...and so does the CI lint job" "$(cat "$REPO_ROOT/.github/workflows/test.yml")" "bash scripts/lib/lint-record-readers.sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
