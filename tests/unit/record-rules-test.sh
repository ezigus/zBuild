#!/usr/bin/env bash
# tests/unit/record-rules-test.sh — the shared record's rules, as decided
# (#2675, ADR-077 §2–§3).
#
# Why: config/records.json is the contract of who may change what, and
# scripts/lib/record-store.sh enforces whatever it says. A move given to the
# wrong stage, a first state changed, a field's type or setter changed, would
# pass every library test. This file states the decided rules line by line, so
# such a change fails until it is decided again and this file changes with it.
#
# RL1 [change] each kind's prefixes, who may create it, its first state and its
#              states are as decided, and which states are closed (left out of
#              a prompt, #2676 R2)
# RL2 [change] each kind's moves, and who may make each, are as decided
# RL3 [change] each kind's fields, their types and who may set each, are as
#              decided
# RL4 [change] npm run lint checks the rules are consistent
#              (scripts/lib/lint-records-rules.sh, zb_rec_rules_check): a bad
#              rules file fails it, named
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "the shared record's rules, as decided (#2675, ADR-077)"
setup_test_env "record-rules"

# The rules the library reads (ZBUILD_RECORD_RULES names another file, as there).
_rules="${ZBUILD_RECORD_RULES:-$REPO_ROOT/config/records.json}"
_have="$(jq -r '.kinds | to_entries[] | .key as $k | .value as $K
  | "kind \($k) prefixes=\($K.prefixes | join(",")) create=\($K.create | join(",")) initial=\($K.initial) states=\($K.states | join(","))",
    "closed \($k) \(($K.closed // []) | join(","))",
    ($K.moves[] | "move \($k) \(.from | join(",")) > \(.to) by \(.by | join(","))"),
    (($K.prefix_fields // {}) | to_entries[] | "prefixfield \($k) \(.key) \(.value | tojson)"),
    ($K.fields | to_entries[] | "field \($k) \(.key) \(.value.type) by \(.value.by | if length == 0 then "no stage" else join(",") end)")' "$_rules" 2>&1)"

_want="$(cat <<'RULES'
kind requirement prefixes=RQ,LM create=intake initial=open states=open,covered,met,untestable,removed,rejudge
closed requirement met,removed
prefixfield requirement RQ {"limit":false}
prefixfield requirement LM {"limit":true}
move requirement open,rejudge > covered by test-author
move requirement untestable > covered by test-author
move requirement open,covered,rejudge > untestable by test-author,design
move requirement covered > met by issue-acceptance
move requirement met > covered by issue-acceptance
move requirement open,covered,met,untestable,rejudge > removed by intake
move requirement open,covered,met,untestable > rejudge by engine
move requirement rejudge > open by intake
move requirement covered > open by test-author,engine
field requirement limit boolean by no stage
field requirement tag string by raiser,test-author
field requirement source object by raiser
field requirement evidence string by issue-acceptance
kind design-part prefixes=DS create=design initial=proposed states=proposed,done,wrong,not-mine,removed
closed design-part done,removed
move design-part proposed > done by build
move design-part proposed > wrong by build,test-author
move design-part done > wrong by build,test-author
move design-part proposed > not-mine by build
move design-part done,wrong,not-mine > proposed by raiser
move design-part proposed,done,wrong,not-mine > removed by raiser
field design-part part string by raiser
field design-part requirements array by raiser
field design-part breaks array by raiser
field design-part why string by build,test-author
kind test prefixes=TS create=test-author initial=written states=written,passing,failing,held-pass,removed
closed test removed
move test written,failing,held-pass > passing by test
move test written,passing,held-pass > failing by test
move test failing > held-pass by test
move test written,passing,failing,held-pass > removed by raiser
field test file string by raiser
field test requirements array by raiser
kind change prefixes=CH create=build initial=open states=open,done,wrong,not-mine
closed change done
move change open > done by raiser
move change open > wrong by raiser
move change open > not-mine by raiser
move change done,wrong,not-mine > open by raiser
field change step string by raiser
field change files array by raiser
kind finding prefixes=FN create=any initial=open states=open,answered,assumed,confirmed,overturned,closed
closed finding overturned,closed
move finding open > answered by any
move finding open > assumed by any
move finding assumed > confirmed by raiser
move finding assumed > overturned by raiser
move finding open,answered,confirmed,overturned > closed by raiser
move finding closed,answered > open by raiser
field finding check string by raiser
field finding about array by raiser
field finding quote string by raiser
field finding severity string by raiser
field finding score number by raiser
field finding proven boolean by raiser
field finding confirm_by string by raiser
field finding answer string by any
kind issue-text prefixes=IS create=engine initial=current states=current,superseded
closed issue-text superseded
move issue-text current > superseded by engine
field issue-text form string by engine
field issue-text parts array by engine
field issue-text verdict string by issue-check
RULES
)"

_n=0
while IFS= read -r _line; do
    [[ -n "$_line" ]] || continue
    _n=$((_n + 1))
    case "$_line" in
        kind*|closed*) _tag=RL1 ;;
        move*) _tag=RL2 ;;
        *) _tag=RL3 ;;
    esac
    _found=no
    [[ $'\n'"$_have"$'\n' == *$'\n'"$_line"$'\n'* ]] && _found=yes
    assert_eq "[$_tag] $_line" "yes" "$_found"
done <<< "$_want"
_m=0
while IFS= read -r _line; do [[ -n "$_line" ]] && _m=$((_m + 1)); done <<< "$_have"
assert_eq "[RL1] the rules hold nothing more than decided ($_n lines)" "$_n" "$_m"

_lint="$REPO_ROOT/scripts/lib/lint-records-rules.sh"
_fx="$TEST_TEMP_DIR/fixture"; mkdir -p "$_fx/config" "$_fx/plugins/agent/intake"
printf 'id: intake\nkind: agent\nid_prefix: RQ\nlimit_id_prefix: LM\n' > "$_fx/plugins/agent/intake/manifest.yaml"
cp "$_rules" "$_fx/config/records.json"
_o="$(bash "$_lint" "$_fx" 2>&1)"; _rc=$?
assert_eq "[RL4] the lint passes the decided rules" "0" "$_rc"
jq '.kinds.change.initial = "begun"' "$_rules" > "$_fx/config/records.json"
_o="$(bash "$_lint" "$_fx" 2>&1)"; _rc=$?
assert_eq "[RL4] rules whose first state is not the kind's fail the lint" "1" "$_rc"
assert_contains "[RL4] naming it" "$_o" "change: first state begun"
jq '.kinds.finding.closed = ["closed", "shut"]' "$_rules" > "$_fx/config/records.json"
_o="$(bash "$_lint" "$_fx" 2>&1)"; _rc=$?
assert_eq "[RL4] a closed state the kind does not have fails the lint, named" "1|yes" "$_rc|$([[ "$_o" == *"finding: closed state shut is not one of its states"* ]] && echo yes || echo no)"
_inlint=no; [[ "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" == *"bash scripts/lib/lint-records-rules.sh"* ]] && _inlint=yes
assert_eq "[RL4] npm run lint runs it" "yes" "$_inlint"

print_test_results
