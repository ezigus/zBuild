#!/usr/bin/env bash
# tests/unit/prompts-name-no-stage-test.sh — a stage's prompt says what kind of
# record or output it means, never which stage makes it (audit E, F28; ADR-067
# §1: a stage never names another stage).
#
# Why: build was told to raise "a finding for design", design that "the tests
# are test-author's" and that steps are "in the order build follows them",
# issue-check (now intake's repository check) that it is shown "intake's
# requirements". A stage renamed, split
# or replaced left its name in every other stage's prompt; what the model must
# know is the kind (a design part, a test, a requirement).
#
# PN1 [change] build's prompt, design's prompt with its check's rules,
#              intake's repository check's prompt and the rule for what is unclear name no
#              stage: no stage id, and no stage as the one who acts ("design
#              must", "for design", "build changes", "build follows", "the
#              stage that writes"), in any case and whatever the punctuation
# PN2 [change] the record-form instructions build and test-author are given,
#              design's check's judging prompt and every message design's
#              checks send back, and a review lens's prompt name no stage
# The shared text describes a record or "you", never a stage: not by name, by a
# stand-in ("another stage", "its raiser") or a stage's name as a word
# (#2860, ADR-067 §3):
# SN1 the kinds block every prompt is shown
# SN2 each kind in it once; the finding once, from config/records/finding.json,
#     which describes it and each of its words
# SN3 a stage's own finding types, and no other stage's
# SN4 how to answer another's finding, only for a stage that makes a kind
# SN5 every kind and type text in the stage files and finding.json
# SN6 the rules for what is unclear and for outside assumptions
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "prompts name no stage (audit E, F28)"
setup_test_env "prompts-name-no-stage"

# _named <text> — the stage names it holds, one a line.
# shellcheck source=../lib/stage-named.sh
source "$REPO_ROOT/tests/lib/stage-named.sh"
_named() { zb_test_stage_named "$1"; }

_B="$( ( source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1; _build_compose_instructions ) 2>/dev/null)"
_D="$( ( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1; set +u; _judged=""; _design_judged_rules_v _judged; reply_copy="$TEST_TEMP_DIR/design-reply.txt" _design_prompt_text ) 2>/dev/null)"
_I="$( ( export ZBUILD_CURRENT_STAGE=intake; source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1; _irc_prompt "the issue" "RQONE-1: open — a requirement" "" ) 2>/dev/null)"
_U="$( ( source "$REPO_ROOT/scripts/lib/unclear.sh" >/dev/null 2>&1; printf '%s' "${ZB_UNCLEAR_NOT_YOURS:-}" ) 2>/dev/null)"

assert_eq "[PN1] (fixture) each prompt was composed" "yes|yes|yes|yes" \
    "$([[ "$_B" == *"step of the plan"* ]] && echo yes || echo no)|$([[ "$_D" == *"type: step"* ]] && echo yes || echo no)|$([[ "$_I" == *"ISSUE REQUIREMENTS"* ]] && echo yes || echo no)|$([[ -n "$_U" ]] && echo yes || echo no)"
assert_eq "[PN1] build's prompt names no stage" "" "$(_named "$_B")"
assert_eq "[PN1] design's prompt and its check's rules name no stage" "" "$(_named "$_D")"
assert_eq "[PN1] the repository check's prompt names no stage" "" "$(_named "$_I")"
assert_eq "[PN1] the rule for what is unclear names no stage" "" "$(_named "$_U")"

# ── PN2 ──────────────────────────────────────────────────────────────────────
_BR="$( ( source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1; set +u; _BUILD_STEP_DESC=("DSONE-1: a step"); _v=""; _build_records_instructions_v _v; printf '%s' "$_v" ) 2>/dev/null)"
_TR="$( ( source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1; set +u; _v=""; _ta_records_instructions_v _v; printf '%s' "$_v" ) 2>/dev/null)"
_DJ="$( ( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1; _dval_prompt_judge "RQONE-1" "DSONE-1" "RQLIM-1" "/base" ) 2>/dev/null)"
_DO="$( ( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1; _dval_prompt_own ) 2>/dev/null)"
# Every message design's checks send back, one per code its source lists.
_DM="$( ( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
    while IFS= read -r c; do _dck_plain "$c DSONE-1 RQONE-1 (x)" 2>/dev/null; printf '\n'; _dck_plain "$c (x)" 2>/dev/null; printf '\n'; done \
        < <(grep -ohE '^ +[A-Z][A-Z_]+\*\)' "$REPO_ROOT/plugins/agent/design/lib/checks-lib.sh" "$REPO_ROOT/plugins/agent/design/lib/checks-trace.sh" | tr -d ' *)') ) 2>/dev/null)"
