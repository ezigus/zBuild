#!/usr/bin/env bash
# tests/unit/record-rules-test.sh — each record kind's rules, as decided
# (#2675, #2677, ADR-077 §2).
#
# Why: config/records/<kind>.json is the contract of what a record may do, and
# scripts/lib/record-file.sh enforces whatever it says. A state, move, answer
# word or field changed would pass every library test. This file states the
# decided rules line by line, so such a change fails until it is decided again
# and this file changes with it. No rule names a stage (#2677): a record's
# raiser makes every move and sets every field, and any other stage answers.
#
# RL1 [change] each kind's first state, its states, its closed states (left out
#              of a prompt) and the words another stage may answer it with: a
#              finding's answers (fixed, wrong, not mine), and holds for every other kind, a stage's
#              status that it checked the record (one that finds it wrong
#              raises a finding; there are no verdicts, decided 2026-12-05)
# RL2 [change] each kind's moves (audit A2: a confirmed finding goes back to
#              open when what its check judged it against changes; audit F30:
#              one confirmed and later judged wrong is overturned, never closed)
# RL3 [change] each kind's fields and their JSON types; a finding is about
#              one record (about: its id) and names the one kind that must
#              change (fix: a kind of the rules; audit A2, 2026-12-11: each
#              id a finding names is its own finding) and the files (files),
#              never who fixes it;
#              every kind has a type field: the type its creating stage
#              declares in its manifest (#2677 step 5)
# RL4 [change] no rules file names a stage or holds a key outside the rules'
#              (a list field may be marked lines: true, #2678; a text
#              field may say it holds an id or a kind: holds);
#              npm run lint checks the rules (scripts/lib/lint-records-rules.sh,
#              zb_rec_rules_check): a bad rules file fails it, named
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "each record kind's rules, as decided (#2675, #2677, ADR-077)"
setup_test_env "record-rules"

# The tree's rules, as the record library lists them (record-rules.sh).
_rules="$TEST_TEMP_DIR/rules"; zb_test_record_rules "$_rules"
_kinds=""
for _f in "$_rules"/*.json; do _k="${_f##*/}"; _kinds+="${_kinds:+ }${_k%.json}"; done
assert_eq "[RL1] one rules file for each of the six kinds" \
    "change design-part finding issue-text requirement test" "$_kinds"

_have="$(for _f in "$_rules"/*.json; do _k="${_f##*/}"; _k="${_k%.json}"
    jq -r --arg k "$_k" '. as $K
      | "kind \($k) initial=\($K.initial) states=\($K.states | join(",")) closed=\($K.closed | join(",")) answers=\($K.answers | join(","))",
        ($K.moves[] | "move \($k) \(.from | join(",")) > \(.to)"),
        ($K.fields | to_entries[] | "field \($k) \(.key) \(.value.type)\(if .value.holds then " holds=\(.value.holds)" else "" end)")' "$_f" 2>&1; done)"

_want="$(cat <<'RULES'
kind change initial=open states=open,done,wrong,not-mine closed=done answers=holds
move change open,wrong,not-mine > done
move change open,done,not-mine > wrong
move change open,done,wrong > not-mine
move change done,wrong,not-mine > open
field change step string
field change files array
field change type string
field change quote string
field change digest string
field change work array
field change unchecked string
kind design-part initial=proposed states=proposed,removed closed=removed answers=holds
move design-part proposed > removed
move design-part removed > proposed
field design-part type string
field design-part tag string
field design-part requirements array
field design-part evidence string
field design-part parts array
field design-part areas array
field design-part serves array
field design-part work array
field design-part files array
field design-part path string
kind finding initial=open states=open,confirmed,overturned,closed closed=overturned,closed answers=fixed,wrong,not-mine,not-required
move finding open > confirmed
move finding open,confirmed > overturned
move finding open,confirmed,overturned > closed
move finding confirmed > open
field finding check string
field finding about string holds=id
field finding fix string holds=kind
field finding files array
field finding quote string
field finding failure string
field finding severity string
field finding proven boolean
field finding confirm_by string
field finding source string
field finding log string
field finding type string
field finding doc string
field finding before string
field finding work string
field finding judged string
field finding answered string
field finding category string
field finding outcome string
field finding same_as string holds=id
field finding introduced boolean
field finding trigger string
field finding unchecked string
field finding issue string
field finding reason string
field finding raised string
kind issue-text initial=current states=current,superseded closed=superseded answers=holds
move issue-text current > superseded
field issue-text form string
field issue-text parts array
field issue-text type string
kind requirement initial=open states=open,removed,rejudge closed=removed answers=holds
move requirement open,rejudge > removed
move requirement open > rejudge
move requirement rejudge > open
field requirement limit boolean
field requirement source array
field requirement tag string
field requirement type string
kind test initial=written states=written,removed closed=removed answers=holds
move test written > removed
field test file string
field test requirements array
field test type string
field test digest string
RULES
)"

