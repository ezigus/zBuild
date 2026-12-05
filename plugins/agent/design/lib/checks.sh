#!/usr/bin/env bash
# plugins/agent/design/lib/checks.sh — design's scripted checks of its own
# design.md (#2369, ADR-040, ADR-046; was the design-gate stage, #1218).
#
# No model, nothing executed: every check reads design.md and the files it
# names. _design_checks reports ALL violations in one pass; a design with any
# cannot be used, and the engine runs design again, handed them (ADR-068 §10).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_CHECKS_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_CHECKS_LOADED=1
# shellcheck source=../../../../scripts/lib/test-paths.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../../scripts/lib/test-paths.sh"
# shellcheck source=../../../../scripts/lib/item-ids.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/item-ids.sh"
# shellcheck source=../../../../scripts/lib/unclear.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"
# #2584: the rule on outside assumptions, named in design's prompt (lib/run.sh).
# shellcheck source=../../../../scripts/lib/outside-assumptions.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/outside-assumptions.sh"
# shellcheck source=../../../../scripts/lib/judge-quotes.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/judge-quotes.sh"
# shellcheck source=checks-trace.sh
source "${BASH_SOURCE[0]%/*}/checks-trace.sh"
# shellcheck source=../../../../scripts/lib/design-steps.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/design-steps.sh"
_DCK_LIB_DIR="${BASH_SOURCE[0]%/*}/../../../../scripts/lib"
# #2482 (ADR-001): design's id prefix, from its manifest — every SPEC id starts with it.
zb_id_prefix_v _DCK_ID_PREFIX "${BASH_SOURCE[0]%/*}/../manifest.yaml"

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

