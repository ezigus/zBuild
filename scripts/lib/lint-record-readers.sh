#!/usr/bin/env bash
# scripts/lib/lint-record-readers.sh — a stage's records are read with that
# stage's own reader (decided with the user 2026-12-07; ADR-077 amendment).
#
# A stage that declares a reader (records: reader: <file>) owns the meaning of
# the kinds it creates (finding aside: the shared kind, read by the record
# library). Any file outside its plugin that selects one of those kinds
# (.kind == "<kind>") is a copy of its reader: it fails, named. Tests are not
# read (they make and read records to check them).
#
# Usage: bash scripts/lib/lint-record-readers.sh [repo_root]
# Exit:  0 = every stage's records read only through its reader; 1 = a copy.
set -euo pipefail

ROOT="${1:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}"
# shellcheck source=./manifest-records.sh
source "$ROOT/scripts/lib/manifest-records.sh" 2>/dev/null \
    || source "${BASH_SOURCE[0]%/*}/manifest-records.sh"
# shellcheck source=./stages-root.sh
source "${BASH_SOURCE[0]%/*}/stages-root.sh"
# shellcheck source=./record-rules.sh
source "${BASH_SOURCE[0]%/*}/record-rules.sh"
# The kinds' definitions: finding in config/records, each other kind beside the
# stage file that names it.
rules=(); zb_record_rules_files_v rules "$ROOT/config/stages" "$ROOT/config/records"

