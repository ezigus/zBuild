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
#              of a prompt), the words another stage may answer it with, which
#              of them are verdicts (another stage's check that settles where
#              the record stands, #2677) and which verdicts settle it
# RL2 [change] each kind's moves
# RL3 [change] each kind's fields and their JSON types
# RL4 [change] no rules file names a stage or holds a key outside the rules';
#              npm run lint checks the rules (scripts/lib/lint-records-rules.sh,
#              zb_rec_rules_check): a bad rules file fails it, named
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "each record kind's rules, as decided (#2675, #2677, ADR-077)"
setup_test_env "record-rules"

_rules="$REPO_ROOT/config/records"
_kinds=""
for _f in "$_rules"/*.json; do _k="${_f##*/}"; _kinds+="${_kinds:+ }${_k%.json}"; done
assert_eq "[RL1] one rules file for each of the six kinds" \
    "change design-part finding issue-text requirement test" "$_kinds"

_have="$(for _f in "$_rules"/*.json; do _k="${_f##*/}"; _k="${_k%.json}"
    jq -r --arg k "$_k" '. as $K
      | "kind \($k) initial=\($K.initial) states=\($K.states | join(",")) closed=\($K.closed | join(",")) answers=\($K.answers | join(",")) verdicts=\($K.verdicts | join(",")) settles=\($K.settles | join(","))",
        ($K.moves[] | "move \($k) \(.from | join(",")) > \(.to)"),
        ($K.fields | to_entries[] | "field \($k) \(.key) \(.value.type)")' "$_f" 2>&1; done)"

_want="$(cat <<'RULES'
kind change initial=open states=open,done,wrong,not-mine closed=done answers= verdicts= settles=
move change open > done
move change open > wrong
move change open > not-mine
move change done,wrong,not-mine > open
field change step string
field change files array
kind design-part initial=proposed states=proposed,removed closed=removed answers=done,wrong,not-mine verdicts=done,wrong settles=done
move design-part proposed > removed
move design-part removed > proposed
field design-part part string
field design-part requirements array
field design-part breaks array
kind finding initial=open states=open,confirmed,overturned,closed closed=overturned,closed answers=answered,assumed,not-mine verdicts= settles=
move finding open > confirmed
move finding open > overturned
move finding open,confirmed,overturned > closed
move finding closed > open
field finding check string
field finding about array
field finding quote string
field finding severity string
field finding score number
field finding proven boolean
field finding confirm_by string
field finding fix array
field finding source string
field finding handed_at number
field finding log string
kind issue-text initial=current states=current,superseded closed=superseded answers=clear,unclear verdicts=clear,unclear settles=
move issue-text current > superseded
field issue-text form string
field issue-text parts array
kind requirement initial=open states=open,removed,rejudge closed=removed answers=covered,untestable,met,not-met verdicts=met,not-met settles=met
move requirement open,rejudge > removed
move requirement open > rejudge
move requirement rejudge > open
field requirement limit boolean
field requirement source object
field requirement tag string
kind test initial=written states=written,removed closed=removed answers=passing,failing verdicts=passing,failing settles=passing
move test written > removed
field test file string
field test requirements array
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
assert_eq "[RL4] the rules hold only their own keys: no create, no by, no stage" \
    "_doc,answers,closed,fields,from,initial,moves,settles,states,to,type,verdicts " "$_keys"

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
_lintwith finding '.closed = ["closed", "shut"]'
assert_eq "[RL4] a closed state not the kind's fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: closed state shut is not one of its states"* ]] && echo yes || echo no)"
_lintwith test '.moves += [{"from": ["written"], "to": "gone"}]'
assert_eq "[RL4] a move to a state not the kind's fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: a move names unknown state gone"* ]] && echo yes || echo no)"
_lintwith requirement '.moves[0].by = ["intake"]'
assert_eq "[RL4] a move naming a stage fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: a move holds by, not a key of the rules"* ]] && echo yes || echo no)"
_lintwith requirement '.create = ["intake"]'
assert_eq "[RL4] a kind naming who creates it fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: create is not a key of the rules"* ]] && echo yes || echo no)"
_lintwith finding '.fields.check.by = ["any"]'
assert_eq "[RL4] a field naming who sets it fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: field check holds by, not a key of the rules"* ]] && echo yes || echo no)"
_lintwith finding '.answers = ["answered", "answered"]'
assert_eq "[RL4] an answer word given twice fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: answer answered is given twice"* ]] && echo yes || echo no)"
_lintwith change '.fields.step.type = "text"'
assert_eq "[RL4] a field type not JSON's fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"change: field step needs a JSON type"* ]] && echo yes || echo no)"
_lintwith finding '.fields["Bad-Name"] = {"type": "string"}'
assert_eq "[RL4] a field name that is no word (lower-case letters and _) fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: field Bad-Name is not a word"* ]] && echo yes || echo no)"
_lintwith requirement '.closed = {"x": "removed"}'
assert_eq "[RL4] closed states that are not a list of words fail the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: its closed states must be a list of words"* ]] && echo yes || echo no)"
_lintwith requirement '.closed = "removed"'
assert_eq "[RL4] one given as text, too" "1|yes" "$_rc|$([[ "$_o" == *"requirement: its closed states must be a list of words"* ]] && echo yes || echo no)"
# One form for every word of the rules: the one a reply line carries (ADR-077 §8).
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
for _key in initial states closed moves answers verdicts settles fields; do
    _lintwith test "del(.$_key)"
    assert_eq "[RL4] a kind with no $_key fails the lint, named: every key the code reads is there" "1|yes" "$_rc|$([[ "$_o" == *"test: it has no $_key"* ]] && echo yes || echo no)"
done
for _kv in "fields=null" "fields=false" "closed=false" "verdicts=null" "settles=false"; do
    _lintwith finding ".${_kv%%=*} = ${_kv#*=}"
    assert_eq "[RL4] ${_kv%%=*} given as ${_kv#*=} fails the lint, named: no default stands in for a key" "1|yes" "$_rc|$([[ "$_o" == *"finding: "*"${_kv%%=*}"* || "$_o" == *"finding: what settles it"* ]] && echo yes || echo no)"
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
_lintwith test '.verdicts += ["shut"]'
assert_eq "[RL4] a verdict that is not one of the kind's answer words fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"test: verdict shut is not one of its answers"* ]] && echo yes || echo no)"
_lintwith requirement '.settles = ["covered"]'
assert_eq "[RL4] a settling word that is not a verdict fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"requirement: settles covered, not one of its verdicts"* ]] && echo yes || echo no)"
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
