#!/usr/bin/env bash
# plugins/agent/design/lib/checks-lib.sh — the helpers of design's scripted checks
# (_dck_*), moved as they were from checks.sh, which sources it, to keep that
# file under 500 lines (ADR-076).
#
# Sourced library (by checks.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_CHECKS_LIB_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_CHECKS_LIB_LOADED=1

# _dck_unclear_bad_v <array> <design_md> [issue_text] — each UNCLEAR line
# outside a fence that the shared validator refuses (#2508, #2571, ADR-069
# §12): not in the one form, with no assumption, or quoting words that are not
# the issue's, or a second question on one id. Each entry is "<line>) because
# it <why>". Refused, not dropped.
_dck_unclear_bad_v() {
    local -n _dub="$1"; local -a _dub_all=(); local _l _w; local -A _dub_seen=()
    _dub=()
    # #2567: the same joined lines the reports read (scripts/lib/unclear.sh).
    zb_unclear_lines_v _dub_all "$2"
    for _l in ${_dub_all[@]+"${_dub_all[@]}"}; do
        zb_unclear_check_v _w "$_l" "${3:-}" _dub_seen || _dub+=("$_l) because it $_w")
    done
    return 0
}

# _dck_evidence_v <var> <repo_root> <item> <base> — what is wrong with one
# evidence item of a [done] requirement (ADR-069 §2), or empty. #2462: [done]
# means the code from before the change already does it, so the item is
# `<file> | <one line>` whose line is in the file on the base commit and still in
# it outside what this branch changed — or a test file named alone that the
# base commit has. Never a line number: lines move as the change is made. With
# no base commit (none resolves), the text in the file is all that is checked.
#   LINE     a line number      BAD       not a file in the repository
#   NO_TEXT  a source file named alone    MISSING   the text is not in it
#   NOT_BEFORE  not on the base commit
_dck_evidence_v() {
    local -n _dev="$1"; local root="$2" item="$3" base="$4" path txt n src
    _dev=""
    acceptance_evidence_split "$item" path txt n
    [[ -n "$n" ]] && { _dev=LINE; return 0; }
    [[ -n "$path" && "$path" != /* && "/$path/" != *"/../"* && -f "$root/$path" ]] || { _dev=BAD; return 0; }
    if [[ -z "$txt" ]]; then
        zb_is_test_path "$path" "$root" || { _dev=NO_TEXT; return 0; }
        [[ -z "$base" ]] || git -C "$root" cat-file -e "$base:$path" 2>/dev/null || _dev=NOT_BEFORE
        return 0
    fi
    # #2527 (ADR-072 §3): the text is a quote, read as every quote is — one
    # line, spacing and marks aside.
    src="$(<"$root/$path")"
    _judge_holds "${src//$'\n'/ $'\x1e' }" "$txt" || { _dev=MISSING; return 0; }
    [[ -n "$base" ]] || return 0
    # #2517 (ADR-069): the evidence shows where the old code does it; the
    # requirement's test proves the finished change still does, so a line the
    # branch moved or changed is no reason to refuse it.
    src="$(git -C "$root" show "$base:$path" 2>/dev/null)"
    _judge_holds "${src//$'\n'/ $'\x1e' }" "$txt" || _dev=NOT_BEFORE
}

# _dck_block_ids_v <ids_var> <removed_var> <block> — the SPEC ids, and the ids
# of the REMOVED lines, of an extracted acceptance block, space separated. Read
# by the shell: design's checks run on every try.
_dck_block_ids_v() {
    local -n _dbi="$1" _dbr="$2"; local _l re
    re="^REMOVED:[[:space:]]*(${_ACCEPTANCE_ID_ERE})"
    _dbi="" _dbr=""
    while IFS= read -r _l; do
        if [[ "$_l" =~ $_ACCEPTANCE_SPEC_RE ]]; then _dbi+="${BASH_REMATCH[1]} "
        elif [[ "$_l" =~ $re ]]; then _dbr+="${BASH_REMATCH[1]} "; fi
    done <<< "$3"
    return 0
}

# _dck_bad_id_lines_v <array> <design_md> — each acceptance-block line (before
# an old design's TESTFILES list, which is not read) shaped like a SPEC line whose id has no valid form (#2462): such a
# line is otherwise read as words of the SPEC before it.
_dck_bad_id_lines_v() {
    local -n _dbl="$1"; local _e
    _dbl=()
    # #2647: the heads the one reader found shaped like an id that is not one.
    local -a _dbu=(); local _dbt=""; acceptance_file_text_v _dbt "$2" || return 0
    acceptance_units_v _dbu "$_dbt" || return 0
    for _e in ${_dbu[@]+"${_dbu[@]}"}; do
        [[ "${_e%%$'\x1f'*}" == B ]] && _dbl+=("${_e#*$'\x1f'}")
    done
    return 0
}

# _dck_describes_contents <text> — rc 0 when a requirement's words only
# say what a file contains or that it exists (#2305, ADR-069 §9). Such a
# requirement fails before the change and passes after it, so it satisfies the
# fail-first rule while proving nothing about behaviour. All three must hold:
#   - it names a file: a path with / or a source extension, or the word file,
#     manifest, source, script or function;
#   - it uses a contents verb: contains, defines, declares, exists, is/are
#     present, has a … key/field/entry/function, greps;
#   - it has no behaviour word: returns, emits, writes, fails, prints, exits,
#     rejects, skips, stops, runs, refuses, outputs, logs, calls, reports,
#     passes, creates, removes, produces, reads, sends (any ending), or when, if,
#     whenever, unless, given.
# Text inside backticks or double quotes is a quoted name, not a verb, so it is
# dropped before the verbs are read. False positives block real designs: keep
# the lists tight.
_dck_describes_contents() {
    local raw="${1,,}" t
    local b='(^|[^a-z0-9_])' e='([^a-z0-9_]|$)'
    [[ "$raw" =~ ${b}([a-z0-9_.-]+/[a-z0-9_./-]+|[a-z0-9_-]+\.(sh|bash|ya?ml|json|md|py|js|ts|toml|txt)|files?|manifests?|source|scripts?|functions?)${e} ]] || return 1
    t="$raw"
    while [[ "$t" =~ ^(.*)\`[^\`]*\`(.*)$ ]]; do t="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"; done
    while [[ "$t" =~ ^(.*)\"[^\"]*\"(.*)$ ]]; do t="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"; done
    [[ "$t" =~ ${b}(contains?|defines?|declares?|exists?|greps?|(is|are)\ +present|(has|have)\ +(a|an|the)\ +([^ ]+\ +){0,3}(keys?|fields?|entry|entries|functions?))${e} ]] || return 1
    # A behaviour word is a word of its own: "fresh-run" names a case, it does
    # not say the code runs (#2474: #1805's BNDY-1 got through on it).
    local hb='(^|[^a-z0-9_-])' he='([^a-z0-9_-]|$)'
    [[ "$t" =~ ${hb}((return|emit|write|fail|print|exit|reject|skip|stop|run|refuse|output|log|call|report|pass|create|remove|produce|read|send)[a-z]*|written|wrote|ran|when|if|whenever|unless|given)${he} ]] && return 1
    return 0
}

# _dck_parts <id> <status> <parts> — C10 (#2467, ADR-073 §3): what is wrong
# with a SPEC's Given/When/Then, added to the caller's violations. A [code] or
# [done] SPEC needs them; a [no-code] one may have them, and they are then held
# to the same rules.
_dck_parts() {
    local _dp_id="$1" _dp_st="$2" _dp_raw="$3" _dp_q
    if [[ -z "$_dp_raw" ]]; then
        [[ "$_dp_st" == "code" || "$_dp_st" == "done" ]] \
            && violations+=("GWT_MISSING $_dp_id (no Given/When/Then)")
        return 0
    fi
    local -a _dp_parts=() _dp_probs=()
    acceptance_parts_v _dp_parts "$_dp_raw" _dp_probs
    for _dp_q in ${_dp_probs[@]+"${_dp_probs[@]}"}; do
        case "$_dp_q" in
            NO_WHEN)        violations+=("GWT_NO_WHEN $_dp_id (no When:)") ;;
            MANY_WHEN)      violations+=("GWT_MANY_WHEN $_dp_id (more than one When:)") ;;
            AND_AFTER_WHEN) violations+=("GWT_AND_AFTER_WHEN $_dp_id (an And: after the When:)") ;;
            AND_FIRST)      violations+=("GWT_AND_FIRST $_dp_id (an And: with no part above it)") ;;
            NO_THEN)        violations+=("GWT_NO_THEN $_dp_id (no Then:)") ;;
            "EMPTY "*)      violations+=("GWT_EMPTY_PART $_dp_id ${_dp_q#EMPTY } (no words)") ;;
        esac
    done
    # #2543 (ADR-073 §1, amended): putting things back is the test's concern.
    local _dp_p
    for _dp_p in ${_dp_parts[@]+"${_dp_parts[@]}"}; do
        [[ "$_dp_p" == Cleanup* ]] && { violations+=("GWT_CLEANUP $_dp_id (a Cleanup: part)"); break; }
    done
    return 0
}

# _dck_plain <violation> — the sentence design reads for one violation (#2269).
# The code stays in the result JSON (other code and tests read it); the feedback
# file says what to change, in the words design was given.
_dck_plain() {
    _dck_trace_plain "$1" && return 0
    local v="$1" rest="${1#* }"
    local id="${rest%% *}" third="${rest#* }"; third="${third%% *}"
    case "$v" in
        # #2571: the shared validator says what is wrong (scripts/lib/unclear.sh).
        UNCLEAR_MALFORMED*)  local _ul="${rest#(}" _uw; _uw="${rest#*) because it }"; _uw="${_uw%)}"
            printf 'an UNCLEAR line is not in its form (%s): it %s' "${_ul%%) because it *}" "$_uw" ;;
        UNCLEAR_DROPPED*)    printf 'the question UNCLEAR %s of the last design that passed is gone, but only design'"'"'s check retires a question, when the issue answers it or no longer needs it — put the UNCLEAR %s line back, with its assumption' "$id" "$id" ;;
        ACCEPTANCE_MISSING*) printf 'design.md has no readable ```acceptance block — add one with a line per requirement' ;;
        NO_STATUS*)          printf '%s has no status — tag it [code] if it needs code (its test fails on the code from before your change and passes after), [no-code] if it needs work that changes no behaviour (a test, config or a refactor), [doc] if it changes a doc (say what the doc must tell a reader), or [done] if the code already does it (then name the evidence after " evidence: ")' "$id" ;;
        # The retired tag is named, not written: design would copy it back.
        "UNKNOWN_STATUS "*" [guard] "*) printf '%s carries the old guard tag, which is no longer a status — tag it [done] if the code already does it, naming the evidence after " evidence: ", or [code] if it needs code' "$id" ;;
        UNKNOWN_STATUS*)     printf '%s is tagged %s, which is not a status — tag it [code] if it needs code, [no-code] if it needs work that changes no behaviour, [doc] if it changes a doc, or [done] if the code already does it, naming the evidence after " evidence: "' "$id" "$third" ;;
        DONE_NO_EVIDENCE*)   printf '%s is marked [done] but names no evidence — end its line with " evidence: " and a file and one of its lines (scripts/x.sh | run_guard()), or an existing test file, that shows the code already does it' "$id" ;;
        DONE_BAD_EVIDENCE*)  printf 'the evidence %s for %s does not point at the repository — name a file that exists, by its path from the repository root (no leading / and no ..), then " | " and one of its lines: scripts/x.sh | run_guard()' "$third" "$id" ;;
        # #2462: [done] is done on the code from before the change, shown by text.
        DONE_LINE_EVIDENCE*) printf 'the evidence %s for %s names a line number, and line numbers move as the change is made — name one of the file'"'"'s lines instead: scripts/x.sh | run_guard()' "$third" "$id" ;;
        LINE_NUMBER*)        printf 'design.md names a line number (%s), and line numbers move as the change is made — name the file and the function, or quote the text: scripts/x.sh | run_guard()' "$id" ;;
        DONE_NO_TEXT*)       printf 'the evidence %s for %s names a source file alone — add " | " and one of its lines that shows the code already does it: %s | run_guard()' "$third" "$id" "$third" ;;
        DONE_TEXT_MISSING*)  printf 'the evidence %s for %s is not in that file — quote its text exactly' "$third" "$id" ;;
        DONE_NOT_BEFORE*)    printf '%s is marked [done], but its evidence %s is not in the code from before this change — this branch added it, so it is not done yet: tag %s [code] and give it a test' "$id" "$third" "$id" ;;
        ID_*)                zb_id_plain "$v" SPEC ;;
        DOC_HAS_PARTS*)      printf '%s is a [doc] requirement with Given/When/Then, but no test runs a doc — write it on one line, saying what the doc must tell a reader' "$id" ;;
        CONTENTS_NOT_BEHAVIOUR*) printf '%s describes what a file contains, not what the code does — no test can prove that; describe the behaviour someone could observe (an input and what happens)' "$id" ;;
        "WIRING_MISSING ("*) printf 'the acceptance block does not say which existing file calls the new code — add a WIRING: line naming it, or WIRING: none if nothing calls it yet' ;;
        REQUIREMENT_NOT_COVERED*) local _rt="${rest#* (}"; _rt="${_rt%)}"
            # The requirement's own words go last, unquoted, so quotes inside them
            # cannot break the sentence (review #2320).
            printf 'requirement %s from the issue is not covered by any SPEC: %s. End the line of the SPEC that delivers it with " covers: %s" (before any " evidence: "), or add a SPEC for it; if the code already does it, a [done] SPEC with evidence covers it' "$id" "$_rt" "$id" ;;
        LIMIT_COVERED*)      local _lt="${rest#* (}"; _lt="${_lt%)}"
            # #2550: a limit is what the change must not do; it gets no SPEC.
            printf '%s covers %s, which is a limit — something the change must not do: %s. Write no SPEC for a limit; take %s out of its covers:, and drop the SPEC if it builds what the limit forbids' "$id" "$third" "$_lt" "$third" ;;
        WIRING_MISSING*)     printf 'the WIRING file %s does not exist — name a file that exists in the repository, or WIRING: none' "$id" ;;
        # #2467 (ADR-073 §1 §3): a SPEC's parts.
        GWT_MISSING*)        printf '%s is written on one line — rewrite it with its parts on the lines under it: Given: <the setup> (optional), When: <the one action>, Then: <what a test can observe> (one or more; And: adds another)' "$id" ;;
        GWT_NO_WHEN*)        printf '%s has no When: line — add the one action that the test performs' "$id" ;;
        GWT_MANY_WHEN*)      printf '%s has more than one When: — one SPEC has one When, one action; split it into one SPEC per action' "$id" ;;
        GWT_AND_AFTER_WHEN*) printf '%s has an And: straight after its When:, which would be a second action — one SPEC has one When; put the extra setup under Given: or split the SPEC' "$id" ;;
        GWT_AND_FIRST*)      printf '%s starts its parts with And: — And: continues the Given: or Then: above it' "$id" ;;
        GWT_NO_THEN*)        printf '%s has no Then: line — add what a test can observe after the When' "$id" ;;
        GWT_EMPTY_PART*)     local _gp="${rest#* }"; _gp="${_gp%% (*}"
            printf '%s has an empty %s — write what it says, or remove the line' "$id" "$_gp" ;;
        GWT_ORPHAN_PART*)    local _op="${rest#(}"; _op="${_op%)}"
            printf 'a part line is under no SPEC (%s) — put each Given:, When:, Then: or And: line under the SPEC it belongs to' "$_op" ;;
        GWT_CLEANUP*)        printf '%s has a Cleanup: line — putting things back is the test'"'"'s concern, not the requirement'"'"'s: take the Cleanup: line out' "$id" ;;
        GWT_PART_ON_REMOVED*) printf '%s is removed, so it has no parts — remove the lines under its REMOVED line' "$id" ;;
        STEP_IS_TEST*)       printf 'a step names %s, in the test folders — the tests are test-author'"'"'s to write: which cases, in which files, and how. Name only the code a step changes, and drop a step that is only about tests; the SPECs say what the tests must prove' "$id" ;;
        STEP_NO_SPEC*)       local _sd="${rest#* (}"; _sd="${_sd%)}"
            printf 'step %s names no SPEC it serves (%s) — end its line with " | serves: " and the ids of the SPECs it does part of, each a SPEC of the acceptance block: its checks are shown them' "$id" "$_sd" ;;
        STEP_NO_AREA*)       local _na="${rest#(}"; _na="${_na%)}"
            printf 'a step names no file it changes (%s) — end its line with " | areas: <one file>", the one file of the repository it changes' "$_na" ;;
        STEP_AREA_OUTSIDE*)  printf 'a step names a path outside the repository (%s) — name the one file it changes by its path from the repository root' "$id" ;;
        STEP_AREA_FOLDER*)   printf 'a step names a folder (%s), not a file — name the one file it changes, or split it into numbered parts, one file each' "${id:-.}" ;;
        STEP_MANY_FILES*)    printf 'a step names more than one file (%s) — split it into numbered parts, 1.1, 1.2 …, each naming one file' "$rest" ;;
        STEP_LABEL_TWICE*)   local _lk="${rest%% (*}" _ld="${rest#* (}"; _lk="${_lk// /: and }"; _ld="${_ld%)}"
            printf 'a step writes its %s: label twice (%s) — write each label once, at the end of the step'"'"'s line; to name a label in the words, write it without its bar' "$_lk" "$_ld" ;;
        STEP_UNKNOWN_SPEC*)  printf 'a step serves %s, which is no SPEC of the acceptance block — name only the ids of SPECs the block has' "$id" ;;
        WIRING_IS_TEST*)     printf 'the WIRING file %s is in a test folder — a test is not what runs the change; name the file whose code calls the new code, or write WIRING: none' "$id" ;;
        *) printf '%s' "$v" ;;
    esac
}