_n=0
while IFS= read -r _line; do
    [[ -n "$_line" ]] || continue
    _n=$((_n + 1))
    case "$_line" in kind*) _tag=RL1 ;; move*) _tag=RL2 ;; *) _tag=RL3 ;; esac
    _found=no
    [[ $'\n'"$_have"$'\n' == *$'\n'"$_line"$'\n'* ]] && _found=yes
    assert_eq "[$_tag] $_line" "yes" "$_found"
done <<< "$_want"
_m=0
while IFS= read -r _line; do [[ -n "$_line" ]] && _m=$((_m + 1)); done <<< "$_have"
assert_eq "[RL1] the rules hold nothing more than decided ($_n lines)" "$_n" "$_m"

# ── RL4: no stage named; the lint ────────────────────────────────────────────
_keys="$(jq -r '[keys[], (.moves[] | keys[]), (.fields[] | keys[])] | unique | join(",")' "$_rules"/*.json | sort -u | tr '\n' ' ')"
# Each file's keys; design-part's fields mark one list lines (#2678); a finding's
# every_type names the fields the shared library sets on any type (audit F16);
# a requirement's raiser_owes, the states it waits on its raiser in (audit D2/D3);
# every kind's gone, its closed states never brought back (audit F30); the
# finding's description and words, which it alone gives (#2860, ADR-077 §2);
# the change's the_change, its records the change the branch commits (ADR-077 §5);
# design-part's no_status, the types no stage owes a status on (ADR-077 §6);
# the finding's measured, the fields measured again on every run (ADR-077 §2);
# a requirement's source marked anew, given anew in rejudge (ADR-077 §8, #2660);
# a change's every_type, unchecked: a quote not found keeps its record, marked (ADR-077 §9);
# a step's and a change's work, each piece serving what the record serves (within; ADR-077 §2).
assert_eq "[RL4] the rules hold only their own keys: no create, no by, no stage" \
    "_doc,anew,answers,closed,fields,from,gone,initial,moves,raiser_owes,states,to,type _doc,answers,closed,description,every_type,fields,from,gone,holds,initial,measured,moves,repoints,reported,states,to,to_author,type,words _doc,answers,closed,every_type,fields,from,gone,initial,lines,moves,states,the_change,to,type,within _doc,answers,closed,fields,from,gone,initial,lines,moves,no_status,states,to,type,within _doc,answers,closed,fields,from,gone,initial,moves,states,to,type " "$_keys"

