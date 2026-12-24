#!/usr/bin/env bash
# plugins/agent/design/lib/reader.sh — design's records, read by their fields:
# design's reader, declared in its manifest and handed by the engine to every
# stage (zb_reader_load design-part; decided with the user 2026-12-07)
# (#2678 R3 R5, ADR-077; decided with the user 2026-12-06: design keeps its
# design as records, every reader reads them, design.md goes).
#
# Design writes each part of its design as a design-part record, in the record
# reply form: a SPEC (type spec: its tag, the requirements it covers, its parts
# Given/When/Then, its evidence when done), a step (type step: its areas and
# the SPECs it serves), the wiring (type wiring: its files), a check it
# supersedes (type supersedes: its path and tag), a decision, its title. Every
# reader reads those fields here: nothing parses a design's text, and nothing
# draws the old design back from the records.
#
#   zb_design_load <file>     the records into the reader's arrays, once a file:
#                             a later call for the same file and content reads
#                             nothing (a subshell inherits them: load in the
#                             parent and readers in $( ) cost no process)
#   zb_design_has_contract <file>   rc 0 when the file holds a SPEC of design's
#
# After a load:
#   _ZBD_SPECS        the SPEC ids, in the order design made them (proposed ones)
#   _ZBD_TAG[id] _ZBD_TEXT[id] _ZBD_COVERS[id] (space separated) _ZBD_EVID[id]
#   _ZBD_PARTS[id]    its parts, "<Given|When|Then|And|Cleanup>: <words>",
#                     joined by a unit separator
#   _ZBD_REMOVED      "<id><TAB><why>" for each SPEC design removed
#   _ZBD_WIRED        1 when design stated its wiring; _ZBD_WIRING its files
#   _ZBD_STEP_ID _ZBD_STEP_TEXT _ZBD_STEP_AREAS (comma separated)
#   _ZBD_STEP_SERVES (space separated), in order; _ZBD_STEP_VER each step's
#   version (its latest change's stamp, then each SPEC it serves', "+" joined:
#   a change to any judges build's answer again, #2574 P2) and _ZBD_STEP_WAS
#   its words before its latest change, when that changed them
#   _ZBD_SUPR         "<path><TAB><tag><TAB><why>" for each check it supersedes
#   _ZBD_TITLE, _ZBD_DECISIONS
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZB_DESIGN_RECORDS_LOADED:-}" ]] && return 0
_ZB_DESIGN_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-jq.sh
declare -p ZB_REC_JQ >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-jq.sh"
# Which of design's records are which, as jq definitions another stage puts in
# its own program (no process of its own), named by kind (ADR-067 §1): dp a design part.
# shellcheck disable=SC2034  # read by other stages, after zb_reader_load
ZB_DESIGN_PART_JQ='def dp: .kind == "design-part";
'
# Loaded first: the finder below replaces its stand-in for this reader.
# shellcheck source=../../../../scripts/lib/earlier-output.sh
declare -F _eo_candidates_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/earlier-output.sh"
# shellcheck source=../../../../scripts/lib/manifest-records.sh
declare -F zb_output_records_part_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/manifest-records.sh"

_ZBD_FILE="" _ZBD_CONTENT=""
_zbd_clear() {
    _ZBD_SPECS=() _ZBD_REMOVED=() _ZBD_WIRING=() _ZBD_WIRED=0 _ZBD_SUPR=() _ZBD_TITLE="" _ZBD_DECISIONS=()
    _ZBD_STEP_ID=() _ZBD_STEP_TEXT=() _ZBD_STEP_AREAS=() _ZBD_STEP_SERVES=() _ZBD_STEP_VER=() _ZBD_STEP_WAS=()
    declare -gA _ZBD_TAG=() _ZBD_TEXT=() _ZBD_COVERS=() _ZBD_EVID=() _ZBD_PARTS=()
}
_zbd_clear