_RL="$( ( source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" >/dev/null 2>&1; _rl_build_lens_prompt correctness "the change" "" "" ) 2>/dev/null)"
assert_eq "[PN2] (fixture) each was composed" "yes|yes|yes|yes|yes" \
    "$([[ -n "$_BR" ]] && echo yes || echo no)|$([[ -n "$_TR" ]] && echo yes || echo no)|$([[ "$_DJ" == *"REQUIREMENTS"*"LIMITS"* ]] && echo yes || echo no)|$([[ "$_DM" == *"DSONE-1"* ]] && echo yes || echo no)|$([[ -n "$_RL" ]] && echo yes || echo no)"
assert_eq "[PN2] build's record-form instructions name no stage" "" "$(_named "$_BR")"
assert_eq "[PN2] test-author's record-form instructions name no stage" "" "$(_named "$_TR")"
assert_eq "[PN2] design's check's judging prompt names no stage" "" "$(_named "$_DJ")"
assert_eq "[PN2] the messages design's checks send back name no stage" "" "$(_named "$_DM")"
assert_eq "[PN2] a review lens's prompt names no stage" "" "$(_named "$_RL")"

# ── TB2/TB3: test-author's and build's own texts (#2868) ─────────────────────
# Build's whole prompt with every part it can be given, its check's own part,
# and test-author's check's own part.
_BW="$( ( source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1; set +u
    _ZBD_SPECS=(DSONE-1); _BUILD_STEP_DESC=("DSONE-1: a step"); _v=""; _build_records_instructions_v _v
    _build_compose_prompt_body "$TEST_TEMP_DIR/bw.txt" "" "- DSONE-1: a step" "$(_build_compose_instructions)
$_v" "- a decision" "tests/one-test.sh" $'DSONE-1\ta behaviour\nDSTWO-1\ta doc\tdoc\nDSTRI-1' 1 "$(_build_compose_limits "$TEST_TEMP_DIR")"
    cat "$TEST_TEMP_DIR/bw.txt"; _build_steps_judge_own ) 2>/dev/null)"
_TW="$( ( source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1; set +u; _ta_check_own ) 2>/dev/null)"
assert_eq "[#2868/TB2] (fixture) each was composed, every part shown" "yes|yes" \
    "$([[ "$_BW" == *"THE PLAN'S DECISIONS"*"ACCEPTANCE TESTS"*"A SPEC tagged doc"*"Your job: for each answer to a step"* ]] && echo yes || echo no)|$([[ "$_TW" == *"TACHCK"* ]] && echo yes || echo no)"
assert_eq "[#2868/TB2] build's whole prompt and its check's own part name no stage" "" "$(zb_test_other_stage_words "$REPO_ROOT" "$_BW")"
assert_eq "[#2868/TB2] test-author's check's own part names no stage" "" "$(zb_test_other_stage_words "$REPO_ROOT" "$_TW")"
# Every text in a stage's code a model can be shown: every string in it (as
# tests/lib/bash-strings.awk reads them: quoted across lines, heredocs), and a
# lens's job text whole; three words or more, with code (a jq test, a [[ ]]) set
# aside. Logs are left out: no model is shown them.
_lits() {
    local f
    for f in "$@"; do
        case "$f" in
            *.sh) awk -f "$REPO_ROOT/tests/lib/bash-strings.awk" "$f" | tr '\036' '\n' ;;
            */config/prompts/default-rules.md) (source "$REPO_ROOT/scripts/lib/stage-prompt.sh" >/dev/null 2>&1; _sp_strip_comments < "$f") ;;   # the engine strips its <!-- notes -->
            *) cat "$f" ;;
        esac
    done | sed -E 's/\$\{[A-Za-z_][A-Za-z0-9_]*:?[-=+]([^}]*)\}/ \1 /g; s/\$\(\(?[^)]*(\)|$)/ /g; s/\$\{[^}]*\}//g; s/\$[A-Za-z_][A-Za-z0-9_]*//g; s/\\\([^)]*\)//g' \
        | grep -vE '^[[:space:]]*#( |$)' | grep -E '[A-Za-z]+ +[A-Za-z]+ +[A-Za-z]+' | grep -vE '==|\|\||&&|\]\]|\$\(' || true
}
_BTM="$(_lits "$REPO_ROOT"/plugins/agent/build/plugin.sh "$REPO_ROOT"/plugins/agent/build/lib/*.sh "$REPO_ROOT"/plugins/agent/test-author/plugin.sh "$REPO_ROOT"/plugins/agent/test-author/lib/*.sh)"
assert_eq "[#2868/TB3] (fixture) the texts were read: messages, reasons, summaries, prompts" "yes" \
    "$([[ "$_BTM" == *"traces to no step of the plan"* && "$_BTM" == *"fails on the code from before this change"* && "$_BTM" == *"secret(s)"* && "$_BTM" == *"Findings about your tests"* ]] && echo yes || echo no)"