_lint="$REPO_ROOT/scripts/lib/lint-records-rules.sh"
_fx="$TEST_TEMP_DIR/fixture"; mkdir -p "$_fx/config"
_lintwith() {   # <kind> <jq edit> — the lint over the decided rules with one kind edited
    rm -rf "$_fx/config/records"; cp -R "$_rules" "$_fx/config/records"
    [[ -z "${1:-}" ]] || jq "$2" "$_rules/$1.json" > "$_fx/config/records/$1.json"
    _o="$(bash "$_lint" "$_fx" 2>&1)"; _rc=$?
}
_lintwith
assert_eq "[RL4] the lint passes the decided rules" "0|" "$_rc|$_o"
_lintwith change '.initial = "begun"'
assert_eq "[RL4] a first state not the kind's fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"change: first state begun is not one of its states"* ]] && echo yes || echo no)"
# ADR-077 §2: a field of pieces (within) is a lines list naming another list or text field of its kind.
_lintwith change 'del(.fields.work.lines)'
assert_eq "[RL4] within on a field that is no lines list fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"change: field work is marked within, and only a lines list is"* ]] && echo yes || echo no)"
_lintwith change '.fields.work.within = "nothing"'
assert_eq "[RL4] within naming no field of the kind fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"change: field work is marked within"* ]] && echo yes || echo no)"
_lintwith finding '.closed = ["closed", "shut"]'
assert_eq "[RL4] a closed state not the kind's fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: closed state shut is not one of its states"* ]] && echo yes || echo no)"
_lintwith test '.moves += [{"from": ["written"], "to": "gone"}]'
assert_eq "[RL4] a move to a state not the kind's fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: a move names unknown state gone"* ]] && echo yes || echo no)"
_lintwith requirement '.moves[0].by = ["intake"]'
assert_eq "[RL4] a move naming a stage fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: a move holds by, not a key of the rules"* ]] && echo yes || echo no)"
# Audit F16: every_type names the fields any type of the kind may carry (set by
# the shared library, never by one stage), each a field of the kind.
_lintwith finding '.every_type = ["judged", "answered"]'
assert_eq "[RL4] every_type naming fields of the kind passes" "0" "$_rc"
# Decided with the user 2026-12-27: the fields a check measures again on every
# run are the kind file's (measured), each a field of the kind (ADR-077 §2).
assert_eq "[RL4] a finding's failure is measured again on every run" "failure" "$(jq -r '(.measured // []) | join(",")' "$_rules/finding.json")"
_lintwith finding '.measured = ["colour"]'
assert_eq "[RL4] measured naming a field the kind lacks fails, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: measured names colour, not a field"* ]] && echo yes || echo no)"
_lintwith finding '.every_type = ["judged", "colour"]'
assert_eq "[RL4] every_type naming a field the kind lacks fails, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: every_type names colour, not a field"* ]] && echo yes || echo no)"
# Decided with the user 2026-12-14: which answer words re-point a finding
# rather than answer it is the kind file's (repoints), each an answer word.
assert_eq "[RL4] a finding's not-mine re-points it; fixed and wrong answer it" "not-mine" \
    "$(jq -r '.repoints | join(",")' "$_rules/finding.json")"
_lintwith finding '.repoints = ["passed"]'
assert_eq "[RL4] repoints naming a word that is no answer fails, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: repoints names passed, not an answer"* ]] && echo yes || echo no)"
# ADR-068 §4: the answer words that, once the raiser's check closes the finding,
# leave it to the issue's author are the kind file's (to_author), each an answer word.
assert_eq "[RL4] a finding's not-required leaves it to the issue's author" "not-required" \
    "$(jq -r '(.to_author // []) | join(",")' "$_rules/finding.json")"