# zb_design_load <file> — rc 1 when the file is no records file of design's
# (nothing loaded, the arrays empty).
zb_design_load() {
    local f="${1:-}" c="" k a b d e g h
    [[ -n "$f" && -f "$f" && -s "$f" ]] || { _zbd_clear; _ZBD_FILE=""; _ZBD_CONTENT=""; return 1; }
    IFS= read -r -d '' c < "$f" || true
    [[ "$f" == "$_ZBD_FILE" && "$c" == "$_ZBD_CONTENT" ]] && return 0
    _zbd_clear; _ZBD_FILE="$f"; _ZBD_CONTENT="$c"
    [[ "$c" == *'"design-part"'* ]] || return 1
    # One jq: each record a line, its fields joined by a unit separator, a
    # list's items by a record separator; control characters made spaces.
    # A run's stages each read the design: the jq's lines are kept in the run's
    # runtime folder beside the content they came from, and a later stage that
    # finds the same content there reads them with no jq (ADR-065). The content
    # is compared whole, so a key shared by two contents never serves the wrong one.
    # #2754: the lines come from the records part alone, which follows the
    # verdict from its first top-level "by" on (a quote inside a string is
    # escaped): kept by that part, so a verdict said again is no new read.
    local _zbd_lines="" _zbd_cf="" _zbd_key="" _zbd_got="" _zbd_r=""
    zb_output_records_part_v _zbd_r "$c"; [[ -n "$_zbd_r" ]] || _zbd_r="$c"
    if [[ -n "${ZBUILD_STATE_DIR:-}" && -d "${ZBUILD_STATE_DIR}/runtime" ]]; then
        # Keyed by the file and its size, which cost nothing: a hit still holds
        # the whole records part, compared before it is used.
        _zbd_key="${f}.${#_zbd_r}"; _zbd_cf="${ZBUILD_STATE_DIR}/runtime/design-load.${_zbd_key//[^A-Za-z0-9_-]/_}"
        [[ -f "$_zbd_cf" && ! -L "$_zbd_cf" ]] && { IFS= read -r -d '' _zbd_got < "$_zbd_cf" || true; }
        if [[ "$_zbd_got" == "$_zbd_r"$'\x1d'*$'\x1dZ' ]]; then
            _zbd_lines="${_zbd_got#"$_zbd_r"$'\x1d'}"; _zbd_lines="${_zbd_lines%$'\x1dZ'}"
        fi
    fi
    if [[ -z "$_zbd_lines" ]]; then
        _zbd_lines="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ$_ZBD_JQ" "$f" 2>/dev/null)"
        [[ -n "$_zbd_cf" && -n "$_zbd_lines" ]] && { printf '%s\x1d%s\x1dZ' "$_zbd_r" "$_zbd_lines" > "$_zbd_cf"; } 2>/dev/null
    fi
    while IFS=$'\x1f' read -r k a b d e g h; do
        case "$k" in
            S) _ZBD_SPECS+=("$a"); _ZBD_TAG[$a]="$b"; _ZBD_TEXT[$a]="$d"; _ZBD_COVERS[$a]="$e"
               _ZBD_PARTS[$a]="${g//$'\x1e'/$'\x1f'}" ;;
            V) _ZBD_EVID[$a]="$b" ;;
            R) _ZBD_REMOVED+=("$a"$'\t'"$b") ;;
            W) _ZBD_WIRED=1; [[ -n "$a" ]] && IFS=$'\x1e' read -r -a _ZBD_WIRING <<< "$a" ;;
            P) _ZBD_STEP_ID+=("$a"); _ZBD_STEP_TEXT+=("$b"); _ZBD_STEP_AREAS+=("$d"); _ZBD_STEP_SERVES+=("$e")
               _ZBD_STEP_VER+=("$g"); _ZBD_STEP_WAS+=("$h") ;;
            U) _ZBD_SUPR+=("$a"$'\t'"$b"$'\t'"$d") ;;
            T) _ZBD_TITLE="$a" ;;
            # Named by its id, as its record is (ADR-067 §2).
            D) _ZBD_DECISIONS+=("$a: $b") ;;
        esac
    done <<< "$_zbd_lines"
    return 0
}