assert_eq "[#2868/TB3] no text in test-author's or build's code names a stage" "" "$(zb_test_other_stage_words "$REPO_ROOT" "$_BTM")"

# ── DN1: design's check and its messages (#2866) ───────────────────────────
# Design's writing prompt as a first try and a later one, with every part it can
# be given: an issue, requirements, terms, limits, the code from before, records.
_dw() { ( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
    local rec="$1" _base_dir=/base _issue="the issue" reqv="RQONE-1: open — a requirement" \
        _terms="a term — what it means" _lims="- a limit" view="DSONE-1: proposed — a part" reply_copy=/reply
    _design_prompt_whole ) 2>/dev/null; }
# A plan that holds earlier work: a verdict (the writer's own code).
( source "$REPO_ROOT/scripts/lib/stage-result.sh"; stage_result_write "$TEST_TEMP_DIR/dw-rec.json" pass "a plan" '{}' ) >/dev/null 2>&1
_DW1="$(_dw "$TEST_TEMP_DIR/no-records.json")"; _DW2="$(_dw "$TEST_TEMP_DIR/dw-rec.json")"
assert_eq "[#2866/DN1] (fixture) both tries composed, every part shown" "yes|yes" \
    "$([[ "$_DW1" == *"There is no plan yet"*"Terms from the issue"*"Limits from the issue"*"What you must not do"* ]] && echo yes || echo no)|$([[ "$_DW2" == *"Your plan so far"*"/base"* ]] && echo yes || echo no)"
assert_eq "[#2866/DN1] design's writing prompt names no stage, first try or later" "|" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "$_DW1")|$(zb_test_other_stage_words "$REPO_ROOT" "$_DW2")"
# A claim about when other work happens: a time word and the work, or the work and a time word.
_order_claims() { grep -oiE "\b(before|after|once|until)\b (any|the|a|your) (code|change|tests?|plan|suite|build)( is| are)? (exists?|made|written|built|run|green)\b|\b(is|are) (written|made|built|run|put back|judged) (after|before|once|later)\b|\b(is|are) ([a-z]+ed|[a-z]+en) (after|before|by the time) (the|any|a|your|its)\b|\b(is|are) put back\b" <<< "$1" | sort -u | tr '\n' ';'; }
assert_eq "[#2866/DN3] (control) the claims removed are found" "are written after the;before any code exists;is put back;" \
    "$(_order_claims "would fail: after the build it is put back. the tests are written after the design, before any code exists")"
assert_eq "[#2873/NS3] (control) a claim in other words is found too" "is restored before the;" \
    "$(_order_claims "the version its author wrote is restored before the next build")"
_rd="$(mktemp -d "$TEST_TEMP_DIR/rd.XXXXXX")"
printf '%s\n' "x=\$(awk '{" "  print \$1 }' f) || { printf 'the build stage failed to read f\\n' >&2; return 1; }" "y=\"the plan says so\"" "z=(\"design test code\")   # not-model-facing" > "$_rd/f.sh"
assert_eq "[#2873/NS5] the reader leaves out a line that logs, even one that ends a string begun above it, and a line marked not-model-facing" "the plan says so" \
    "$(awk -f "$REPO_ROOT/tests/lib/bash-strings.awk" "$_rd/f.sh" | tr '\036' '\n' | grep -v '^$')"
printf '%s\n' 'r="the records: ${why:-the release stage left none}"' 'm="most often past the time limit the persist stage set — $(_slow "$x")"' > "$_rd/g.sh"
printf '%s\n' 'cat <<EOF   # not-model-facing' 'the intake stage, a program' 'EOF' 'cat <<EOF >&2' 'the hydrate stage, a log' 'EOF' 'cat <<EOF' 'the release stage, a prompt' 'EOF' > "$_rd/h.sh"
assert_eq "[#2873/NS5] a heredoc opened on a line marked not-model-facing, or on one that logs, is left out" \
    "stage, release" "$(zb_test_other_stage_words "$REPO_ROOT" "$(_lits "$_rd/h.sh")")"