_lintwith finding '.to_author = ["passed"]'
assert_eq "[RL4] to_author naming a word that is no answer fails, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: to_author names passed, not an answer"* ]] && echo yes || echo no)"
# Audit D2/D3 (decided with the user 2026-12-14): the states in which a record
# waits on its raiser are the kind file's (raiser_owes), each a state of it.
assert_eq "[RL4] a requirement in rejudge waits on its raiser" "rejudge" "$(jq -r '.raiser_owes | join(",")' "$_rules/requirement.json")"
_lintwith requirement '.raiser_owes = ["pending"]'
assert_eq "[RL4] raiser_owes naming a state the kind lacks fails, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: raiser_owes names pending, not a state"* ]] && echo yes || echo no)"
# ADR-077 §5: the kind whose records are the change the branch commits says so
# (the_change, true or false); a stage that sees it answers at the commit.
assert_eq "[#2834/RL4] the change kind says its records are the change the branch commits" "true" "$(jq -r '.the_change' "$_rules/change.json")"
_lintwith change '.the_change = "yes"'
assert_eq "[#2834/RL4] the_change that is not true or false fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"change: the_change is true or false"* ]] && echo yes || echo no)"
_lintwith requirement '.create = ["intake"]'
assert_eq "[RL4] a kind naming who creates it fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: create is not a key of the rules"* ]] && echo yes || echo no)"
_lintwith finding '.fields.check.by = ["any"]'
assert_eq "[RL4] a field naming who sets it fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: field check holds by, not a key of the rules"* ]] && echo yes || echo no)"
_lintwith finding '.answers = ["answered", "answered"]'
assert_eq "[RL4] an answer word given twice fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: answer answered is given twice"* ]] && echo yes || echo no)"
_lintwith change '.fields.step.type = "text"'
assert_eq "[RL4] a field type not JSON's fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"change: field step needs a JSON type"* ]] && echo yes || echo no)"
# #2678: a list written one item a line (lines: true) is a key of the rules,
# on a list field only, and only as true.
assert_eq "[RL4] the decided rules mark a list field lines (design's SPEC parts)" "true" "$(jq -r '.fields.parts.lines' "$_rules/design-part.json")"
_lintwith change '.fields.step.lines = true'
assert_eq "[RL4] lines on a field that is no list fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"change: field step is marked lines, and only a list (array) field is"* ]] && echo yes || echo no)"
_lintwith design-part '.fields.parts.lines = "yes"'
assert_eq "[RL4] lines that is not true fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"design-part: field parts is marked lines, and only a list (array) field is"* ]] && echo yes || echo no)"
_lintwith requirement '.fields.source.anew = "yes"'
assert_eq "[RL4] anew that is not true fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: field source is marked anew, and only true"* ]] && echo yes || echo no)"
# Audit A2 (2026-12-11): a text field may say what it holds (holds): the id of
# a record (id) or a kind of the rules (kind); a list field never does.
_lintwith change '.fields.files.holds = "id"'
assert_eq "[RL4] holds on a field that is not text fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"change: field files says what it holds, and only a text (string) field does"* ]] && echo yes || echo no)"
_lintwith finding '.fields.about.holds = "ids"'
assert_eq "[RL4] holds naming no id or kind fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: field about holds ids: it holds an id or a kind"* ]] && echo yes || echo no)"
_lintwith finding '.fields["Bad-Name"] = {"type": "string"}'
assert_eq "[RL4] a field name that is no word (lower-case letters and _) fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: field Bad-Name is not a word"* ]] && echo yes || echo no)"
_lintwith requirement '.closed = {"x": "removed"}'
assert_eq "[RL4] closed states that are not a list of words fail the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: its closed states must be a list of words"* ]] && echo yes || echo no)"
_lintwith requirement '.closed = "removed"'
assert_eq "[RL4] one given as text, too" "1|yes" "$_rc|$([[ "$_o" == *"requirement: its closed states must be a list of words"* ]] && echo yes || echo no)"
# One form for every word of the rules: the one a reply line carries (ADR-067 §5).
_lintwith requirement '.initial = ["open"]'
assert_eq "[RL4] a first state that is not a word fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *'requirement: first state ["open"] is not one of its states'* ]] && echo yes || echo no)"
_lintwith test '.states += ["in_review"]'
assert_eq "[RL4] a state a reply line cannot carry fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: its states must be a list of words"* ]] && echo yes || echo no)"
_lintwith finding '.answers += ["won_t"]'
assert_eq "[RL4] an answer word a reply line cannot carry fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: its answers must be a list of words"* ]] && echo yes || echo no)"
_lintwith finding '.fields.a_ = {"type": "string"}'
assert_eq "[RL4] a field name a reply's field line cannot carry fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: field a_ is not a word"* ]] && echo yes || echo no)"
_lintwith finding '.fields = ["about"]'
assert_eq "[RL4] fields that are not an object fail the lint, named, not jq's error" "1|yes" "$_rc|$([[ "$_o" == *"finding: its fields must be an object"* ]] && echo yes || echo no)"
for _key in initial states closed moves answers fields; do
    _lintwith test "del(.$_key)"
    assert_eq "[RL4] a kind with no $_key fails the lint, named: every key the code reads is there" "1|yes" "$_rc|$([[ "$_o" == *"test: it has no $_key"* ]] && echo yes || echo no)"