# The loader's one jq program: each record a line.
_ZBD_JQ='def one: gsub("[\u0000-\u001f\u007f]"; " ");
        def words: rec_words | one;
        def list($s): [(. // [])[] | tostring | one] | join($s);
        # A listed path or id is read with the marks a model writes set aside:
        # a bullet, backticks, bold (#2647, ADR-067 §6); an id without a full
        # stop or comma after it.
        def bare: gsub("^\\s*[-*•]\\s+"; "") | gsub("^\\s+|\\s+$"; "")
            | if test("^[`*_]") then gsub("^[`*_]+|[`*_]+$"; "") else . end;   # marks wrap a value; a glob * in it stays
        def bares($s): [(. // [])[] | tostring | one | bare | select(. != "")] | join($s);
        # A part: its label with the marks around it set aside (**When:** is When:).
        def parts: [(. // [])[] | tostring | one | gsub("^\\s*[-*•]\\s+"; "") | sub("^[*_`]*(?<l>[A-Za-z]+)[*_`]*:[*_`]*\\s*"; "\(.l): ")] | join("\u001e");
        def ids: [(. // [])[] | tostring | one | bare | sub("[.,;:]+$"; "") | bare | select(. != "")] | join(" ");
        # Each SPEC a step serves, wherever it stands in an item: by its id, or
        # by its code (a DS code) when it was made in the same reply and
        # had no number yet (#2828). A code is the one SPEC that has it; none or
        # two are kept as written, for the check to name. A code with a dash
        # after it is a malformed id, never read as its code.
        def served($specs): [(. // [])[] | strings
            | scan("(?<![A-Za-z0-9-])(?:[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+|DS[A-Z][A-Z0-9]{2,3})(?![A-Za-z0-9-])")
            | if test("-") then . else . as $c | [$specs[] | select(startswith($c + "-"))] as $m
                | if ($m | length) == 1 then $m[0] else $c end end]
            | reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end);
        ([.records[]? | objects | {key: .id, value: .}] | from_entries) as $by
        | [.records[]? | objects | select(.kind == "design-part")] as $d
        | [$d[] | select(.state == "proposed" and .fields.type == "spec") | .id] as $specs
        | ($d[] | select(.state == "proposed") | .fields as $f
            | if $f.type == "spec" then
                ["S", .id, ($f.tag // "" | one), words, ($f.requirements | ids), ($f.parts | parts)],
                (if ($f.evidence // "") != "" then ["V", .id, ($f.evidence | one)] else empty end)
              elif $f.type == "wiring" then ["W", ($f.files | bares("\u001e"))]
              # A served id is its id alone (#2579 SV6): a [tag] or words beside it set aside, each once.
              elif $f.type == "step" then ($f.serves | served($specs)) as $sv | ["P", .id, words, ($f.areas | list(", ")),
                  ($sv | join(" ")),
                  ([rec_lastmove] + [$sv[] | $by[.] | select(. != null) | rec_lastmove] | join("+")),
                  # Its words before its latest change, when that change gave new words.
                  (. as $r | ((.history // []) | length - 1) as $i
                    | (([$r.history[0:([$i, 0] | max)][]? | .text // empty] | last) // $r.text) as $before
                    | if $i > 0 and $before != ($r | rec_words) then $before | one else "" end)]
              elif $f.type == "supersedes" then ["U", ($f.path // "" | one), ($f.tag // "" | one), words]
              elif $f.type == "title" then ["T", words]
              elif $f.type == "decision" then ["D", .id, words]
              else empty end),
          ($d[] | select(.state == "removed" and .fields.type == "spec")
            | ["R", .id, ([.history[] | select(.state == "removed")] | last | (.why // .text // "") | one)])
        | join("\u001f")'

# zb_design_has_contract <file> — rc 0 when design's records hold a SPEC.
zb_design_has_contract() { zb_design_load "${1:-}" && [[ ${#_ZBD_SPECS[@]} -gt 0 ]]; }

# zb_design_status_of <tag> — a SPEC's status from its tag (#2304, ADR-069 §3):
# code, no-code, doc, done, unknown:<tag>, or empty with no tag.
zb_design_status_of() {
    case "${1:-}" in
        "") printf '' ;; code) printf 'code' ;; no-code) printf 'no-code' ;; doc) printf 'doc' ;; done) printf 'done' ;;
        *) printf 'unknown:%s' "$1" ;;
    esac
}

# Design's records (#2678): a records file holding design-part records — its
# SPECs, steps, wiring and the checks it supersedes, read by their fields
# (design-records.sh). The acceptance contract and the work plan are both it.
# Found by the line its writer writes (record-file.sh: one compact line, its
# keys in order, a record opening {"id":…,"kind":…, an answer {"by":…): one grep
# for every output, as a text output is found (ADR-065).
earlier_design_records() {
    local f out; local -a _edr_all=() _edr_js=()
    _eo_candidates_v _edr_all "$@"
    for f in ${_edr_all[@]+"${_edr_all[@]}"}; do [[ "$f" == *.json && -f "$f" && -s "$f" ]] && _edr_js+=("$f"); done
    [[ ${#_edr_js[@]} -gt 0 ]] || return 1
    out="$(grep -lE '^\{"output":1,.*\{"id":"[A-Z][A-Z0-9]*-[0-9]+","kind":"design-part"' "${_edr_js[@]}" 2>/dev/null)" || true
    [[ -n "$out" ]] || return 1
    printf '%s\n' "${out%%$'\n'*}"
}

# The rest of design's reader: its acceptance contract and its steps.
# shellcheck source=./reader-contract.sh
source "${BASH_SOURCE[0]%/*}/reader-contract.sh"
# shellcheck source=./reader-steps.sh
source "${BASH_SOURCE[0]%/*}/reader-steps.sh"