declare -A owner=() towner=() anyown=()   # kind / result name / either -> its plugin folder
bad=0
# A stage's reader is in its stage file, owned by the plugin it runs; a plugin
# no stage runs keeps its own in its manifest (ADR-054 §1, §2).
for m in "$ROOT"/config/stages/*.yaml "$ROOT"/plugins/*/*/manifest.yaml; do
    [[ -f "$m" ]] || continue
    rs=""; zb_manifest_readers_v rs "$m" "$ROOT/plugins"
    [[ -n "$rs" ]] || continue
    d=""; zb_manifest_code_dir_v d "$m" "$ROOT/plugins" || continue
    d="${d#"${ROOT//\/\//\/}"/}"; d="${d#"$ROOT"/}"   # its folder is written with one slash between parts
    while read -r w k _p; do
        [[ -n "$k" ]] || continue
        # Kinds and result names are one key space: the engine hands both on in
        # one list, so one stage declares each.
        if [[ -n "${anyown[$k]:-}" && "${anyown[$k]}" != "$d" ]]; then
            if [[ "$w" == result && -n "${towner[$k]:-}" ]]; then
                printf 'lint-record-readers: %s is provided by %s and %s: a result has one provider, whose reader reads it (a shape several stages write stays shared)\n' "$k" "${towner[$k]}" "$d" >&2
            elif [[ "$w" == kind && -n "${owner[$k]:-}" ]]; then
                printf 'lint-record-readers: %s is created by %s and %s: a kind has one creator, whose reader reads it\n' "$k" "${owner[$k]}" "$d" >&2
            else
                printf 'lint-record-readers: %s is declared by %s and %s: kinds and result names are one key space\n' "$k" "${anyown[$k]}" "$d" >&2
            fi
            bad=$((bad + 1)); continue
        fi
        anyown[$k]="$d"
        if [[ "$w" == result ]]; then towner[$k]="$d"; else owner[$k]="$d"; fi
    done <<< "$rs"
done
# A finding's fix field: .fix set or compared, or the key fix: in an object;
# never a variable ($fix) or a function (fix ==) of that name.
entre='(\.fix[[:space:]]*(==|!=|=)[[:space:]]*\\?"[a-z. -]+\\?")'
keyre='(^|[{,[:space:]])(fix[[:space:]]*:[[:space:]]*\\?"[a-z. -]+\\?")'
# A fix compared by its words: any(<fix> | splits(" +"); . == "<kind>").
wordre='(splits\(" \+"\)[^;]*;[[:space:]]*\.[[:space:]]*(==|!=)[[:space:]]*\\?"[a-z. -]+\\?")'
# A finding's type: .type compared, or the key type: in an object.
typre='((\.type[[:space:]]*(==|!=)|(^|[{,[:space:]])type[[:space:]]*:)[[:space:]]*\\?"[a-z-]+\\?")'
# The finding kind is read with rec_isfinding (ZB_REC_JQ), never by its name:
# its name and states are the kinds' definitions' (audit A2, ADR-077). Its
# name is the definition whose about holds an id.
fk=""
for f in ${rules[@]+"${rules[@]}"}; do
    [[ "$(jq -r '.fields.about.holds // ""' "$f" 2>/dev/null)" == id ]] && { fk="${f##*/}"; fk="${fk%.json}"; break; }
done
if [[ -n "$fk" ]]; then
    fq="\\\\?\"${fk//./\\.}\\\\?\""
    # Any line naming kind (not kinds) and the finding kind quoted, as for the
    # stages' own kinds above; a finding's fix or type naming it is no kind.
    fhits="$(grep -rnE --include='*.sh' "kind[^s].*$fq|${fq}.*kind([^s]|\$)" "$ROOT/plugins" "$ROOT/scripts" "$ROOT/core" 2>/dev/null)" || true
    declare -A fseen=()
    while IFS= read -r h; do
        [[ -n "$h" ]] || continue
        rel="${h%%:*}"; rel="${rel#"$ROOT"/}"
        [[ "$rel" == */tests/* || -n "${fseen[$rel]:-}" ]] && continue
        line="${h#*:}"; line="${line#*:}"
        while [[ "$line" =~ $entre ]]; do line="${line/"${BASH_REMATCH[1]}"/}"; done
        while [[ "$line" =~ $keyre ]]; do line="${line/"${BASH_REMATCH[2]}"/}"; done
        while [[ "$line" =~ $wordre ]]; do line="${line/"${BASH_REMATCH[1]}"/}"; done
        while [[ "$line" =~ $typre ]]; do line="${line/"${BASH_REMATCH[1]}"/}"; done
        [[ "$line" =~ \\?\"$fk\\?\" ]] || continue
        fseen[$rel]=1
        printf 'lint-record-readers: %s names the finding kind: read it with rec_isfinding (and its states with rec_live, rec_closeto; ZB_REC_JQ)\n' "$rel" >&2
        bad=$((bad + 1))
    done <<< "$fhits"
fi
# The finding kind's own states (those no other kind has: the words a check
# moves a finding with) are read from its definition too — rec_standsto,
# rec_knockedto, rec_closeto — never compared by name in a stage's code (audit
# B, ADR-077). Definitions it cannot read fail the lint, said so.
fst="$(jq -r -n '[inputs | {key: (input_filename | split("/")[-1] | rtrimstr(".json")), value: .}] | from_entries
    | . as $d | (keys[]) as $k | select($d[$k].fields.about.holds == "id")
    | ($d[$k].states // []) - ([$d | to_entries[] | select(.key != $k) | .value.states // [] | .[]] | unique)
    | map(gsub("(?<c>[][.+*?^$(){}|\\\\])"; "\\\(.c)")) | join("|")' \
    ${rules[@]+"${rules[@]}"} 2>/dev/null)" || {
    printf "lint-record-readers: cannot read the kinds' definitions (%s/config): every file must be JSON\n" "$ROOT" >&2
    bad=$((bad + 1)); fst=""; }
sre=""
if [[ -n "$fst" ]]; then
    q="\\\\?\"(${fst})\\\\?\""
    sre="(\\.to|\\.state|\\\$now)[[:space:]]*(==|!=)[[:space:]]*${q}|${q}[[:space:]]*(==|!=)|(\\.to|\\.state)[[:space:]]*\\|[[:space:]]*IN\\([^)]*${q}"
fi
if [[ -n "$sre" ]]; then
    shits="$(grep -rnoE --include='*.sh' "$sre" "$ROOT/plugins" "$ROOT/scripts" "$ROOT/core" 2>/dev/null)" || true
    declare -A sseen=()
    while IFS= read -r h; do
        [[ -n "$h" ]] || continue
        rel="${h%%:*}"; rel="${rel#"$ROOT"/}"
        [[ "$rel" == */tests/* || -n "${sseen[$rel]:-}" ]] && continue
        st="${h#*:}"; st="${st#*:}"; st="${st#*\"}"; st="${st%%\"*}"; st="${st%\\}"
        sseen[$rel]=1
        printf 'lint-record-readers: %s names the finding state %s: read it with rec_standsto, rec_knockedto or rec_closeto (ZB_REC_JQ)\n' "$rel" "$st" >&2
        bad=$((bad + 1))
    done <<< "$shits"
fi

if (( ${#owner[@]} == 0 )); then
    (( bad > 0 )) && exit 1
    printf 'lint-record-readers: no stage declares a records reader\n'; exit 0
fi

# Every line, in every .sh under plugins/, scripts/ and core/ (tests aside),
# that names kind (not kinds) and
# one of these kinds quoted — any spelling of the comparison (==, !=, IN, the
# kind first, a JSON form) — in one look.
alt=""; for k in "${!owner[@]}"; do alt+="${alt:+|}${k//./\\.}"; done
q="\\\\?\"($alt)\\\\?\""
hits="$(grep -rnE --include='*.sh' "kind[^s].*$q|$q.*kind([^s]|\$)" "$ROOT/plugins" "$ROOT/scripts" "$ROOT/core" 2>/dev/null)" || true
declare -A seen=()
while IFS= read -r h; do
    [[ -n "$h" ]] || continue
    f="${h%%:*}"; rel="${f#"$ROOT"/}"; line="${h#*:}"; line="${line#*:}"
    [[ "$rel" == */tests/* ]] && continue
    # A finding's fix naming kinds reads no record (audit D5/F22, A2): one
    # built (fix: "<kind> ..."), set or compared (.fields.fix = / == "<kind>")
    # is taken out; a word that only ends in fix (prefix:) is not one.
    while [[ "$line" =~ $entre ]]; do line="${line/"${BASH_REMATCH[1]}"/}"; done
    while [[ "$line" =~ $keyre ]]; do line="${line/"${BASH_REMATCH[2]}"/}"; done
    while [[ "$line" =~ $wordre ]]; do line="${line/"${BASH_REMATCH[1]}"/}"; done
    for k in "${!owner[@]}"; do
        [[ "$rel" == "${owner[$k]}/"* ]] && continue
        [[ "$line" =~ \\?\"$k\\?\" ]] || continue
        [[ -n "${seen[$rel|$k]:-}" ]] && continue
        seen[$rel|$k]=1
        printf 'lint-record-readers: %s reads %s records: read them with the reader %s declares (zb_reader_load %s)\n' "$rel" "$k" "${owner[$k]}" "$k" >&2
        bad=$((bad + 1))
    done
done <<< "$hits"

# A fix names kinds as words (ADR-068 §4): one compared whole, as one word,
# misses a fix that names two. Compare each word.
# Either side, and the null-safe (.fix // ""); a check that a fix is there
# (!= "") compares no word.
fx='\.fix([[:space:]]*//[[:space:]]*\\?"\\?"[[:space:]]*\))?'; w='\\?"[a-z][a-z. -]*\\?"'
fixhits="$(grep -rnE --include='*.sh' -e "${fx}[[:space:]]*(==|!=)[[:space:]]*${w}" -e "${w}[[:space:]]*(==|!=)[[:space:]]*\(?[\$a-z_.]*${fx}" "$ROOT/plugins" "$ROOT/scripts" "$ROOT/core" 2>/dev/null)" || true
while IFS= read -r h; do
    [[ -n "$h" ]] || continue
    rel="${h%%:*}"; rel="${rel#"$ROOT"/}"
    [[ "$rel" == */tests/* || "$rel" == scripts/lib/lint-record-readers.sh ]] && continue
    printf 'lint-record-readers: %s compares a fix as one word: a fix names kinds as words, so compare each\n' "$rel" >&2
    bad=$((bad + 1))
done <<< "$fixhits"

# A function a reader defines (its lib/reader*.sh) is defined nowhere outside
# its plugin, in any spelling, but as its exact stand-in that loads the reader
# — `name() { _eo_reader <key> name "$@"; }` — and a stand-in's key is one
# whose reader defines that name. A stage's records and results are read with
# its reader, never a copy.
fdef='^[[:space:]]*(function[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*(\(\))?[[:space:]]*\{'
declare -A fowner=() rdirs=() rdefs=()
for k in "${!anyown[@]}"; do rdirs[${anyown[$k]}]=1; done
for d in "${!rdirs[@]}"; do
    for f in "$ROOT/$d"/lib/reader*.sh; do
        [[ -f "$f" ]] || continue
        while IFS= read -r line; do
            [[ "$line" =~ ^(function[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*(\(\))?[[:space:]]*\{ ]] || continue
            [[ -n "${BASH_REMATCH[1]}" || -n "${BASH_REMATCH[3]}" ]] || continue
            fowner[${BASH_REMATCH[2]}]="$d"; rdefs["$d|${BASH_REMATCH[2]}"]=1
        done < "$f"
    done
done
defs="$(grep -rnE --include='*.sh' "$fdef" "$ROOT/plugins" "$ROOT/scripts" "$ROOT/core" 2>/dev/null)" || true
while IFS= read -r h; do
    [[ -n "$h" ]] || continue
    f="${h%%:*}"; rel="${f#"$ROOT"/}"; line="${h#*:}"; line="${line#*:}"
    [[ "$rel" == */tests/* ]] && continue
    [[ "$line" =~ $fdef ]] || continue
    [[ -n "${BASH_REMATCH[1]}" || -n "${BASH_REMATCH[3]}" ]] || continue
    fn="${BASH_REMATCH[2]}"
    stand="^[[:space:]]*${fn}\\(\\)[[:space:]]*\\{[[:space:]]*_eo_reader[[:space:]]+([a-z0-9-]+)[[:space:]]+${fn}[[:space:]]+\"\\\$@\"\;[[:space:]]*\\}[[:space:]]*$"
    if [[ "$line" =~ $stand ]]; then
        k="${BASH_REMATCH[1]}"; d="${anyown[$k]:-}"
        if [[ -z "$d" || -z "${rdefs[$d|$fn]:-}" ]]; then
            printf 'lint-record-readers: %s: %s stands in for %s, whose reader defines no %s\n' "$rel" "$fn" "$k" "$fn" >&2
            bad=$((bad + 1))
        fi
        continue
    fi
    d="${fowner[$fn]:-}"
    [[ -n "$d" && "$rel" != "$d/"* ]] || continue
    printf 'lint-record-readers: %s defines %s, which %s'"'"'s reader defines: use the reader (zb_reader_load)\n' "$rel" "$fn" "$d" >&2
    bad=$((bad + 1))
done <<< "$defs"

if (( bad > 0 )); then
    printf 'lint-record-readers: %d problem(s)\n' "$bad" >&2
    exit 1
fi
printf 'lint-record-readers: each stage'"'"'s records and results read only through its reader (%d kind(s), %d result(s))\n' "${#owner[@]}" "${#towner[@]}"