done
for _kv in "fields=null" "fields=false" "closed=false" "answers=null"; do
    _lintwith finding ".${_kv%%=*} = ${_kv#*=}"
    assert_eq "[RL4] ${_kv%%=*} given as ${_kv#*=} fails the lint, named: no default stands in for a key" "1|yes" "$_rc|$([[ "$_o" == *"finding: "*"${_kv%%=*}"* ]] && echo yes || echo no)"
done
for _ty in str ring null '""' '["string"]'; do
    _lintwith finding ".fields.check.type = $( [[ "$_ty" == \"* || "$_ty" == \[* ]] && printf '%s' "$_ty" || printf '"%s"' "$_ty")"
    assert_eq "[RL4] a field type that is only part of a JSON type ($_ty) fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: field check needs a JSON type"* ]] && echo yes || echo no)"
done
_lintwith finding '.fields.kind = {"type": "string"}'
assert_eq "[RL4] a field named kind fails the lint, named: a reply's kind line is the record's kind" "1|yes" "$_rc|$([[ "$_o" == *"finding: field kind is not a word"* ]] && echo yes || echo no)"
_lintwith test '.moves[0] = "x"'
assert_eq "[RL4] a move that is not an object fails the lint, named, not jq's error" "1|yes" "$_rc|$([[ "$_o" == *"test: its moves must be a list of {from: [states], to: state}"* ]] && echo yes || echo no)"
_lintwith finding '.fields.about = "string"'
assert_eq "[RL4] a field that is not an object of {type} fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: its fields must be an object of {type}"* ]] && echo yes || echo no)"
_lintwith test '.moves[0].to = "in_review"'
assert_eq "[RL4] a move to a state a reply line cannot carry fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: its moves must be a list of {from: [states], to: state}"* ]] && echo yes || echo no)"
_lintwith test '.moves[0].from = "written"'
assert_eq "[RL4] a move whose from is not a list of states fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: its moves must be a list of {from: [states], to: state}"* ]] && echo yes || echo no)"
_lintwith test 'del(.moves)'
assert_eq "[RL4] a kind with no list of moves fails the lint, named: the writer and the parser need one" "1|yes" "$_rc|$([[ "$_o" == *"test: its moves must be a list of {from: [states], to: state}"* ]] && echo yes || echo no)"
_lintwith finding '.fields["files-touched"] = {"type": "string"}'
assert_eq "[RL4] one that starts as a word and then is not fails it too" "1|yes" "$_rc|$([[ "$_o" == *"finding: field files-touched is not a word"* ]] && echo yes || echo no)"
for _vk in verdicts settles; do
    _lintwith test ".$_vk = [\"holds\"]"
    assert_eq "[RL4] a kind has no $_vk (there are no verdicts): one fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: $_vk is not a key of the rules"* ]] && echo yes || echo no)"
done
_lintwith test '.answers = "passing"'
assert_eq "[RL4] answers that are not a list of words fail the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: its answers must be a list of words"* ]] && echo yes || echo no)"
_lintwith finding '.initial = "x\u001b]0;T\u0007\u009b31m"'
assert_eq "[RL4] the lint prints no control character from the rules file it names" "1|no" \
    "$_rc|$([[ "$_o" == *$'\e'* || "$_o" == *$'\a'* || "$_o" == *$'\302\233'* ]] && echo yes || echo no)"
printf '' > "$_fx/config/records/test.json"; _o="$(bash "$_lint" "$_fx" 2>&1)"; _rc=$?
assert_eq "[RL4] a rules file that is not one JSON object fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: the rules file is not one JSON object"* ]] && echo yes || echo no)"
rm -rf "$_fx/config/records"; mkdir -p "$_fx/config/records"; _o="$(bash "$_lint" "$_fx" 2>&1)"; _rc=$?
assert_eq "[RL4] a folder with no rules fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"no record rules in $_fx/config/records"* ]] && echo yes || echo no)"
_inlint=no; [[ "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" == *"bash scripts/lib/lint-records-rules.sh"* ]] && _inlint=yes
assert_eq "[RL4] npm run lint runs it" "yes" "$_inlint"

print_test_results