# _design_checks <design_md> <repo_root> <requirement records> [last_design] [issue_text] [intake result]
# Fills _DESIGN_VIOLATIONS with one code per violation (C2, C3, C5, C7, C9,
# C10, C11, C12, C13); empty
# when design.md passes. The requirements file is absent on a goal run;
# [last_design] is the last design that passed, [issue_text] the issue's words
# (the stage passes none: the requirement list carries the ids they write).
_design_checks() {
    local design_md="$1" repo_root="$2" req_json="${3:-}" last="${4:-}" _txt="${5:-}" _iss="${5:-}" _irf="${6:-}"
    _DESIGN_VIOLATIONS=()
    local -a violations=()
    local _spec_covers="" _covered=" " _base="" _base_done="" _evw="" _req_rows="" _rr_k _rr_id _rr_t
    # #2550: which SPECs cover each id, so a SPEC that covers a limit is named.
    local -A _DCK_COVERS_OF=()
    # The requirements, read once: "A<US>id<US>text" for each ("L" for a limit,
    # #2550), "R<US>id" for
    # each removed one, "I<US>id" for each id the issue's words write — C7 reads
    # the first, C9 the issue's ids.
    if [[ -s "$req_json" ]]; then
        # Unit separator, not @tsv: @tsv would double every backslash in the
        # text (review #2320). Intake strips control characters, so it never occurs.
        # #2678: intake's records; the ids the issue writes are in its result.
        _req_rows="$(jq -r 'if has("records") then (.records[] | select(.kind == "requirement") | if .state == "removed" then "R\u001f" + .id + "\u001f"
                            else (if .fields.limit == true then "L" else "A" end) + "\u001f" + .id + "\u001f" + ((([.history[]? | .text // empty] | last) // .text) | gsub("[[:cntrl:]]"; " ")) end)
                            else (.data.issue_ids[]? | "I\u001f" + . + "\u001f") end' "$req_json" ${_irf:+"$_irf"} 2>/dev/null || true)"
        while IFS=$'\x1f' read -r _rr_k _rr_id _rr_t; do
            [[ -n "$_rr_id" ]] || continue
            # #2462: the ids the issue's own words write, as intake recorded them.
            [[ "$_rr_k" == I ]] && _txt+=" $_rr_id"
        done <<< "$_req_rows"
    fi

    # C1 (a scope block), C4 (a test file per [code] SPEC) and C8 (each listed
    # test file in a test folder) are gone: design names no files (#2508,
    # ADR-069 §11). A SPEC's test is found from its tag.

    # ── C2 ACCEPTANCE: block present + parseable ─────────────────────────────
    local _accept_ok=0
    if [[ -f "$design_md" ]] && extract_acceptance_block "$design_md" >/dev/null 2>&1; then
        _accept_ok=1
    else
        violations+=("ACCEPTANCE_MISSING (design.md has no parseable \`\`\`acceptance block)")
    fi

    # ── C3 STATUS (#2304, ADR-069 §1–§3) ───────────────────────────────────
    # Every requirement carries a status. [done] names evidence that exists, so
    # "already done" is a claim the gate can check, not a way to skip the red
    # step (#2035).
    if [[ $_accept_ok -eq 1 ]]; then
        local _blk _spec _ev _ev_n _na="" _nr=""
        _blk="$(extract_acceptance_block "$design_md" 2>/dev/null || true)"
        # The ids, read once from the block: C3 walks them, C9 checks them.
        _dck_block_ids_v _na _nr "$_blk"
        # C10: a part with no SPEC above it, or under a REMOVED line.
        local _bl _rre="^REMOVED:[[:space:]]*(${_ACCEPTANCE_ID_ERE})"
        while IFS= read -r _bl; do
            if [[ "$_bl" =~ $_ACCEPTANCE_PART_RE ]]; then
                violations+=("GWT_ORPHAN_PART (${_bl%%$'\x1f'*})")
            elif [[ "$_bl" =~ $_rre && "$_bl" == *$'\x1f'* ]]; then
                violations+=("GWT_PART_ON_REMOVED ${BASH_REMATCH[1]} (a part under a REMOVED line)")
            fi
        done <<< "$_blk"
        for _spec in $_na; do
            _acceptance_spec_line "$_blk" "$_spec" || continue
            _covered+="${_ACC_SPEC_COVERS//,/ } "; _spec_covers+="$_spec"$'\x1f'"${_ACC_SPEC_COVERS//,/ }"$'\n'
            local _cv; for _cv in ${_ACC_SPEC_COVERS//,/ }; do _DCK_COVERS_OF[$_cv]+="$_spec "; done
            # ── C10 PARTS (#2467, ADR-073 §3): a [code] or [done] SPEC is written
            # as Given/When/Then — one action, at least one thing to observe.
            # #2525 (ADR-069 §1): a [doc] requirement is one line — no test runs it.
            if [[ "$_ACC_SPEC_STATUS" == "doc" ]]; then
                [[ -n "$_ACC_SPEC_PARTS" ]] && violations+=("DOC_HAS_PARTS $_spec (a [doc] requirement has no Given/When/Then)")
                continue
            fi
            _dck_parts "$_spec" "$_ACC_SPEC_STATUS" "$_ACC_SPEC_PARTS"
            # ADR-069 §9 (amended #2474): every SPEC, whatever its tag, says what
            # someone could see the code do, not what a file contains — except a
            # [doc] one, which says what a doc tells a reader (#2525).
            [[ -n "$_ACC_SPEC_STATUS" ]] && _dck_describes_contents "$_ACC_SPEC_TEXT" \
                && violations+=("CONTENTS_NOT_BEHAVIOUR $_spec (describes file contents, not behaviour)")
            case "$_ACC_SPEC_STATUS" in
                "")      violations+=("NO_STATUS $_spec (requirement carries no [code], [no-code], [doc] or [done] status)") ;;
                no-code|code) : ;;
                done)
                    if [[ "$_ACC_SPEC_TAG" == "guard" ]]; then
                        violations+=("UNKNOWN_STATUS $_spec [guard] (the retired tag; use [done] with evidence)")
                        continue
                    fi
                    _ev_n=0
                    while IFS= read -r _ev; do
                        [[ -z "$_ev" ]] && continue
                        _ev_n=$((_ev_n + 1))
                        # The base commit is resolved once, and only when a [done] needs it.
                        if [[ -z "$_base_done" ]]; then
                            # shellcheck source=../../../../scripts/lib/merge-base.sh
                            declare -F zbuild_resolve_merge_base >/dev/null 2>&1 || source "$_DCK_LIB_DIR/merge-base.sh"
                            _base="$(zbuild_resolve_merge_base "$repo_root" 2>/dev/null || true)"; _base_done=1
                        fi
                        _dck_evidence_v _evw "$repo_root" "$_ev" "$_base"
                        case "$_evw" in
                            "")         : ;;
                            LINE)       violations+=("DONE_LINE_EVIDENCE $_spec $_ev (a line number)") ;;
                            NO_TEXT)    violations+=("DONE_NO_TEXT $_spec $_ev (a source file with no text)") ;;
                            MISSING)    violations+=("DONE_TEXT_MISSING $_spec $_ev (the text is not in the file)") ;;
                            NOT_BEFORE) violations+=("DONE_NOT_BEFORE $_spec $_ev (not in the code from before the change)") ;;
                            *)          violations+=("DONE_BAD_EVIDENCE $_spec $_ev (not a file in the repository)") ;;
                        esac
                    done < <(acceptance_spec_evidence "$design_md" "$_spec" 2>/dev/null || true)
                    [[ $_ev_n -eq 0 ]] && violations+=("DONE_NO_EVIDENCE $_spec ([done] names no evidence)") ;;
                *)       violations+=("UNKNOWN_STATUS $_spec [${_ACC_SPEC_TAG}] (not a status)") ;;
            esac
        done
    fi

    # ── C11 LINE NUMBERS (#2506, ADR-069 §2): none anywhere in the design ──
    # A [done] evidence line number is already DONE_LINE_EVIDENCE: not twice.
    if [[ -f "$design_md" ]]; then
        local _ln_all="" _ln_tok _ln_seen=" "
        local _ln_re='(^|[^A-Za-z0-9_./-])([A-Za-z0-9_./-]*[A-Za-z0-9_][.][A-Za-z0-9]+):([0-9]+)'
        IFS= read -r -d '' _ln_all < "$design_md" || true
        local _ln_v; for _ln_v in "${violations[@]+"${violations[@]}"}"; do
            [[ "$_ln_v" == DONE_LINE_EVIDENCE* ]] && { _ln_tok="${_ln_v#* * }"; _ln_seen+="${_ln_tok%% *} "; }
        done
        while [[ "$_ln_all" =~ $_ln_re ]]; do
            _ln_tok="${BASH_REMATCH[2]}:${BASH_REMATCH[3]}"
            _ln_all="${_ln_all#*"${BASH_REMATCH[0]}"}"
            [[ "$_ln_seen" == *" $_ln_tok "* ]] && continue
            _ln_seen+="$_ln_tok "
            violations+=("LINE_NUMBER $_ln_tok (a line number in the design)")
        done
    fi

    # ── C9 IDS (#2462, ADR-069 §1): each SPEC id describes it and never moves.
    # The last design that passed holds the ids to keep; REMOVED lines say why
    # one goes, and stay. Every id starts with design's prefix (#2482).
    if [[ $_accept_ok -eq 1 ]]; then
        local _pa="" _pr="" _bad _w
        local -a _iv=()
        if [[ -n "$last" && -s "$last" && "$last" != "$design_md" ]]; then
            # A working copy that is still the last design holds its ids: no second read.
            if [[ "$(<"$last")" == "$(<"$design_md")" ]]; then _pa="$_na" _pr="$_nr"
            else _dck_block_ids_v _pa _pr "$(extract_acceptance_block "$last" 2>/dev/null)"; fi
        fi
        # #2482: a REMOVED line may name a SPEC that a try of this run wrote and
        # that did not pass — its draft is in the try archive, under this
        # stage's own name, so no other stage's drafts are read.
        local _tried="" _tf _ta _tr _ast="${ZBUILD_CURRENT_STAGE:-design}"
        for _tf in "${design_md%/*}/attempts/${_ast//[^A-Za-z0-9_-]/_}"/*/design-draft.md; do
            [[ -s "$_tf" ]] || continue
            [[ -n "${ZBUILD_RUN_START_MARKER:-}" && -e "$ZBUILD_RUN_START_MARKER" && "$ZBUILD_RUN_START_MARKER" -nt "$_tf" ]] && continue
            _dck_block_ids_v _ta _tr "$(extract_acceptance_block "$_tf" 2>/dev/null)"
            _tried+="$_ta"
        done
        # #2550: an id tagged in the repository's tests is taken (a tag is the
        # id alone, #2520) — the same count design's prompt gives.
        local _used=""; zb_test_tag_ids_v _used "$repo_root" "$_DCK_ID_PREFIX"
        zb_ids_check_v _iv "$_pa" "$_pr" "$_na" "$_nr" "$_txt" "$_DCK_ID_PREFIX" 1 "$_tried" "$_used"
        for _w in "${_iv[@]+"${_iv[@]}"}"; do violations+=("$_w"); done
        local -a _bads=()
        _dck_bad_id_lines_v _bads "$design_md"
        for _bad in "${_bads[@]+"${_bads[@]}"}"; do violations+=("ID_BAD $_bad $_DCK_ID_PREFIX"); done
    fi

    # ── C7 REQUIREMENTS (#2306, ADR-070 §3): every requirement intake numbered
    # is covered by at least one SPEC, whatever its status. Read by script, so
    # no model decides what the issue asked for.
    if [[ $_accept_ok -eq 1 && -s "$req_json" ]]; then
        local _rid _rtext _rk
        while IFS=$'\x1f' read -r _rk _rid _rtext; do
            [[ -n "$_rid" ]] || continue
            # #2550 (ADR-069): a limit gets no SPEC — one that covers it is refused.
            if [[ "$_rk" == L ]]; then
                local _ls
                for _ls in ${_DCK_COVERS_OF[$_rid]:-}; do violations+=("LIMIT_COVERED $_ls $_rid ($_rtext)"); done
                continue
            fi
            [[ "$_rk" == A ]] || continue
            [[ "$_covered" == *" $_rid "* ]] \
                || violations+=("REQUIREMENT_NOT_COVERED $_rid ($_rtext)")
        done <<< "$_req_rows"
        # #2629 (ADR-075 §2): and every SPEC traces to what intake listed.
        _dck_specs_trace "$_req_rows" "$_spec_covers"
    fi

    # ── C5 WIRING: section present ("none" ok); each concrete path exists and is no test ─
    if [[ $_accept_ok -eq 1 ]]; then
        if ! acceptance_list_wiring "$design_md" >/dev/null 2>&1; then
            violations+=("WIRING_MISSING (design.md acceptance block has no WIRING: section)")
        else
            local _w
            while IFS= read -r _w; do
                [[ -z "$_w" || "$_w" == "none" ]] && continue
                [[ -e "$repo_root/$_w" ]] || { violations+=("WIRING_MISSING $_w (declared wiring path absent on disk)"); continue; }
                # #2429: reachability cannot prove a test file load-bearing.
                # #2508: a test is any file in the test folders.
                zb_is_test_path "$_w" "$repo_root" && violations+=("WIRING_IS_TEST $_w (a file in a test folder named as WIRING)")
            done < <(acceptance_list_wiring "$design_md" 2>/dev/null || true)
        fi
    fi

    # ── C13 STEPS: a step names code, never the test folders (ADR-071 §1,
    # 2026-11-14) — which tests, in which files and how is test-author's.
    local -a _sa=(); local _s
    [[ -f "$design_md" ]] && zb_design_step_areas_v _sa "$design_md"
    for _s in ${_sa[@]+"${_sa[@]}"}; do
        zb_is_test_path "$_s" "$repo_root" && violations+=("STEP_IS_TEST $_s (a work step names a file in the test folders)")
    done
    # #2586 #2655 (ADR-073 §5): a step, or a part of one, names one file, split as
    # build splits and reads it (commas, spaces, quotes); none, a folder, "." or a path outside leaves build unbounded.
    [[ -f "$design_md" ]] && zb_design_step_lines_v _sa "$design_md"
    for _s in ${_sa[@]+"${_sa[@]}"}; do
        zb_design_step_split "$_s"
        local -a _ap=(); IFS=$' \t\n' read -ra _ap <<< "${_ZB_STEP_AREAS//,/ }"; local _a1=""; zb_trace_path_v _a1 "${_ap[0]:-}"
        if [[ -z "$_a1" ]]; then violations+=("STEP_NO_AREA ($_ZB_STEP_DESC)")
        elif (( ${#_ap[@]} > 1 )); then violations+=("STEP_MANY_FILES $_ZB_STEP_DESC (areas:$_ZB_STEP_AREAS)")
        elif [[ "$_a1" == /* || "$_a1" == .. || "$_a1" == ../* || "$_a1" == */../* || "$_a1" == */.. ]]; then violations+=("STEP_AREA_OUTSIDE $_a1 ($_ZB_STEP_DESC)")
        elif [[ "$_a1" == . || "$_a1" == */ || -d "$repo_root/$_a1" ]]; then violations+=("STEP_AREA_FOLDER $_a1 ($_ZB_STEP_DESC)"); fi
        [[ -n "$_ZB_STEP_TWICE" ]] && violations+=("STEP_LABEL_TWICE $_ZB_STEP_TWICE ($_ZB_STEP_DESC)")   # #2649
    done
    # #2575: a step line with no list marker is read as the step above carrying on.
    [[ -f "$design_md" ]] && zb_design_steps_unmarked_v _sa "$design_md"
    for _s in ${_sa[@]+"${_sa[@]}"}; do
        violations+=("STEP_UNMARKED $_s (a step line with no list marker — start each step with \"- \")")
    done
    # #2579 (ADR-068): each step names the SPECs it serves, each a SPEC of the
    # block — its checks are shown them.
    [[ -f "$design_md" ]] && zb_design_step_lines_v _sa "$design_md"
    local _sn=0 _sv
    for _s in ${_sa[@]+"${_sa[@]}"}; do
        _sn=$((_sn + 1)); zb_design_step_split "$_s"
        if [[ -z "$_ZB_STEP_SERVES" ]]; then violations+=("STEP_NO_SPEC $_sn ($_ZB_STEP_DESC)"); continue; fi
        (( _accept_ok )) || continue
        local -a _svs=(); IFS=$' \t\n' read -ra _svs <<< "$_ZB_STEP_SERVES"
        for _sv in "${_svs[@]}"; do
            [[ " ${_na:-} " == *" $_sv "* ]] || violations+=("STEP_UNKNOWN_SPEC $_sv (step $_sn serves an id the acceptance block has no SPEC for)")
        done
    done

    # ── C12 UNCLEAR (#2508, #2571, ADR-069 §12): a question design could not
    # settle is in the one form, with its assumption, quoting the issue. The
    # issue's words are read only when the design has an UNCLEAR line.
    local -a _ub=(); local _u
    if [[ -f "$design_md" ]] && zb_unclear_lines_v _ub "$design_md" && [[ ${#_ub[@]} -gt 0 ]]; then
        [[ -z "$_iss" ]] && declare -F earlier_issue_text >/dev/null 2>&1 \
            && _iss="$(earlier_issue_text "${artifact_dir:-${ZBUILD_ARTIFACT_DIR:-}}" "${state_dir:-}" 2>/dev/null || true)"
        _dck_unclear_bad_v _ub "$design_md" "$_iss"
    fi
    for _u in ${_ub[@]+"${_ub[@]}"}; do violations+=("UNCLEAR_MALFORMED ($_u)"); done
    # Review on #2571: a question of the last design that passed stays until
    # design's check retires it — its finding in the result beside that design.
    if [[ -s "$last" && -f "$design_md" ]]; then
        local -a _uq_last=(); local -A _uq_now=(); local _uq _uq_id _uqv=""
        zb_unclear_lines_v _ub "$design_md"
        for _uq in ${_ub[@]+"${_ub[@]}"}; do [[ "$_uq" =~ ^UNCLEAR:?[[:space:]]*([^|:[:space:]]+) ]] && _uq_now["${BASH_REMATCH[1]}"]=1; done
        zb_unclear_list_v _uq_last "$last"
        [[ ${#_uq_last[@]} -gt 0 && -s "${last%/*}/design-verdict.json" ]] && { IFS= read -r -d '' _uqv < "${last%/*}/design-verdict.json" || true; }
        for _uq in ${_uq_last[@]+"${_uq_last[@]}"}; do
            _uq_id="${_uq%%$'\t'*}"; [[ -n "${_uq_now[$_uq_id]+x}" ]] && continue
            [[ "$_uqv" == *"UNCLEAR $_uq_id: the issue now answers it"* || "$_uqv" == *"UNCLEAR $_uq_id: no longer needed"* ]] && continue
            violations+=("UNCLEAR_DROPPED $_uq_id (a question of the last design that passed is gone, not retired by design's check)")
        done
    fi

    _DESIGN_VIOLATIONS=("${violations[@]}")
    return 0
}