assert_eq "[#2873/NS5] the text in a \${...:-default} is read, and a string holding a \$(...) is read around it" \
    "stage, persist, release" "$(zb_test_other_stage_words "$REPO_ROOT" "$(_lits "$_rd/g.sh")")"
assert_eq "[#2866/DN3] design's texts make no claim about when other work happens" "|||" \
    "$(_order_claims "$_DW1")|$(_order_claims "$_DW2")|$(_order_claims "$_DJ$_DO")|$(_order_claims "$_DM")"
assert_eq "[#2868/TB4] test-author's and build's texts make no claim about when other work happens" "||" \
    "$(_order_claims "$_BW")|$(_order_claims "$_TW")|$(_order_claims "$_BTM")"

# What counts (ADR-067 §3): a stage refers to itself as "this stage" or "this
# lens", never by name; a stage's name used as a verb is an action, not a stage.
assert_eq "[#2870/NS4] a stage referring to itself as this stage or this lens names no stage" "" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "Rules for this stage. A signal stopped this stage. What this lens looks for; as this lens judges.")"
assert_eq "[#2870/NS4] a stage's name used as a verb is an action, not a stage" "" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "Something the change must not build; never how to build it; a part a later change builds; nothing is to release.")"
assert_eq "[#2870/NS4] ...but a stage named, or itself by its name, or another lens, still counts" "stage, lens, build, design, release" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "the build stage; the security lens; the plan design wrote; release found it")"
assert_eq "[#2873/NS4] a file name, a path or an event name is a name, not a stage" "" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "kept in hydrate-output.json; see config/stages/build.yaml and the stage.cleanup.failed events")"
# Every text a model is shown comes from the files on one list, which the
# plain-words lint reads too (ADR-067 §3): a stage never names another stage,
# nor itself by name, and what other stages read names none. One rule for every
# file on it.
_ML="$REPO_ROOT/tests/model-facing-sources.txt"
_LISTED=(); while read -r _f _; do [[ -n "$_f" && "$_f" != \#* ]] && _LISTED+=("$_f"); done < "$_ML"
_unlisted=""
for _f in "$REPO_ROOT"/plugins/agent/*/plugin.sh "$REPO_ROOT"/plugins/agent/*/lib/*.sh "$REPO_ROOT"/plugins/agent/*/lenses/*.md; do
    [[ " ${_LISTED[*]} " == *" ${_f#"$REPO_ROOT"/} "* ]] || _unlisted+="${_f#"$REPO_ROOT"/} "
done
assert_eq "[#2873/ML1] every agent stage's file is on the list of files whose text reaches a model" "" "$_unlisted"
_missing=""
for _f in scripts/lib/{stage-prompt,records-seen,stage-previous-work,record-render,record-reply,stage-record-answers,record-file,record-decl}.sh \
    plugins/tool/test/lib/{acceptance-reason,own-checks}.sh plugins/tool/pr-delivery/{plugin.sh,lib/open.sh,lib/merge.sh} \
    plugins/tool/hydrate/{plugin.sh,lib/issue.sh} plugins/tool/teardown/plugin.sh; do
    [[ " ${_LISTED[*]} " == *" $_f "* ]] || _missing+="$_f "
done
assert_eq "[#2873/ML1] ...and so is every engine and tool file whose text a model reads" "" "$_missing"
_ALL="$(_lits "${_LISTED[@]/#/$REPO_ROOT/}")"
assert_eq "[#2870/NS2] (fixture) every stage's texts and the shared ones were read: a multi-line string, a Records format, each stage's reasons" "yes" \
    "$([[ "$_ALL" == *"the records file"* && "$_ALL" == *"What this lens looks for:"* && "$_ALL" == *"These rules are the same"* && "$_ALL" == *"its text under Records. If it does not do what the issue asks"* && "$_ALL" == *"Why your last try could not be used"* && "$_ALL" == *"No goal was taken in"* && "$_ALL" == *"the records shown could not be read"* && "$_ALL" == *"ran out of time before it finished"* ]] && echo yes || echo no)"
assert_eq "[#2870/NS2] no text in any stage's code, or the engine's shared text, names a stage but as this stage" "" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "$_ALL")"
assert_eq "[#2870/NS3] none of them makes a claim about when other work happens" "" "$(_order_claims "$_ALL")"
assert_eq "[#2866/DN1] design's check's judging prompt names no stage, by name, stand-in or word" "" "$(zb_test_other_stage_words "$REPO_ROOT" "$_DJ")"
assert_eq "[#2866/DN1] the messages design's checks send back name no stage, by name, stand-in or word" "" "$(zb_test_other_stage_words "$REPO_ROOT" "$_DM")"

# ── SN: the shared text (#2860) ─────────────────────────────────────────────
_others() { zb_test_other_stage_words "$REPO_ROOT" "$1"; }
_SNLIB='source "$REPO_ROOT/scripts/lib/helpers.sh"; source "$REPO_ROOT/core/plugin-registry/manifest-index.sh"; source "$REPO_ROOT/scripts/lib/manifest-records.sh"; source "$REPO_ROOT/scripts/lib/records-seen.sh"'
_SNST="hydrate intake design test-author build test issue-acceptance lens-correctness"
# shellcheck disable=SC2086  # the stages, one word each
# (review on #2860) the helper finds a stage named in the plural too.
assert_eq "[#2860/SN1] (fixture) a stage or stand-in in the plural is found" "raiser, design" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "the designs and its raisers")"
_KT="$( ( eval "$_SNLIB"; _v=""; zb_records_kinds_text_v _v "$REPO_ROOT/plugins" $_SNST; printf '%s' "$_v" ) 2>/dev/null)"
_own() {   # <stage> — the kinds block as that stage is shown it
    ( eval "$_SNLIB"; source "$REPO_ROOT/scripts/lib/stage-previous-records.sh"; _v=""
      _sp_kinds_own_v _v "$_KT" "$REPO_ROOT/config/stages/$1.yaml" ""; printf '%s' "$_v" ) 2>/dev/null
}
assert_eq "[#2860/SN1] (fixture) the kinds block was built" "yes" "$([[ "$_KT" == *"- requirement"* ]] && echo yes || echo no)"
assert_eq "[#2860/SN1] the kinds block names no stage, by name, stand-in or word" "" "$(_others "$_KT")"
for _k in issue-text requirement design-part test change finding; do
    assert_eq "[#2860/SN2] $_k is listed once, by what it is" "1" "$(grep -c "^- $_k: " <<< "$_KT")"
done
_FD="$(jq -r '.description // empty' "$REPO_ROOT/config/records/finding.json")"
assert_eq "[#2860/SN2] the finding is described by finding.json" "yes" \
    "$([[ -n "$_FD" && "$_KT" == *"- finding: $_FD"* ]] && echo yes || echo no)"
_FW="$(jq -r '"  - words: " + ([.words | to_entries[] | "\(.key) (\(.value))"] | join(", "))' "$REPO_ROOT/config/records/finding.json")"
assert_eq "[#2860/SN2] ...with its words, as finding.json gives them" "yes" \
    "$([[ "$_KT" == *$'\n- finding: '"$_FD"$'\n'"$_FW"* ]] && echo yes || echo no)"
assert_eq "[#2860/SN2] ...which gives each of its words a meaning" "" \
    "$(jq -r '[(.states + .answers + (.repoints // []))[] | . as $w | select(($w | type) == "string")] | unique - ([(input.words // {}) | keys[]]) | join(",")' \
        "$REPO_ROOT/config/records/finding.json" "$REPO_ROOT/config/records/finding.json" 2>/dev/null)"
_KB="$(_own build)"; _KI="$(_own intake)"
# (review on #2860) ...even when it is shown another stage's findings.
_KBT="$( ( eval "$_SNLIB"; source "$REPO_ROOT/scripts/lib/stage-previous-records.sh"; _v=""
    _sp_kinds_own_v _v "$_KT" "$REPO_ROOT/config/stages/build.yaml" $'### test — finding: x\n- TEONE-1 (opened by test): y'
    printf '%s' "$_v" ) 2>/dev/null)"
assert_eq "[#2860/SN3] build, shown the test stage's findings, gets its own types and none of that stage's" "yes|no" \
    "$([[ "$_KBT" == *"type handed:"* ]] && echo yes || echo no)|$([[ "$_KBT" == *"type failing-check:"* ]] && echo yes || echo no)"
assert_eq "[#2860/SN3] build is shown its own finding types and no other stage's" "yes|no" \
    "$([[ "$_KB" == *"type handed:"* ]] && echo yes || echo no)|$([[ "$_KB" == *"type misread:"* ]] && echo yes || echo no)"
assert_eq "[#2860/SN3] ...and intake its own" "yes|no" \
    "$([[ "$_KI" == *"type misread:"* ]] && echo yes || echo no)|$([[ "$_KI" == *"type failing-check:"* ]] && echo yes || echo no)"
assert_eq "[#2860/SN3] ...neither names a stage" "|" "$(_others "$_KB")|$(_others "$_KI")"
# (review on #2860) A kind is a stage's by a group it is shown, never by words
# in a record's text that happen to read like a group's heading.
_KL="$( ( eval "$_SNLIB"; source "$REPO_ROOT/scripts/lib/stage-previous-records.sh"; _v=""
    _sp_kinds_own_v _v "$_KT" "$REPO_ROOT/config/stages/lens-security.yaml" \
        $'### build — change: the code written\n- CHONE-1 (opened by build): step DSONE-3 — requirement: wiring done'
    printf '%s' "$_v" ) 2>/dev/null)"
assert_eq "[#2860/SN3] a record's text reading like a heading adds no kind" "yes|no" \
    "$([[ "$_KL" == *$'\n- change: '* ]] && echo yes || echo no)|$([[ "$_KL" == *$'\n- requirement: '* ]] && echo yes || echo no)"
# (review on #2860) A stage is told when it raises one of its own types: the
# raise_when its stage file gives, read here from that file.
_RW="$(sed -n '/^ *failing-check:/,/raise_when:/s/^ *raise_when: "\(.*\)"$/\1/p' "$REPO_ROOT/config/stages/test.yaml")"
assert_eq "[#2860/SN3] the test stage is told when to raise its own failing-check" "yes" \
    "$([[ -n "$_RW" && "$(_own test)" == *"type failing-check: "*"Raise one $_RW."* ]] && echo yes || echo no)"
_AF="$( ( source "$REPO_ROOT/scripts/lib/stage-prompt.sh" >/dev/null 2>&1; _v=""; zb_record_answer_form_v _v finding; printf '%s' "$_v" ) 2>/dev/null)"
_AC="$( ( source "$REPO_ROOT/scripts/lib/stage-prompt.sh" >/dev/null 2>&1; _v=""; zb_record_answer_form_v _v "change finding"; printf '%s' "$_v" ) 2>/dev/null)"
assert_eq "[#2860/SN4] a stage that makes only findings is not shown how to answer another's finding" "no" \
    "$([[ "$_AF" == *"not-mine"* ]] && echo yes || echo no)"
assert_eq "[#2860/SN4] ...one that makes a kind is" "yes" "$([[ "$_AC" == *"not-mine"* ]] && echo yes || echo no)"
assert_eq "[#2860/SN4] ...and the answer form names no stage" "|" "$(_others "$_AF")|$(_others "$_AC")"
_bad=""
for _f in "$REPO_ROOT"/config/stages/*.yaml; do
    _t="$( ( eval "$_SNLIB"; declare -A _dv=(); zb_manifest_records_decl_v _dv "$_f" || exit 0
        for _x in "${!_dv[@]}"; do
            [[ "$_x" =~ ^(kind\.[a-z-]+\.(description|word\..*)|type\..*\.(description|raise_when))$ ]] && printf '%s\n' "${_dv[$_x]}"
        done ) 2>/dev/null)"
    _w="$(_others "$_t")"; [[ -n "$_w" ]] && _bad+="${_f##*/}: $_w; "
done
_w="$(_others "$(jq -r '[.description // "", (.words // {})[]] | join("\n")' "$REPO_ROOT/config/records/finding.json")")"
[[ -n "$_w" ]] && _bad+="finding.json: $_w; "
assert_eq "[#2860/SN5] no kind or type text names a stage, by name, stand-in or word" "" "$_bad"
_UR="$( ( source "$REPO_ROOT/scripts/lib/unclear.sh" >/dev/null 2>&1; source "$REPO_ROOT/scripts/lib/outside-assumptions.sh" >/dev/null 2>&1
    printf '%s\n%s' "${ZB_UNCLEAR_NOT_YOURS:-}" "${ZB_OUTSIDE_ASSUMPTIONS_RULE:-}" ) 2>/dev/null)"
assert_eq "[#2860/SN6] (fixture) both rules were read" "yes" "$([[ "$_UR" == *"assumption"* && "$_UR" == *"unclear"* ]] && echo yes || echo no)"
assert_eq "[#2860/SN6] the rules for what is unclear and for outside assumptions name no stage" "" "$(_others "$_UR")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
